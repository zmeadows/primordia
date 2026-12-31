use super::schedule::{Plan, StepLimits};
use super::{Endpoint, GpuSim, InitialState, Readback, StepBatch, Submission, Target, Time};
use crate::playback::{BATCH_STEPS, HARD, Playback, QUEUE_DEPTH, Scheduler};
use std::collections::VecDeque;
use std::rc::Rc;
use std::sync::{Arc, OnceLock};

const OBSERVATION_STEPS: u64 = 1 << 21;

/// An entire observation has been accepted by the queue. Check
/// [Trajectory::is_complete] separately before using it as a completed result.
#[derive(Clone, Debug)]
pub struct Observation {
    generation: Rc<()>,
    index: u64,
    requested: Time,
    effective: Time,
}

impl Observation {
    fn initial(age: Time) -> Self {
        Self {
            generation: Rc::new(()),
            index: 0,
            requested: age,
            effective: age,
        }
    }

    /// Zero at the initial state. Repeats have their own indices.
    pub fn index(&self) -> u64 {
        self.index
    }

    pub fn requested(&self) -> Time {
        self.requested
    }

    pub fn effective(&self) -> Time {
        self.effective
    }
}

/// A single GPU simulation with bounded, queue-ordered integration.
///
/// The device owner must record uncaptured errors and device loss in the
/// shared error cell, including during initialization. Report polling and
/// scoped errors there too. Discard all affected results on failure, even
/// if reported later. A queue callback alone cannot certify GPU success.
pub struct Trajectory {
    sim: GpuSim,
    state: Progress<Submission>,
}

impl Trajectory {
    /// Adopt a fresh simulation or one with all previous integration confirmed.
    /// The given age is the initial integration baseline. Initial uploads and
    /// readbacks are ordered by the queue and have independent lifetimes.
    pub fn new(
        sim: GpuSim,
        age: Time,
        device_error: Arc<OnceLock<String>>,
    ) -> Result<Self, &'static str> {
        let limits = StepLimits::new(sim.model())?;
        let state = Progress::new(limits, age, device_error);
        state.check()?;
        Ok(Self { sim, state })
    }

    /// Last fully submitted observation. May be behind a partial advance.
    pub fn observation(&self) -> &Observation {
        &self.state.last
    }

    pub fn submitted(&self) -> Time {
        self.state.submitted()
    }

    /// Preflight the entire request and return its predicted effective age.
    /// A distinct request must be later than the last submitted observation.
    /// Its endpoint error is at most 2^-16 times the smaller of the requested
    /// gap and 1.5. A repeat preserves the previous discrepancy.
    pub fn begin(&mut self, target: Target) -> Result<Time, &'static str> {
        self.state.begin(target)
    }

    /// Issue at most one batch. None means a suffix is still pending, possibly
    /// due to backpressure. Stop calling to pause, call again to resume (also
    /// after synchronous rejection). On Some, enqueue any desired snapshot
    /// before driving another observation.
    pub fn drive(&mut self) -> Result<Option<Observation>, &'static str> {
        self.state.drive(|batch| {
            let token = self.sim.submit(batch)?;
            Ok((token.effective_batch(), token))
        })
    }

    /// Drop only the unsent suffix. This neither rewinds the trajectory nor
    /// commits the abandoned request. A new target must fit the actual prefix.
    pub fn abandon(&mut self) {
        self.state.pending = None;
    }

    /// Retire the contiguous completed prefix and return its effective age.
    /// First drive native device polling or yield to the browser event loop.
    /// Call even while paused to free queue capacity.
    pub fn poll(&mut self) -> Result<Time, &'static str> {
        self.state.retire(Submission::is_complete)
    }

    /// As of the last poll. Stale and foreign observations are errors.
    pub fn is_complete(&self, observation: &Observation) -> Result<bool, &'static str> {
        self.state.is_complete(observation)
    }

    /// Borrow the last fully submitted observation while its endpoint is current.
    /// Queue ordering permits reads before completion. Even a completed
    /// observation loses access once a subsequent advance submits a prefix.
    pub fn observed(&self) -> Result<(&Observation, Endpoint<'_>), &'static str> {
        self.state.check()?;
        if self.submitted() != self.state.last.effective {
            return Err("partial progress has overwritten the observation");
        }
        Ok((&self.state.last, self.sim.endpoint()))
    }

    /// Immediately enqueue an optional concentration copy, tagged with its
    /// source. This does not capture the compensation needed for continuation.
    pub fn snapshot(&self) -> Result<(Observation, Readback), &'static str> {
        let (tag, _) = self.observed()?;
        let copy = self.sim.readback();
        self.state.check()?;
        Ok((tag.clone(), copy))
    }

    /// Queue a fresh state, clearing compensation. Old tokens still count
    /// toward backpressure but cannot advance the new trajectory.
    pub fn replace(&mut self, initial: InitialState<'_>, age: Time) -> Result<(), &'static str> {
        self.state.check()?;
        self.sim.replace(initial)?;
        self.state.replace(age);
        self.state.check()
    }
}

