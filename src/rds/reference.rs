use super::{Grid, InitialState, Model};
use std::borrow::Cow;

/// Independent FP64 reference for the periodic, spatially discretized Gray–Scott system.
///
/// Each step advances the entire field once. The caller owns time and chooses
/// a positive, finite timestep. A successful step guarantees neither stability
/// nor accuracy and can produce nonfinite results. Use [Self::check_finite]
/// at the desired checkpoints.
pub struct ReferenceSim {
    grid: Grid,
    equations: Equations,
    current: Field,
    next: Field,
    stage: Field,
    sum: Field,
}

/// A nonfinite concentration at zero-based logical coordinates.
#[derive(Debug)]
pub struct NumericalError {
    /// Either `'A'` or `'B'`.
    pub species: char,
    pub x: usize,
    pub y: usize,
    pub value: f64,
}

// All four fields use stride width + 2. Only stencil inputs need current
// halos. No step relies on scratch contents left by a previous step.
struct Field {
    a: Vec<f64>,
    b: Vec<f64>,
}

impl Field {
    fn new(len: usize) -> Result<Self, &'static str> {
        let allocate = || -> Result<Vec<f64>, &'static str> {
            let mut values = Vec::new();
            values
                .try_reserve_exact(len)
                .map_err(|_| "reference field too large to allocate")?;
            values.resize(len, 0.0);
            Ok(values)
        };
        Ok(Self {
            a: allocate()?,
            b: allocate()?,
        })
    }

    fn load(&mut self, grid: Grid, input: &[[f64; 2]]) {
        for (y, row) in input.chunks_exact(grid.width).enumerate() {
            let [a, b] = self.row_mut(grid, y);
            for (x, &[u, v]) in row.iter().enumerate() {
                a[x] = u;
                b[x] = v;
            }
        }
        self.refresh(grid);
    }

    fn refresh(&mut self, grid: Grid) {
        let stride = grid.width + 2;
        let bottom = (grid.height + 1) * stride;
        for values in [&mut self.a, &mut self.b] {
            for row in values[stride..bottom].chunks_exact_mut(stride) {
                row[0] = row[grid.width];
                row[grid.width + 1] = row[1];
            }
            // Copy full rows after wrapping the sides to include all four corners.
            values.copy_within(bottom - stride..bottom, 0);
            values.copy_within(stride..2 * stride, bottom);
        }
    }

    fn row_range(grid: Grid, y: usize) -> std::ops::Range<usize> {
        let start = (y + 1) * (grid.width + 2) + 1;
        start..start + grid.width
    }

    fn row(&self, grid: Grid, y: usize) -> [&[f64]; 2] {
        let range = Self::row_range(grid, y);
        [&self.a[range.clone()], &self.b[range]]
    }

    fn row_mut(&mut self, grid: Grid, y: usize) -> [&mut [f64]; 2] {
        let range = Self::row_range(grid, y);
        [&mut self.a[range.clone()], &mut self.b[range]]
    }

    // Keep slice lengths and the non-overflowing halo offset visible to
    // the optimizer across the entire stencil, including the scalar tail.
    #[inline(always)]
    fn stencil_rows(&self, grid: Grid, y: usize) -> [StencilRows<'_>; 2] {
        let stride = grid.width.checked_add(2).expect("validated grid");
        [
            StencilRows::new(&self.a, stride, y),
            StencilRows::new(&self.b, stride, y),
        ]
    }
}

struct StencilRows<'a> {
    north: &'a [f64],
    center: &'a [f64],
    south: &'a [f64],
}

impl<'a> StencilRows<'a> {
    #[inline(always)]
    fn new(v: &'a [f64], stride: usize, y: usize) -> Self {
        let start = y * stride;
        let (north, rest) = v[start..].split_at(stride);
        let (center, rest) = rest.split_at(stride);
        let south = &rest[..stride];
        Self {
            north,
            center,
            south,
        }
    }

    #[inline(always)]
    fn laplacian(&self, i: usize) -> f64 {
        let Self {
            north,
            center,
            south,
        } = self;
        let u = center[i];
        // Difference first to retain weak perturbations. Pair opposite
        // directions so rotations and reflections preserve the grouping.
        let axial = ((north[i] - u) + (south[i] - u)) + ((center[i - 1] - u) + (center[i + 1] - u));
        let diagonal =
            ((north[i - 1] - u) + (south[i + 1] - u)) + ((north[i + 1] - u) + (south[i - 1] - u));
        // Factor out 1/5 to avoid rounding the two weighted sums separately.
        (axial + 0.25 * diagonal) / 5.0
    }
}

