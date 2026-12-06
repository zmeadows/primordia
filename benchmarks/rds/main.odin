package main

// I'm implementing the GPU simulation and will update this benchmark to use it soon.
main :: proc() {  }

/*
import cmn "primordia:common"
import "primordia:rds"

import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:time"

import "base:intrinsics"

// Total sampling target for the quick suite, in seconds. Reference timing is independent.
QUICK_BENCH_SECONDS :: 30.0
QUICK_MIN_SAMPLES :: 8

BENCH_MIN_SECONDS :: 5.0
BENCH_MAX_SECONDS :: 200.0
BENCH_MIN_SAMPLES :: 32
BENCH_CONFIDENCE :: 0.95
BENCH_REL_PRECISION :: 0.001
BENCH_CHECK_EVERY :: 16

// Keep benchmark settings independent of application presets to preserve historical comparability.
BENCH_DT: f32 : 0.5
BENCH_SIM_SETTINGS :: rds.Reaction_Diffusion_Settings {
	diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
	fk = rds.Feed_Kill_Rate_Explicit{f = 0.0545, k = 0.0620},
	dims = [2]int{384, 384},
	init = bench_init_boundary_seeds,
}

bench_init_boundary_seeds :: proc(w, h: int, A, B: []f32) {
	slice.fill(A, 1.)
	slice.fill(B, 0.)

	seed_width := max(1, min(w, h) / 32)
	origins := [?][2]int {
		{0, 0},
		{w - seed_width, 0},
		{0, h - seed_width},
		{w - seed_width, h - seed_width},
		{w / 3, 0},
		{0, h / 3},
		{w - seed_width, 2 * h / 3},
		{2 * w / 3, h - seed_width},
	}

	for origin, seed_index in origins {
		b := 0.125 + f32(seed_index) * 0.03125
		for iy in origin[1] ..< origin[1] + seed_width {
			for ix in origin[0] ..< origin[0] + seed_width {
				i := iy * w + ix
				A[i] = 0.5
				B[i] = b
			}
		}
	}
}

Metric_Summary :: struct {
	median, mad: f64,
	ci:          [2]f64,
}

Benchmark_Result :: struct {
	width, height:             int,
	dt:                        f64,
	warmup_steps, bench_steps: int,
	samples:                   int,
	elapsed_sec:               f64,
	converged, has_interval:   bool,
	mcups, p:                  Metric_Summary,
}

Quick_Benchmark :: struct {
	seconds_per_grid: f64,
	reference_rows:   [][]string,
	color:            bool,
	warned:           bool,
}

// If a population median lies below xs[k-1], at most k-1 samples are at or
// below it. If it lies above xs[n-k], at most k-1 samples are at or above it.
// Each count has success probability at least 1/2 per independent draw, so
// the miss probability is bounded by twice the lower tail of Binomial(n, 1/2).
// For sorted samples xs, return the largest usable k, or zero for no interval.
median_interval_rank :: proc(n: int) -> (k: int) {
	// With m = BENCH_MIN_SAMPLES, alpha_n = alpha*m*(1/(n+m-1) - 1/(n+m)).
	// The sum over n >= 1 telescopes to alpha, so a union bound covers every
	// check, including the data-dependent sample count at the time cap.
	n_plus_m := f64(n) + BENCH_MIN_SAMPLES
	tail_budget := (1 - BENCH_CONFIDENCE) * BENCH_MIN_SAMPLES / (2 * (n_plus_m - 1) * n_plus_m)
	// Shrink the budget to favor a wider interval near a rounding tie. The
	// margin scales with the count and log-term size as a heuristic allowance
	// for accumulated floating-point error. The coverage argument uses exact tails.
	tail_budget *= 1 - 16 * math.F64_EPSILON * n_plus_m * math.ln(n_plus_m)

	// p(0) = 2^-n and p(j+1)/p(j) = (n-j)/(j+1). Update log(p) with
	// compensated summation. Individual far-tail terms can underflow on
	// exponentiation while the log recurrence still reaches the relevant tail.
	log_p := cmn.Kahan_Sum(f64) {
		sum = -f64(n) * math.LN2,
	}
	tail := 0.0
	for j in 0 ..< n / 2 {
		tail += math.exp(log_p.sum)
		if tail > tail_budget {
			break
		}
		k = j + 1
		cmn.kahan_add(&log_p, math.ln(f64(n - j)) - math.ln(f64(j + 1)))
	}
	return
}

consume_sim_state :: proc(sim: ^rds.Reaction_Diffusion_Sim) {
	@(static) sink: f64
	checksum: f64

	for i in 0 ..< sim.N_logical {
		cell := rds.cell_from_logical_index(sim, i)
		checksum += f64(cell.A) + f64(cell.B)
	}

	intrinsics.volatile_store(&sink, checksum)
}

benchmark :: proc(
	name: string,
	dims: [2]int,
	warmup_steps, bench_steps: int,
	quick: ^Quick_Benchmark,
) -> Benchmark_Result {
	#assert(BENCH_DT > 0 && f64(BENCH_DT) <= math.F64_MAX)
	result := Benchmark_Result {
		dt           = f64(BENCH_DT),
		warmup_steps = warmup_steps,
		bench_steps  = bench_steps,
	}
	bench_start_time := time.tick_now()
	samples := make([dynamic]f64, 0, 1024)
	defer delete(samples)

	for {
		settings := BENCH_SIM_SETTINGS
		settings.dims = dims
		sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)

		for _ in 0 ..< warmup_steps {
			rds.sim_integrate(&sim, BENCH_DT)
		}

		iter_time_start := time.tick_now()
		for _ in 0 ..< bench_steps {
			rds.sim_integrate(&sim, BENCH_DT)
		}
		iter_duration := time.tick_since(iter_time_start)

		consume_sim_state(&sim)
		result.width, result.height = sim.width_logical, sim.height_logical
		rds.sim_destroy(&sim)

		if iter_duration <= 0 {
			panic("Invalid benchmark integration duration")
		}
		// The fixed positive workload and positive integer tick duration give finite MCUPS.
		mcups := 1e-6 * f64(result.width * result.height * bench_steps) / time.duration_seconds(iter_duration)
		if _, err := append(&samples, mcups); err != nil {
			panic("Could not store benchmark sample")
		}

		n := len(samples)
		// This monotonic duration includes the positive integration duration.
		elapsed_sec := time.duration_seconds(time.tick_since(bench_start_time))
		if quick != nil {
			if n >= QUICK_MIN_SAMPLES && elapsed_sec >= quick.seconds_per_grid {
				result.elapsed_sec = elapsed_sec
				result.mcups.median = cmn.median_in_place(samples[:])
				break
			}
			continue
		}

		minimum_met := n >= BENCH_MIN_SAMPLES && elapsed_sec >= BENCH_MIN_SECONDS
		checkpoint := minimum_met && (n - BENCH_MIN_SAMPLES) % BENCH_CHECK_EVERY == 0
		if !checkpoint && elapsed_sec < BENCH_MAX_SECONDS {
			continue
		}

		median := cmn.median_in_place(samples[:])
		result.mcups.median = median
		k := median_interval_rank(n)
		result.has_interval = k > 0
		if result.has_interval {
			lower, upper := samples[k - 1], samples[n - k]
			result.mcups.ci = {lower, upper}
			result.converged =
				minimum_met &&
				(median - lower) / median <= BENCH_REL_PRECISION &&
				(upper - median) / median <= BENCH_REL_PRECISION
		}

		// A checkpoint itself can consume the last of the sampling budget.
		result.elapsed_sec = time.duration_seconds(time.tick_since(bench_start_time))
		if result.converged || result.elapsed_sec >= BENCH_MAX_SECONDS {
			break
		}
	}

	result.samples = len(samples)
	result.mcups.mad = cmn.mad_in_place(samples[:], result.mcups.median)
	if quick != nil {
		report_quick(name, result, quick)
	} else {
		// Fixed dt and logical cell count give every sample the same positive scale.
		scale := 1e6 * result.dt / f64(result.width * result.height)
		result.p = {result.mcups.median * scale, result.mcups.mad * scale, result.mcups.ci * scale}
		report_reference(name, result)
	}
	return result
}

report_quick :: proc(name: string, result: Benchmark_Result, quick: ^Quick_Benchmark) {
	delta_text := "N/A"
	color := "\x1b[90m"
	if len(quick.reference_rows) > 0 {
		median := reference_median(quick.reference_rows, result)
		if median > 0 {
			ratio := result.mcups.median / median
			delta := 100 * (ratio - 1)
			if abs(delta) <= math.F64_MAX {
				delta_text = fmt.tprintf("%+.2f%%", delta)
				// Compare the raw ratio so subtraction does not move exact boundaries.
				switch {
				case ratio <= 0.90:
					color = "\x1b[91m"
				case ratio < 0.98:
					color = "\x1b[31m"
				case ratio >= 1.10:
					color = "\x1b[92m"
				case ratio > 1.02:
					color = "\x1b[32m"
				}
			}
		}
		if delta_text == "N/A" && !quick.warned {
			fmt.eprintln(
				"Warning: N/A deltas indicate missing, duplicate, invalid, or incompatible reference grid data.",
			)
			quick.warned = true
		}
	}

	reset := ""
	if quick.color {
		reset = "\x1b[0m"
	} else {
		color = ""
	}
	fmt.printfln(
		"%-16s %8.2f ± %6.2f MCUPS  %s%8s%s",
		name,
		result.mcups.median,
		result.mcups.mad,
		color,
		delta_text,
		reset,
	)
}

report_reference :: proc(name: string, result: Benchmark_Result) {
	fmt.printfln(
		"%s (%dx%d), %d samples in %.3f s, converged=%t",
		name,
		result.width,
		result.height,
		result.samples,
		result.elapsed_sec,
		result.converged,
	)
	metrics := [2]Metric_Summary{result.mcups, result.p}
	labels := [2]string{"MCUPS", "P (sim time / wall time)"}
	for metric, i in metrics {
		fmt.printf(
			"  %s = %.8g ± %.8g MAD (%.3f%%)",
			labels[i],
			metric.median,
			metric.mad,
			metric.mad / metric.median * 100,
		)
		if result.has_interval {
			fmt.printfln(", sequential 95%% median CI [%.8g, %.8g]", metric.ci[0], metric.ci[1])
		} else {
			fmt.printfln(", sequential 95%% median CI unavailable")
		}
	}
}

main :: proc() {
	configs := [?]struct {
		name:         string,
		dims:         [2]int,
		warmup_steps: int,
		bench_steps:  int,
	} {
		{"Square_32", {32, 32}, 2048, 8192},
		{"Square_64", {64, 64}, 512, 2048},
		{"Square_256", {256, 256}, 32, 128},
		{"Square_384", {384, 384}, 16, 64},
		{"Square_960", {960, 960}, 4, 12},
		{"Square_1536", {1536, 1536}, 2, 5},
		{"Landscape_2048", {2048, 1152}, 2, 5},
		{"Landscape_3840", {3840, 2160}, 1, 2},
	}

	results: [len(configs)]Benchmark_Result

	quick_settings: Quick_Benchmark
	quick: ^Quick_Benchmark

	record := parse_record_options(os.args)
	if record.path == "" {
		is_color_term :=
			os.is_tty(os.stdout) &&
			os.get_env("NO_COLOR", context.temp_allocator) == "" &&
			os.get_env("TERM", context.temp_allocator) != "dumb"

		quick_settings = {
			seconds_per_grid = QUICK_BENCH_SECONDS / len(results),
			reference_rows   = read_reference(),
			color            = is_color_term,
		}

		quick = &quick_settings
	}

	for config, i in configs {
		results[i] = benchmark(config.name, config.dims, config.warmup_steps, config.bench_steps, quick)
	}

	if record.path != "" {
		write_batch(record, results[:])
	}
}
*/
