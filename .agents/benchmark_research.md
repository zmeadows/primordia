# Accuracy benchmark design

Measurements from December 2026 used an i5-12600K and RX 6900 XT with Mesa 25.0.7 radeonsi.
The earliest sweeps used additional small workloads. The current workload, candidate, tier and
cache definitions live under [benchmarks/rds](../benchmarks/rds/), and the timing contract is
in [benchmarking](benchmarking.md).

## Frozen initial-value problems

- Seed size must scale in physical units. The old 8×8-cell blocks vanished by t = 64 at s ≥ 4,
  and discs of radius 3 physical units also decayed in the tested cases. A flat core to radius
  4 with a cosine-squared taper to 8, in hashed 16×16-unit blocks, nucleated at s = 1 and 4.
  Omit partial seed blocks at periodic edges. At 4K s = 16 the 240×135-unit domain had 23
  seeds and a partly invaded unseeded row. Its t = 500 patterned fraction was 0.412 versus
  0.474–0.513 elsewhere.
- Develop with Euler at (0.5/s^2) by simulated time. At t = 500 the fields retained moving and
  splitting fronts, with B > 0.05 on about half of a 256×256-unit domain and activity
  0.14–0.26 through t = 64–500 (fraction with max absolute slope > 1e-3). At t ≥ 2000 activity
  was at most 0.001. The t = 4000 control made Euler errors 3–25× smaller at s = 4. Sharp and
  smooth starts looked similar after t ≈ 250. Radially averaged spectral peaks reflected
  patterned/unpatterned contrast and did not give a useful wavelength.
- Grid-scale frequencies above 0.25 cycles/cell held about 1e-4 of B variance at s = 1 and
  1e-15 at s ≥ 4 after development. FP32 arithmetic can still excite stiff modes. A seed
  perturbed by 1 ULP stayed within 8e-7 through t = 1000, and FP64 CPU versus FP32 GPU
  development differed by 1e-6–3e-5 then. Same-driver reruns were bitwise repeatable on the
  tested states. Cross-driver regeneration is unqualified. Keep the frozen payload and digest
  when changing hardware.
- Compare at t = 1, 4, 16. On developed states the error grew with front displacement and the
  last checkpoint was worst. Sharp and smooth starts peaked earlier (t ≤ 1 and t = 1–4
  respectively). At T = 64 a localized splitting event drove the 256² s = 1 max to 7× its t =
  16 value. That horizon reduced the strict timestep by up to two halvings and quadrupled
  reference cost. The benchmark samples sustained dynamics and leaves seed transients to
  supplemental comparisons.

## FP64 reference policy

Promote the frozen FP32 state and exact rounded model rates to FP64. This removes coefficient
conversion from the measured integration error. The two FP32 stencil weights share a relative
rounding of +1.49e-8, a small uniform scaling in exact arithmetic before operation rounding.

Start RK4 at (h_0=1/s^2), halve, and accept successive agreement within 1e-5 max and 1e-6 RMS
per field and checkpoint. Independent exploratory refinements to (h_0/64) found the finer
solution within (0.98 D_0/15) when the coarse/fine max difference (D_0) exceeded about 1e-13.
The two violations were already at small differences (6e-14 and 8e-17). Requiring an observed
fourth-order slope would reject already converged cases, since differences flatten near 1e-15
max and 1e-16–1e-15 RMS. The adopted criterion uses direct agreement, without extrapolation.
Ordinary FP64 RMS summation had 7e-12 relative error on a constant 4K difference field.

All frozen workloads accepted (h_0/2). Worst 4K max differences at s = 1, 4, 8, 16 were
2.7e-8, 4.3e-13, 4.7e-15 and 8.9e-15. An independent NumPy RK4 solve reproduced the stored
checkpoints within 2.2e-16. Stability sets the cost of reference generation at large s. The
four 4K files took 6.5, 83, 318 and 1269 s sequentially and occupy 379.7 MiB each.
[CPU reference](cpu_reference.md) records why concurrent large RK4 jobs are a poor shortcut on
the tested CPU.

## Euler accuracy and precision

- On the six developed workloads, standard and relaxed selected (1.1875/s^2), 95% of the
  diffusion-only bound. Strict selected 0.25 at s = 1 and the same ceiling at higher s. The
  256² s = 1 candidate 0.375 had strict error ratio 1.04 in the original sweep, close enough
  to be sensitive to arithmetic and reference uncertainty. The opposite-pair stencil retained
  these selections on radeonsi. Numerical stability of larger steps was only probed on
  developed fields through T ≤ 64 (T = 16 at s = 1). At 4K s = 8, (2/s^2) became nonfinite by
  t = 4 and (1.3/s^2) was finite with error about 7e17 at t = 16.
- At s = 1, temporal error falls with dt until the FP32 minimum near (1/32), then grows. On
  high-s fields the small-step error grew approximately as (N^{0.8–1}) with step count. At 4K
  s = 16, original Euler at (0.5/s^2) gave 1.04e-4 max and 2.4e-5 RMS, versus 2.1e-7 and
  4.7e-8 for FP64 Euler on the same schedule. The errors need not add independently. The
  minimum is nonmonotonic near the stability ceiling, and smaller dt failed tiers larger dt
  passed. [Euler arithmetic](optimization_research.md#euler-arithmetic) isolates coherent
  storage-rounding bias and the distinct stencil cancellation.
- Seed transients can dominate the temporal error. At (0.5/s^2), smooth seeds gave 3.2e-3 max
  at s = 1 and 2.2e-4 at s = 4 on 1024², and a sharp seed gave 2.8e-2 at t = 1 on the s = 1
  case. Domain size alone is an unreliable predictor of maxima. At s = 1 the 1024² and 4K
  trials shared their peak-error cell, with RMS agreeing within 1%. One grayscale level
  corresponds to about 1.8e-3 if B is displayed over [0, 0.45]. No perceptual test established
  an accuracy tier.

## Why queue GPU-restored trajectories

With automatic DPM on this RX 6900 XT, uploading each state left the GPU idle and produced
bimodal timing, with clock swings around 1600–2600 MHz and large-grid batches up to 11%
slower. Continuous integration gave low MAD but its cost changed 1–2% as the 1024² state
developed. Fixed-horizon GPU-resident resets preserve the problem.

Finishing each trajectory instead of queueing them slowed short 256² and 1024² GPU steps
1.46–1.57× and wall rates 2.0–6.1× (150–200 µs round trip). At 4K s = 1 it raised the clock
and sped up GPU steps 4–6%. At 4K s = 16, with 0.4–1 s trajectories, the methods agreed within
1%. Queued per-step times were within 3% of continuous integration. Timestamp pairs agreed
with elapsed queries within 0.1 µs, and omitting queries altered wall time by under 0.5%. The
benchmark leaves affinity and scheduling priority alone. Pinning to one CPU in the old batch
benchmark reduced 256² wall throughput by up to 3.5% without reducing dispersion.

On the same setup a restore took about 1.6 µs at 256², 16 µs at 1024² and 175–211 µs at 4K. It
consumed about 5.6% and 10.7% of the GPU interval at 256² and 4K s = 1 for the standard Euler
selection, and under 1% at s ≥ 4. A 2× faster integrator could spend about 19% on restores at
4K s = 1. Copy traffic at 4K was estimated near 760 GB/s. Check copy correctness and timing on
a new driver. [Restore synchronization](benchmarking.md#restoration-and-opengl)

See [visualization](visualization.md#interactive-integration) for the separate application
Euler timestep and its long-horizon limitations. The original data, early sweeps, seed
construction, reference experiments and measurement variants are in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/benchmark_research.md`.
