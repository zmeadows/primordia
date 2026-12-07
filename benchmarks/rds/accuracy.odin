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

// The production FP32 GPU integrators. Forward Euler is the default and the
// only one history records: its columns cannot identify a fixed RKC2 degree
// or an adaptive tolerance profile.
Integrator :: enum {
	Euler,
	RKC2_Fixed,
	RKC2_Adaptive,
}

// Command-line names.
INTEGRATOR_OPTIONS :: [Integrator]string {
	.Euler         = "euler",
	.RKC2_Fixed    = "rkc2-fixed",
	.RKC2_Adaptive = "rkc2-adaptive",
}

// Names in reports and history.
INTEGRATOR_NAMES :: [Integrator]string {
	.Euler         = "gpu_f32_forward_euler",
	.RKC2_Fixed    = "gpu_f32_rkc2_fixed",
	.RKC2_Adaptive = "gpu_f32_rkc2_adaptive",
}

// Each integrator runs on a simulation created with only the resources it
// needs, so that its reported GPU memory is its own.
INTEGRATOR_CAPABILITIES :: [Integrator]rds_gpu.RKC2_Capability {
	.Euler         = .None,
	.RKC2_Fixed    = .Fixed,
	.RKC2_Adaptive = .Adaptive,
}

INTEGRATOR_SELECTION_RULES :: [Integrator]string {
	.Euler         = "the largest candidate timestep that meets the tier",
	.RKC2_Fixed    = "the candidate (h, m) that meets the tier with the fewest scheduled dispatches",
	.RKC2_Adaptive = "the loosest tolerance profile that meets the tier",
}

// Parses the value of an --integrator option at args[i^], advancing i: one
// integrator, or all of them.
parse_integrators :: proc(args: []string, i: ^int) -> bit_set[Integrator] {
	i^ += 1
	if i^ < len(args) {
		if args[i^] == "all" do return {.Euler, .RKC2_Fixed, .RKC2_Adaptive}
		for name, integrator in INTEGRATOR_OPTIONS {
			if args[i^] == name do return {integrator}
		}
	}
	fatal("--integrator takes euler, rkc2-fixed, rkc2-adaptive or all.")
}

// Candidate Euler timesteps in multiples of 1 / s^2, searched in this order.
// The diffusion-only stability bound of the discretization is exactly
// 1.25 / s^2, which does not guarantee nonlinear stability; the first
// candidate is 95% of it. Error need not fall as the timestep falls, because
// FP32 rounding grows with the step count. Every multiple is a binary fraction
// and the spatial scales are powers of two, so every timestep is exact in FP32.
EULER_DT_MULTIPLES :: [?]f64{1.1875, 1.125, 1, 0.75, 0.5, 0.375, 0.25, 0.125, 0.0625, 0.03125, 0.015625}

// Fixed RKC2 candidates by spatial scale: a nominal timestep h and a degree m
// that the shortened checkpoint steps keep, repacking the coefficients for
// their shorter interval. Each timestep is a whole number of schedule ticks.
//
// Each m is the smallest degree with h (rho_D + g) <= 0.9 L_m, the adaptive
// controller's real-axis rule, where rho_D = 1.6 s^2 is the largest decay rate
// of diffusion on these even grids, g = 0.456 the largest Frobenius norm of
// the reaction Jacobian on the frozen states, and L_m the degree's real
// stability length. Candidates beyond the adaptive controller's limits are
// qualified only by their measured trajectories: (1, 2) at s = 1, the
// diffusion-only degree, spans 1.03 L_2; h >= 5.75 exceeds the provisional
// reaction limit h omega <= 1, with omega = 0.238 on the frozen states; and
// (6.5, 64) at s = 16 spans 0.996 L_64. They extend the Phase 1B-2 schedules
// in .agents/rkc2_research.md.
//
// Every candidate of the workload's scale is evaluated. The one that meets the
// tier with the fewest scheduled dispatches, m + 1 per step, is selected, the
// first in this order on ties. Dispatch count screens candidates; it does not
// measure their cost.
RKC2_Fixed_Candidate :: struct {
	s:                      int,
	h:                      f32,
	stages:                 int,
	beyond_adaptive_limits: bool,
}

