package main

import "core:encoding/csv"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"

HISTORY_PATH :: "benchmarks/history/rds_gpu_history.csv"

// The measurement session shared by every row it produces. A session measures
// one tier with one sampling mode in one build on one machine.
Session :: struct {
	utc:                                string,
	git_commit, git_tag:                string, // empty outside recording
	gl_vendor, gl_renderer, gl_version: string,
	cpu:                                string,
	build:                              string,
	tier:                               Accuracy_Tier,
	mode:                               Performance_Mode,
}

// One history row per distinct evaluated configuration of a workload, production
// and tuned, in the order measured; a configuration in both roles is one row.
// Empty fields are unavailable, never zero: a numerically invalid evaluation
// has no mean timestep, errors, counters or measurements, only its executed
// steps. Floating-point fields hold the
// shortest decimal that reads back as the exact FP64 value, or the exact value
// of an FP32 parameter promoted to FP64, so equal fields mean equal values.
//
// Errors are each field's worst max and RMS over the checkpoints, which decide
// the tier as all twelve checkpoint errors do; `just bench-accuracy rds`
// reports each checkpoint, and evaluations are deterministic on one GPU and
// driver. Counters describe one trajectory to the horizon. Durations are in
// seconds and efficiencies in simulated time per second (performance.odin).
// MCUPS follow from an efficiency, the cell count and the step or RHS counts.
Column :: enum {
	// Session and provenance. Publication reads the first two unquoted.
	Session_UTC,
	Git_Commit,
	Git_Tag,
	Protocol_Version,
	GL_Vendor,
	GL_Renderer,
	GL_Version,
	CPU,
	Odin_Version,
	Odin_Revision,
	Build,
	// The numerical workload and its reference.
	Workload,
	Width,
	Height,
	Spatial_Scale,
	D_A,
	D_B,
	Diffusion_Ratio,
	Feed_Rate,
	Kill_Rate,
	Model,
	Initial_State_SHA256,
	Reference_SHA256,
	Reference_Integrator,
	Reference_Timestep,
	Reference_Policy_Version,
	Comparison_Horizon,
	Comparison_Checkpoints,
	// The integrator configuration and its accuracy.
	Integrator,
	Role,
	Tier,
	Tier_Max_Error,
	Tier_RMS_Error,
	Dt,
	Mean_Dt,
	Numerically_Valid,
	Meets_Tier,
	A_Max_Error,
	A_RMS_Error,
	B_Max_Error,
	B_RMS_Error,
	// Integration counters.
	Executed_Steps,
	Accepted_Steps,
	Rejected_Steps,
	RHS_Evaluations,
	RHS_Evaluations_Per_Time,
	Mean_Stages,
	Max_Stages,
	// Performance and memory.
	Wall_Efficiency_Median,
	Wall_Efficiency_MAD,
	GPU_Integration_Efficiency_Median,
	GPU_Integration_Efficiency_MAD,
	Non_Integration_GPU_Fraction,
	Sampling_Mode,
	Target_Warmup_Seconds,
	Target_Timed_Seconds,
	Target_Sample_Seconds,
	Min_Samples,
	Warmup_Trajectories,
	Warmup_Seconds,
	Trajectories_Per_Sample,
	Samples,
	Timed_Wall_Seconds,
	Timed_GPU_Interval_Seconds,
	Timed_GPU_Integration_Seconds,
	Sampling_Seconds,
	Production_GPU_Bytes,
	Benchmark_Reset_Bytes,
}

