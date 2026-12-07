# RDS benchmarks

The RDS benchmark measures the production FP32 GPU integrator on a fixed
workload defined in [rds/main.odin](rds/main.odin), independently of
application presets. The CPU reference is not benchmarked;
[history/rds_cpu_history.csv](history/rds_cpu_history.csv) archives its earlier
results.

- `just bench rds` runs a quick suite in about 30 seconds and compares each grid
  with the latest comparable recorded result. Append Odin flags for
  experiments. This command can run with local changes.
- `just bench-record rds` runs the longer suite in about two minutes and appends
  one row per grid to [history/rds_gpu_history.csv](history/rds_gpu_history.csv).
  It requires a clean Git worktree apart from the history file, and records
  nothing if it fails or is interrupted.

The redesigned benchmark's six workloads, defined in
[rds/workloads.odin](rds/workloads.odin), start from frozen developed states.
`just bench-prepare rds` generates missing states on the GPU, in about a minute,
and validates existing ones under `benchmarks/cache/`, which `just clean` keeps.
A state is never regenerated implicitly: name workloads, e.g.
`just bench-prepare rds 3840x2160_s16`, to prepare only those, and add
`--replace` to deliberately regenerate them. A regenerated state that differs
in content, as on another GPU, is a different initial-value problem.

`just bench-reference rds` solves each workload from its frozen state with the
FP64 CPU RK4 reference, refining the timestep until successive solutions agree,
and caches the solutions at the comparison checkpoints in `benchmarks/cache/`.
It needs no GPU, takes workload names and `--replace` as `bench-prepare` does,
and never prepares initial states. A reference is tied to its initial state's
content digest, so replacing a state requires replacing its reference. The four
4K references take about half an hour and 380 MiB each.

`just bench-accuracy rds` integrates each workload's frozen state on the GPU
with forward Euler at the production timestep and at descending candidate
timesteps, and reports the largest candidate whose max and RMS errors against
the reference meet an accuracy tier for A and B at every checkpoint. The tiers
and candidates are defined in [rds/accuracy.odin](rds/accuracy.odin); the
default tier is standard. Name workloads to select them, and add
`--tier relaxed` or `--tier strict` to change the tier. It never prepares
initial states or references.

`just bench-performance rds` measures each workload's production Euler timestep
and the largest candidate that meets the tier, selected afresh as
`bench-accuracy` does, in about 45 seconds. It takes workload names and
`--tier` as `bench-accuracy` does, and `--mode recorded` for longer sampling;
it records nothing. Every timed trajectory restores the frozen state on the GPU
and integrates the accuracy evaluation's schedule to t = 16. Output reports the
worst errors over the checkpoints, and rates as simulated time per second,
median and MAD over samples of about 100 ms of queued trajectories:
`sim time/wall s` includes the benchmark-only GPU restorations and one
synchronization per sample, while `sim time/GPU s` covers the integration
intervals only, from timestamp queries, and may include GPU idle time during
submission. `non-int GPU` is the rest of the GPU interval, mostly the
restorations; it weighs more on faster integrators. Production timesteps that
fail the tier are measured for diagnosis only, and numerically invalid ones are
not measured. Reported GPU memory counts the integrator's two state textures,
not the benchmark's restore copy.

MCUPS is millions of logical cell updates per second. In `just bench rds` and
`just bench-record rds`, GPU MCUPS uses `GL_TIME_ELAPSED` queries around
batches of integration steps; wall MCUPS uses the synchronized CPU time to
submit and complete each batch. Both report the median and median absolute
deviation (MAD) over batches. Submission and GPU execution overlap, so their
difference is not a measurement of CPU overhead.

Results are compared only when the protocol version, workload, grid, OpenGL
vendor, renderer and version, CPU, Odin version and build configuration all
match. Mesa renderer strings include the LLVM and kernel versions, so updating
either starts a new baseline. Keep the machine otherwise idle while measuring.
