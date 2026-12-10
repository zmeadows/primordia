# CPU reference

## Shared homogeneous equilibria

- The supported feed and kill inputs are zero or normal nonnegative FP64
  values. The shared calculation forms `z = (f+k) * ((f+k)/f)` and uses the
  rationalized smaller A root. Valid positive roots remain normal down to
  the smallest supported feed. The near-fold calculation scales the
  discriminant by a power of two and retains the rounding error of `f+k`
  to distinguish the branches and detect when they cease to exist.
- At small `z`, the larger A root can round to `1`. With zero kill the
  higher B root can also round to `1`. The rounded concentrations can lose
  the small gap to `1` even when both concentrations are accurate in relative
  terms. Judge the A residual against the feed and reaction terms, and account
  for the conditioning of `1-A` if scaling by the net feed. GPU rates and
  concentrations retain their existing FP32 limits.

## RK4 convergence (2026-12)

- `rk4_nonlinear_convergence` approaches order 4 from above: the step triples
  {4, 8, 16}, {8, 16, 32}, {16, 32, 64} and {32, 64, 128} to T = 4 give A
  orders of 4.41, 4.20, 4.10 and 4.05. B was within 0.013 of A for the last
  three and was not recorded for the first. The {8, 16, 32} differences
  match an independent NumPy implementation to five significant digits.
- Each temporary fault lowered the observed order to 0.8-3.2 and failed the
  test: a middle-stage weight of 1, a skipped Y2 halo refresh, Y3 built with
  dt/2, k2 evaluated at U, and dt/6.001 in the final pass. A self-convergence
  test cannot detect a method that is fourth-order accurate for the wrong
  right-hand side, which the analytical tests independently check.

## RK4 throughput (i5-12600K, one P-core, release flags, 2026-12)

Measured with a temporary program, `taskset -c 2` and `nice -10`, 15 samples of
about 1 s each after 2 s of warmup. MAD was at most 0.3%.

| Grid | RK4 ms/step | Euler ms/step | RK4 / Euler |
| --- | ---: | ---: | ---: |
| 256x256 | 0.375 | 0.054 | 7.0 |
| 1024x1024 | 10.59 | 1.30 | 8.2 |
| 3840x2160 | 101.0 | 14.6 | 6.9 |

- At 4K, s = 16 measured 101.2 ms per step. State dependence was not isolated.
- Both kernels vectorize with AVX2. RK4 costs about seven Euler steps rather
  than four because its passes stream 6-8 arrays each, against 4 for Euler. On
  large grids, both reach an estimated 27 GB/s of DRAM traffic.
- Independent RK4 processes on separate P-cores barely raise aggregate
  throughput beyond the L3: 3 and 6 concurrent processes gave 1.13x and 1.22x
  at 3840x2160 and about 1.0x at 1024x1024, but 2.8x with 3 processes at
  256x256. Each concurrent 4K run takes longer and the aggregate gain is
  small. These results suggest limited gains from threading the current
  large-grid kernels. Cache blocking across stages was untested.

The original measurement note is in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/cpu_reference.md`.