// The queue owns each completion token until retirement. Replacement detaches
// its end age. Accounting never needs to inspect a GPU resource.
struct Progress<T> {
    limits: StepLimits,
    last: Observation,
    pending: Option<Plan>,
    completed: Time,
    outstanding: VecDeque<(T, Option<Time>)>,
    device_error: Arc<OnceLock<String>>,
    invalid: bool,
}

impl<T> Progress<T> {
    fn new(limits: StepLimits, age: Time, device_error: Arc<OnceLock<String>>) -> Self {
        Self {
            limits,
            last: Observation::initial(age),
            pending: None,
            completed: age,
            outstanding: VecDeque::with_capacity(QUEUE_DEPTH),
            device_error,
            invalid: false,
        }
    }

    fn check(&self) -> Result<(), &'static str> {
        if self.device_error.get().is_some() {
            return Err("GPU device failed, discard trajectory and dependent results");
        }
        if self.invalid {
            return Err("submitted work diverged from plan, discard trajectory");
        }
        Ok(())
    }

    fn submitted(&self) -> Time {
        self.outstanding
            .back()
            .and_then(|(_, end)| *end)
            .unwrap_or(self.completed)
    }

    fn begin(&mut self, target: Target) -> Result<Time, &'static str> {
        self.check()?;
        if self.pending.is_some() {
            return Err("finish or abandon the active observation first");
        }
        if self.last.index == u64::MAX {
            return Err("observation index exhausted");
        }
        if matches!(target, Target::Repeat) && self.submitted() != self.last.effective {
            return Err("cannot repeat an observation after partial integration");
        }
        let plan = self
            .limits
            .plan(self.last.requested, self.submitted(), target)?;
        if plan.steps()? > OBSERVATION_STEPS {
            return Err("observation exceeds integration work budget");
        }
        self.pending = Some(plan);
        Ok(plan.end)
    }

    fn drive(
        &mut self,
        submit: impl FnOnce(StepBatch) -> Result<(StepBatch, T), &'static str>,
    ) -> Result<Option<Observation>, &'static str> {
        self.check()?;
        // Consume a tentative copy only. A synchronous rejection leaves the
        // original cursor and all accepted work intact.
        let mut plan = self.pending.ok_or("no observation in progress")?;
        if let Some(batch) = plan.take_batch(BATCH_STEPS) {
            if self.outstanding.len() >= QUEUE_DEPTH {
                return Ok(None);
            }
            self.accept(batch, submit(batch)?)?;
            if !plan.is_empty() {
                self.pending = Some(plan);
                return Ok(None);
            }
        }
        if self.submitted() != plan.end {
            self.invalid = true;
            return Err("submitted age differs from planned endpoint");
        }
        self.pending = None;
        self.last.index += 1; // Checked by begin before issuing any work.
        self.last.requested = plan.requested;
        self.last.effective = plan.end;
        Ok(Some(self.last.clone()))
    }

    fn accept(
        &mut self,
        batch: StepBatch,
        (actual, token): (StepBatch, T),
    ) -> Result<(), &'static str> {
        self.check()?;
        if actual != batch {
            self.invalid = true;
            return Err("GPU returned unexpected effective steps");
        }
        let end = self
            .submitted()
            .advance(actual)
            .inspect_err(|_| self.invalid = true)?;
        self.outstanding.push_back((token, Some(end)));
        Ok(())
    }

    fn retire(&mut self, ready: impl Fn(&T) -> bool) -> Result<Time, &'static str> {
        self.check()?;
        while let Some((token, end)) = self.outstanding.front() {
            if !ready(token) {
                break;
            }
            self.check()?;
            if let Some(age) = end {
                self.completed = *age;
            }
            self.outstanding.pop_front();
        }
        Ok(self.completed)
    }

    fn is_complete(&self, observation: &Observation) -> Result<bool, &'static str> {
        self.check()?;
        if !Rc::ptr_eq(&self.last.generation, &observation.generation) {
            return Err("observation belongs to another trajectory");
        }
        Ok(observation.effective <= self.completed)
    }

    fn replace(&mut self, age: Time) {
        for (_, end) in &mut self.outstanding {
            *end = None;
        }
        self.last = Observation::initial(age);
        self.pending = None;
        self.completed = age;
    }
}

