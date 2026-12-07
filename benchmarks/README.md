# RDS benchmarks

The RDS benchmark measures how fast the production FP32 GPU integrators, forward
Euler and fixed and adaptive RKC2, advance simulated time while meeting an
accuracy tier. Its six workloads, defined in
[rds/workloads.odin](rds/workloads.odin) independently of application presets,
start from frozen developed states and are compared with converged FP64
references. The CPU reference is not benchmarked;
[history/rds_cpu_history.csv](history/rds_cpu_history.csv) archives its earlier
results.

- `just bench-prepare rds` generates missing initial states on the GPU, in about
  a minute, and validates existing ones under `benchmarks/cache/`, which
  `just clean` keeps.
- `just bench-reference rds` solves each workload from its frozen state with the
  FP64 CPU RK4 reference, refining the timestep until successive solutions agree.
  It needs no GPU. The four 4K references take about half an hour and 380 MiB
  each.
- `just bench-accuracy rds` evaluates an integrator's candidate configurations,
  reports each one's worst errors and work, and selects one that meets the tier:
  the largest Euler timestep, the fixed RKC2 timestep and degree with the fewest
  dispatches, or the loosest adaptive RKC2 tolerance profile. It reports the
  selection's max and RMS errors for A and B at each checkpoint.
- `just bench rds` measures each workload at that selection, chosen afresh, in
  about 25 seconds per integrator, and compares Euler with history. It can run
  with local changes.
- `just bench-record rds` measures the Euler suite with longer sampling, in
  about a minute and a half, and appends it to
  [history/rds_gpu_history.csv](history/rds_gpu_history.csv). It is the only
  command that publishes history.

Name workloads, e.g. `just bench rds 3840x2160_s16`, to select them in every
command but `bench-record`. `bench-accuracy`, `bench` and `bench-record` take
`--tier relaxed` or `--tier strict`; the default is standard. `bench-accuracy`
and `bench` take `--integrator euler`, `rkc2-fixed`, `rkc2-adaptive` or `all`,
repeatable; the default is Euler. With several integrators, `bench` measures
them in turn at each workload and summarizes their speedups over Euler. Tiers,
thresholds and candidates are defined in [rds/accuracy.odin](rds/accuracy.odin).
Arguments always go to the benchmark; pass exploratory Odin flags to `bench` or
`profile` as `just bench_flags=-debug bench rds`.

Caches are never regenerated implicitly: `--replace` with `bench-prepare` or
`bench-reference` deliberately regenerates the named workloads. A state
regenerated with different content, as on another GPU, is a different
initial-value problem, and replacing a state requires replacing its reference.

## Measurement

Every timed trajectory restores the frozen state on the GPU and makes the
accuracy evaluation's integration calls to t = 16, and must repeat its work
exactly. Rates are simulated time per second, median and MAD over samples of
about 100 ms of queued trajectories:

- `sim time/wall s` divides by wall-clock time, which includes the
  benchmark-only GPU restorations and one synchronization per sample.
- `sim time/GPU s` divides by the integration intervals from GPU timestamps,
  excluding the restorations; it may include GPU idle time during submission
  and, for adaptive RKC2, while the controller waits for each decision.
- `non-int GPU` is the share of the samples' GPU interval outside the
  integration intervals, mostly the restorations. Their fixed cost per trajectory
  weighs more on faster integrators, so compare those on both rates.

Only the selected configuration is measured. A workload where no candidate meets
the tier is reported and not measured: `bench` then exits with an error after
the other workloads, and `bench-record` fails without publishing. Each
measurement reports its work: steps, stages, RHS equivalents, dispatches and
blocking waits. MCUPS are secondary diagnostics. A build with the OpenGL debug wrappers (`-debug`) is
reported as diagnostic and cannot be recorded. Keep the machine otherwise idle
while measuring.

## History

`bench-record` builds with the standard release flags, requires a clean Git
worktree apart from the history file, records HEAD and the first tag pointing at
it, and publishes the session only if every workload succeeds and HEAD and the
worktree are unchanged afterwards. It writes one row per workload, for its
selected Euler timestep. History cannot yet identify an RKC2 configuration, so
RKC2 is never recorded. The schema is documented in
[rds/history.odin](rds/history.odin).

`bench` and `bench-record` compare each workload with its most recent
comparable record. Records are comparable when their protocol, workload,
initial state, reference, tier, integrator and timestep, GPU, driver, CPU, Odin
version, build flags and sample length all match, so updating Mesa, LLVM or the
kernel starts a new baseline. A comparison includes any change in measurement
conditions since the record. Increment `PROTOCOL_VERSION` in
[rds/main.odin](rds/main.odin) when the measurement methodology changes, not
when the integrator does. Methodology and recording policy are detailed in
[.agents/benchmarking.md](../.agents/benchmarking.md).
