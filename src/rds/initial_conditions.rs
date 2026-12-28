use super::{Grid, Model, REFERENCE_SIDE, Rates};
use std::borrow::Cow;
use std::f64::consts::{FRAC_PI_4, TAU};

#[derive(Clone, Copy, Debug)]
pub enum Dimension {
    Full,
    Length(f64),
}

#[derive(Clone, Copy, Debug)]
pub enum Concentration {
    Red,
    Blue,
    Custom([f64; 2]),
}

#[derive(Clone, Copy, Debug)]
pub enum Noise {
    Relative(f64),
    Absolute(f64),
}

#[derive(Clone, Copy, Debug)]
pub struct Region {
    pub concentration: Concentration,
    pub noise: Noise,
}

#[derive(Clone, Copy, Debug)]
pub enum ObjectFill {
    Fixed(Region),
    /// Independent uniform A and B bases per object within the noise bounds.
    Random(Noise),
}

/// Local lengths are fractions of sqrt(width * height), areas of width * height.
/// Boundaries include cell centers. Later objects overwrite earlier ones.
#[derive(Clone, Copy, Debug)]
pub enum InitialPattern {
    Rectangle {
        width: Dimension,
        height: Dimension,
        fill: Region,
    },
    /// Centered annulus or disk (inner = 0). Remove the open sector of width
    /// opening in [0, 2π), centered on direction. Angles are radians,
    /// clockwise from +x with y down. Retain the edge rays and disk center.
    Ring {
        inner: f64,
        outer: f64,
        opening: f64,
        direction: f64,
        fill: Region,
    },
    /// Log-uniform area and log-uniform physical aspect in [0.5, 2].
    RandomRectangles {
        count: u32,
        min_area: f64,
        max_area: f64,
        fill: ObjectFill,
    },
    /// Uniform radii about continuous centers on the periodic grid.
    RandomSpots {
        count: u32,
        min_radius: f64,
        max_radius: f64,
        fill: ObjectFill,
    },
    Uniform,
}

#[derive(Clone, Copy, Debug)]
pub struct PatternGenerator {
    pub background: Region,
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

// SplitMix64 addressed by logical draw. Interleave A,B in row-major order
// starting at 0 for background and STREAM for fill. Geometry starts at
// 2*STREAM, reserving x,y,size,aspect,A,B even when a property is fixed.
const STREAM: u64 = 1 << 40;

fn unit(seed: u64, draw: u64) -> f64 {
    let mut z = seed.wrapping_add((draw + 1).wrapping_mul(0x9e3779b97f4a7c15));
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    ((z ^ (z >> 31)) >> 11) as f64 / (1_u64 << 53) as f64
}

impl Noise {
    /// Largest representable upper endpoint satisfying the actual margins,
    /// even when 1+a or 1-a rounds to one.
    fn bounds(self) -> Result<(f64, f64), &'static str> {
        match self {
            Self::Absolute(a) if (0.0..=0.5).contains(&a) => {
                let mut high = 1.0 - a;
                if 1.0 - high < a {
                    high = high.next_down();
                }
                Ok((a, high))
            }
            Self::Relative(a) if a >= 0.0 && a.is_finite() => {
                if a > 1.0 {
                    return Ok((0.0, 0.0));
                }
                // Near the boundary x >= 1/2, so 1-x is exact. Recover
                // either rounding direction of the sum and quotient.
                let fits = |x: f64| a.mul_add(x, -(1.0 - x)) <= 0.0;
                let mut high = 1.0 / (1.0 + a);
                while !fits(high) {
                    high = high.next_down();
                }
                while fits(high.next_up()) {
                    high = high.next_up();
                }
                Ok((0.0, high))
            }
            _ => Err("invalid noise amplitude"),
        }
    }

    fn band(self, base: [f64; 2]) -> [f64; 2] {
        match self {
            Self::Relative(a) => base.map(|x| a * x),
            Self::Absolute(a) => [a; 2],
        }
    }
}

impl Region {
    fn resolve(self, rates: Rates) -> Result<[f64; 2], &'static str> {
        let base = match self.concentration {
            Concentration::Red => [1.0, 0.0],
            Concentration::Blue => rates.blue_equilibrium()?,
            Concentration::Custom(pair) => pair,
        };
        let (low, high) = self.noise.bounds()?;
        if !base.iter().all(|x| (low..=high).contains(x)) {
            return Err("noise must keep both initial concentrations in [0,1]");
        }
        Ok(base)
    }
}

struct Rasterizer {
    seed: u64,
    ref_width: u64,
    ref_height: u64,
    grid: Grid,
}

