mod renderer;
pub use renderer::{Output, Renderer};

use super::{
    Background, Endpoint, Field, FieldRange, Fill, Grid, Interpretation, Levels, Observable,
    REFERENCE_SIDE, Species, Style, Transform, Visualization, palettes,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Sampling {
    One = 1,
    Two = 2,
    Four = 4,
}

const MAX_THICKNESS: f64 = 8.;

// Return the physical diameter and the required margin in samples. Reserve
// one extra entry at each end for the one-sided physical domain limits.
fn stroke(style: &Style, short_side: f64, n: u32) -> Result<(f32, u32), &'static str> {
    let Some(lines) = &style.contours else {
        return Ok((0., 0));
    };
    if !(0.25..=MAX_THICKNESS).contains(&lines.thickness) {
        return Err("reference stroke width must be in 0.25..=8 pixels");
    }
    support(lines.thickness, short_side, n)
}

fn support(thickness: f64, short_side: f64, n: u32) -> Result<(f32, u32), &'static str> {
    let diameter = (thickness * short_side / 1080.) as f32;
    if !diameter.is_normal() {
        return Err("stroke width outside FP32 range");
    }
    let support = (0.5 * f64::from(n) * f64::from(diameter) + 0.5).ceil();
    if support >= f64::from(u32::MAX) {
        return Err("stroke support too large");
    }
    Ok((diameter, support as u32 + 1))
}

/// Composition in square cell units from the top left, x right and y down.
/// Pan by subtracting the drag in physical pixels times the fitted scale.
/// Zoom about fractional position f by adding (f - 0.5) * (old_extent - new_extent).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Camera {
    pub center: [f64; 2],
    pub extent: [f64; 2],
}

impl Camera {
    pub fn full(grid: Grid) -> Self {
        let extent = [grid.width as f64, grid.height as f64];
        Self {
            center: extent.map(|size| size * 0.5),
            extent,
        }
    }

    /// One table per axis, including a margin in subpixel samples on both ends.
    /// Reuse for the same grid, composition, output, density and support margin.
    fn coordinates(
        self,
        grid: Grid,
        pixels: [u32; 2],
        sampling: Sampling,
        style: &Style,
        limits: &wgpu::Limits,
        mut bytes: Vec<u8>,
    ) -> Result<Coordinates, &'static str> {
        grid.validate_resolution()?;
        if pixels
            .iter()
            .any(|&p| p == 0 || p > limits.max_texture_dimension_2d)
        {
            return Err("unsupported physical output size");
        }
        if !self.center.iter().all(|x| x.is_finite())
            || !self.extent.iter().all(|&e| e.is_normal() && e > 0.0)
        {
            return Err("camera requires finite center and positive normal extent");
        }
        // Keep the common scale as a ratio until after multiplying by the
        // sample offset. Rounding it first can move exact half-open edges.
        let [w, h] = pixels.map(f64::from);
        let [ex, ey] = self.extent;
        let (span, side) = if ex / w >= ey / h { (ex, w) } else { (ey, h) };

        let n = sampling as u32;
        let short_side = ex.min(ey) / (span / side);
        let (_, margin) = stroke(style, short_side, n)?;
        let mut lengths = [0; 2];
        for a in 0..2 {
            lengths[a] = pixels[a]
                .checked_mul(n)
                .and_then(|n| n.checked_add(margin))
                .and_then(|n| n.checked_add(margin))
                .ok_or("axis length overflow")?;
        }
        let sites = u64::from(lengths[0]) + u64::from(lengths[1]);
        let size = sites * 8;
        let max_size = limits
            .max_buffer_size
            .min(limits.max_storage_buffer_binding_size);
        if sites > i32::MAX as u64 || size > max_size {
            return Err("coordinate tables exceed index or buffer limits");
        }
        let size = usize::try_from(size).map_err(|_| "coordinate tables exceed host size")?;