HISTORY_COLUMNS := [Column]string {
	.Session_UTC                       = "session_utc",
	.Git_Commit                        = "git_commit",
	.Git_Tag                           = "git_tag",
	.Protocol_Version                  = "protocol_version",
	.GL_Vendor                         = "gl_vendor",
	.GL_Renderer                       = "gl_renderer",
	.GL_Version                        = "gl_version",
	.CPU                               = "cpu",
	.Odin_Version                      = "odin_version",
	.Odin_Revision                     = "odin_revision",
	.Build                             = "build",
	.Workload                          = "workload",
	.Width                             = "width",
	.Height                            = "height",
	.Spatial_Scale                     = "spatial_scale",
	.D_A                               = "d_a",
	.D_B                               = "d_b",
	.Diffusion_Ratio                   = "diffusion_ratio",
	.Feed_Rate                         = "feed_rate",
	.Kill_Rate                         = "kill_rate",
	.Model                             = "model",
	.Initial_State_SHA256              = "initial_state_sha256",
	.Reference_SHA256                  = "reference_sha256",
	.Reference_Integrator              = "reference_integrator",
	.Reference_Timestep                = "reference_timestep",
	.Reference_Policy_Version          = "reference_policy_version",
	.Comparison_Horizon                = "comparison_horizon",
	.Comparison_Checkpoints            = "comparison_checkpoints",
	.Integrator                        = "integrator",
	.Role                              = "role",
	.Tier                              = "tier",
	.Tier_Max_Error                    = "tier_max_error",
	.Tier_RMS_Error                    = "tier_rms_error",
	.Dt                                = "dt",
	.Mean_Dt                           = "mean_dt",
	.Numerically_Valid                 = "numerically_valid",
	.Meets_Tier                        = "meets_tier",
	.A_Max_Error                       = "a_max_error",
	.A_RMS_Error                       = "a_rms_error",
	.B_Max_Error                       = "b_max_error",
	.B_RMS_Error                       = "b_rms_error",
	.Executed_Steps                    = "executed_steps",
	.Accepted_Steps                    = "accepted_steps",
	.Rejected_Steps                    = "rejected_steps",
	.RHS_Evaluations                   = "rhs_evaluations",
	.RHS_Evaluations_Per_Time          = "rhs_evaluations_per_time",
	.Mean_Stages                       = "mean_stages",
	.Max_Stages                        = "max_stages",
	.Wall_Efficiency_Median            = "sim_time_per_wall_second_median",
	.Wall_Efficiency_MAD               = "sim_time_per_wall_second_mad",
	.GPU_Integration_Efficiency_Median = "sim_time_per_gpu_integration_second_median",
	.GPU_Integration_Efficiency_MAD    = "sim_time_per_gpu_integration_second_mad",
	.Non_Integration_GPU_Fraction      = "non_integration_gpu_fraction",
	.Sampling_Mode                     = "sampling_mode",
	.Target_Warmup_Seconds             = "target_warmup_seconds",
	.Target_Timed_Seconds              = "target_timed_seconds",
	.Target_Sample_Seconds             = "target_sample_seconds",
	.Min_Samples                       = "min_samples",
	.Warmup_Trajectories               = "warmup_trajectories",
	.Warmup_Seconds                    = "warmup_seconds",
	.Trajectories_Per_Sample           = "trajectories_per_sample",
	.Samples                           = "samples",
	.Timed_Wall_Seconds                = "timed_wall_seconds",
	.Timed_GPU_Interval_Seconds        = "timed_gpu_interval_seconds",
	.Timed_GPU_Integration_Seconds     = "timed_gpu_integration_seconds",
	.Sampling_Seconds                  = "sampling_seconds",
	.Production_GPU_Bytes              = "production_gpu_bytes",
	.Benchmark_Reset_Bytes             = "benchmark_reset_bytes",
}

// A historical regression compares one numerical configuration across
// commits: every field here must match exactly, and the record must have been
// measured. The commit, tag, role, sampling duration and achieved results are
// free, so a compatible optimization stays comparable, even one that changes
// the FP32 errors. Mesa renderer strings include the LLVM and kernel versions,
// and GL_VERSION names the driver release, so updating either starts a new
// baseline. Quick and recorded sampling differ only in warmup and total
// duration, whose medians agreed within 0.5%, so either compares with records.
//
// Comparing different integrators, or timesteps, on one workload needs these
// fields except Integrator and Dt, and both rows must meet the tier. Their
// errors need not match; report them alongside. Nothing implements this yet.
COMPARABLE_COLUMNS :: bit_set[Column] {
	.Protocol_Version,
	.GL_Vendor,
	.GL_Renderer,
	.GL_Version,
	.CPU,
	.Odin_Version,
	.Odin_Revision,
	.Build,
	.Workload,
	.Width,
	.Height,
	.Spatial_Scale,
	.D_A,
	.D_B,
	.Diffusion_Ratio,
	.Feed_Rate,
	.Kill_Rate,
	.Model,
	.Initial_State_SHA256,
	.Reference_SHA256,
	.Reference_Integrator,
	.Reference_Timestep,
	.Reference_Policy_Version,
	.Comparison_Horizon,
	.Comparison_Checkpoints,
	.Integrator,
	.Tier,
	.Tier_Max_Error,
	.Tier_RMS_Error,
	.Dt,
	.Target_Sample_Seconds,
}

