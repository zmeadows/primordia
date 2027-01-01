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
even for valid samples. Interpolate palette colors, blend by confidence
and average the resulting sample colors in linear light.

## Band classification

Invert the transform in FP64 on the canonical span and knee, respecting
the linear limit of asinh. Use integer numerators for symmetric signed
cuts and exact zero. Magnitude uses positive cuts on the absolute signal.
Equality selects the higher band. Confidence bands classify the weight
directly and skip attenuation.

Compare concentration against split edges relative to the first tap.
Subtracting an edge from the rounded interpolated value lost classifications
in the 10⁻⁹ blue window. Use signed max-minus-min for both the tap offsets
and the high-part subtraction. Check the effective high-plus-low values
for collisions even across high-part rounding boundaries.

Phase-dependent rounding can split a trace-free saddle plateau at zero.
For shape bands, recover the constant Hessian only when the second
differences agree exactly within each family. Apply magnitude afterwards.
Keep continuous shading, validity and confidence on the original sample.
Recheck the historical phases after shader changes.

## Resolved images

Submit every endpoint read before releasing the player. Reuse the
resolved texture only after its consumers have submitted their own reads
or abandoned that version. A queued copy preserves an image. A view
keeps the allocation alive and sees subsequent overwrites.

Sample the explicitly encoded display codes through an unorm view.
On the RTX 5070 Ti, direct stores biased near-half codes downward.
Rounding to a code before storage removed almost all disagreements
with independent sRGB conversion. Keep linear copies in RGBA32Float.

Each image uses one compute dispatch and one submission. Only grid,
camera, physical output size and sampling affect the cached axis tables.
Check the solver's shared queue identity before comparing endpoint buffer
handles. Independent native instances can reuse handle IDs.

## Interactive presentation

In eframe 0.38 the root output hook follows all UI passes on both
platforms. The painters look up native texture bindings afterwards.
Logic-only calls skip that hook and keep the previous UI timestamp.
On Wayland a missed redraw can trigger this path without an occlusion
flag. A short browser hide and restore can skip application calls entirely.
After device loss, eframe still passes the current meshes to
egui-wgpu to stage. On native Vulkan this panicked before shutdown.

On the HP X34, startup jitter caused a fixed sample of Chromium frame
times to reject a stable 165 Hz clock. Clearing samples on Play can leave
the entire run at fallback. Keep startup sampling bounded and treat a
cadence measured during playback as provisional until idle.

For pixel checks follow the texture registered with egui. A scale change
can produce a superseded allocation while the previous binding stays
current. Verify canvas backing dimensions too. A CDP scale override
changed screenshot dimensions without matching the canvas.

The preview uses only the top-left active rectangle of the registered
texture. Compare that rectangle before overlay compositing. A full queue
can leave the previous camera displayed, while a successful draw can
replace both the image and its UVs in the same output hook. Match the
submitted geometry at hook exit. At 1:1, check an integer crop of a
full-domain, grid-resolution replay independently of the viewport camera.

## Numeric input and export

Full-string parsing cannot detect text already altered by an editor.
Filtering a Unicode minus can turn `1e−3` into `1e3`. Truncation at a
multibyte character can leave a valid numeric prefix and unused buffer space.

Changing a transfer tag leaves pixel values unchanged. Converting the
transfer curve can shift shadows in players that display the codes
directly. Higher encoder quality cannot restore detail lost to chroma
subsampling at saturated edges.