RKC2_FIXED_CANDIDATES :: [?]RKC2_Fixed_Candidate {
	{s = 1, h = 1, stages = 2, beyond_adaptive_limits = true},
	{s = 1, h = 1, stages = 3},
	{s = 1, h = 2, stages = 3},
	{s = 1, h = 4, stages = 4},
	{s = 1, h = 6, stages = 5, beyond_adaptive_limits = true},
	{s = 4, h = 1, stages = 7},
	{s = 4, h = 2, stages = 10},
	{s = 4, h = 4, stages = 14},
	{s = 4, h = 6, stages = 17, beyond_adaptive_limits = true},
	{s = 8, h = 1, stages = 14},
	{s = 8, h = 2, stages = 19},
	{s = 8, h = 4, stages = 27},
	{s = 8, h = 6, stages = 33, beyond_adaptive_limits = true},
	{s = 16, h = 1, stages = 27},
	{s = 16, h = 2, stages = 38},
	{s = 16, h = 4, stages = 53},
	{s = 16, h = 5.75, stages = 64, beyond_adaptive_limits = true},
	{s = 16, h = 6.5, stages = 64, beyond_adaptive_limits = true},
}

// Adaptive RKC2 tolerance profiles, shared by both fields, searched in this
// order; the first that meets the tier is selected. They are local controller
// tolerances, not global error bounds. On the frozen states the reaction and
// degree limits and the checkpoints often bind before the error test, so
// neither error nor work need be monotonic in the tolerance
// (.agents/rkc2_research.md, Phase 1C).
RKC2_Profile :: struct {
	name:       string,
	tolerances: rds_gpu.RKC2_Tolerances,
}

RKC2_PROFILES :: [?]RKC2_Profile {
	{"loose", {atol = {1e-3, 1e-3}, rtol = 1e-2}},
	{"middle", {atol = {1e-4, 1e-4}, rtol = 1e-3}},
	{"tight", {atol = {1e-5, 1e-5}, rtol = 1e-4}},
}

// Schedules count time in integer ticks of 2^-32 time units. The checkpoints
// and every candidate timestep are whole numbers of ticks, so the arithmetic
// that divides each checkpoint interval into steps is exact.
TICKS_PER_UNIT :: 1 << 32

// Euler or fixed RKC2 integration from t = 0 through each comparison
// checkpoint in turn. Each checkpoint interval takes whole steps of the
// nominal timestep and, if those fall short, one final step shortened to
// reach the checkpoint exactly. Every step is therefore positive and no longer
// than the nominal timestep, and the steps reach the horizon exactly.
Step_Schedule :: struct {
	dt:        f32, // the nominal timestep
	intervals: [len(COMPARISON_CHECKPOINTS)]Step_Interval,
	steps:     int, // integration steps to the horizon, including shortened ones
}

Step_Interval :: struct {
	full_steps: int,
	final_dt:   f32, // 0 when the full steps reach the checkpoint
}

