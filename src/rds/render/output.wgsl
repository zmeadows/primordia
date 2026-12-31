// The display consumer samples the stored codes through an unorm view.
@group(1) @binding(0) var display: texture_storage_2d<rgba8unorm, write>;
@group(1) @binding(1) var linear: texture_storage_2d<rgba32float, write>;

fn srgb(rgb: vec3f) -> vec3f {
    let c = saturate(rgb);
    return select(1.055 * pow(c, vec3f(1.0 / 2.4)) - 0.055, 12.92 * c, c <= vec3f(0.0031308));
}

@compute @workgroup_size(8, 8)
fn write_display(@builtin(global_invocation_id) id: vec3u) {
    if any(id.xy >= textureDimensions(display)) { return; }
    // Direct unorm storage biased near-half codes downward on NVIDIA.
    let codes = round(255.0 * srgb(resolve_pixel(id.xy)));
    textureStore(display, id.xy, vec4f(codes / 255.0, 1));
}

@compute @workgroup_size(8, 8)
fn write_linear(@builtin(global_invocation_id) id: vec3u) {
    if any(id.xy >= textureDimensions(linear)) { return; }
    textureStore(linear, id.xy, vec4f(resolve_pixel(id.xy), 1));
}
