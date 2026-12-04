package main

import cmn "primordia:common"
import "primordia:rds"

import "core:fmt"
import "core:reflect"
import "core:time"

// TODO[@zmeadows][P0]: switch profiler to run benchmark executable (just profile then takes sim arg)
// TODO[@zmeadows][P0]: robust (untimed) stdout for each benchmark (grid dimensions, whatever)

// TODO[@zmeadows][P1]: Add a way to cache/compare against some history/baseline of benchmark results

BENCH_SIM_SETTINGS :: rds.Reaction_Diffusion_Settings {
	diffusion = .A_Double,
	fk        = .Coral,
	dims      = .Square_384,
	init      = .Boundary_Seeds,
}

benchmark :: #force_inline proc(dims: cmn.Grid_Dimensions, warmup_steps, bench_steps: int, wall_clock_sec: f64) {
	bench_start_time := time.tick_now()
	results := make([dynamic]f64, 0, 256)
	defer delete(results)

	for {
		settings := BENCH_SIM_SETTINGS
		settings.dims = dims
		sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
		defer rds.sim_destroy(&sim)

		for _ in 0 ..< warmup_steps {
			rds.sim_integrate(&sim, rds.MAX_DT)
		}

		iter_time_start := time.tick_now()
		for _ in 0 ..< bench_steps {
			rds.sim_integrate(&sim, rds.MAX_DT)
		}
		iter_duration_sec: f64 = time.duration_seconds(time.tick_since(iter_time_start))
		mcups := 1e-6 * f64(sim.width * sim.height * bench_steps) / iter_duration_sec

		append(&results, mcups)

		bench_duration_sec: f64 = time.duration_seconds(time.tick_since(bench_start_time))
		if bench_duration_sec >= wall_clock_sec {
			break
		}
	}

	median := cmn.median_in_place(results[:])
	mad := cmn.mad_in_place(results[:], median)
	label := reflect.enum_string(dims)

	fmt.printfln("%s: MCUPS = %.2f ± %.2f [%.2f%s]", label, median, mad, mad / median * 100., " %")
}

main :: proc() {
	benchmark(.Square_32, 2048, 8192, 5.)
	benchmark(.Square_64, 512, 2048, 5.)
	benchmark(.Square_256, 32, 128, 5.)
	benchmark(.Square_384, 16, 64, 5.)
	benchmark(.Square_960, 4, 12, 5.)
	benchmark(.Square_1536, 2, 5, 5.)
	benchmark(.Landscape_2048, 2, 5, 5.)
	benchmark(.Landscape_3840, 1, 2, 5.)
}
