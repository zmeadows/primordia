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
	gl.DeleteQueries(1, &schedule.timer)
	schedule^ = {}
}

// Waits for the batch in flight, if any, and returns its steps, all now
// completed. Its timer result is not available before the batch completes, so
// reading it is the wait. The driver blocks without spinning.
integration_batch_complete :: proc(schedule: ^Integration_Schedule) -> (completed_steps: int) {
	if schedule.batch_steps == 0 do return 0

	gpu_nanoseconds: u64
	gl.GetQueryObjectui64v(schedule.timer, gl.QUERY_RESULT, &gpu_nanoseconds)

	// Small grids can cost more to submit than to integrate, and the slower
	// side limits the rate. Interleaved work from other processes inflates the
	// GPU time, which errs towards smaller batches.
	batch_seconds := max(f64(gpu_nanoseconds) * 1e-9, schedule.batch_cpu_seconds)
	schedule.step_seconds = batch_seconds / f64(schedule.batch_steps)

	completed_steps = schedule.batch_steps
	schedule.batch_steps = 0
	return completed_steps
}

// Submits the steps owed for frame_seconds of running, at the advancement
// target or at the rate the step cost allows, whichever is lower, and returns
// their count. Call after integration_batch_complete. A new simulation has an
// unknown step cost, so its first batch is a single step that measures it.
integration_batch_submit :: proc(
	schedule: ^Integration_Schedule,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	dt: f32,
	frame_seconds: f64,
) -> (
	steps: int,
) {
	assert(schedule.batch_steps == 0, "An integration batch is still in flight")

	steps_per_second := SIMULATED_TIME_PER_SECOND / f64(dt)
	max_steps := 1
	if schedule.step_seconds > 0 {
		steps_per_second = min(steps_per_second, INTEGRATION_SHARE / schedule.step_seconds)
		max_steps = max(1, int(MAX_BATCH_SECONDS / schedule.step_seconds))
	}

	// Demand beyond one batch, as after a stall, is discarded rather than
	// caught up later. Only the fraction of a step carries over. The demand is
	// capped before conversion, which is undefined beyond the range of int.
	schedule.owed_steps += steps_per_second * frame_seconds
	steps = int(min(schedule.owed_steps, f64(max_steps)))
	schedule.owed_steps -= math.floor(schedule.owed_steps)
	if steps == 0 do return 0

	start := time.tick_now()
	gl.BeginQuery(gl.TIME_ELAPSED, schedule.timer)
	for _ in 0 ..< steps {
		rds_gpu.sim_integrate_euler(sim, dt)
	}
	gl.EndQuery(gl.TIME_ELAPSED)
	schedule.batch_cpu_seconds = time.duration_seconds(time.tick_since(start))
	schedule.batch_steps = steps
	return steps
}
