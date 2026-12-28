# Gray–Scott numerics

## Precision

FP32 rounding can repeatedly discard increments smaller than half
the gap to the next float in the direction of motion.
In a weak Turing instability experiment, FP64 Euler produced a pattern.
Rounding only the endpoints to FP32 on the same schedule froze the field
despite nonzero rates. Smaller steps amplified rounding error in a slow
drift experiment. Shortening steps for output can do the same.

Summing neighbors before subtracting the center contribution can erase
differences preserved by subtracting the center from each neighbor first.
Diffusion amplifies this stencil error by the inverse square of grid spacing.
Near the blue equilibrium, cancellation between feed and AB² can even
reverse weak mode growth. Split feed about A = ½ and recover A's reaction
from the net reaction minus B's.

GPU RK4 carries the endpoint rounding error into the next increment.
Direct `(t - u) - y` for `t = u + y` has behaved like zero on hardware.
Recover the rounded movement via signed distance and check sub-ULP drift
in both directions. Preserve carry across submissions and timestep changes,
including shortened steps. Replacement clears it. Restoring concentrations
alone cannot continue a trajectory exactly.

For nontrivial homogeneous equilibria with positive feed,
`A(1−A) = (f+k)²/f`. Near the fold, rounding `f+k` can change the sign
of the discriminant. For small `(f+k)²/f`, the larger root can round to one,
losing the entire feed term `f(1−A)` despite tiny relative error in A.

## Validation

To isolate arithmetic error, replay the same method in FP64. Promote the
uploaded FP32 pairs in logical order, both effective diffusion coefficients,
feed, combined loss and each actual timestep directly. Reconstructing
strength, ratio or kill can change the inputs. Compare that replay
with a time-converged reference on the same grid to estimate temporal
error. Self-convergence can show the expected order for the wrong equations.

Refine space at fixed physical domain and seed geometry. Keeping seed
width fixed in cells shrinks the seed and can prevent nucleation.
Even at fixed radius, sharp seeds are sensitive to interface sampling.

Stability guarantees neither positivity nor accurate damping of sharp
transients. The loss coefficient for A includes `B²`, which can rise
rapidly after seeding. Coarse Euler steps have driven A negative in FP64.
B above one can be physical since uniform `A = B = 1` gives `B′ = 1−f−k`.

Global RMS can hide a missed spot split. Tiny initial perturbations have
caused as much late divergence as timestep changes in sensitive patterns.
Track weak mode growth before saturation, front position over
several passages and spot drift even when counts agree.

## GPU requalification

Run `just test-gpu` on native hardware. Distinct halo arithmetic can round
differently at tile seams. A one-step test at 0.125 missed errors visible
at 0.0732135. Check periodic translations bitwise within one compiled solver
on one device. WGSL permits compiler variation across devices and builds.
At axis length 27, some spare inputs need two wrap subtractions. They can
lie outside every valid output's dependency region, so also check the
coordinate bounds when changing tile geometry.

Exporting k4 for inspection changed endpoint rounding, consistent with
altered multiply-add contraction. After consequential shader, compiler,
driver or backend changes, compare complete uninstrumented endpoints
against the accepted solver on the same device and recheck weak growth.

## Prescribed times

Derive both caps from the rescaled FP64 model and narrow once to nearest
FP32. Finish startup at or just beyond 25. Only the mandatory landing may
need a one-spacing upward correction after earlier fractional steps.

Keep requested targets separate from the sum of actual effective steps.
Use the exact clock for feedback and queue prefixes so regrouping cannot
change time. Add indexed offsets to the fixed origin there. Preserve
compensation across fractional observations, even at the startup switch.

At a homogeneous near-neutral oscillator perturbation around 10⁻⁶, steps
at observation interval 0.1 through T = 4000 reversed the damping sign
(−26.23 × 10⁻⁶ in FP64, +69.25 × 10⁻⁶ on GPU, 46.5% envelope error).
All three schedules studied shared this single-step behavior. Shorter
intervals do not reliably improve extremely weak signals.