/// Interactive owner of a single trajectory. Keep the device monitor
/// installed as for [Trajectory]. Only integration records count toward drain.
pub struct Player {
    owner: Trajectory,
    scheduler: Scheduler,
    sample: Option<(f64, Time)>,
    drawing: bool,
    pub playback: Playback,
}

#[derive(Debug)]
pub struct PlaybackStatus {
    pub submitted: Time,
    pub completed: Time,
    /// Completed units per wall second since the previous distinct timestamp.
    pub achieved: Option<f64>,
    /// Continue servicing while playing or draining, including on skipped frames.
    pub repaint: bool,
}

impl Player {
    /// Take a drained trajectory. Finish or abandon any prescribed suffix first.
    pub fn start(slot: &mut Option<Trajectory>) -> Option<Self> {
        let state = &slot.as_ref()?.state;
        if state.pending.is_some() || !state.outstanding.is_empty() {
            return None;
        }
        Some(Self {
            owner: slot.take()?,
            scheduler: Scheduler::default(),
            sample: None,
            drawing: false,
            playback: Playback::default(),
        })
    }

    /// Reanchor prescribed time and invalidate prior observations. Preserve
    /// both GPU compensation and the exact effective age.
    pub fn take_drained(slot: &mut Option<Self>) -> Option<Trajectory> {
        let player = slot.as_ref()?;
        if player.drawing || !player.owner.state.outstanding.is_empty() {
            return None;
        }
        let mut owner = slot.take()?.owner;
        owner.state.replace(owner.submitted());
        Some(owner)
    }

