#version 460 core

layout(binding = 0) uniform sampler2D field;
layout(binding = 1) uniform sampler2D palettes;
layout(location = 0) uniform ivec2 viewportOrigin;
layout(location = 1) uniform int factor;
layout(location = 2) uniform int interpretation;
layout(location = 3) uniform int distribution;
layout(location = 4) uniform int palette;
layout(location = 5) uniform int paletteIntervals;
layout(location = 6) uniform bool invertPalette;
layout(location = 7) uniform int bands;
layout(location = 8) uniform bool blendByConfidence;
layout(location = 9) uniform vec3 background;
layout(location = 10) uniform int levels;
layout(location = 11) uniform vec3 lineColor;
layout(location = 12) uniform float thickness;
layout(location = 0) out vec4 color;

// Values match Interpretation, Distribution and Palette in scientific.odin.
const int SIGNED = 1, CONFIDENCE = 2;
const int BANDS = 1, CONTOURS_ONLY = 2, GRAYSCALE = 0;

float interpreted(vec2 data)
{
    if (interpretation == CONFIDENCE) return data.y;
    return interpretation == SIGNED ? data.x : abs(data.x);
}

vec3 paletteColor(float t)
{
    if (distribution == BANDS) {
        float band = min(floor(t * float(bands)), float(bands - 1));
        t = band == float(bands - 1) ? 1.0 : band / float(bands - 1);
    }
    if (invertPalette) t = 1.0 - t;
    if (palette == GRAYSCALE) return vec3(t);
    float index = t * float(paletteIntervals);
    int lo = int(index), hi = min(lo + 1, paletteIntervals);
    // Interpolate in FP32, including palettes with widely spaced anchors.
    vec3 a = texelFetch(palettes, ivec2(lo, palette), 0).rgb;
    vec3 b = texelFetch(palettes, ivec2(hi, palette), 0).rgb;
    return mix(a, b, index - float(lo));
}

// An exact-level plateau has a contour at its boundary with a different
// value. When starting on the plateau, keep searching through equal samples.
bool sameSide(float value, float start, float level)
{
    if (start == level) return value == level;
    return (start < level && value < level) || (start > level && value > level);
}

float signalAt(ivec2 p)
{
    return interpreted(texelFetch(field, p, 0).rg);
}

float contourCoverage(ivec2 p, ivec2 last, float signal, float t, int radius)
{
    int intervals = levels + 1;
    int index = clamp(int(floor(t * float(intervals) + 0.5)), 1, levels);
    // Keep the sign and precision of small values around a signed zero contour.
    float level = interpretation == SIGNED
        ? float(2 * index - intervals) / float(intervals)
        : float(index) / float(intervals);

    // Find an axis that brackets the nearest level. For a plane, one axis
    // reaches it within sqrt(2) times the stroke's support. Prefer the
    // steeper secant to keep the crossing in the local neighborhood.
    const ivec2 axes[4] = ivec2[4](ivec2(1, 0), ivec2(0, 1), ivec2(-1, 0), ivec2(0, -1));
    int bestSpan = 0;
    float bestValue = 0.0, bestSlope = 0.0;
    ivec2 axis;
    for (int i = 0; i < 4; ++i) {
        ivec2 direction = axes[i];
        ivec2 end = clamp(p + radius * direction, ivec2(0), last);
        ivec2 delta = abs(end - p);
        int span = delta.x + delta.y;
        if (span == 0) continue;
        float value = signalAt(p + direction);
        // Check the nearest sample before reaching across a narrow ridge.
        if (!sameSide(value, signal, level)) {
            span = 1;
        } else if (span > 1) {
            value = signalAt(end);
        }
        if (sameSide(value, signal, level)) continue;
        float slope = abs(value - signal) / float(span);
        if (slope > bestSlope) {
            bestSlope = slope;
            bestSpan = span;
            bestValue = value;
            axis = direction;
        }
    }
    if (bestSpan == 0) return 0.0;

    // Narrow the bracket to adjacent grid samples, then interpolate.
    int lo = 0, hi = bestSpan;
    float a = signal, b = bestValue;
    while (hi - lo > 1) {
        int mid = (lo + hi) / 2;
        float value = signalAt(p + mid * axis);
        if (sameSide(value, signal, level)) {
            lo = mid;
            a = value;
        } else {
            hi = mid;
            b = value;
        }
    }
    float fraction = (level - a) / (b - a);
    ivec2 q = p + lo * axis;
    ivec2 crossAxis = axis.yx;
    ivec2 u = clamp(q - crossAxis, ivec2(0), last);
    ivec2 v = clamp(q + crossAxis, ivec2(0), last);
    ivec2 crossSpan = abs(v - u);
    float across = mix(signalAt(v) - signalAt(u), signalAt(v + axis) - signalAt(u + axis), fraction)
                 / float(max(crossSpan.x + crossSpan.y, 1));
    float along = b - a;
    float scale = max(abs(along), abs(across));
    float normalProjection = abs(along / scale) / length(vec2(along, across) / scale);
    float footprint = 1.0 / float(factor);
    float distance = (float(lo) + fraction) * footprint * normalProjection;

    // Box-filter a strip along its normal for each sample. The overlap
    // preserves the coverage of subpixel lines even at 1×1.
    float halfWidth = 0.5 * thickness;
    float halfSample = 0.5 * footprint;
    float overlap = min(halfWidth, distance + halfSample) - max(-halfWidth, distance - halfSample);
    return clamp(overlap / footprint, 0.0, 1.0);
}

vec3 displaySample(ivec2 p, ivec2 last, int radius)
{
    vec2 data = texelFetch(field, p, 0).rg;
    float signal = interpreted(data);
    float t = interpretation == SIGNED ? 0.5 * signal + 0.5 : signal;
    vec3 tint = distribution == CONTOURS_ONLY ? background : paletteColor(t);
    if (levels > 0) tint = mix(tint, lineColor, contourCoverage(p, last, signal, t, radius));
    if (blendByConfidence) tint = mix(background, tint, data.y);
    return tint;
}

void main()
{
    ivec2 size = textureSize(field, 0);
    ivec2 pixel = ivec2(gl_FragCoord.xy) - viewportOrigin;
    // The simulation's row zero is displayed at the top.
    pixel.y = size.y / factor - 1 - pixel.y;
    ivec2 base = pixel * factor;
    int radius = int(ceil(sqrt(2.0) * 0.5 * (thickness * float(factor) + 1.0)));
    vec3 sum = vec3(0);
    for (int y = 0; y < factor; ++y) {
        for (int x = 0; x < factor; ++x) {
            sum += displaySample(base + ivec2(x, y), size - 1, radius);
        }
    }
    vec3 linear = sum / float(factor * factor);
    vec3 encoded = mix(12.92 * linear, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
                       greaterThan(linear, vec3(0.0031308)));
    color = vec4(encoded, 1.0);
}
