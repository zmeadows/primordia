use super::schedule::{Plan, StepLimits};
use super::{GpuSim, InitialState, Readback, StepBatch, Submission, Target, Time};
use std::collections::VecDeque;
use std::rc::Rc;
use std::sync::{Arc, OnceLock};

// Provisional resource budgets, independent of the clock and count domains.
// One drive call can issue at most one submission.
const BATCH_STEPS: u32 = 64;
const QUEUE_DEPTH: usize = 4;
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

    /// Immediately enqueue an optional concentration copy, tagged with its
    /// source. This does not capture the compensation needed for continuation.
    pub fn snapshot(&self) -> Result<(Observation, Readback), &'static str> {
        self.state.check()?;
        if self.submitted() != self.state.last.effective {
            return Err("partial progress has overwritten the observation");
        }
        let copy = self.sim.readback();
        self.state.check()?;
        Ok((self.state.last.clone(), copy))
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
            let (actual, token) = submit(batch)?;
            self.check()?;
            if actual.full_steps != batch.full_steps
                || actual.dt != batch.dt
                || actual.final_dt != batch.final_dt
            {
                self.invalid = true;
                return Err("GPU returned unexpected effective steps");
            }
            let end = self
                .submitted()
                .advance(actual)
                .inspect_err(|_| self.invalid = true)?;
            self.outstanding.push_back((token, Some(end)));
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
}
