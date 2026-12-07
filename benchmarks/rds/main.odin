package main

import cmn "primordia:common"
import "primordia:graphics"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import "core:encoding/csv"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import sysinfo "core:sys/info"
import "core:time"

import gl "vendor:OpenGL"

// Increment when the workload or the measurement methodology changes in a way
// that invalidates historical comparisons, not when the integrator changes.
PROTOCOL_VERSION :: 1

HISTORY_PATH :: "benchmarks/history/rds_gpu_history.csv"

// The benchmark workload is defined here, independently of application presets
// and defaults. It also includes the production integrator's discretization:
// forward Euler, the nine-point Mehrstellen Laplacian and periodic boundaries.
// Rename WORKLOAD and increment PROTOCOL_VERSION if any of these change.
WORKLOAD :: "gray_scott_hashed_blocks_v1"
D_A :: 1.0
D_B :: 0.5
FEED :: 0.0545
KILL :: 0.062
DT: f32 : 0.5
// Untimed steps before warmup that take every grid into the statistically
// stationary pattern regime, with margin over the roughly 10,000 steps it takes.
SETTLING_STEPS :: 20_000

// Ordered by cell count. Every grid crops the same unbounded initial field.
GRIDS :: [?][2]int {
	{64, 64},
	{256, 256},
	{512, 512},
	{1024, 1024},
	{1920, 1080},
	{2560, 1440},
	{2048, 2048},
	{3840, 2160},
}

// The plane is tiled with 8x8-cell blocks. A block is seeded with A = 0.5 and
// B = 0.25 when the SplitMix64 hash of its coordinates is a multiple of 16;
// every other cell holds the trivial steady state A = 1, B = 0. Seeds depend
// only on absolute cell coordinates, so each grid is a crop of one fixed field
// whose seed density is the same at every size. Patterns grow from seeds
// across the whole grid rather than spreading slowly from a few isolated ones.
init_hashed_blocks :: proc(w, h: int, A, B: []f64) {
	BLOCK_WIDTH :: 8
	SEEDED_ONE_IN :: 16

	for y in 0 ..< h {
		for x in 0 ..< w {
			z := (u64(x / BLOCK_WIDTH) | u64(y / BLOCK_WIDTH) << 32) + 0x9e3779b97f4a7c15
			z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
			z = (z ~ (z >> 27)) * 0x94d049bb133111eb
			z ~= z >> 31

			i := y * w + x
			if z % SEEDED_ONE_IN == 0 {
				A[i], B[i] = 0.5, 0.25
			} else {
				A[i], B[i] = 1, 0
			}
		}
	}
}

// Durations are in seconds. Warmup is elapsed wall-clock time. Batch and
// sampling targets are GPU time: sampling continues until the measured batches'
// GPU time reaches the target, with at least MIN_BATCHES batches.
Mode :: struct {
	name:                       string,
	warmup_seconds:             f64,
	target_batch_seconds:       f64,
	target_sampled_gpu_seconds: f64,
}

QUICK :: Mode{"quick", 0.5, 0.1, 2}
RECORDED :: Mode{"recorded", 2, 0.1, 10}

MIN_BATCHES :: 10
// Bounds calibration so one short early timing cannot request a huge batch.
MAX_BATCH_GROWTH :: 16.0
MAX_STEPS_PER_BATCH :: 1 << 20

Summary :: struct {
	median, mad: f64,
}

Grid_Result :: struct {
	width, height:         int,
	steps_per_batch:       int,
	batches:               int,
	sampled_gpu_seconds:   f64,
	gpu_mcups, wall_mcups: Summary,
}

