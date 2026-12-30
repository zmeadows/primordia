#![cfg(not(target_arch = "wasm32"))]

use primordia::rds::*;
use std::sync::mpsc;
use std::task::{Context, Poll, Waker};
use std::time::{Duration, Instant};

const TIMEOUT: Duration = Duration::from_secs(30);

// Native wgpu creation futures normally resolve on the first poll.
fn block_on<T>(future: impl Future<Output = T>) -> T {
    let mut future = std::pin::pin!(future);
    let start = Instant::now();
    loop {
        if let Poll::Ready(result) = future
            .as_mut()
            .poll(&mut Context::from_waker(Waker::noop()))
        {
            return result;
        }
        assert!(start.elapsed() < TIMEOUT, "GPU initialization timed out");
        std::thread::yield_now();
    }
}

fn with_solver(test: impl FnOnce(&GpuSolver)) {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
    let adapter = block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        power_preference: wgpu::PowerPreference::HighPerformance,
        ..Default::default()
    }))
    .expect("GPU tests require a native hardware adapter");
    let info = adapter.get_info();
    eprintln!("{info:?}");
    assert!(
        matches!(
            info.device_type,
            wgpu::DeviceType::DiscreteGpu | wgpu::DeviceType::IntegratedGpu
        ),
        "GPU tests require hardware"
    );
    let (device, queue) = block_on(adapter.request_device(&Default::default())).unwrap();
    // Keep wgpu's default panic on uncaptured errors. Completion alone
    // doesn't establish success if the device was lost.
    let (send, lost) = mpsc::channel();
    device.set_device_lost_callback(move |reason, message| {
        let _ = send.send((reason, message));
    });
    let solver = block_on(GpuSolver::new(&device, &queue)).unwrap();
    test(&solver);
    device
        .poll(wgpu::PollType::Wait {
            submission_index: None,
            timeout: Some(TIMEOUT),
        })
        .unwrap();
    if let Ok(error) = lost.try_recv() {
        panic!("device lost {error:?}");
    }
}

fn simulation(solver: &GpuSolver, model: Model, field: &[[f64; 2]]) -> GpuSim {
    block_on(solver.create_sim(model, InitialState::Explicit(field))).unwrap()
}

#[test]
fn fractional_periodic_steps() {
    with_solver(|solver| {
        // Padded rows and partial tiles. At width 27 even the spare halo
        // positions in the last tile can need two periodic subtractions.
        for (width, height) in [(263, 251), (27, 2431)] {
            let grid = Grid { width, height };
            let model = Model {
                grid,
                diffusion: Diffusion { s: 2.5, r: 2.0 },
                rates: Rates { f: 0.034, k: 0.063 },
            };
            let mut field = PatternGenerator {
                background: Region {
                    concentration: Concentration::Custom([0.5, 0.5]),
                    noise: Noise::Absolute(0.45),
                },
                pattern: InitialPattern::Uniform,
                seed: 239,
            }
            .generate(model)
            .unwrap();
            let mut original = simulation(solver, model, &field);
            let c = original.coefficients();
            for value in field.iter_mut().flatten() {
                *value = f64::from(*value as f32);
            }
            let mut reference = ReferenceSim::from_coefficients(
                grid,
                c.diffusion.map(f64::from),
                c.f.into(),
                c.loss.into(),
                &field,
            )
            .unwrap();

            // Move seam neighborhoods into tile interiors and change row slots.
            let shifted = |i: usize| ((i / width + 11) % height) * width + (i % width + 13) % width;
            let mut translated = vec![[0.0; 2]; field.len()];
            for (i, &cell) in field.iter().enumerate() {
                translated[shifted(i)] = cell;
            }
            let mut other = simulation(solver, model, &translated);
            for (step, full_steps) in [(1, 1), (7, 6)] {
                let batch = StepBatch {
                    full_steps,
                    dt: 0.0732135,
                    final_dt: None,
                };
                let dt = original.submit(batch).unwrap().effective_batch().dt;
                other.submit(batch).unwrap();
                for _ in 0..full_steps {
                    reference.step_rk4(dt).unwrap();
                }
                reference.read_state(&mut field).unwrap();
                let a = original.readback().wait(TIMEOUT).unwrap();
                let b = other.readback().wait(TIMEOUT).unwrap();
                assert_eq!(a.len(), field.len());
                assert_eq!(b.len(), field.len());
                for (i, &cell) in a.iter().enumerate() {
                    let (x, y) = (i % width, i / width);
                    // Allow several unit-scale FP32 rounding errors in RK4.
                    // A one-ULP seam can pass this bound, hence the separate
                    // bitwise check on the same device and compiled solver.
                    for j in 0..2 {
                        assert!(
                            (f64::from(cell[j]) - field[i][j]).abs() <= 5e-7,
                            "{grid:?} step {step} ({x},{y}) GPU {cell:?} FP64 {:?}",
                            field[i]
                        );
                    }
                    assert_eq!(
                        cell.map(f32::to_bits),
                        b[shifted(i)].map(f32::to_bits),
                        "{grid:?} step {step} translation ({x},{y}) {cell:?} vs {:?}",
                        b[shifted(i)]
                    );
                }
            }
        }
    });
}