        bytes.clear();
        bytes
            .try_reserve_exact(size)
            .map_err(|_| "cannot allocate coordinate tables")?;
        let mut frame = [0; 4];
        let mut bounds = [0; 4];
        let mut gaps = [0.; 4];
        for (a, length) in [grid.width, grid.height].into_iter().enumerate() {
            let length = length as f64;
            let count = pixels[a] * n;
            let denominator = side * f64::from(n);
            let half = self.extent[a] * 0.5 * denominator;
            if !half.is_finite() || !(span / denominator).is_normal() {
                return Err("camera scale exceeds FP64 range");
            }
            let mut previous = None;
            let mut last = 0.;
            let mut at_end = false;
            for index in 0..lengths[a] {
                if margin != 0 && (index == 0 || index == lengths[a] - 1) {
                    let origin = if index == 0 { -1 } else { length as i32 - 1 };
                    bytes.extend_from_slice(&origin.to_le_bytes());
                    bytes.extend_from_slice(&0.5f32.to_le_bytes());
                    continue;
                }
                // Global sample index j = pixel * samples + subindex, even in
                // the margins. Both signed offsets and combined indices fit i32.
                let j = index as i32 - margin as i32;
                let delta = f64::from(j) + 0.5 - 0.5 * f64::from(count);
                let scaled = delta * span;
                if (-half..half).contains(&scaled) {
                    if frame[a + 2] == 0 {
                        frame[a] = index;
                    }
                    frame[a + 2] = index + 1;
                }

                // Contour neighbors can cross the frame, never the domain.
                // Only reconstruction taps wrap. -1 is a valid seam origin.
                let x = self.center[a] + scaled / denominator;
                // A collapsed run at the excluded edge would otherwise look
                // like empty space even when zooming from inside the domain.
                if !x.is_finite() || (x == length && at_end) {
                    return Err("sample position exceeds FP64 camera precision");
                }
                at_end = x == length;
                let mut origin = -2i32;
                let mut fraction = 0.0f32;
                if (0.0..length).contains(&x) {
                    // Only a transition within the table uses a gap. Outside
                    // the table even a distant physical edge is irrelevant.
                    if bounds[a + 2] == 0 {
                        bounds[a] = index;
                        if index > 1 {
                            gaps[a] = (x / (span / denominator)) as f32;
                        }
                    }
                    bounds[a + 2] = index + 1;
                    let u = x - 0.5;
                    origin = u.floor() as i32;
                    fraction = (u - f64::from(origin)) as f32;
                    if fraction == 1.0 {
                        origin += 1;
                        fraction = 0.0;
                    }
                    // Includes collapse during FP64 preparation and at the
                    // carry across a cell center. Never combine these in FP32.
                    let site = (origin, fraction);
                    if previous.is_some_and(|prev| site <= prev) {
                        return Err("adjacent samples indistinguishable at this zoom");
                    }
                    previous = Some(site);
                    last = x;
                }
                bytes.extend_from_slice(&origin.to_le_bytes());
                bytes.extend_from_slice(&fraction.to_le_bytes());
            }
            if bounds[a + 2] != 0 && bounds[a + 2] < lengths[a] - 1 {
                gaps[a + 2] = ((length - last) / (span / denominator)) as f32;
            }
        }
        Ok(Coordinates {
            camera: self,
            pixels,
            grid,
            n,
            short_side,
            bounds,
            gaps,
            lengths,
            margin,
            frame,
            bytes,
        })
    }
}

struct Coordinates {
    camera: Camera,
    pixels: [u32; 2],
    grid: Grid,
    n: u32,
    margin: u32,
    short_side: f64,
    lengths: [u32; 2],
    /// Half-open domain of regular sites and distances to physical
    /// limits in units of sample pitch for the shortened boundary cells.
    bounds: [u32; 4],
    gaps: [f32; 4],
    /// Half-open composition bounds in margin-inclusive axis indices.
    frame: [u32; 4],
    /// X then Y, each an array of { origin: i32, fraction: f32 }, stride 8.
    bytes: Vec<u8>,
}

