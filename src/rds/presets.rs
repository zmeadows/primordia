use super::{
    Background, Configuration, Diffusion, Grid, InitialPattern, Model, PatternGenerator, Rates,
    RectangleSize,
};
use Background::{Blue, Red};
use InitialPattern::*;

// Physical diffusion 2e-5 and 1e-5, with s = sqrt(2e-5 / (0.3 h²)).
// Pearson's h = 2.5/256, Munafo's h = 1/143.
const PEARSON: Diffusion = Diffusion {
    r: 2.0,
    s: 0.8360924988699915,
};
const MUNAFO: Diffusion = Diffusion {
    r: 2.0,
    s: 1.1675901107266482,
};

const fn configuration(
    side: usize,
    diffusion: Diffusion,
    f: f64,
    k: f64,
    pattern: InitialPattern,
    seed: u64,
) -> Configuration {
    Configuration {
        model: Model {
            grid: Grid {
                width: side,
                height: side,
            },
            diffusion,
            rates: Rates { f, k },
        },
        generator: PatternGenerator { pattern, seed },
    }
}

const fn square(side: f64, relative_noise: f64) -> InitialPattern {
    Rectangle {
        size: RectangleSize::Square(side),
        relative_noise,
    }
}

const fn strip(width: f64, height: f64) -> InitialPattern {
    Rectangle {
        size: RectangleSize::Axes { width, height },
        relative_noise: 0.01,
    }
}

const fn ring(inner: f64, outer: f64, relative_noise: f64) -> InitialPattern {
    Ring {
        inner,
        outer,
        relative_noise,
    }
}

const fn spots(count: usize, min_radius: f64, max_radius: f64) -> InitialPattern {
    RandomSpots {
        count,
        min_radius,
        max_radius,
    }
}

// Munafo §2, with the archive's density of 20 per square length unit.
// Convert once at the reference domain size. Resizing keeps the fractions.
const fn rectangles(length: f64, background: Background) -> InitialPattern {
    let area = length * length;
    RandomRectangles {
        count: (20.0 * area).round() as usize,
        min_area: 0.005 / area,
        max_area: 0.04 / area,
        background,
    }
}

/// Candidate configurations for the extended Pearson–Munafo classes.
/// Pattern formation and seed selection remain to be evaluated.
#[rustfmt::skip]
pub const PRESETS: [(&str, Configuration); 18] = [
    ("α Wave Chaos",           configuration(256, PEARSON, 0.010, 0.047,  square(20.0/256.0, 0.01), 42)),
    ("β Phase Turbulence",     configuration(256, PEARSON, 0.014, 0.039,  square(0.5, 0.0), 42)),
    ("γ Oscillating Stripes",  configuration(256, PEARSON, 0.026, 0.055,  strip(1.0, 0.04), 42)),
    ("δ Seeded Hexagons",     configuration(256, PEARSON, 0.042, 0.059,  ring(0.10, 0.15, 0.0), 42)),
    ("δ Turing Instability",  configuration(256, MUNAFO,  0.060, 0.062,  EquilibriumNoise { amplitude: 1e-4 }, 42)),
    ("ε Chaotic Mitosis",     configuration(256, PEARSON, 0.018, 0.055,  ring(0.06, 0.10, 0.01), 42)),
    ("ζ Disturbed Lattice",   configuration(256, PEARSON, 0.022, 0.061,  rectangles(2.5, Red), 3400891764867007593)),
    ("η Spots and Worms",     configuration(256, PEARSON, 0.034, 0.063,  spots(64, 0.02, 0.04), 42)),
    ("θ Connected Labyrinth", configuration(256, PEARSON, 0.030, 0.057,  spots(16, 0.016, 0.024), 42)),
    ("ι Negative Spots",      configuration(458, MUNAFO,  0.046, 0.0594, rectangles(458.0/143.0, Red), 6042252296929071427)),
    ("κ Coral Maze",          configuration(256, PEARSON, 0.050, 0.063,  ring(0.0, 0.30, 0.0), 42)),
    ("λ Stable Mitosis",      configuration(256, PEARSON, 0.034, 0.065,  square(20.0/256.0, 0.01), 42)),
    ("μ Growing Worms",       configuration(256, PEARSON, 0.046, 0.065,  strip(0.20, 0.04), 42)),
    ("ν Inert Solitons",      configuration(256, MUNAFO,  0.040, 0.070,  spots(32, 5.0/256.0, 7.0/256.0), 42)),
    ("ξ Spiral Waves",        configuration(960, MUNAFO,  0.014, 0.047,  rectangles(960.0/143.0, Red), 42)),
    ("π Localized Structures",configuration(256, MUNAFO,  0.060, 0.0609, rectangles(256.0/143.0, Blue), 5234097631039318997)),
    ("ρ Negative Bubbles",    configuration(256, MUNAFO,  0.090, 0.059,  rectangles(256.0/143.0, Blue), 42)),
    ("σ Positive Bubbles",    configuration(256, MUNAFO,  0.090, 0.057,  spots(4, 22.0/256.0, 22.0/256.0), 42)),
];
