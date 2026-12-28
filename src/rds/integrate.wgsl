struct Parameters {
    diffusion: vec2f,
    feed: f32,
    loss: f32,
    dt: f32,
    pitch: u32,
    size: vec2u,
}

@group(0) @binding(0) var<storage, read> source: array<vec2f>;
@group(0) @binding(1) var<storage, read_write> destination: array<vec2f>;
@group(0) @binding(2) var<uniform> params: Parameters;
@group(0) @binding(5) var<storage, read_write> compensation: array<vec2f>;

// Each invocation contributes 4 adjacent vertical centers to this tile.
// Successive stencils shrink 34² inputs to 32², 30², 28² and 26² outputs.
// Two 8 KiB planes suffice because V3 can reuse V1 after the second barrier.
const tile = vec2u(26u, 26u);
var<workgroup> odd: array<vec2f, 1024>;
var<workgroup> even: array<vec2f, 1024>;

// Each axis n is at least 16. Even spare inputs range from -4 to 29 for a
// single tile and at most n+28 for multiple tiles. One addition or up to two
// subtractions suffice. The second subtraction matters at n = 27.
fn wrap(shifted: u32, radius: u32, size: u32) -> u32 {
    var p = select(shifted - radius, shifted + size - radius, shifted < radius);
    p = select(p, p - size, p >= size);
    return select(p, p - size, p >= size);
}

struct Row {
    left: vec2f,
    mid: vec2f,
    right: vec2f,
}

fn original_row(x: vec3u, shifted_y: u32) -> Row {
    let i = wrap(shifted_y, 4u, params.size.y) * params.pitch;
    return Row(source[i + x.x], source[i + x.y], source[i + x.z]);
}

fn odd_row(j: u32) -> Row {
    return Row(odd[j - 1u], odd[j], odd[j + 1u]);
}

fn even_row(j: u32) -> Row {
    return Row(even[j - 1u], even[j], even[j + 1u]);
}

// Subtract before summing to preserve weak perturbations. Keep the same
// grouping and split reaction at all four stages.
fn increment(n: Row, c: Row, s: Row) -> vec2f {
    let u = c.mid;
    let axial = ((n.mid - u) + (s.mid - u)) + ((c.left - u) + (c.right - u));
    let diagonal = ((n.left - u) + (s.right - u)) + ((n.right - u) + (s.left - u));
    let lap = (axial + 0.25 * diagonal) / 5.0;
    // Split the feed around A = 0.5 to retain small deviations near the blue
    // equilibrium. Recover A's reaction from the total to avoid cancellation
    // between the feed and AB².
    let db = fma(u.x, u.y, -params.loss) * u.y;
    let near = fma(-params.loss, u.y, 0.5 * params.feed);
    let net = fma(params.feed, 0.5 - u.x, near);
    let reaction = vec2f(net - db, db);
    return params.dt * (params.diffusion * lap + reaction);
}

// Only the owner accesses R. Write a different endpoint so the old
// concentration remains available to all overlapping groups.
fn finish(i: u32, u: vec2f, delta: vec2f) {
    let y = delta - compensation[i];
    let t = u + y;
    // Recover signed rounded movement. Direct (t - u) - y lost sub-ULP
    // increments on tested drivers. Recheck this workaround on new backends.
    let distance = max(t, u) - min(t, u);
    let movement = select(-distance, distance, t >= u);
    compensation[i] = movement - y;
    destination[i] = t;
}

