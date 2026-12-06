#version 330 core

in vec2 fragTexCoord;

uniform sampler2D texture0; // A
uniform sampler2D texture1; // B

out vec4 finalColor;

const float BAND_COUNT = 6.0;
const float INK_WIDTH = 0.48;

float baseSignal(vec2 uv)
{
    float A = texture(texture0, uv).r;
    float B = texture(texture1, uv).r;

    float aLift = 0.5 * log2(1.0 + 3.0 * clamp(1.0 - A, 0.0, 1.0));
    float bLift = sqrt(clamp(B, 0.0, 1.0));
    float reaction = 2.0 * sqrt(clamp(A * B * B, 0.0, 1.0));

    return 0.30 * aLift + 0.55 * bLift + 0.15 * reaction;
}

void main()
{
    float s = baseSignal(fragTexCoord);
    float bands = s * BAND_COUNT;

    // Distance from the center of the nearest black band.
    float distance = abs(mod(bands, 2.0) - 1.0);

    // Antialias the ink boundaries.
    float aa = max(0.5 * fwidth(bands), 0.0001);

    float ink = 1.0 - smoothstep(
        INK_WIDTH - aa,
        INK_WIDTH + aa,
        distance
    );

    vec3 paper = vec3(0.98, 0.98, 0.96);
    vec3 black = vec3(0.02);

    finalColor = vec4(mix(paper, black, ink), 1.0);
}