fatal :: proc(format: string, args: ..any) -> ! {
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

// Drains all earlier GL work outside the timed interval, then submits the steps
// without synchronizing between them. The TIME_ELAPSED timer starts and stops
// only once all previously issued commands have completed (OpenGL 4.6 section
// 4.3), so it covers the batch's GPU execution, including any GPU idle time
// while it waits for submission. The wall-clock interval covers submission and
// completion of exactly the batch.
measure_batch :: proc(
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	query: u32,
	steps: int,
) -> (
	gpu_seconds, wall_seconds: f64,
) {
	gl.Finish()

	start := time.tick_now()
	gl.BeginQuery(gl.TIME_ELAPSED, query)
	for _ in 0 ..< steps {
		rds_gpu.sim_integrate(sim, DT)
	}
	gl.EndQuery(gl.TIME_ELAPSED)
	gl.Finish()
	wall := time.tick_since(start)

	// The query is complete after Finish; QUERY_RESULT would otherwise wait for it.
	gpu_ns: u64
	gl.GetQueryObjectui64v(query, gl.QUERY_RESULT, &gpu_ns)
	return f64(gpu_ns) * 1e-9, time.duration_seconds(wall)
}

benchmark_grid :: proc(dims: [2]int, mode: Mode, query: u32) -> Grid_Result {
	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = D_A / D_B, s = math.sqrt(f64(D_A))},
		fk = rds.Feed_Kill_Rate_Explicit{f = FEED, k = KILL},
		dims = dims,
		init = init_hashed_blocks,
	}
	sim, created := rds_gpu.sim_create(settings)
	if !created do fatal("Could not create the %dx%d GPU simulation", dims[0], dims[1])
	defer rds_gpu.sim_destroy(&sim)

	// The shared model derives these; the workload must not change with it.
	if sim.D_A != f32(D_A) || sim.D_B != f32(D_B) || sim.f != f32(FEED) || sim.k != f32(KILL) {
		fatal("GPU simulation parameters differ from the benchmark workload")
	}

	// Settling, warmup, calibration and sampling continue one trajectory from
	// the initial condition. Restoring a fixed state before each batch idled the
	// GPU during the upload, and the driver's clock management then made
	// large-grid batches bimodal and up to 11% slower. Throughput also depends
	// slightly on the state: it fell by about 1-2% as patterns developed, so
	// sampling starts in the stationary regime, independently of warmup length.
	for _ in 0 ..< SETTLING_STEPS {
		rds_gpu.sim_integrate(&sim, DT)
	}
	// Complete settling before the warmup clock starts.
	gl.Finish()

	// Warm up with calibration batches, rescaling each toward the target GPU
	// time, until the warmup time has elapsed and the last batch was close
	// enough to the target to predict the final size, which stays fixed for sampling.
	steps := 1
	warmup_start := time.tick_now()
	for {
		gpu_seconds, _ := measure_batch(&sim, query, steps)
		calibrated := gpu_seconds >= 0.5 * mode.target_batch_seconds || steps == MAX_STEPS_PER_BATCH
		warmed_up := time.duration_seconds(time.tick_since(warmup_start)) >= mode.warmup_seconds

		scale := min(mode.target_batch_seconds / gpu_seconds, MAX_BATCH_GROWTH)
		steps = clamp(int(math.round(f64(steps) * scale)), 1, MAX_STEPS_PER_BATCH)
		if calibrated && warmed_up do break
	}

	gpu_mcups := make([dynamic]f64)
	defer delete(gpu_mcups)
	wall_mcups := make([dynamic]f64)
	defer delete(wall_mcups)

	// One cell update advances both concentrations of one logical cell.
	cell_updates := f64(sim.N_logical) * f64(steps)
	sampled_gpu_seconds := 0.0
	for sampled_gpu_seconds < mode.target_sampled_gpu_seconds || len(gpu_mcups) < MIN_BATCHES {
		gpu_seconds, wall_seconds := measure_batch(&sim, query, steps)
		sampled_gpu_seconds += gpu_seconds
		append(&gpu_mcups, cell_updates / gpu_seconds / 1e6)
		append(&wall_mcups, cell_updates / wall_seconds / 1e6)
	}

	if err := gl.GetError(); err != gl.NO_ERROR {
		fatal("OpenGL error %#x while benchmarking the %dx%d grid", err, dims[0], dims[1])
	}

	summarize :: proc(xs: []f64) -> Summary {
		median := cmn.median_in_place(xs)
		return {median, cmn.mad_in_place(xs, median)}
	}

	return {
		width = sim.width_logical,
		height = sim.height_logical,
		steps_per_batch = steps,
		batches = len(gpu_mcups),
		sampled_gpu_seconds = sampled_gpu_seconds,
		gpu_mcups = summarize(gpu_mcups[:]),
		wall_mcups = summarize(wall_mcups[:]),
	}
}

