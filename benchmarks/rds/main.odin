package main

import cmn "primordia:common"
import "primordia:rds"

import "core:fmt"
import "core:math"
import "core:os"
import "core:reflect"
import "core:time"

// TODO[@zmeadows][P0]: switch profiler to run benchmark executable (just profile then takes sim arg)

BENCH_MIN_SECONDS :: 5.0
BENCH_MAX_SECONDS :: 60.0
BENCH_MIN_SAMPLES :: 32
BENCH_CONFIDENCE :: 0.95
BENCH_REL_PRECISION :: 0.005
BENCH_CHECK_EVERY :: 16

BENCH_SIM_SETTINGS :: rds.Reaction_Diffusion_Settings {
	diffusion = .A_Double,
	fk        = .Coral,
	dims      = .Square_384,
	init      = .Boundary_Seeds,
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

// Returns k for the interval [xs[k-1], xs[n-k]], or zero if it is unavailable.
median_interval_rank :: proc(n: int) -> (k: int) {
	count := f64(n) + BENCH_MIN_SAMPLES
	tail_budget := (1 - BENCH_CONFIDENCE) * BENCH_MIN_SAMPLES / (2 * (count - 1) * count)
	// Leave a margin for rounding in the log-PMF recurrence and tail sum.
	tail_budget *= 1 - 16 * math.F64_EPSILON * count * math.ln(count)

	log_p := cmn.Kahan_Sum(f64) {
		sum = -f64(n) * math.LN2,
	}
	tail := 0.0
	for j in 0 ..< n / 2 {
		// Keep the recurrence in log space even when the first PMFs underflow.
		tail += math.exp(log_p.sum)
		if tail > tail_budget {
			break
		}
		k = j + 1
		cmn.kahan_add(&log_p, math.ln(f64(n - j)) - math.ln(f64(j + 1)))
	}
	return
}

benchmark :: #force_inline proc(dims: cmn.Grid_Dimensions, warmup_steps, bench_steps: int) -> Benchmark_Result {
	#assert(rds.MAX_DT > 0 && f64(rds.MAX_DT) <= math.F64_MAX)
	result := Benchmark_Result {
		dt           = f64(rds.MAX_DT),
		warmup_steps = warmup_steps,
		bench_steps  = bench_steps,
	}
	bench_start_time := time.tick_now()
	samples := make([dynamic]f64, 0, 256)
	defer delete(samples)

	for {
		settings := BENCH_SIM_SETTINGS
		settings.dims = dims
		sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)

		for _ in 0 ..< warmup_steps {
			rds.sim_integrate(&sim, rds.MAX_DT)
		}

		iter_time_start := time.tick_now()
		for _ in 0 ..< bench_steps {
			rds.sim_integrate(&sim, rds.MAX_DT)
		}
		iter_duration_sec: f64 = time.duration_seconds(time.tick_since(iter_time_start))
		result.width, result.height = sim.width, sim.height
		rds.sim_destroy(&sim)

		if !(iter_duration_sec > 0 && iter_duration_sec <= math.F64_MAX) {
			panic("Invalid benchmark integration duration")
		}
		mcups := 1e-6 * f64(result.width * result.height * bench_steps) / iter_duration_sec
		if !(mcups > 0 && mcups <= math.F64_MAX) {
			panic("Invalid benchmark throughput")
		}
		if _, err := append(&samples, mcups); err != nil {
			panic("Could not store benchmark sample")
		}

		n := len(samples)
		elapsed_sec := time.duration_seconds(time.tick_since(bench_start_time))
		if !(elapsed_sec > 0 && elapsed_sec <= math.F64_MAX) {
			panic("Invalid benchmark sampling duration")
		}
		ready := n >= BENCH_MIN_SAMPLES && elapsed_sec >= BENCH_MIN_SECONDS
		if elapsed_sec < BENCH_MAX_SECONDS && !(ready && (n - BENCH_MIN_SAMPLES) % BENCH_CHECK_EVERY == 0) {
			continue
		}

		median := cmn.median_in_place(samples[:])
		result.mcups.median = median
		k := median_interval_rank(n)
		if k > 0 {
			lower, upper := samples[k - 1], samples[n - k]
			result.has_interval = true
			result.mcups.ci = {lower, upper}
			result.converged =
				ready &&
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
	// Fixed dt and logical cell count give every sample the same positive scale.
	scale := 1e6 * result.dt / f64(result.width * result.height)
	result.p = {result.mcups.median * scale, result.mcups.mad * scale, result.mcups.ci * scale}
	report(dims, result)
	return result
}

report :: proc(dims: cmn.Grid_Dimensions, result: Benchmark_Result) {
	fmt.printfln(
		"%s (%dx%d), %d samples in %.3f s, converged=%t",
		reflect.enum_string(dims),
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
	record := parse_record_options(os.args)
	results: [8]Benchmark_Result
	results[0] = benchmark(.Square_32, 2048, 8192)
	results[1] = benchmark(.Square_64, 512, 2048)
	results[2] = benchmark(.Square_256, 32, 128)
	results[3] = benchmark(.Square_384, 16, 64)
	results[4] = benchmark(.Square_960, 4, 12)
	results[5] = benchmark(.Square_1536, 2, 5)
	results[6] = benchmark(.Landscape_2048, 2, 5)
	results[7] = benchmark(.Landscape_3840, 1, 2)

	if record.path != "" {
		write_batch(record, results[:])
	}
}
