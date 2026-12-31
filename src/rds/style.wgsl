// Six 16-byte rows followed by paired cuts, matching Coordinates::style_uniform.
struct Style {
    mode: vec4u,       // roots, fill (0 continuous, 1 uniform, else bands), interpretation, reverse
    ink: vec4f,        // linear RGB and opacity
    paper: vec4f,      // linear RGB (negative for neutral) and physical diameter
    bounds: vec4u,     // first and exclusive end of in-domain regular sites
    edge: vec4f,       // gaps to physical limits in sample pitches
    indices: vec4u,    // first palette stop, intervals, last X and Y axis indices
    levels: array<vec4f, 128>, // xy contour, zw band boundary, each high then low
}

@group(0) @binding(3) var<uniform> style: Style;
@group(0) @binding(4) var<storage, read> stops: array<vec4f>;
@group(0) @binding(5) var<storage, read> pattern: array<vec2f, 256>;

const SIGNED = 1u;
const CONFIDENCE = 2u;

fn palette(t: f32) -> vec3f {
    let last = style.indices.y;
    let x = saturate(t) * f32(last);
    let i = u32(x);
    let j = min(i + 1u, last);
    // Reverse the indices so an exactly represented stop stays exact.
    let pair = vec2u(i, j);
    let at = style.indices.x + select(pair, vec2u(last) - pair, style.mode.w != 0u);
    return mix(stops[at.x].rgb, stops[at.y].rgb, x - f32(i));
}

fn band(g: vec2u, s: Sample, count: u32) -> f32 {
    var a = s.raw;
    var d = 0.0;
    if field.mode.x == CONCENTRATION {
        let k = concentration_knot(g);
        a = k.anchor;
        d = k.offset;
    } else if field.mode.x == SHAPE {
        a = shape_value(g, s.raw);
    }
    if field.mode.w != 0u && style.mode.z != SIGNED {
        a = abs(a);
    }

    // Upper bound: equality belongs to the higher band. Use the same
    // unclipped comparison as contours, even across narrow windows.
    var lo = 0u;
    var hi = count - 1u;
    while lo < hi {
        let mid = (lo + hi) / 2u;
        let level = style.levels[mid].zw;
        if residuals(vec4f(a), vec4f(d), level).x >= 0.0 {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    return f32(lo) / f32(count - 1u);
}

fn shade(g: vec2u, s: Sample, background: vec3f, coverage: f32) -> vec3f {
    if s.status == OUTSIDE { return vec3f(0); }
    if s.status != VALID { return background; }

    let fill = style.mode.y;
    let show_weight = style.mode.z == CONFIDENCE;
    var color = background;
    if fill != 1u {
        var t: f32;
        if show_weight {
            t = s.confidence;
            if fill >= 2u {
                let last = f32(fill - 1u);
                t = min(floor(t * f32(fill)), last) / last;
            }
        } else if fill >= 2u {
            t = band(g, s, fill);
        } else {
            let z = normalized(s);
            t = select(abs(z), 0.5 + 0.5 * z, style.mode.z == SIGNED);
        }
        color = palette(t);
    }
    let composed = mix(color, style.ink.rgb, style.ink.w * coverage);
    return mix(background, composed, select(s.confidence, 1.0, show_weight));
}

// Exactly one call per invocation. Only the writer knows the output encoding.
fn resolve_pixel(pixel: vec2u) -> vec3f {
    let n = field.sampling.x;
    let g = pixel * n + field.sampling.zw;
    let low = max(field.frame.xy, style.bounds.xy);
    let high = min(field.frame.zw, style.bounds.zw);
    if any(g + vec2u(n) <= low) || any(g >= high) || any(low >= high) {
        return vec3f(0);
    }
    if style.mode.x != 0u && style.ink.w > 0.0 {
        scan(g, n, field.sampling.z - 1u);
    }
    var background = style.paper.rgb;
    if background.r < 0.0 {
        background = palette(select(0.0, 0.5, style.mode.z == SIGNED));
    }
    var sum = vec3f(0);
    for (var j = 0u; j < n; j++) {
        for (var i = 0u; i < n; i++) {
            let site = g + vec2u(i, j);
            if in_frame(site) {
                sum += shade(site, sample_field(site), background, coverage(i, j, n));
            }
        }
    }
    return sum / f32(n * n);
}
