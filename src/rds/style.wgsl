// Three 16-byte rows followed by paired edges, matching Coordinates::uniforms.
struct Style {
    samples: u32,
    bands: u32,        // zero for continuous shading
    interpretation: u32,
    reversed: u32,
    first: u32,        // first palette stop
    intervals: u32,
    background: vec3f, // linear RGB, negative for neutral
    edges: array<vec4f, 32>, // two high/low pairs per row
}

@group(0) @binding(3) var<uniform> style: Style;
@group(0) @binding(4) var<storage, read> stops: array<vec4f>;

const SIGNED = 1u;
const CONFIDENCE = 2u;

fn palette(t: f32) -> vec3f {
    let last = style.intervals;
    let x = saturate(t) * f32(last);
    let i = u32(x);
    let j = min(i + 1u, last);
    // Reverse the indices so an exactly represented stop stays exact.
    let pair = vec2u(i, j);
    let at = style.first + select(pair, vec2u(last) - pair, style.reversed != 0u);
    return mix(stops[at.x].rgb, stops[at.y].rgb, x - f32(i));
}

// A phase-dependent rounding of spline weights can turn a constant
// trace-free saddle into alternating zero and nonzero shape. For bands,
// recover the constant Hessian only when each family of pure and mixed
// second-difference coefficients agrees exactly.
fn shape_value(g: vec2u, raw: f32) -> f32 {
    let p = vec2i(axes[g.x].origin, axes[field.grid.w + g.y].origin) - 1;
    let k = field.mode.y;
    var prev: vec4f;
    var dy: vec4f;
    var h: vec3f;
    for (var j = 0; j < 4; j++) {
        let l = p + vec2i(0, j);
        let v = vec4f(tap(l)[k], tap(l + vec2i(1, 0))[k],
                      tap(l + vec2i(2, 0))[k], tap(l + vec2i(3, 0))[k]);
        let dx = difference(v.yzww, v).xyz;
        let xx = dx.yz - dx.xy;
        if j == 0 { h.x = xx.x; }
        if any(xx != vec2f(h.x)) { return raw; }
        if j > 0 {
            let d = difference(v, prev);
            let xy = d.yzw - d.xyz;
            if j == 1 { h.y = xy.x; }
            if any(xy != vec3f(h.y)) { return raw; }
            if j > 1 {
                let yy = d - dy;
                if j == 2 { h.z = yy.x; }
                if any(yy != vec4f(h.z)) { return raw; }
            }
            dy = d;
        }
        prev = v;
    }
    let exact = geometry(Derivatives(vec2f(0), h * field.reference.w));
    return select(raw, exact.raw, exact.status == VALID);
}

// Keep the small interpolated displacement separate from the first tap.
// An already rounded concentration can lose the entire signal in a narrow window.
fn concentration(g: vec2u) -> vec2f {
    let x = axes[g.x];
    let y = axes[field.grid.w + g.y];
    let i = vec2i(x.origin, y.origin);
    let ch = field.mode.y;
    let a = tap(i)[ch];
    let taps = vec4f(tap(i + vec2i(1, 0))[ch], tap(i + vec2i(0, 1))[ch],
                     tap(i + vec2i(1, 1))[ch], a);
    let d = difference(taps, vec4f(a));
    let top = x.fraction * d.x;
    let bottom = d.y + x.fraction * (d.z - d.y);
    return vec2f(a, top + y.fraction * (bottom - top));
}

fn band(g: vec2u, s: Sample) -> f32 {
    var value = s.raw;
    var offset = 0.0;
    if field.mode.x == CONCENTRATION {
        let parts = concentration(g);
        value = parts.x;
        offset = parts.y;
    } else {
        if field.mode.x == SHAPE {
            value = shape_value(g, value);
        }
        if style.interpretation != SIGNED {
            value = abs(value);
        }
    }

    // Upper bound: equality belongs to the higher band.
    var lo = 0u;
    var hi = style.bands - 1u;
    while lo < hi {
        let mid = (lo + hi) / 2u;
        let pair = style.edges[mid / 2u];
        let edge = select(pair.xy, pair.zw, mid % 2u != 0u);
        var above = value >= edge.x;
        if field.mode.x == CONCENTRATION {
            // Leave headroom for opposite signs and the interpolated offset.
            let large = max(abs(value), max(abs(offset), abs(edge.x))) > 0x1p123;
            let scale = select(1.0, 0.03125, large);
            let delta = difference(vec4f(value * scale), vec4f(edge.x * scale)).x;
            above = (delta + offset * scale) - edge.y * scale >= 0.0;
        }
        if above {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    return f32(lo) / f32(style.bands - 1u);
}

fn shade(g: vec2u, background: vec3f) -> vec3f {
    let s = sample_field(g);
    if s.status == OUTSIDE { return vec3f(0); }
    if s.status != VALID { return background; }

    let show_weight = style.interpretation == CONFIDENCE;
    var t: f32;
    if show_weight {
        t = s.confidence;
        if style.bands != 0u {
            let last = f32(style.bands - 1u);
            t = min(floor(t * f32(style.bands)), last) / last;
        }
    } else if style.bands != 0u {
        t = band(g, s);
    } else {
        let z = normalized(s);
        t = select(abs(z), 0.5 + 0.5 * z, style.interpretation == SIGNED);
    }
    return mix(background, palette(t), select(s.confidence, 1.0, show_weight));
}

// Exactly one call per invocation. Only the writer knows the output encoding.
fn resolve_pixel(pixel: vec2u) -> vec3f {
    let n = style.samples;
    let g = pixel * n;
    if any(g + vec2u(n) <= field.frame.xy) || any(g >= field.frame.zw) {
        return vec3f(0);
    }
    var background = style.background;
    if background.r < 0.0 {
        background = palette(select(0.0, 0.5, style.interpretation == SIGNED));
    }
    var sum = vec3f(0);
    for (var j = 0u; j < n; j++) {
        for (var i = 0u; i < n; i++) {
            let site = g + vec2u(i, j);
            if in_frame(site) {
                sum += shade(site, background);
            }
        }
    }
    return sum / f32(n * n);
}
