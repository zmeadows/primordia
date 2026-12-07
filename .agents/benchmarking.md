# Benchmarking

Just 1.40 could leave sampling running after SIGTERM to the launcher alone.
Publishing in a subsequent recipe prevents that interrupted invocation from
updating history even if the child finishes (`1c11cea`).

Hardware for all findings: RX 6900 XT, Mesa 25.0.7 radeonsi, i5-12600K, with
automatic DPM (`power_dpm_force_performance_level` = auto).

## Legacy batch benchmark (`just bench rds`, `main.odin`)

These describe the continuous-trajectory benchmark that the fixed-horizon
measurement below is to replace.

- Restoring a fixed state with `sim_write_state` before every batch idled the
  GPU during the upload. The shader clock then varied between about 1600 and
  2600 MHz, and large-grid batches became bimodal and up to 11% slower.
  Evolving one continuous trajectory gave 0.1% MAD. Desktop use during a run
  also produced multi-percent outliers.
- Throughput depends slightly on the state: it fell by 1-2% at 1024x1024 as
  patterns developed from the seeds, so that benchmark settles first.
- Batch length affects both metrics. Uncalibrated 16-step batches changed GPU
  MCUPS by +4% on three large grids and by -31% on 1920x1080, plausibly through
  clock changes during the sync gaps. Wall MCUPS rose 1-2% from 50 ms to
  100 ms batches as the per-batch synchronization cost was amortized.
- Pinning the process to one CPU with `taskset`, with or without `nice -10`, left
  GPU MCUPS unchanged and lowered wall MCUPS by up to 3.5% at 256x256, without
  reducing dispersion. The benchmark recipes set neither.

## Fixed-horizon performance (`just bench-performance rds`, 2026-12)

`performance.odin` times complete trajectories from the frozen state to
t = 16, restoring the state with a GPU texture copy. Measured with the desktop
session running (sporadic 0-6% GPU busy when otherwise idle).

- Synchronizing after every trajectory (restore, `glFinish`, time one
  trajectory) is distorted by clock management whenever trajectories are short.
  At 256^2 and 1024^2 the GPU idled most of the time and the shader clock stayed
  near 1560-1600 MHz instead of 2270-2570; GPU time per step rose 1.46-1.57x,
  and with a host round trip of about 150-200 us per trajectory, wall rates were
  2.0-6.1x below queued trajectories. At 4K s = 1 the idle gaps instead raised
  the clock (about 2350 against 2246 MHz) and trajectories ran 4-6% faster on
  the GPU than queued or continuous integration. At 4K s = 16 (0.4-1 s
  trajectories) every method agreed within 1%.
- Queuing about 100 ms of trajectories per synchronization, each with its own
  GPU restore, matched continuous integration per step within 3%. Compare per
  step, not per simulated time: shortened checkpoint steps lower the mean dt.
- Timestamp pairs and `TIME_ELAPSED` gave identical intervals (within 0.1 us).
  Omitting queries changed wall time by under 0.5%. Integration ran at the same
  speed with and without a preceding restore copy, within 2%.
- The restore copy takes about 3 us at 256^2, 16 us at 1024^2 and 175-215 us at
  4K: 2-11% of the GPU interval at s = 1 (10.7% for 15-step trajectories at 4K)
  and under 1% at s >= 4. The reset-inclusive wall rate therefore understates
  s = 1 speedups: 2.00x wall against 2.14x integration-only GPU at 4K s = 1.
  Wall time per 100 ms sample was 1-2% above the reset-inclusive GPU interval.
- Per-sample rates were unimodal, within -2.8% and +2.2% of the median, with
  0.02-0.35% MAD; GPU-resident restoration removed the legacy bimodality.
  Quick and recorded medians agreed within 0.5%. During sampling the shader
  clock held near 2570 MHz at 256^2, 2265 at 1024^2 and 2222 at 4K.
