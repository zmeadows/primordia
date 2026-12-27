use super::Model;
use std::borrow::Cow;

const RED: [f64; 2] = [1.0, 0.0];
const SEED: [f64; 2] = [0.5, 0.25];

#[derive(Clone, Copy, Debug)]
pub enum RectangleSize {
    /// Fraction of the shorter axis.
    Square(f64),
    /// Fractions of the corresponding axes.
    Axes { width: f64, height: f64 },
}

#[derive(Clone, Copy, Debug, Default)]
pub enum Background {
    #[default]
    Red,
    Blue,
}

/// Lengths and areas are positive domain fractions. Radii use the shorter
/// axis, up to half its length. Counts may be zero (background only).
#[derive(Clone, Copy, Debug)]
pub enum InitialPattern {
    /// Centered, rounding ties up in size and toward the origin in placement.
    Rectangle {
        size: RectangleSize,
        relative_noise: f64,
    },
    /// Both radial boundaries include cell centers. Zero inner radius fills a disk.
    Ring {
        inner: f64,
        outer: f64,
        relative_noise: f64,
    },
    /// Fractions of total grid area. Later rectangles overwrite earlier ones.
    RandomRectangles {
        count: usize,
        min_area: f64,
        max_area: f64,
        background: Background,
    },
    /// Uniform radii about uniformly sampled cell centers on the periodic grid.
    RandomSpots {
        count: usize,
        min_radius: f64,
        max_radius: f64,
    },
    /// Independent additive noise about blue, bounded by the absolute amplitude.
    EquilibriumNoise { amplitude: f64 },
}

#[derive(Clone, Copy, Debug)]
pub struct PatternGenerator {
    pub pattern: InitialPattern,
    pub seed: u64,
}

/// Temporary construction input for a simulation.
#[derive(Clone, Copy, Debug)]
pub enum InitialState<'a> {
    Generated(PatternGenerator),
    /// One finite [A, B] pair per grid cell, in row-major order with x varying
    /// fastest. Supplied concentrations may lie outside [0, 1].
    Explicit(&'a [[f64; 2]]),
}

impl<'a> InitialState<'a> {
    pub(super) fn resolve(self, model: Model) -> Result<Cow<'a, [[f64; 2]]>, &'static str> {
        match self {
            Self::Generated(generator) => Ok(Cow::Owned(generator.generate(model)?)),
            Self::Explicit(field) => Ok(Cow::Borrowed(field)),
        }
    }
}

// Integer samples are portable. The log2/exp2 used for random rectangle
// sizes can vary by platform near a rounding boundary.
struct SplitMix64(u64);

impl SplitMix64 {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e3779b97f4a7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
        z ^ (z >> 31)
    }

    fn unit(&mut self) -> f64 {
        // Top 53 bits, exactly representable in [0,1).
        (self.next() >> 11) as f64 / (1_u64 << 53) as f64
    }

    fn index(&mut self, bound: usize) -> usize {
        // Discard the incomplete residue cycle using the same width on WASM.
        let n = bound as u64;
        let threshold = n.wrapping_neg() % n;
        loop {
            let value = self.next();
            if value >= threshold {
                return (value % n) as usize;
            }
        }
    }

    fn perturb(&mut self, base: [f64; 2], amplitude: [f64; 2]) -> [f64; 2] {
        if amplitude == [0.0; 2] {
            return base;
        }
        let mut cell = base;
        for (value, delta) in cell.iter_mut().zip(amplitude) {
            *value += (2.0 * self.unit() - 1.0) * delta;
        }
        cell
    }
}

fn relative_band(noise: f64) -> Result<[f64; 2], &'static str> {
    if !(0.0..=1.0).contains(&noise) {
        return Err("relative noise must be in [0,1]");
    }
    Ok(SEED.map(|v| v * noise))
}

