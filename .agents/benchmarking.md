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

## Fixed-horizon performance protocol (`performance.odin`)

The adopted methodology of `just bench-performance rds`; the source is
authoritative for details.

- Configurations: per workload and tier, the production timestep and the
  largest candidate meeting the tier, both evaluated afresh by the accuracy
  search; identical configurations are measured once. Only numerically valid
  evaluations are measured; a failing production timestep is measured for
  diagnosis and excluded from speedups.
- Trajectory: restore the frozen state into the simulation's current texture
  (`glMemoryBarrier(ALL_BARRIER_BITS)`, `glCopyImageSubData` from a
  benchmark-only immutable RG32F texture), then submit the accuracy
  evaluation's exact Euler schedule from t = 0 to 16, without readbacks.
- Sample: `glFinish`; start the wall clock; timestamp; K trajectories, each
  with a timestamp after its restore and after its last step; `glFinish`; stop
  the wall clock; check `glGetError`; read the timestamps. K is calibrated
  during warmup toward 100 ms of wall time (1 for longer trajectories, at most
  4096) and then fixed.
- Metrics per sample, median and MAD over samples: wall-clock efficiency
  K * 16 / wall time, which includes the K restores and one synchronization;
  GPU integration efficiency K * 16 / summed integration intervals. The
  non-integration GPU fraction is the rest of the GPU interval (restores,
  barriers, gaps). The two efficiencies answer different questions: practical
  throughput of this benchmark loop versus the integration work alone, and
  the latter may include GPU idle time during submission.
- Fixed-overhead bias: each trajectory pays one full-field copy (measured
  1.6 us at 256^2, about 16 us at 1024^2, 175-211 us at 4K), the cost of about
  one Euler step. Its share of wall time grows as integrators get faster: 5.6%
  and 10.7% for tuned Euler at 256^2 and 4K s = 1, under 1% at s >= 4, and,
  for example, about 19% at 4K s = 1 for an integrator twice as fast as tuned
  Euler. Compare faster integrators on GPU integration efficiency as well.
- Warmup and sampling: quick 0.5 s warmup, at least 2 s timed wall time and 3
  samples; recorded 2 s, 10 s and 5.
- Counters exist only for valid evaluations, which complete the horizon:
  accepted and rejected steps, full-field RHS evaluations, mean and maximum
  stages per attempted step (Euler: steps, 0, steps, 1, 1). An invalid
  evaluation records the steps executed before it stopped, the checkpoints
  compared and the failure.
- Errors: preparation calls that can fail at run time (reset texture, query
  creation) use `gl.impl_*` with an immediate `impl_GetError` check, as the
  simulation does, because the binding's debug wrappers clear errors after
  every call. Calls in the timed loop use the wrappers: release builds detect
  their errors after each sample; debug builds print them at the failing call
  and continue, as for `sim_integrate`.
- Synchronization of the restore copy is not fully specified. OpenGL 4.6
  section 7.13.2 synchronizes API commands with each other implicitly but not
  shader image stores, and no barrier bit lists `CopyImageSubData`;
  `TEXTURE_UPDATE_BARRIER_BIT` lists `CopyTex*`, and `ALL_BARRIER_BITS` covers
  only the listed operations. Mesa 25.0.7 maps `TEXTURE_UPDATE_BARRIER_BIT` to
  texture updates including blit destinations, which is how it implements the
  copy, and radeonsi synchronizes its copies itself. The reset texture's
  creation (`TextureSubImage2D`, then a copy) involves only API commands. The
  copy into the current texture is bit-exact on radeonsi; validate it on
  NVIDIA before trusting other drivers. A compute-shader copy guarded only by
  `SHADER_IMAGE_ACCESS` and `TEXTURE_FETCH` barriers would be fully specified;
  it was bit-exact too, but 20% faster at 256^2 and 9% slower at 4K, so it was
  not adopted without evidence of a driver problem.

## Fixed-horizon experimental findings (2026-12)

Measured with the desktop session running (sporadic 0-6% GPU busy when
otherwise idle). A run during which another application started gave 256^2
rates 1.5-2.5% above a repeat on the idle desktop.

- Synchronizing after every trajectory (restore, `glFinish`, time one
  trajectory) is distorted by clock management whenever trajectories are short.
  At 256^2 and 1024^2 the GPU idled most of the time and the shader clock stayed
  near 1560-1600 MHz instead of 2270-2570; GPU time per step rose 1.46-1.57x,
  and with a host round trip of about 150-200 us per trajectory, wall rates were
  2.0-6.1x below queued trajectories. At 4K s = 1 the idle gaps instead raised
  the clock (about 2350 against 2246 MHz) and trajectories ran 4-6% faster on
  the GPU than queued or continuous integration. At 4K s = 16 (0.4-1 s
  trajectories) every method agreed within 1%.
- Queued trajectories matched continuous integration per step within 3%.
  Compare per step, not per simulated time: shortened checkpoint steps lower
  the mean dt.
- Timestamp pairs and `TIME_ELAPSED` gave identical intervals (within 0.1 us).
  Omitting queries changed wall time by under 0.5%. Integration ran at the same
  speed with and without a preceding restore copy, within 2%.
- Without restores the non-integration GPU fraction fell to 0.00-0.16%, so the
  timestamps isolate the integration and the fraction is essentially the copy.
  The barrier did not matter: all bits, the texture-update bit alone and no
  barrier gave the same rates and bit-exact states. At 4K the copy reads and
  writes about 760 GB/s, so a different copy mechanism is unlikely to remove
  much of it. Wall time per 100 ms sample was 1-2% above the GPU interval.
- Per-sample rates were unimodal, within -2.8% and +2.2% of the median, with
  0.02-0.54% MAD; GPU-resident restoration removed the legacy bimodality.
  Quick and recorded medians, and repeated recorded runs, agreed within 0.5%.
  During sampling the shader clock held near 2570 MHz at 256^2, 2265 at
  1024^2 and 2222 at 4K.
