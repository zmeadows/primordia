# Benchmarking

Just 1.40 could leave sampling running after SIGTERM to the launcher alone.
Publishing in a subsequent recipe prevents that interrupted invocation from
updating history even if the child finishes (`1c11cea`).

## GPU measurement findings (RX 6900 XT, Mesa 25.0.7 radeonsi, 2026-12)

- Restoring a fixed state with `sim_write_state` before every batch idled the
  GPU during the upload. Under automatic DPM (`power_dpm_force_performance_level`
  = auto), the shader clock then varied between about 1600 and 2600 MHz, and
  large-grid batches became bimodal and up to 11% slower. Evolving one
  continuous trajectory gave 0.1% MAD. Desktop use during a run also produced
  multi-percent outliers.
- Throughput depends slightly on the state: it fell by 1-2% at 1024x1024 as
  patterns developed from the seeds. The hashed-block workload reaches a
  statistically stationary pattern after about 10,000 steps at every grid size,
  so the benchmark settles before warmup.
- Batch length affects both metrics. Uncalibrated 16-step batches changed GPU
  MCUPS by +4% on three large grids and by -31% on 1920x1080, plausibly through
  clock changes during the sync gaps. Wall MCUPS rose 1-2% from 50 ms to
  100 ms batches as the per-batch synchronization cost was amortized. Quick and
  recorded modes therefore share the 100 ms batch target.
- Pinning the process to one CPU with `taskset`, with or without `nice -10`, left
  GPU MCUPS unchanged and lowered wall MCUPS by up to 3.5% at 256x256, without
  reducing dispersion. The benchmark recipes no longer set affinity or priority.
