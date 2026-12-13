# RKC2 numerics and GPU execution

The solver uses the classical damped second-order Runge–Kutta–Chebyshev method (RKC2) with
damping ε = 2/13. Fixed and adaptive integration use **formulation C** below. The application
uses Euler. [GPU implementation](../src/rds/gpu/) and
[benchmark selection](../benchmarks/rds/accuracy.odin) define current behavior. Numerical and
timing observations below describe the stated controls, primarily on RX 6900 XT with Mesa
25.0.7 radeonsi and LLVM 19.1.7.

The full research, including derivations, reference scripts' procedures, exact fixtures,
per-field tables and the implementation sequence, is in
`git show 708e34f1c56bfbfec4626c69993ca803f69f2d1f:.agents/rkc2_research.md`. The original
Phase 1A covers mathematics, 1B arithmetic, 1C the controller, 1D GPU design, and 2–4 device
qualification and timing. The final symmetry section tests the later change from adjacent to
opposite pairs.

## Polynomial, diffusion and reaction

For degree m ≥ 2, take w₀ = 1 + ε/m², w₁ = T′ₘ(w₀)/T″ₘ(w₀), bⱼ = T″ⱼ(w₀)/T′ⱼ(w₀)² for j ≥ 2,
b₀ = b₁ = b₂, and aⱼ = 1 − bⱼTⱼ(w₀). The stage polynomial is Pⱼ(z) = aⱼ + bⱼTⱼ(w₀ + w₁z), and
Rₘ = Pₘ. Matching the linear and quadratic terms of exp(z) gives Rₘ′(0) = Rₘ″(0) = 1. In the
explicit RK tableau the abscissas are the row sums cⱼ = Pⱼ′(0), so these coefficients also
give the two nonlinear order conditions. This argument gives order two for smooth problems at
fixed degree. Linear stiff convergence results require additional dissipativity and regularity
assumptions.

- **Stability region.** All stages have modulus ≤ 1 on the symmetric real interval [−Lₘ, 0],
  with Lₘ = 2w₀/w₁. The Chebyshev bound extends to the ellipse centered at −w₀/w₁ with
  semiaxes w₀/w₁ and sqrt(w₀² − 1)/w₁, by the map x = (ζ + ζ⁻¹)/2 on the circle |ζ| =
  exp(acosh(w₀)). The exact negative-real interval ends at Rₘ = +1 for even m and extends past
  −Lₘ to Rₘ = −1 for odd m. Its length then is
  βₘ = [w₀ + cosh(acosh((1+aₘ)/bₘ)/m)]/w₁. That extension sacrifices the stage bound and
  can cancel the two endpoint slopes in the estimator. L₂ = 2 and L₃ = 5.2747 versus
  β₃ = 6.1802. The asymptote is Lₘ/m² → 2(ξ coth ξ − 1)/ξ² with ξ = sqrt(2ε), about 0.65338
  at default damping. Using 0.653m² at m = 2 overestimates by 31%. Default damping reduces the
  interior positive crest by about 5% at roughly 2% asymptotic real-length cost. The complex
  region has lobes and weak imaginary tolerance near zero. At m = 64 the sampled vertical
  half-width was 1.142 at the first positive crest and 11.595 in the middle. Raising ε to 2
  gave 3.583 at the crest and shortened L₆₄ from 2675.65 to 2200.92.
- **Internal stability.** For fixed scalar λ, additive stage residual rₖ propagates to stage j
  as (bⱼ/bₖ) Uⱼ₋ₖ(w₀ + w₁hλ) rₖ, where U is the second-kind Chebyshev polynomial. At fixed
  damping the bound is O(m) for one residual and O(m²) for coherent residuals. At m = 64, z =
  0, the largest gain was 83.62 and the sum of absolute gains 2076.48. These worst-case gains
  do not predict the roundoff of the increment formulation. A perturbation e in F₀ alone, with
  the direct difference evaluated exactly, transfers as e(Pⱼ − 1)/λ, tending to h cⱼ e at λ =
  0. A constant-matrix translation of these arguments is a frozen linear diagnostic.
- **Periodic diffusion.** The ideal stencil symbol is ℓ(u,v) = 0.4(u + v) + 0.2uv − 1 for
  cosines of the discrete Fourier frequencies. It increases with each cosine, so its exact
  minimum uses −1 in even dimensions and −cos(π/n) in odd dimensions. At low frequencies it is
  −0.3(θ² + φ²) + O((θ² + φ²)²). The diffusion radius ρ_D is −min(ℓ) D_max, equal to 1.6 D_max
  on even grids. Pure diffusion limits Euler to 2/ρ_D and RKC2 to a final-state step of βₘ/ρ_D
  for the exact interval length βₘ. Using Lₘ also bounds the stages. The m² interval gives m
  proportional to s at fixed h and hence an advantage in advancement per RHS when diffusion
  limits the step. It gives no estimate of how well fast modes decay.
