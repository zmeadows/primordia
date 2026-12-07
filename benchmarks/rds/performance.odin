package main

import cmn "primordia:common"
import "primordia:graphics"
import rds_gpu "primordia:rds/gpu"

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import sysinfo "core:sys/info"
import "core:time"

import gl "vendor:OpenGL"

// Every timed trajectory solves the accuracy evaluation's initial-value
// problem: it restores the frozen state at t = 0 on the GPU and submits the
// same Euler schedule to the comparison horizon, without checkpoint readbacks.
//
// A sample queues a fixed number of trajectories and synchronizes once.
// Synchronizing after every trajectory instead idled the GPU between short
// trajectories, and its clock management distorted them in both directions:
// the shader clock fell from about 2550 to 1600 MHz and wall-clock rates fell
// 2-6x at 256x256 and 1024x1024, while 4K s = 1 trajectories ran 4-6% faster
// than in continuous integration. Queued trajectories matched continuous
// integration per step to within 3%.
//
// Warmup runs samples, rescaling the trajectory count toward the sample target,
// until the warmup time has elapsed and the last sample was long enough to
// predict the final count, which stays fixed for sampling. A trajectory longer
// than the target is one sample. Sampling continues until the summed timed
// wall time reaches its target and there are at least the minimum samples.
Sampling_Policy :: struct {
	warmup_seconds:        f64, // elapsed, restorations included
	target_timed_seconds:  f64,
	target_sample_seconds: f64,
	min_samples:           int,
}

Performance_Mode :: enum {
	Quick,
	Recorded,
}

PERFORMANCE_MODE_NAMES :: [Performance_Mode]string {
	.Quick    = "quick",
	.Recorded = "recorded",
}

SAMPLING_POLICIES :: [Performance_Mode]Sampling_Policy {
	.Quick = {warmup_seconds = 0.5, target_timed_seconds = 2, target_sample_seconds = 0.1, min_samples = 3},
	.Recorded = {warmup_seconds = 2, target_timed_seconds = 10, target_sample_seconds = 0.1, min_samples = 5},
}

// The work of one complete fixed-horizon trajectory. Forward Euler accepts
// every step, takes one stage per step and evaluates the full-field right-hand
// side once per stage; adaptive and multistage integrators distinguish these
// counts and must count the work of rejected steps.
Integration_Counters :: struct {
	accepted_steps:  int,
	rejected_steps:  int,
	rhs_evaluations: int, // full-field evaluations, including those of rejected steps
	mean_stages:     f64, // per attempted step
	max_stages:      int,
}

// The counters of a trajectory that reached the horizon. Only the work of
// valid evaluations is known to complete: an invalid one stops early, and its
// evaluation records the steps executed before it stopped.
euler_counters :: proc(evaluation: Euler_Evaluation) -> Maybe(Integration_Counters) {
	if evaluation.invalid != "" do return nil
	steps := evaluation.schedule.steps
	return Integration_Counters {
		accepted_steps = steps,
		rejected_steps = 0,
		rhs_evaluations = steps,
		mean_stages = 1,
		max_stages = 1,
	}
}

// Timed durations are sums over samples (time_euler_sample defines their
// boundaries). The GPU interval exceeds the GPU integration duration by the
// non-integration GPU duration: the restorations and their barriers, and any
// gaps between them and the integrations. Elapsed seconds also include the
// completion of earlier work before each sample and query retrieval.
//
// Efficiencies are simulated time per second within each sample, summarized
// over samples. Wall-clock efficiency divides by wall time, which includes the
// benchmark-only restorations; GPU integration efficiency divides by the GPU
// integration duration, which excludes them. They answer different questions,
// and wall-clock efficiency carries a fixed cost per trajectory that weighs
// more on faster integrators.
Performance_Measurement :: struct {
	warmup_trajectories:           int,
	warmup_seconds:                f64,
	trajectories_per_sample:       int,
	samples:                       int,
	timed_wall_seconds:            f64,
	timed_gpu_interval_seconds:    f64,
	timed_gpu_integration_seconds: f64,
	sampling_seconds:              f64,
	wall_efficiency:               Summary,
	gpu_integration_efficiency:    Summary,
}

