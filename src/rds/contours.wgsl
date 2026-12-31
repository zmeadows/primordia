// A phase-dependent rounding of spline weights can turn a constant
// trace-free saddle into alternating zero and nonzero shape. For band
// and contour comparisons, recover the constant Hessian when all pure and
// mixed second-difference coefficients agree within each family.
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

struct Knot {
    anchor: f32,
    offset: f32,
    valid: bool,
}

// Keep the small interpolated displacement separate from the first tap.
// The same protected differences serve every level, even on clipped colors.
fn concentration_knot(g: vec2u) -> Knot {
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
    return Knot(a, top + y.fraction * (bottom - top), true);
}

// scan supplies only in-domain sites and their one-sided limits.
fn knot(g: vec2u) -> Knot {
    if field.mode.x == CONCENTRATION { return concentration_knot(g); }
    let s = sample_field(g);
    if field.mode.x == SHAPE && s.status == VALID {
        return Knot(shape_value(g, s.raw), 0, true);
    }
    return Knot(s.raw, 0, s.status == VALID);
}

fn residuals(a: vec4f, d: vec4f, level: vec2f) -> vec4f {
    // Reserve headroom for opposite signs, the offset and the sum at a
    // crossed edge. As in sample_field, tap differences must themselves fit.
    if any(abs(a) > vec4f(0x1p123)) || abs(level.x) > 0x1p123 || any(abs(d) > vec4f(0x1p123)) {
        return (difference(a * 0.03125, vec4f(level.x * 0.03125)) + d * 0.03125) - level.y * 0.03125;
    }
    return (difference(a, vec4f(level.x)) + d) - level.y;
}

// Binary union of round capsules for this output pixel. The fixed pattern
// samples coverage only, once per 16x16 stratum and once per 1/256 axis bin.
var<private> bits: array<u32, 8>;
var<private> filled: u32;

fn brush(a: vec2f, b: vec2f) {
    let r = style.paper.w * 0.5;
    let low = min(a, b) - vec2f(r);
    let high = max(a, b) + vec2f(r);
    if any(low >= vec2f(1)) || any(high <= vec2f(0)) { return; }
    let v = b - a;
    let inv = 1 / max(dot(v, v), 0x1p-126);
    let u = vec2f(0.5) - a;
    let dist = length(u - clamp(dot(u, v) * inv, 0, 1) * v);
    // Conservative half-diagonal of the pixel.
    if dist > r + 0.70711 { return; }
    if dist < r - 0.70711 {
        for (var k = 0u; k < 8u; k++) { bits[k] = 0xffffffffu; }
        filled = 256u;
        return;
    }
    let lo = vec2u(max(floor(low * 16), vec2f(0)));
    let hi = vec2u(min(ceil(high * 16), vec2f(16)));
    for (var j = lo.y; j < hi.y; j++) {
        let row = j / 2u;
        let initial = bits[row];
        if initial == 0xffffffffu { continue; }
        var mask = initial;
        for (var i = lo.x; i < hi.x; i++) {
            let k = j * 16u + i;
            let p = pattern[k] - a;
            let delta = p - clamp(dot(p, v) * inv, 0, 1) * v;
            mask |= u32(dot(delta, delta) <= r * r) << (k & 31u);
        }
        bits[row] = mask;
        filled += countOneBits(mask ^ initial);
    }
}

fn opposite(x: f32, y: f32) -> bool {
    return (x < 0 && y > 0) || (y < 0 && x > 0);
}

fn root(x: f32, y: f32) -> f32 {
    return abs(x) / (abs(x) + abs(y));
}

// Along a bilinear branch Fx Fy = -det. The x interpolation weights
// for log bisection are proportional to sqrt(abs(Fy)) at the two ends.
// Horizontal cuts carry +abs(Fx), vertical cuts -abs(Fy). Use ratios to
// avoid dividing by a small derivative or locating a distant saddle.
fn weights(a: f32, b: f32, det: f32, scale: f32) -> vec2f {
    let g = sqrt(abs(vec2f(a, b)));
    var w = select(g, g.yx, a > 0);
    if (a > 0) != (b > 0) {
        // Restore the common scale after the square root. Normalizing
        // the slopes before taking roots could erase a whole crossed
        // edge when another corner has very large magnitude.
        let pair = vec2f(sqrt(abs(det)) * scale, g.x * g.y);
        w = select(pair.yx, pair, a > 0);
    }
    return w / (w.x + w.y);
}

fn split(d: vec2f, t: vec2f) -> bool {
    // The log midpoint attains the maximum perpendicular distance to
    // the chord. Compare its square to (1/128 physical pixel)^2.
    let h = d.x * d.y * (t.x - t.y);
    return h * h > dot(d, d) * (1.0 / 16384);
}

