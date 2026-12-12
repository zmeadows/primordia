package program

import "core:fmt"
import "core:math"
import "core:time"

import rds_gpu "primordia:rds/gpu"

import gl "vendor:OpenGL"

// Each running frame submits one batch of Euler steps, and the next frame waits
// for it before submitting another, so at most one batch is in flight. Batches
// are sized from the measured cost of earlier ones so that integration takes
// at most this share of real time, and at most this share of a 60 Hz frame in
// one batch. The rest is left for rendering, the compositor and other
// applications. When the advancement target needs more, the simulation runs
// slower instead. A step is never split, so a single step costlier than the
// batch limit still runs one per batch, at the same share of real time.
INTEGRATION_SHARE :: 0.5
MAX_BATCH_SECONDS :: INTEGRATION_SHARE / 60.0

Integration_Schedule :: struct {
	timer:             u32, // TIME_ELAPSED query timing the batch in flight
	batch_steps:       int, // steps in the batch in flight, 0 when none
	batch_target:      f64, // positive logical endpoint if this batch finishes a target
	batch_cpu_seconds: f64, // time taken to submit the batch in flight
	step_seconds:      f64, // measured cost of one step, 0 until measured
	owed_steps:        f64, // steps owed to real time, less than one between frames
}

@(require_results)
integration_schedule_create :: proc() -> (schedule: Integration_Schedule, ok: bool) {
	gl.impl_CreateQueries(gl.TIME_ELAPSED, 1, &schedule.timer)
	if err := gl.impl_GetError(); err != gl.NO_ERROR {
		fmt.eprintfln("OpenGL error %#x while creating the integration timer", err)
		return {}, false
	}
	return schedule, true
}

// Does not wait for a batch in flight; OpenGL keeps its resources until it completes.
integration_schedule_destroy :: proc(schedule: ^Integration_Schedule) {
	if schedule.timer != 0 do gl.DeleteQueries(1, &schedule.timer)
	schedule^ = {}
}

// Waits for the batch in flight, if any, and returns its steps, all now
// completed. Its timer result is not available before the batch completes, so
// reading it is the wait. The driver blocks without spinning.
integration_batch_complete :: proc(sim: ^Simulation_Instance) -> (completed_steps: int) {
	schedule := &sim.schedule
	if schedule.batch_steps == 0 do return 0

	gpu_nanoseconds: u64
	gl.GetQueryObjectui64v(schedule.timer, gl.QUERY_RESULT, &gpu_nanoseconds)

	// Small grids can cost more to submit than to integrate, and the slower
	// side limits the rate. Interleaved work from other processes inflates the
	// GPU time, which errs towards smaller batches.
	batch_seconds := max(f64(gpu_nanoseconds) * 1e-9, schedule.batch_cpu_seconds)
	schedule.step_seconds = batch_seconds / f64(schedule.batch_steps)

	completed_steps = schedule.batch_steps
	sim.steps += completed_steps
	if schedule.batch_target > 0 {
		sim.anchor_time = schedule.batch_target
		sim.anchor_step = sim.steps
	}
	schedule.batch_steps, schedule.batch_target = 0, 0
	return completed_steps
}

// Until the first measurement, submit just one step.
@(private = "file")
batch_limit :: proc(schedule: ^Integration_Schedule) -> int {
	if schedule.step_seconds == 0 do return 1
	return max(1, int(MAX_BATCH_SECONDS / schedule.step_seconds))
}

// Call either advancement policy only after integration_batch_complete.
advance_interactive :: proc(sim: ^Simulation_Instance, frame_seconds: f64) -> (steps: int) {
	schedule := &sim.schedule
	steps_per_second := SIMULATED_TIME_PER_SECOND / f64(sim.dt)
	if schedule.step_seconds > 0 {
		steps_per_second = min(steps_per_second, INTEGRATION_SHARE / schedule.step_seconds)
	}

	// Demand beyond one batch, as after a stall, is discarded rather than
	// caught up later. Only the fraction of a step carries over. The demand is
	// capped before conversion, which is undefined beyond the range of int.
	schedule.owed_steps += steps_per_second * frame_seconds
	steps = int(min(schedule.owed_steps, f64(batch_limit(schedule))))
	schedule.owed_steps -= math.floor(schedule.owed_steps)
	if steps == 0 do return 0

	submit_batch(sim, steps, sim.dt, 0)
	return steps
}