non_integration_gpu_fraction :: proc(measurement: Performance_Measurement) -> f64 {
	return 1 - measurement.timed_gpu_integration_seconds / measurement.timed_gpu_interval_seconds
}

// The nominal timestep is candidate's; the evaluation holds the planned
// schedule, the work executed and the errors at each compared checkpoint.
// Counters and measurement exist only for numerically valid trajectories,
// which reach the horizon.
Euler_Configuration :: struct {
	candidate:   int, // index into EULER_DT_MULTIPLES
	evaluation:  Euler_Evaluation, // owns a nonempty invalid description
	meets_tier:  bool,
	counters:    Maybe(Integration_Counters),
	measurement: Maybe(Performance_Measurement),
}

// The selected configuration is the largest tested timestep that meets the
// tier, so it is numerically valid. It is a copy of production, measured once,
// when they coincide.
Workload_Performance :: struct {
	workload:              Workload,
	initial_state_digest:  string, // owned
	reference_digest:      string, // owned
	reference_timestep:    f64,
	tier:                  Accuracy_Tier,
	mode:                  Performance_Mode,
	production:            Euler_Configuration,
	selected:              Maybe(Euler_Configuration), // nil when no tested timestep meets the tier
	accuracy_seconds:      f64,
	performance_seconds:   f64,
	production_gpu_bytes:  int, // the integrator's explicitly allocated state textures
	benchmark_reset_bytes: int, // the benchmark-only copy of the initial state
}

workload_performance_destroy :: proc(result: ^Workload_Performance) {
	delete(result.initial_state_digest)
	delete(result.reference_digest)
	delete(result.production.evaluation.invalid)
	result^ = {}
}

// Millions of logical cell updates per second at an efficiency in simulated
// time per second, given the updates per trajectory: accepted steps for MCUPS,
// full-field right-hand-side evaluations for RHS MCUPS.
mcups :: proc(workload: Workload, updates_per_trajectory: int, efficiency: f64) -> f64 {
	cells := f64(workload.width * workload.height)
	return cells * f64(updates_per_trajectory) / COMPARISON_HORIZON * efficiency / 1e6
}

// The most trajectories one sample queues, each between two timestamp queries.
MAX_QUEUED_TRAJECTORIES :: 4096
// Bounds calibration so one short early timing cannot request a huge sample.
MAX_SAMPLE_GROWTH :: 16.0