fn half_weights(t: vec2f) -> vec2f {
    let w = sqrt(t);
    return w / (w.x + w.y);
}

fn arc(a: vec2f, b: vec2f, t: vec2f) {
    let r = vec2f(style.paper.w * 0.5);
    if any(min(a, b) - r >= vec2f(1)) || any(max(a, b) + r <= vec2f(0)) { return; }

    // Both children have the same square-rooted ratio. Visit the largest
    // acceptable aligned interval at each dyadic boundary 0..8. This
    // bounds depth at three without a stack or any additional field taps.
    let m = mix(a, b, t);
    let u = half_weights(t);
    let v = half_weights(u);
    var l = a;
    var i = 0u;
    while i < 8u {
        var h = b;
        var next = 8u;
        if i != 0u || split(h - l, t) {
            let right = i >= 4u;
            h = select(m, b, right);
            next = select(4u, 8u, right);
            if i % 4u != 0u || split(h - l, u) {
                if i % 4u < 2u {
                    h = mix(select(a, m, right), h, u);
                    next -= 2u;
                }
                if i % 2u == 0u && split(h - l, v) {
                    h = mix(l, h, v);
                    next -= 1u;
                }
            }
        }
        brush(l, h);
        if filled == 256u { return; }
        l = h;
        i = next;
    }
}

// Clockwise TL TR BR BL. Always interpolate left to right or top to
// bottom so adjacent cells agree, including at a shared equal vertex.
fn segments(p: vec2f, q: vec2f, z: vec4f) {
    let eq = z == vec4f(0);
    let e = eq & eq.yzwx;
    if any(e) {
        // Draw plateau boundaries from the nonconstant side. A complete
        // equal edge factors out, leaving at most one transverse line.
        if all(e) { return; }
        if e.x { brush(p, vec2f(q.x, p.y)); }
        if e.y { brush(vec2f(q.x, p.y), q); }
        if e.z { brush(vec2f(p.x, q.y), q); }
        if e.w { brush(p, vec2f(p.x, q.y)); }
        if (e.x && opposite(z.w, z.z)) || (e.z && opposite(z.x, z.y)) {
            let v = select(z.xy, z.wz, e.x);
            let x = mix(p.x, q.x, root(v.x, v.y));
            brush(vec2f(x, p.y), vec2f(x, q.y));
        }
        if (e.w && opposite(z.y, z.z)) || (e.y && opposite(z.x, z.w)) {
            let v = select(z.xw, z.yz, e.w);
            let y = mix(p.y, q.y, root(v.x, v.y));
            brush(vec2f(p.x, y), vec2f(q.x, y));
        }
        return;
    }

    // Scale the determinant products. Keep canonical roots and crossed
    // edge derivatives in the same units as the residuals.
    let scale = max(max(abs(z.x), abs(z.y)), max(abs(z.z), abs(z.w)));
    let s = z / scale;
    let g = abs(z) + abs(z.yzwx);
    var r: array<vec3f, 4>;
    var n = 0u;
    if opposite(z.x, z.y) { r[n] = vec3f(mix(p.x, q.x, root(z.x, z.y)), p.y, g.x); n++; }
    if opposite(z.y, z.z) { r[n] = vec3f(q.x, mix(p.y, q.y, root(z.y, z.z)), -g.y); n++; }
    if opposite(z.w, z.z) { r[n] = vec3f(mix(p.x, q.x, root(z.w, z.z)), q.y, g.z); n++; }
    if opposite(z.x, z.w) { r[n] = vec3f(p.x, mix(p.y, q.y, root(z.x, z.w)), -g.w); n++; }
    // Only transverse vertices contribute. Either incident derivative
    // works there. Isolated point extrema have no stroke.
    if any(eq) {
        if opposite(z.y, z.w) {
            if eq.x { r[n] = vec3f(p, g.x); n++; }
            if eq.z { r[n] = vec3f(q, g.z); n++; }
        }
        if opposite(z.x, z.z) {
            if eq.y { r[n] = vec3f(q.x, p.y, g.x); n++; }
            if eq.w { r[n] = vec3f(p.x, q.y, g.z); n++; }
        }
    }
    let ac = s.x * s.z;
    let bd = s.y * s.w;
    if n == 4u {
        if ac == bd {
            brush(r[0].xy, r[2].xy);
            brush(r[1].xy, r[3].xy);
            return;
        }
        if ac < bd {
            let tmp = r[1];
            r[1] = r[3];
            r[3] = tmp;
        }
    }
    // A near-degenerate saddle at a vertex has just two cuts. It needs
    // the same hyperbolic subdivision as a four-cut interior saddle.
    for (var i = 0u; i < n; i += 2u) {
        let a = r[i];
        let b = r[i + 1u];
        arc(a.xy, b.xy, weights(a.z, b.z, ac - bd, scale));
    }
}

