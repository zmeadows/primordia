# Application fidelity

## Broad characterization (2026-12, `608ef1f`)

All 18 preset defaults were run with the application Euler timestep `dt = 1/(1+D_max)`
and `dt/4`, using matching realized times and the original seeds. Samples were finite
through t ≈ 8192, or ≈ 16384 for both Deltas, Iota, Pi, Rho and Sigma. These are
fixed-grid trajectories on RX 6900 XT with Mesa 25.0.7 radeonsi.

- **Sharp starts can violate positivity at the application step.** At the worst early
  step, Gamma, Delta Hexagonal, Zeta, Iota and Xi had 441, 33, 886, 491 and 3511
  negative A cells, respectively. Zeta reached A = −0.04508 on step three, t ≈ 1.766.
  FP64 Euler evaluated from the preceding realized GPU field reproduces the negative
  update. For A the Euler center weight is `1-dt*(D_A+B²+f)` for exact stencil
  weights. After the initial reaction raises B, that weight can be negative and its
  contribution can exceed the nonnegative neighbor and feed inflow. The semidiscrete
  RHS points inward at A = 0 for nonnegative neighbors. FP64 RK4 at dt/16 and dt/32
  agrees within 6.5e-8 max across affected checkpoints and gives positive A there.
  Euler dt/4 gave nonnegative A at the first eight whole-step checkpoints. B above
  one also occurs in the reference and is a distinct property of the model.
- **Turing onset can be lost to endpoint rounding.** The equilibrium-noise Delta
  has a stable spatially uniform mode and a fastest lattice growth rate of about
  0.001798. At t ≈ 4096, B standard deviation was 0.0261 for application Euler and
  0.0739 for FP64 RK4. The GPU dt/4 field was bitwise unchanged from the t ≈ 256
  snapshot through ≈ 16384, at 1.67e-5 B standard deviation with nonzero FP64 RHS.
  FP64 Euler at the same dt/4 formed the lattice. The same FP64 update narrowed to
  FP32 at every endpoint froze near 1.68e-5. That reproduces the loss of instability
  independently of FP32 RHS arithmetic. FP64 RK4 dt/2 versus dt/4 agreed within
  6.4e-9 max at the sampled checkpoints from t ≈ 64 through ≈ 16384. The default step
  develops a lattice with delayed onset and different spot placement.
- **State regime matters.** Across all presets and t ≈ 1, 4 and 16, the largest
  application GPU vs matched FP64 Euler difference was 2.8e-7 max from initialization,
  against temporal errors up to 0.139. From common developed fields the corresponding
  maxima were 1.1e-6 and 0.00250. For developed Nu at offset 16, shrinking dt through
  `dt/1024` lowered unrounded Euler max error to 2.2e-10 while GPU max error rose
  from 5.6e-7 to 4.3e-4. FP64 arithmetic with FP32 endpoint rounding reproduced that
  increase. Separate FP64 conversion controls on nine presets gave up to 2.1e-5
  max from model rounding at t ≈ 256, versus 3.9e-7 from initial-field conversion.
  These scales are specific to the measured windows and states.
- **Measure events and local differences as well as field norms.** Nu kept 28
  thresholded spots through t ≈ 8192 on both schedules. At t ≈ 256, Zeta differed
  by 0.440 max B while 99% of cells differed by less than 0.00482, and the B > 0.15
  component count was 25 versus 23 (area ≥ 8 cells). A 1e-6 perturbation at the same
  start hardly changed the t ≈ 256 field. From common developed Epsilon and Xi
  states, the same size perturbation eventually produced B RMS differences of the
  same order as timestep changes. Lyapunov exponents and ensemble statistics remain
  unmeasured. The late Gamma samples showed localized stripe motion and near-static
  regions.
- **Symmetry and spatial accuracy need separate controls.** Beta, Kappa and Mu
  preserved exact lattice symmetry through t ≈ 8192 on both Euler schedules. A
  perturbation of developed Beta broke that symmetry over longer evolution.
  Fixed Euler and fixed RKC2 were bitwise equivariant in the sampled transformed
  Beta, Iota and Xi fields. At offset 128, independently adaptive Beta, Iota and Pi
  also happened to choose identical schedules and matched their fixed replays.
  [Earlier reduction-sensitive controls](rkc2_research.md#spatial-symmetry-and-adaptive-reductions)
  show why this need not generalize. A physically matched smooth Nu transient on
  128²/256²/512² had near-second-order spatial differences with much smaller time
  refinement differences. A doubled domain at fixed spacing gave negligible
  central differences for that isolated transient. The nine-point symbol has
  isotropic leading error and directional splitting at higher order.

Phase 1B can use the sharp-start positivity fixtures, Delta noise growth and
stall, Nu slow drift, Zeta localized events, and Xi rotation and wave propagation
as distinct diagnostics. Hold the sampled physical initial-value problem fixed
when refining space. Preserve exact realized fields for temporal controls.