impl Rasterizer {
    fn new(seed: u64, grid: Grid) -> Result<Self, &'static str> {
        let axis = |n: usize, m: usize| {
            (REFERENCE_SIDE as f64 * (n as f64 / m as f64).sqrt()).round() as u64
        };
        let width = axis(grid.width, grid.height);
        let height = axis(grid.height, grid.width);
        if width.min(height) == 0 || grid.width.max(grid.height) > u32::MAX as usize {
            return Err("grid cannot represent the reference noise field");
        }
        Ok(Self {
            seed,
            ref_width: width,
            ref_height: height,
            grid,
        })
    }

    fn sample(&self, stream: u64, x: usize, y: usize) -> [f64; 2] {
        // In common integer coordinates a source cell spans n and a target
        // spans m. Integrate vertically then horizontally, including only
        // positive overlaps. A contained footprint has unit weight.
        let overlaps = |i: usize, m: u64, n: usize| {
            let n = n as u64;
            let start = i as u64 * m;
            let end = start + m;
            (start / n..end.div_ceil(n)).map(move |j| {
                let length = end.min((j + 1) * n) - start.max(j * n);
                (j, length as f64 / m as f64)
            })
        };
        let mut sum = [0.0; 2];
        for (i, wx) in overlaps(x, self.ref_width, self.grid.width) {
            let mut column = [0.0; 2];
            for (j, wy) in overlaps(y, self.ref_height, self.grid.height) {
                let draw = stream + 2 * (j * self.ref_width + i);
                for (k, value) in column.iter_mut().enumerate() {
                    *value += wy * (2.0 * unit(self.seed, draw + k as u64) - 1.0);
                }
            }
            for k in 0..2 {
                sum[k] += wx * column[k];
            }
        }
        sum
    }

    fn color(&self, stream: u64, x: usize, y: usize, base: [f64; 2], band: [f64; 2]) -> [f64; 2] {
        if band == [0.0; 2] {
            return base;
        }
        let [a, b] = self.sample(stream, x, y);
        [base[0] + band[0] * a, base[1] + band[1] * b]
    }
}

impl Dimension {
    fn extent(self, length: f64, period: usize) -> Result<f64, &'static str> {
        match self {
            Self::Full => Ok(period as f64 / 2.0),
            Self::Length(d) if d > 0.0 && d < period as f64 / length => Ok(d * length / 2.0),
            _ => Err("rectangle length must be positive and shorter than its period"),
        }
    }
}

// Exact octant directions keep tied centers on axis and diagonal rays.
// Only direction matters, so the vectors need not have unit length.
fn ray(angle: f64) -> (f64, f64) {
    if angle % FRAC_PI_4 == 0.0 {
        let octant = (angle / FRAC_PI_4).rem_euclid(8.0);
        return match octant as u8 {
            0 => (1.0, 0.0),
            1 => (1.0, 1.0),
            2 => (0.0, 1.0),
            3 => (-1.0, 1.0),
            4 => (-1.0, 0.0),
            5 => (-1.0, -1.0),
            6 => (0.0, -1.0),
            _ => (1.0, -1.0),
        };
    }
    let (sin, cos) = angle.sin_cos();
    (cos, sin)
}

// Half-extents and radii in cells.
enum Shape {
    Box(f64, f64),
    Round {
        inner: f64,
        outer: f64,
        opening: f64,
        direction: f64,
    },
}

impl Rasterizer {
    fn paint(
        &self,
        field: &mut [[f64; 2]],
        center: (f64, f64),
        shape: Shape,
        base: [f64; 2],
        noise: Noise,
    ) -> Result<(), &'static str> {
        let (w, h) = (self.grid.width, self.grid.height);
        let band = noise.band(base);
        let mut radii = None;
        let mut gap = None;
        let (rx, ry) = match shape {
            Shape::Box(rx, ry) => (rx, ry),
            Shape::Round {
                inner,
                outer,
                opening,
                direction,
            } => {
                radii = Some(inner * inner..=outer * outer);
                if opening != 0.0 {
                    gap = Some((ray(direction), ray(opening / 2.0)));
                }
                (outer, outer)
            }
        };

        // Traverse a local box in unwrapped coordinates. Since the
        // extents fit the periods, each included offset is a minimum image.
        let axis = |position: f64, extent: f64, period: usize| {
            let c = position * period as f64;
            let range = (c - extent).floor() as isize..(c + extent).ceil() as isize;
            range.filter_map(move |i| {
                let d = i as f64 + 0.5 - c;
                (d.abs() <= extent).then(|| (i.rem_euclid(period as isize) as usize, d))
            })
        };
        let mut hit = false;
        for (y, dy) in axis(center.1, ry, h) {
            for (x, dx) in axis(center.0, rx, w) {
                if let Some(radii) = &radii
                    && !radii.contains(&(dx * dx + dy * dy))
                {
                    continue;
                }
                if let Some(((u, v), (cos, sin))) = gap {
                    // Compare the unsigned angle to the half-opening
                    // via cross and dot products, without a branch cut.
                    if (u * dy - v * dx).abs() * cos < (u * dx + v * dy) * sin {
                        continue;
                    }
                }
                field[y * w + x] = self.color(STREAM, x, y, base, band);
                hit = true;
            }
        }
        if !hit {
            return Err("unresolved object contains no cell centers on this grid");
        }
        Ok(())
    }
}

