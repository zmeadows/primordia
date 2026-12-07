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
// problem: it restores the frozen state at t = 0 on the GPU and makes the same
// integration calls to the comparison horizon, through the same checkpoint
// boundaries, without checkpoint readbacks.
//
// A sample queues a fixed number of trajectories and synchronizes once.
// Synchronizing after every trajectory instead idled the GPU between short
// trajectories, and its clock management distorted them in both directions:
// the shader clock fell from about 2550 to 1600 MHz and wall-clock rates fell
// 2-6x at 256x256 and 1024x1024, while 4K s = 1 trajectories ran 4-6% faster
// than in continuous integration. Queued trajectories matched continuous
// integration per step to within 3%. Euler and fixed RKC2 submit without
// waiting. Adaptive RKC2 waits for its controller's decision records during
// each trajectory, which is part of its cost, so it cannot queue ahead.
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

// Timed durations are sums over samples (time_sample defines their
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

// An integrator's selected configuration for a workload and its measurement.
// The selection is numerically valid, so its trajectory reaches the horizon
// and its work describes the complete trajectory, which every timed
// trajectory repeats exactly.
Workload_Performance :: struct {
	workload:              Workload,
	integrator:            Integrator,
	initial_state_digest:  string, // owned
	reference_digest:      string, // owned
	reference_timestep:    f64,
	tier:                  Accuracy_Tier,
	evaluation:            Evaluation, // invalid is empty, so it owns nothing
	measurement:           Performance_Measurement,
	accuracy_seconds:      f64,
	performance_seconds:   f64,
	production_gpu_bytes:  int, // the integrator's explicitly allocated textures and buffers
	benchmark_reset_bytes: int, // the benchmark-only copy of the initial state
}

workload_performance_destroy :: proc(result: ^Workload_Performance) {
	delete(result.initial_state_digest)
	delete(result.reference_digest)
	result^ = {}
}