// Completes all earlier work, then times count trajectories submitted back to
// back, each restoring the frozen state into whichever texture is current and
// integrating the schedule. The wall-clock interval covers submitting the
// restorations and the schedules with their uniform updates, bindings and
// barriers, and waiting once for completion. Timestamps are recorded when all
// previous commands have completed (OpenGL 4.6 section 4.3): the GPU interval
// runs from before the first restoration to the end of the last integration,
// and each integration interval from the end of its restoration to the end of
// its last step. Both include any GPU idle time while waiting for submission,
// so they are not pure shader time.
//
// GL calls here fail only when preconditions are violated. As in the
// simulation, debug builds report such errors at the failing call through the
// binding's wrappers, which also clear them; release builds detect them after
// the sample, outside the timed interval.
time_euler_sample :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	reset_texture: u32,
	timestamps: []u32,
	schedule: Euler_Schedule,
	count: int,
) -> (
	wall_seconds, gpu_interval_seconds, gpu_integration_seconds: f64,
) {
	W, H := i32(sim.width_logical), i32(sim.height_logical)
	gl.Finish()

	start := time.tick_now()
	gl.QueryCounter(timestamps[0], gl.TIMESTAMP)
	for k in 0 ..< count {
		// Shader image stores are not synchronized with other GL operations
		// (section 7.13.2), and no barrier bit names CopyImageSubData; the
		// nearest, TEXTURE_UPDATE_BARRIER_BIT, covers CopyTex*. Order the copy
		// after every earlier shader access with all of them. Later texture
		// fetches see the copied texels without a barrier, as for any GL command
		// that writes a texture, and each step's barrier holds the next step's
		// image stores until this step's fetches complete. Every step writes
		// every logical cell of the other texture, so it needs no restoration.
		gl.MemoryBarrier(gl.ALL_BARRIER_BITS)
		current := rds_gpu.sim_current_texture(sim)
		gl.CopyImageSubData(reset_texture, gl.TEXTURE_2D, 0, 0, 0, 0, current, gl.TEXTURE_2D, 0, 0, 0, 0, W, H, 1)

		gl.QueryCounter(timestamps[1 + 2 * k], gl.TIMESTAMP)
		for c in 0 ..< len(COMPARISON_CHECKPOINTS) {
			euler_integrate_interval(sim, schedule, c)
		}
		gl.QueryCounter(timestamps[2 + 2 * k], gl.TIMESTAMP)
	}
	gl.Finish()
	wall := time.tick_since(start)

	// Every query is complete after Finish; QUERY_RESULT would otherwise wait.
	// Errors are checked after retrieval, which covers the sample and the
	// retrieval, before trusting the timestamps.
	first, last, integration_ns: u64
	gl.GetQueryObjectui64v(timestamps[0], gl.QUERY_RESULT, &first)
	last = first
	ordered := true
	for k in 0 ..< count {
		begin, end: u64
		gl.GetQueryObjectui64v(timestamps[1 + 2 * k], gl.QUERY_RESULT, &begin)
		gl.GetQueryObjectui64v(timestamps[2 + 2 * k], gl.QUERY_RESULT, &end)
		ordered &&= begin >= last && end > begin
		integration_ns += end - begin
		last = end
	}
	if err := gl.GetError(); err != gl.NO_ERROR do fatal("OpenGL error %#x while measuring performance", err)
	if !ordered do fatal("Invalid GPU timestamps: their sequence is not increasing")

	wall_seconds = time.duration_seconds(wall)
	gpu_interval_seconds = f64(last - first) * 1e-9
	gpu_integration_seconds = f64(integration_ns) * 1e-9
	if !(wall_seconds > 0) do fatal("Invalid wall-clock sample duration: %v s", wall_seconds)
	return
}

measure_euler :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	reset_texture: u32,
	timestamps: []u32,
	schedule: Euler_Schedule,
	policy: Sampling_Policy,
) -> (
	measurement: Performance_Measurement,
) {
	count := 1
	warmup_start := time.tick_now()
	for {
		wall_seconds, _, _ := time_euler_sample(sim, reset_texture, timestamps, schedule, count)
		measurement.warmup_trajectories += count
		calibrated := wall_seconds >= 0.5 * policy.target_sample_seconds || count == MAX_QUEUED_TRAJECTORIES
		warmed_up := time.duration_seconds(time.tick_since(warmup_start)) >= policy.warmup_seconds

		scale := min(policy.target_sample_seconds / wall_seconds, MAX_SAMPLE_GROWTH)
		count = clamp(int(math.round(f64(count) * scale)), 1, MAX_QUEUED_TRAJECTORIES)
		if calibrated && warmed_up do break
	}
	measurement.warmup_seconds = time.duration_seconds(time.tick_since(warmup_start))
	measurement.trajectories_per_sample = count

	wall_efficiency := make([dynamic]f64, 0, 128)
	defer delete(wall_efficiency)
	gpu_integration_efficiency := make([dynamic]f64, 0, 128)
	defer delete(gpu_integration_efficiency)

	// Ratios of each sample's work and time, not means of trajectory rates.
	simulated_time := f64(count) * COMPARISON_HORIZON
	sampling_start := time.tick_now()
	for measurement.timed_wall_seconds < policy.target_timed_seconds || len(wall_efficiency) < policy.min_samples {
		wall_seconds, gpu_interval_seconds, gpu_integration_seconds := time_euler_sample(
			sim,
			reset_texture,
			timestamps,
			schedule,
			count,
		)
		append(&wall_efficiency, simulated_time / wall_seconds)
		append(&gpu_integration_efficiency, simulated_time / gpu_integration_seconds)
		measurement.timed_wall_seconds += wall_seconds
		measurement.timed_gpu_interval_seconds += gpu_interval_seconds
		measurement.timed_gpu_integration_seconds += gpu_integration_seconds
	}
	measurement.sampling_seconds = time.duration_seconds(time.tick_since(sampling_start))
	measurement.samples = len(wall_efficiency)

	summarize :: proc(xs: []f64) -> Summary {
		median := cmn.median_in_place(xs)
		return {median, cmn.mad_in_place(xs, median)}
	}
	measurement.wall_efficiency = summarize(wall_efficiency[:])
	measurement.gpu_integration_efficiency = summarize(gpu_integration_efficiency[:])
	return
}