// WGSL specifies f32 division accuracy for divisors in [2^-126, 2^126].
fn divisor(value: f64) -> Option<f32> {
    let d = value as f32;
    (f32::MIN_POSITIVE..=1.0 / f32::MIN_POSITIVE)
        .contains(&d)
        .then_some(d)
}

fn narrow_offset(value: f64) -> Result<f32, &'static str> {
    let v = value as f32;
    if value != 0.0 && !v.is_normal() {
        return Err("offset or level overflows or underflows FP32");
    }
    Ok(v)
}

// Seven consecutive WGSL vec4 rows (16-byte alignment and stride).
type Uniform = [[[u8; 4]; 4]; 7];

impl Coordinates {
    fn uniforms(
        &self,
        endpoint: &Endpoint<'_>,
        view: &Visualization,
    ) -> Result<(Uniform, StyleUniform), &'static str> {
        let field = view.field;
        use Observable::*;

        if self.grid != endpoint.grid {
            return Err("coordinate grid differs from simulation");
        }
        let (reference, canonical_span) = field.reference_and_span(endpoint.rates)?;
        // For windows and deviations subtract hi at the taps and lo once
        // after bilinear interpolation. Keep the raw concentration separately.
        let hi = narrow_offset(reference)?;
        let lo = narrow_offset(reference - f64::from(hi))?;
        let span =
            divisor(canonical_span).ok_or("normalization span outside WGSL division range")?;
        // Even distinct rounded endpoints can straddle a rounding boundary
        // so tightly that the span disappears in the shifted coordinates.
        if let FieldRange::Window { high, .. } = field.range
            && (narrow_offset(high)? <= hi || lo + span == lo)
        {
            return Err("concentration window collapses in FP32");
        }
        let midpoint = match field.confidence_midpoint {
            Some(m) => divisor(m).ok_or("confidence midpoint outside WGSL division range")?,
            None => 0.0,
        };
        let (transform, knee, denominator) = match field.transform {
            Transform::Linear => (0, 0.0, 0.0),
            Transform::Square => (2, 0.0, 0.0),
            Transform::Asinh { knee } => {
                let knee = divisor(knee).ok_or("asinh knee outside WGSL division range")?;
                // The ratio can exceed FP32. Zero denotes the linear limit,
                // whose relative correction is at most (span/knee)^2 / 6.
                let ratio = f64::from(span) / f64::from(knee);
                let d = if ratio <= 0.001 {
                    0.0
                } else {
                    divisor(ratio.asinh()).ok_or("unrepresentable asinh denominator")?
                };
                (1, knee, d)
            }
        };

        let (kind, species) = match field.observable {
            Concentration(s) => (0, s),
            Deviation(s, _) => (1, s),
            Rate(s) => (2, s),
            TotalRate => (3, Species::A),
            Activity => (4, Species::A),
            Curvature(s) => (5, s),
            Shape(s) => (6, s),
            Gradient(s) => (7, s),
        };
        let c = endpoint.coefficients;
        if matches!(field.observable, Rate(_) | TotalRate | Activity)
            && c.f != 0.0
            && !(0.5 * c.f).is_normal()
        {
            return Err("half feed underflows in the split reaction");
        }
        // Resolution validation bounds both derivative factors well inside
        // normal FP32. Round each independently from the reference area ratio.
        let Grid { width, height } = self.grid;
        let q2 = (width * height) as f64 / (REFERENCE_SIDE * REFERENCE_SIDE) as f64;

