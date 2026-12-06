#version 330 core

in vec2 fragTexCoord;

uniform sampler2D texture0;
uniform sampler2D texture1;

out vec4 finalColor;

void main()
{
    float A = texture(texture0, fragTexCoord).r;
    float B = texture(texture1, fragTexCoord).r;

    float value = 0.5 * (1.0 - A + B);

    finalColor = vec4(vec3(value), 1.0);
}
