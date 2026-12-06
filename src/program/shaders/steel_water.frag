#version 330 core

in vec2 fragTexCoord;

uniform sampler2D texture0; // A
uniform sampler2D texture1; // B

out vec4 finalColor;

float saturate(float x)
{
    return clamp(x, 0.0, 1.0);
}

vec2 sampleAB(vec2 uv)
{
    return vec2(texture(texture0, uv).r,
                texture(texture1, uv).r);
}

// Conservative raw signal for deciding where water exists.
float waterSignalOf(vec2 ab)
{
    float A = ab.x;
    float B = ab.y;

    return 0.5 * (saturate(1.0 - A) + saturate(B));
}

// More detailed nonlinear remap for shaping the water surface.
float heightOf(vec2 ab)
{
    float A = ab.x;
    float B = ab.y;

    float aLift = 0.5 * log2(1.0 + 3.0 * saturate(1.0 - A));
    float bLift = sqrt(saturate(B));

    return smoothstep(0.08, 0.92, 0.35 * aLift + 0.65 * bLift);
}

// Very lightweight brushed-steel pattern.
float brushedSteelGrain(vec2 p)
{
    // Brushing runs mostly horizontally.
    float coarse = sin(p.y * 0.20 + 0.8 * sin(p.y * 0.63));
    float fine   = sin(p.y * 2.20 + 0.3 * sin(p.y * 5.10));
    float micro  = sin(p.y * 12.0);

    float grain = 0.5
                + 0.22 * coarse
                + 0.08 * fine
                + 0.03 * micro;

    return clamp(grain, 0.0, 1.0);
}

void main()
{
    vec2 uv = fragTexCoord;
    vec2 dims = vec2(textureSize(texture0, 0));
    vec2 stepSize = 1.0 / dims;

    vec2 ab = sampleAB(uv);

    // Where water exists.
    float rawSignal = waterSignalOf(ab);
    float waterMask = smoothstep(0.40, 0.62, rawSignal);

    // Height field used only for the water surface.
    float h = heightOf(ab);

    float hx1 = heightOf(sampleAB(uv + vec2(stepSize.x, 0.0)));
    float hx0 = heightOf(sampleAB(uv - vec2(stepSize.x, 0.0)));
    float hy1 = heightOf(sampleAB(uv + vec2(0.0, stepSize.y)));
    float hy0 = heightOf(sampleAB(uv - vec2(0.0, stepSize.y)));

    float dx = 0.5 * (hx1 - hx0);
    float dy = 0.5 * (hy1 - hy0);

    // Stronger relief only where water exists.
    float relief = mix(2.0, 18.0, waterMask);
    vec3 N = normalize(vec3(-relief * dx, -relief * dy, 1.0));
    vec3 V = vec3(0.0, 0.0, 1.0);

    // Two lights.
    vec3 L1 = normalize(vec3(-0.65, -0.45, 0.80));
    vec3 L2 = normalize(vec3( 0.70,  0.35, 0.55));

    vec3 H1 = normalize(L1 + V);
    vec3 H2 = normalize(L2 + V);

    float d1 = max(dot(N, L1), 0.0);
    float d2 = max(dot(N, L2), 0.0);

    // ---------- Stainless steel base ----------
    vec2 p = uv * dims;

    float grain = brushedSteelGrain(p);

    // Slight directional anisotropy in the steel appearance.
    vec3 steelDark  = vec3(0.22, 0.23, 0.24);
    vec3 steelLight = vec3(0.62, 0.64, 0.66);

    vec3 steelAlbedo = mix(steelDark, steelLight, grain);

    float steelSpec1 = pow(max(dot(N, H1), 0.0), 48.0);
    float steelSpec2 = pow(max(dot(N, H2), 0.0), 22.0);

    vec3 steelColor = steelAlbedo * (0.32 + 0.72 * d1 + 0.28 * d2);
    steelColor += 0.22 * vec3(0.95, 0.96, 0.98) * steelSpec1;
    steelColor += 0.08 * vec3(0.70, 0.76, 0.84) * steelSpec2;

    // ---------- Water layer ----------
    // Water is mostly clear; use steel underneath as the transmitted base.
    vec3 waterTint = vec3(0.96, 0.98, 1.00);

    float waterSpec1 = pow(max(dot(N, H1), 0.0), 160.0);
    float waterSpec2 = pow(max(dot(N, H2), 0.0), 72.0);

    float fresnel = 0.02 + 0.98 * pow(1.0 - max(dot(N, V), 0.0), 5.0);

    // Slight deepening in thicker / more active regions.
    float thicknessShade = mix(0.92, 1.06, h);

    vec3 transmitted = steelColor * waterTint * thicknessShade;
    vec3 reflected   = vec3(1.00, 1.00, 1.00) * waterSpec1
                     + vec3(0.70, 0.78, 0.90) * 0.35 * waterSpec2
                     + vec3(0.30, 0.36, 0.42) * 0.18 * fresnel;

    vec3 waterColor = transmitted + reflected;

    // Optional bead-edge emphasis: make rivulet boundaries slightly crisper.
    float edge = length(vec2(dx, dy));
    float edgeBoost = smoothstep(0.01, 0.08, edge);

    waterColor += 0.10 * edgeBoost * vec3(0.85, 0.90, 0.96);

    // Blend steel and water.
    vec3 color = mix(steelColor, waterColor, waterMask);

    finalColor = vec4(color, 1.0);
}
