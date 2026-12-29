use super::*;
use crate::rds::{Diffusion, Grid, PRESETS};

fn time(x: f64) -> Time {
    Time::from_f64(x).unwrap()
}

fn limits(s: f64, r: f64) -> StepLimits {
    let mut model = PRESETS[0].1.model().unwrap();
    model.diffusion = Diffusion { s, r };
    StepLimits::new(model).unwrap()
}

#[test]
fn effective_limits_and_startup_landing() {
    let xi = PRESETS[14].1;
    assert_eq!(
        xi.grid,
        Grid {
            width: 960,
            height: 960
        }
    );
    let h = StepLimits::new(xi.model().unwrap()).unwrap();
    assert_eq!(f64::from(h.normal), 0.9535918831825256);
    for (s, r, startup, normal) in [
        (0.93, 6.0, 0.125, 0.5),
        (0.0, 6.0, 0.125, 1.5),
        (1.0, 0.25, 0.1, 0.325),
        (1.0, 2.0, 0.125, 1.3),
        (1.0, 2.0_f64.next_up(), 0.125, 0.5),
    ] {
        let h = limits(s, r);
        assert_eq!((h.startup, h.normal), (startup, normal));
    }

    let mut eta = PRESETS[7].1;
    eta.grid = Grid {
        width: 769,
        height: 767,
    };
    let h = StepLimits::new(eta.model().unwrap()).unwrap();
    let mut run = h
        .plan(Time::ZERO, Time::ZERO, Target::At(time(25.0)))
        .unwrap();
    let startup = run.take_batch(1000).unwrap();
    assert_eq!(startup.full_steps, 393);
    assert_eq!(startup.dt, 0.06357839703559875);
    assert_eq!(startup.final_dt, Some(0.013689965009689331));
    assert_eq!(Time::ZERO.advance(startup).unwrap(), time(25.0));
    assert!(run.is_empty());

    let h = limits(0.0, 6.0);
    let near = time(25.0_f64.next_down());
    let early = h.plan(Time::ZERO, Time::ZERO, Target::At(near)).unwrap();
    assert_eq!(early.end, time(25.0));
    let mut next = h.plan(near, early.end, Target::At(time(27.0))).unwrap();
    assert_eq!(next.take_batch(2).unwrap().dt, 1.5);
    for x in [0.001, 0.003, 0.1] {
        let first = h.plan(Time::ZERO, Time::ZERO, Target::At(time(x))).unwrap();
        let mut run = h
            .plan(first.requested, first.end, Target::At(time(27.0)))
            .unwrap();
        let batch = run.take_batch(1000).unwrap();
        assert_eq!(batch.dt, 0.125);
        let landing = first.end.advance(batch).unwrap();
        assert!(landing >= time(25.0));
        assert!(landing.since(time(25.0)).unwrap().as_f64() < 2.0_f64.powi(-27));
        if x == 0.001 {
            assert_eq!(
                landing.since(time(25.0)).unwrap().as_f64(),
                5.471520125865936e-9
            );
        }
        let normal = run.take_batch(1000).unwrap();
        assert_eq!(normal.dt, 1.5);
        assert_eq!(landing.advance(normal).unwrap(), run.end);
    }
}

#[test]
fn indexed_feedback_and_tiny_remainders() {
    let origin = time(1e9);
    let ntsc = FrameTimes::new(origin, 37.0, 30000, 1001).unwrap();
    let double = FrameTimes::new(origin, 37.0, 60000, 1001).unwrap();
    let reduced = FrameTimes::new(origin, 37.0, 90000, 3003).unwrap();
    for i in [0, 1, 12345, 1 << 31] {
        assert_eq!(ntsc.at(i), double.at(2 * i));
        assert_eq!(ntsc.at(i), reduced.at(i));
    }
    let h = StepLimits::new(PRESETS[14].1.model().unwrap()).unwrap();
    let cap = f64::from(h.normal);
    for (speed, rate, max_steps) in [
        (1.0, 30, 10000),
        (0.1, 120, 10000),
        (cap * (1.0 - 1e-8), 1, 10000),
        (cap * (1.0 + 1e-7), 1, 10070),
    ] {
        let frames = FrameTimes::new(origin, speed, rate, 1).unwrap();
        let mut age = origin;
        let mut previous = origin;
        let mut elapsed = 0;
        let mut steps = 0;
        for i in 1..=10000 {
            let target = frames.at(i).unwrap();
            let mut plan = h.plan(previous, age, Target::At(target)).unwrap();
            steps += plan.steps().unwrap();
            while let Some(b) = plan.take_batch(64) {
                // Decode the binary32 significand and biased exponent directly.
                for (count, value) in [(b.full_steps, Some(b.dt)), (1, b.final_dt)] {
                    if let Some(dt) = value {
                        let bits = (dt as f32).to_bits();
                        let m = (bits & 0x7fffff) | 0x800000;
                        elapsed += (i128::from(count) * i128::from(m)) << ((bits >> 23) - 70);
                    }
                }
                age = age.advance(b).unwrap();
            }
            assert_eq!(age, plan.end);
            assert_eq!(age.0 - origin.0, elapsed);
            let ideal = (i as f64 * speed) / f64::from(rate);
            assert!(
                (elapsed as f64 / UNIT as f64 - ideal).abs() <= (speed / f64::from(rate)) / 65536.0
            );
            previous = target;
        }
        assert!((10000..=max_steps).contains(&steps));
        let repeat = h.plan(previous, age, Target::Repeat).unwrap();
        assert_eq!((repeat.requested, repeat.end), (previous, age));
        assert!(repeat.is_empty());
    }
}

