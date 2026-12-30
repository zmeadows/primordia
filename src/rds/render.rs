use super::{Endpoint, Field, FieldRange, Grid, Observable, REFERENCE_SIDE, Species, Transform};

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
    /// Reuse while the grid, composition, output and sample pattern are unchanged.
    #[cfg_attr(not(test), expect(dead_code, reason = "awaiting the fused renderer"))]
    fn coordinates(
        self,
        grid: Grid,
        pixels: [u32; 2],
        samples: [u32; 2],
        margin: [u32; 2],
        limits: &wgpu::Limits,
    ) -> Result<Coordinates, &'static str> {
        grid.validate_resolution()?;
        if pixels
            .iter()
            .any(|&p| p == 0 || p > limits.max_texture_dimension_2d)
        {
            return Err("unsupported physical output size");
        }
        if samples.contains(&0) || samples[0].checked_mul(samples[1]).is_none() {
            return Err("invalid samples per pixel");
        }
        let mut lengths = [0; 2];
        for a in 0..2 {
            lengths[a] = pixels[a]
                .checked_mul(samples[a])
                .and_then(|n| n.checked_add(margin[a]))
                .and_then(|n| n.checked_add(margin[a]))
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

        let mut bytes = Vec::new();
        bytes
            .try_reserve_exact(size)
            .map_err(|_| "cannot allocate coordinate tables")?;
        let mut frame = [0; 4];
        for (a, length) in [grid.width, grid.height].into_iter().enumerate() {
            let length = length as f64;
            let count = pixels[a] * samples[a];
            let denominator = side * f64::from(samples[a]);
            let half = self.extent[a] * 0.5 * denominator;
            if !half.is_finite() || !(span / denominator).is_normal() {
                return Err("camera scale exceeds FP64 range");
            }
            let mut previous = None;
            let mut at_end = false;
            for index in 0..lengths[a] {
                // Global sample index j = pixel * samples + subindex, even in
                // the margins. Both signed offsets and combined indices fit i32.
                let j = index as i32 - margin[a] as i32;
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
                }
                bytes.extend_from_slice(&origin.to_le_bytes());
                bytes.extend_from_slice(&fraction.to_le_bytes());
            }
        }
        Ok(Coordinates {
            grid,
            samples,
            margin,
            y_start: lengths[0],
            frame,
            bytes,
        })
    }
}

struct Coordinates {
    grid: Grid,
    samples: [u32; 2],
    margin: [u32; 2],
    y_start: u32,
    /// Half-open composition bounds in margin-inclusive axis indices.
    frame: [u32; 4],
    /// X then Y, each an array of { origin: i32, fraction: f32 }, stride 8.
    #[cfg_attr(
        not(test),
        expect(dead_code, reason = "uploaded by the future renderer")
    )]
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
        return Err("window or reference component overflows or underflows FP32");
    }
    Ok(v)
}

// Seven consecutive WGSL vec4 rows (16-byte alignment and stride).
type Uniform = [[[u8; 4]; 4]; 7];

impl Coordinates {
    #[cfg_attr(not(test), expect(dead_code, reason = "awaiting the fused renderer"))]
    fn uniform(&self, endpoint: &Endpoint<'_>, field: Field) -> Result<Uniform, &'static str> {
        use Observable::*;

        if self.grid != endpoint.grid {
            return Err("coordinate grid differs from simulation");
        }
        let (reference, span) = field.reference_and_span(endpoint.rates)?;
        // For windows and deviations subtract hi at the taps and lo once
        // after bilinear interpolation. Keep the raw concentration separately.
        let hi = narrow_offset(reference)?;
        let lo = narrow_offset(reference - f64::from(hi))?;
        let span = divisor(span).ok_or("normalization span outside WGSL division range")?;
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
        let [nx, ny] = self.samples;
        let [mx, my] = self.margin;
        let [a, b] = c.diffusion;
        Ok([
            [width as u32, height as u32, endpoint.pitch, self.y_start],
            [nx, ny, mx, my],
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
        .map(|row| row.map(u32::to_le_bytes)))
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
#[path = "../../tests/gpu/field.rs"]
mod tests;