struct Equations {
    d_a: f64,
    d_b: f64,
    f: f64,
    loss: f64,
}

impl Equations {
    #[inline(always)]
    fn increment(&self, rows: &[StencilRows<'_>; 2], x: usize, dt: f64) -> [f64; 2] {
        let i = x + 1;
        let a = rows[0].center[i];
        let b = rows[1].center[i];
        // Cancel local source and sink terms before adding weak diffusion.
        let ab = a * b;
        let da = self.d_a * rows[0].laplacian(i) + (self.f * (1.0 - a) - ab * b);
        let db = self.d_b * rows[1].laplacian(i) + (ab - self.loss) * b;
        [dt * da, dt * db]
    }
}

fn validate_state(grid: Grid, input: &[[f64; 2]]) -> Result<(), &'static str> {
    if input.len() != grid.width * grid.height {
        return Err("expected one concentration pair per cell");
    }
    if !input.iter().flatten().all(|v| v.is_finite()) {
        return Err("concentrations must be finite");
    }
    Ok(())
}

fn validate_dt(dt: f64) -> Result<(), &'static str> {
    if !dt.is_finite() || dt <= 0.0 {
        return Err("timestep must be finite and positive");
    }
    Ok(())
}

impl ReferenceSim {
    /// Copy or generate the initial state and allocate all integration storage.
    pub fn new(model: Model, initial: InitialState<'_>) -> Result<Self, &'static str> {
        let grid = model.grid;
        let len = Self::storage_len(grid)?;
        let [d_a, d_b] = model.diffusion.coefficients()?;
        let equations = Equations {
            d_a,
            d_b,
            f: model.rates.f,
            loss: model.rates.loss()?,
        };
        Self::initialize(grid, equations, len, initial.resolve(model)?)
    }

    /// Replay effective [D_A, D_B], feed and loss (= f+k) exactly as supplied.
    /// Reconstructing s, r or k can change the coefficients through rounding.
    /// The initial field follows [Self::read_state] order.
    pub fn from_coefficients(
        grid: Grid,
        [d_a, d_b]: [f64; 2],
        f: f64,
        loss: f64,
        initial: &[[f64; 2]],
    ) -> Result<Self, &'static str> {
        let len = Self::storage_len(grid)?;
        if [d_a, d_b, f, loss]
            .iter()
            .any(|&v| v != 0.0 && (!v.is_normal() || v < 0.0))
        {
            return Err("effective coefficients must be zero or positive normal numbers");
        }
        if (d_a == 0.0) != (d_b == 0.0) {
            return Err("diffusion coefficients must both vanish or both be positive");
        }
        if loss < f {
            return Err("loss must be at least the feed rate");
        }
        let equations = Equations { d_a, d_b, f, loss };
        Self::initialize(grid, equations, len, Cow::Borrowed(initial))
    }