// Fails unless dt is a positive whole number of ticks within the horizon and
// every shortened step is exact in FP32. Both hold for the candidates.
step_schedule_make :: proc(dt: f32) -> (schedule: Step_Schedule) {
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

// One candidate numerical configuration of an integrator.
Configuration :: struct {
	integrator:             Integrator,
	schedule:               Step_Schedule, // Euler and fixed RKC2
	stages:                 int, // fixed RKC2, for every step
	beyond_adaptive_limits: bool, // fixed RKC2
	profile:                int, // adaptive RKC2, an index of RKC2_PROFILES
}

// The integrator's candidates for the workload in search order, in the
// temporary allocator.
candidate_configurations :: proc(workload: Workload, integrator: Integrator) -> []Configuration {
	candidates := make([dynamic]Configuration, context.temp_allocator)
	switch integrator {
	case .Euler:
		for multiple in EULER_DT_MULTIPLES {
			dt := multiple / f64(workload.s * workload.s)
			if f64(f32(dt)) != dt do fatal("Candidate timestep %v is inexact in FP32", dt)
			append(&candidates, Configuration{integrator = .Euler, schedule = step_schedule_make(f32(dt))})
		}
	case .RKC2_Fixed:
		for candidate in RKC2_FIXED_CANDIDATES {
			if candidate.s != workload.s do continue
			append(
				&candidates,
				Configuration {
					integrator = .RKC2_Fixed,
					schedule = step_schedule_make(candidate.h),
					stages = candidate.stages,
					beyond_adaptive_limits = candidate.beyond_adaptive_limits,
				},
			)
		}
	case .RKC2_Adaptive:
		for _, profile in RKC2_PROFILES {
			append(&candidates, Configuration{integrator = .RKC2_Adaptive, profile = profile})
		}
	}
	options := INTEGRATOR_OPTIONS
	if len(candidates) == 0 do fatal("No %s candidates for %s", options[integrator], workload_name(workload))
	return candidates[:]
}

// A short description of the configuration, in the temporary allocator.
configuration_label :: proc(configuration: Configuration, workload: Workload) -> string {
	switch configuration.integrator {
	case .Euler:
		return fmt.tprintf("dt %v/s^2", f64(configuration.schedule.dt) * f64(workload.s * workload.s))
	case .RKC2_Fixed:
		marker := "*" if configuration.beyond_adaptive_limits else ""
		return fmt.tprintf("h %v, m %d%s", configuration.schedule.dt, configuration.stages, marker)
	case .RKC2_Adaptive:
		profiles := RKC2_PROFILES
		profile := profiles[configuration.profile]
		return fmt.tprintf("%s %.0e/%.0e", profile.name, profile.tolerances.atol[0], profile.tolerances.rtol)
	}
	unreachable()
}

// Sums the work of consecutive integration calls.
add_work :: proc(total: ^rds_gpu.RKC2_Work, work: rds_gpu.RKC2_Work) {
	total.accepted_steps += work.accepted_steps
	total.rejected_attempts += work.rejected_attempts
	total.total_stages += work.total_stages
	total.max_stages = max(total.max_stages, work.max_stages)
	total.base_rhs_evaluations += work.base_rhs_evaluations
	total.endpoint_rhs_evaluations += work.endpoint_rhs_evaluations
	total.stage_rhs_differences += work.stage_rhs_differences
	total.startup_rhs_differences += work.startup_rhs_differences
	total.dispatches += work.dispatches
	total.scalar_waits += work.scalar_waits
}

// A full RHS evaluation and a direct RHS difference are each one equivalent.
rhs_equivalents :: proc(work: rds_gpu.RKC2_Work) -> int {
	full := work.base_rhs_evaluations + work.endpoint_rhs_evaluations
	differences := work.stage_rhs_differences + work.startup_rhs_differences
	return full + differences
}

attempted_steps :: proc(work: rds_gpu.RKC2_Work) -> int {
	return work.accepted_steps + work.rejected_attempts
}

// Advances a trajectory from the preceding checkpoint, or t = 0, to checkpoint
// c: time holds the trajectory's accepted time and work its work, and both are
// updated. Returns why the integrator stopped short of the checkpoint, or an
// empty string. Accuracy evaluation and timing make the same calls. Fails on
// an OpenGL failure.
//
// Work counts follow rds_gpu.RKC2_Work. An Euler step is one stage, one full
// RHS evaluation and one dispatch. A fixed RKC2 step of degree m evaluates the
// full RHS together with stage 1, then m - 1 direct RHS differences, and
// reconstructs the candidate: m RHS equivalents and m + 1 dispatches.
integrate_interval :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	configuration: Configuration,
	c: int,
	time: ^f64,
	work: ^rds_gpu.RKC2_Work,
) -> (
	failure: string,
) {
	checkpoints := COMPARISON_CHECKPOINTS
	interval := configuration.schedule.intervals[c]
	steps := interval.full_steps + (1 if interval.final_dt > 0 else 0)

	switch configuration.integrator {
	case .Euler:
		for _ in 0 ..< interval.full_steps {
			rds_gpu.sim_integrate_euler(sim, configuration.schedule.dt)
		}
		if interval.final_dt > 0 do rds_gpu.sim_integrate_euler(sim, interval.final_dt)
		add_work(
			work,
			{
				accepted_steps = steps,
				total_stages = steps,
				max_stages = 1,
				base_rhs_evaluations = steps,
				dispatches = steps,
			},
		)
		time^ = checkpoints[c]

	case .RKC2_Fixed:
		m := configuration.stages
		for step in 0 ..< steps {
			dt := configuration.schedule.dt if step < interval.full_steps else interval.final_dt
			status := rds_gpu.sim_integrate_rkc2_fixed(sim, f64(dt), m)
			if status == .GL_Error do fatal("OpenGL error in a fixed RKC2 step at t = %v", time^)
			if status != .Submitted do return fmt.tprintf("%v in a step from t = %v", status, time^)
			add_work(
				work,
				{
					accepted_steps = 1,
					total_stages = m,
					max_stages = m,
					base_rhs_evaluations = 1,
					stage_rhs_differences = m - 1,
					dispatches = m + 1,
				},
			)
			// Sums of whole ticks within the horizon are exact.
			time^ += f64(dt)
		}

	case .RKC2_Adaptive:
		profiles := RKC2_PROFILES
		tolerances := profiles[configuration.profile].tolerances
		advance := rds_gpu.sim_integrate_rkc2_adaptive(sim, time^, checkpoints[c], tolerances)
		add_work(work, advance.work)
		time^ = advance.time
		if advance.status == .GL_Error do fatal("OpenGL error in adaptive RKC2 at t = %v", advance.time)
		if advance.status != .Reached_Boundary do return fmt.tprintf("%v at t = %v", advance.status, advance.time)
	}
	return ""
}