    pub(super) fn check_draw(&self) -> Result<(), &'static str> {
        if self.drawing {
            return Err("submit or cancel the selected draw first");
        }
        Ok(())
    }

    /// Reserve the latest submitted field for read-only use on the same queue.
    /// Extra UI passes may reuse this selection. Never reuse a retained binding
    /// for a later draw without selecting again.
    pub fn select_draw(&mut self) -> Result<Endpoint<'_>, &'static str> {
        self.owner.state.check()?;
        self.drawing = true;
        Ok(self.owner.sim.endpoint())
    }

    /// Release the selection only after submission or cancellation of its draw.
    pub fn finish_draw(&mut self) {
        self.drawing = false;
    }

    pub fn replace(&mut self, initial: InitialState<'_>, age: Time) -> Result<(), &'static str> {
        self.check_draw()?;
        self.owner.replace(initial, age)?;
        self.scheduler = Scheduler::default();
        self.sample = None;
        Ok(())
    }

    /// Call once per frame after edits, even on skipped opportunities. Supply
    /// monotonic seconds and nominal display Hz (use a fallback if unknown).
    /// Service a pause before going inactive. Yield between browser frames.
    /// On error stop this frame. A submitted prefix stays charged, unused
    /// funds from a failed issue are discarded. Discard failed GPU results.
    pub fn service(&mut self, now: f64, refresh_hz: f64) -> Result<PlaybackStatus, &'static str> {
        self.check_draw()?;
        let owner = &mut self.owner;
        #[cfg(not(target_arch = "wasm32"))]
        owner.sim.poll(&owner.state.device_error);
        let completed = owner.poll()?;
        if !now.is_finite() || now < self.sample.map_or(0.0, |(last, _)| last) {
            return Err("invalid or reversed playback clock");
        }
        // Keep the first sample at a repeated timestamp, even across retirements.
        let (last, age) = *self.sample.get_or_insert((now, completed));
        let achieved = if now > last {
            self.sample = Some((now, completed));
            Some(completed.since(age)?.as_f64() / (now - last))
        } else {
            None
        };
        let state = &mut owner.state;
        let scheduler = &mut self.scheduler;
        if let Some((elapsed, credit)) =
            scheduler.begin(now, refresh_hz, self.playback, || state.next_step())?
        {
            let waiting = state
                .outstanding
                .iter()
                .map(|(s, _)| count(s.effective_batch()))
                .sum();
            state.issue(scheduler, elapsed, credit, waiting, |batch| {
                let token = owner.sim.submit(batch)?;
                Ok((token.effective_batch(), token))
            })?;
        }
        Ok(PlaybackStatus {
            submitted: state.submitted(),
            completed,
            achieved,
            repaint: !self.playback.paused || !state.outstanding.is_empty(),
        })
    }
}

fn count(batch: StepBatch) -> u32 {
    batch.full_steps + u32::from(batch.final_dt.is_some())
}

