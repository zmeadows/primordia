use super::*;

#[test]
fn delayed_progress_can_escape_one_step_startup() {
    // Completions arrive four decisions later. The queue never empties.
    let mut allowance = Allowance::default();
    let mut fifo = std::collections::VecDeque::new();
    for _ in 0..24 {
        if fifo.len() == QUEUE_DEPTH {
            fifo.pop_front();
        }
        let waiting = fifo.iter().sum();
        let issue = allowance.budget().min(BATCH_STEPS);
        allowance.observe(1.0, 1.0, waiting, issue, true);
        fifo.push_back(issue);
    }
    assert!(allowance.budget() >= 40);
}

#[test]
fn correlated_slow_frames_need_continuous_demand_for_a_cut() {
    let mut allowance = Allowance::default();
    // A slow output can constrain service even if every packet has retired.
    for _ in 0..8 {
        allowance.observe(1.0, 1.0, 0, allowance.budget(), true);
    }
    let before = allowance.budget();
    assert!(before > 1);
    for _ in 0..3 {
        for i in 0..8 {
            let demand = if i == 0 { 1 } else { allowance.budget() };
            allowance.observe(1.0, 1.2, 0, demand, i != 0);
        }
    }
    let slack = allowance.budget();
    assert!(slack >= before);
    for _ in 0..24 {
        allowance.observe(1.0, 1.5, 0, allowance.budget(), true);
    }
    let congested = allowance.budget();
    assert!(congested < slack);
    for _ in 0..80 {
        allowance.observe(1.0, 1.0, 0, allowance.budget(), true);
    }
    assert!(allowance.budget() > congested);
}

#[test]
fn credit_controls_and_skipped_pause() {
    let mut play = Playback {
        cap_hz: Some(4.0),
        ..Playback::default()
    };
    let mut s = Scheduler::default();
    let mut service = |t, play| {
        let (elapsed, credit) = s.begin(t, 8.0, play, || Ok(1.5)).unwrap()?;
        // No free records. Carry the entire unspent balance.
        s.finish(elapsed, HARD, 0, credit, true);
        Some(credit)
    };
    assert_eq!(service(0.0, play), None);
    assert_eq!(service(20.0, play), Some(451.5));
    play.requested = 8.0;
    assert_eq!(service(20.25, play), Some(3.5));
    play.maximum = true;
    assert_eq!(service(20.5, play), Some(f64::INFINITY));
    play.maximum = false;
    assert_eq!(service(20.75, play), Some(2.0));
    play.paused = true;
    assert_eq!(service(20.875, play), None);
    play.paused = false;
    assert_eq!(service(22.0, play), None);
    assert_eq!(service(22.25, play), Some(2.0));
    play.cap_hz = None;
    assert_eq!(service(22.375, play), None);
    assert_eq!(service(22.5, play), Some(1.0));
}

#[test]
fn aligned_presentation_grid() {
    for (refresh, cap) in [(120, 60), (165, 90), (60, 30), (165, 60), (144, 60)] {
        let play = Playback {
            cap_hz: Some(f64::from(cap)),
            ..Playback::default()
        };
        let hz = f64::from(refresh);
        let mut s = Scheduler::default();
        assert_eq!(s.begin(0.0, hz, play, || Ok(1.0)).unwrap(), None);
        assert_eq!(s.deadline, 1.0 / f64::from(cap));

        let mut active = 0;
        for frame in 1..=600 * refresh {
            let now = f64::from(frame) / hz;
            if s.begin(now, hz, play, || Ok(1.0)).unwrap().is_some() {
                active += 1;
            }
            assert!(
                s.deadline > now,
                "{refresh} Hz, cap {cap} Hz, frame {frame}, deadline {} <= {now}",
                s.deadline
            );
        }
        assert_eq!(active, 600 * cap, "{refresh} Hz, cap {cap} Hz");
    }
}

#[test]
fn presentation_grid_skips_missed_slots() {
    let play = Playback {
        cap_hz: Some(4.0),
        ..Playback::default()
    };
    let mut s = Scheduler::default();
    let mut service = |now| s.begin(now, 16.0, play, || Ok(1.0)).unwrap().is_some();
    assert!(!service(0.0));
    // Jump an hour plus one frame. The next slot stays on the quarter second.
    assert!(service(3600.0625));
    assert!(!service(3600.125));
    assert!(!service(3600.1875));
    assert!(service(3600.25));
}

#[test]
fn presentation_grid_and_invalid_inputs() {
    // Sample between grid boundaries so this counts eligibility independently
    // of binary rounding of services exactly on a deadline.
    for cap in [90, 120, 165, 240] {
        let play = Playback {
            cap_hz: Some(f64::from(cap)),
            ..Playback::default()
        };
        let mut s = Scheduler::default();
        let active = (0..=165)
            .filter(|&i| {
                s.begin((f64::from(i) + 0.25) / 165.0, 165.0, play, || Ok(1.0))
                    .unwrap()
                    .is_some()
            })
            .count();
        assert_eq!(active, cap.min(165) as usize);
    }
    for invalid in [0.0, -1.0, f64::NAN, f64::INFINITY] {
        let mut s = Scheduler::default();
        let mut play = Playback::default();
        assert!(s.begin(0.0, invalid, play, || Ok(1.0)).is_err());
        play.cap_hz = Some(invalid);
        assert!(s.begin(0.0, 60.0, play, || Ok(1.0)).is_err());
        play.cap_hz = None;
        play.requested = invalid;
        assert!(s.begin(0.0, 60.0, play, || Ok(1.0)).is_err());
    }
}
