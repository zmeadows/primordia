use std::f64::consts::TAU;

use primordia::rds::{Diffusion, Grid, InitialState, Model, Rates, ReferenceSim};

#[derive(Clone, Copy, Debug)]
enum Method {
    Euler,
    Rk4,
}

impl Method {
    fn step(self, sim: &mut ReferenceSim, dt: f64) {
        match self {
            Self::Euler => sim.step_euler(dt),
            Self::Rk4 => sim.step_rk4(dt),
        }
        .unwrap();
    }
}

fn diffusion_from_zero(width: usize, height: usize) -> ReferenceSim {
    let model = Model {
        grid: Grid { width, height },
        diffusion: Diffusion { s: 1.0, r: 2.0 },
        rates: Rates { f: 0.0, k: 0.0 },
    };
    let zeros = vec![[0.0; 2]; width * height];
    ReferenceSim::new(model, InitialState::Explicit(&zeros)).unwrap()
}

fn read(sim: &ReferenceSim, cells: usize, method: Method, step: i32) -> Vec<[f64; 2]> {
    sim.check_finite()
        .unwrap_or_else(|error| panic!("{method:?} step {step} {error:?}"));
    let mut field = vec![[0.0; 2]; cells];
    sim.read_state(&mut field).unwrap();
    field
}

#[test]
fn coupled_euler_corner() {
    let model = Model {
        grid: Grid {
            width: 5,
            height: 3,
        },
        diffusion: Diffusion { s: 1.5, r: 4.0 },
        rates: Rates {
            f: 1.0 / 32.0,
            k: 3.0 / 64.0,
        },
    };
    let initial: Vec<_> = (0..15)
        .map(|i| [(i + 2) as f64 / 32.0, (1 + (7 * i + 3) % 17) as f64 / 32.0])
        .collect();
    let mut sim = ReferenceSim::new(model, InitialState::Explicit(&initial)).unwrap();
    sim.step_euler(0.25).unwrap();

    // In units of 1/32 the center is (2,4), with periodic axial sums (28,37)
    // and diagonal sums (48,58). Weights (-1, 1/5, 1/20) give L = (3/16, 63/320).
    // Substitute D = (9/4, 9/16) and the original pair into both Gray–Scott
    // equations. Allow a few rounding units at unit scale for the Euler update.
    let [a, b] = read(&sim, initial.len(), Method::Euler, 1)[0];
    for (species, actual, expected) in [('A', a, 717.0 / 4096.0), ('B', b, 1541.0 / 10240.0)] {
        assert!(
            (actual - expected).abs() <= 2e-15,
            "Euler {species}(0,0) expected {expected}, got {actual}"
        );
    }
}

#[test]
fn weak_periodic_impulse() {
    let (width, height) = (17, 11);
    let mut sim = diffusion_from_zero(width, height);
    let eps = f64::EPSILON;
    let mut initial = vec![[0.0, 1.0]; width * height];
    initial[0][1] += eps;
    sim.write_state(&initial).unwrap();
    for (i, cell) in read(&sim, initial.len(), Method::Euler, 0)
        .iter()
        .enumerate()
    {
        assert_eq!(*cell, initial[i], "write at ({},{})", i % width, i / width);
    }

    // For this single step dt D_B = 40 amplifies one ULP by 1 - 40 at
    // the origin, 40/5 axially and 40/20 diagonally, regardless of stability.
    // All targets are exactly representable. ε/4 is below either local FP64 gap.
    sim.step_euler(80.0).unwrap();
    for (i, &[a, b]) in read(&sim, initial.len(), Method::Euler, 1)
        .iter()
        .enumerate()
    {
        let (x, y) = (i % width, i / width);
        let offset = match (x.min(width - x), y.min(height - y)) {
            (0, 0) => -39.0,
            (1, 0) | (0, 1) => 8.0,
            (1, 1) => 2.0,
            _ => 0.0,
        };
        let expected = 1.0 + offset * eps;
        assert_eq!(a, 0.0, "Euler A({x},{y})");
        assert!(
            (b - expected).abs() <= eps / 4.0,
            "Euler B({x},{y}) expected {expected}, got {b}"
        );
    }
}

