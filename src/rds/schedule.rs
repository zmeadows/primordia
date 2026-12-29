//! Exact simulation times. All differences, divisions and accumulated
//! durations use the same lattice, even across a change in submission size.

use super::{Model, StepBatch};

const UNIT: i128 = 1 << 80;
const AGE_LIMIT: i128 = UNIT << 40;
const STARTUP_END: Time = Time(25 * UNIT);
const MAX_STEP: i128 = 3 * UNIT / 2;
const MIN_DT: f32 = 1.0 / (1_u64 << 57) as f32;
const COUNT_ERROR: &str = "integration step count exceeds u64";

/// An exact nonnegative simulation age or duration below 2^40.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Time(i128);

impl Time {
    pub const ZERO: Self = Self(0);

    /// The supplied number defines the request. Reject loss of resolution.
    pub fn from_f64(value: f64) -> Result<Self, &'static str> {
        if !(0.0..(AGE_LIMIT / UNIT) as f64).contains(&value) {
            return Err("simulation time outside [0, 2^40)");
        }
        let ticks = value * UNIT as f64;
        if ticks.fract() != 0.0 {
            return Err("simulation time is not a multiple of 2^-80");
        }
        Ok(Self(ticks as i128))
    }

    /// For display or numerical use. Never resume accounting from this value.
    pub fn as_f64(self) -> f64 {
        self.0 as f64 / UNIT as f64
    }

    pub fn checked_add(self, duration: Self) -> Result<Self, &'static str> {
        self.0
            .checked_add(duration.0)
            .filter(|&t| t < AGE_LIMIT)
            .map(Self)
            .ok_or("simulation age must stay below 2^40")
    }

    /// Subtract before rounding, especially for observations at large ages.
    pub fn since(self, earlier: Self) -> Result<Self, &'static str> {
        // Both operands are in [0, 2^120), so signed differences fit.
        if self < earlier {
            return Err("simulation time went backwards");
        }
        Ok(Self(self.0 - earlier.0))
    }

    fn step(dt: f32) -> Result<Self, &'static str> {
        if !(MIN_DT..=1.5).contains(&dt) {
            return Err("effective FP32 timestep outside [2^-57, 1.5]");
        }
        // Even the smallest supported step has all 24 bits on the lattice.
        Ok(Self((f64::from(dt) * UNIT as f64) as i128))
    }

    fn duration(full: u64, dt: f32, tail: Option<f32>) -> Result<Self, &'static str> {
        let last = tail.map(Self::step).transpose()?.unwrap_or(Self::ZERO);
        Self::step(dt)?
            .0
            .checked_mul(i128::from(full))
            .and_then(|ticks| ticks.checked_add(last.0))
            .filter(|&t| t < AGE_LIMIT)
            .map(Self)
            .ok_or("integration duration out of range")
    }

    /// For batches verified against the plan, with exact FP32 promotions.
    pub(super) fn advance(self, batch: StepBatch) -> Result<Self, &'static str> {
        let effective = |dt: f64| {
            let step = dt as f32;
            if f64::from(step) != dt {
                return Err("expected an effective FP32 timestep");
            }
            Ok(step)
        };
        self.checked_add(Self::duration(
            u64::from(batch.full_steps),
            effective(batch.dt)?,
            batch.final_dt.map(effective).transpose()?,
        )?)
    }
}

/// Independent indexed observations at constant speed, with a fixed effective
/// origin. The speed is simulation time per second of video.
#[derive(Clone, Copy, Debug)]
pub struct FrameTimes {
    origin: Time,
    speed: f64,
    p: u32,
    q: u32,
}