impl PatternGenerator {
    /// Allocate [A,B] pairs in row-major order, x varying fastest.
    /// All initial values are in [0,1]. This is not a bound on later dynamics.
    pub fn generate(self, model: Model) -> Result<Vec<[f64; 2]>, &'static str> {
        model.rates.loss()?;
        model.diffusion.coefficients()?;
        let cells = model.grid.cells()?;
        let (w, h) = (model.grid.width, model.grid.height);
        let short = w.min(h) as f64;
        let mut rng = SplitMix64(self.seed);
        let filled = |background| -> Result<Vec<[f64; 2]>, &'static str> {
            let mut field = Vec::new();
            field
                .try_reserve_exact(cells)
                .map_err(|_| "initial concentration field too large to allocate")?;
            field.resize(cells, background);
            Ok(field)
        };

        use InitialPattern::*;
        match self.pattern {
            Rectangle {
                size,
                relative_noise,
            } => {
                let band = relative_band(relative_noise)?;
                let length = |fraction: f64, axis: usize| {
                    if !(fraction > 0.0 && fraction <= 1.0) {
                        return Err("rectangle dimensions must be in (0,1]");
                    }
                    Ok(((fraction * axis as f64).round() as usize).clamp(1, axis))
                };
                let (width, height) = match size {
                    RectangleSize::Square(side) => {
                        let n = length(side, w.min(h))?;
                        (n, n)
                    }
                    RectangleSize::Axes { width, height } => {
                        (length(width, w)?, length(height, h)?)
                    }
                };
                let mut field = filled(RED)?;
                let (left, top) = ((w - width) / 2, (h - height) / 2);
                for y in top..top + height {
                    for x in left..left + width {
                        field[y * w + x] = rng.perturb(SEED, band);
                    }
                }
                Ok(field)
            }
            Ring {
                inner,
                outer,
                relative_noise,
            } => {
                let band = relative_band(relative_noise)?;
                if !(0.0 <= inner && inner < outer && outer <= 0.5) {
                    return Err("ring requires 0 <= inner < outer <= 0.5");
                }
                let mut field = filled(RED)?;
                let radii = (inner * short).powi(2)..=(outer * short).powi(2);
                let mut hit = false;
                for y in 0..h {
                    let dy = y as f64 + 0.5 - h as f64 / 2.0;
                    for x in 0..w {
                        let dx = x as f64 + 0.5 - w as f64 / 2.0;
                        if radii.contains(&(dx * dx + dy * dy)) {
                            field[y * w + x] = rng.perturb(SEED, band);
                            hit = true;
                        }
                    }
                }
                if !hit {
                    return Err("ring contains no cell centers on this grid");
                }
                Ok(field)
            }
            RandomRectangles {
                count,
                min_area,
                max_area,
                background,
            } => {
                if !(0.0 < min_area && min_area <= max_area && max_area <= 1.0) {
                    return Err("rectangle areas require 0 < min <= max <= 1");
                }
                let mut field = filled(match background {
                    Background::Red => RED,
                    Background::Blue => model.rates.blue_equilibrium()?,
                })?;
                // Log-uniform areas and physical aspect ratios. Interpolate
                // logs directly so even widely separated bounds are usable.
                let low = min_area.log2();
                let span = max_area.log2() - low;
                for _ in 0..count {
                    let fraction = if min_area == max_area {
                        min_area
                    } else {
                        (low + rng.unit() * span).exp2()
                    };
                    let area = fraction * cells as f64;
                    let aspect = (2.0 * rng.unit() - 1.0).exp2();
                    // A side longer than a period only needs one pass.
                    let width = ((area * aspect).sqrt().round() as usize).clamp(1, w);
                    let height = ((area / aspect).sqrt().round() as usize).clamp(1, h);
                    let (left, top) = (rng.index(w), rng.index(h));
                    let color = [rng.unit(), rng.unit()];
                    for y in top..top + height {
                        for x in left..left + width {
                            field[(y % h) * w + x % w] = color;
                        }
                    }
                }
                Ok(field)
            }
            RandomSpots {
                count,
                min_radius,
                max_radius,
            } => {
                if !(0.0 < min_radius && min_radius <= max_radius && max_radius <= 0.5) {
                    return Err("spot radii require 0 < min <= max <= 0.5");
                }
                let mut field = filled(RED)?;
                for _ in 0..count {
                    let (x, y) = (rng.index(w), rng.index(h));
                    let radius = if min_radius == max_radius {
                        min_radius
                    } else {
                        min_radius + rng.unit() * (max_radius - min_radius)
                    } * short;
                    let extent = radius.floor() as usize;
                    for j in 0..=2 * extent {
                        let dy = j.abs_diff(extent) as f64;
                        let row = ((y + h - extent + j) % h) * w;
                        for i in 0..=2 * extent {
                            let dx = i.abs_diff(extent) as f64;
                            if dx * dx + dy * dy <= radius * radius {
                                field[row + (x + w - extent + i) % w] = SEED;
                            }
                        }
                    }
                }
                Ok(field)
            }
            EquilibriumNoise { amplitude } => {
                let blue = model.rates.blue_equilibrium()?;
                if !blue
                    .iter()
                    .all(|&v| amplitude >= 0.0 && amplitude <= v.min(1.0 - v))
                {
                    return Err("absolute noise must keep both blue concentrations in [0,1]");
                }
                let mut field = filled(blue)?;
                if amplitude != 0.0 {
                    for cell in &mut field {
                        *cell = rng.perturb(blue, [amplitude; 2]);
                    }
                }
                Ok(field)
            }
        }
    }
}