// One history row per grid per run, appended in run order.
Column :: enum {
	Run_UTC,
	Git_Commit,
	Git_Tag,
	Protocol_Version,
	Workload,
	Width,
	Height,
	D_A,
	D_B,
	F,
	K,
	Dt,
	Warmup_Seconds,
	Target_Batch_Seconds,
	Target_Sampled_GPU_Seconds,
	Sampled_GPU_Seconds,
	Steps_Per_Batch,
	Batches,
	GPU_MCUPS_Median,
	GPU_MCUPS_MAD,
	Wall_MCUPS_Median,
	Wall_MCUPS_MAD,
	GL_Vendor,
	GL_Renderer,
	GL_Version,
	CPU,
	Odin_Version,
	Build,
}

HISTORY_COLUMNS := [Column]string {
	.Run_UTC                    = "run_utc",
	.Git_Commit                 = "git_commit",
	.Git_Tag                    = "git_tag",
	.Protocol_Version           = "protocol_version",
	.Workload                   = "workload",
	.Width                      = "width",
	.Height                     = "height",
	.D_A                        = "d_a",
	.D_B                        = "d_b",
	.F                          = "f",
	.K                          = "k",
	.Dt                         = "dt",
	.Warmup_Seconds             = "warmup_seconds",
	.Target_Batch_Seconds       = "target_batch_seconds",
	.Target_Sampled_GPU_Seconds = "target_sampled_gpu_seconds",
	.Sampled_GPU_Seconds        = "sampled_gpu_seconds",
	.Steps_Per_Batch            = "steps_per_batch",
	.Batches                    = "batches",
	.GPU_MCUPS_Median           = "gpu_mcups_median",
	.GPU_MCUPS_MAD              = "gpu_mcups_mad",
	.Wall_MCUPS_Median          = "wall_mcups_median",
	.Wall_MCUPS_MAD             = "wall_mcups_mad",
	.GL_Vendor                  = "gl_vendor",
	.GL_Renderer                = "gl_renderer",
	.GL_Version                 = "gl_version",
	.CPU                        = "cpu",
	.Odin_Version               = "odin_version",
	.Build                      = "build",
}

// Results are compared only when all of these fields match exactly. Mesa
// renderer strings include the LLVM and kernel versions, and GL_VERSION names
// the driver release. The workload parameters guard against an unrenamed change.
COMPARABLE_COLUMNS :: bit_set[Column] {
	.Protocol_Version,
	.Workload,
	.Width,
	.Height,
	.D_A,
	.D_B,
	.F,
	.K,
	.Dt,
	.GL_Vendor,
	.GL_Renderer,
	.GL_Version,
	.CPU,
	.Odin_Version,
	.Build,
}

// Returns the rows below the header, which must match the current schema.
read_history :: proc() -> [][]string {
	data, read_err := os.read_entire_file(HISTORY_PATH, context.allocator)
	if read_err != nil do fatal("Could not read %s: %v", HISTORY_PATH, read_err)

	records, csv_err := csv.read_all_from_string(string(data))
	header := slice.enumerated_array(&HISTORY_COLUMNS)
	if csv_err != nil || len(records) == 0 || !slice.equal(records[0], header) {
		fatal("Malformed benchmark history: %s", HISTORY_PATH)
	}
	return records[1:]
}

