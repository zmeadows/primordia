package main

import "primordia:graphics"
import rds_gpu "primordia:rds/gpu"

import "core:fmt"
import "core:os"
import "core:time"

import gl "vendor:OpenGL"

// An accuracy tier bounds the max and RMS errors against the reference of A
// and B separately at every comparison checkpoint. A trajectory meets a tier
// only if all of these comparisons lie within its thresholds.
Accuracy_Tier :: enum {
	Relaxed,
	Standard,
	Strict,
}

ACCURACY_TIER_NAMES :: [Accuracy_Tier]string {
	.Relaxed  = "relaxed",
	.Standard = "standard",
	.Strict   = "strict",
}

ACCURACY_THRESHOLDS :: [Accuracy_Tier]Field_Error {
	.Relaxed = {max = 1e-2, rms = 1e-3},
	.Standard = {max = 1e-3, rms = 1e-4},
	.Strict = {max = 1e-4, rms = 1e-5},
}

// The reference budgets are at most a tenth of every threshold, so a result
// within 10% of a threshold may lie on either side of it within the reference
// uncertainty the policy accepts. Differences in FP32 arithmetic between GPUs
// and drivers add to this.
NEAR_THRESHOLD_BAND :: 0.1

// The production GPU integrator: FP32 forward Euler, one stage and one
// full-grid right-hand-side evaluation per step.
EULER_INTEGRATOR :: "gpu_f32_forward_euler"

// Candidate timesteps in multiples of 1 / s^2, searched in this order. The
// diffusion-only stability bound of the discretization is exactly 1.25 / s^2,
// which does not guarantee nonlinear stability; the first candidate is 95% of
// it. Error need not fall as the timestep falls, because FP32 rounding grows
// with the step count. Every multiple is a binary fraction and the spatial
// scales are powers of two, so every timestep is exact in FP32.
EULER_DT_MULTIPLES :: [?]f64{1.1875, 1.125, 1, 0.75, 0.5, 0.375, 0.25, 0.125, 0.0625, 0.03125, 0.015625}

// The application's timestep at s = 1, rds.MAX_DT, scaled as the workloads'
// development scales it: 0.5 / s^2.
PRODUCTION_CANDIDATE :: 4
#assert(EULER_DT_MULTIPLES[PRODUCTION_CANDIDATE] == 0.5)

// Schedules count time in integer ticks of 2^-32 time units. The checkpoints
// and every candidate timestep are whole numbers of ticks, so the arithmetic
// that divides each checkpoint interval into steps is exact.
TICKS_PER_UNIT :: 1 << 32

// Forward Euler integration from t = 0 through each comparison checkpoint in
// turn. Each checkpoint interval takes whole steps of the nominal timestep
// and, if those fall short, one final step shortened to reach the checkpoint
// exactly. Every step is therefore positive and no longer than the nominal
// timestep, and the steps reach the horizon exactly. Accuracy evaluation and
// timing must submit the same schedule.
Euler_Schedule :: struct {
	dt:        f32, // the nominal timestep
	intervals: [len(COMPARISON_CHECKPOINTS)]Euler_Interval,
	steps:     int, // integration steps to the horizon, including shortened ones
}

Euler_Interval :: struct {
	full_steps: int,
	final_dt:   f32, // 0 when the full steps reach the checkpoint
}

// Fails unless dt is a positive whole number of ticks within the horizon and
// every shortened step is exact in FP32. Both hold for the candidates.
euler_schedule_make :: proc(dt: f32) -> (schedule: Euler_Schedule) {
	if !(dt > 0 && dt <= COMPARISON_HORIZON) do fatal("Timestep %v is outside (0, %v]", dt, COMPARISON_HORIZON)
	dt_ticks := i64(f64(dt) * TICKS_PER_UNIT)
	if f64(dt_ticks) != f64(dt) * TICKS_PER_UNIT do fatal("Timestep %v is not a whole number of 2^-32 ticks", dt)

	schedule.dt = dt
	start_ticks: i64 = 0
	for t, c in COMPARISON_CHECKPOINTS {
		checkpoint_ticks := i64(t * TICKS_PER_UNIT)
		interval_ticks := checkpoint_ticks - start_ticks
		full_steps := interval_ticks / dt_ticks
		final_ticks := interval_ticks % dt_ticks

		final_dt := f32(f64(final_ticks) / TICKS_PER_UNIT)
		if f64(final_dt) * TICKS_PER_UNIT != f64(final_ticks) {
			fatal("Timestep %v needs a shortened step before t = %v that is inexact in FP32", dt, t)
		}

		schedule.intervals[c] = {int(full_steps), final_dt}
		schedule.steps += int(full_steps) + (1 if final_ticks > 0 else 0)
		start_ticks = checkpoint_ticks
	}
	return
}

