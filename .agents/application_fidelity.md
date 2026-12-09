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

## Targeted characterization (2026-12, starting at `2d4173c`)

The experiments and report are under
`~/AgentData/primordia/numerical-fidelity/phase1b-2d4173c/`. The prior bundle
is now at the sibling `phase1a-608ef1f/`.

- **Test positivity and events separately.** At the application step Zeta
  had negative A on steps 2–5, reaching −0.04508 in an excursion with 886
  negative cells. Matched FP64 Euler reproduced it. Quarter-step Euler and
  two-stage FP64 RKC2 at half the application step gave nonnegative accepted
  endpoints for all five affected presets through the first 12 application
  intervals. This is an empirical result. Euler's sufficient A condition
  depends on the local `B²` term as well as diffusion and feed. Eight
  coarse Zeta steps before shared RK4 preserved an extra local spot at
  t ≈ 224–320. Gamma's trajectory changed after one positive coarse step.
  Fine RK4 and 1 ppm initial perturbations preserved the sampled reference
  events.
- **Qualify endpoint resolution separately from truncation error.** On
  Delta Turing, FP64 Euler and RKC2 with FP32 endpoints froze at one quarter of
  the application step. The production Euler plateau had a nonzero FP64 RHS up to 1.46e−7.
  Full FP64 recovered growth. Existing FP32 RKC2 with four stages at 4× the
  application step recovered onset near the FP64 result for this preset.
  That schedule is a candidate for developed dynamics and requires separate
  sharp-start qualification. In developed Nu, FP64 Euler at dt/1024 reached
  2.2e−10 max error at offset 16. FP32 endpoints gave 4.3e−4 and left
  A unchanged in 97.4% of cells despite a nonzero FP64 update. At offset 8192 the
  two production Euler schedules kept all 28 spots and stayed within
  0.0042 default cells of the FP64 RKC2 centroids. On the RX 6900 XT,
  matched-step FP64 SSBO Euler cost about 2.8×–4.9× the production texture
  kernel at 256²–1024². This measures one implementation's cost per step.
- **Measure spatial phase and hold physical initial data fixed.** A matched
  Xi-rate radial wave propagated at 0.08553, 0.08811 and 0.08875 default
  cells per time unit on 256², 512² and 1024² at the same physical domain.
  At t = 1024 the 256² and 512² fronts lagged 1024² by 3.36 and 0.67 cells. Smooth Nu approached second order. Sharp disc differences
  also depended on how the interface was sampled. The matched Delta noise
  gave similar onset on these grids in FP64, while its single-mode growth
  rate converged toward the continuum. Compare exact lattice equivariance
  on shared schedules separately from directional anisotropy and periodic
  interactions at fixed spacing.
- **Use phenomenon-specific horizons.** Track sharp seeds through t ≈ 512,
  Delta growth and saturation through t ≈ 8000, Nu drift through offset
  8192, and Xi wave phase over several passages. In developed Epsilon,
  perturbations and temporal refinement both caused late divergence.
  Compare late population and activity across independent starts. A small
  same-start ensemble showed a possible coarse-Euler population shift,
  with insufficient evidence to quantify a general tolerance.
