use primordia::rds::{
    Concentration, Diffusion, Dimension, Grid, InitialPattern, Model, Noise, PRESETS,
    PatternGenerator, Rates, Region,
};

#[test]
fn diffusion_coefficients_and_reference_scaling() {
    let diffusion = Diffusion { r: 2.0, s: 3.0 };
    assert_eq!(diffusion.coefficients().unwrap(), [9.0, 4.5]);

    let reference = Grid {
        width: 12,
        height: 8,
    };
    let scaled = |width, height| {
        diffusion
            .rescaled(reference, Grid { width, height })
            .unwrap()
            .s
    };

    assert_eq!(scaled(24, 16), 6.0);
    assert_eq!(scaled(8, 12), 3.0);
    // Allow a few rounding units for the irrational scale factor.
    let expected = 3.0 * std::f64::consts::SQRT_2;
    assert!((scaled(24, 8) - expected).abs() <= 4.0 * f64::EPSILON * expected);
}

#[test]
fn blue_equilibrium_selects_the_higher_b_branch_through_the_fold() {
    let rate = 3.0 / 64.0;
    let rates = Rates { f: rate, k: rate };
    assert_eq!(rates.blue_equilibrium().unwrap(), [0.25, 0.375]);

    // All three sums f+k round to 1/8, but only the middle pair is at the fold.
    let f = 1.0_f64 / 16.0;
    let blue = |k| Rates { f, k }.blue_equilibrium();
    let [a, b] = blue(f.next_down()).unwrap();
    assert!(a < 0.5 && b > 0.25);
    assert_eq!(blue(f).unwrap(), [0.5, 0.25]);
    assert!(blue(f.next_up()).is_err());
    assert!(Rates { f: 0.0, k: f }.blue_equilibrium().is_err());
}

#[test]
fn rectangle_noise_is_reproducible_and_relative_to_each_species() {
    let rectangle = |relative_noise| InitialPattern::Rectangle {
        width: Dimension::Full,
        height: Dimension::Full,
        fill: Region {
            concentration: Concentration::Custom([0.5, 0.25]),
            noise: Noise::Relative(relative_noise),
        },
    };
    let model = Model {
        grid: Grid {
            width: 8,
            height: 6,
        },
        rates: Rates { f: 0.01, k: 0.047 },
        diffusion: Diffusion { r: 2.0, s: 1.0 },
    };
    let generator = PatternGenerator {
        background: Region {
            concentration: Concentration::Red,
            noise: Noise::Relative(0.0),
        },
        pattern: rectangle(0.01),
        seed: 42,
    };

    let noisy = generator.generate(model).unwrap();
    assert_eq!(noisy, generator.generate(model).unwrap());
    let other = PatternGenerator {
        seed: 43,
        ..generator
    };
    assert_ne!(noisy, other.generate(model).unwrap());

    let uniform = PatternGenerator {
        pattern: rectangle(0.0),
        ..generator
    };
    assert_eq!(uniform.generate(model).unwrap(), vec![[0.5, 0.25]; 48]);

    for &[a, b] in &noisy {
        assert!((0.495..=0.505).contains(&a));
        assert!((0.2475..=0.2525).contains(&b));
    }
    // A shared multiplier would preserve the nominal 2:1 ratio in every cell.
    assert!(noisy.iter().any(|&[a, b]| a != 2.0 * b));
}

#[test]
fn every_preset_initializes_a_complete_valid_field() {
    for (name, config) in PRESETS {
        let field = config
            .generator
            .generate(config.model().unwrap())
            .unwrap_or_else(|error| panic!("{name}: {error}"));
        assert_eq!(
            field.len(),
            config.grid.width * config.grid.height,
            "{name}"
        );
        for (i, &[a, b]) in field.iter().enumerate() {
            assert!(
                (0.0..=1.0).contains(&a) && (0.0..=1.0).contains(&b),
                "{name} cell {i}: [{a}, {b}]"
            );
        }
    }
}
