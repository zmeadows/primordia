# Benchmark research

Exploratory findings for redesigning the RDS benchmark around accurate simulated
time per wall-clock second (2026-12). Recommendations here are provisional and
not an adopted specification. Hardware: i5-12600K, RX 6900 XT, Mesa 25.0.7.

## Method

- Model: r = 2, f = 0.0545, k = 0.062, D_A = s^2, D_B = s^2 / 2, existing
  stencil and periodic boundaries. Workloads: 256^2 at s = 1, 4 and 1024^2 at
  s = 1, 4, 8, 16. Grids 256^2 s = 4 and 1024^2 s = 16 crop the same 64x64
  physical units, as do 256^2 s = 1 and 1024^2 s = 4 (256x256 units).
- Every comparison starts from one frozen FP32 state, promoted to FP64 for the
  CPU. The CPU reference used f64(f32(D_A, D_B, f, k)), as `tests/rds_gpu`
  does, so coefficient rounding is not counted as integration error. The GPU
  stencil weights 0.2f and 0.05f both differ from 0.2 and 0.05 by 1.5e-8
  relative, a negligible model difference (estimated, not isolated).
- Metrics: max and RMS of |U1 - U2| for A and B separately, in FP64 over
  logical cells, after rejecting nonfinite states. Tables below quote
  max(A, B) / max(rms A, rms B).
- Timesteps were powers of two (exact in FP32, checkpoint-aligned): RK4
  h0 = min(1/4, 1/s^2), halved per level; Euler dt = 2^-j / s^2, so j = 1 is
  the production 0.5/s^2. Non-dyadic Euler dt = 1/m put n f32(dt) within
  3.6e-6 of t = 64, negligible.

## Initial conditions

- Seeds below a critical size decay to the trivial state A = 1, B = 0. The
  existing 8x8-cell hashed blocks nucleate at s = 1 only: at s >= 4 they are
  2 units or smaller and vanish by t = 64, so its settling procedure gives a
  homogeneous field at larger scales. Discs of radius 3 units also vanished.
  Discs whose cos^2 taper reaches 6 units or more nucleated at s = 1 and 4.
- Candidate seed: 16x16-unit blocks (16s cells) hashed with the existing
  SplitMix64 on block coordinates, seeded when the hash % 4 == 0 (the existing
  mean seed spacing), and only when the block lies wholly inside the grid, so
  the field is periodic. w = 1 for r <= 4 units, cos^2 taper to 0 at r = 8;
  A = 1 - w/2, B = w/4, rounded to FP32. Each grid crops one physical field.
- Development from these seeds under GPU Euler at dt = 0.5/s^2 depends on
  simulated time, not steps: same-domain pairs match to 1-2% in patterned
  fraction (B > 0.05), e.g. 0.497 and 0.491 at t = 500 for 256^2 s = 1 and
  1024^2 s = 4. Patterned fraction ~0.14 at t = 0, 0.32 at 250, 0.50 at 500,
  0.71 at 1000 and 0.80 at 2000-4000 (256x256-unit domains).
- Activity (fraction with max(|dA/dt|, |dB/dt|) > 1e-3) stays 0.14-0.26
  from t = 64 to 500, falls to 0.06-0.11 at 1000 and to 0.000-0.001 by 2000:
  the developed labyrinth is nearly stationary. A t = 4000 control was easier:
  at s = 4 its Euler errors were 3-25x lower than the t = 500 state's; at
  s = 1 its RMS error was 8x lower with a similar maximum. t = 500 was chosen
  as the frozen developed state: half patterned, with advancing ring fronts
  and splitting.
- Sharp versus smooth seeds made no visible or statistical difference after
  t ~ 250. Grid-scale spectral content (|k| > 0.25 cycles/cell) of developed
  fields is ~1e-4 of B variance at s = 1 and ~1e-15 at s >= 4, so at s >= 4
  developed fields excite no stiff modes; the explicit step is still bound by
  stability because FP32 rounding noise excites them.