// The row of one configuration, in the temporary allocator.
history_row :: proc(
	session: Session,
	result: Workload_Performance,
	configuration: Euler_Configuration,
	role: string,
) -> (
	row: [Column]string,
) {
	workload := result.workload
	D_A, D_B, f, k := workload_coefficients(workload)
	thresholds := ACCURACY_THRESHOLDS
	policies := SAMPLING_POLICIES
	mode_names := PERFORMANCE_MODE_NAMES
	tier_names := ACCURACY_TIER_NAMES
	policy := policies[session.mode]
	evaluation := configuration.evaluation

	checkpoints := strings.builder_make(context.temp_allocator)
	for t, c in COMPARISON_CHECKPOINTS {
		fmt.sbprintf(&checkpoints, "%s%v", " " if c > 0 else "", t)
	}

	row = #partial [Column]string {
		.Session_UTC              = session.utc,
		.Git_Commit               = session.git_commit,
		.Git_Tag                  = session.git_tag,
		.Protocol_Version         = fmt.tprint(PROTOCOL_VERSION),
		.GL_Vendor                = session.gl_vendor,
		.GL_Renderer              = session.gl_renderer,
		.GL_Version               = session.gl_version,
		.CPU                      = session.cpu,
		.Odin_Version             = ODIN_VERSION,
		.Odin_Revision            = ODIN_VERSION_HASH,
		.Build                    = session.build,
		.Workload                 = workload_name(workload),
		.Width                    = fmt.tprint(workload.width),
		.Height                   = fmt.tprint(workload.height),
		.Spatial_Scale            = fmt.tprint(workload.s),
		.D_A                      = fmt.tprint(f64(D_A)),
		.D_B                      = fmt.tprint(f64(D_B)),
		.Diffusion_Ratio          = fmt.tprint(DIFFUSION_RATIO),
		.Feed_Rate                = fmt.tprint(f64(f)),
		.Kill_Rate                = fmt.tprint(f64(k)),
		.Model                    = MODEL,
		.Initial_State_SHA256     = result.initial_state_digest,
		.Reference_SHA256         = result.reference_digest,
		.Reference_Integrator     = REFERENCE_INTEGRATOR,
		.Reference_Timestep       = fmt.tprint(result.reference_timestep),
		.Reference_Policy_Version = fmt.tprint(REFERENCE_POLICY_VERSION),
		.Comparison_Horizon       = fmt.tprint(COMPARISON_HORIZON),
		.Comparison_Checkpoints   = strings.to_string(checkpoints),
		.Integrator               = EULER_INTEGRATOR,
		.Role                     = role,
		.Tier                     = tier_names[session.tier],
		.Tier_Max_Error           = fmt.tprint(thresholds[session.tier].max),
		.Tier_RMS_Error           = fmt.tprint(thresholds[session.tier].rms),
		.Dt                       = fmt.tprint(f64(evaluation.schedule.dt)),
		.Numerically_Valid        = fmt.tprint(evaluation.invalid == ""),
		.Meets_Tier               = fmt.tprint(configuration.meets_tier),
		.Executed_Steps           = fmt.tprint(evaluation.executed_steps),
		.Sampling_Mode            = mode_names[session.mode],
		.Target_Warmup_Seconds    = fmt.tprint(policy.warmup_seconds),
		.Target_Timed_Seconds     = fmt.tprint(policy.target_timed_seconds),
		.Target_Sample_Seconds    = fmt.tprint(policy.target_sample_seconds),
		.Min_Samples              = fmt.tprint(policy.min_samples),
		.Production_GPU_Bytes     = fmt.tprint(result.production_gpu_bytes),
		.Benchmark_Reset_Bytes    = fmt.tprint(result.benchmark_reset_bytes),
	}

	if evaluation.invalid == "" {
		worst := worst_errors(evaluation)
		row[.Mean_Dt] = fmt.tprint(euler_mean_dt(evaluation.schedule))
		row[.A_Max_Error] = fmt.tprint(worst.A.max)
		row[.A_RMS_Error] = fmt.tprint(worst.A.rms)
		row[.B_Max_Error] = fmt.tprint(worst.B.max)
		row[.B_RMS_Error] = fmt.tprint(worst.B.rms)
	}

	if counters, completed := configuration.counters.?; completed {
		row[.Accepted_Steps] = fmt.tprint(counters.accepted_steps)
		row[.Rejected_Steps] = fmt.tprint(counters.rejected_steps)
		row[.RHS_Evaluations] = fmt.tprint(counters.rhs_evaluations)
		row[.RHS_Evaluations_Per_Time] = fmt.tprint(f64(counters.rhs_evaluations) / COMPARISON_HORIZON)
		row[.Mean_Stages] = fmt.tprint(counters.mean_stages)
		row[.Max_Stages] = fmt.tprint(counters.max_stages)
	}

	if measurement, measured := configuration.measurement.?; measured {
		row[.Wall_Efficiency_Median] = fmt.tprint(measurement.wall_efficiency.median)
		row[.Wall_Efficiency_MAD] = fmt.tprint(measurement.wall_efficiency.mad)
		row[.GPU_Integration_Efficiency_Median] = fmt.tprint(measurement.gpu_integration_efficiency.median)
		row[.GPU_Integration_Efficiency_MAD] = fmt.tprint(measurement.gpu_integration_efficiency.mad)
		row[.Non_Integration_GPU_Fraction] = fmt.tprint(non_integration_gpu_fraction(measurement))
		row[.Warmup_Trajectories] = fmt.tprint(measurement.warmup_trajectories)
		row[.Warmup_Seconds] = fmt.tprint(measurement.warmup_seconds)
		row[.Trajectories_Per_Sample] = fmt.tprint(measurement.trajectories_per_sample)
		row[.Samples] = fmt.tprint(measurement.samples)
		row[.Timed_Wall_Seconds] = fmt.tprint(measurement.timed_wall_seconds)
		row[.Timed_GPU_Interval_Seconds] = fmt.tprint(measurement.timed_gpu_interval_seconds)
		row[.Timed_GPU_Integration_Seconds] = fmt.tprint(measurement.timed_gpu_integration_seconds)
		row[.Sampling_Seconds] = fmt.tprint(measurement.sampling_seconds)
	}
	return
}

