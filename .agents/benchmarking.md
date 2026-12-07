# Benchmarking

Authoritative methodology and recording policy for the RDS GPU benchmark
(`benchmarks/rds`, protocol 1). The source (`performance.odin`, `history.odin`,
`main.odin`) is authoritative for details. The experiments behind these choices
are in `benchmark_research.md`; the optimization workflow that uses them is in
`optimization.md`; user-facing commands are in `benchmarks/README.md`.

Measured figures below are from an RX 6900 XT with Mesa 25.0.7 radeonsi and an
i5-12600K, with automatic DPM (`power_dpm_force_performance_level` = auto).

## Protocol 1

`just bench rds` and `just bench-record rds` are the only GPU performance
measurement. Protocol 1 restarted the numbering when the continuous-trajectory
MCUPS benchmark was removed. Adding fixed and adaptive RKC2 (Phase 4,
`rkc2_research.md`) left Euler's problem, schedule and timing unchanged, so
Euler stays protocol 1 and keeps comparing with history.

- Problem identity: each of the six workloads (`workloads.odin`) starts from a
  frozen FP32 developed state and is compared with a cached FP64 RK4 reference,
  both identified by SHA-256 content digest. Benchmarks validate the caches on
  every run and never regenerate them. A state regenerated with different
  content, as on another GPU, is a different initial-value problem, and
  replacing a state requires replacing its reference.
- Accuracy constraint: max and RMS error per field at t = 1, 4 and 16 against
  the reference; tiers and timestep candidates are in `accuracy.odin`, standard
  by default. A trajectory with a nonfinite concentration or metric is
  numerically invalid and stops at that checkpoint; a finite trajectory above a
  threshold is an accuracy failure.
- Configuration: one per integrator, workload and requested tier, selected
  before any timing by an accuracy search run afresh every time. Euler
  evaluates its timesteps from the largest down and adaptive RKC2 its
  tolerance profiles from the loosest, each selecting the first that meets the
  tier. Fixed RKC2 evaluates every (h, m) candidate of the workload's scale and
  selects the passing one with the fewest scheduled dispatches. The selection
  is therefore numerically valid. Only it is measured; `bench-accuracy`
  reports the other candidates. When no candidate
  meets the tier, the workload is reported and nothing is measured or
  allocated for it: a quick run measures the remaining workloads and then
  fails, and a recording fails at once and publishes nothing.
- Schedule: every timed trajectory makes the accuracy evaluation's exact
  integration calls from t = 0 to 16 through the checkpoints, omitting only
  their readbacks and comparisons. Euler and fixed RKC2 take the tick-exact
  step schedule, including the shortened steps that land on checkpoints
  (fixed RKC2 keeps the degree and repacks for the shorter step), so the mean
  step is below the nominal one. Compare per step, not per simulated time,
  when relating it to continuous integration. Adaptive RKC2 calls its
  controller once per checkpoint boundary, and runs it in every timed
  trajectory; no recorded step sequence is replayed.
- Trajectory: restore the frozen state into the simulation's current texture,
  whichever RKC2 texture role that is (`glMemoryBarrier(ALL_BARRIER_BITS)`,
  `glCopyImageSubData` from a benchmark-only immutable RG32F texture), call
  `sim_invalidate_rkc2_after_state_replacement` so that no adaptive RHS cache,
  reaction bounds or proposal survives, restart the clock at zero, then
  integrate without readbacks. Each timed trajectory must reach t = 16 with
  exactly the accuracy evaluation's work, or the benchmark fails rather than
  count it.
- Sample: `glFinish`; start the wall clock; timestamp; K queued trajectories,
  each with a timestamp after its restore and after its last step; `glFinish`;
  stop the wall clock; read the timestamps; check `glGetError`. Warmup
  calibrates K toward 100 ms of wall time (1 for longer trajectories, at most
  4096), then K is fixed.
- Warmup and sampling: quick 0.5 s warmup, at least 2 s timed and 3 samples;
  recorded 2 s, 10 s and 5. Results are the median and MAD over samples. The
  MAD is within-run dispersion only: it does not capture variation between
  runs or drift within a session (`optimization_research.md`).
- Work describes one complete trajectory of the selection, in `RKC2_Work`
  terms: accepted steps, rejected attempts, stages, full base and endpoint RHS
  evaluations, direct stage and startup RHS differences, dispatches and
  blocking scalar waits. An RHS equivalent is a full RHS or a direct
  difference; stage 1 and reconstruction are pointwise and not counted. An
  Euler step is one stage, RHS and dispatch; a fixed RKC2 step of degree m is
  m RHS equivalents and m + 1 dispatches; adaptive counts are the
  controller's own, rejected attempts and startup included.
