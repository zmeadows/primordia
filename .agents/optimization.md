# Optimization workflow

How to optimize the GPU integrator efficiently and credibly. Measurement
definitions and recording policy are in `benchmarking.md`; hardware-specific
findings, including noise levels, are in `optimization_research.md`. The
workflow was refined on the workgroup geometry investigation (2026-12). Scale it
to the change: a small change whose effect is large and clearly numerically
equivalent needs less ceremony than a sub-percent claim.

## 1. Classify by numerical consequence

Classify a change by what it does to the computed values, not by technique.
The class decides what to compare and how to validate:

| Class | Examples | Compare | Validate |
| --- | --- | --- | --- |
| Numerically equivalent | workgroup geometry, dispatch, addressing; tiling or load reuse that feeds the same values to the same operations | the selected configuration with history, like for like; errors, selected timesteps and step counts must not change | bitwise check, then final validation |
| Rounding-changing | FMA contraction, reassociation, reordered stencil sums, precomputed coefficients | the selected configuration with history while the selection holds; the selected timestep may move | accuracy at standard and strict, tests |
| Integration algorithm | RKC2, adaptive or multistage stepping | simulated time per second at the same tier, not equal dt; counters | accuracy at each tier, tests, and benchmark support for the integrator |
| Mathematical or numerical configuration | candidate timesteps, the application's timestep policy, model, precision, discretization, tiers | not an optimization: it changes the problem or the policy | explicit user approval |

- The same technique can fall in different classes: shared-memory tiling that
  only changes where values are loaded from is equivalent; tiling that changes
  the summation order changes rounding.
- The shader compiler decides contraction and ordering, so source intended to
  be equivalent may not compile to equivalent arithmetic. The bitwise check,
  not the intent, establishes equivalence.
- If a supposedly equivalent change alters any reported error, selected
  timestep or step count, stop and reclassify. The benchmark prints these for
  every workload; read them before the rates.
- History compares rounding-changing changes while each workload selects the
  same timestep, because errors are free in comparisons; report the changed
  errors alongside the rates. If the selection moves, the workload has a new
  numerical configuration that compares with nothing, and its efficiency
  change mixes the cost per step with the steps the horizon needs. Separate
  them: compare GPU time per step (MCUPS) for implementation cost, and the
  step counts for numerical efficiency. Where a controlled comparison at a
  fixed timestep is needed, measure both binaries temporarily with that
  timestep as the only candidate; do not add a permanent second configuration.
- The benchmark measures Euler, fixed RKC2 and adaptive RKC2
  (`--integrator`), but history records only Euler (`benchmarking.md`).
  Compare RKC2 changes with same-session reference runs, and a new integrator
  needs benchmark support, agreed with the user.

## 2. References and drift

- A history record is a reproducible reference for one implementation in one
  environment. `just bench` reports the change from the latest comparable
  record, which combines the code change with any drift since then (thermal
  state, background load, clocks). It does not show that today's conditions
  match the record's.
- When the expected effect is small relative to the noise, measure the
  unchanged reference binary in the same session, rerun it periodically
  between variants, and compare variants with it rather than with history.
  Interleaved (ABAB) and reversed-order (ABCD, DCBA) runs separate drift from
  effects; use them when the evidence needs them, not for every change.
- A record of the current implementation in the current environment must exist
  before an accepted change can be compared in history; one per implementation
  and environment. Record only accepted implementations, with user approval
  (`benchmarking.md`). Document negative results instead of recording them.
- A new GPU, driver, Mesa/LLVM, kernel or Odin build starts new comparisons;
  follow New GPU or driver in `benchmarking.md`.

## 3. Hypothesis, workloads and metrics

State a mechanism and a falsifiable prediction, such as "elongated tiles lose
at 4K through texture-cache locality", then choose the workloads and metrics
that test it.

Workloads:

