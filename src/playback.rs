//! Interactive demand and workload feedback. Time inputs are wall seconds.
//! A service can retire work even when the presentation grid skips admission.

pub(crate) const BATCH_STEPS: u32 = 64;
pub(crate) const QUEUE_DEPTH: usize = 4;
pub(crate) const HARD: u32 = BATCH_STEPS * QUEUE_DEPTH as u32;

/// Pause and maximum speed both preserve the requested units per second.
#[derive(Clone, Copy, Debug)]
pub struct Playback {
    /// Positive finite simulation units per wall second.
    pub requested: f64,
    pub maximum: bool,
    pub paused: bool,
    /// Optional positive rate below nominal refresh. Gates integration
    /// opportunities only. The caller still services every presentation.
    pub cap_hz: Option<f64>,
}

impl Default for Playback {
    fn default() -> Self {
        Self {
            requested: 900.0,
            maximum: false,
            paused: false,
            cap_hz: None,
        }
    }
}

#[derive(Default)]
pub(crate) struct Scheduler {
    allowance: Allowance,
    previous: Option<(f64, Playback)>,
    credit: f64,
    period: f64,
    deadline: f64,
}

impl Scheduler {
    /// Return the elapsed interval and spendable simulation time. Transfer
    /// credit out until settlement so an error cannot replay a paid prefix.
    pub fn begin(
        &mut self,
        now: f64,
        refresh_hz: f64,
        play: Playback,
        next_step: impl FnOnce() -> Result<f64, &'static str>,
    ) -> Result<Option<(f64, f64)>, &'static str> {
        let rate = play.requested;
        let cap = play.cap_hz;
        let period = 1.0 / cap.map_or(refresh_hz, |hz| hz.min(refresh_hz));
        if !refresh_hz.is_finite()
            || refresh_hz <= 0.0
            || cap.is_some_and(|hz| !hz.is_finite() || hz <= 0.0)
            || !period.is_finite()
            || !(now / period).is_finite()
        {
            return Err("invalid presentation time or frequency");
        }
        let bank = rate * BANK * period;
        if rate <= 0.0 || !bank.is_finite() || bank == 0.0 {
            return Err("expected a positive speed with representable playback credit");
        }
        if period != self.period {
            *self = Self {
                period,
                ..Self::default()
            };
        }
        if play.paused {
            self.previous = None;
            self.credit = 0.0;
            return Ok(None);
        }
        if cap.is_some_and(|hz| hz < refresh_hz) && now < self.deadline {
            return Ok(None);
        }
        // Skip missed slots on the absolute grid. Division can round below
        // an integer even when multiplying that index by the period gives now.
        let n = (now / period).floor() + 1.0;
        let next = n * period;
        self.deadline = if next > now { next } else { (n + 1.0) * period };
        let Some((last, prior)) = self.previous.replace((now, play)) else {
            return Ok(None);
        };
        let elapsed = now - last;
        let mut credit = std::mem::take(&mut self.credit);
        if play.maximum {
            credit = f64::INFINITY;
        } else {
            let step = next_step()?;
            if prior.maximum || rate != prior.requested {
                credit = credit.min(step);
            }
            credit = (credit + rate * elapsed).min(bank + step);
        }
        Ok(Some((elapsed, credit)))
    }

    pub fn budget(&self) -> u32 {
        self.allowance.budget()
    }

    pub fn finish(&mut self, elapsed: f64, waiting: u32, issued: u32, credit: f64, limited: bool) {
        if credit.is_finite() {
            self.credit = credit;
        }
        self.allowance
            .observe(self.period, elapsed, waiting, issued, limited);
    }
}

// Fixed nonoverlapping blocks. A slow clock can reflect presentation
// backpressure even if all integration has retired. Require continuous
// demand limitation for timing cuts. Blanks can be grouped notifications.
// Discovery runs last, using the entry allowance and updated latch and clock.
const BLOCK: u32 = 8;
const CONFIRM: u32 = 2;
const REBASE: u32 = 4;
const RUNG: f64 = 1.08;
const START: f64 = 1.35;
const STRETCH: f64 = 1.05;
const BANK: f64 = 2.0;

#[derive(Default)]
struct Allowance {
    steps: f64,
    settled: bool,
    previous: u32,
    base: f64,
    slow_blocks: u32,
    span: f64,
    samples: u32,
    grow: bool,
    spare: bool,
    blocked: bool,
    skip_pressure_cut: bool,
}

impl Allowance {
    fn budget(&self) -> u32 {
        self.steps.round().max(1.) as u32
    }

    fn observe(&mut self, period: f64, dt: f64, waiting: u32, issued: u32, limited: bool) {
        let x = self.steps.max(1.);
        let multiple = dt / period;
        // A full issue can justify probing only after progress or with an empty FIFO.
        let grow = issued == self.budget() && (waiting == 0 || waiting < self.previous);
        self.previous = waiting + issued;
        self.samples += 1;
        self.span += multiple;
        self.grow |= grow;
        self.spare |= !limited;
        self.blocked |= limited && issued < self.budget();
        // A blank can reflect delayed notifications. A full refill from
        // empty also weakens the case for a pressure cut in this block.
        self.skip_pressure_cut |= issued == 0 || (waiting == 0 && grow);
        if self.samples == BLOCK {
            let mean = self.span / f64::from(BLOCK);
            self.base = self.base.min(mean).max(1.);
            let ratio = mean / self.base;
            if ratio > STRETCH && !self.spare {
                self.slow_blocks += 1;
                if self.slow_blocks >= CONFIRM {
                    // No further discovery is needed at the hard limit or when
                    // a confirmed cut cancels a full discovery gain.
                    let budget = self.budget();
                    self.settled |= budget == HARD || (budget > 1 && ratio >= START);
                    self.steps = (x / ratio).max(1.);
                }
                if self.slow_blocks == REBASE {
                    self.base = mean;
                    self.slow_blocks = 0;
                }
            } else {
                self.slow_blocks = 0;
                if self.blocked && !self.skip_pressure_cut {
                    self.steps = (x / RUNG).max(1.);
                    self.settled = true;
                } else if self.grow {
                    self.steps = (x * RUNG).min(f64::from(HARD));
                }
            }
            self.span = 0.;
            self.samples = 0;
            self.grow = false;
            self.spare = false;
            self.blocked = false;
            self.skip_pressure_cut = false;
        }
        if !self.settled && grow && multiple <= STRETCH * self.base.max(1.) {
            self.steps = (x * START).min(f64::from(HARD));
        }
    }
}

#[cfg(test)]
mod tests;
