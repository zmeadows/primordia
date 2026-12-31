//! Gray–Scott with periodic boundaries:
//! dA/dt = D_A Laplacian(A) - A B² + f(1-A)
//! dB/dt = D_B Laplacian(B) + A B² - (f+k)B

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Model {
    pub grid: Grid,
    pub rates: Rates,
    pub diffusion: Diffusion,
}

/// Reduced landscape ratios, including 16:10 and 19.5:9.
pub const ASPECT_RATIOS: [(usize, usize); 12] = [
    (1, 1),
    (5, 4),
    (14, 11),
    (4, 3),
    (7, 5),
    (17, 12),
    (3, 2),
    (8, 5),
    (16, 9),
    (13, 6),
    (20, 9),
    (43, 18),
];

pub const REFERENCE_SIDE: usize = 768;
const MIN_CELLS: usize = 65_536;
const MAX_SIDE: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Grid {
    pub width: usize,
    pub height: usize,
}

impl Grid {
    pub fn cells(self) -> Result<usize, &'static str> {
        if self.width.min(self.height) < 3 {
            return Err("periodic stencil requires at least three cells per axis");
        }
        self.width
            .checked_mul(self.height)
            .ok_or("grid cell count overflows usize")
    }

    /// Nearest allowed multiple of a reduced aspect ratio by equivalent
    /// square side. At the limits preserve the ratio and fit inside the policy.
    pub fn for_target((w, h): (usize, usize), equivalent: usize) -> Result<Self, &'static str> {
        if w.min(h) == 0 || w.max(h) > MAX_SIDE {
            return Err("invalid aspect ratio");
        }
        if !(MIN_CELLS.isqrt()..=MAX_SIDE).contains(&equivalent) {
            return Err("equivalent square side must be in 256..=4096");
        }
        let area = w * h;
        let min = (MIN_CELLS.div_ceil(area) - 1).isqrt() + 1;
        let max = MAX_SIDE / w.max(h);
        if min > max {
            return Err("no grid fits this aspect ratio");
        }
        let nearest = (equivalent as f64 / (area as f64).sqrt()).round() as usize;
        let n = nearest.clamp(min, max);
        Ok(Self {
            width: n * w,
            height: n * h,
        })
    }

    pub(super) fn validate_resolution(self) -> Result<(), &'static str> {
        if self.cells()? < MIN_CELLS || self.width.max(self.height) > MAX_SIDE {
            return Err("configuration needs at least 65536 cells and at most 4096 per axis");
        }
        Ok(())
    }

    pub fn transposed(self) -> Self {
        Self {
            width: self.height,
            height: self.width,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Diffusion {
    pub r: f64,
    pub s: f64,
}

impl Diffusion {
    /// Effective [D_A, D_B] multiplying the nine-point stencil, whose
    /// leading term is 0.3 h² times the physical Laplacian.
    pub fn coefficients(self) -> Result<[f64; 2], &'static str> {
        if !self.r.is_normal() || self.r < 0.0 || !self.s.is_finite() || self.s < 0.0 {
            return Err("diffusion requires positive normal r and finite nonnegative s");
        }
        let a = self.s * self.s;
        let b = a / self.r;
        if self.s != 0.0 && (!a.is_normal() || !b.is_normal()) {
            return Err("diffusion coefficients overflow or underflow");
        }
        Ok([a, b])
    }

    /// Always call on the original reference diffusion and grid to avoid drift.
    pub fn rescaled(self, reference: Grid, target: Grid) -> Result<Self, &'static str> {
        self.coefficients()?;
        let ratio = target.cells()? as f64 / reference.cells()? as f64;
        let scaled = Self {
            s: self.s * ratio.sqrt(),
            ..self
        };
        scaled.coefficients()?;
        Ok(scaled)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rates {
    pub f: f64,
    pub k: f64,
}

impl Rates {
    pub fn loss(self) -> Result<f64, &'static str> {
        let loss = self.f + self.k;
        if [self.f, self.k]
            .iter()
            .any(|&v| v != 0.0 && (!v.is_normal() || v < 0.0))
            || !loss.is_finite()
        {
            return Err("feed and kill must be zero or positive normal numbers with finite sum");
        }
        Ok(loss)
    }

    /// Higher-B branch of AB = f+k, A(1-A) = (f+k)²/f, including the fold.
    pub fn blue_equilibrium(self) -> Result<[f64; 2], &'static str> {
        let loss = self.loss()?;
        let Self { f, k } = self;
        if f == 0.0 {
            return Err("blue equilibrium requires positive feed");
        }
        // Avoid squaring tiny loss directly. Overflow here implies no root.
        let z = loss * (loss / f);
        let mut discriminant = 1.0 - 4.0 * z;
        if (0.125..=0.5).contains(&z) {
            // Near the fold even the rounding of f+k can change the sign.
            // Recover its tail and subtract the square with one rounding.
            // Scale tiny inputs by exact powers of two to keep the residual normal.
            let error = f.min(k) - (loss - f.max(k));
            let scale = if f < 2.0_f64.powi(-500) {
                2.0_f64.powi(512)
            } else {
                1.0
            };
            let p = 2.0 * loss * scale;
            let tail = 2.0 * error * scale;
            let feed = f * scale * scale;
            let residual = (-p).mul_add(p, feed);
            discriminant = ((-2.0 * p).mul_add(tail, residual) - tail * tail) / feed;
        }
        if discriminant < 0.0 {
            return Err("no blue equilibrium at these feed and kill rates");
        }
        let root = discriminant.sqrt();
        // Rationalize the small root to avoid losing it when root rounds to 1.
        let a = if root < 0.5 {
            (1.0 - root) / 2.0
        } else {
            2.0 * z / (1.0 + root)
        };
        let b = loss / a;
        if !(0.0..=1.0).contains(&b) {
            return Err("blue equilibrium is outside representable initial concentrations");
        }
        Ok([a, b])
    }
}