// Submits the steps from the preceding checkpoint, or t = 0, to checkpoint c.
euler_integrate_interval :: proc(sim: ^rds_gpu.Reaction_Diffusion_Sim, schedule: Euler_Schedule, c: int) {
	interval := schedule.intervals[c]
	for _ in 0 ..< interval.full_steps {
		rds_gpu.sim_integrate(sim, schedule.dt)
	}
	if interval.final_dt > 0 do rds_gpu.sim_integrate(sim, interval.final_dt)
}

euler_mean_dt :: proc(schedule: Euler_Schedule) -> f64 {
	return COMPARISON_HORIZON / f64(schedule.steps)
}

// The nominal timestep of candidate i for the workload, exact in FP32.
euler_candidate_dt :: proc(workload: Workload, i: int) -> f32 {
	multiples := EULER_DT_MULTIPLES
	dt := multiples[i] / f64(workload.s * workload.s)
	if f64(f32(dt)) != dt do fatal("Candidate timestep %v is inexact in FP32", dt)
	return f32(dt)
}

// One workload's accuracy evaluation resources: its frozen initial state and
// FP64 reference, its GPU simulation, and checkpoint readback buffers. The
// evaluator owns all of them.
Accuracy_Evaluator :: struct {
	workload:      Workload,
	initial_state: Initial_State,
	reference:     Reference,
	sim:           rds_gpu.Reaction_Diffusion_Sim,
	A, B:          []f32,
	promoted:      Concentrations,
}

// Loads and validates the workload's cached initial state and reference, never
// generating either, and creates its GPU simulation. Fails with a diagnostic
// on a missing, stale or corrupt cache file or on an OpenGL failure.
accuracy_evaluator_create :: proc(workload: Workload) -> (evaluator: Accuracy_Evaluator) {
	name := workload_name(workload)
	evaluator.workload = workload

	problem: string
	evaluator.initial_state, problem = load_initial_state(workload)
	if problem != "" {
		fatal(
			"%s initial state %s: %s\nRun `just bench-prepare rds%s %s` to prepare it.",
			name,
			initial_state_path(workload),
			problem,
			"" if problem == "missing" else " --replace",
			name,
		)
	}
	evaluator.reference, problem = load_reference(workload, evaluator.initial_state.digest)
	if problem != "" {
		fatal(
			"%s reference %s: %s\nRun `just bench-reference rds%s %s` to generate it.",
			name,
			reference_path(workload),
			problem,
			"" if problem == "missing" else " --replace",
			name,
		)
	}

	evaluator.sim = workload_gpu_sim_create(workload)

	N := workload.width * workload.height
	evaluator.A = make([]f32, N)
	evaluator.B = make([]f32, N)
	evaluator.promoted = {make([]f64, N), make([]f64, N)}
	return
}

accuracy_evaluator_destroy :: proc(evaluator: ^Accuracy_Evaluator) {
	delete(evaluator.initial_state.A)
	delete(evaluator.initial_state.B)
	trajectory_delete(evaluator.reference.trajectory)
	rds_gpu.sim_destroy(&evaluator.sim)
	delete(evaluator.A)
	delete(evaluator.B)
	delete(evaluator.promoted.A)
	delete(evaluator.promoted.B)
	evaluator^ = {}
}

// A trajectory that produces a nonfinite concentration or metric is
// numerically invalid: evaluation stops at that checkpoint, after executing
// the steps that reach it, and errors holds only the preceding checkpoints. A
// finite but inaccurate trajectory is valid and reaches the horizon.
Euler_Evaluation :: struct {
	schedule:       Euler_Schedule, // planned
	executed_steps: int, // steps submitted before evaluation stopped; schedule.steps when valid
	compared:       int, // leading checkpoints compared; all of them when valid
	errors:         [len(COMPARISON_CHECKPOINTS)]Concentration_Error, // against the reference, at the compared checkpoints
	invalid:        string, // why the trajectory is numerically invalid, or empty
}

// Integrates the schedule of the nominal timestep from the frozen initial state
// at t = 0, and compares each checkpoint's concentrations, promoted exactly to
// FP64, with the reference's. Fails on an OpenGL failure.
evaluate_euler :: proc(evaluator: ^Accuracy_Evaluator, dt: f32) -> (evaluation: Euler_Evaluation) {
	name := workload_name(evaluator.workload)
	sim := &evaluator.sim
	evaluation.schedule = euler_schedule_make(dt)

	if !rds_gpu.sim_write_state(sim, evaluator.initial_state.A, evaluator.initial_state.B) {
		fatal("Could not upload the %s initial state", name)
	}

	for t, c in COMPARISON_CHECKPOINTS {
		euler_integrate_interval(sim, evaluation.schedule, c)
		interval := evaluation.schedule.intervals[c]
		evaluation.executed_steps += interval.full_steps + (1 if interval.final_dt > 0 else 0)

		if !rds_gpu.sim_read_state(sim, evaluator.A, evaluator.B) do fatal("Could not read the %s state at t = %v", name, t)
		for i in 0 ..< len(evaluator.A) {
			evaluator.promoted.A[i] = f64(evaluator.A[i])
			evaluator.promoted.B[i] = f64(evaluator.B[i])
		}

		problem: string
		evaluation.errors[c], problem = compare_concentrations(evaluator.reference.trajectory[c], evaluator.promoted)
		if problem != "" {
			evaluation.invalid = fmt.tprintf("t = %v, %s", t, problem)
			break
		}
		evaluation.compared += 1
	}

	if err := gl.GetError(); err != gl.NO_ERROR do fatal("OpenGL error %#x while evaluating %s", err, name)
	return
}

