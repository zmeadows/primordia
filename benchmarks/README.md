# RDS benchmarks

- `just bench rds` runs a quick check with median throughput, sample dispersion,
  and deltas against compatible results in the latest recorded suite. Append
  Odin flags for experiments. This command can run with local changes.
- `just bench-record rds` runs the reference suite with the standard release
  flags and appends results to [history/rds.csv](history/rds.csv). It reports
  median confidence intervals and keeps results from grids that hit the time cap.

MCUPS is millions of logical cell updates per second. P is simulation time
advanced per wall-clock second. MAD is median absolute deviation.

Sampling and workload settings are in [rds/main.odin](rds/main.odin). See the
[justfile](../justfile) for the Clang path, compiler flags, and the `default_cpu`
and `default_nice` overrides. Use an available CPU and a permitted nice level,
and match the compiler, CPU, affinity, and priority for comparisons.

Record one run at a time from a clean Git worktree. The history CSV must exist
and may have local changes. Use Ctrl-C to cancel a recording.