- **Coupling and bounds.** The local reaction Jacobian is G = [[−f−B², −2AB], [B²,
  2AB−(f+k)]]. The uniform-state Fourier block is G + ℓ diag(D_A,D_B). Heterogeneous G couples
  modes and can make J nonnormal. Eigenvalues lie within maxᵢ‖Gᵢ‖₂ of the normal diffusion
  spectrum by the resolvent bound. A cheaper overestimate uses Frobenius norms. The row-norm
  alternative spends 2 D_max on diffusion, 25% above the even-grid radius. The skew-part norm
  ω = maxᵢ|Bᵢ²+2AᵢBᵢ|/2 bounds the imaginary parts. Add diffusion's [−ρ_D,0] to the bounds
  from the symmetric parts of Gᵢ to enclose the real numerical range. Its upper bound γ gives
  ‖exp(hJ)‖₂ ≤ exp(hγ). Eigenvalue magnitudes alone cannot bound a nonnormal propagator.
  Frozen-state extremes also cannot certify subsequent stages.
- **Counterexamples.** At benchmark rates use B = 0.25 and A = 0.46699995. Its homogeneous
  zero mode has λ ≈ −10⁻⁸ ± 0.0300791i. At (h,m) = (4,4), |Rₘ(hλ)|−1 ≈ 1.01e-5 even though
  |hλ| is only 0.1203, versus L₄ = 9.8512. Exact and numerical one-step 2-norms were 1.7334
  and 1.7345, so true transient growth coexists with artificial gain of a decaying mode. A
  separate 8×6 heterogeneous diagnostic at h = 0.5 had propagator norms near 1.1 that agreed
  within 0.0004, yet ‖Rₘ(hJ)−exp(hJ)‖₂ ≈ 0.95 at s ≥ 4. Positive growth may be physical.
  Absolute stability, adequate damping and positivity are separate. A unit impulse under pure
  diffusion with (m,hD) = (2,1.25) produces −0.03125 at an axial neighbor. Even the exact
  Gray–Scott flow does not preserve a unit upper bound on B (at A = B = 1, B′ = 1−f−k).
  Clamping would change the model.

The frozen snapshots had exact block norms near 0.455 and ω near 0.237. The norm was 28% of
ρ_D at s = 1 and about 1.8%, 0.44% and 0.11% at s = 4, 8 and 16. Low modes may remain
reaction-dominated at every scale.

## Formulation C and FP32 limits

Use increments dⱼ from the accepted base Y₀. With qⱼ = bⱼTⱼ(w₀), μⱼ = 2w₀bⱼ/bⱼ₋₁, νⱼ =
−bⱼ/bⱼ₋₂, Hⱼ = 2hw₁bⱼ/bⱼ₋₁ and Kⱼ = Hⱼqⱼ₋₁ for j ≥ 2:

- d₀ = 0, d₁ = h b₁ w₁ F₀, F₀ = F(Y₀).
- dⱼ = μⱼdⱼ₋₁ + νⱼdⱼ₋₂ + KⱼF₀ + HⱼΔF(dⱼ₋₁).
- Round Z = Y₀ + dₘ once for the stored candidate.

