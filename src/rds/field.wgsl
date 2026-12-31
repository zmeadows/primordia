// Matches Coordinates::uniforms. Axis indices include the sampling margins.
struct FieldParams {
    grid: vec4u,       // width, height, pitch in pairs, first Y entry
    sampling: vec4u,   // sites per axis, first output row, margins (zw)
    frame: vec4u,      // first xy, exclusive end xy
    mode: vec4u,       // observable, species, transform, signed
    coeff: vec4f,      // diffusion A/B, feed, combined loss
    reference: vec4f,  // offset high/low, q, q²
    scale: vec4f,      // span, knee, asinh denominator, confidence midpoint
}

struct Axis {
    origin: i32,
    fraction: f32,
}

@group(0) @binding(0) var<storage, read> cells: array<vec2f>;
@group(0) @binding(1) var<storage, read> axes: array<Axis>;
@group(0) @binding(2) var<uniform> field: FieldParams;

const CONCENTRATION = 0u;
const DEVIATION = 1u;
const RATE = 2u;
const TOTAL_RATE = 3u;
const ACTIVITY = 4u;
const CURVATURE = 5u;
const SHAPE = 6u;
const GRADIENT = 7u;

const VALID = 0u;
const OUTSIDE = 1u;
const UNDEFINED = 2u;
const UNUSABLE = 3u;

struct Sample {
    raw: f32,
    shifted: f32, // Concentration relative to the window origin, otherwise raw.
    confidence: f32,
    status: u32,
}

fn in_frame(index: vec2u) -> bool {
    return all(index >= field.frame.xy) && all(index < field.frame.zw);
}

// Only reconstruction taps wrap. Even the outer stencil is within two
// cells of the domain, so at most one correction per axis is needed.
fn tap(pos: vec2i) -> vec2f {
    let size = vec2i(field.grid.xy);
    let p = select(pos, pos + size, pos < vec2i(0));
    let ij = vec2u(select(p, p - size, p >= size));
    return cells[ij.y * field.grid.z + ij.x];
}

// As in the integrator, this assumes a healthy endpoint with representable
// intermediate differences, diffusion and reaction. A later clip cannot
// recover from overflow or a corrupted simulation.
// For concentrations and deviations reconstruct raw and offset coordinates
// together. For dynamics reconstruct signed native rates before taking norms.
fn native_value(i: vec2i) -> vec2f {
    let c = tap(i);
    if field.mode.x < RATE {
        let v = c[field.mode.y];
        return vec2f(v, v - field.reference.x);
    }

    // Match integrate.wgsl's difference grouping and split reaction.
    let axial = ((tap(i + vec2i(0, -1)) - c) + (tap(i + vec2i(0, 1)) - c))
              + ((tap(i + vec2i(-1, 0)) - c) + (tap(i + vec2i(1, 0)) - c));
    let diagonal = ((tap(i + vec2i(-1, -1)) - c) + (tap(i + vec2i(1, 1)) - c))
                 + ((tap(i + vec2i(1, -1)) - c) + (tap(i + vec2i(-1, 1)) - c));
    let k = field.coeff;
    let diffusion = k.xy * ((axial + 0.25 * diagonal) / 5.0);
    let near = fma(-k.w, c.y, 0.5 * k.z);
    let net = fma(k.z, 0.5 - c.x, near);
    if field.mode.x == TOTAL_RATE {
        // Exchange cancels analytically. Total uses lane A.
        return vec2f((diffusion.x + diffusion.y) + net, 0.0);
    }
    let db = fma(c.x, c.y, -k.w) * c.y;
    return diffusion + vec2f(net - db, db);
}

fn magnitude(v: vec2f) -> f32 {
    // Only the scale is bounded, to keep the divisor in WGSL's accuracy
    // range even for zero. Subnormal inputs may still flush to zero.
    let scale = clamp(max(abs(v.x), abs(v.y)), 0x1p-126, 0x1p126);
    return scale * length(v / scale);
}

fn confidence(strength: f32) -> f32 {
    let mid = field.scale.w;
    if mid == 0.0 { return 1.0; }
    let r = min(strength, mid) / max(strength, mid);
    let square = r * r;
    return select(1.0, square, strength <= mid) / (1.0 + square);
}

// Cubic B-spline weights for the stored coefficients and quadratic weights
// for their first differences. Second differences use linear weights.
fn cubic(t: f32) -> vec4f {
    let u = 1.0 - t;
    return vec4f(u * u * u, 4.0 + t * t * (3.0 * t - 6.0),
                 4.0 + u * u * (3.0 * u - 6.0), t * t * t) / 6.0;
}

fn quadratic(t: f32) -> vec3f {
    let u = 1.0 - t;
    return vec3f(0.5 * u * u, 0.5 + t * u, 0.5 * t * t);
}

// Ordinary subtraction here lost weak Hessians on native Vulkan.
fn difference(a: vec4f, b: vec4f) -> vec4f {
    let d = max(a, b) - min(a, b);
    return select(-d, d, a >= b);
}

struct Derivatives {
    g: vec2f,
    h: vec3f, // xx, xy, yy
}