#[test]
fn diffusion_mode_amplification() {
    let (width, height) = (31, 23);
    let qx = TAU * 10.0 / width as f64;
    let qy = TAU * 7.0 / height as f64;
    let mode: Vec<_> = (0..width * height)
        .map(|i| (qx * (i % width) as f64).cos() * (qy * (i / width) as f64).cos())
        .collect();

    // Opposite shifts sum to 2 cos(q) times the mode. Substitute
    // cos(q) = 1 - 2 sin²(q/2) in the axial and diagonal stencil sums.
    let x = (qx / 2.0).sin().powi(2);
    let y = (qy / 2.0).sin().powi(2);
    let lambda = -1.2 * (x + y) + 0.8 * x * y;
    let dt = 0.5;
    for method in [Method::Euler, Method::Rk4] {
        for (active, species, diffusion) in [(0, 'A', 1.0), (1, 'B', 0.5)] {
            let mut sim = diffusion_from_zero(width, height);
            let mut initial = vec![[0.0; 2]; mode.len()];
            for (cell, value) in initial.iter_mut().zip(&mode) {
                cell[active] = 0.5 + 0.25 * value;
            }
            sim.write_state(&initial).unwrap();

            // With one species absent the mode evolves by the method's
            // stability polynomial. The constant background is unchanged.
            let z = dt * diffusion * lambda;
            let gain = match method {
                Method::Euler => 1.0 + z,
                Method::Rk4 => 1.0 + z + z * z / 2.0 + z.powi(3) / 6.0 + z.powi(4) / 24.0,
            };
            let mut amplitude = 0.25;
            for step in 0..=8 {
                if step > 0 {
                    method.step(&mut sim, dt);
                    amplitude *= gain;
                }
                for (i, cell) in read(&sim, mode.len(), method, step).iter().enumerate() {
                    let (x, y) = (i % width, i / width);
                    let expected = 0.5 + amplitude * mode[i];
                    let actual = cell[active];
                    // Allow trig and step roundoff, far below the difference between gains.
                    assert!(
                        (actual - expected).abs() <= 2e-14,
                        "{method:?} step {step} {species}({x},{y}) expected {expected}, got {actual}"
                    );
                    assert_eq!(
                        cell[1 - active],
                        0.0,
                        "{method:?} step {step} inactive species at ({x},{y}), {species} active"
                    );
                }
            }
        }
    }
}

#[test]
fn coupled_temporal_order() {
    let (width, height) = (31, 23);
    let model = Model {
        grid: Grid { width, height },
        diffusion: Diffusion { s: 1.0, r: 2.0 },
        rates: Rates {
            f: 0.0545,
            k: 0.062,
        },
    };
    let initial: Vec<_> = (0..width * height)
        .map(|i| {
            let x = TAU * (i % width) as f64 / width as f64;
            let y = TAU * (i / width) as f64 / height as f64;
            [
                0.6 + 0.15 * (5.0 * x).cos() * (4.0 * y).cos(),
                0.2 + 0.1 * (3.0 * x + 2.0 * y).sin(),
            ]
        })
        .collect();

    for (method, range) in [(Method::Euler, 0.9..=1.1), (Method::Rk4, 3.8..=4.2)] {
        let [coarse, medium, fine] = [16, 32, 64].map(|steps| {
            let mut sim = ReferenceSim::new(model, InitialState::Explicit(&initial)).unwrap();
            let dt = 4.0 / f64::from(steps);
            for _ in 0..steps {
                method.step(&mut sim, dt);
            }
            read(&sim, initial.len(), method, steps)
        });

        // At fixed time and grid, halving dt reduces the leading error by 2^p.
        for (index, species) in [(0, 'A'), (1, 'B')] {
            let difference = |u: &[[f64; 2]], v: &[[f64; 2]]| {
                let mut max = 0.0_f64;
                for (a, b) in u.iter().zip(v) {
                    let delta = (a[index] - b[index]).abs();
                    assert!(delta.is_finite(), "{method:?} {species} difference {delta}");
                    max = max.max(delta);
                }
                max
            };
            let e1 = difference(&coarse, &medium);
            let e2 = difference(&medium, &fine);
            let order = (e1 / e2).log2();
            assert!(
                e1 > 0.0 && e2 > 0.0 && range.contains(&order),
                "{method:?} {species} expected order {range:?}, got {order} (E1={e1:e}, E2={e2:e})"
            );
        }
    }
}
