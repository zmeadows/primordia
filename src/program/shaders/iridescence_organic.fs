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

vec3 interference(float opticalPath, vec3 wavelength)
{
    vec3 phase = 6.2831853 * opticalPath / wavelength;
    vec3 width = fwidth(phase);
    vec3 visibility = exp(-width * width / 24.0);
    return 0.5 - 0.5 * visibility * cos(phase);
}

vec3 filmColor(float thickness, float cosAngle)
{
    const float ior = 1.38;
    const vec3 wavelength = vec3(650.0, 530.0, 460.0);
    const vec3 bandwidth = vec3(30.0, 35.0, 25.0);

    float cosFilm = sqrt(1.0 - (1.0 - cosAngle * cosAngle) / (ior * ior));
    float opticalPath = 2.0 * ior * thickness * cosFilm;

    // Average neighboring wavelengths to soften the interference colors.
    // This is an RGB approximation, not a spectral colorimetric model.
    return 0.25 * interference(opticalPath, wavelength - bandwidth)
         + 0.50 * interference(opticalPath, wavelength)
         + 0.25 * interference(opticalPath, wavelength + bandwidth);
}

void main()
{
    const float relief = 7.0;
    const float thicknessBase = 155.0;
    const float thicknessRange = 210.0;
    const float backgroundThreshold = 0.10;
    const float foregroundThreshold = 0.30;

    vec2 uv = fragTexCoord;
    vec2 texel = 1.0 / vec2(textureSize(texture0, 0));
    vec2 ab = concentrations(uv);
    float a = max(ab.x, 0.0);
    float b = max(ab.y, 0.0);

    // Reuse the same five dual-field samples for slope and curvature.
    float h = heightOf(ab);
    float left  = heightOf(concentrations(uv - vec2(texel.x, 0.0)));
    float right = heightOf(concentrations(uv + vec2(texel.x, 0.0)));
    float up    = heightOf(concentrations(uv - vec2(0.0, texel.y)));
    float down  = heightOf(concentrations(uv + vec2(0.0, texel.y)));

    vec2 gradient = 0.5 * vec2(right - left, down - up);
    float curvature = left + right + up + down - 4.0 * h;
    vec3 N = normalize(vec3(-relief * gradient, 1.0));
    vec3 V = vec3(0.0, 0.0, 1.0);

    // Film thickness: composition, A depletion and subtle local curvature.
    float composition = b / (a + b + 1e-6);
    float depletion = clamp(1.0 - a, 0.0, 1.0);
    float thickness = thicknessBase + thicknessRange *
                      (0.80 * sqrt(composition) + 0.20 * depletion);
    thickness += 15.0 * clamp(8.0 * curvature, -1.0, 1.0);

    float NoV = clamp(dot(N, V), 0.0, 1.0);
    vec3 film = filmColor(thickness, NoV);
    float luminance = dot(film, vec3(0.2126, 0.7152, 0.0722));
    film = mix(film, vec3(luminance), 0.25);

    // Soft, asymmetric lighting rather than polished-metal reflections.
    vec3 L1 = normalize(vec3(-0.7, -0.5, 0.9));
    vec3 L2 = normalize(vec3(0.6, 0.8, 0.5));
    float key = max(dot(N, L1), 0.0);
    float fill = max(dot(N, L2), 0.0);
    float rim = pow(1.0 - NoV, 2.0);
    float edge = 1.0 - exp(-8.0 * length(gradient));

    // A*B^2 controls a faint internal glow rather than film thickness.
    float reaction = clamp(12.0 * a * b * b, 0.0, 1.0);
    vec3 tissue = mix(vec3(0.018, 0.045, 0.055),
                      vec3(0.055, 0.10, 0.085), depletion);
    vec3 color = (tissue + 0.70 * film) * (0.28 + 0.60 * key + 0.20 * fill);
    color += 0.18 * film * reaction;
    color += 0.15 * film * rim * edge;

    // Dark negative space. Mask all lighting, not just the base material.
    float membrane = smoothstep(backgroundThreshold, foregroundThreshold, b);
    vec3 background = vec3(0.003, 0.006, 0.009);
    color = mix(background, color, membrane);

    finalColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
