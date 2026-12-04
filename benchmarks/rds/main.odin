package main

import "primordia:rds"

import "core:fmt"
import "core:time"

// TODO[@zmeadows][P0]: switch profiler to run benchmark executable
// TODO[@zmeadows][P0]: pin to single specific p-core (until multi-threading is involved)
// TODO[@zmeadows][P0]: robust output for each benchmark (grid dimensions, whatever)
// TODO[@zmeadows][P0]: multiple measurements, report median/statistics
// TODO[@zmeadows][P0]: define benchmark preset here (so benchmark results don't change if default preset changes)
// TODO[@zmeadows][P0]: add multiple grid sizes (up to 4k)

// TODO[@zmeadows][P1]: Add a way to cache/compare against some history/baseline of benchmark results


main :: proc() {
	WARMUP_STEPS :: 1000
	BENCHMARK_STEPS :: 20000

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create()
	defer rds.sim_destroy(&sim)

	for _ in 0 ..< WARMUP_STEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)
	}

	time_start := time.tick_now()

	for _ in 0 ..< BENCHMARK_STEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)
	}

	time_elapsed_sec: f64 = time.duration_seconds(time.tick_since(time_start))
	MCUPS := 1e-6 * f64(sim.width * sim.height * BENCHMARK_STEPS) / time_elapsed_sec
	P := f64(BENCHMARK_STEPS * rds.MAX_DT) / time_elapsed_sec

	fmt.printf("MCUPS: %.2f\nP: %.2f\n", MCUPS, P)
}
