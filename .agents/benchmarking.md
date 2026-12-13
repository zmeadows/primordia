# Benchmarking

[Benchmark commands](../benchmarks/README.md) and [implementation](../benchmarks/rds/) define
protocol 1. See [benchmark research](benchmark_research.md) for the reasons behind the frozen
problems and measurement design, and [optimization](optimization.md) for controlled
comparisons.

## Comparability and timing

- Keep each workload's frozen FP32 state and FP64 RK4 reference, identified by content digest.
  A different state is a different initial-value problem. Generating it again can change its
  bits even when its definition is identical. A changed state requires a new matching
  reference.
- Run accuracy selection before timing. Every measured trajectory repeats the selected
  configuration's exact calls through t = 1, 4 and 16, omitting checkpoint readback and error
  calculation. Fixed schedules shorten steps to land on checkpoints. Fixed RKC2 retains the
  degree and repacks for the actual interval. Adaptive RKC2 executes startup, reductions,
  retries and decisions on each timed trajectory. Completion and work counts must match the
  accuracy evaluation. Equal counters alone cannot detect corrupt restoration.
- Wall-clock efficiency includes restores, submission, adaptive waits, and the sample's
  completion wait. The summed GPU integration intervals start after each restore and include
  idle time awaiting host submissions or decisions. The non-integration fraction uses the GPU
  sample interval as its denominator. MCUPS measures accepted steps, and RHS MCUPS counts full
  RHS evaluations and direct differences. Compare simulated time per second at equal accuracy
  across integrators.
- Queue trajectories within a sample for asynchronous methods. There is no per-trajectory
  finish for Euler or fixed RKC2. Adaptive dependencies already serialize its attempts.
  Per-trajectory synchronization changes clocks on the RX 6900 XT, even reversing the
  direction of the timing bias across workloads. Quick and recorded policies both target 100
  ms samples and differ in warmup, total duration and minimum sample count. Their medians
  agreed within 0.5% on that hardware.
- Use `COMPARABLE_COLUMNS` in `history.odin` for exact matching. Commit, tag, achieved errors
  and rates can differ. Mesa's renderer string includes LLVM and kernel versions, so those
  changes can also break comparability. A history comparison includes drift since recording.
  Increment `PROTOCOL_VERSION` for an incompatible change to the workload, schedule or
  measurement method. The addition of RKC2 left Euler's measurement unchanged.
- Before new qualification, address [diagnostic-independent failure and
  checkpoint coverage](application_fidelity.md#before-nvidia-qualification).
  Future comparisons must exclude invalid or disqualified results and invalid
  rates (NUM-05). Exploratory flags can escape the recorded build metadata.
  All six existing rows passed the audit eligibility checks. No schema change
  is currently needed.

## Restoration and OpenGL

Restore into the current concentration texture, including after RKC2 rotates its roles, then
invalidate the cached RHS, bounds and proposal before integration. The API upload and initial
reset-texture copy are ordered GL commands. The timed copy follows shader accesses, and OpenGL
4.6 §7.13.2 does not name `CopyImageSubData` among the consumers synchronized by its barrier
bits. `TEXTURE_UPDATE_BARRIER_BIT` names `CopyTex*` and `ALL_BARRIER_BITS` covers the listed
operations. Mesa 25.0.7 includes blit destinations under texture-update barriers and radeonsi
also synchronizes its own copies.

On radeonsi, byte comparisons covered all five RKC2 destinations after rotation and adaptive
acceptances and rejections. A compute copy with image-access and texture-fetch barriers gives
a specified path if a driver fails. It was bit-exact on the same driver, about 20% faster at
256² and 9% slower at 4K. A replacement would require measuring restoration cost and
reassessing protocol comparability.

Before interpreting NVIDIA timings, repeat byte-for-byte checks after shader
stores across rotated roles and for simulation cloning. The radeonsi controls
do not establish a portable guarantee for an unlisted consumer.

Preparation, timed calls and timestamp retrieval use raw `gl.impl_*` calls.
Odin's debug wrappers consume pending errors. Euler checks each checkpoint
interval before crediting it. The sample check after retrieval catches
remaining errors before rates are used. Debug timing remains diagnostic and
excluded from history. The profile recipe sets `GL_DEBUG=false`.

## Recording and scratch runs

- Record accepted implementations with user approval. Commit the implementation, add a tag
  first if needed (for example `rds_gpu_euler_baseline`), use `just bench-record rds`, check
  the comparison and commit the history rows separately. The recipe checks the source tree and
  HEAD before publication, and records the first tag at HEAD in sorted order. Preserve the CSV
  schema and column order. A row stores per-metric worst errors, with checkpoint details
  available through `bench-accuracy`.
- History is Euler-only because its `dt` field cannot represent a fixed degree or an adaptive
  profile. `just bench rds --integrator all` compares methods in one session at the requested
  tier.
- Publication is a separate recipe. Just 1.40 could leave sampling running after SIGTERM to
  the launcher, so successful sampling alone must never append history. Publication serializes
  read-and-replace under a directory `flock`. A file lock would follow the old inode after
  the atomic rename. Measurements themselves are unsynchronized and must run one at a time on
  an otherwise idle machine.
- For scratch recorded-length Euler, run
  `<binary> --record <scratch.csv> <commit-label> <tag-label> [--tier t]` from the repository
  root. Supply `''` for an empty tag. This runs all six workloads and replaces the scratch
  file only after success. Direct invocation trusts the labels and bypasses the recipe's
  build, clean-tree, HEAD, header and publication checks. Keep scratch output outside history.
  For recorded-length RKC2, change the quick sampling policy in a temporary build.

## New GPU or driver

Keep the frozen caches. Run `just test rds_gpu` and accuracy at standard and strict with
`--integrator all`. Verify the restore copy temporarily, bit for bit after shader writes into
every RKC2 role. Investigate failures within the existing accuracy contract. Establish
sampling noise and recheck clock, copy and geometry assumptions. Record the unchanged
implementation as the new environment's baseline only with approval.

The complete prior methodology and recording rationale are in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/benchmarking.md`.