        let [a, b] = c.diffusion;
        let params = [
            [width as u32, height as u32, endpoint.pitch, self.lengths[0]],
            [self.n, self.n, self.margin, self.margin],
            self.frame,
            [
                kind,
                species as u32,
                transform,
                field.observable.is_signed().into(),
            ],
            [a, b, c.f, c.loss].map(f32::to_bits),
            [hi, lo, q2.sqrt() as f32, q2 as f32].map(f32::to_bits),
            [span, knee, denominator, midpoint].map(f32::to_bits),
        ]
        .map(|row| row.map(u32::to_le_bytes));
        let style = self.style_uniform(view, canonical_span, denominator == 0.)?;
        Ok((params, style))
    }
}

// Each threshold row holds a split contour level (xy) and band edge (zw).
// Keeping the two sets independent also covers explicit levels with bands.
type StyleUniform = [[[u8; 4]; 4]; 6 + 128];

fn thresholds(
    field: Field,
    span: f64,
    signed: bool,
    levels: &Levels,
) -> Result<Vec<[f32; 2]>, &'static str> {
    let mut values = match levels {
        Levels::Automatic(count @ 1..=64) => {
            let j = *count as i32 + 1;
            let mut values = Vec::with_capacity(2 * *count as usize);
            for i in 1..j {
                // Integer numerators preserve exact zero and mirrored pairs.
                let z = f64::from(if signed { 2 * i - j } else { i }) / f64::from(j);
                let t = z.abs();
                // Span and knee have passed the WGSL divisor checks, so
                // even their largest possible ratio fits comfortably in f64.
                let magnitude = match field.transform {
                    Transform::Square => span * t.sqrt(),
                    Transform::Asinh { knee } => knee * (t * (span / knee).asinh()).sinh(),
                    _ => span * t,
                };
                if let FieldRange::Window { low, high } = field.range {
                    let level = low + magnitude;
                    if level <= low || level >= high {
                        return Err("automatic level collapses onto a window endpoint");
                    }
                    values.push(level);
                } else {
                    values.push(magnitude.copysign(z));
                    if field.observable.is_signed() && !signed {
                        values.push(-magnitude);
                    }
                }
            }
            values
        }
        Levels::Explicit(values) if (1..=64).contains(&values.len()) => values.clone(),
        _ => return Err("expected 1 to 64 levels"),
    };
    values.sort_unstable_by(f64::total_cmp);
    let mut encoded = Vec::with_capacity(values.len());
    let mut previous = None;
    for value in values {
        if !value.is_finite() {
            return Err("nonfinite level");
        }
        let hi = narrow_offset(value)?;
        let lo = if matches!(field.observable, Observable::Concentration(_)) {
            narrow_offset(value - f64::from(hi))?
        } else {
            0.
        };
        // Across a high-part rounding boundary different pairs can still
        // represent the very same midpoint once the residuals are rounded.
        let effective = f64::from(hi) + f64::from(lo);
        if previous.is_some_and(|prev| prev >= effective) {
            return Err("duplicate or indistinguishable levels");
        }
        previous = Some(effective);
        encoded.push([hi, lo]);
    }
    Ok(encoded)
}

fn color(rgb: [f64; 3]) -> Result<[f32; 3], &'static str> {
    if !rgb.iter().all(|c| (0.0..=1.0).contains(c)) {
        return Err("expected sRGB channels in 0..=1");
    }
    let linear = rgb.map(palettes::linear);
    for (c, v) in rgb.into_iter().zip(linear) {
        if c != 0. && !v.is_normal() {
            return Err("linear color underflows FP32");
        }
    }
    Ok(linear)
}