// The largest max and RMS errors of each field across the compared checkpoints.
worst_errors :: proc(evaluation: Euler_Evaluation) -> (worst: Concentration_Error) {
	for error, c in evaluation.errors {
		if c >= evaluation.compared do break
		worst.A = {max(worst.A.max, error.A.max), max(worst.A.rms, error.A.rms)}
		worst.B = {max(worst.B.max, error.B.max), max(worst.B.rms, error.B.rms)}
	}
	return
}

// Whether a valid trajectory's twelve comparisons, the max and RMS errors of A
// and B at each checkpoint, all lie within the tier's thresholds.
meets_tier :: proc(evaluation: Euler_Evaluation, tier: Accuracy_Tier) -> bool {
	if evaluation.invalid != "" do return false

	thresholds := ACCURACY_THRESHOLDS
	threshold := thresholds[tier]
	for error in evaluation.errors {
		for field in ([2]Field_Error{error.A, error.B}) {
			if !(field.max <= threshold.max && field.rms <= threshold.rms) do return false
		}
	}
	return true
}

// The largest ratio of an error to its threshold for the tier, over every
// checkpoint, field and metric, for reporting how close a valid trajectory
// lies to the tier's boundary.
threshold_ratio :: proc(evaluation: Euler_Evaluation, tier: Accuracy_Tier) -> f64 {
	thresholds := ACCURACY_THRESHOLDS
	threshold := thresholds[tier]
	worst := worst_errors(evaluation)
	return max(
		worst.A.max / threshold.max,
		worst.A.rms / threshold.rms,
		worst.B.max / threshold.max,
		worst.B.rms / threshold.rms,
	)
}

// The evaluation of each candidate timestep, nil where it has not been evaluated.
Euler_Candidates :: [len(EULER_DT_MULTIPLES)]Maybe(Euler_Evaluation)

// Evaluates candidates from the largest timestep down, reusing any earlier
// evaluations, and returns the first that meets the tier: the largest passing
// timestep among those tested, not an optimal timestep or a stability limit.
// Error need not fall monotonically with the timestep, so the search neither
// bisects nor skips candidates, and stops at the first that passes.
select_euler :: proc(
	evaluator: ^Accuracy_Evaluator,
	tier: Accuracy_Tier,
	candidates: ^Euler_Candidates,
) -> (
	selected: int,
	found: bool,
) {
	for i in 0 ..< len(EULER_DT_MULTIPLES) {
		if candidates[i] == nil do candidates[i] = evaluate_euler(evaluator, euler_candidate_dt(evaluator.workload, i))
		if meets_tier(candidates[i].?, tier) do return i, true
	}
	return -1, false
}