// Opposite shapes on a 1-D patch prove an intervening zero Hessian.
// Inspect the whole coefficient rectangle before asserting invariance.
fn one_dimensional(left: vec2u, right: vec2u, along_x: bool) -> bool {
    let a = vec2i(axes[left.x].origin, axes[field.grid.w + left.y].origin);
    let b = vec2i(axes[right.x].origin, axes[field.grid.w + right.y].origin);
    if any(b - a > vec2i(4)) { return false; }
    let u = a - vec2i(1);
    for (var j = u.y; j <= b.y + 2; j++) {
        for (var i = u.x; i <= b.x + 2; i++) {
            let base = select(vec2i(u.x, j), vec2i(i, u.y), along_x);
            if tap(vec2i(i, j))[field.mode.y] != tap(base)[field.mode.y] { return false; }
        }
    }
    return true;
}

fn cell(left: vec2u, right: vec2u, p: vec2f, q: vec2f, a: Knot, b: Knot, c: Knot, d: Knot) {
    if !(a.valid && b.valid && c.valid && d.valid) { return; }
    let v = vec4f(a.anchor, b.anchor, c.anchor, d.anchor);
    let u = vec4f(a.offset, b.offset, c.offset, d.offset);
    if field.mode.x == SHAPE {
        if v.x == v.w && v.y == v.z && opposite(v.x, v.y) && one_dimensional(left, right, true) { return; }
        if v.x == v.y && v.z == v.w && opposite(v.x, v.w) && one_dimensional(left, right, false) { return; }
    }
    // First level at or above the minimum, then every level through the maximum.
    var lo = 0u;
    var hi = style.mode.x;
    while lo < hi {
        let mid = (lo + hi) / 2u;
        if all(residuals(v, u, style.levels[mid].xy) > vec4f(0)) {
            lo = mid + 1u;
        } else {
            hi = mid;
        }
    }
    for (var k = lo; k < style.mode.x; k++) {
        let z = residuals(v, u, style.levels[k].xy);
        if all(z < vec4f(0)) { break; }
        segments(p, q, z);
        if filled == 256u { break; }
    }
}

// Scan adjacent rows of global sites. Only cells straddling the physical
// limits use reserved axis entries and shortened distances. A crop edge
// does not truncate the neighborhood.
fn scan(g: vec2u, n: u32, m: u32) {
    let lo = style.bounds.xy;
    let hi = style.bounds.zw;
    let begin = max(g - vec2u(m), lo - vec2u(1));
    let end = min(g + vec2u(n - 1u + m), hi);
    let last = style.indices.zw;
    let offset = vec2f(vec2i(begin) - vec2i(g)) + 0.5;
    for (var j = begin.y; j < end.y; j++) {
        let top = select(j, 0u, j < lo.y);
        let bottom = select(j + 1u, last.y, j + 1u == hi.y);
        let y = offset.y + f32(j - begin.y);
        let y0 = select(y, y + 1 - style.edge.y, j < lo.y);
        let y1 = select(y + 1, y + style.edge.w, j + 1u == hi.y);
        var left = select(begin.x, 0u, begin.x < lo.x);
        var a = knot(vec2u(left, top));
        var d = knot(vec2u(left, bottom));
        for (var i = begin.x; i < end.x; i++) {
            let right = select(i + 1u, last.x, i + 1u == hi.x);
            let b = knot(vec2u(right, top));
            let c = knot(vec2u(right, bottom));
            let x = offset.x + f32(i - begin.x);
            let x0 = select(x, x + 1 - style.edge.x, i < lo.x);
            let x1 = select(x + 1, x + style.edge.z, i + 1u == hi.x);
            if x1 > x0 && y1 > y0 {
                cell(vec2u(left, top), vec2u(right, bottom),
                     vec2f(x0, y0) / f32(n), vec2f(x1, y1) / f32(n), a, b, c, d);
            }
            if filled == 256u { return; }
            left = right;
            a = b;
            d = c;
        }
    }
}

// Each word packs two 16-wide rows. Each color site owns a square bin.
fn coverage(x: u32, y: u32, n: u32) -> f32 {
    if filled == 0u { return 0; }
    if n == 1u { return f32(filled) / 256; }
    let k = 16u / n;
    var hits = 0u;
    for (var j = y * k; j < (y + 1u) * k; j++) {
        let shift = (j % 2u) * 16u + x * k;
        hits += countOneBits((bits[j / 2u] >> shift) & ((1u << k) - 1u));
    }
    return f32(hits) / f32(k * k);
}