// Returns the records below the header, which must match the current schema.
read_history :: proc() -> [][]string {
	data, read_err := os.read_entire_file(HISTORY_PATH, context.allocator)
	if read_err != nil do fatal("Could not read %s: %v", HISTORY_PATH, read_err)

	records, csv_err := csv.read_all_from_string(string(data))
	header := slice.enumerated_array(&HISTORY_COLUMNS)
	if csv_err != nil || len(records) == 0 || !slice.equal(records[0], header) {
		fatal("Malformed benchmark history or outdated header: %s", HISTORY_PATH)
	}
	return records[1:]
}

// Appends one CSV record, quoting fields that need it, such as Mesa renderer strings.
write_history_record :: proc(batch: ^strings.Builder, record: []string) {
	writer: csv.Writer
	csv.writer_init(&writer, strings.to_writer(batch))
	if err := csv.write(&writer, record); err != nil do fatal("Could not serialize a benchmark CSV record: %v", err)
}

// A measured row's change from the most recent comparable measured record.
History_Comparison :: struct {
	git_commit, session_utc:             string,
	wall_change, gpu_integration_change: f64, // current / recorded - 1
}

compare_with_history :: proc(history: [][]string, row: [Column]string) -> Maybe(History_Comparison) {
	#reverse for record in history {
		if record[int(Column.Wall_Efficiency_Median)] == "" do continue
		comparable := true
		for column in COMPARABLE_COLUMNS {
			comparable &&= record[int(column)] == row[column]
		}
		if !comparable do continue

		change :: proc(current, recorded: string) -> f64 {
			current_value, current_ok := strconv.parse_f64(current)
			recorded_value, recorded_ok := strconv.parse_f64(recorded)
			if !current_ok || !recorded_ok || !(recorded_value > 0) {
				fatal("Malformed benchmark efficiency in %s: %q", HISTORY_PATH, recorded)
			}
			return current_value / recorded_value - 1
		}
		return History_Comparison {
			git_commit = record[int(Column.Git_Commit)],
			session_utc = record[int(Column.Session_UTC)],
			wall_change = change(row[.Wall_Efficiency_Median], record[int(Column.Wall_Efficiency_Median)]),
			gpu_integration_change = change(
				row[.GPU_Integration_Efficiency_Median],
				record[int(Column.GPU_Integration_Efficiency_Median)],
			),
		}
	}
	return nil
}