- With the current Euler shader on the RX 6900 XT, a 256^2 step takes about
  2 us and a 4K step about 116 us; 1024^2 lies between.
- Per-step cost at 4K was nearly independent of s and of the timestep
  (0.5/s^2 and 1.1875/s^2, `optimization_research.md`). That was measured for
  this one-stage shader with fixed work per step; do not assume it for
  adaptive, multistage or other algorithms, whose work per step depends on s
  and the timestep. Measure every s, at the timesteps each tier selects, for
  those.
- For per-step shader changes, 256^2 plus one 4K workload (s = 16, about 14 s
  per quick run) is an efficient screen; add 4K s = 1 when restoration overhead
  matters. Other hypotheses need other workloads, and confirmation uses the
  full suite.
- Decide in advance which regime matters. The application runs the default
  256^2 grid at 900 simulated time units per second, 1800 steps/s at its
  default dt = 0.5, which barely loads the GPU.

Metrics, by objective (definitions in `benchmarking.md`; every run reports
both efficiencies):

- Shader execution: GPU integration efficiency and RHS throughput (MCUPS on
  the GPU time base).
- CPU submission: wall-clock efficiency, supplemented by GPU timing, which can
  also change because it includes GPU idle time during submission.
- Integration algorithm: simulated time per second at the same tier, on both
  time bases, with the counters. The fixed restoration cost per trajectory
  weighs more on faster integrators.
- Memory: performance plus the reported production GPU memory; the
  benchmark-only reset texture is not production memory.

Interpret small-grid results cautiously. A gain confined to 256^2 is an
observation about short steps; dispatch overhead, GPU scheduling, occupancy,
clock behaviour and cache locality can all contribute. Attribute it to a cause
only when an experiment has isolated that cause, and say when none has.

## 4. Experiment mechanics

- Variant binaries: build one benchmark binary per variant instead of
  rebuilding between runs. The shader is embedded at compile time (`#load`),
  so each variant needs its own source; `bench_flags` cannot vary it. Use a
  scratch `git worktree` outside the repository and a script that edits the
  variant, builds it from the worktree root with the justfile's flags and
  restores the files:

  ```sh
  odin build benchmarks/rds $(just --evaluate common_flags) $(just --evaluate release_flags) -out:<repo>/build/benchmarks/rds-<variant>
  ```

  Run every binary from the main repository root: the caches are gitignored
  and, like the history, resolved relative to the working directory. Binaries
  built with these flags compare with history as `just bench rds` does.
- Quick runs take the arguments of `just bench rds`. For recorded-length
  sampling without publication, pass `--record <scratch.csv> <label> ''`; it
  measures all six workloads and bypasses the recording safeguards
  (`benchmarking.md`). Never publish scratch batches or use the history path.
- Bitwise check for numerically equivalent changes: a temporary program,
  outside the repository, that integrates a few hundred steps with both
  implementations on awkward grids (non-multiples of the tile, 3x3, 4099x3,
  5x1037) and compares hashes of the read-back states. It runs in seconds and
  is far more sensitive than the accuracy tiers. It establishes equivalence
  only for the grids, parameters, step counts and driver examined, and does
  not replace reasoning about dispatch coverage (the benchmark grids are all
  multiples of 16), the accuracy evaluation or final validation.
- Driver diagnostics on radeonsi: `AMD_DEBUG=cs,asm` (or `cs,stats`) prints
  wave size, VGPRs, SGPRs, LDS and max waves; `cs` or `stats` alone prints
  nothing. `AMD_DEBUG=w32cs` or `w64cs` forces the compute wave size, a probe
  of sensitivity to execution width, never a result.
- Keep the machine otherwise idle, and never run the application or two
  benchmarks concurrently.

## 5. Screen, confirm, stop

- Screen broadly but cheaply: quick runs, one per variant, with the reference
  repeated every 4-6 runs. Discard variants that lose clearly in the target
  regime.
