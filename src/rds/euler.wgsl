struct Parameters {
    diffusion: vec2f,
    feed: f32,
    loss: f32,
    @size(16) dt: f32,
}

@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var destination: texture_storage_2d<rg32float, write>;
@group(0) @binding(2) var<uniform> params: Parameters;

fn difference(x: u32, y: u32, center: vec2f) -> vec2f {
    return textureLoad(source, vec2u(x, y), 0).rg - center;
}

fn laplacian(p: vec2u, size: vec2u, u: vec2f) -> vec2f {
    let prev = select(p - 1u, size - 1u, p == vec2u(0));
    let next = select(p + 1u, vec2u(0), p + 1u == size);

    // Difference before summing so weak perturbations survive the stencil.
    let axial = (difference(p.x, prev.y, u) + difference(p.x, next.y, u))
              + (difference(prev.x, p.y, u) + difference(next.x, p.y, u));
    let diagonal = (difference(prev.x, prev.y, u) + difference(next.x, next.y, u))
                 + (difference(next.x, prev.y, u) + difference(prev.x, next.y, u));
    return (axial + 0.25 * diagonal) / 5.0;
}

fn increment(p: vec2u, size: vec2u, u: vec2f) -> vec2f {
    let ab = u.x * u.y;
    let reaction = vec2f(params.feed * (1.0 - u.x) - ab * u.y, (ab - params.loss) * u.y);
    return params.dt * (params.diffusion * laplacian(p, size, u) + reaction);
}

@compute @workgroup_size(16, 16)
fn euler(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(source);
    if any(id.xy >= size) { return; }
    let u = textureLoad(source, id.xy, 0).rg;
    textureStore(destination, id.xy, vec4f(u + increment(id.xy, size, u), 0.0, 0.0));
}