const FEED: Model = Model {
    grid: Grid {
        width: 256,
        height: 256,
    },
    diffusion: Diffusion { s: 0.0, r: 2.0 },
    rates: Rates { f: 0.125, k: 0.0 },
};

fn feed_steps(full_steps: u32, half: bool) -> StepBatch {
    let dt = 8.0 * 2.0_f64.powi(-24);
    StepBatch {
        full_steps,
        dt,
        final_dt: half.then_some(dt / 2.0),
    }
}

#[test]
fn signed_compensation() {
    with_solver(|solver| {
        // h f (1-A) is +1/4 ULP at 0.75 and -1/4 ULP at 1.5.
        let field = [[0.75, 0.0], [1.5, 0.0]].repeat(FEED.grid.cells().unwrap() / 2);
        let mut sim = simulation(solver, FEED, &field);
        let check = |sim: &GpuSim, ulps: f32| {
            let expected = [
                [0.75 + ulps * f32::EPSILON / 2.0, 0.0],
                [1.5 - ulps * f32::EPSILON, 0.0],
            ];
            let cells = sim.readback().wait(TIMEOUT).unwrap();
            assert_eq!(cells.len(), field.len());
            for (i, &pair) in cells.as_chunks::<2>().0.iter().enumerate() {
                assert_eq!(
                    pair, expected,
                    "pair {i}, expected opposite {ulps} ULP movements"
                );
            }
        };
        sim.submit(feed_steps(1, false)).unwrap();
        check(&sim, 0.0);
        sim.submit(feed_steps(1, true)).unwrap();
        check(&sim, 1.0);

        sim.replace(InitialState::Explicit(&field)).unwrap();
        sim.submit(feed_steps(31, true)).unwrap();
        check(&sim, 8.0);
        sim.replace(InitialState::Explicit(&field)).unwrap();
        for _ in 0..31 {
            sim.submit(feed_steps(1, false)).unwrap();
        }
        sim.submit(feed_steps(0, true)).unwrap();
        check(&sim, 8.0);
    });
}

#[test]
fn queued_trajectories() {
    with_solver(|solver| {
        let len = FEED.grid.cells().unwrap();
        let first = vec![[0.75, 0.0]; len];
        let second = vec![[1.5, 0.0]; len];
        let mut sim = simulation(solver, FEED, &first);
        let mut control = simulation(solver, FEED, &first);

        let one = sim.submit(feed_steps(1, false)).unwrap();
        let mut early = sim.readback();
        assert!(sim.replace(InitialState::Explicit(&[])).is_err());
        let together = control.submit(feed_steps(2, true)).unwrap();
        let two = sim.submit(feed_steps(1, true)).unwrap();
        let mut before = sim.readback();

        // The rejected upload must preserve the first quarter ULP. After
        // 2.5 steps the residual is +3/8 ULP at 0.75. Keeping it at 1.5
        // would turn the next -3/8 ULP into -9/16 ULP and move A too soon.
        sim.replace(InitialState::Explicit(&second)).unwrap();
        let fresh = sim.submit(feed_steps(1, true)).unwrap();
        let after = sim.readback().wait(TIMEOUT).unwrap();
        assert_eq!(after.len(), len);
        assert!(
            after.iter().all(|&v| v == [1.5, 0.0]),
            "replacement did not start fresh"
        );
        for token in [one, together, two, fresh] {
            assert!(
                token.is_complete(),
                "{:?} incomplete",
                token.effective_batch()
            );
        }
        let expected = control.readback().wait(TIMEOUT).unwrap();
        assert_eq!(expected.len(), len);
        assert!(
            expected.iter().all(|&v| v == [0.75_f32.next_up(), 0.0]),
            "regrouped endpoint"
        );
        let old = before.wait(TIMEOUT).unwrap();
        assert_eq!(old.len(), len);
        assert!(
            old == expected,
            "lost carry or stale pre-replacement snapshot"
        );
        let initial = early.wait(TIMEOUT).unwrap();
        assert_eq!(initial.len(), len);
        assert!(
            initial.iter().all(|&v| v == [0.75, 0.0]),
            "first snapshot overwritten"
        );
        assert!(early.try_read().is_err());
    });
}