// The clock must resolve the endpoint snapping tolerance. This limits
// absolute targets to 2^28 nominal timesteps, including a requested range's
// exclusive end. Subnormals can compare equal to zero in this environment.
@(private = "file")
target_clock_problem :: proc(dt, target: f64) -> cstring {
	if !(target >= 0 && target <= max(f64)) || (target == 0 && transmute(u64)target << 1 != 0) {
		return "Simulated times must be finite, representable and nonnegative."
	}
	if !(dt >= math.F32_MIN && target * math.F64_EPSILON <= target_tolerance(dt)) {
		return fmt.ctprintf(
			"The integration clock supports times up to %.12g at this timestep.",
			target_tolerance(dt) / math.F64_EPSILON,
		)
	}
	return nil
}

@(private = "file")
target_tolerance :: proc(dt: f64) -> f64 {
	return dt * (math.F32_EPSILON / 2)
}

// Preflight equally spaced, indexed targets over [start, end). Before
// the completed time, advancement starts from the initial conditions.
// Allow rounding in division, multiplication and addition at both ends
// of each interval without walking a potentially enormous target list.
target_range_problem :: proc(sim: ^Simulation_Instance, start, end: f64, count: int) -> cstring {
	dt := f64(sim.dt)
	if issue := target_clock_problem(dt, start); issue != nil do return issue
	if issue := target_clock_problem(dt, end); issue != nil do return issue
	if end <= start do return "End time must be later than start time."
	now := simulated_time(sim)
	origin := now if start >= now else 0
	if start > origin && start - origin < math.F32_MIN {
		return "The advance to the start time is too small for an FP32 step."
	}
	if count > 1 && (end - start) / f64(count) < math.F32_MIN + 4 * math.F64_EPSILON * end {
		return "The simulated time between targets is too small. Increase the span or use fewer frames."
	}
	return nil
}

// Submit at most one batch. Complete it and repeat with the same target
// until reached. Only then does the GPU state represent that logical time.
// Partitioning at different targets changes the Euler trajectory. Even a
// normal FP32 step may leave a slowly changing concentration unchanged.
@(require_results)
advance_toward_time :: proc(sim: ^Simulation_Instance, target: f64) -> (reached: bool, problem: cstring) {
	assert(sim.schedule.batch_steps == 0)
	now := simulated_time(sim)
	dt := f64(sim.dt)
	if issue := target_clock_problem(dt, target); issue != nil do return false, issue
	if target < now do return false, "Target time precedes the completed time."
	if target == now do return true, nil

	// Resolve the interval from its anchor, independent of batch boundaries.
	// Snap within half an FP32 relative epsilon of a nominal step, including
	// just above a multiple where a spurious residual would otherwise follow.
	tolerance := target_tolerance(dt)
	span := target - sim.anchor_time
	full := int(math.floor(span / dt))
	tail := span - f64(full) * dt
	if dt - tail <= tolerance {
		full += 1
		tail = 0
	}
	remaining := full - (sim.steps - sim.anchor_step)
	last_dt := sim.dt
	// Only absorb a small residual alongside a full step. An explicitly
	// requested short interval on its own still requires a real step.
	if tail > tolerance || remaining == 0 {
		// Round the shortened step once. Its realized duration can differ
		// from the requested interval. Never integrate that rounding error.
		if tail < math.F32_MIN do return false, "The remaining interval is too small for an FP32 step."
		last_dt = f32(tail)
		remaining += 1
	}
	if remaining <= 0 || remaining > max(int) - sim.steps {
		return false, "The target step count is out of range."
	}

	limit := batch_limit(&sim.schedule)
	if remaining > limit {
		submit_batch(sim, limit, sim.dt, 0)
	} else {
		submit_batch(sim, remaining, last_dt, target)
	}
	return false, nil
}

@(private = "file")
submit_batch :: proc(sim: ^Simulation_Instance, steps: int, last_dt: f32, target: f64) {
	schedule := &sim.schedule
	assert(schedule.batch_steps == 0 && steps > 0)
	start := time.tick_now()
	gl.BeginQuery(gl.TIME_ELAPSED, schedule.timer)
	for _ in 1 ..< steps {
		rds_gpu.sim_integrate_euler(&sim.gpu, sim.dt)
	}
	rds_gpu.sim_integrate_euler(&sim.gpu, last_dt)
	gl.EndQuery(gl.TIME_ELAPSED)
	schedule.batch_cpu_seconds = time.duration_seconds(time.tick_since(start))
	schedule.batch_steps = steps
	schedule.batch_target = target
}