// Measures a numerically valid configuration. A configuration that meets no
// tier may be measured for diagnosis but is not an accuracy-constrained result.
measure_configuration :: proc(
	candidate: int,
	evaluation: Euler_Evaluation,
	tier: Accuracy_Tier,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	reset_texture: u32,
	timestamps: []u32,
	policy: Sampling_Policy,
) -> (
	configuration: Euler_Configuration,
) {
	configuration = {
		candidate  = candidate,
		evaluation = evaluation,
		meets_tier = meets_tier(evaluation, tier),
		counters   = euler_counters(evaluation),
	}
	if evaluation.invalid != "" {
		configuration.evaluation.invalid = strings.clone(evaluation.invalid)
	} else {
		configuration.measurement = measure_euler(sim, reset_texture, timestamps, evaluation.schedule, policy)
	}
	return
}

// Evaluates the production timestep and selects the largest tested timestep
// that meets the tier, as accuracy evaluation does, then measures each
// distinct numerically valid configuration. Caches are validated and never
// generated.
measure_workload :: proc(
	workload: Workload,
	tier: Accuracy_Tier,
	mode: Performance_Mode,
	timestamps: []u32,
) -> (
	result: Workload_Performance,
) {
	name := workload_name(workload)
	accuracy_start := time.tick_now()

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
	result.accuracy_seconds = time.duration_seconds(time.tick_since(accuracy_start))
	performance_start := time.tick_now()

	N := workload.width * workload.height
	result.workload = workload
	result.initial_state_digest = strings.clone(evaluator.initial_state.digest)
	result.reference_digest = strings.clone(evaluator.reference.digest)
	result.reference_timestep = evaluator.reference.timestep
	result.tier = tier
	result.mode = mode
	result.production_gpu_bytes = 2 * N * size_of([2]f32)
	result.benchmark_reset_bytes = N * size_of([2]f32)

	// The benchmark-only reset texture receives the frozen state once, through
	// the simulation's own upload and a GPU copy, and is never written again.
	// Both are GL commands, synchronized with each other without a barrier.
	sim := &evaluator.sim
	if !rds_gpu.sim_write_state(sim, evaluator.initial_state.A, evaluator.initial_state.B) {
		fatal("Could not upload the %s initial state", name)
	}
	// Allocation can fail at run time. As in the simulation, these calls bypass
	// the binding's debug wrappers, which would consume their errors first.
	reset_texture: u32
	gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &reset_texture)
	defer gl.DeleteTextures(1, &reset_texture)
	W, H := i32(workload.width), i32(workload.height)
	gl.impl_TextureStorage2D(reset_texture, 1, gl.RG32F, W, H)
	current := rds_gpu.sim_current_texture(sim)
	gl.impl_CopyImageSubData(current, gl.TEXTURE_2D, 0, 0, 0, 0, reset_texture, gl.TEXTURE_2D, 0, 0, 0, 0, W, H, 1)
	if err := gl.impl_GetError(); err != gl.NO_ERROR {
		fatal("OpenGL error %#x while preparing the %s reset texture", err, name)
	}

	policies := SAMPLING_POLICIES
	policy := policies[mode]
	result.production = measure_configuration(
		PRODUCTION_CANDIDATE,
		candidates[PRODUCTION_CANDIDATE].?,
		tier,
		sim,
		reset_texture,
		timestamps,
		policy,
	)
	if found && selected == PRODUCTION_CANDIDATE {
		result.selected = result.production
	} else if found {
		result.selected = measure_configuration(
			selected,
			candidates[selected].?,
			tier,
			sim,
			reset_texture,
			timestamps,
			policy,
		)
	}

	result.performance_seconds = time.duration_seconds(time.tick_since(performance_start))
	return
}