// The most recent comparable row, or nil.
find_reference :: proc(history: [][]string, row: [Column]string) -> []string {
	#reverse for record in history {
		comparable := true
		for column in COMPARABLE_COLUMNS {
			comparable &&= record[int(column)] == row[column]
		}
		if comparable do return record
	}
	return nil
}

main :: proc() {
	mode := QUICK
	recording := false
	batch_path, commit, tag: string
	switch {
	case len(os.args) == 1:
	case len(os.args) == 5 && os.args[1] == "--record":
		mode, recording = RECORDED, true
		batch_path, commit, tag = os.args[2], os.args[3], os.args[4]
	case len(os.args) >= 2 && os.args[1] == "--prepare":
		prepare_initial_states(os.args[2:])
		return
	case len(os.args) >= 3 && os.args[1] == "--reference":
		prepare_references(os.args[2:])
		return
	case len(os.args) >= 2 && os.args[1] == "--accuracy":
		evaluate_accuracy(os.args[2:])
		return
	case len(os.args) >= 2 && os.args[1] == "--performance":
		measure_performance(os.args[2:])
		return
	case:
		fatal(
			"Use `just bench rds`, `just bench-record rds`, `just bench-prepare rds`, `just bench-reference rds`, `just bench-accuracy rds` or `just bench-performance rds`.",
		)
	}

	run_utc, _ := time.time_to_rfc3339(time.now())

	window := graphics.context_create()
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	gl_vendor := string(gl.GetString(gl.VENDOR))
	gl_renderer := string(gl.GetString(gl.RENDERER))
	gl_version := string(gl.GetString(gl.VERSION))
	for software in ([?]string{"llvmpipe", "softpipe", "swrast", "software"}) {
		if strings.contains(strings.to_lower(gl_renderer), software) {
			fatal("Refusing to benchmark a software renderer: %s", gl_renderer)
		}
	}

	query: u32
	gl.CreateQueries(gl.TIME_ELAPSED, 1, &query)
	defer gl.DeleteQueries(1, &query)
	counter_bits: i32
	gl.GetQueryiv(gl.TIME_ELAPSED, gl.QUERY_COUNTER_BITS, &counter_bits)
	if counter_bits == 0 do fatal("The OpenGL implementation has no TIME_ELAPSED timer")

	cpu := strings.trim_space(sysinfo.cpu_name())
	odin_version := ODIN_VERSION + ":" + ODIN_VERSION_HASH
	build := fmt.tprintf(
		"o:%v microarch:%s bounds_check:%t type_assert:%t assert:%t debug:%t",
		ODIN_OPTIMIZATION_MODE,
		ODIN_MICROARCH_STRING,
		!ODIN_NO_BOUNDS_CHECK,
		!ODIN_NO_TYPE_ASSERT,
		!ODIN_DISABLE_ASSERT,
		ODIN_DEBUG,
	)

	history := read_history()

	fmt.printfln("GPU:   %s; %s; %s", gl_vendor, gl_renderer, gl_version)
	fmt.printfln("Host:  %s; Odin %s; %s", cpu, odin_version, build)
	fmt.printfln(
		"Mode:  %s, protocol %d, workload %s; per grid %gs warmup, %gs GPU batches, %gs GPU sampling",
		mode.name,
		PROTOCOL_VERSION,
		WORKLOAD,
		mode.warmup_seconds,
		mode.target_batch_seconds,
		mode.target_sampled_gpu_seconds,
	)
	fmt.println("MCUPS are medians ± MAD (MAD as % of median). Changes compare with the latest comparable record.")
	fmt.printfln(
		"\n%-9s %6s %7s  %-29s %8s  %-29s %8s  %s",
		"Grid",
		"Steps",
		"Batches",
		"GPU MCUPS",
		"Change",
		"Wall MCUPS",
		"Change",
		"Reference",
	)

	rows: [len(GRIDS)][Column]string
	for dims, i in GRIDS {
		result := benchmark_grid(dims, mode, query)

		row := &rows[i]
		row^ = {
			.Run_UTC                    = run_utc,
			.Git_Commit                 = commit,
			.Git_Tag                    = tag,
			.Protocol_Version           = fmt.tprint(PROTOCOL_VERSION),
			.Workload                   = WORKLOAD,
			.Width                      = fmt.tprint(result.width),
			.Height                     = fmt.tprint(result.height),
			.D_A                        = fmt.tprint(D_A),
			.D_B                        = fmt.tprint(D_B),
			.F                          = fmt.tprint(FEED),
			.K                          = fmt.tprint(KILL),
			.Dt                         = fmt.tprint(DT),
			.Warmup_Seconds             = fmt.tprint(mode.warmup_seconds),
			.Target_Batch_Seconds       = fmt.tprint(mode.target_batch_seconds),
			.Target_Sampled_GPU_Seconds = fmt.tprint(mode.target_sampled_gpu_seconds),
			.Sampled_GPU_Seconds        = fmt.tprint(result.sampled_gpu_seconds),
			.Steps_Per_Batch            = fmt.tprint(result.steps_per_batch),
			.Batches                    = fmt.tprint(result.batches),
			.GPU_MCUPS_Median           = fmt.tprint(result.gpu_mcups.median),
			.GPU_MCUPS_MAD              = fmt.tprint(result.gpu_mcups.mad),
			.Wall_MCUPS_Median          = fmt.tprint(result.wall_mcups.median),
			.Wall_MCUPS_MAD             = fmt.tprint(result.wall_mcups.mad),
			.GL_Vendor                  = gl_vendor,
			.GL_Renderer                = gl_renderer,
			.GL_Version                 = gl_version,
			.CPU                        = cpu,
			.Odin_Version               = odin_version,
			.Build                      = build,
		}

		format_summary :: proc(s: Summary) -> string {
			return fmt.tprintf("%10.1f ± %8.2f (%5.2f%%)", s.median, s.mad, 100 * s.mad / s.median)
		}
		format_change :: proc(current: f64, reference: []string, column: Column) -> string {
			if reference == nil do return ""
			// Recorded values were written by this program and always parse.
			value, _ := strconv.parse_f64(reference[int(column)])
			return fmt.tprintf("%+7.2f%%", 100 * (current / value - 1))
		}

		reference := find_reference(history, row^)
		reference_text := "none comparable"
		if reference != nil {
			reference_commit, reference_run := reference[int(Column.Git_Commit)], reference[int(Column.Run_UTC)]
			reference_text = fmt.tprintf(
				"%s %s",
				reference_commit[:min(len(reference_commit), 7)],
				reference_run[:min(len(reference_run), 19)],
			)
		}
		fmt.printfln(
			"%-9s %6d %7d  %s %8s  %s %8s  %s",
			fmt.tprintf("%dx%d", result.width, result.height),
			result.steps_per_batch,
			result.batches,
			format_summary(result.gpu_mcups),
			format_change(result.gpu_mcups.median, reference, .GPU_MCUPS_Median),
			format_summary(result.wall_mcups),
			format_change(result.wall_mcups.median, reference, .Wall_MCUPS_Median),
			reference_text,
		)
	}

	if recording {
		batch := strings.builder_make()
		writer: csv.Writer
		csv.writer_init(&writer, strings.to_writer(&batch))
		if err := csv.write(&writer, slice.enumerated_array(&HISTORY_COLUMNS)); err != nil {
			fatal("Could not serialize the CSV header: %v", err)
		}
		for &row in rows {
			if err := csv.write(&writer, slice.enumerated_array(&row)); err != nil {
				fatal("Could not serialize a CSV row: %v", err)
			}
		}
		if err := os.write_entire_file(batch_path, strings.to_string(batch)); err != nil {
			fatal("Could not write the benchmark batch to %s: %v", batch_path, err)
		}
	}
}
