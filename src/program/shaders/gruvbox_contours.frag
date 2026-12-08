#version 460 core

in vec2 fragTexCoord;

layout(binding = 0) uniform sampler2D concentrations; // A in red, B in green

out vec4 finalColor;

const int BAND_COUNT = 8;
const float SIGNAL_MAX = 0.8;
const float OUTLINE_WIDTH_PX = 1.25;

// Gruvbox colors in ascending signal order.
const vec3 PALETTE[BAND_COUNT] = vec3[](
    vec3(0x28, 0x28, 0x28) / 255.0,
    vec3(0x07, 0x66, 0x78) / 255.0,
    vec3(0x45, 0x85, 0x88) / 255.0,
    vec3(0x68, 0x9d, 0x6a) / 255.0,
    vec3(0x98, 0x97, 0x1a) / 255.0,
    vec3(0xd7, 0x99, 0x21) / 255.0,
    vec3(0xfa, 0xbd, 0x2f) / 255.0,
    vec3(0xeb, 0xdb, 0xb2) / 255.0
);
const vec3 OUTLINE = vec3(0x1d, 0x20, 0x21) / 255.0;

float baseSignal(vec2 uv)
{
    vec2 AB = texture(concentrations, uv).rg;
    float A = AB.r;
    float B = AB.g;

    float aLift = 0.5 * log2(1.0 + 3.0 * clamp(1.0 - A, 0.0, 1.0));
    float bLift = sqrt(clamp(B, 0.0, 1.0));
    float reaction = 2.0 * sqrt(clamp(A * B * B, 0.0, 1.0));

    return 0.30 * aLift + 0.55 * bLift + 0.15 * reaction;
}

void main()
{
    // The signal in band units, so that band k spans [k, k + 1). It stays
    // continuous and unclamped for the derivatives and contour distances.
    float bands = baseSignal(fragTexCoord) / SIGNAL_MAX * float(BAND_COUNT);
    int band = clamp(int(bands), 0, BAND_COUNT - 1);

    // Distance in framebuffer pixels to the nearest internal boundary, from the
    // gradient length rather than fwidth, whose L1 norm would thicken diagonal
    // lines. Flat regions have no nearby boundary; the floor on the gradient
    // keeps a flat region exactly on a boundary from producing NaN.
    float gradient = length(vec2(dFdx(bands), dFdy(bands)));
    float boundary = clamp(round(bands), 1.0, float(BAND_COUNT - 1));
    float distancePx = abs(bands - boundary) / max(gradient, 1e-6);

    // Coverage of a pixel-wide box filter by a line of OUTLINE_WIDTH_PX. While
    // that width is at least one pixel, coverage is complete at the boundary,
    // so the outline hides the hard step between band colors.
    float outline = clamp(0.5 * OUTLINE_WIDTH_PX + 0.5 - distancePx, 0.0, 1.0);

    finalColor = vec4(mix(PALETTE[band], OUTLINE, outline), 1.0);
}