- Memory: each integrator runs on a simulation created with only its own
  capability, and reports its explicit production textures and buffers
  (`sim_storage_bytes`) and, separately, the benchmark-only reset texture.

### Metrics

- Wall-clock efficiency, `sim time/wall s`: K * 16 / wall time per sample. It
  includes submission, the K benchmark-only restores and one synchronization.
- GPU integration efficiency, `sim time/GPU s`: K * 16 / the summed
  integration intervals, each from the end of a restore to the end of its last
  step. It excludes the restores but includes any GPU idle time while waiting
  for submission, or for the host's adaptive decisions, so it is not pure
  shader time.
- Non-integration GPU duration: the GPU interval of a sample (first timestamp
  to last) minus its integration intervals: restores, barriers and gaps. The
  reported fraction is its share of the GPU interval, not of wall time.
- MCUPS (accepted steps) and RHS MCUPS (RHS equivalents) on either time base
  are diagnostics, not numerical efficiency: an RKC2 stage costs a different
  amount from an Euler step. For Euler they are equal.

The two efficiencies answer different questions: practical throughput of this
benchmark loop versus the integration work alone. Neither is primary in
general; `optimization.md` chooses between them by objective.

Euler and fixed RKC2 submit asynchronously and queue whole trajectories, as
before. Adaptive RKC2 blocks on one decision record per evaluation, so its
trajectories cannot queue ahead; that latency is part of its cost and is in
both efficiencies. Do not synchronize the other integrators to resemble it.

Restoration overhead: each trajectory pays one full-field copy, measured at
1.6 us at 256^2, about 16 us at 1024^2 and 175-211 us at 4K, about the cost of
one Euler step. Its share grows as integrators get faster: 5.6% and 10.7% of
the GPU interval for Euler at 1.1875/s^2 at 256^2 and 4K s = 1, under 1% at
s >= 4, and, for example, about 19% at 4K s = 1 for an integrator twice as
fast. Wall time exceeded the GPU interval by only 1-2% per sample, so
the share of wall time is similar. Compare faster integrators on GPU
integration efficiency as well.

### GL errors and debug builds

Preparation calls that can fail at run time (reset texture, query creation)
use `gl.impl_*` with an immediate `impl_GetError` check, as the simulation
does, because the binding's debug wrappers (`GL_DEBUG`, on with `-debug`) clear
errors after every call. Calls in the timed loop use the wrappers: release
builds detect their errors after each sample; debug builds print them at the
failing call and continue, so the post-sample check cannot see them. Such
builds are reported as diagnostic, never compare with history, and `--record`
refuses them. The profile recipe defines `GL_DEBUG=false`.

### Restore-copy synchronization (portability)

Synchronization of the restore copy is not fully specified. OpenGL 4.6
section 7.13.2 synchronizes API commands with each other implicitly but not
shader image stores, and no barrier bit lists `CopyImageSubData`;
`TEXTURE_UPDATE_BARRIER_BIT` lists `CopyTex*`, and `ALL_BARRIER_BITS` covers
only the listed operations. Mesa 25.0.7 maps `TEXTURE_UPDATE_BARRIER_BIT` to
texture updates including blit destinations, which is how it implements the
copy, and radeonsi synchronizes its copies itself. The reset texture's creation
(`TextureSubImage2D`, then a copy) involves only API commands.

The copy into the current texture is bit-exact on radeonsi, including into
every RKC2 texture role after rotation and after adaptive acceptances and
rejections; restored trajectories reproduced the work and final state of an
uploaded one bit for bit (Phase 4). Timed runs never read the restored state
back, and a broken copy need not change the work, so the benchmark would not
reliably detect one on another driver: validate it there first (see New GPU
or driver). A
compute-shader copy guarded only by `SHADER_IMAGE_ACCESS` and `TEXTURE_FETCH`
barriers would be fully specified; it was bit-exact too, but 20% faster at
256^2 and 9% slower at 4K, so it was not adopted without evidence of a driver
problem.

## Quick, recorded and scratch measurements

- Quick, `just bench rds [workloads] [--tier t] [--integrator i]`: quick
  sampling, any tree state, selected workloads; compares Euler with history
  and records nothing.
- Recorded, `just bench-record rds [--tier t]`: recorded sampling of all six
  workloads, published to `benchmarks/history/rds_gpu_history.csv`. Recording
  and publishing require user approval.