impl PatternGenerator {
    /// Allocate row-major [A,B] pairs with x varying fastest. Bounds apply
    /// only at initialization. Tiny objects can miss all centers, and thin
    /// gaps or holes need not survive sampling.
    pub fn generate(self, model: Model) -> Result<Vec<[f64; 2]>, &'static str> {
        use InitialPattern::*;
        model.rates.loss()?;
        model.diffusion.coefficients()?;
        let grid = model.grid;
        let cells = grid.cells()?;
        let (w, h) = (grid.width, grid.height);
        let length = (cells as f64).sqrt();
        let short = w.min(h) as f64 / length;
        let background = self.background.resolve(model.rates)?;
        let raster = Rasterizer::new(self.seed, grid)?;
        let start = || -> Result<Vec<[f64; 2]>, &'static str> {
            let mut field = Vec::new();
            field
                .try_reserve_exact(cells)
                .map_err(|_| "initial concentration field too large to allocate")?;
            let band = self.background.noise.band(background);
            for y in 0..h {
                for x in 0..w {
                    field.push(raster.color(0, x, y, background, band));
                }
            }
            Ok(field)
        };

        let random = |count: u32, fill: ObjectFill, shape: &dyn Fn(f64, f64) -> Shape| {
            let (low, high, noise) = match fill {
                ObjectFill::Fixed(region) => {
                    let base = region.resolve(model.rates)?;
                    (base, base, region.noise)
                }
                ObjectFill::Random(noise) => {
                    let bounds = noise.bounds()?;
                    if bounds.1 == 0.0 {
                        return Err("random relative amplitude must not exceed one");
                    }
                    ([bounds.0; 2], [bounds.1; 2], noise)
                }
            };
            let mut field = start()?;
            for index in 0..count {
                let draw = |slot: u64| unit(self.seed, 2 * STREAM + 6 * u64::from(index) + slot);
                let center = (draw(0), draw(1));
                let base = [0, 1].map(|k| low[k] + (high[k] - low[k]) * draw(4 + k as u64));
                raster.paint(&mut field, center, shape(draw(2), draw(3)), base, noise)?;
            }
            Ok(field)
        };

        let field = match self.pattern {
            Uniform => start()?,
            Rectangle {
                width,
                height,
                fill,
            } => {
                let shape = Shape::Box(width.extent(length, w)?, height.extent(length, h)?);
                let base = fill.resolve(model.rates)?;
                let mut field = start()?;
                raster.paint(&mut field, (0.5, 0.5), shape, base, fill.noise)?;
                field
            }
            Ring {
                inner,
                outer,
                opening,
                direction,
                fill,
            } => {
                if !(0.0 <= inner && inner < outer && 2.0 * outer < short) {
                    return Err("ring requires 0 <= inner < outer and diameter below both periods");
                }
                if !(0.0..TAU).contains(&opening) || !direction.is_finite() {
                    return Err("ring needs a finite direction and opening in [0,2π)");
                }
                let shape = Shape::Round {
                    inner: inner * length,
                    outer: outer * length,
                    opening,
                    direction,
                };
                let base = fill.resolve(model.rates)?;
                let mut field = start()?;
                raster.paint(&mut field, (0.5, 0.5), shape, base, fill.noise)?;
                field
            }
            RandomRectangles {
                count,
                min_area,
                max_area,
                fill,
            } => {
                if !(0.0 < min_area && min_area <= max_area && (2.0 * max_area).sqrt() < short) {
                    return Err("invalid area range or possible rectangle self-contact");
                }
                let log = min_area.log2();
                let span = max_area.log2() - log;
                random(count, fill, &|size, ratio| {
                    // Transcendentals can vary across platforms at a raster tie.
                    let area = if min_area == max_area {
                        min_area
                    } else {
                        (log + size * span).exp2()
                    };
                    let aspect = (2.0 * ratio - 1.0).exp2();
                    Shape::Box(
                        (area * aspect).sqrt() * length / 2.0,
                        (area / aspect).sqrt() * length / 2.0,
                    )
                })?
            }
            RandomSpots {
                count,
                min_radius,
                max_radius,
                fill,
            } => {
                if !(0.0 < min_radius && min_radius <= max_radius && 2.0 * max_radius < short) {
                    return Err("invalid radius range or possible spot self-contact");
                }
                random(count, fill, &|size, _| Shape::Round {
                    inner: 0.0,
                    outer: (min_radius + size * (max_radius - min_radius)) * length,
                    opening: 0.0,
                    direction: 0.0,
                })?
            }
        };
        if !field.iter().flatten().all(|x| (0.0..=1.0).contains(x)) {
            return Err("generated concentration outside [0,1]");
        }
        Ok(field)
    }
}