- Development is well-conditioned: GPU reruns were bitwise identical; a 1-ulp
  seed perturbation stayed <= 8e-7 through t = 1000; FP64 CPU Euler
  development differed from FP32 GPU by 1e-6 to 3e-5 at t = 1000. A developed
  state regenerated on other hardware is therefore a different initial-value
  problem; freeze and identify it by content. Cost: 256k GPU steps to t = 500
  at s = 16 (3.8 s at 1024^2, about 30 s predicted at 4K).
- A 64x64-unit domain (1024^2 s = 16) holds only about four seeds. 4K at
  s = 16 is 240x135 units, with 23 seeds in practice; 2160/(16s) is not an
  integer, so a partial block row stays unseeded and is invaded during
  development.
- A dominant-wavelength diagnostic from the radially averaged spectrum was
  uninformative: the patterned/unpatterned contrast dominates the peak.

## Frozen initial states at full resolution (2026-12)

`just bench-prepare rds` adopted the smooth-seed construction and t = 500
development above for 256^2 and 1024^2 at s = 1 and 4K at s = 1, 4, 8, 16.

- Seeded fields matched an independent NumPy construction bit for bit.
  Seeded fractions were 0.10-0.15 (0.104 at 4K s = 16).
- Patterned fraction (B > 0.05) at t = 500: 0.497 (256^2), 0.513 (1024^2),
  0.503, 0.507, 0.474 and 0.412 (4K s = 1, 4, 8, 16). 4K s = 16 has only 23
  seeds in 120 complete blocks, not the expected 30, and so is less developed;
  its unseeded partial block row was invaded to 0.43. Every state had
  A in [0.28, 1] and B in [0, 0.44].
- Patterned fractions of physical 32x32-unit tiles spanned 0-0.12 to 0.8-0.9
  at every workload, so no field is spatially uniform.
- Regenerating five states on the same GPU and driver reproduced their
  SHA-256 digests. Development took 0.5, 2.2, 7.9 and 30 s at 4K for
  s = 1, 4, 8, 16 (RX 6900 XT).

## RK4 reference convergence

- h0 versus h0/2 differences D0 (max(A, B), worst checkpoint to T = 16):
  developed 7e-11 (s = 1), 1.8e-10 (s = 4, at t = 0.25 only, 3e-13 later),
  3.4e-13 (s = 8), 5e-15 (s = 16); smooth seeds 3e-7, 8.8e-7, 2.7e-9, 5e-12;
  sharp seeds 9e-6, 4e-4, 4.6e-7, 1.2e-8 (all at t <= 1). Above roundoff the
  observed order is 4.0-4.2, or 4.3-5.1 in early stiff transients; it
  approaches 4 from above.
- FP64 floor: differences stop shrinking near 1e-15 max and 1e-16 to 1e-15
  RMS. Developed fields reach it in the first comparison for s >= 8 (after
  t = 0.25) and within two to four halvings at s <= 4; observed orders there
  are meaningless (-3 to 2.8). A policy that requires an
  observed order near 4 rejects these converged references.
- Against independent finer levels (to h0/64), the error of the h0/2 solution
  was <= 0.98 D0/15 and <= 0.08 D0 whenever D0 exceeded about 1e-13. The two
  violations, 1.18x and 198x D0/15, had D0 = 6e-14 and 8e-17: roundoff.
- Large-domain results matched small domains: 1024^2 s = 1 D0 was within 20%
  of 256^2 s = 1. RK4 accuracy at h = 1/s^2 improves with s because h is
  stability-bound while the dynamics are not; reference cost is set by
  stability, not accuracy.
- Measured RK4 cost under concurrent load: 0.44 ms/step at 256^2 and
  11.5-12.3 ms/step at 1024^2 (`cpu_reference.md`: 0.375 and 10.59 alone). A
  concurrent FP64 Euler process at 1024^2 slowed RK4 to 20 ms/step.

## FP32 Euler accuracy

GPU Euler against the RK4 reference, developed states, T = 16, production dt:

