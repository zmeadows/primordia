#version 460 core

layout(binding = 0) uniform sampler2D field;
layout(location = 0) uniform ivec2 viewportOrigin;
layout(location = 1) uniform int factor;
layout(location = 2) uniform int diagnostic;
layout(location = 3) uniform bool signedAppearance;
layout(location = 0) out vec4 color;

// Diagnostic values match visualization.odin.
const int MAGNITUDE = 1, SIGNED_SIGNAL = 2, CONFIDENCE = 3;
const vec3 neutral = vec3(0.025);

vec3 signedColor(float signal)
{
    vec3 endpoint = signal < 0.0 ? vec3(0.12, 0.48, 1.0) : vec3(1.0, 0.38, 0.12);
    return mix(neutral, endpoint, abs(signal));
}

vec3 displaySample(vec2 data)
{
    float signal = data.x, confidence = data.y;
    if (diagnostic == MAGNITUDE) return vec3(abs(signal));
    if (diagnostic == SIGNED_SIGNAL) return signedColor(signal);
    if (diagnostic == CONFIDENCE) return vec3(confidence);
    vec3 tint = signedAppearance ? signedColor(signal) : vec3(abs(signal));
    return mix(neutral, tint, confidence);
}

void main()
{
    ivec2 pixel = ivec2(gl_FragCoord.xy) - viewportOrigin;
    // The simulation's row zero is displayed at the top.
    pixel.y = textureSize(field, 0).y / factor - 1 - pixel.y;
    ivec2 base = pixel * factor;
    vec3 sum = vec3(0);
    for (int y = 0; y < factor; ++y) {
        for (int x = 0; x < factor; ++x) {
            sum += displaySample(texelFetch(field, base + ivec2(x, y), 0).rg);
        }
    }
    vec3 linear = sum / float(factor * factor);
    vec3 encoded = mix(12.92 * linear, 1.055 * pow(linear, vec3(1.0 / 2.4)) - 0.055,
                       greaterThan(linear, vec3(0.0031308)));
    color = vec4(encoded, 1.0);
}