    fn storage_len(grid: Grid) -> Result<usize, &'static str> {
        grid.cells()?;
        // Grid::cells requires both axes >= 3 and their product to fit,
        // so adding two to either axis is safe.
        let len = (grid.width + 2)
            .checked_mul(grid.height + 2)
            .ok_or("halo grid too large")?;
        len.checked_mul(8 * size_of::<f64>())
            .ok_or("reference storage too large")?;
        Ok(len)
    }

    fn initialize(
        grid: Grid,
        equations: Equations,
        len: usize,
        input: Cow<'_, [[f64; 2]]>,
    ) -> Result<Self, &'static str> {
        validate_state(grid, &input)?;
        let mut current = Field::new(len)?;
        current.load(grid, &input);
        drop(input);
        Ok(Self {
            grid,
            equations,
            current,
            next: Field::new(len)?,
            stage: Field::new(len)?,
            sum: Field::new(len)?,
        })
    }

    /// Take one forward Euler step of length `dt`.
    pub fn step_euler(&mut self, dt: f64) -> Result<(), &'static str> {
        validate_dt(dt)?;
        let grid = self.grid;
        for y in 0..grid.height {
            let rows = self.current.stencil_rows(grid, y);
            let [a, b] = self.next.row_mut(grid, y);
            for x in 0..grid.width {
                let [da, db] = self.equations.increment(&rows, x, dt);
                a[x] = rows[0].center[x + 1] + da;
                b[x] = rows[1].center[x + 1] + db;
            }
        }
        std::mem::swap(&mut self.current, &mut self.next);
        self.current.refresh(grid);
        Ok(())
    }

    /// Take one classical fourth-order Runge–Kutta step of length `dt`.
    pub fn step_rk4(&mut self, dt: f64) -> Result<(), &'static str> {
        validate_dt(dt)?;
        let grid = self.grid;

        // Keep U intact. Accumulate dt-scaled slopes to avoid overflowing
        // the derivative sum or underflowing dt/6 for very small steps.
        // Start with dt k1 and form U + dt/2 k1.
        for y in 0..grid.height {
            let rows = self.current.stencil_rows(grid, y);
            let [sa, sb] = self.sum.row_mut(grid, y);
            let [a, b] = self.next.row_mut(grid, y);
            for x in 0..grid.width {
                let [da, db] = self.equations.increment(&rows, x, dt);
                sa[x] = da;
                sb[x] = db;
                a[x] = rows[0].center[x + 1] + 0.5 * da;
                b[x] = rows[1].center[x + 1] + 0.5 * db;
            }
        }

        // k2 and k3 both have weight two. Alternate complete stage fields
        // so no stencil reads a neighbor already advanced to the next stage.
        for fraction in [0.5, 1.0] {
            self.next.refresh(grid);
            for y in 0..grid.height {
                let rows = self.next.stencil_rows(grid, y);
                let [u, v] = self.current.row(grid, y);
                let [sa, sb] = self.sum.row_mut(grid, y);
                let [a, b] = self.stage.row_mut(grid, y);
                for x in 0..grid.width {
                    let [da, db] = self.equations.increment(&rows, x, dt);
                    sa[x] += 2.0 * da;
                    sb[x] += 2.0 * db;
                    a[x] = u[x] + fraction * da;
                    b[x] = v[x] + fraction * db;
                }
            }
            std::mem::swap(&mut self.next, &mut self.stage);
        }

        // Fold k4 into the sum and overwrite it with the new state.
        self.next.refresh(grid);
        for y in 0..grid.height {
            let rows = self.next.stencil_rows(grid, y);
            let [u, v] = self.current.row(grid, y);
            let [sa, sb] = self.sum.row_mut(grid, y);
            for x in 0..grid.width {
                let [da, db] = self.equations.increment(&rows, x, dt);
                sa[x] = u[x] + (sa[x] + da) / 6.0;
                sb[x] = v[x] + (sb[x] + db) / 6.0;
            }
        }
        std::mem::swap(&mut self.current, &mut self.sum);
        self.current.refresh(grid);
        Ok(())
    }

    /// Copy one `[A, B]` pair per logical cell, row-major with x varying fastest.
    pub fn read_state(&self, output: &mut [[f64; 2]]) -> Result<(), &'static str> {
        let grid = self.grid;
        if output.len() != grid.width * grid.height {
            return Err("expected one output pair per cell");
        }
        for (y, row) in output.chunks_exact_mut(grid.width).enumerate() {
            let [a, b] = self.current.row(grid, y);
            for (x, cell) in row.iter_mut().enumerate() {
                *cell = [a[x], b[x]];
            }
        }
        Ok(())
    }

    /// Replace the entire field in [Self::read_state] order. Any finite
    /// concentrations are accepted. On error the field is unchanged.
    pub fn write_state(&mut self, input: &[[f64; 2]]) -> Result<(), &'static str> {
        validate_state(self.grid, input)?;
        self.current.load(self.grid, input);
        Ok(())
    }

    /// Scan the logical field for the first nonfinite concentration.
    pub fn check_finite(&self) -> Result<(), NumericalError> {
        for y in 0..self.grid.height {
            let [a, b] = self.current.row(self.grid, y);
            for x in 0..self.grid.width {
                for (species, value) in [('A', a[x]), ('B', b[x])] {
                    if !value.is_finite() {
                        return Err(NumericalError {
                            species,
                            x,
                            y,
                            value,
                        });
                    }
                }
            }
        }
        Ok(())
    }
}