#[test]
fn regrouping_counts_and_resolution() {
    let h = StepLimits::new(PRESETS[14].1.model().unwrap()).unwrap();
    let origin = time(1e9);
    let target = origin.checked_add(time(531.1)).unwrap();
    let plan = h.plan(origin, origin, Target::At(target)).unwrap();
    for size in [1, 47, 4096] {
        let mut remaining = plan;
        let mut age = origin;
        let mut steps = 0;
        while let Some(batch) = remaining.take_batch(size) {
            let count = batch.full_steps + u32::from(batch.final_dt.is_some());
            assert!((1..=size).contains(&count));
            assert_eq!(batch.dt, f64::from(h.normal));
            if let Some(tail) = batch.final_dt {
                assert!(tail < batch.dt && remaining.is_empty());
                if size == 1 {
                    assert_eq!(batch.full_steps, 0);
                }
            }
            age = age.advance(batch).unwrap();
            steps += u64::from(count);
        }
        assert_eq!((age, steps), (plan.end, plan.steps().unwrap()));
    }
    let start = time(25.0);
    let after = |offset| {
        h.plan(
            start,
            start,
            Target::At(start.checked_add(time(offset)).unwrap()),
        )
    };
    let mut merge = after(f64::from(h.normal).next_down()).unwrap();
    let batch = merge.take_batch(1).unwrap();
    assert_eq!((batch.full_steps, batch.final_dt), (1, None));
    for n in [u32::MAX as u64 - 1, u32::MAX as u64, 1 << 32, 1 << 34] {
        let mut plan = after(n as f64 * f64::from(h.normal) + 0.1).unwrap();
        assert_eq!(plan.steps().unwrap(), n + 1);
        let first = plan.take_batch(u32::MAX).unwrap();
        assert_eq!(plan.steps().unwrap(), n + 1 - u64::from(u32::MAX));
        assert_eq!(first.full_steps, n.min(u64::from(u32::MAX)) as u32);
    }

    let small = time(0.1);
    let over = h
        .plan(Time::ZERO, Time::ZERO, Target::At(small))
        .unwrap()
        .end;
    assert!(over > small);
    for t in [0.09, 0.1, 0.1000000001] {
        assert!(h.plan(small, over, Target::At(time(t))).is_err());
    }
    assert!(h.plan(small, over, Target::At(over)).unwrap().is_empty());
    for t in [
        -1.0,
        f64::NAN,
        f64::INFINITY,
        2.0_f64.powi(40),
        2.0_f64.powi(-81),
    ] {
        assert!(Time::from_f64(t).is_err());
    }
    assert!(after(2.0_f64.powi(-58)).is_err());
    assert_eq!(after(2.0_f64.powi(-57)).unwrap().steps().unwrap(), 1);
    assert!(
        time(2.0_f64.powi(39))
            .checked_add(time(2.0_f64.powi(39)))
            .is_err()
    );
    assert!(Time::duration(u64::MAX, 1.5, None).is_err());
    let tiny = limits(2.0_f64.powi(27), 2.0);
    assert!(tiny.plan(start, start, Target::At(time(1e9))).is_err());
    assert!(FrameTimes::new(origin, 2.0_f64.powi(-21), 1, 1).is_err());
    let frames = FrameTimes::new(origin, 4.0, 1, 1).unwrap();
    assert!(frames.at(1 << 32).is_ok());
    assert!(frames.at((1 << 32) + 1).is_err());
    assert!(
        FrameTimes::new(origin, 4.0_f64.next_up(), 1, 1)
            .unwrap()
            .at(1 << 32)
            .is_err()
    );
}

#[test]
fn ordinary_batches_land_once_and_regroup_exactly() {
    let h = limits(1.0, 0.25);
    let start = time(0.00371);
    let (_, landing) = h.finish_startup(start).unwrap();
    let expected = landing
        .checked_add(Time::duration(511, h.normal, None).unwrap())
        .unwrap();
    for size in [1, 17, 64] {
        let mut age = start;
        while age < STARTUP_END {
            let batch = h.ordinary(age, size).unwrap();
            assert_eq!(batch.dt, f64::from(h.startup));
            age = age.advance(batch).unwrap();
            if batch.final_dt.is_some() {
                assert_eq!(age, landing);
            }
        }
        assert_eq!(age, landing);
        let mut left = 511;
        while left > 0 {
            let n = size.min(left);
            let batch = h.ordinary(age, n).unwrap();
            assert_eq!(
                batch,
                StepBatch {
                    full_steps: n,
                    dt: f64::from(h.normal),
                    final_dt: None
                }
            );
            age = age.advance(batch).unwrap();
            left -= n;
        }
        assert_eq!(age, expected);
    }
}