| Workload | GPU FP32 | FP64 Euler, same dt | dt = 1/s^2 (GPU) |
| --- | ---: | ---: | ---: |
| 256^2 s = 1 | 6.8e-5 / 1.4e-5 | 6.8e-5 / 1.4e-5 | 1.4e-4 / 2.8e-5 |
| 1024^2 s = 1 | 1.6e-4 / 1.4e-5 | - | 3.2e-4 / 2.8e-5 |
| 1024^2 s = 4 | 6.1e-6 / 8.2e-7 | 2.5e-6 / 7.6e-7 (256^2) | 8.2e-6 / 1.6e-6 |
| 1024^2 s = 8 | 2.9e-5 / 4.4e-6 | 8.7e-7 / 2.0e-7 | 6.2e-6 / 4.9e-7 |
| 1024^2 s = 16 | 1.1e-4 / 3.2e-5 | 1.5e-7 / 4.7e-8 | 4.0e-5 / 3.9e-6 |

- Temporal error at fixed dt s^2 scales as 1/s^2; FP32 error grows with the
  step count, roughly N^0.8-1 rather than sqrt(N), so it rises when dt is
  halved. They cross near s = 2-4 at the production dt. At s >= 8 more than
  97% of the production error is FP32, and every halving increased it; the
  minimum lies at the largest stable dt. At s = 1 the GPU minimum is about
  5e-6 / 1.7e-6 at dt = 1/32, rising to 4e-5 at 1/256.
- Euler stayed stable and accurate at dt s^2 = 1.23 (s = 4, 8) and 1.2488
  (s = 16), the latter giving 1.7e-5 / 2.0e-6 at T = 16, against 1.1e-4 at the
  production dt. The reaction Jacobian (about -0.25 on A) shrinks this margin
  at small s; dt s^2 > 1 was not tried at s = 1.
- Seeded states have larger temporal error: smooth seeds at the production dt
  gave 3.2e-3 / 8e-4 at s = 1 and 2.2e-4 / 4.9e-5 at s = 4 (1024^2); sharp
  seeds gave 2.8e-2 at s = 1, t = 1.
- Max errors grew 1.0-2.7x from 256^2 to 1024^2 (16x area) at equal s; RMS
  changed by at most 1.2x. At 4K s = 1 they did not grow further (see full
  resolution below).
- Errors concentrate on advancing fronts. Over T = 16 developed states change
  by 3.4-5.0e-2 max and 1.2-1.3e-2 RMS. With B displayed over [0, 0.45], one
  8-bit gray level is 1.8e-3, so the standard and strict tiers lie below one
  level; no perceptual testing was done.
- GPU throughput: 15.5 us/step at 1024^2; the removed batch benchmark's
  recorded 4K figure, 71,000 MCUPS, gives 117 us/step, so production dt at s = 16 advances about 16.7
  time units/s at 4K, against about 42 at dt = 1.25/s^2.

Smooth-seeded states needed 2^-4/s^2 at s = 1 for standard, and no
investigated dt met strict to T = 64 at s = 1 or 4.

## Comparison horizon

- Developed states: errors grow about linearly with t (x6-12 from t = 1 to
  16; max x3-7 and RMS x3-4 from 16 to 64), and the final checkpoint was
  always the worst. Front displacement drives the growth. A single localized
  splitting event set the t = 64 maximum at 256^2 s = 1 (7x its t = 16 value).
- Seeded states: the worst checkpoint is t = 1-4, 1.2-1.7x the t = 16 value;
  sharp seeds peak at t <= 1, 11-54x the final, an early-transient effect.
- At T = 64 rather than 16, the largest strict-passing dt fell by up to two
  halvings and the reference cost quadrupled.
- t = 0.25 is unreachable for Euler at dt = 0.5 (s = 1), and its developed
  errors were tiny.

## Provisional recommendations

- Workload: the frozen t = 500 developed state above as the only IC class;
  seeded and sharp variants measure seed transients rather than sustained
  dynamics. Identify workloads by IC definition and a content hash of the
  frozen FP32 state.
