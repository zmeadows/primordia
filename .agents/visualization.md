# Scientific visualization

## Reconstructing observables

For instantaneous rates, evaluate the discrete model at lattice cells
with the solver’s boundary rules and coefficient rounding. Evaluating `AB²`
on interpolated concentrations can introduce errors larger than the local
activity. Reconstruct signed rate components before taking magnitudes or
logarithms. Interpolating magnitudes fills in zeros between opposite signs.

For small deviations from equilibrium, interpolate signed differences.
Interpolating concentrations in FP32 first can round away the deviation
before subtraction. For both equilibrium and window offsets, subtract
the high part at each tap and the residual once after interpolation.
Form the window width in FP64 before narrowing.

In the raw cubic B-spline Hessian, ordinary first differences lost weak
structure on the Step 7B.3 Vulkan crop. Restoring the sign to max minus
min cut peak shape error from 1.69e-4 to 1.57e-7. The same fault stopped
reproducing in 7C.2, but summing the neighbors before subtracting twice
the center still broke the original pixel. Recheck the final shader since
compiler arithmetic can depend on the surrounding code.

Even direct FP64 basis sums fabricated tiny Hessians on affine patches
and at inflections of straight steps. Resolve ambiguous reference zeros
analytically or with exact arithmetic on the stored taps and fractions.

Keep signed values independent of confidence, which can round to zero
even for valid samples. Weighting the signal by confidence can move
contours. Interpolate palette colors, blend by confidence and average
the resulting sample colors in linear light.

## Contours

The nearest level in value can be absent locally while the other bounding
level crosses the stroke footprint. On clipped plateaus, a flat gradient
can hide a nearby edge and equality alone paints the entire interior.
Interpolating across invalid samples can fabricate crossings.

Use the same inverse thresholds for bands and automatic lines. Compare
concentration against split levels relative to a tap. Subtracting the
level from an already interpolated FP32 concentration lost crossings
near equilibrium. Signed magnitudes have two raw roots per threshold.

Subdivide two-cut branches as well as four-cut saddles. At a vertex
of `xy = 0.0001` the single chord missed most of a half-pixel stroke.
Use complementary derivative ratios to bisect without computing the
saddle position. The 1/128 pixel tolerance applies to the bilinear
surrogate, with at most three bisections per path.

Phase-dependent rounding can add ink or split a band on a polynomial
saddle plateau. Use `shape_value` for both bands and contours. Magnitude
bands take its absolute value. Recover a constant Hessian only when
the second-difference coefficients agree within each family. Keep
continuous shading on the original sample. Opposite shapes on a verified
one-dimensional patch straddle a singularity. That guard applies only
to contours. Recheck the historical phases after shader changes.

Union coverage before applying opacity. The fixed 256 positions in
`coverage.f32le` are little-endian XY pairs in 16×16 stratum order,
independent of the centered 1×1, 2×2 or 4×4 mathematical sites.
Keep the support margin beyond crops and use shortened boundary cells
only at physical limits.

## Resolved images

Submit every endpoint read before releasing the player. Reuse the
resolved texture only after its consumers have submitted their own reads
or abandoned that version. A queued copy preserves an image. A view
keeps the allocation alive and sees subsequent overwrites.

Sample the explicitly encoded display codes through an unorm view.
On the RTX 5070 Ti, direct stores biased near-half codes downward.
Rounding to a code before storage removed almost all disagreements
with independent sRGB conversion. Keep linear copies in RGBA32Float.

Horizontal strips shorten individual passes when work spans rows.
Submitting them all at once still queues the whole image. They cannot
bound a single pixel’s work or guarantee responsiveness. The scan budget
screens the entire request even when using strips.

## Numeric input and export

Full-string parsing cannot detect text already altered by an editor.
Filtering a Unicode minus can turn `1e−3` into `1e3`. Truncation at a
multibyte character can leave a valid numeric prefix and unused buffer space.

Changing a transfer tag leaves pixel values unchanged. Converting the
transfer curve can shift shadows in players that display the codes
directly. Higher encoder quality cannot restore detail lost to chroma
subsampling at saturated edges.