impl Coordinates {
    // Bound the contour scan before submission. Count even partially active
    // pixels, excluding both kinds of framing. Each cell searches the expanded
    // level table and may then visit several crossings. This is an admission
    // limit, not a prediction of GPU time or a guarantee against timeouts.
    fn check_work(&self, roots: u32) -> Result<(), &'static str> {
        let mut active = 1u64;
        for a in 0..2 {
            let first = self.frame[a].max(self.bounds[a]);
            let end = self.frame[a + 2].min(self.bounds[a + 2]);
            if first >= end {
                return Ok(());
            }
            let start_pixel = (first - self.margin) / self.n;
            let end_pixel = (end - self.margin).div_ceil(self.n);
            active *= u64::from(end_pixel - start_pixel);
        }
        // At UHD and 4×4 the ordinary scan spans 13 cells per side,
        // the widest measured crop spans 69. Eight magnitude levels can
        // expand to 16 roots (five binary search iterations).
        const BUDGET: u64 = 3840 * 2160 * 13 * 13 * 5;
        let side = u64::from(self.n - 1 + 2 * (self.margin - 1));
        let depth = u64::from(roots.ilog2() + 1);
        if side > 69 || active > BUDGET / (side * side * depth) {
            return Err("contour workload exceeds supported neighborhood or image budget");
        }
        Ok(())
    }

    fn style_uniform(
        &self,
        view: &Visualization,
        span: f64,
        linear_limit: bool,
    ) -> Result<StyleUniform, &'static str> {
        let mut field = view.field;
        if linear_limit && matches!(field.transform, Transform::Asinh { .. }) {
            field.transform = Transform::Linear;
        }
        let style = &view.style;
        let (diameter, margin) = stroke(style, self.short_side, self.n)?;
        if self.margin != margin {
            return Err("coordinate margin differs from stroke support");
        }
        let signed =
            field.observable.is_signed() && style.interpretation != Interpretation::Magnitude;
        let diagnostic = style.interpretation == Interpretation::Confidence;
        if diagnostic && field.confidence_midpoint.is_none() {
            return Err("confidence display requires an active geometry midpoint");
        }
        let interpretation = if diagnostic { 2 } else { u32::from(signed) };
        let mut rows = [[0; 4]; 6 + 128];
        let mut count = 0;
        if let Some(lines) = &style.contours {
            let levels = thresholds(field, span, signed, &lines.levels)?;
            count = levels.len() as u32;
            for (row, level) in rows[6..].iter_mut().zip(levels) {
                row[..2].copy_from_slice(&level.map(f32::to_bits));
            }
            if !(0.0..=1.0).contains(&lines.opacity) {
                return Err("contour opacity must be in 0..=1");
            }
            if lines.opacity > 0. {
                self.check_work(count)?;
            }
            let [r, g, b] = color(lines.color)?;
            rows[1] = [r, g, b, narrow_offset(lines.opacity)?].map(f32::to_bits);
        }
        let fill = match style.fill {
            Fill::Continuous => 0,
            Fill::Uniform => 1,
            Fill::Bands(n @ 2..=65) => {
                // Confidence bands classify weight directly. Magnitude
                // bands use the absolute comparison value and positive edges.
                if !diagnostic {
                    let edges = thresholds(field, span, signed, &Levels::Automatic(n - 1))?;
                    // For expanded roots the last n-1 are the positive half.
                    let edges = &edges[edges.len() - (n - 1) as usize..];
                    for (row, edge) in rows[6..].iter_mut().zip(edges) {
                        row[2..].copy_from_slice(&edge.map(f32::to_bits));
                    }
                }
                n
            }
            Fill::Bands(_) => return Err("expected 2 to 65 bands"),
        };
        let [r, g, b] = match style.background {
            Background::Custom(rgb) => color(rgb)?,
            Background::Neutral => [-1.; 3],
        };
        rows[0] = [count, fill, interpretation, style.reversed.into()];
        rows[2] = [r, g, b, diameter].map(f32::to_bits);
        rows[3] = self.bounds;
        rows[4] = self.gaps.map(f32::to_bits);
        rows[5] = [
            style.palette.first,
            style.palette.samples() - 1,
            self.lengths[0] - 1,
            self.lengths[1] - 1,
        ];
        Ok(rows.map(|row| row.map(u32::to_le_bytes)))
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
#[path = "../../tests/gpu/field.rs"]
mod tests;
