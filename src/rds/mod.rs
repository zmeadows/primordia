mod initial_conditions;
mod model;
mod presets;

pub use initial_conditions::{Background, InitialCondition, RectangleSize};
pub use model::{ASPECT_RATIOS, Diffusion, Grid, RESOLUTIONS, Rates};
pub use presets::PRESETS;

#[derive(Clone, Copy, Debug)]
pub struct Settings {
    pub grid: Grid,
    pub rates: Rates,
    pub diffusion: Diffusion,
    pub initial: InitialCondition,
    pub seed: u64,
}

pub fn smoke_check() -> &'static str {
    "RDS module is reachable."
}