- Horizon T = 16 with checkpoints t = 1, 4, 16; keep max and RMS per field.
- Default target standard; strict optional, mainly measuring FP32
  accumulation at high s; relaxed adds nothing for Euler.
- Reference (superseded; see FP64 references below): RK4 at
  h0 = min(1/4, 1/s^2) and h0/2 to T = 16, storing the h0/2 solution, not an
  extrapolation. Accept when the raw difference at every
  checkpoint is below the strict budget (1e-5 max, 1e-6 RMS); target strict
  from the start, since it cost nothing extra here. Otherwise add h0/4,
  require 3.5 <= p <= 5.5 and D1/15 within budget, and stop with an error
  after four levels. Treat differences below about 1e-13 as roundoff without
  an order check, and fail on nonfinite values.
- T = 64 would quadruple the reference cost (about 110 min for the four 4K
  workloads), and a third level would add about 64 min.

## FP64 references (2026-12)

`just bench-reference rds` adopted RK4 from h0 = 1/s^2 with direct
successive-solution acceptance at 1e-5 max and 1e-6 RMS per field and
checkpoint, without order checks or extrapolation (`references.odin`).

- 256^2 and 1024^2 at s = 1 accepted h = 1/2 against h = 1: max differences
  0.3-2.5e-8, RMS 0.3-2.3e-9, worst at t = 16, about 400x within budget.
  1024^2 exceeded 256^2 by at most 17%.
- With temporarily tightened budgets, 256^2 differences fell 19-20x per
  halving (max 2.2e-8, 1.1e-9, 6.1e-11 at h = 1/2, 1/4, 1/8), order about 4.3.
- An independent NumPy RK4 from the promoted state reproduced the stored
  checkpoints to 2.2e-16; a fresh CPU simulation and regeneration reproduced
  them bit for bit on this machine.
- Plain FP64 summation of a constant 4K difference field gave RMS with 7e-12
  relative error; compensated summation is unnecessary.
- Unpinned RK4 took 12-13 ms/step at 1024^2, against 10.6 pinned.
- All four 4K references accepted h = 1/(2 s^2), as predicted. Worst
  differences (max / RMS over fields and checkpoints): 2.7e-8 / 2.2e-9 at
  s = 1, 4.3e-13 / 4.2e-14 at s = 4, 4.7e-15 / 2.9e-16 at s = 8 and
  8.9e-15 / 1.7e-15 at s = 16. Generation took 6.5, 83, 318 and 1269 s
  (28 min, sequential, with brief GPU evaluations running alongside), about
  103 ms per 4K RK4 step; each file is 379.7 MiB.

## Euler accuracy at full resolution (2026-12)

`just bench-accuracy rds` (`accuracy.odin`) on the frozen states against the
stored references, with exact checkpoint schedules: candidates 1.1875/s^2
(95% of the 1.25/s^2 diffusion bound) down to 2^-6/s^2. Worst over
checkpoints, max(A, B) max / RMS; RX 6900 XT, Mesa 25.0.7:

| Workload | Production 0.5/s^2 | 1.1875/s^2 | Lowest max (dt s^2) |
| --- | ---: | ---: | ---: |
| 256^2 s = 1 | 6.8e-5 / 1.4e-5 | 1.6e-4 / 3.2e-5 | 5.5e-6 / 1.7e-6 (2^-5) |
| 1024^2 s = 1 | 1.6e-4 / 1.4e-5 | 3.7e-4 / 3.2e-5 | 1.0e-5 / 1.7e-6 (2^-5) |
| 4K s = 1 | 1.6e-4 / 1.4e-5 | 3.7e-4 / 3.2e-5 | 1.0e-5 / 1.7e-6 (2^-5) |
| 4K s = 4 | 7.2e-6 / 9.5e-7 | 1.0e-5 / 1.9e-6 | 6.4e-6 / 1.2e-6 (0.75) |
| 4K s = 8 | 2.9e-5 / 3.8e-6 | 6.6e-6 / 5.5e-7 | 6.6e-6 / 5.5e-7 (1.1875) |
| 4K s = 16 | 1.0e-4 / 2.4e-5 | 3.9e-5 / 4.3e-6 | 3.8e-5 / 5.9e-6 (0.75) |

