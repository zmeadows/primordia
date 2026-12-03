package main

import "primordia:rds"

import "core:fmt"
import "core:time"

main :: proc() {
	WARMUP_STEPS :: 1000
	BENCHMARK_STEPS :: 20000

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create({256, 256})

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
