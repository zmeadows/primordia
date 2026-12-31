mod field;
mod gpu;
mod initial_conditions;
mod model;
pub mod palettes;
mod presets;
mod reference;
mod render;
mod schedule;
mod style;
mod trajectory;

pub use field::{Equilibrium, Field, FieldRange, Observable, Species, Transform};
pub use gpu::{Endpoint, GpuCoefficients, GpuSim, GpuSolver, Readback, StepBatch, Submission};
pub use initial_conditions::{
    Concentration, Dimension, InitialPattern, InitialState, Noise, ObjectFill, PatternGenerator,
    Region,
};
pub use model::{ASPECT_RATIOS, Diffusion, Grid, Model, REFERENCE_SIDE, Rates};
pub use presets::PRESETS;
pub use reference::{NumericalError, ReferenceSim};
pub use render::{Camera, Output, Renderer, Sampling};
pub use schedule::{FrameTimes, Target, Time};
pub use style::{
    Background, Contours, Fill, Interpretation, Levels, Style, Visualization, visualizations,
};
pub use trajectory::{Observation, PlaybackStatus, Player, Trajectory};

#[derive(Clone, Copy, Debug)]
pub struct Configuration {
    pub grid: Grid,
    pub rates: Rates,
    /// At REFERENCE_SIDE² when scaling is enabled, literal strength otherwise.
    pub diffusion: Diffusion,
    pub auto_scale: bool,
    pub generator: PatternGenerator,
}

impl Configuration {
    /// Derive effective solver inputs without modifying the editable settings.
    pub fn model(self) -> Result<Model, &'static str> {
        self.grid.validate_resolution()?;
        self.rates.loss()?;
        let diffusion = if self.auto_scale {
            let reference = Grid {
                width: REFERENCE_SIDE,
                height: REFERENCE_SIDE,
            };
            self.diffusion.rescaled(reference, self.grid)?
        } else {
            self.diffusion.coefficients()?;
            self.diffusion
        };
        Ok(Model {
            grid: self.grid,
            rates: self.rates,
            diffusion,
        })
    }

    pub fn initial_state(self) -> InitialState<'static> {
        InitialState::Generated(self.generator)
    }
}

pub fn smoke_check() -> &'static str {
    "RDS module is reachable."
}