- Selected (largest passing candidate): relaxed and standard 1.1875/s^2 at
  all six workloads, with standard ratios (worst error / threshold) of at
  most 0.37; strict 0.25/s^2 at s = 1 (ratio 0.70-0.79) and 1.1875/s^2 at
  s = 4, 8, 16 (0.19, 0.07, 0.43). The production timestep fails strict at
  s = 1 (A RMS 1.4e-5, ratio 1.40-1.59) and at 4K s = 16 (A RMS 2.4e-5, max
  1.04e-4), and meets it at s = 4 and 8. Every selection lay at least 21%
  inside its thresholds. The only result marked near a threshold was
  0.375/s^2 at 256^2 (strict ratio 1.04), the candidate before the strict
  selection, which other FP32 arithmetic could plausibly select.
- Standard is stability-limited everywhere, confirming the exploratory
  result; strict binds by temporal error at s = 1 only. At s = 1 errors fall
  about linearly with dt to 2^-4/s^2, reach their minimum at 2^-5 and rise at
  2^-6.
- At s >= 4 FP32 accumulation dominates: below the error minimum each halving
  about doubles the error, so it grows about linearly with the step count.
  Smaller timesteps fail tiers the larger ones pass: 2^-4/s^2 fails strict at
  s = 4, 1/8 fails strict at s = 8, 2^-6 fails standard at s = 8, and 2^-4 and
  below fail standard at s = 16 (1.8e-4 RMS at 2^-4). FP64 CPU Euler on the
  same s = 16 schedules (temporary) gave 2.1e-7 / 4.7e-8 at the production dt
  and 5.0e-7 / 1.1e-7 at 1.1875/s^2, so 99% or more of the GPU error there is
  FP32 (assuming the two contributions add). These are observations
  on this GPU, not an established precision floor.
- Error is not monotonic in dt near the top: at s = 4, 0.75/s^2 beat both
  1.1875 and 0.5 on max error; at s = 16, 0.75 had the lowest max but a
  higher RMS than 1.1875. The search therefore evaluates every candidate down
  to the first pass and assumes no ordering.
- Domain size: 1024^2 and 4K at s = 1 have identical maxima (1.587e-4
  production, 3.679e-4 at 1.1875) in the same cell (183, 896), inside the
  physical crop the two states share; 4K adds more large-error cells but none
  larger, and RMS agrees to 1%. The exploratory 4K s = 16 extrapolation
  (1.5-3e-4 production max) overestimated: 1.04e-4 measured, against 1.1e-4
  at 1024^2 s = 16, a different 64x64-unit field.
- 1.1875/s^2 stayed stable to T = 16 at every workload, including s = 1 where
  the reaction Jacobian narrows the margin. Temporary checks at 4K s = 8:
  2/s^2 became nonfinite by t = 4 (reported numerically invalid); 1.3/s^2
  stayed finite with 7e17 error at t = 16 (an accuracy failure).
- Repeated evaluations were bitwise identical on this GPU and driver.
- Step counts to T = 16 at the standard selection: 15 instead of 32 at s = 1
  and 217, 863, 3450 instead of 512, 2048, 8192 at s = 4, 8, 16 (2.1-2.4x
  fewer); strict at s = 1 needs 64.

## Open questions

- Cross-driver or cross-GPU reproducibility of the developed state and of FP32
  errors is untested.
- The FP32 accumulation mechanism (update stagnation against A ~ 1, stencil
  cancellation, rounding bias) was not isolated.
- Nonlinear stability of Euler at dt s^2 > 1 was tested only on developed
  fields to T <= 64 (T = 16 at s = 1).