The recurrence follows by substituting Yⱼ = Y₀ + dⱼ into the classical state recurrence, whose
state weights sum to one. Splitting the RHS bracket into qⱼ₋₁F₀ and ΔF avoids erasing the
latter in a sum with F₀. For d = (α,β), expand (A+α)(B+β)² − AB² as ΔQ = α(B+β)² + Aβ(2B+β).
Then ΔF = (D_A Lα − ΔQ − fα, D_B Lβ + ΔQ − (f+k)β). This uses only the increment neighborhood
and pointwise base data. Form each stencil difference as neighbor minus center before summing
in opposite pairs. See the [Euler stencil study](optimization_research.md#euler-arithmetic)
for isolated cancellation and symmetry results.

- **Alternative recurrences.** Full-state form A accumulates concentration-scale residuals
  even on a constant zero-RHS field. FMA and computing the base weight last still leave
  rounding in products and sums. Form B stores increments but reconstructs each FP32 stage
  neighborhood to evaluate the RHS, losing small corrections before subtraction, and reads two
  neighborhoods. B passed the frozen FP32 prototype and remains a plausible simpler
  comparator. Form C preserves a computed equilibrium and retains sub-ULP slope changes. With
  A = FP32(0.531111), B = FP32(0.2193515), (α,β) = (2⁻²⁷,−2⁻²⁷), reconstructed products gave
  ΔQ = 0, and C gave −1.377500e-9 in agreement with high precision.
- **Coefficients.** Differentiate the Chebyshev recurrence twice in FP64, multiply by the
  actual h before the FP32 cast and repack shortened steps. A stable cross-check tracks first
  differences using δ = ε/m²: ΔUⱼ = ΔUⱼ₋₁ + 2δUⱼ₋₁ + Sⱼ₋₁ with S = 0, 2T, 4T′ for U = T,T′,T″.
  This avoids losing the offset in w₀ and subtracting near-equal terms. At m = 64, h = 0.3,
  ordinary FP64 coefficient generation was within 2.5e-13 relative of the extended-precision
  check, ordinary FP32 within 3.95e-5 and first-difference FP32 within 3.91e-7. Netlib's
  hyperbolic w₁ also cancels near w₀ = 1. In a 1001-point scalar scan of [−L₆₄,0], coefficient
  errors alone changed R₆₄ by up to 1.54e-5 for FP64 followed by one cast, 0.027 for all-FP32
  and 1.51e-4 for first-difference FP32. Smooth frozen fields scarcely exposed these
  differences. Netlib's roundoff cap using relative tolerance and O(m²u) does not set a stage
  limit for these absolute checkpoint budgets.
- **FP32 experiments.** The historical CPU comparison used C++20, Clang 19.1.7,
  `-O3 -march=native -fno-fast-math -ffp-contract=off`, FP32 round-to-nearest and no FTZ/DAZ.
  On 4K s = 16, h = 1, m = 27, A/B/C A-field RMS rounding errors at t = 16 versus their FP64
  recurrence were 4.06e-5, 2.70e-7 and 2.72e-8. The CPU prototype used adjacent-pair sums. C's
  first-step RMS fell from 5.43e-7 to 1.51e-8 when using neighbor differences in both RHS
  paths. At h = 1, m = 64, C's A rounding RMS was 3.13e-8. Explicit FMA helped some stiff
  scalar trials and hurt others, with little effect on that smooth trajectory. The half-ULP
  final addition remains even with an accurate increment. Smaller steps can accumulate more
  endpoint rounding while reducing truncation error.
- **Sharp input versus smooth input.** The original fixed frozen-field schedules (Phases 1B
  and 2) used h = 1 and degrees 2, 7, 14 and 27 at s = 1, 4, 8 and 16, and also probed (1,64),
  (4,53) and (6.5,64) at s = 16. A reproducible stress seed on 128² uses p = (−1)ˣ⁺ʸ, (A,B) =
  (0.5+p/2048, 0.25+p/64) inside |x−64| < s, |y−64| < s, and (1−1/1024+p/2048, 0) outside. At
  s = 16 the (1,27) step missed refined RK4 by 0.243 max A at t = 1, while GPU differed from
  the matched FP64 RKC2 step by only 3.04e-7. The GPU and independent FP64 trace measured peak
  stage A = 1.00813, superseding 1.0832 from the earlier prototype report for this control.
  Degree 64 left the large error essentially intact. At (1/256,2), GPU A max/RMS fell to
  5.30e-6/2.33e-6. On a developed 4K s = 16 field, the much larger (6.5,64) schedule
  (1,3,6.5,5.5) instead gave 1.34e-5/1.42e-6 worst over fields/checkpoints at hρ_D/L₆₄ =
  0.995. A positive crest near z = −6.492 has R₆₄ ≈ 0.9510 versus exp(z) ≈ 0.00152. Even its
  weak attenuation can disappear at the storage floor. At the degree-27 scale-16 checkerboard
  crest (h = 0.979127447), C held a 2⁻²² perturbation on a 0.75 DC background through 16
  steps, versus amplitude 1.07e-7 for FP64 RKC2. Distinguish underdamping, stage roundoff and
  endpoint quantization.

## Adaptive estimator and limits (Phase 1C)

### Why the indicator has two terms

At the rounded candidate Z use Fₘ = F(Z) with the same full RHS as F₀. Reusing an RHS of the
unrounded candidate on acceptance would start the next step with a slope inconsistent with the
committed state. The classical bracket E = −0.8dₘ + 0.4h_eff(F₀+Fₘ) uses the retained
increment to avoid the rounding incurred by reconstructing and storing the candidate. A
reconstructed slope via 2F₀+ΔF(dₘ) describes the unrounded endpoint and still requires F(Z) to
cache. Substituting Z−Y₀ introduces −0.8 times the storage residual into the cancellation. On
a 256² frozen trial with h = 2⁻¹², actual max defect was 2.98e-8, the retained estimate
5.65e-12 and the stored-difference estimate 2.38e-8. Store and assess the rounding residual
separately.

For U = J²F₀, V = F″[F₀,F₀], let r₃ and r₃₂ be the h³ coefficients of U and V in the
increment. The leading exact-minus-numerical defect has weights (1/6−r₃, 1/6−r₃₂). The
classical bracket instead has weights (0.2−0.8r₃, 0.2−0.8r₃₂), allowing cancellation in
different proportions. The four coefficients of hF₀, h²JF₀, h³U and h³V follow the same μ,ν
recurrence with forcing (K, Hc, Hu, Hc²/2) at h = 1, where c,u are the preceding stage's first
two coefficients. Initialize stages 0 and 1 with the zero tuple and (b₁w₁,0,0,0). At m = 2, r₃
= 0 and r₃₂ = 1/(16w₀). The correction E_c = E + h³κₘV, κₘ = (r₃−r₃₂)/(15(1/6−r₃)), makes its
leading term proportional to the local defect. Only reaction contributes to V, which is
(−Q″,Q″) with Q″ = 2A F₀,B² + 4B F₀,A F₀,B.

Use the larger of |E| and |E_c| per cell to retain the classical sensor for stiff transients.
Its linear-mode expression per unit amplitude is −0.8(Rₘ−1) + 0.4z(1+Rₘ). At crests it can
greatly overestimate a small residual fast mode. On real samples between −0.9Lₘ and −0.01 the
ratio of estimate to actual defect ranged from 1.20 to about 3750. A stiff sharp-seed step
produced estimate 46.8 for defect 0.241. Neither estimate bounds general nonlinear defect.

A reproducible cancellation case takes homogeneous FP32 (A,B) = (0.765,0.6255), f = k = D_A =
D_B = 0 and (h,m) = (0.25,2). The classical max was 4.47e-8, corrected max 3.27e-5 and
refined-RK4 defect 5.14e-5. With (atol,rtol) = (1e-6,1e-5) the bare estimate accepted at score
0.00555. The GPU correction scored 4.061 then 1.346 before accepting h ≈ 0.090833. A global
diffusion-based cutoff would lose this protection for a smooth reaction mode on a fine grid.

Normalize by per-field atol + rtol max(|old|,|new|) and reduce to max(RMS_A, RMS_B, max_A/4,
max_B/4). Apply the same score separately to q = (Z−Y₀)−dₘ. The RMS of a defect in a fixed
number of cells falls with 1/sqrt(N). For a single (0.5,0.25) cell on (1,0) at s = 1, (h,m) =
(0.5,2), normalized peak 264.1 was unchanged from 128² to 4K while A RMS fell from 2.333 to
0.1037. The resolved small-grid defect was 0.01448 max A. RMS-only would accept the 4K trial
and the pointwise guard rejects. At 128² through t = 4, the guard reduced max error from
3.71e-3 to 4.72e-4 for 56 instead of 26 RHS equivalents. Pure max gave 2.00e-4 at 80 RHS. The
benchmark tiers use independent global error measurements.

### Proposed algorithm

The Phase 1C proposal is implemented in `sim_integrate_rkc2_adaptive`. The code carries the
current constants and control flow. Its consequential choices and their limits are:

- **Accepted-state caps.** Use the smallest degree with h(ρ_D+g) ≤ 0.9Lₘ, where g = max ‖Gᵢ‖_F
  on the accepted state. The tested range ends at degree 64, so shorten the interval at that
  cap. Also limit hω ≤ 1 and honor the caller's `max_dt`. Both spectral limits are
  frozen-state heuristics. Even the strip inside the rectangular real and imaginary bounds has
  gains > 1, and tighter ω alone cannot ensure nonlinear stability. A spectral-radius
  iteration would miss imaginary placement, and a stale bound or presumed unit box is
  unreliable on transients. Refresh g and ω on accepted endpoints and reuse them on retries.
  The 0.8/0.9/1.0 real-margin controls at s = 16 spent 408/390/375 RHS at similar
  short-horizon error. Adding four stages per step spent 666 versus 390 with essentially the
  same error.
- **Reaction caps in practice.** A 32² reaction-only control at f = 0.055, k = 0.062 around
  (0.46669698,0.25069800) with orthogonal 0.001 sinusoidal perturbations had eigenvalues
  −0.00042474 ± 0.03030197i. Caps of 1 and 0.5 spent 37 and 48 RHS through t = 64 and gave max
  errors 3.70e-5 and 1.68e-5. In a separate near-Hopf case, removing the cap raised the
  largest h from about 6.7 to 24 and raised max error from 3.55e-5 to 1.36e-4. In the s = f =
  k = 0 high-B seed, B reached 2.12 and g reached 3.74. Balancing the field scaling gave the
  alternative bound sqrt(max|2AB| max B²). Taking the smaller bound cut work in that control
  from 567 to 318 RHS, but worsened the stable equilibrium control to 4.93e-5 max. Retained
  the simpler skew norm.
- **Probe and prediction.** Use the Netlib curvature probe pΔF(FP32(p) F₀) with p limited by
  remaining time, `max_dt` and 1/(ρ_D+g). The direct difference avoids a noisy rounded Euler
  endpoint. Starting at 1/(ρ_D+g) without a probe typically added one early rejection on sharp
  controls and saved a little work there, while costing work on the 4K s = 16 developed
  control. Proportional cubic prediction with growth ≤ 4 kept similar work to Netlib-style
  history and used 297 versus 325 RHS for growth ≤ 2 on the tight 4K s = 16 prototype. Growth
  ≤ 10 did no better there. Evidence from rejection-heavy trajectories is limited.
- **Precision and retries.** Use the actual FP64 clock interval for the pack, rounding time
  addition inward if needed. At t = 10¹⁶, `max_dt = 0.3` cannot advance the clock. Compute
  h_eff in FP64 by passing a unit constant RHS through the actual FP32 pack: p₀ = 0, p₁ = H₁,
  pⱼ = μⱼpⱼ₋₁ + νⱼpⱼ₋₂ + Kⱼ. At h = 1 the relative error was up to 3.12e-6 (6.91e-6 for the
  device arithmetic fixture). Use h_eff only in the slope scale, keeping nominal h³ in the
  correction and h in the clock. This corrects the leading mismatch and cannot repair the
  whole polynomial. Invalid attempts retry at h/4 and leave the accepted state, RHS and time
  intact. Excess truncation scores shrink the interval, and an excessive rounding score
  signals concentration resolution. True computed zero RHS can advance time at unchanged
  concentrations. Nonzero RHS with an unchanged candidate gets one bounded growth retry. Some
  stalled cells can remain undetected when other cells move.
- **Boundary effects.** Split a remaining interval between 1 and 1.1 natural steps in half to
  avoid a tiny last fragment, without exceeding the proposed step. A stalled split step can
  repeat or even shrink on the growth retry (cap 1.25 with 1.3 remaining gave two 0.65
  attempts). This can cost one futile attempt or forgo a capped step, without improving the
  unresolvable leftover in the reported control. Preserve the natural scale across shortened
  steps if the controller would grow them. Cap the next proposal at the accepted h after a
  retry. The caller must use the returned accepted time, including partial progress on
  failure. Floating accumulation left a 1e-15 terminal remainder in a test, causing
  concentration resolution. Exact targets avoided it.
- **Practical concentration floor.** Uniform (0.75,0), f = 1e-7 and no diffusion gives A(t) =
  1−0.25 exp(−ft). At h = 1, increments near 2.5e-8 leave A unchanged despite a tiny
  estimator. Sixty-four such steps miss by 1.60e-6. Allowing growth to 4 reduced defect to
  3.07e-7. A decaying 64×48 s = 4 field stopped near t = 650 under `max_dt = 0.37`, including
  unchanged B near 2e-36, consistent with flushed subnormal increments. Without that limit the
  growth retry reached t = 5000. On another control, 2000 requests of 1e-5 to t = 0.02 gave
  4.7e-5 max error versus 5.5e-8 in one call. Requests of 1/60 to t = 2 did better than one
  tolerance-limited call. An interactive implementation needs measured pacing with natural
  steps and bounded simulation credit. Compulsory render-frame boundaries can expose the
  storage floor and should be tested before adopting such a policy.

## GPU ownership, synchronization and portability

- **Five disjoint textures per RKC2 owner.** Keep accepted Y and its cached full RHS immutable
  through each attempt. Two rolling predecessors plus a destination permit global stencil
  reads without overwriting neighbors. Once the recurrence finishes, reuse the dead scratch
  slots for the rounded candidate and its RHS, retaining the final increment for diagnostics.
  Commit state, slope and bounds together by rotating texture names. Fixed RKC2 shares the
  rotation, fuses base RHS with pointwise stage 1 and submits without adaptive acceptance. The
  caller qualifies fixed stability, finiteness and accuracy. Euler-only allocates two
  textures. Selecting capability at creation avoids first-step allocation and compilation
  failures.
- **Synchronization.** A reused handle or dispatch boundary alone provides no visibility.
  Field passes need barriers for later sampler fetches and image writes, including protection
  against reusing storage while an earlier read is live. Adaptive stages and reductions
  additionally order SSBO reuse. Before mapping the final record use the buffer-update
  barrier. OpenGL 4.6 §7.13.2 explicitly covers mapping through §6.3 but omits the §6.7 getter
  cross-reference, even though the barrier reference page names `GetBufferSubData`. The
  blocking map uses the explicit core guarantee. Persistent mapping would still require a
  completed fence and slot lifetime discipline (and a client-mapped buffer barrier if
  noncoherent). Partial workgroups must reach the shared barriers. A fixed variant with an
  active unbound storage block would be undefined, so fixed programs are compiled without
  adaptive blocks. Before reusing the separate Phase 1B and Phase 2A
  work–precision experiments, correct their [active SSBO bindings](application_fidelity.md#before-nvidia-qualification)
  in isolated copies and recheck on the target driver.
- **Direct replacement and diagnostic validity.** After copying into the current texture,
  invalidate the cached RHS, reaction bounds and next proposal. Skipping invalidation reused
  stale data in an adaptive replay. Model changes invalidate both, tolerance changes
  regenerate the proposal with the same RHS, and a new caller limit constrains attempts
  without restarting. Device validity checks need to precede maxima that could hide NaNs.
  Sticky per-workgroup stage flags catch a bad intermediate even if its final output appears
  valid. Fault injection confirmed quarter-step retry, a twelve-rejection limit and
  preservation of the last accepted state and time on partial failure. The recorded restore
  checks and their spec caveat are in [benchmarking](benchmarking.md#restoration-and-opengl).
- **Shader narrowing and underflow.** `precise` must constrain arithmetic inside each function
  (or via a precise output), since a precise caller destination cannot constrain a callee.
  Explicit GLSL `fma` need not behave like the x86 single-rounding oracle. NaN propagation and
  subnormal handling are device-dependent. Radeonsi RG32F transfers preserved subnormal bits,
  while tested RKC2 FP32 arithmetic flushed subnormal inputs/products, including candidate
  addition. Normal FP32 time scales and positive normal FP64 absolute tolerances are required
  by the host, and the curvature scale must be zero or normal. The h_eff test uses the rounded
  pack and rejects relative distortion above 1e-5. The
  [Euler study](optimization_research.md#euler-arithmetic) observed surviving B subnormals
  along its separate arithmetic path.
- **Intel batching failure.** Mesa 25.0.7 iris on UHD 770 (ADL-S GT1) moved a stationary 17×19
  s = 16 field from A = 1 to 0.7403 in 16 asynchronous fixed steps at h = 0.002, m = 64. More
  barriers, including `ALL_BARRIER_BITS` after each dispatch, did not help. Per-step readback
  or `glFlush` avoided it. Process-local Mesa 26.1.6 passed the tested stationary, stage,
  convergence and rotation cases. The pattern is consistent with a driver batching issue. Mesa
  25.1.6 listed compute-batch fixes, with no confirmed root cause for this case. Repeat
  asynchronous tests when changing drivers.
- **Alternatives.** Seven textures would permit separate outputs throughout, and four may
  suffice by replacing the pointwise older increment and later dₘ through a read/write image.
  That relies on preserving pointwise use and disjoint stencil sources, and trades sampler for
  image access. Texture views do not remove aliasing. At 4K one field is 63.28 MiB. Fixed
  final-stage reconstruction fusion could remove a pass because it needs no retained dₘ. A
  GPU-resident controller could avoid host decisions within a batch, but core indirect compute
  supplies only bounded group counts, while the host still issues the dispatch slots, binds
  resources and selects programs. It adds inactive slots, state and coefficient handling, and
  more complex ownership. These are design alternatives with no measured gain. Occasional
  adaptation around fixed blocks would need its own accuracy and failure semantics.

### Diagnostic precision on radeonsi

Base and endpoint RHS used the same shader arithmetic and agreed bitwise
when computed separately at the committed state. Mixed endpoint arithmetic
uses an FP32 bracket, FP64 local curvature, weights and rounding residual,
then FP32 nonnegative squared terms in the reduction. The FP32 endpoint
score matched a wide bracket within 6e-5 relative for scores above 0.05.
Below 1e-3, bracket cancellation reached 7% relative in the tested cases.
Synthetic sums spanning over 25 decades matched FP64 within 16·2⁻²⁴
relative and maxima/flags were exact. This precision was sufficient for
the tested decisions away from thresholds. Invalid lanes and sum overflow
were explicitly flagged. [Adaptive reductions](#spatial-symmetry-and-adaptive-reductions)
covers decisions tuned near a threshold.

## Measured cost and accuracy-qualified operating regimes

December 2026 protocol 1, idle desktop and automatic DPM on the stated AMD system. Data below
precede opposite-pair RKC2, which kept selections and work and had no reproducible timing
change outside observed drift. Fixed selects (6,5), (6,17), (6,33), (6.5,64) across scales 1,
4, 8, 16. These selections exceed adaptive caps and qualified only on the frozen trajectories.
The worst strict ratio was 0.87. All three adaptive profiles passed strict without a
rejection, and loose was selected with worst strict ratio 0.45. Standard Euler selected
1.1875/s² everywhere, and strict selected 0.25 at s = 1. Fixed candidate timing ranked by
dispatch count in this sweep. h = 4 cost only 0–3.5% versus the selected fixed pairs. h = 2
was 20–30% slower. Neither dispatch count nor tolerance is a universal runtime proxy. At 4K s
= 8 the middle adaptive profile spent 126 RHS instead of loose's 137 because of caps and
checkpoint scheduling.

Wall-clock simulated time per second, interleaved recorded-length runs (three RKC2 and four
Euler, spread < 3.5%):

| Workload | Standard Euler | Fixed RKC2 | Adaptive RKC2 |
| --- | ---: | ---: | ---: |
| 256² s = 1 | 525185 | 293741 | 14729 |
| 1024² s = 1 | 64989 | 29250 | 6041 |
| 4K s = 1 | 8044 | 1008 | 689 |
| 4K s = 4 | 617.2 | 297.6 | 281.5 |
| 4K s = 8 | 156.3 | 153.1 | 132.6 |
| 4K s = 16 | 39.64 | 82.58 | 71.96 |

- At 4K the production footprint is 126.6 MiB Euler, 316.4 MiB fixed and 318.0 MiB adaptive.
  Random-field probes found RKC2 stage cost 1.16–1.30× Euler up to 1448² (within the nominal
  128 MB cache), and 4.3–5.7× beyond it. At 3840×2160 it was 768 µs versus 137 µs, consistent
  with about 40 B/cell and 430 GB/s if read/write traffic streams through DRAM. This was
  inferred from timing with no memory counters. Benchmark RHS-equivalent costs were 757 µs
  fixed, 839 µs adaptive and 117 µs Euler. At 4K s = 8 fixed saved 6.5× RHS and barely broke
  even, and at s = 16 it saved 13.5× and was 2.08× faster.
- With R extra reduction levels, cold adaptive setup produces two waits and 2(1+R) dispatches.
  Each attempt incurs m+2+R dispatches with m RHS equivalents and one 48-byte blocking map.
  Rejection work counts. Fixed spends m+1 dispatches and m RHS equivalents per step. In
  measured adaptive trajectories the GPU-idle gap was 47–690 µs per wait, versus at most 11 µs
  of host work after each map. The restart mechanism was not isolated. At 256² a benchmark
  trajectory took 1.09 ms adaptive versus 0.03 ms fixed. A standalone best-of-five adaptive
  result was 0.54 ms, with clock behavior an untested explanation for the gap.
- Relative to strict Euler at s = 1, fixed achieved 2.24×, 1.85× and 0.49× the rate at
  256², 1024² and 4K respectively. At standard Euler led for mild stiffness and fixed pulled ahead around s = 16 at 4K.
  The crossover applies to the tested problems and accuracy budgets. Prioritize traffic at
  large sizes and decision latency at small sizes if revisiting performance.
- **Sharp-transient comparison.** Tile the 128-periodic stress seed onto 1024² or 4096×2048,
  compare t = 1 and 4 to CPU RK4 at 1/(16s²) (coarser refinement differed by at most 7.7e-7).
  At s = 16 and standard, Euler/fixed/adaptive spent 863/1536/259 RHS, and at 4096×2048
  advanced 38.7/3.29/15.1 time units per wall second. Adaptation grew the step after the
  transient, improving 4.6× over fixed there and 1.7–1.9× on the smaller grid, but Euler won 9
  of 12 sampled tier/grid/scale combinations. At 1024² s = 1 standard, no Euler candidate
  passed, fixed gave 2273 and adaptive 414. The fixed sweep was discrete and passing errors
  differed. Below h ≈ 2⁻⁸ fixed FP32 error grew again. The transient experiment supplies
  evidence for adapting when the required step changes substantially, with cost depending on
  grid size and synchronization.

## Spatial symmetry and adaptive reductions

Opposite pairs in the full RHS, recurrence and probe make valid local field arithmetic
equivariant under lattice translations and orientations, assuming commutative rounded
addition, consistent zero/subnormal handling, preserved grouping and shared coefficients.
Adjacent pairs already broke most orientations at the base RHS. Fixed opposite pairs matched
bit for bit in tested square/rectangular, odd, partial-group, sharp and developed cases on
radeonsi. At t = 1024 on a 127² scale-1 crop, the adjacent-pair A symmetry defect reached
5.96e-7. The new grouping had no Euler-sized long-time loss of accidental dither on the
sampled crops. A scale-16 decaying crop's A RMS at t = 1024 was about 4.72e-7 with either
stencil or a FP64 step rounded to FP32 at each endpoint. Endpoint storage bias remains.

Separate adaptive runs can produce different coefficients even when all corresponding local
diagnostics agree. Rotations, translations and partial-workgroup permutations can reassociate
the two FP32 reduction trees, with exact max and flag OR for the finite tested records.
Permuting actual records changed sums by up to 1.88e-7 relative (RMS changes by about half
that). A single symmetric field still uses one common pack and preserved all sampled
symmetries.

- A 71×53 broad RMS-controlled field reached t = 128 in 516 attempts with matching degrees,
  but time steps differed by up to 3.67e-4 and as many as 511 packs changed. The largest final
  A RMS difference was 6.30e-8. Replaying the same schedule gave bitwise equality. One shifted
  sharp seed differed by up to one stored ULP despite bitwise agreement for its reflections
  and rotations.
- Tuned error scores 1.0000000324 versus 1 across a transpose changed whether the first h =
  0.25 attempt was rejected. The final difference at t = 1 was 2.38e-7 max A. Tuned rounding
  scores at the same threshold changed where concentration resolution was reported (t = 0
  versus 0.002). A tuned degree boundary shifted the first step from 0.8848038951 to
  0.8848038721 and the degree from 3 to 2, giving a 1.93e-5 max A difference at t = 4 that
  fell to 3.28e-6 at t = 128. The archived symmetry section gives the exact field and
  tolerances. Ordinary cases through t = 128 showed no comparable divergence.
- FP64 host accumulation of already computed FP32 terms restored bitwise field equality in
  sampled reruns, despite time differences up to 2.42e-13 with identical packs. Even the
  ordered product in the diffusion radius can shift the probe across a transpose (4.34e-19 on
  a 7×5 scale-16 case). Exact schedule equality would require a stronger guarantee. Revisit
  wider accumulation if independent adaptive equivariance becomes a requirement, and measure
  its cost and the remaining host effects.

The opposite-pair change moved worst-checkpoint metrics by at most 2.98e-8 max and 1.34e-10
RMS across the frozen candidates and profiles. Recorded ABBA deltas straddled zero within
about 1.2%, and the reverse-order 256² fixed rerun was +0.14% on GPU. The grouping was adopted
with the existing controller and reduction trees. NVIDIA behavior, rejection-heavy
sensitivity, degrees above 64, arbitrary signed fields and long pattern evolution are
unqualified. On a new driver, repeat stage and probe comparisons, cross-workgroup shifts,
threshold controls, asynchronous rotation and timing at identical schedules.

## References

- Classical formulation, controller and stiff convergence.
  [RKC paper](https://ir.cwi.nl/pub/109/0109D.pdf),
  [Netlib implementation](https://www.netlib.org/ode/rkc.f),
  [linear convergence analysis](https://ir.cwi.nl/pub/1652/1652D.pdf),
  [internal stability](https://ir.cwi.nl/pub/8996/8996D.pdf).
- Direct slope differences and roundoff, with mixed-precision assumptions distinct from these
  FP32 field experiments. [Croci and Rosilho de Souza](https://arxiv.org/pdf/2109.12153v2)
- Compute memory, indirect dispatch, mapping, and precision semantics.
  [OpenGL 4.6 core](https://registry.khronos.org/OpenGL/specs/gl/glspec46.core.pdf),
  [GLSL 4.60](https://registry.khronos.org/OpenGL/specs/gl/GLSLangSpec.4.60.html),
  [Mesa 25.1.6 notes](https://docs.mesa3d.org/relnotes/25.1.6.html).