// The batch file of a recording and the Git commit it measures. `just
// bench-record` publishes the batch to history once the whole suite succeeds.
Recording :: struct {
	batch_path, git_commit, git_tag: string,
}

// A workload's distinct configurations, production first, and their history
// roles. One configuration takes both roles when the tuned timestep is production's.
distinct_configurations :: proc(
	result: Workload_Performance,
) -> (
	configurations: [2]Euler_Configuration,
	roles: [2]string,
	count: int,
) {
	selected, found := result.selected.?
	switch {
	case found && selected.candidate == PRODUCTION_CANDIDATE:
		return {result.production, {}}, {"production+tuned", ""}, 1
	case found:
		return {result.production, selected}, {"production", "tuned"}, 2
	case:
		return {result.production, {}}, {"production", ""}, 1
	}
}

// Measures the selected workloads' production Euler configuration and the
// largest tested timestep that meets the requested tier, and compares each
// with its most recent comparable record in history. Arguments name workloads,
// all by default, and --tier relaxed, standard or strict, by default standard.
// A recording measures every workload with recorded sampling, and writes the
// session's history rows to its batch file only after all of them succeed.
// Caches are validated and never generated.
measure_performance :: proc(args: []string, recording: Maybe(Recording)) {
	record, recorded := recording.?
	tier := Accuracy_Tier.Standard
	mode := Performance_Mode.Recorded if recorded else .Quick
	tier_names := ACCURACY_TIER_NAMES
	mode_names := PERFORMANCE_MODE_NAMES
	workload_args := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		switch {
		case args[i] == "--tier":
			i += 1
			found := false
			for name, candidate in tier_names {
				if i < len(args) && args[i] == name do tier, found = candidate, true
			}
			if !found do fatal("--tier takes relaxed, standard or strict.")
		case args[i] == "--replace":
			fatal(
				"Performance measurement never regenerates caches; use `just bench-prepare` or `just bench-reference`.",
			)
		case strings.has_prefix(args[i], "-"):
			fatal(
				"Unknown benchmark option %q. Odin compiler flags go in `just bench_flags='...' bench rds`.",
				args[i],
			)
		case recorded:
			fatal("Recording measures every workload; it takes only --tier.")
		case:
			append(&workload_args, args[i])
		}
	}
	selected_workloads, _ := select_workloads(workload_args[:])

	// The wrappers clear every GL error after reporting it, so the checks that
	// make a measurement trustworthy could not detect one.
	when gl.GL_DEBUG {
		if recorded do fatal("Refusing to record a build with the OpenGL debug wrappers; use `just bench-record rds`.")
	}

	// Fail on an incompatible history before measuring anything.
	history := read_history()

	window := graphics.context_create()
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	session := Session {
		gl_vendor   = string(gl.GetString(gl.VENDOR)),
		gl_renderer = string(gl.GetString(gl.RENDERER)),
		gl_version  = string(gl.GetString(gl.VERSION)),
		cpu         = strings.trim_space(sysinfo.cpu_name()),
		tier        = tier,
		mode        = mode,
	}
	session.utc, _ = time.time_to_rfc3339(time.now())
	defer delete(session.utc)
	if recorded {
		session.git_commit, session.git_tag = record.git_commit, record.git_tag
	}
	session.build = fmt.aprintf(
		"o:%v microarch:%s bounds_check:%t type_assert:%t assert:%t debug:%t gl_debug:%t",
		ODIN_OPTIMIZATION_MODE,
		ODIN_MICROARCH_STRING,
		!ODIN_NO_BOUNDS_CHECK,
		!ODIN_NO_TYPE_ASSERT,
		!ODIN_DISABLE_ASSERT,
		ODIN_DEBUG,
		gl.GL_DEBUG,
	)
	defer delete(session.build)

	for software in ([?]string{"llvmpipe", "softpipe", "swrast", "software"}) {
		if strings.contains(strings.to_lower(session.gl_renderer, context.temp_allocator), software) {
			fatal("Refusing to measure a software renderer: %s", session.gl_renderer)
		}
	}

	counter_bits: i32
	gl.impl_GetQueryiv(gl.TIMESTAMP, gl.QUERY_COUNTER_BITS, &counter_bits)
	if counter_bits == 0 do fatal("The OpenGL implementation has no TIMESTAMP timer")
	timestamps := make([]u32, 1 + 2 * MAX_QUEUED_TRAJECTORIES)
	defer delete(timestamps)
	gl.impl_CreateQueries(gl.TIMESTAMP, i32(len(timestamps)), raw_data(timestamps))
	defer gl.DeleteQueries(i32(len(timestamps)), raw_data(timestamps))
	if err := gl.impl_GetError(); err != gl.NO_ERROR do fatal("OpenGL error %#x while creating timestamp queries", err)

	thresholds := ACCURACY_THRESHOLDS
	policies := SAMPLING_POLICIES
	policy := policies[mode]
	fmt.printfln("GPU:         %s; %s; %s", session.gl_vendor, session.gl_renderer, session.gl_version)
	fmt.printfln("Host:        %s; Odin %s:%s; %s", session.cpu, ODIN_VERSION, ODIN_VERSION_HASH, session.build)
	when gl.GL_DEBUG {
		fmt.println("DIAGNOSTIC:  the OpenGL debug wrappers report and clear GL errors at each call, adding CPU")
		fmt.println("             work; results are not comparable with records and cannot be recorded.")
	}
	fmt.printfln("Protocol:    %d", PROTOCOL_VERSION)
	fmt.printfln("Integrator:  %s; every step accepted, 1 stage and 1 RHS evaluation per step", EULER_INTEGRATOR)
	fmt.printfln(
		"Tier:        %s, max %v and RMS %v per field at t = %v",
		tier_names[tier],
		thresholds[tier].max,
		thresholds[tier].rms,
		COMPARISON_CHECKPOINTS,
	)
	fmt.printfln(
		"Sampling:    %s; %g s warmup, samples of about %g s queued trajectories, at least %g s and %d samples",
		mode_names[mode],
		policy.warmup_seconds,
		policy.target_sample_seconds,
		policy.target_timed_seconds,
		policy.min_samples,
	)
	if recorded {
		fmt.printfln(
			"Recording:   commit %s%s%s",
			record.git_commit,
			" tag " if record.git_tag != "" else "",
			record.git_tag,
		)
	}
	fmt.printfln(
		"Each trajectory restores the frozen state on the GPU and integrates it to t = %v.",
		COMPARISON_HORIZON,
	)
	fmt.printfln("Errors are the worst max and RMS of each field over the checkpoints t = %v;", COMPARISON_CHECKPOINTS)
	fmt.println("ratio is the largest error / threshold. `just bench-accuracy rds` reports each checkpoint.")
	fmt.println("Rates are simulated time per second, median ± MAD over samples of queued trajectories:")
	fmt.println("  sim time/wall s  wall-clock time of each sample, including the benchmark-only GPU state")
	fmt.println("                   restorations and one synchronization")
	fmt.println("  sim time/GPU s   GPU integration duration from timestamps, excluding the restorations;")
	fmt.println("                   it may include GPU idle time during submission, not only shader time")
	fmt.println("  non-int GPU      share of the samples' GPU interval outside the integration intervals")
	fmt.println("MCUPS use the same two time bases. For Euler, RHS MCUPS equals MCUPS and every step has one stage.")
	fmt.printfln("History changes compare medians with the most recent comparable record in %s.", HISTORY_PATH)

	results := make([dynamic]Workload_Performance)
	defer {
		for &result in results do workload_performance_destroy(&result)
		delete(results)
	}
	comparisons := make([dynamic][2]Maybe(History_Comparison))
	defer delete(comparisons)

	// A recording serializes rows as they are measured, the header first.
	batch: strings.Builder
	defer strings.builder_destroy(&batch)
	if recorded do write_history_record(&batch, slice.enumerated_array(&HISTORY_COLUMNS))
	rows := 0

	for workload, w in WORKLOADS {
		if !selected_workloads[w] do continue
		free_all(context.temp_allocator)

		result := measure_workload(workload, tier, mode, timestamps)
		append(&results, result)

		configurations, roles, count := distinct_configurations(result)
		workload_comparisons: [2]Maybe(History_Comparison)
		for i in 0 ..< count {
			row := history_row(session, result, configurations[i], roles[i])
			if recorded {
				write_history_record(&batch, slice.enumerated_array(&row))
				rows += 1
			}
			if configurations[i].measurement != nil {
				workload_comparisons[i] = compare_with_history(history, row)
			}
		}
		append(&comparisons, workload_comparisons)
		report_workload_performance(result, workload_comparisons)
	}

	fmt.printfln(
		"\nSummary: sim time/wall s, median, and change from the latest comparable record; %s tier",
		tier_names[tier],
	)
	fmt.printfln("  %-17s %-32s %-32s %s", "workload", "production (dt s^2)", "tuned (dt s^2)", "speedup")
	for result, r in results {
		format_rate :: proc(configuration: Euler_Configuration, comparison: Maybe(History_Comparison)) -> string {
			multiples := EULER_DT_MULTIPLES
			measurement, measured := configuration.measurement.?
			if !measured do return fmt.tprintf("invalid (%v)", multiples[configuration.candidate])
			change := ""
			if comparison, compared := comparison.?; compared {
				change = fmt.tprintf(" %+.2f%%", 100 * comparison.wall_change)
			}
			return fmt.tprintf(
				"%.2f (%v)%s%s",
				measurement.wall_efficiency.median,
				multiples[configuration.candidate],
				"" if configuration.meets_tier else " fails",
				change,
			)
		}
		_, _, count := distinct_configurations(result)
		tuned, speedup := "none meets tier", "-"
		if selected, found := result.selected.?; found {
			tuned = format_rate(selected, comparisons[r][count - 1])
			production, measured := result.production.measurement.?
			if result.production.meets_tier && measured {
				ratio := selected.measurement.?.wall_efficiency.median / production.wall_efficiency.median
				speedup = fmt.tprintf("%.2fx", ratio)
			}
		}
		fmt.printfln(
			"  %-17s %-32s %-32s %s",
			workload_name(result.workload),
			format_rate(result.production, comparisons[r][0]),
			tuned,
			speedup,
		)
	}
	when gl.GL_DEBUG {
		fmt.println("DIAGNOSTIC build with the OpenGL debug wrappers: not a supported performance measurement.")
	}

	if recorded {
		if err := os.write_entire_file(record.batch_path, strings.to_string(batch)); err != nil {
			fatal("Could not write the benchmark batch to %s: %v", record.batch_path, err)
		}
		fmt.printfln("\nMeasured %d history rows for publication.", rows)
	}
}