impl<T> Progress<T> {
    fn next_step(&self) -> Result<f64, &'static str> {
        let batch = self.limits.ordinary(self.submitted(), 1)?;
        Ok(batch.final_dt.unwrap_or(batch.dt))
    }

    fn issue(
        &mut self,
        scheduler: &mut Scheduler,
        elapsed: f64,
        mut credit: f64,
        waiting: u32,
        mut submit: impl FnMut(StepBatch) -> Result<(StepBatch, T), &'static str>,
    ) -> Result<(), &'static str> {
        let budget = scheduler.budget();
        let mut room = budget.min(HARD - waiting);
        let mut issued = 0;
        while room > 0 && self.outstanding.len() < QUEUE_DEPTH && credit > 0. {
            let start = self.submitted();
            let mut batch = self.limits.ordinary(start, room.min(BATCH_STEPS))?;
            if start.advance(batch)?.since(start)?.as_f64() > credit {
                let n = batch.full_steps.min((credit / batch.dt).floor() as u32);
                if n == 0 {
                    break;
                }
                batch = self.limits.ordinary(start, n)?;
            }
            self.accept(batch, submit(batch)?)?;
            issued += count(batch);
            room -= count(batch);
            credit -= self.submitted().since(start)?.as_f64();
        }
        let limited = issued == budget || credit >= self.next_step()?;
        scheduler.finish(elapsed, waiting, issued, credit, limited);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::rds::PRESETS;

    #[test]
    fn partial_progress_and_completion_order() {
        let limits = StepLimits::new(PRESETS[14].1.model().unwrap()).unwrap();
        let error = Arc::new(OnceLock::new());
        let mut state = Progress::new(limits, Time::ZERO, error.clone());
        let target = |t| Target::At(Time::from_f64(t).unwrap());
        assert!(state.begin(target(1e9)).is_err());
        let end = state.begin(target(26.1)).unwrap();
        let mut accepted = Vec::new();
        let mut issue = |batch: StepBatch| {
            accepted.push(batch);
            Ok((batch, accepted.len()))
        };
        assert!(state.drive(&mut issue).unwrap().is_none());
        let prefix = state.submitted();
        assert!(prefix > Time::ZERO && prefix < end);
        assert_eq!(state.completed, Time::ZERO);
        assert!(state.drive(|_| Err("rejected suffix")).is_err());
        assert_eq!(state.submitted(), prefix);
        assert_eq!(state.last.requested(), Time::ZERO);
        assert!(state.begin(Target::Repeat).is_err());

        // Resume, then deliver the second callback before the first.
        assert!(state.drive(&mut issue).unwrap().is_none());
        let second = state.submitted();
        assert_eq!(state.retire(|&i| i == 2).unwrap(), Time::ZERO);
        assert_eq!(state.retire(|&i| i <= 2).unwrap(), second);
        let observation = loop {
            if let Some(o) = state.drive(&mut issue).unwrap() {
                break o;
            }
            state.retire(|_| true).unwrap();
        };
        assert_eq!(observation.effective(), end);
        assert_eq!(observation.requested(), Time::from_f64(26.1).unwrap());
        assert_eq!(state.submitted(), end);
        let mut expected = limits.plan(Time::ZERO, Time::ZERO, target(26.1)).unwrap();
        for actual in accepted {
            let batch = expected.take_batch(BATCH_STEPS).unwrap();
            assert_eq!(
                (actual.full_steps, actual.dt, actual.final_dt),
                (batch.full_steps, batch.dt, batch.final_dt)
            );
        }
        assert!(expected.is_empty());

        state.begin(Target::Repeat).unwrap();
        let repeat = state
            .drive(|_| panic!("repeat submitted work"))
            .unwrap()
            .unwrap();
        assert_eq!(repeat.index(), observation.index() + 1);
        assert_eq!(repeat.effective(), observation.effective());
        assert!(!state.is_complete(&repeat).unwrap());
        assert_eq!(state.retire(|_| true).unwrap(), end);
        assert!(state.is_complete(&observation).unwrap() && state.is_complete(&repeat).unwrap());

        state.begin(target(1000.0)).unwrap();
        for _ in 0..QUEUE_DEPTH {
            assert!(state.drive(|b| Ok((b, 0))).unwrap().is_none());
        }
        assert!(state.drive(|_| panic!("queue full")).unwrap().is_none());
        let fresh = Time::from_f64(1.0).unwrap();
        state.replace(fresh);
        assert!(state.is_complete(&repeat).is_err());
        assert_eq!(state.submitted(), fresh);
        assert_eq!(state.retire(|_| true).unwrap(), fresh);
        assert_eq!(state.last.index(), 0);
        assert!(state.drive(|_| unreachable!()).is_err());

        state.begin(target(1.1)).unwrap();
        let o = state.drive(|b| Ok((b, 1))).unwrap().unwrap();
        error.set("device lost".into()).unwrap();
        assert!(state.retire(|_| true).is_err());
        assert!(state.is_complete(&o).is_err());
        assert_eq!(state.completed, fresh);

        let mut bad = Progress::new(limits, fresh, Arc::default());
        bad.begin(target(1.1)).unwrap();
        let mismatch = bad.drive(|mut batch| {
            batch.final_dt = None;
            Ok((batch, ()))
        });
        assert!(mismatch.is_err());
        assert!(bad.drive(|_| panic!("resumed invalid trajectory")).is_err());
    }

    #[test]
    fn overload_and_detached_integration() {
        let limits = StepLimits::new(PRESETS[7].1.model().unwrap()).unwrap();
        let mut maxima = Vec::new();
        for maximum in [true, false] {
            let play = Playback {
                maximum,
                ..Playback::default()
            };
            let mut state = Progress::new(limits, Time::ZERO, Arc::default());
            let mut s = Scheduler::default();
            let mut ages = Vec::new();
            let mut serial = 0;
            // At one opportunity per second even the entire queue cannot
            // fund 900 units. Both modes should issue the same prefixes.
            for i in 0..30 {
                state.retire(|_| true).unwrap();
                if let Some((dt, credit)) = s
                    .begin(f64::from(i), 1.0, play, || state.next_step())
                    .unwrap()
                {
                    state
                        .issue(&mut s, dt, credit, 0, |b| {
                            assert!((1..=64).contains(&count(b)));
                            serial += 1;
                            Ok((b, (serial, count(b))))
                        })
                        .unwrap();
                    ages.push(state.submitted());
                }
            }
            if maximum {
                maxima = ages;
            } else {
                assert_eq!(ages, maxima);
            }
            assert_eq!(state.outstanding.len(), 4);
            let charge =
                |p: &Progress<(u32, u32)>| p.outstanding.iter().map(|((_, n), _)| *n).sum::<u32>();
            assert_eq!(charge(&state), 256);
            state.replace(Time::ZERO);
            let mut fresh = Scheduler::default();
            fresh.begin(0.0, 1.0, play, || unreachable!()).unwrap();
            state
                .issue(&mut fresh, 1.0, 900.0, charge(&state), |_| {
                    panic!("full queue")
                })
                .unwrap();
            // Release just the first detached packet and refill its slot.
            assert_eq!(
                state.retire(|&(id, _)| id == serial - 3).unwrap(),
                Time::ZERO
            );
            assert_eq!(charge(&state), 192);
            state
                .issue(&mut fresh, 1.0, 900.0, charge(&state), |b| {
                    Ok((b, (serial + 1, count(b))))
                })
                .unwrap();
            assert_eq!((state.outstanding.len(), charge(&state)), (4, 193));
            assert_eq!(state.retire(|&(id, _)| id <= serial).unwrap(), Time::ZERO);
            let age = state.submitted();
            assert_eq!(
                age,
                Time::ZERO
                    .advance(limits.ordinary(Time::ZERO, 1).unwrap())
                    .unwrap()
            );
            assert_eq!(state.retire(|_| true).unwrap(), age);
        }
    }

    #[test]
    fn rejected_normal_suffix_keeps_the_startup_landing() {
        let limits = StepLimits::new(PRESETS[14].1.model().unwrap()).unwrap();
        let mut s = Scheduler::default();
        let mut state = Progress::new(limits, Time::from_f64(24.0).unwrap(), Arc::default());
        let play = Playback::default();
        // Build up finite demand, then reject the second packet at the switch.
        for i in 0..5 {
            if let Some((elapsed, credit)) = s
                .begin(f64::from(i), 1.0, play, || state.next_step())
                .unwrap()
            {
                state
                    .issue(&mut s, elapsed, credit, 0, |b| Ok((b, ())))
                    .unwrap();
                state.retire(|_| true).unwrap();
            }
        }
        let (elapsed, credit) = s
            .begin(5.0, 1.0, play, || state.next_step())
            .unwrap()
            .unwrap();
        let landing = Time::from_f64(25.0).unwrap();
        let mut packets = 0;
        let result = state.issue(&mut s, elapsed, credit, 0, |b| {
            packets += 1;
            if packets == 2 {
                return Err("rejected");
            }
            Ok((b, ()))
        });
        assert_eq!(result, Err("rejected"));
        assert_eq!(state.submitted(), landing);
        assert_eq!(state.outstanding.len(), 1);
        assert_eq!(state.retire(|_| true).unwrap(), landing);
        let normal = state.next_step().unwrap();
        let play = Playback {
            requested: normal,
            ..play
        };
        let (elapsed, credit) = s
            .begin(6.0, 1.0, play, || state.next_step())
            .unwrap()
            .unwrap();
        assert_eq!(credit, normal);
        state
            .issue(&mut s, elapsed, credit, 0, |b| Ok((b, ())))
            .unwrap();
        assert_eq!(state.submitted().since(landing).unwrap().as_f64(), normal);
    }
}