// One workload's accuracy evaluation resources: its frozen initial state and
// FP64 reference, and checkpoint readback buffers. The evaluator owns all of
// them; each integrator's simulation belongs to the caller.
Accuracy_Evaluator :: struct {
	workload:      Workload,
	initial_state: Initial_State,
	reference:     Reference,
	A, B:          []f32,
	promoted:      Concentrations,
}

// Loads and validates the workload's cached initial state and reference, never
// generating either. Fails with a diagnostic on a missing, stale or corrupt
// cache file.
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
	delete(evaluator.A)
	delete(evaluator.B)
	delete(evaluator.promoted.A)
	delete(evaluator.promoted.B)
	evaluator^ = {}
}

// A trajectory that stops short of a checkpoint, or produces a nonfinite
// concentration or metric, is numerically invalid: evaluation stops at that
// checkpoint, after the integration that reaches or fails to reach it, and
// errors holds only the preceding checkpoints. A finite but inaccurate
// trajectory is valid and reaches the horizon.
Evaluation :: struct {
	configuration: Configuration,
	time:          f64, // the accepted simulated time reached, the horizon when valid
	work:          rds_gpu.RKC2_Work, // of the integration executed, the whole trajectory when valid
	compared:      int, // leading checkpoints compared; all of them when valid
	errors:        [len(COMPARISON_CHECKPOINTS)]Concentration_Error, // against the reference, at the compared checkpoints
	invalid:       string, // why the trajectory is numerically invalid, or empty
}