report_workload_performance :: proc(result: Workload_Performance, comparisons: [2]Maybe(History_Comparison)) {
	tier_names := ACCURACY_TIER_NAMES
	multiples := EULER_DT_MULTIPLES
	workload := result.workload
	MiB :: 1 << 20

	fmt.printfln(
		"\n%s: accuracy evaluated in %.1f s, performance measured in %.1f s",
		workload_name(workload),
		result.accuracy_seconds,
		result.performance_seconds,
	)
	fmt.printfln("  initial state  sha256 %s", result.initial_state_digest)
	fmt.printfln("  reference      sha256 %s, RK4 h = %v", result.reference_digest, result.reference_timestep)
	fmt.printfln(
		"  GPU memory     production %.6g MiB (two RG32F state textures), benchmark-only reset %.6g MiB",
		f64(result.production_gpu_bytes) / MiB,
		f64(result.benchmark_reset_bytes) / MiB,
	)

	all_configurations, roles, count := distinct_configurations(result)
	configurations := all_configurations[:count]

	fmt.printfln(
		"  %-18s %-7s %6s %-9s  %-9s %-9s %-9s %-9s %6s  %s",
		"configuration",
		"dt s^2",
		"steps",
		"mean dt",
		"worst A max",
		"A rms",
		"B max",
		"B rms",
		"ratio",
		"accuracy",
	)
	for configuration, i in configurations {
		evaluation := configuration.evaluation
		schedule := evaluation.schedule
		counters, completed := configuration.counters.?
		if !completed {
			fmt.printfln(
				"  %-18s %-7v numerically invalid after %d of %d planned steps, not measured: %s",
				roles[i],
				multiples[configuration.candidate],
				evaluation.executed_steps,
				schedule.steps,
				evaluation.invalid,
			)
			continue
		}
		worst := worst_errors(evaluation)
		fmt.printfln(
			"  %-18s %-7v %6d %-9.4g  %.3e   %.3e %.3e %.3e %6.3f  %s %s",
			roles[i],
			multiples[configuration.candidate],
			counters.accepted_steps,
			euler_mean_dt(schedule),
			worst.A.max,
			worst.A.rms,
			worst.B.max,
			worst.B.rms,
			threshold_ratio(evaluation, result.tier),
			"meets" if configuration.meets_tier else "FAILS",
			tier_names[result.tier],
		)
	}
	if result.selected == nil {
		fmt.printfln(
			"  No tested timestep meets the %s tier; no tuned configuration is measured.",
			tier_names[result.tier],
		)
	}

	fmt.printfln(
		"  %-18s %-32s %-32s %11s %11s %11s  %-11s %7s %8s",
		"",
		"sim time/wall s",
		"sim time/GPU s",
		"MCUPS/wall",
		"MCUPS/GPU",
		"non-int GPU",
		"samples",
		"timed s",
		"elapsed s",
	)
	for configuration, i in configurations {
		measurement := configuration.measurement.? or_continue
		format_summary :: proc(s: Summary) -> string {
			return fmt.tprintf("%11.2f ± %9.2f (%5.2f%%)", s.median, s.mad, 100 * s.mad / s.median)
		}
		steps := configuration.counters.?.accepted_steps
		fmt.printfln(
			"  %-18s %-32s %-32s %11.0f %11.0f %10.2f%%  %-11s %7.2f %8.2f%s",
			roles[i],
			format_summary(measurement.wall_efficiency),
			format_summary(measurement.gpu_integration_efficiency),
			mcups(workload, steps, measurement.wall_efficiency.median),
			mcups(workload, steps, measurement.gpu_integration_efficiency.median),
			100 * non_integration_gpu_fraction(measurement),
			fmt.tprintf("%d x %d", measurement.samples, measurement.trajectories_per_sample),
			measurement.timed_wall_seconds,
			measurement.sampling_seconds,
			"" if configuration.meets_tier else "  (fails the tier: diagnostic only)",
		)
	}

	if count == 2 {
		production, production_measured := configurations[0].measurement.?
		tuned := configurations[1].measurement.?
		if production_measured && configurations[0].meets_tier {
			fmt.printfln(
				"  speedup            tuned / production: sim time/wall s %.3fx, sim time/GPU s %.3fx",
				tuned.wall_efficiency.median / production.wall_efficiency.median,
				tuned.gpu_integration_efficiency.median / production.gpu_integration_efficiency.median,
			)
		} else {
			fmt.printfln("  speedup            none: production does not meet the %s tier", tier_names[result.tier])
		}
	}

	for configuration, i in configurations {
		if configuration.measurement == nil do continue
		comparison, compared := comparisons[i].?
		if !compared {
			fmt.printfln("  history            %s: no comparable record", roles[i])
			continue
		}
		fmt.printfln(
			"  history            %s: sim time/wall s %+.2f%%, sim time/GPU s %+.2f%% from %s at %s",
			roles[i],
			100 * comparison.wall_change,
			100 * comparison.gpu_integration_change,
			comparison.git_commit[:min(len(comparison.git_commit), 12)],
			comparison.session_utc[:min(len(comparison.session_utc), 19)],
		)
	}
}
