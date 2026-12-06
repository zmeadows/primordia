#version 330 core

in vec2 fragTexCoord;

uniform sampler2D texture0; // A
uniform sampler2D texture1; // B

out vec4 finalColor;

// Safe clamp to display range
float saturate(float x)
{
    return clamp(x, 0.0, 1.0);
}

// Mild detail-emphasizing remap of the scalar field.
// This is the main experiment.
float heightAt(vec2 uv)
{
    float A = texture(texture0, uv).r;
    float B = texture(texture1, uv).r;

    float aDepletion = saturate(1.0 - A);
    float bSignal    = saturate(B);

    // Expand low-amplitude structure:
    // - sqrt(B) reveals weaker B variation
    // - log remap of depleted A also reveals subtle changes
    float bLift = sqrt(bSignal);

    // log2(1 + 3x) maps [0,1] -> [0,2], so divide by 2 to renormalize
    float aLift = log2(1.0 + 3.0 * aDepletion) * 0.5;

    // Weighted blend; emphasize B a bit more
    float detail = 0.35 * aLift + 0.65 * bLift;

    // Mild contrast shaping after remap
    return smoothstep(0.08, 0.92, detail);
}

void main()
{
    const float relief = 13.0;
    const float shininess = 72.0;

    vec2 uv = fragTexCoord;
    vec2 stepSize = 1.0 / vec2(textureSize(texture0, 0));

    // Detail-enhanced scalar field
    float h = heightAt(uv);

    // Central differences on the transformed signal
    float dx = 0.5 * (heightAt(uv + vec2(stepSize.x, 0.0))
                    - heightAt(uv - vec2(stepSize.x, 0.0)));

    float dy = 0.5 * (heightAt(uv + vec2(0.0, stepSize.y))
                    - heightAt(uv - vec2(0.0, stepSize.y)));

    vec3 N = normalize(vec3(-relief * dx, -relief * dy, 1.0));
    vec3 V = vec3(0.0, 0.0, 1.0);

    // Same asymmetric lighting setup
    vec3 L1 = normalize(vec3(-0.7, -0.5, 0.8));
    vec3 L2 = normalize(vec3( 0.8,  0.4, 0.5));
    vec3 H1 = normalize(L1 + V);
    vec3 H2 = normalize(L2 + V);

    float diffuse1  = max(dot(N, L1), 0.0);
    float diffuse2  = max(dot(N, L2), 0.0);
    float specular1 = pow(max(dot(N, H1), 0.0), shininess);
    float specular2 = pow(max(dot(N, H2), 0.0), shininess);

    // Dark blood palette
    vec3 lowColor  = vec3(0.08, 0.004, 0.008);
    vec3 highColor = vec3(0.58, 0.025, 0.035);

    vec3 albedo = mix(lowColor, highColor, smoothstep(0.12, 0.88, h));

    vec3 warm = vec3(1.0, 0.82, 0.72);
    vec3 cool = vec3(0.55, 0.60, 0.72);

    // Ambient + diffuse
    vec3 color = albedo * (0.16
                         + 0.95 * warm * diffuse1
                         + 0.30 * cool * diffuse2);

    // Wet glossy highlights
    color += 0.55 * warm * specular1;
    color += 0.20 * cool * specular2;

    // Slight depth/richness shaping
    color *= mix(0.80, 1.10, smoothstep(0.08, 0.92, h));

    finalColor = vec4(color, 1.0);
}