- Scratch recorded-length, for experiments: run a benchmark binary built with
  the justfile's common and release flags (`optimization.md`) directly, from
  the repository root:

  ```sh
  build/benchmarks/rds-variant --record <scratch.csv> <commit-label> <tag-label> [--tier t]
  ```

  The three positional arguments are required; pass `''` for no tag. Recorded
  mode always measures all six workloads (about 1.5 minutes) and rejects
  workload names. It writes the CSV header and rows to the scratch path,
  replacing it, only after every workload succeeds, and compares with the
  published history as quick runs do. It bypasses every safeguard of
  `bench-record`: the build flags, clean-tree, HEAD and header checks and
  publication. The labels are written as given and are not verified Git
  identities. Write scratch batches outside the history file, preferably
  outside the repository, and never publish them: they are not definitive
  records. Recorded mode measures Euler only; for RKC2 at recorded length,
  build a scratch copy whose quick mode uses the recorded policy.

## Recording and history

- Procedure: commit the implementation, tag the commit if it needs a name
  (lowercase with underscores, such as `rds_gpu_euler_baseline`), run
  `just bench-record rds`, check the reported comparison, then commit the
  history rows alone (`chore: record ...`). The recipe stores HEAD and the first
  tag pointing at it, so tag before recording.
- Safeguards: the recipe builds with the standard release flags and refuses
  `bench_flags`; it requires a clean worktree apart from the history file; the
  executable writes a batch only after the whole suite succeeds; publication,
  a separate recipe, checks the header, the clean tree and that HEAD still
  matches, then appends atomically. Just 1.40 could leave sampling running
  after SIGTERM to the launcher alone; publishing in a subsequent recipe keeps
  such an interrupted invocation from updating history (`1c11cea`).
- Publication reads and replaces the history under `flock` on the history
  directory. Locking the file itself would not serialize: the rename gives the
  path a new inode, so a later publisher could lock that while an earlier
  waiter still holds the old one. Concurrent measurements are unsupported, not
  prevented; they would perturb each other.
- Rows: one per workload, for its selected configuration; only `git_tag` may
  be empty. Rows hold four worst-case errors rather than twelve checkpoint
  errors: the tier is decided by the per-metric worst, `bench-accuracy` reports
  checkpoints, and evaluations were bitwise reproducible on one GPU and driver.
  The schema is in `history.odin`; preserve it and its column order. The
  baseline at `rds_gpu_euler_baseline` was recorded when the benchmark also
  measured 0.5/s^2 and labelled rows by role; those rows and the role column
  were later removed, and its 1.1875/s^2 rows were kept unchanged.
- Comparability (`COMPARABLE_COLUMNS`): a run compares each configuration with
  the most recent record whose protocol, workload, model, initial state,
  reference, tier, integrator, timestep, GL vendor, renderer and version, CPU,
  Odin version, revision and build flags, and sample length match. Mesa
  renderer strings include the LLVM and kernel versions, so updating any of
  them starts a new baseline. Commit, tag, errors and results are free, so a
  rounding-changing optimization still compares while it selects the same
  timestep. A different selection is a different numerical configuration and
  compares with nothing (`optimization.md`). Quick and recorded
  sampling differ only in warmup and total duration, and their medians agreed
  within 0.5%, so either compares with records.
- A reported change combines the code change with any drift in conditions
  since the record; it does not show that conditions are unchanged.
  `optimization.md` describes same-session reference runs.
- History records Euler only. Its `dt` column cannot identify a fixed RKC2
  degree or an adaptive tolerance profile, so `--record` refuses RKC2 rather
  than serialize a misleading row; compare integrators within one
  `just bench rds --integrator all` session instead, whose summary divides by
  that session's Euler rate.
- Increment `PROTOCOL_VERSION` (`main.odin`) when the methodology changes in a
  way that invalidates comparisons, as listed there, not when an integrator's
  implementation changes.

## New GPU or driver

Results on one GPU and driver establish nothing about another. On
substantially different hardware, such as the planned NVIDIA GPU:

1. Validate before measuring: `just test rds_gpu`, and
   `just bench-accuracy rds --integrator all` at standard and strict against
   the existing caches, and a temporary check that the restore copy is
   bit-exact on the new driver, into every RKC2 texture role. Investigate
   failures; do not relax tiers or tests.
2. Keep the frozen initial states and FP64 references. They serve unchanged on
   any GPU, and `bench-prepare` and `bench-reference` only validate them;
   `--replace` would change the problem.
3. With user approval, record the unchanged implementation as the new
   environment's baseline. Its comparability columns start new comparisons
   automatically.
4. Revisit hardware-dependent findings before relying on them: workgroup
   geometry and noise levels (`optimization_research.md`), and restore cost,
   clock behaviour and quick-versus-recorded agreement
   (`benchmark_research.md`).
5. Compare later optimizations only with records and reference runs from the
   new environment.