- Distinguish four things. Within-run variability is the reported MAD.
  Between-run variability is the spread of medians when the same binary is
  rerun; it exceeded the MAD several-fold on the RX 6900 XT. Systematic drift is
  a shift across a session, visible only in reference reruns. A reproducible
  improvement persists across interleaved and reversed-order runs and exceeds
  the between-run spread.
- On the current hardware and methodology, differences under about 1% needed
  confirmation before being trusted (`optimization_research.md`). That is an
  empirical guideline for this setup, not a statistical rule or a minimum
  worthwhile gain; re-establish it on other hardware. The closer a claimed gain
  is to the observed noise, the more repetitions, interleaving and
  recorded-length runs it needs.
- Confirm 2-4 finalists with scratch recorded-length runs (about 1.5 min per
  binary), interleaved, for example ABCD-DCBA.
- Stop when the remaining candidates differ by less than you would accept as a
  code change, or when the trade-off reverses between regimes. Further
  screening will not resolve that; it is a decision. The geometry study needed
  two screening rounds and one confirmation, about 45 minutes of measurement.
  An exhaustive grid would have added nothing.

## 6. Decide

Weigh consistency across workloads, magnitude against noise, regressions,
complexity and portability. The RX 6900 XT will be replaced by an NVIDIA
RTX 5070 Ti: prefer choices whose advantage has a mechanism expected to carry
over, and probe sensitivity (execution width, occupancy limits) where you can.
Keeping the existing implementation is a valid outcome. Discuss a
workload-dependent or vendor-specific selection with the user instead of
implementing it.

## 7. Consolidate and record

- Keep the smallest implementation that achieves the result. Remove the
  experiment scripts, worktrees, binaries and temporary checks.
- Format, then validate. `just fmt` formats every Odin source under `src`,
  `benchmarks` and `tests`, not only changed files; revert its edits to files
  the change does not otherwise touch. Then run `just check`,
  `just test rds_cpu`, `just test rds_gpu`, `just bench-accuracy rds` and
  `just bench-accuracy rds --tier strict`.
- Commit the implementation and its documentation. With user approval, record
  it (`benchmarking.md`), check the comparison with the previous record, and
  commit the history rows separately.
- Put enduring results in `optimization_research.md`: tested variants,
  environment, decision, and what to repeat on other hardware. Include negative
  results. Leave raw output and routine summaries to the final report.

## Recipes

| Recipe | Use |
| --- | --- |
| `just bench rds [workloads] [--tier t]` | Quick measurement with local changes allowed; compares with history. `just bench_flags='...' bench rds` adds compiler flags, with a comparability warning |
| `just bench-record rds [--tier t]` | Recorded full suite at a clean commit, published to history; needs user approval |
| `just bench-accuracy rds [workloads] [--tier t]` | Per-checkpoint errors and timestep selection; no timing |
| `just bench-prepare rds [workloads]` | Validates frozen initial states, generating only missing ones; `--replace` only deliberately |
| `just bench-reference rds [workloads]` | Validates FP64 references, generating only missing ones, on the CPU (about 30 min for the four 4K references); `--replace` only deliberately |
| `just profile rds [args]` | `perf` userspace cycle sampling of a quick benchmark run, with the arguments of `just bench`: host submission cost, not shader time |
| `just check` | Strict vet of the application and benchmark packages (tests are compiled by `just test`) |
| `just test rds_cpu`, `just test rds_gpu` | Existing numerical validation; optionally `debug`, `release` or `asan` after the name |
| `just build-profile` | Optimized application with symbols, for profiling the application itself |
| `just run` | Visual and behavioural check; its fixed simulation pace makes it unsuitable for throughput |
| `just fmt` | Formats all project Odin sources |

Benchmarks validate the caches on every run, so the prepare and reference
recipes are needed only when caches are missing or suspect. The run and profile
recipes apply CPU affinity and `nice -10`, which may need privileges; report
failures rather than dropping them.
