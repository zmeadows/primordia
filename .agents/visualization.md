# Scientific visualization

## Reconstructing observables

For instantaneous rates, evaluate the discrete model at lattice cells
with the solver’s boundary rules and coefficient rounding. Evaluating `AB²`
on interpolated concentrations can introduce errors larger than the local
activity. Reconstruct signed rate components before taking magnitudes or
logarithms. Interpolating magnitudes fills in zeros between opposite signs.

For small deviations from equilibrium, interpolate signed differences.
Interpolating concentrations in FP32 first can round away the deviation
before subtraction.

Keep signed values independent of confidence, which can round to zero
even for valid samples. Weighting the signal by confidence can move
contours. Interpolate palette colors, blend by confidence and average
the resulting sample colors in linear light.

## Contours

The nearest level in value can be absent locally while the other bounding
level crosses the stroke footprint. On clipped plateaus, a flat gradient
can hide a nearby edge and equality alone paints the entire interior.
Interpolating across invalid samples can fabricate crossings.

## Numeric input and export

Full-string parsing cannot detect text already altered by an editor.
Filtering a Unicode minus can turn `1e−3` into `1e3`. Truncation at a
multibyte character can leave a valid numeric prefix and unused buffer space.

Changing a transfer tag leaves pixel values unchanged. Converting the
transfer curve can shift shadows in players that display the codes
directly. Higher encoder quality cannot restore detail lost to chroma
subsampling at saturated edges.
