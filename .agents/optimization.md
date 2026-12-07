# Optimization workflow

How to optimize the GPU integrator efficiently and credibly. Measurement
definitions are in `benchmarking.md`. Hardware-specific findings, including
noise levels, are in `optimization_research.md`. This workflow was refined on
the workgroup geometry investigation (2026-12), which ended without a code
change.

## 1. Classify the change first

The class decides what to compare and how to validate:

| Class | Example | Compare | Validate |
| --- | --- | --- | --- |
| Arithmetic-preserving | workgroup geometry, dispatch, layout | same timestep schedule | bitwise identity with the old implementation, then accuracy and tests |
| Rounding-changing | FMA, reassociation, reduced loads | same schedule | accuracy at both tiers; errors may move, and selected timesteps may shift |
| Algorithmic | RKC2, adaptive stepping | equal accuracy tier, not equal dt | accuracy, counters (rejected steps, RHS evaluations), tests |
| Configuration | production timestep | not an optimization | out of scope without approval |

If an arithmetic-preserving change alters the selected timestep, step count
or reported errors, stop: it is not what it claims to be. The benchmark
prints worst errors and step counts for every run. Check them before reading
the rates.

## 2. Baseline and history

- A baseline record is needed before an implementation change that may be
  accepted. It is needed only once per implementation, GPU, driver and build.
  `just bench` compares with the latest comparable record automatically, which
  doubles as a drift check.
- Recording: clean tree, a tag on the commit (lowercase with underscores, for
  example `rds_gpu_euler_baseline`), `just bench-record rds`, then commit the
  history rows alone (`chore: record ...`). The recipe stores the commit and
  the first tag pointing at it, so tag before recording.
- Record only accepted implementations. A negative result needs no new record:
  document it instead.
- A new GPU, driver, Mesa/LLVM, kernel or Odin build starts a new comparison
  baseline. Re-record the unchanged implementation first. Regenerated caches
  are different problems; see `benchmarking.md`.

## 3. Hypothesis, workloads and metrics

State a mechanism and a falsifiable prediction, such as "elongated tiles lose
at 4K through texture-cache locality". Then pick the workloads that test it:

- The workloads fall into two regimes. 256^2 steps take about 2 us and are
  dominated by dispatch and scheduling granularity. 4K steps take about
  116 us and measure sustained throughput. 1024^2 sits between them.
- For changes to the per-step kernel, per-step cost does not depend on s:
  4K s = 1, 4, 8 and 16 agreed within about 0.7 points, and production and
  tuned within 0.5. Screen with 256^2 plus 4K s = 16 (about 14 s per quick
  run), and keep 4K s = 1 when restore overhead matters. For integrator
  changes, every s and both roles matter, because stiffness and the schedule
  differ.
- Primary metric: GPU integration efficiency (`sim time/GPU s`). Confirm with
  wall-clock efficiency. Faster integrators need both, because of the fixed
  restore cost. MCUPS are diagnostics.
- Decide in advance which regime matters. A gain confined to 256^2 is a
  dispatch effect, not throughput. The application's default 256^2 grid runs
  at a fixed 1800 steps/s and does not load the GPU.

## 4. Experiment mechanics

- Build one binary per variant instead of rebuilding between runs. Use a
  scratch `git worktree` and a script that edits the variant, runs
  `odin build benchmarks/rds` with the justfile's common and release flags into
  a named binary, and restores the files. `bench_flags` cannot vary shader
  source. Run the binaries from the repository root: the caches are
  gitignored and resolved relative to the working directory.
- Pass workload names to the binary as to `just bench rds`. Passing
  `--record <scratch batch> <label> ""` gives recorded-length sampling and
  writes only that batch file; history is published only by the justfile.
  Never use the real history path for experiments.
- Bitwise check for arithmetic-preserving changes: a temporary program,
  outside the repository, that integrates a few hundred steps on awkward
  grids (non-multiples of the tile, 3x3, 4099x3) and hashes the read-back
  state. It runs in seconds and is far stronger than accuracy tiers.
