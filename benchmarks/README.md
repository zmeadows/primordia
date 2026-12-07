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

MCUPS is millions of logical cell updates per second. GPU MCUPS uses
`GL_TIME_ELAPSED` queries around batches of integration steps; wall MCUPS uses
the synchronized CPU time to submit and complete each batch. Both report the
median and median absolute deviation (MAD) over batches. Submission and GPU
execution overlap, so their difference is not a measurement of CPU overhead.

Results are compared only when the protocol version, workload, grid, OpenGL
vendor, renderer and version, CPU, Odin version and build configuration all
match. Mesa renderer strings include the LLVM and kernel versions, so updating
either starts a new baseline. Keep the machine otherwise idle while measuring.
