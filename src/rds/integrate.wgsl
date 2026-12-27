struct Parameters {
    diffusion: vec2f,
    feed: f32,
    loss: f32,
    @size(16) dt: f32,
}

@group(0) @binding(0) var source: texture_2d<f32>;
@group(0) @binding(1) var destination: texture_storage_2d<rg32float, write>;
@group(0) @binding(2) var<uniform> params: Parameters;
@group(0) @binding(3) var original: texture_2d<f32>;
@group(0) @binding(4) var<storage, read_write> sum: array<vec2f>;
@group(0) @binding(5) var<storage, read_write> compensation: array<vec2f>;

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
    // Split the feed around A = 0.5 to retain small deviations near the blue
    // equilibrium. Recover A's reaction from the total to avoid cancellation
    // between the feed and AB².
    let db = fma(u.x, u.y, -params.loss) * u.y;
    let near = fma(-params.loss, u.y, 0.5 * params.feed);
    let net = fma(params.feed, 0.5 - u.x, near);
    let reaction = vec2f(net - db, db);
    return params.dt * (params.diffusion * laplacian(p, size, u) + reaction);
}

@compute @workgroup_size(16, 16)
fn euler(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(source);
    if any(id.xy >= size) { return; }
    let u = textureLoad(source, id.xy, 0).rg;
    textureStore(destination, id.xy, vec4f(u + increment(id.xy, size, u), 0.0, 0.0));
}

@compute @workgroup_size(16, 16)
fn rk4_stage1(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(source);
    if any(id.xy >= size) { return; }
    let u = textureLoad(source, id.xy, 0).rg;
    let k1 = increment(id.xy, size, u);
    sum[id.y * size.x + id.x] = k1;
    textureStore(destination, id.xy, vec4f(u + 0.5 * k1, 0.0, 0.0));
}

fn middle_stage(p: vec2u, size: vec2u, fraction: f32) {
    if any(p >= size) { return; }
    let u = textureLoad(original, p, 0).rg;
    let k = increment(p, size, textureLoad(source, p, 0).rg);
    sum[p.y * size.x + p.x] += 2.0 * k;
    textureStore(destination, p, vec4f(u + fraction * k, 0.0, 0.0));
}

@compute @workgroup_size(16, 16)
fn rk4_stage2(@builtin(global_invocation_id) id: vec3u) {
    middle_stage(id.xy, textureDimensions(source), 0.5);
}

@compute @workgroup_size(16, 16)
fn rk4_stage3(@builtin(global_invocation_id) id: vec3u) {
    middle_stage(id.xy, textureDimensions(source), 1.0);
}

fn weighted_increment(p: vec2u, size: vec2u) -> vec2f {
    let k4 = increment(p, size, textureLoad(source, p, 0).rg);
    return (sum[p.y * size.x + p.x] + k4) / 6.0;
}

@compute @workgroup_size(16, 16)
fn rk4_finish(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(source);
    if any(id.xy >= size) { return; }
    let u = textureLoad(original, id.xy, 0).rg;
    let delta = weighted_increment(id.xy, size);
    textureStore(destination, id.xy, vec4f(u + delta, 0.0, 0.0));
}

@compute @workgroup_size(16, 16)
fn rk4_finish_compensated(@builtin(global_invocation_id) id: vec3u) {
    let size = textureDimensions(source);
    if any(id.xy >= size) { return; }
    let i = id.y * size.x + id.x;
    let u = textureLoad(original, id.xy, 0).rg;
    let delta = weighted_increment(id.xy, size);
    let y = delta - compensation[i];
    let t = u + y;
    // Recover signed rounded movement. Direct (t - u) - y lost sub-ULP
    // increments on tested drivers. Recheck this workaround on new backends.
    let distance = max(t, u) - min(t, u);
    let movement = select(-distance, distance, t >= u);
    compensation[i] = movement - y;
    textureStore(destination, id.xy, vec4f(t, 0.0, 0.0));
}