#[test]
fn observation_access_after_partial_advance() {
    with_solver(|solver| {
        let field = vec![[0.75, 0.0]; FEED.grid.cells().unwrap()];
        let sim = simulation(solver, FEED, &field);
        let time = |t| Time::from_f64(t).unwrap();
        let mut owner = Trajectory::new(sim, time(24.75), Default::default()).unwrap();
        owner.begin(Target::At(time(24.875))).unwrap();
        let old = owner.drive().unwrap().unwrap();
        assert_eq!(owner.observed().unwrap().0.index(), old.index());
        owner.snapshot().unwrap().1.wait(TIMEOUT).unwrap();
        owner.poll().unwrap();

        // The startup landing at 25 splits this advance across submissions.
        let target = Target::At(time(26.5));
        owner.begin(target).unwrap();
        assert!(owner.drive().unwrap().is_none());
        assert!(owner.submitted() > old.effective());
        assert!(owner.is_complete(&old).unwrap());
        assert!(owner.observed().is_err());
        assert!(owner.snapshot().is_err());
        owner.abandon();
        assert!(owner.observed().is_err() && owner.snapshot().is_err());

        owner.begin(target).unwrap();
        let new = owner.drive().unwrap().unwrap();
        let (tag, mut copy) = owner.snapshot().unwrap();
        assert_eq!(tag.index(), new.index());
        copy.wait(TIMEOUT).unwrap();
        owner.poll().unwrap();
        assert!(owner.is_complete(&new).unwrap());
        assert_eq!(owner.observed().unwrap().0.index(), new.index());
    });
}

#[test]
fn interactive_completion_and_handoff() {
    with_solver(|solver| {
        let field = vec![[0.75, 0.0]; FEED.grid.cells().unwrap()];
        let sim = simulation(solver, FEED, &field);
        let start = Time::from_f64(25.0).unwrap();
        let owner = Trajectory::new(sim, start, Default::default()).unwrap();
        let stale = owner.observation().clone();
        let mut player = Player::start(&mut Some(owner)).unwrap();
        player.playback.requested = 0.75;
        assert!(player.service(f64::NAN, 1.0).is_err());
        assert_eq!(player.service(0.0, 1.0).unwrap().achieved, None);
        assert_eq!(player.service(1.0, 1.0).unwrap().submitted, start);
        let status = player.service(2.0, 1.0).unwrap();
        let end = Time::from_f64(26.5).unwrap();
        assert_eq!((status.completed, status.submitted), (start, end));
        player.select_draw().unwrap();
        assert!(player.service(2.0, 1.0).is_err());
        assert!(
            player
                .replace(InitialState::Explicit(&field), start)
                .is_err()
        );
        let mut slot = Some(player);
        assert!(Player::take_drained(&mut slot).is_none());
        let mut player = slot.unwrap();
        player.finish_draw();
        player.playback.paused = true;
        let wall = Instant::now();
        loop {
            let status = player.service(2.0, 1.0).unwrap();
            assert_eq!(status.achieved, None);
            if !status.repaint {
                break;
            }
            assert!(wall.elapsed() < TIMEOUT);
            std::thread::yield_now();
        }
        assert!(player.service(1.0, 1.0).is_err());
        let status = player.service(2.5, 1.0).unwrap();
        assert_eq!((status.completed, status.achieved), (end, Some(3.0)));
        let mut owner = Player::take_drained(&mut Some(player)).unwrap();
        assert!(owner.is_complete(&stale).is_err());
        assert_eq!(owner.observation().requested(), end);
        owner.begin(Target::Repeat).unwrap();
        let mut slot = Some(owner);
        assert!(Player::start(&mut slot).is_none());
        slot.as_mut().unwrap().abandon();
        let mut player = Player::start(&mut slot).unwrap();
        player
            .replace(InitialState::Explicit(&field), Time::ZERO)
            .unwrap();
        let status = player.service(0.0, 60.0).unwrap();
        assert_eq!(
            (status.achieved, status.submitted, status.completed),
            (None, Time::ZERO, Time::ZERO)
        );
    });
}
