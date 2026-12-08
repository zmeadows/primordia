#version 460 core

in vec2 fragTexCoord;

layout(binding = 0) uniform sampler2D concentrations; // A in red, B in green

out vec4 finalColor;

const int STOP_COUNT = 9;
const float SIGNAL_MAX = 0.8;

// A continuous gradient through the gruvbox accents, from the dark background
// through cool to warm colors. The stops are normalized signal positions in
// ascending order, from 0 to 1. Evolved patterns on the presets rarely exceed
// 0.85, so the warm colors sit low enough for pattern cores to reach them.
const float STOPS[STOP_COUNT] = float[](0.00, 0.12, 0.26, 0.38, 0.50, 0.61, 0.71, 0.82, 1.00);
const vec3 PALETTE[STOP_COUNT] = vec3[](
    vec3(0x28, 0x28, 0x28) / 255.0,
    vec3(0xb1, 0x62, 0x86) / 255.0,
    vec3(0x45, 0x85, 0x88) / 255.0,
    vec3(0x83, 0xa5, 0x98) / 255.0,
    vec3(0x8e, 0xc0, 0x7c) / 255.0,
    vec3(0xb8, 0xbb, 0x26) / 255.0,
    vec3(0xfa, 0xbd, 0x2f) / 255.0,
    vec3(0xfe, 0x80, 0x19) / 255.0,
    vec3(0xfb, 0x49, 0x34) / 255.0
);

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
    float t = clamp(baseSignal(fragTexCoord) / SIGNAL_MAX, 0.0, 1.0);

    // The interval [STOPS[i], STOPS[i + 1]] containing t. The homogeneous state
    // has a signal of exactly zero, so it takes the background color exactly.
    int i = 0;
    while (i < STOP_COUNT - 2 && t >= STOPS[i + 1]) {
        i++;
    }
    float f = (t - STOPS[i]) / (STOPS[i + 1] - STOPS[i]);

    finalColor = vec4(mix(PALETTE[i], PALETTE[i + 1], f), 1.0);
}