impl FrameTimes {
    /// Reduce the positive frame rate p/q. The first frame interval must
    /// be at least 2^-20 and its endpoint must be in range.
    pub fn new(origin: Time, speed: f64, p: u32, q: u32) -> Result<Self, &'static str> {
        if p == 0 || q == 0 {
            return Err("frame rate requires a positive numerator and denominator");
        }
        let (mut a, mut b) = (p, q);
        while b != 0 {
            (a, b) = (b, a % b);
        }
        let (p, q) = (p / a, q / a);
        // Compare before division. At equality the fused subtraction also
        // distinguishes an exact gap from one rounded up to the floor.
        let floor = f64::from(p) / (1 << 20) as f64;
        if !speed.is_normal() || speed.mul_add(f64::from(q), -floor) < 0.0 {
            return Err("video requires a finite positive speed and gap of at least 2^-20");
        }
        let times = Self {
            origin,
            speed,
            p,
            q,
        };
        times.at(1)?;
        Ok(times)
    }

    /// Evaluate the offset separately for each index through 2^32. Adding
    /// it in clock units keeps a large origin out of the FP64 arithmetic.
    pub fn at(self, index: u64) -> Result<Time, &'static str> {
        if index > 1 << 32 {
            return Err("video frame index exceeds 2^32");
        }
        if index == 0 {
            return Ok(self.origin);
        }
        // The gap floor implies normal products unless they overflow. Check
        // the real span near the limit in case the products rounded down.
        let elapsed = ((index as f64 * self.speed) * f64::from(self.q)) / f64::from(self.p);
        const SPAN: f64 = (1_u64 << 34) as f64;
        if elapsed > SPAN || (elapsed >= SPAN / 2.0 && self.exceeds_span(index)) {
            return Err("video elapsed time exceeds 2^34");
        }
        self.origin.checked_add(Time::from_f64(elapsed)?)
    }

    fn exceeds_span(self, index: u64) -> bool {
        // speed = m * 2^(exponent - 1023 - 52). Near the limit, i*m*q
        // and p * 2^34 in the same units both fit in 119 bits (32+53+32,
        // plus two for the factor of two and rounding). The shift is
        // positive since p < 2^32 and speed is at most 2^34 * p.
        let bits = self.speed.to_bits();
        let m = (bits & ((1 << 52) - 1)) | (1 << 52);
        let shift = 34 + 1023 + 52 - (bits >> 52);
        u128::from(index) * u128::from(m) * u128::from(self.q) > u128::from(self.p) << shift
    }
}

/// An equal timestamp from a distinct source observation is a resolution
/// error. Request an intentional repeat explicitly.
#[derive(Clone, Copy, Debug)]
pub enum Target {
    At(Time),
    Repeat,
}

#[derive(Clone, Copy, Debug)]
pub(super) struct StepLimits {
    startup: f32,
    normal: f32,
}

impl StepLimits {
    // Stop at the switch even when the caller has room for more.
    pub(super) fn ordinary(self, age: Time, limit: u32) -> Result<StepBatch, &'static str> {
        let startup = age < STARTUP_END;
        let mut batch = StepBatch {
            full_steps: limit,
            dt: f64::from(if startup { self.startup } else { self.normal }),
            final_dt: None,
        };
        let end = age.advance(batch)?;
        if startup && end >= STARTUP_END {
            let (segment, _) = self.finish_startup(age)?;
            // The proposed prefix reaches 25, so the landing fits in limit.
            batch.full_steps = segment.full.try_into().unwrap();
            batch.final_dt = segment.tail.map(f64::from);
        }
        Ok(batch)
    }

    /// Use the rescaled FP64 model, then narrow each analytical cap once.
    pub fn new(model: Model) -> Result<Self, &'static str> {
        let [a, b] = model.diffusion.coefficients()?;
        let c = a.max(b);
        let (startup, normal) = if c == 0.0 {
            (0.125, 1.5)
        } else {
            let guard: f64 = if model.diffusion.r <= 2.0 { 1.5 } else { 0.5 };
            (0.125_f64.min(0.4 / c), guard.min(1.3 / c))
        };
        let startup = startup as f32;
        let normal = normal as f32;
        Time::step(startup)?;
        Time::step(normal)?;
        Ok(Self { startup, normal })
    }

    // The switch is an integration boundary even without a prescribed
    // observation there. Carry its actual landing into the normal phase.
    fn finish_startup(self, age: Time) -> Result<(Segment, Time), &'static str> {
        let segment = Segment::new(STARTUP_END.since(age)?, self.startup, None)?;
        let end = age.checked_add(segment.duration()?)?;
        if end < STARTUP_END {
            return Err("startup ended below 25");
        }
        Ok((segment, end))
    }

    pub fn plan(self, previous: Time, age: Time, target: Target) -> Result<Plan, &'static str> {
        let mut plan = Plan {
            requested: previous,
            end: age,
            segments: [None, None],
        };
        let Target::At(target) = target else {
            return Ok(plan);
        };
        let gap = target.since(previous)?;
        if gap == Time::ZERO {
            return Err("distinct observation targets coincide");
        }
        plan.requested = target;

        if age < STARTUP_END && target >= STARTUP_END {
            let (startup, landing) = self.finish_startup(age)?;
            plan.segments[0] = Some(startup);
            plan.end = landing;
        }
        if target > plan.end {
            let normal = plan.end >= STARTUP_END;
            let dt = if normal { self.normal } else { self.startup };
            let distance = target.since(plan.end)?;
            let segment = Segment::new(distance, dt, Some(gap))?;
            if segment.full != 0 || segment.tail.is_some() {
                plan.end = plan.end.checked_add(segment.duration()?)?;
                plan.segments[usize::from(normal)] = Some(segment);
            }
        }
        // Also covers prior overshoot and abrupt changes in spacing. Reserve
        // half the public error budget for construction of the target.
        if (plan.end.0 - target.0).abs() > gap.0.min(MAX_STEP) >> 16 {
            return Err("cannot reach the observation within its timing tolerance");
        }
        plan.steps()?;
        Ok(plan)
    }
}

