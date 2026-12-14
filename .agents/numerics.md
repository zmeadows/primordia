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

For nontrivial homogeneous equilibria with positive feed,
`A(1−A) = (f+k)²/f`. Near the fold, rounding `f+k` can change the sign
of the discriminant. For small `(f+k)²/f`, the larger root can round to one,
losing the entire feed term `f(1−A)` despite tiny relative error in A.

## Validation

To isolate arithmetic error, replay the same steps and method in FP64
from the frozen FP32 field and rounded coefficients. Compare that replay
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