- Driver diagnostics on radeonsi: `AMD_DEBUG=cs,asm` (or `cs,stats`) prints
  wave size, VGPRs, SGPRs, LDS and max waves. `cs` or `stats` alone prints
  nothing. `AMD_DEBUG=w32cs` or `w64cs` forces the compute wave size; use it
  as a portability probe, never as a result.
- Keep the machine otherwise idle, and never run the application or two
  benchmarks concurrently.

## 5. Screen, confirm, stop

- Screen broadly but cheaply: quick runs, one per variant, with the reference
  variant repeated every 4-6 runs. Discard variants that lose clearly in the
  target regime.
- Run-to-run noise exceeds the reported MAD. Quick passes drifted by up to
  0.5% at 4K while single-run MADs were 0.02-0.1%. Treat differences under
  about 1% as unresolved until they reproduce in reversed order (ABCD, DCBA)
  in the same session.
- Confirm 2-4 finalists with the full suite at recorded sampling (about
  2.5 min per binary), interleaved ABCD-DCBA. Recorded sessions of the same
  binary agreed within 0.1% at 4K and 0.5% at 256^2.
- Stop when the remaining candidates differ by less than what you would
  accept as a code change, or when the trade-off reverses between regimes.
  Further screening will not resolve that; it is a decision. The geometry
  study needed two screening rounds and one confirmation, about 45 minutes of
  measurement. An exhaustive grid would have added nothing.

## 6. Decide

Weigh consistency across workloads, magnitude against noise, regressions,
complexity and portability. The GPU will be replaced by NVIDIA: prefer
choices whose advantage has a mechanism expected to carry over, and probe
sensitivity (wave size, occupancy limits) where you can. Keeping the existing
implementation is a valid outcome. Discuss a workload-dependent or
vendor-specific selection with the user instead of implementing it.

## 7. Consolidate and record

- Keep the smallest implementation that achieves the result. Remove the
  experiment scripts, worktrees, binaries and temporary checks.
- Before committing: `just check`, `just test rds_cpu`, `just test rds_gpu`,
  `just bench-accuracy rds` and `just bench-accuracy rds --tier strict`, then
  `just fmt` for changed Odin sources only.
- Commit the implementation and its documentation, then tag the commit and
  run `just bench-record rds`. Verify the history comparison against the
  baseline, then commit the history rows separately.
- Put enduring results in `optimization_research.md` (tested variants,
  environment, decision, what to repeat on other hardware). Include negative
  results. Leave raw output and routine summaries to the final report.

## Recipes

| Recipe | Use |
| --- | --- |
| `just bench rds [workloads] [--tier t]` | Quick measurement, with local changes allowed; compares with history |
| `just bench-record rds [--tier t]` | Definitive full suite at a clean, tagged commit; publishes to history |
| `just bench-accuracy rds [workloads] [--tier t]` | Per-checkpoint errors and timestep selection; no timing |
| `just bench-prepare rds` | Validate frozen initial states (generates only missing ones); `--replace` only deliberately |
| `just bench-reference rds` | Validate FP64 references; regenerating at 4K takes about 30 minutes; `--replace` only deliberately |
| `just profile rds [args]` | `perf` userspace cycle sampling of the benchmark: host submission cost only, not shader time |
| `just check` | Strict vet of the application and benchmark |
| `just test rds_cpu`, `just test rds_gpu` | Existing numerical validation; run before accepting |
| `just build-profile` | Optimized application with symbols for profiling the application itself |
| `just run` | Visual and behavioural check; its fixed step rate makes it unsuitable for throughput; never run it alongside a benchmark |
| `just fmt` | Format before committing |

The prepare and reference recipes are needed only when caches are missing or
suspect. Benchmarks validate caches on every run. The run and profile recipes
apply CPU affinity and `nice -10`, which may need privileges; report failures
rather than dropping them.