// Keep the four slots explicit. Every increment can feed the weighted sum,
// even where neighboring groups duplicate halo work. A separate halo path
// changed FP32 rounding at tile seams with fractional dt. Even exporting k4
// for diagnostics can change the endpoint. All lanes reach all three barriers.
fn step_tile(origin: vec2u, lane: vec2u) {
    // V1. Each group loads U through radius four. Consecutive stencils
    // overlap in two of their three rows. Retain original centers and k1.
    let top = lane.y * 4u;
    let x = wrap(origin.x + lane.x, 3u, params.size.x);
    let left = select(x - 1u, params.size.x - 1u, x == 0u);
    let right = select(x + 1u, 0u, x + 1u == params.size.x);
    let cols = vec3u(left, x, right);
    let y = origin.y + top;
    let input0 = original_row(cols, y + 0u);
    let input1 = original_row(cols, y + 1u);
    let input2 = original_row(cols, y + 2u);
    let input3 = original_row(cols, y + 3u);
    let input4 = original_row(cols, y + 4u);
    let input5 = original_row(cols, y + 5u);
    let j0 = (top + 0u) * 32u + lane.x;
    let u0 = input1.mid;
    var sum0 = increment(input0, input1, input2);
    odd[j0] = u0 + 0.5 * sum0;
    let j1 = (top + 1u) * 32u + lane.x;
    let u1 = input2.mid;
    var sum1 = increment(input1, input2, input3);
    odd[j1] = u1 + 0.5 * sum1;
    let j2 = (top + 2u) * 32u + lane.x;
    let u2 = input3.mid;
    var sum2 = increment(input2, input3, input4);
    odd[j2] = u2 + 0.5 * sum2;
    let j3 = (top + 3u) * 32u + lane.x;
    let u3 = input4.mid;
    var sum3 = increment(input3, input4, input5);
    odd[j3] = u3 + 0.5 * sum3;
    workgroupBarrier();

    // V2. Read V1, write the other plane.
    if lane.x >= 1u && lane.x < 31u && top + 4u > 1u && top < 31u {
        if top + 0u >= 1u && top + 0u < 31u {
            let k = increment(odd_row(j0 - 32u), odd_row(j0), odd_row(j0 + 32u));
            sum0 += 2.0 * k;
            even[j0] = u0 + 0.5 * k;
        }
        if top + 1u >= 1u && top + 1u < 31u {
            let k = increment(odd_row(j1 - 32u), odd_row(j1), odd_row(j1 + 32u));
            sum1 += 2.0 * k;
            even[j1] = u1 + 0.5 * k;
        }
        if top + 2u >= 1u && top + 2u < 31u {
            let k = increment(odd_row(j2 - 32u), odd_row(j2), odd_row(j2 + 32u));
            sum2 += 2.0 * k;
            even[j2] = u2 + 0.5 * k;
        }
        if top + 3u >= 1u && top + 3u < 31u {
            let k = increment(odd_row(j3 - 32u), odd_row(j3), odd_row(j3 + 32u));
            sum3 += 2.0 * k;
            even[j3] = u3 + 0.5 * k;
        }
    }
    workgroupBarrier();

    // V3. The preceding barrier retires every V1 reader.
    if lane.x >= 2u && lane.x < 30u && top + 4u > 2u && top < 30u {
        if top + 0u >= 2u && top + 0u < 30u {
            let k = increment(even_row(j0 - 32u), even_row(j0), even_row(j0 + 32u));
            sum0 += 2.0 * k;
            odd[j0] = u0 + k;
        }
        if top + 1u >= 2u && top + 1u < 30u {
            let k = increment(even_row(j1 - 32u), even_row(j1), even_row(j1 + 32u));
            sum1 += 2.0 * k;
            odd[j1] = u1 + k;
        }
        if top + 2u >= 2u && top + 2u < 30u {
            let k = increment(even_row(j2 - 32u), even_row(j2), even_row(j2 + 32u));
            sum2 += 2.0 * k;
            odd[j2] = u2 + k;
        }
        if top + 3u >= 2u && top + 3u < 30u {
            let k = increment(even_row(j3 - 32u), even_row(j3), even_row(j3 + 32u));
            sum3 += 2.0 * k;
            odd[j3] = u3 + k;
        }
    }
    workgroupBarrier();

    // Final step. Discard spare outputs only after the last barrier.
    if lane.x >= 3u && lane.x < 29u && top + 4u > 3u && top < 29u {
        let p0 = origin + vec2u(lane.x, top + 0u) - 3u;
        if top + 0u >= 3u && top + 0u < 29u && all(p0 < params.size) {
            let k = increment(odd_row(j0 - 32u), odd_row(j0), odd_row(j0 + 32u));
            let i = p0.y * params.pitch + p0.x;
            finish(i, u0, (sum0 + k) / 6.0);
        }
        let p1 = origin + vec2u(lane.x, top + 1u) - 3u;
        if top + 1u >= 3u && top + 1u < 29u && all(p1 < params.size) {
            let k = increment(odd_row(j1 - 32u), odd_row(j1), odd_row(j1 + 32u));
            let i = p1.y * params.pitch + p1.x;
            finish(i, u1, (sum1 + k) / 6.0);
        }
        let p2 = origin + vec2u(lane.x, top + 2u) - 3u;
        if top + 2u >= 3u && top + 2u < 29u && all(p2 < params.size) {
            let k = increment(odd_row(j2 - 32u), odd_row(j2), odd_row(j2 + 32u));
            let i = p2.y * params.pitch + p2.x;
            finish(i, u2, (sum2 + k) / 6.0);
        }
        let p3 = origin + vec2u(lane.x, top + 3u) - 3u;
        if top + 3u >= 3u && top + 3u < 29u && all(p3 < params.size) {
            let k = increment(odd_row(j3 - 32u), odd_row(j3), odd_row(j3 + 32u));
            let i = p3.y * params.pitch + p3.x;
            finish(i, u3, (sum3 + k) / 6.0);
        }
    }
}

@compute @workgroup_size(32, 8)
fn wholeF(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_id) lane: vec3u) {
    step_tile(group.xy * tile, lane.xy);
}

// Reflect the group index, including the partial last group, before scaling.
@compute @workgroup_size(32, 8)
fn wholeR(@builtin(workgroup_id) group: vec3u, @builtin(num_workgroups) count: vec3u,
          @builtin(local_invocation_id) lane: vec3u) {
    step_tile(vec2u(group.x, count.y - 1u - group.y) * tile, lane.xy);
}