// Integrates the configuration from the frozen initial state at t = 0, and
// compares each checkpoint's concentrations, promoted exactly to FP64, with
// the reference's. The simulation must have the integrator's capability.
// Fails on an OpenGL failure.
evaluate :: proc(
	evaluator: ^Accuracy_Evaluator,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	configuration: Configuration,
) -> (
	evaluation: Evaluation,
) {
	name := workload_name(evaluator.workload)
	evaluation.configuration = configuration

	// The upload also discards any adaptive RHS cache, reaction bounds and
	// timestep proposal of an earlier trajectory.
	if !rds_gpu.sim_write_state(sim, evaluator.initial_state.A, evaluator.initial_state.B) {
		fatal("Could not upload the %s initial state", name)
	}

	for t, c in COMPARISON_CHECKPOINTS {
		if failure := integrate_interval(sim, configuration, c, &evaluation.time, &evaluation.work); failure != "" {
			evaluation.invalid = failure
			break
		}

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
worst_errors :: proc(evaluation: Evaluation) -> (worst: Concentration_Error) {
	for error, c in evaluation.errors {
		if c >= evaluation.compared do break
		worst.A = {max(worst.A.max, error.A.max), max(worst.A.rms, error.A.rms)}
		worst.B = {max(worst.B.max, error.B.max), max(worst.B.rms, error.B.rms)}
	}
	return
}

// Whether a valid trajectory's twelve comparisons, the max and RMS errors of A
// and B at each checkpoint, all lie within the tier's thresholds.
meets_tier :: proc(evaluation: Evaluation, tier: Accuracy_Tier) -> bool {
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
threshold_ratio :: proc(evaluation: Evaluation, tier: Accuracy_Tier) -> f64 {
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

// Evaluates the integrator's candidates for the workload in order and selects
// one that meets the tier (INTEGRATOR_SELECTION_RULES); the simulation must
// have the integrator's capability. Euler and adaptive RKC2 select the first
// passing candidate: the largest passing timestep among those tested, not an
// optimal timestep or a stability limit, or the loosest passing profile.
// Error need not fall monotonically with the timestep or tolerance, so these
// searches neither bisect nor skip candidates; they stop at the selection.
// Fixed RKC2 evaluates every candidate. Returns the evaluations, in the
// temporary allocator, and the index of the selected one, or -1.
select_configuration :: proc(
	evaluator: ^Accuracy_Evaluator,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	integrator: Integrator,
	tier: Accuracy_Tier,
) -> (
	evaluations: []Evaluation,
	selected: int,
) {
	candidates := candidate_configurations(evaluator.workload, integrator)
	evaluated := make([dynamic]Evaluation, 0, len(candidates), context.temp_allocator)
	selected = -1
	for candidate in candidates {
		evaluation := evaluate(evaluator, sim, candidate)
		append(&evaluated, evaluation)
		if !meets_tier(evaluation, tier) do continue

		if integrator != .RKC2_Fixed {
			selected = len(evaluated) - 1
			break
		}
		if selected < 0 || evaluation.work.dispatches < evaluated[selected].work.dispatches {
			selected = len(evaluated) - 1
		}
	}
	return evaluated[:], selected
}

// Searches the selected workloads' candidates of each selected integrator for
// the requested tier and reports each evaluated candidate and the selection's
// checkpoints and work. Arguments name workloads, all by default; --tier
// relaxed, standard or strict, by default standard; and --integrator euler,
// rkc2-fixed, rkc2-adaptive or all, which may repeat, by default euler. Caches
// are validated and never generated.
evaluate_accuracy :: proc(args: []string) {
	tier := Accuracy_Tier.Standard
	integrators: bit_set[Integrator]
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
		case "--integrator":
			integrators += parse_integrators(args, &i)
		case "--replace":
			fatal("Accuracy evaluation never regenerates caches; use `just bench-prepare` or `just bench-reference`.")
		case:
			append(&workload_args, args[i])
		}
	}
	if integrators == {} do integrators = {.Euler}
	selected_workloads, _ := select_workloads(workload_args[:])

	window := graphics.context_create()
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	tier_names := ACCURACY_TIER_NAMES
	thresholds := ACCURACY_THRESHOLDS
	integrator_names := INTEGRATOR_NAMES
	rules := INTEGRATOR_SELECTION_RULES
	capabilities := INTEGRATOR_CAPABILITIES
	gl_vendor := string(gl.GetString(gl.VENDOR))
	gl_renderer := string(gl.GetString(gl.RENDERER))
	gl_version := string(gl.GetString(gl.VERSION))
	fmt.printfln("GPU:         %s; %s; %s", gl_vendor, gl_renderer, gl_version)
	for integrator in integrators {
		fmt.printfln("Integrator:  %s, selecting %s", integrator_names[integrator], rules[integrator])
	}
	fmt.printfln(
		"Tier:        %s, max %v and RMS %v per field at t = %v",
		tier_names[tier],
		thresholds[tier].max,
		thresholds[tier].rms,
		COMPARISON_CHECKPOINTS,
	)
	fmt.println("Errors are worst over checkpoints. Ratio is the largest error / threshold for the tier;")
	fmt.printfln("results within %.0f%% of 1 are marked near the threshold.", 100 * NEAR_THRESHOLD_BAND)
	fmt.println("Work describes one trajectory: accepted steps, rejected attempts, RHS equivalents (full RHS")
	fmt.println("evaluations and direct RHS differences), compute dispatches and blocking scalar waits.")
	if .RKC2_Fixed in integrators {
		fmt.println("Fixed RKC2 candidates marked * exceed the adaptive controller's stability limits.")
	}

	for workload, w in WORKLOADS {
		if !selected_workloads[w] do continue
		free_all(context.temp_allocator)

		name := workload_name(workload)
		start := time.tick_now()
		evaluator := accuracy_evaluator_create(workload)
		defer accuracy_evaluator_destroy(&evaluator)

		reference := evaluator.reference
		reference_worst: f64
		for convergence in reference.convergence {
			reference_worst = max(reference_worst, convergence.A.max, convergence.B.max)
		}
		fmt.printfln("\n%s: caches loaded in %.1f s", name, time.duration_seconds(time.tick_since(start)))
		fmt.printfln("  initial state  sha256 %s", evaluator.initial_state.digest)
		fmt.printfln(
			"  reference      sha256 %s, RK4 h = %v, max convergence difference %.1e",
			reference.digest,
			reference.timestep,
			reference_worst,
		)

		for integrator in integrators {
			start = time.tick_now()
			sim := workload_gpu_sim_create(workload, capabilities[integrator])
			defer rds_gpu.sim_destroy(&sim)
			evaluations, selected := select_configuration(&evaluator, &sim, integrator, tier)

			fmt.printfln(
				"  %s: evaluated in %.1f s",
				integrator_names[integrator],
				time.duration_seconds(time.tick_since(start)),
			)
			fmt.printfln(
				"    %-20s %6s %4s %6s %6s %5s %-11s  %-9s %-9s %-9s %-9s %6s  %s",
				"configuration",
				"steps",
				"rej",
				"RHS",
				"disp",
				"waits",
				"mean dt",
				"A max",
				"A rms",
				"B max",
				"B rms",
				"ratio",
				"meets",
			)
			for evaluation, i in evaluations {
				label := configuration_label(evaluation.configuration, workload)
				work := evaluation.work
				if evaluation.invalid != "" {
					fmt.printfln(
						"    %-20s numerically invalid after %d accepted steps, %d rejected, at t = %v: %s",
						label,
						work.accepted_steps,
						work.rejected_attempts,
						evaluation.time,
						evaluation.invalid,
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
					"    %-20s %6d %4d %6d %6d %5d %-11.6g  %.3e %.3e %.3e %.3e %6.3f  %s%s%s",
					label,
					work.accepted_steps,
					work.rejected_attempts,
					rhs_equivalents(work),
					work.dispatches,
					work.scalar_waits,
					evaluation.time / f64(work.accepted_steps),
					worst.A.max,
					worst.A.rms,
					worst.B.max,
					worst.B.rms,
					ratio,
					strictest,
					", near threshold" if abs(ratio - 1) <= NEAR_THRESHOLD_BAND else "",
					" (selected)" if i == selected else "",
				)
			}

			if selected < 0 {
				fmt.printfln("    No tested configuration meets the %s tier.", tier_names[tier])
				continue
			}
			evaluation := evaluations[selected]
			work := evaluation.work
			fmt.printfln(
				"    selected for %s: %s; %d attempted steps, stages %d total, %.3g mean, %d max;",
				tier_names[tier],
				configuration_label(evaluation.configuration, workload),
				attempted_steps(work),
				work.total_stages,
				f64(work.total_stages) / f64(attempted_steps(work)),
				work.max_stages,
			)
			fmt.printfln(
				"      RHS %d base + %d endpoint + %d stage differences + %d startup differences = %d",
				work.base_rhs_evaluations,
				work.endpoint_rhs_evaluations,
				work.stage_rhs_differences,
				work.startup_rhs_differences,
				rhs_equivalents(work),
			)
			for t, c in COMPARISON_CHECKPOINTS {
				error := evaluation.errors[c]
				fmt.printfln(
					"      t = %-2v  A max %.3e rms %.3e  B max %.3e rms %.3e",
					t,
					error.A.max,
					error.A.rms,
					error.B.max,
					error.B.rms,
				)
			}
		}
	}
}
