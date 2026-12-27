mod gpu;
mod initial_conditions;
mod model;
mod presets;
mod reference;

pub use gpu::{GpuCoefficients, GpuMethod, GpuSim, GpuSolver, Readback, StepBatch, Submission};
pub use initial_conditions::{
    Background, InitialPattern, InitialState, PatternGenerator, RectangleSize,
};
pub use model::{ASPECT_RATIOS, Diffusion, Grid, Model, RESOLUTIONS, Rates};
pub use presets::PRESETS;
pub use reference::{NumericalError, ReferenceSim};

#[derive(Clone, Copy, Debug)]
pub struct Configuration {
    pub model: Model,
    pub generator: PatternGenerator,
}

impl Configuration {
    pub fn initial_state(self) -> InitialState<'static> {
        InitialState::Generated(self.generator)
    }
}

pub fn smoke_check() -> &'static str {
    "RDS module is reachable."
}