fn derivatives(i: vec2i, t: vec2f) -> Derivatives {
    let species = field.mode.y;
    let kx = quadratic(t.x);
    let ky = quadratic(t.y);
    var rows: array<vec4f, 4>;
    var gx: vec4f;
    var xx: vec4f;
    for (var j = 0; j < 4; j++) {
        let p = i + vec2i(-1, j - 1);
        let row = vec4f(tap(p)[species], tap(p + vec2i(1, 0))[species],
                        tap(p + vec2i(2, 0))[species], tap(p + vec2i(3, 0))[species]);
        rows[j] = row;
        let dx = difference(row.yzww, row).xyz;
        if field.mode.x != SHAPE {
            gx[j] = dot(dx, kx);
        }
        if field.mode.x != GRADIENT {
            xx[j] = dot(dx.yz - dx.xy, vec2f(1.0 - t.x, t.x));
        }
    }

    let a = difference(rows[1], rows[0]);
    let b = difference(rows[2], rows[1]);
    let c = difference(rows[3], rows[2]);
    let wx = cubic(t.x);
    let wy = cubic(t.y);
    var result: Derivatives;
    if field.mode.x != SHAPE {
        let gy = a * ky.x + b * ky.y + c * ky.z;
        result.g = vec2f(dot(gx, wy), dot(gy, wx)) * field.reference.z;
    }
    if field.mode.x != GRADIENT {
        let yy = (b - a) * (1.0 - t.y) + (c - b) * t.y;
        let xy = vec3f(dot(a.yzw - a.xyz, kx), dot(b.yzw - b.xyz, kx), dot(c.yzw - c.xyz, kx));
        result.h = vec3f(dot(xx, wy), dot(xy, ky), dot(yy, wx)) * field.reference.w;
    }
    return result;
}

fn geometry(d: Derivatives) -> Sample {
    if field.mode.x == SHAPE {
        let m = max(abs(d.h.x), max(abs(d.h.y), abs(d.h.z)));
        if m == 0.0 { return Sample(0, 0, 0, UNDEFINED); }
        if m < 0x1p-126 || m > 0x1p126 { return Sample(0, 0, 0, UNUSABLE); }
        // Combine the diagonal before scaling. Separate divisions left a
        // nonzero trace even for exactly opposite entries on Vulkan.
        let trace = (d.h.x + d.h.z) / m;
        let gap = magnitude(vec2f(d.h.x - d.h.z, 2.0 * d.h.y) / m);
        let curvedness = m * (0.5 * length(vec2f(trace, gap)));
        var shape = 0.0;
        if gap == 0.0 {
            shape = -sign(trace);
        } else if trace != 0.0 {
            shape = atan2(-trace, gap) * (2.0 / 3.141592653589793);
        }
        return Sample(shape, shape, confidence(curvedness), VALID);
    }

    let g = magnitude(d.g);
    if field.mode.x == GRADIENT {
        return Sample(g, g, 1, VALID);
    }
    if g == 0.0 { return Sample(0, 0, 0, UNDEFINED); }
    if g < 0x1p-126 || g > 0x1p126 { return Sample(0, 0, 0, UNUSABLE); }
    // Rising-normal curvature is the second derivative along the unit
    // tangent divided by gradient strength. Check range before dividing.
    let n = d.g / g;
    let bending = dot(d.h, vec3f(n.y * n.y, -2.0 * n.x * n.y, n.x * n.x));
    if g < 1.0 && abs(bending) > g * 0x1.fffffep127 {
        return Sample(0, 0, 0, UNUSABLE);
    }
    let curvature = bending / g;
    return Sample(curvature, curvature, confidence(g), VALID);
}

// A neighbor outside the composition is still available inside the domain.
fn sample_field(index: vec2u) -> Sample {
    let x = axes[index.x];
    let y = axes[field.grid.w + index.y];
    if x.origin == -2 || y.origin == -2 { return Sample(0, 0, 0, OUTSIDE); }
    let i = vec2i(x.origin, y.origin);
    let t = vec2f(x.fraction, y.fraction);
    if field.mode.x >= CURVATURE {
        return geometry(derivatives(i, t));
    }

    let a = native_value(i);
    let b = native_value(i + vec2i(1, 0));
    let c = native_value(i + vec2i(0, 1));
    let d = native_value(i + vec2i(1, 1));
    let top = a + t.x * (b - a);
    let bottom = c + t.x * (d - c);
    let value = top + t.y * (bottom - top);
    if field.mode.x <= DEVIATION {
        let shifted = value.y - field.reference.y;
        let raw = select(shifted, value.x, field.mode.x == CONCENTRATION);
        return Sample(raw, shifted, 1, VALID);
    }
    var raw = value[field.mode.y];
    if field.mode.x == ACTIVITY {
        raw = magnitude(value);
    }
    return Sample(raw, raw, 1, VALID);
}

// For valid samples. Keep signed output in [-1,1] and unsigned in [0,1].
fn normalized(s: Sample) -> f32 {
    let v = s.shifted;
    let x = abs(v);
    if x == 0.0 || (field.mode.w == 0u && v < 0.0) { return 0.0; }
    let span = field.scale.x;
    if x >= span { return sign(v); }
    let denominator = field.scale.z;
    if denominator == 0.0 {
        // Linear, square, or the host-selected linear limit of asinh.
        let u = min(1.0, x / span);
        return sign(v) * select(u, u * u, field.mode.z == 2u);
    }

    let knee = field.scale.y;
    var a: f32;
    if x / 4096.0 > knee {
        // Form neither the possibly overflowing ratio nor its square.
        a = log(x) - log(knee) + 0.6931471805599453;
    } else {
        let r = x / knee;
        if r < 0.03125 {
            a = r * (1.0 - r * r / 6.0);
        } else {
            a = log(r + sqrt(1.0 + r * r));
        }
    }
    return sign(v) * min(1.0, a / denominator);
}
