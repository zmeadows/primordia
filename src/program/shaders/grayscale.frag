#version 460 core

in vec2 fragTexCoord;

layout(binding = 0) uniform sampler2D concentrations; // A in red, B in green

out vec4 finalColor;

void main()
{
    vec2 AB = texture(concentrations, fragTexCoord).rg;
    float A = AB.r;
    float B = AB.g;

    float value = 0.5 * (1.0 - A + B);

    finalColor = vec4(vec3(value), 1.0);
}
