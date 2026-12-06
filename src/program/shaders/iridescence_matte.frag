#version 330 core

in vec2 fragTexCoord;
uniform sampler2D texture0;
uniform sampler2D texture1;
out vec4 finalColor;

vec2 concentrations(vec2 uv)
{
    return vec2(texture(texture0, uv).r,
                texture(texture1, uv).r);
}

float heightOf(vec2 ab)
{
    float a = clamp(1.0 - ab.x, 0.0, 1.0);
    float b = clamp(ab.y, 0.0, 1.0);
    return 0.35 * (0.5 * log2(1.0 + 3.0 * a))
         + 0.65 * sqrt(b);
}

float thicknessOf(vec2 ab)
{
    float a = max(ab.x, 0.0);
    float b = max(ab.y, 0.0);
    float composition = b / (a + b + 1e-6);
    float depletion = clamp(1.0 - a, 0.0, 1.0);
    return 100.0 + 650.0 * (0.75 * sqrt(composition)
                          + 0.25 * depletion);
}

vec3 filmColor(float thickness, float cosAngle)
{
    const float ior = 1.45;
    const vec3 wavelength = vec3(650.0, 530.0, 460.0);
    float cosFilm = sqrt(1.0 - (1.0 - cosAngle * cosAngle) / (ior * ior));
    vec3 phase = (12.5663706 * ior * thickness * cosFilm) / wavelength;

    // Approximate filtering of very narrow interference bands.
    vec3 width = fwidth(phase);
    vec3 visibility = exp(-width * width / 24.0);
    return 0.5 - 0.5 * visibility * cos(phase);
}

// Material coverage is independent of the optical thickness and relief.
float coverageOf(vec2 ab)
{
    float signal = 0.5 * (max(1.0 - ab.x, 0.0) + max(ab.y, 0.0));
    return smoothstep(0.38, 0.58, signal);
}

void main()
{
    const float relief = 15.0;
    vec2 uv = fragTexCoord;
    vec2 texel = 1.0 / vec2(textureSize(texture0, 0));
    vec2 ab = concentrations(uv);

    float dx = 0.5 * (heightOf(concentrations(uv + vec2(texel.x, 0.0)))
                    - heightOf(concentrations(uv - vec2(texel.x, 0.0))));
    float dy = 0.5 * (heightOf(concentrations(uv + vec2(0.0, texel.y)))
                    - heightOf(concentrations(uv - vec2(0.0, texel.y))));

    vec3 N = normalize(vec3(-relief * dx, -relief * dy, 1.0));
    vec3 V = vec3(0.0, 0.0, 1.0);
    vec3 R = reflect(-V, N);
    float NoV = clamp(dot(N, V), 0.0, 1.0);

    vec3 film = filmColor(thicknessOf(ab), NoV);
    float fresnel = 0.04 + 0.96 * pow(1.0 - NoV, 5.0);

    // Broad reflected studio lights: a procedural environment.
    vec3 L1 = normalize(vec3(-0.65, -0.45, 0.75));
    vec3 L2 = normalize(vec3(0.75, 0.35, 0.65));
    float key = pow(max(dot(R, L1), 0.0), 5.0);
    float fill = pow(max(dot(R, L2), 0.0), 12.0);

    float reflection = 0.30 + 0.65 * key + 0.35 * fill + 0.5 * fresnel;
    vec3 color = vec3(0.012, 0.016, 0.024) + reflection * film;

    // Small untinted reflections suggest a wet, glossy surface.
    color += 0.22 * pow(max(dot(R, L1), 0.0), 96.0);
    color += 0.12 * pow(max(dot(R, L2), 0.0), 64.0);

    // Mask the entire optical material, including its specular highlights.
    const vec3 background = vec3(0.008);
    color = mix(background, color, coverageOf(ab));

    finalColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