// Evaluates the selected workloads' production timestep and searches their
// Euler candidates for the requested tier. Arguments name workloads, all by
// default, and --tier relaxed, standard or strict, by default standard. Caches
// are validated and never generated.
evaluate_accuracy :: proc(args: []string) {
	tier := Accuracy_Tier.Standard
	workload_args := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--tier":
			i += 1
			found := false
			for name, candidate in ACCURACY_TIER_NAMES {
				if i < len(args) && args[i] == name do tier, found = candidate, true
			}
			if !found do fatal("--tier takes relaxed, standard or strict.")
		case "--replace":
			fatal("Accuracy evaluation never regenerates caches; use `just bench-prepare` or `just bench-reference`.")
		case:
			append(&workload_args, args[i])
		}
	}
	selected_workloads, _ := select_workloads(workload_args[:])

	window := graphics.context_create()
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	tier_names := ACCURACY_TIER_NAMES
	thresholds := ACCURACY_THRESHOLDS
	gl_vendor := string(gl.GetString(gl.VENDOR))
	gl_renderer := string(gl.GetString(gl.RENDERER))
	gl_version := string(gl.GetString(gl.VERSION))
	fmt.printfln("GPU:         %s; %s; %s", gl_vendor, gl_renderer, gl_version)
	fmt.printfln("Integrator:  %s, 1 stage and 1 RHS evaluation per step", EULER_INTEGRATOR)
	fmt.printfln(
		"Tier:        %s, max %v and RMS %v per field at t = %v",
		tier_names[tier],
		thresholds[tier].max,
		thresholds[tier].rms,
		COMPARISON_CHECKPOINTS,
	)
	fmt.println("Errors are worst over checkpoints. Ratio is the largest error / threshold for the tier;")
	fmt.printfln("results within %.0f%% of 1 are marked near the threshold.", 100 * NEAR_THRESHOLD_BAND)

	for workload, w in WORKLOADS {
		if !selected_workloads[w] do continue
		free_all(context.temp_allocator)

		name := workload_name(workload)
		start := time.tick_now()

		evaluator := accuracy_evaluator_create(workload)
		defer accuracy_evaluator_destroy(&evaluator)

		candidates: Euler_Candidates
		selected, found := select_euler(&evaluator, tier, &candidates)
		if candidates[PRODUCTION_CANDIDATE] == nil {
			candidates[PRODUCTION_CANDIDATE] = evaluate_euler(
				&evaluator,
				euler_candidate_dt(workload, PRODUCTION_CANDIDATE),
			)
		}

		reference := evaluator.reference
		reference_worst: f64
		for convergence in reference.convergence {
			reference_worst = max(reference_worst, convergence.A.max, convergence.B.max)
		}
		fmt.printfln("\n%s: evaluated in %.1f s", name, time.duration_seconds(time.tick_since(start)))
		fmt.printfln("  initial state  sha256 %s", evaluator.initial_state.digest)
		fmt.printfln(
			"  reference      sha256 %s, RK4 h = %v, max convergence difference %.1e",
			reference.digest,
			reference.timestep,
			reference_worst,
		)
		fmt.printfln(
			"  %-9s %-15s %7s %-11s  %-9s %-9s %-9s %-9s %6s  %s",
			"dt s^2",
			"dt",
			"steps",
			"mean dt",
			"A max",
			"A rms",
			"B max",
			"B rms",
			"ratio",
			"meets",
		)
		s2 := f64(workload.s * workload.s)
		for candidate, i in candidates {
			evaluation := candidate.? or_continue
			schedule := evaluation.schedule

			if evaluation.invalid != "" {
				fmt.printfln(
					"  %-9v %-15v  numerically invalid after %d of %d planned steps: %s%s",
					f64(schedule.dt) * s2,
					f64(schedule.dt),
					evaluation.executed_steps,
					schedule.steps,
					evaluation.invalid,
					" (production)" if i == PRODUCTION_CANDIDATE else "",
				)
				continue
			}

			strictest := "none"
			for t in Accuracy_Tier {
				if meets_tier(evaluation, t) do strictest = tier_names[t]
			}
			ratio := threshold_ratio(evaluation, tier)
			worst := worst_errors(evaluation)
			fmt.printfln(
				"  %-9v %-15v %7d %-11.6g  %.3e %.3e %.3e %.3e %6.3f  %s%s%s%s",
				f64(schedule.dt) * s2,
				f64(schedule.dt),
				schedule.steps,
				euler_mean_dt(schedule),
				worst.A.max,
				worst.A.rms,
				worst.B.max,
				worst.B.rms,
				ratio,
				strictest,
				", near threshold" if abs(ratio - 1) <= NEAR_THRESHOLD_BAND else "",
				" (production)" if i == PRODUCTION_CANDIDATE else "",
				" (selected)" if i == selected else "",
			)
		}

		report_checkpoints :: proc(label: string, evaluation: Euler_Evaluation) {
			schedule := evaluation.schedule
			if evaluation.invalid != "" {
				fmt.printfln(
					"  %s: dt = %v, numerically invalid after %d of %d planned steps: %s",
					label,
					f64(schedule.dt),
					evaluation.executed_steps,
					schedule.steps,
					evaluation.invalid,
				)
				return
			}
			fmt.printfln(
				"  %s: dt = %v, %d steps, mean dt %.6g",
				label,
				f64(schedule.dt),
				schedule.steps,
				euler_mean_dt(schedule),
			)
			for t, c in COMPARISON_CHECKPOINTS {
				error := evaluation.errors[c]
				fmt.printfln(
					"    t = %-2v  A max %.3e rms %.3e  B max %.3e rms %.3e",
					t,
					error.A.max,
					error.A.rms,
					error.B.max,
					error.B.rms,
				)
			}
		}
		report_checkpoints("production", candidates[PRODUCTION_CANDIDATE].?)
		if found {
			report_checkpoints(fmt.tprintf("selected for %s", tier_names[tier]), candidates[selected].?)
		} else {
			fmt.printfln("  No tested timestep meets the %s tier.", tier_names[tier])
		}
	}
}