#[derive(Clone, Copy, Debug)]
struct Segment {
    full: u64,
    dt: f32,
    tail: Option<f32>,
}

impl Segment {
    // Only a mandatory startup landing has no observation gap. Never defer
    // that tail, and move it up one spacing if nearest would stop short.
    fn new(distance: Time, dt: f32, gap: Option<Time>) -> Result<Self, &'static str> {
        let cap = Time::step(dt)?.0;
        let mut full = u64::try_from(distance.0 / cap).map_err(|_| COUNT_ERROR)?;
        let remainder = Time(distance.0 % cap);
        let allowance = gap.map_or(0, |g| g.0.min(cap) >> 16);
        let mut tail = None;
        if remainder.0 > allowance {
            let mut last = remainder.as_f64() as f32;
            if gap.is_none() && Time::step(last)? < remainder {
                last = last.next_up();
            }
            Time::step(last)?;
            if last > dt {
                return Err("rounded remainder exceeds phase limit");
            }
            if last == dt {
                full = full.checked_add(1).ok_or(COUNT_ERROR)?;
            } else {
                tail = Some(last);
            }
        }
        Ok(Self { full, dt, tail })
    }

    fn duration(self) -> Result<Time, &'static str> {
        Time::duration(self.full, self.dt, self.tail)
    }

    fn steps(self) -> Result<u64, &'static str> {
        self.full
            .checked_add(u64::from(self.tail.is_some()))
            .ok_or(COUNT_ERROR)
    }
}

#[derive(Clone, Copy, Debug)]
pub(super) struct Plan {
    pub requested: Time,
    pub end: Time,
    segments: [Option<Segment>; 2],
}

impl Plan {
    pub fn steps(&self) -> Result<u64, &'static str> {
        self.segments
            .iter()
            .flatten()
            .try_fold(0_u64, |n, s| n.checked_add(s.steps()?).ok_or(COUNT_ERROR))
    }

    pub fn is_empty(&self) -> bool {
        self.segments.iter().all(Option::is_none)
    }

    /// Consume a prefix of this plan. The limit includes any attached tail.
    pub fn take_batch(&mut self, limit: u32) -> Option<StepBatch> {
        assert!(limit > 0);
        let slot = self.segments.iter_mut().find(|s| s.is_some())?;
        let segment = slot.as_mut().unwrap();
        let full_steps = segment.full.min(u64::from(limit)) as u32;
        segment.full -= u64::from(full_steps);
        let final_dt = if full_steps < limit {
            segment.tail.take()
        } else {
            None
        };
        let batch = StepBatch {
            full_steps,
            dt: f64::from(segment.dt),
            final_dt: final_dt.map(f64::from),
        };
        if segment.full == 0 && segment.tail.is_none() {
            *slot = None;
        }
        Some(batch)
    }
}

#[cfg(test)]
mod tests;