// Millions of logical cell updates per second at an efficiency in simulated
// time per second, given the updates per trajectory: accepted steps for MCUPS,
// RHS equivalents for RHS MCUPS.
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
// integrating the selected configuration's trajectory. The wall-clock interval
// covers submitting the restorations and the integrations with their uniform
// updates, bindings and barriers, any waits for adaptive decisions, and
// waiting once for completion. Timestamps are recorded when all previous
// commands have completed (OpenGL 4.6 section 4.3): the GPU interval runs from
// before the first restoration to the end of the last integration, and each
// integration interval from the end of its restoration to the end of its last
// step. Both include any GPU idle time while waiting for submission or a host
// decision, so they are not pure shader time.
//
// Every trajectory must reach the horizon with the evaluation's exact work;
// otherwise it is not a measurement of the qualified configuration and the
// benchmark fails. GL calls here fail only when preconditions are violated.
// As in the simulation, debug builds report such errors at the failing call
// through the binding's wrappers, which also clear them; release builds detect
// them after the sample, outside the timed interval. The RKC2 integrators
// check their own submissions.
time_sample :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	reset_texture: u32,
	timestamps: []u32,
	evaluation: Evaluation,
	count: int,
) -> (
	wall_seconds, gpu_interval_seconds, gpu_integration_seconds: f64,
) {
	W, H := i32(sim.width_logical), i32(sim.height_logical)
	configuration := evaluation.configuration
	mismatches := 0
	gl.Finish()

	start := time.tick_now()
	gl.QueryCounter(timestamps[0], gl.TIMESTAMP)
	for k in 0 ..< count {
		// Shader image stores are not synchronized with other GL operations
		// (section 7.13.2), and no barrier bit names CopyImageSubData; the
		// nearest, TEXTURE_UPDATE_BARRIER_BIT, covers CopyTex*. Order the copy
		// after every earlier shader access with all of them. Later texture
		// fetches see the copied texels without a barrier, as for any GL command
		// that writes a texture, and each integrator pass's barrier holds later
		// image stores until its fetches complete. Integration writes every
		// logical cell of the textures it rotates through, so only the current
		// texture needs restoring. The adaptive RHS cache, reaction bounds and
		// proposal describe the replaced state, so discard them too.
		gl.MemoryBarrier(gl.ALL_BARRIER_BITS)
		current := rds_gpu.sim_current_texture(sim)
		gl.CopyImageSubData(reset_texture, gl.TEXTURE_2D, 0, 0, 0, 0, current, gl.TEXTURE_2D, 0, 0, 0, 0, W, H, 1)
		rds_gpu.sim_invalidate_rkc2_after_state_replacement(sim)

		gl.QueryCounter(timestamps[1 + 2 * k], gl.TIMESTAMP)
		clock: f64 = 0
		work: rds_gpu.RKC2_Work
		for c in 0 ..< len(COMPARISON_CHECKPOINTS) {
			if failure := integrate_interval(sim, configuration, c, &clock, &work); failure != "" {
				fatal("A timed trajectory failed after its accuracy evaluation succeeded: %s", failure)
			}
		}
		gl.QueryCounter(timestamps[2 + 2 * k], gl.TIMESTAMP)
		if work != evaluation.work || clock != evaluation.time do mismatches += 1
	}
	gl.Finish()
	wall := time.tick_since(start)

	if mismatches > 0 {
		fatal("%d of %d timed trajectories did different work from the accuracy evaluation", mismatches, count)
	}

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

measure :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	reset_texture: u32,
	timestamps: []u32,
	evaluation: Evaluation,
	policy: Sampling_Policy,
) -> (
	measurement: Performance_Measurement,
) {
	count := 1
	warmup_start := time.tick_now()
	for {
		wall_seconds, _, _ := time_sample(sim, reset_texture, timestamps, evaluation, count)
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

	// Ratios of each sample's work and time, not means of trajectory rates. Every
	// trajectory advances the accepted time of the evaluation, the horizon.
	simulated_time := f64(count) * evaluation.time
	sampling_start := time.tick_now()
	for measurement.timed_wall_seconds < policy.target_timed_seconds || len(wall_efficiency) < policy.min_samples {
		wall_seconds, gpu_interval_seconds, gpu_integration_seconds := time_sample(
			sim,
			reset_texture,
			timestamps,
			evaluation,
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

// Selects the integrator's configuration for the workload, as accuracy
// evaluation does, on a simulation created for that integrator, and measures
// it. Returns false, before allocating anything for measurement, when no
// tested configuration meets the tier.
measure_workload :: proc(
	evaluator: ^Accuracy_Evaluator,
	integrator: Integrator,
	tier: Accuracy_Tier,
	mode: Performance_Mode,
	timestamps: []u32,
) -> (
	result: Workload_Performance,
	found: bool,
) {
	workload := evaluator.workload
	name := workload_name(workload)
	accuracy_start := time.tick_now()

	capabilities := INTEGRATOR_CAPABILITIES
	sim := workload_gpu_sim_create(workload, capabilities[integrator])
	defer rds_gpu.sim_destroy(&sim)

	evaluations, selected := select_configuration(evaluator, &sim, integrator, tier)
	if selected < 0 do return {}, false
	result.accuracy_seconds = time.duration_seconds(time.tick_since(accuracy_start))
	performance_start := time.tick_now()

	N := workload.width * workload.height
	result.workload = workload
	result.integrator = integrator
	result.initial_state_digest = strings.clone(evaluator.initial_state.digest)
	result.reference_digest = strings.clone(evaluator.reference.digest)
	result.reference_timestep = evaluator.reference.timestep
	result.tier = tier
	result.evaluation = evaluations[selected]
	result.production_gpu_bytes = rds_gpu.sim_storage_bytes(&sim)
	result.benchmark_reset_bytes = N * size_of([2]f32)

	// The benchmark-only reset texture receives the frozen state once, through
	// the simulation's own upload and a GPU copy, and is never written again.
	// Both are GL commands, synchronized with each other without a barrier.
	if !rds_gpu.sim_write_state(&sim, evaluator.initial_state.A, evaluator.initial_state.B) {
		fatal("Could not upload the %s initial state", name)
	}
	// Allocation can fail at run time. As in the simulation, these calls bypass
	// the binding's debug wrappers, which would consume their errors first.
	reset_texture: u32
	gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &reset_texture)
	defer gl.DeleteTextures(1, &reset_texture)
	W, H := i32(workload.width), i32(workload.height)
	gl.impl_TextureStorage2D(reset_texture, 1, gl.RG32F, W, H)
	current := rds_gpu.sim_current_texture(&sim)
	gl.impl_CopyImageSubData(current, gl.TEXTURE_2D, 0, 0, 0, 0, reset_texture, gl.TEXTURE_2D, 0, 0, 0, 0, W, H, 1)
	if err := gl.impl_GetError(); err != gl.NO_ERROR {
		fatal("OpenGL error %#x while preparing the %s reset texture", err, name)
	}

	policies := SAMPLING_POLICIES
	result.measurement = measure(&sim, reset_texture, timestamps, result.evaluation, policies[mode])

	result.performance_seconds = time.duration_seconds(time.tick_since(performance_start))
	return result, true
}

// The batch file of a recording and the Git commit it measures. `just
// bench-record` publishes the batch to history once the whole suite succeeds.
Recording :: struct {
	batch_path, git_commit, git_tag: string,
}

// Measures each selected integrator's configuration that meets the requested
// tier at each selected workload, and compares Euler with its most recent
// comparable record in history. Arguments name workloads, all by default;
// --tier relaxed, standard or strict, by default standard; and --integrator
// euler, rkc2-fixed, rkc2-adaptive or all, which may repeat, by default euler.
// A workload where no tested configuration meets the tier is reported and not
// measured, and the run then fails after the others. A recording measures
// Euler alone at every workload with recorded sampling and fails at the first
// such workload; it writes the session's history rows to its batch file only
// after all of them succeed. Caches are validated and never generated.
measure_performance :: proc(args: []string, recording: Maybe(Recording)) {
	record, recorded := recording.?
	tier := Accuracy_Tier.Standard
	integrators: bit_set[Integrator]
	mode := Performance_Mode.Recorded if recorded else .Quick
	tier_names := ACCURACY_TIER_NAMES
	mode_names := PERFORMANCE_MODE_NAMES
	integrator_names := INTEGRATOR_NAMES
	integrator_options := INTEGRATOR_OPTIONS
	rules := INTEGRATOR_SELECTION_RULES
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
		case args[i] == "--integrator":
			integrators += parse_integrators(args, &i)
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
	if integrators == {} do integrators = {.Euler}
	selected_workloads, _ := select_workloads(workload_args[:])

	// The history schema identifies a configuration by one timestep, which
	// cannot describe a fixed RKC2 degree or an adaptive tolerance profile.
	if recorded && integrators != {.Euler} {
		fatal("History records only Euler; measure RKC2 with `just bench rds --integrator ...`.")
	}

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
	for integrator in integrators {
		fmt.printfln("Integrator:  %s, measuring %s", integrator_names[integrator], rules[integrator])
	}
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
	fmt.println(
		"ratio is the largest error / threshold. `just bench-accuracy rds` reports the search and checkpoints.",
	)
	fmt.println("Work describes one trajectory: accepted and rejected steps, stages per attempted step, RHS")
	fmt.println("equivalents (full RHS evaluations and direct RHS differences), compute dispatches and blocking")
	fmt.println("scalar waits. Euler steps have one stage and one RHS evaluation.")
	fmt.println("Rates are simulated time per second, median ± MAD over samples of queued trajectories:")
	fmt.println("  sim time/wall s  wall-clock time of each sample, including the benchmark-only GPU state")
	fmt.println("                   restorations and one synchronization")
	fmt.println("  sim time/GPU s   GPU integration duration from timestamps, excluding the restorations;")
	fmt.println("                   it may include GPU idle time during submission or adaptive decisions,")
	fmt.println("                   not only shader time")
	fmt.println("  non-int GPU      share of the samples' GPU interval outside the integration intervals")
	fmt.println("MCUPS count accepted steps and RHS MCUPS RHS equivalents, on the same two time bases.")
	fmt.printfln("Euler compares medians with the most recent comparable record in %s.", HISTORY_PATH)

	results := make([dynamic]Workload_Performance)
	defer {
		for &result in results do workload_performance_destroy(&result)
		delete(results)
	}
	comparisons := make([dynamic]Maybe(History_Comparison))
	defer delete(comparisons)
	Unqualified :: struct {
		workload:   Workload,
		integrator: Integrator,
	}
	unqualified := make([dynamic]Unqualified)
	defer delete(unqualified)

	// A recording serializes rows as they are measured, the header first.
	batch: strings.Builder
	defer strings.builder_destroy(&batch)
	if recorded do write_history_record(&batch, slice.enumerated_array(&HISTORY_COLUMNS))

	for workload, w in WORKLOADS {
		if !selected_workloads[w] do continue
		free_all(context.temp_allocator)
		name := workload_name(workload)

		evaluator := accuracy_evaluator_create(workload)
		defer accuracy_evaluator_destroy(&evaluator)

		for integrator in integrators {
			result, found := measure_workload(&evaluator, integrator, tier, mode, timestamps)
			if !found {
				if recorded {
					fatal(
						"%s: no tested timestep meets the %s tier, so the suite cannot be recorded.",
						name,
						tier_names[tier],
					)
				}
				fmt.printfln(
					"\n%s, %s: no tested configuration meets the %s tier; nothing was measured.\n  `just bench-accuracy rds %s --tier %s --integrator %s` reports the candidates.",
					name,
					integrator_names[integrator],
					tier_names[tier],
					name,
					tier_names[tier],
					integrator_options[integrator],
				)
				append(&unqualified, Unqualified{workload, integrator})
				continue
			}

			comparison: Maybe(History_Comparison)
			if integrator == .Euler {
				row := history_row(session, result)
				if recorded do write_history_record(&batch, slice.enumerated_array(&row))
				comparison = compare_with_history(history, row)
			}
			append(&results, result)
			append(&comparisons, comparison)
			report_workload_performance(result, comparison)
		}
	}

	// Speedups divide by Euler's rate at the same workload in this session.
	fmt.printfln(
		"\nSummary: medians, changes from the latest comparable record and speedups over Euler; %s tier",
		tier_names[tier],
	)
	fmt.printfln(
		"  %-14s %-14s %-20s %-21s %-21s %s",
		"workload",
		"integrator",
		"configuration",
		"sim time/wall s",
		"sim time/GPU s",
		"vs Euler wall, GPU",
	)
	for result, r in results {
		wall_change, gpu_change, speedup: string
		if comparison, compared := comparisons[r].?; compared {
			wall_change = fmt.tprintf(" %+.2f%%", 100 * comparison.wall_change)
			gpu_change = fmt.tprintf(" %+.2f%%", 100 * comparison.gpu_integration_change)
		}
		for euler in results {
			if euler.integrator != .Euler || euler.workload != result.workload || result.integrator == .Euler do continue
			speedup = fmt.tprintf(
				"%.2fx, %.2fx",
				result.measurement.wall_efficiency.median / euler.measurement.wall_efficiency.median,
				result.measurement.gpu_integration_efficiency.median /
				euler.measurement.gpu_integration_efficiency.median,
			)
		}
		fmt.printfln(
			"  %-14s %-14s %-20s %-21s %-21s %s",
			workload_name(result.workload),
			integrator_options[result.integrator],
			configuration_label(result.evaluation.configuration, result.workload),
			fmt.tprintf("%.2f%s", result.measurement.wall_efficiency.median, wall_change),
			fmt.tprintf("%.2f%s", result.measurement.gpu_integration_efficiency.median, gpu_change),
			speedup,
		)
	}
	for missing in unqualified {
		fmt.printfln(
			"  %-14s %-14s none meets the tier",
			workload_name(missing.workload),
			integrator_options[missing.integrator],
		)
	}
	when gl.GL_DEBUG {
		fmt.println("DIAGNOSTIC build with the OpenGL debug wrappers: not a supported performance measurement.")
	}

	if recorded {
		if err := os.write_entire_file(record.batch_path, strings.to_string(batch)); err != nil {
			fatal("Could not write the benchmark batch to %s: %v", record.batch_path, err)
		}
		fmt.printfln("\nMeasured %d history rows for publication.", len(results))
	}
	if len(unqualified) > 0 {
		fatal(
			"\nNo tested configuration meets the %s tier for %d of %d measurements.",
			tier_names[tier],
			len(unqualified),
			len(unqualified) + len(results),
		)
	}
}

report_workload_performance :: proc(result: Workload_Performance, comparison: Maybe(History_Comparison)) {
	tier_names := ACCURACY_TIER_NAMES
	integrator_names := INTEGRATOR_NAMES
	workload := result.workload
	evaluation := result.evaluation
	work := evaluation.work
	measurement := result.measurement
	MiB :: 1 << 20

	fmt.printfln(
		"\n%s, %s: accuracy evaluated in %.1f s, performance measured in %.1f s",
		workload_name(workload),
		integrator_names[result.integrator],
		result.accuracy_seconds,
		result.performance_seconds,
	)
	fmt.printfln("  initial state  sha256 %s", result.initial_state_digest)
	fmt.printfln("  reference      sha256 %s, RK4 h = %v", result.reference_digest, result.reference_timestep)
	fmt.printfln(
		"  GPU memory     production %.6g MiB (explicit textures and buffers), benchmark-only reset %.6g MiB",
		f64(result.production_gpu_bytes) / MiB,
		f64(result.benchmark_reset_bytes) / MiB,
	)

	worst := worst_errors(evaluation)
	fmt.printfln(
		"  %-20s %-11s  %-9s  %-9s %-9s %-9s %6s",
		"configuration",
		"mean dt",
		"worst A max",
		"A rms",
		"B max",
		"B rms",
		"ratio",
	)
	fmt.printfln(
		"  %-20s %-11.6g  %.3e   %.3e %.3e %.3e %6.3f  meets %s",
		configuration_label(evaluation.configuration, workload),
		evaluation.time / f64(work.accepted_steps),
		worst.A.max,
		worst.A.rms,
		worst.B.max,
		worst.B.rms,
		threshold_ratio(evaluation, result.tier),
		tier_names[result.tier],
	)
	fmt.printfln(
		"  work           %d accepted, %d rejected; stages %d, %.3g mean, %d max; RHS %d (%d base, %d endpoint, %d stage, %d startup); %d dispatches, %d waits",
		work.accepted_steps,
		work.rejected_attempts,
		work.total_stages,
		f64(work.total_stages) / f64(attempted_steps(work)),
		work.max_stages,
		rhs_equivalents(work),
		work.base_rhs_evaluations,
		work.endpoint_rhs_evaluations,
		work.stage_rhs_differences,
		work.startup_rhs_differences,
		work.dispatches,
		work.scalar_waits,
	)

	format_summary :: proc(s: Summary) -> string {
		return fmt.tprintf("%11.2f ± %9.2f (%5.2f%%)", s.median, s.mad, 100 * s.mad / s.median)
	}
	fmt.printfln(
		"  %-32s %-32s %11s %11s %11s %11s  %-11s %7s %8s",
		"sim time/wall s",
		"sim time/GPU s",
		"MCUPS/wall",
		"MCUPS/GPU",
		"RHS MCUPS/GPU",
		"non-int GPU",
		"samples",
		"timed s",
		"elapsed s",
	)
	fmt.printfln(
		"  %-32s %-32s %11.0f %11.0f %13.0f %10.2f%%  %-11s %7.2f %8.2f",
		format_summary(measurement.wall_efficiency),
		format_summary(measurement.gpu_integration_efficiency),
		mcups(workload, work.accepted_steps, measurement.wall_efficiency.median),
		mcups(workload, work.accepted_steps, measurement.gpu_integration_efficiency.median),
		mcups(workload, rhs_equivalents(work), measurement.gpu_integration_efficiency.median),
		100 * non_integration_gpu_fraction(measurement),
		fmt.tprintf("%d x %d", measurement.samples, measurement.trajectories_per_sample),
		measurement.timed_wall_seconds,
		measurement.sampling_seconds,
	)

	if result.integrator != .Euler {
		fmt.println("  history        not recorded for this integrator")
		return
	}
	comparison, compared := comparison.?
	if !compared {
		fmt.println("  history        no comparable record")
		return
	}
	fmt.printfln(
		"  history        sim time/wall s %+.2f%%, sim time/GPU s %+.2f%% from %s at %s",
		100 * comparison.wall_change,
		100 * comparison.gpu_integration_change,
		comparison.git_commit[:min(len(comparison.git_commit), 12)],
		comparison.session_utc[:min(len(comparison.session_utc), 19)],
	)
}
