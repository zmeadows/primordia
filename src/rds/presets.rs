use super::{
    Concentration::{Blue, Custom, Red},
    Configuration, Diffusion,
    Dimension::{self, Full, Length},
    Grid,
    InitialPattern::{self, *},
    Noise::{Absolute, Relative},
    ObjectFill, PatternGenerator, REFERENCE_SIDE, Rates, Region,
};

// s at 768², with physical diffusivities 2e-5 and 1e-5 and r = 2.
// Pearson's side is 2.5. Munafo's three domains use the lengths below.
const PEARSON: f64 = 2.5082774966099746;
const MUNAFO: f64 = 3.502770332179945;
const IOTA: f64 = 1.957880360345122;
const XI: f64 = 0.9340720885813186;
const SMALL: f64 = 256.0 / 143.0;
const MEDIUM: f64 = 458.0 / 143.0;
const LARGE: f64 = 960.0 / 143.0;

const RED: Region = Region {
    concentration: Red,
    noise: Relative(0.0),
};
const BLUE: Region = Region {
    concentration: Blue,
    noise: Relative(0.0),
};
const TURING: Region = Region {
    concentration: Blue,
    noise: Absolute(1e-4),
};
const STANDARD: Region = Region {
    concentration: Custom([0.5, 0.25]),
    noise: Relative(0.0),
};
const NOISY: Region = Region {
    noise: Relative(0.01),
    ..STANDARD
};

const fn configuration(
    s: f64,
    f: f64,
    k: f64,
    background: Region,
    pattern: InitialPattern,
    seed: u64,
) -> Configuration {
    Configuration {
        grid: Grid {
            width: REFERENCE_SIDE,
            height: REFERENCE_SIDE,
        },
        diffusion: Diffusion { r: 2.0, s },
        auto_scale: true,
        rates: Rates { f, k },
        generator: PatternGenerator {
            background,
            pattern,
            seed,
        },
    }
}

const fn rectangle(width: Dimension, height: f64) -> InitialPattern {
    Rectangle {
        width,
        height: Length(height),
        fill: NOISY,
    }
}

const fn spots(count: u32, min_radius: f64, max_radius: f64, fill: Region) -> InitialPattern {
    RandomSpots {
        count,
        min_radius,
        max_radius,
        fill: ObjectFill::Fixed(fill),
    }
}

// Munafo §2. Physical areas .005–.04 at about 20 objects per square unit.
const fn rectangles(count: u32, length: f64) -> InitialPattern {
    let area = length * length;
    RandomRectangles {
        count,
        min_area: 0.005 / area,
        max_area: 0.04 / area,
        fill: ObjectFill::Random(Relative(0.0)),
    }
}

const SQUARE: InitialPattern = rectangle(Length(20.0 / 256.0), 20.0 / 256.0);

const DISK: InitialPattern = Ring {
    inner: 0.0,
    outer: 0.30,
    opening: 0.0,
    direction: 0.0,
    fill: STANDARD,
};
// Isolated moving U inspired by Munafo Fig. 4a. Radii are in physical units.
const OPEN_RING: InitialPattern = Ring {
    inner: 0.04 / SMALL,
    outer: 0.10 / SMALL,
    opening: std::f64::consts::FRAC_PI_2,
    direction: 0.0,
    fill: RED,
};
// Sample the larger domain more finely, retaining the same 768² reference.
const SPIRALS: Configuration = Configuration {
    grid: Grid {
        width: 960,
        height: 960,
    },
    ..configuration(XI, 0.014, 0.047, RED, rectangles(901, LARGE), 101)
};

/// Default configurations for the extended Pearson–Munafo classes.
#[rustfmt::skip]
pub const PRESETS: [(&str, Configuration); 18] = [
    ("α Wave Chaos",           configuration(PEARSON, 0.010, 0.047,  RED, SQUARE, 42)),
    ("β Phase Turbulence",     configuration(PEARSON, 0.014, 0.039,  RED, rectangle(Length(0.5), 0.5), 5316679192483136058)),
    ("γ Oscillating Stripes",  configuration(PEARSON, 0.026, 0.055,  RED, rectangle(Full, 0.04), 101)),
    ("δ Seeded Hexagons",     configuration(PEARSON, 0.042, 0.059,  RED, spots(24, 0.02, 0.02, STANDARD), 42)),
    ("δ Turing Instability",  configuration(MUNAFO,  0.060, 0.062,  TURING, Uniform, 42)),
    ("ε Chaotic Mitosis",     configuration(PEARSON, 0.018, 0.055,  RED, SQUARE, 42)),
    ("ζ Disturbed Lattice",   configuration(PEARSON, 0.022, 0.061,  RED, rectangles(125, 2.5), 3400891764867007593)),
    ("η Spots and Worms",     configuration(PEARSON, 0.034, 0.063,  RED, spots(64, 0.02, 0.04, STANDARD), 239)),
    ("θ Connected Labyrinth", configuration(PEARSON, 0.030, 0.057,  RED, spots(16, 0.016, 0.024, STANDARD), 42)),
    ("ι Negative Spots",      configuration(IOTA,    0.046, 0.0594, RED, rectangles(205, MEDIUM), 6042252296929071427)),
    ("κ Coral Maze",          configuration(PEARSON, 0.050, 0.063,  RED, DISK, 42)),
    ("λ Stable Mitosis",      configuration(PEARSON, 0.034, 0.065,  RED, rectangle(Length(12.0/256.0), 8.0/256.0), 42)),
    ("μ Growing Worms",       configuration(PEARSON, 0.046, 0.065,  RED, rectangle(Length(0.20), 0.04), 5038789484410478997)),
    ("ν Inert Solitons",      configuration(MUNAFO,  0.040, 0.070,  RED, spots(32, 5.0/256.0, 7.0/256.0, STANDARD), 5316679192483136058)),
    ("ξ Spiral Waves",        SPIRALS),
    ("π Localized Structures",configuration(MUNAFO,  0.060, 0.0609, BLUE, OPEN_RING, 42)),
    ("ρ Negative Bubbles",    configuration(MUNAFO,  0.090, 0.059,  BLUE, rectangles(64, SMALL), 102275)),
    ("σ Positive Bubbles",    configuration(MUNAFO,  0.090, 0.057,  RED, spots(16, 0.045, 0.045, BLUE), 507636)),
];
