package main

import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import "core:fmt"
import "core:slice"
import "core:strings"

// The benchmark workloads, each a semi-discrete initial-value problem
// independent of the integrator that solves it: the Gray-Scott model with
// diffusion ratio r = 2, D_A = s^2 and D_B = s^2 / r, the nine-point
// Mehrstellen Laplacian on a periodic grid, and a frozen initial state
// (initial_states.odin). The spatial scale s is the number of grid cells per
// physical unit length, so a larger s resolves the same physical dynamics more
// finely and makes the system stiffer.
//
// Accuracy is compared over the horizon T = 16 at the checkpoints t = 1, 4, 16.
Workload :: struct {
	width, height: int,
	s:             int,
}

WORKLOADS :: [?]Workload {
	{256, 256, 1},
	{1024, 1024, 1},
	{3840, 2160, 1},
	{3840, 2160, 4},
	{3840, 2160, 8},
	{3840, 2160, 16},
}

// The model and discretization, as cache headers and history name them.
MODEL :: "gray_scott, nine-point mehrstellen laplacian, periodic"

COMPARISON_HORIZON :: 16.0
COMPARISON_CHECKPOINTS :: [?]f64{1, 4, 16}

// The canonical coefficients are the FP32 values the production GPU integrator
// uses. FP64 references promote these exact values rather than the decimal
// rates. The diffusion coefficients, s^2 and s^2 / 2, are exact in FP32.
DIFFUSION_RATIO :: 2
FEED_RATE: f32 : 0.0545
KILL_RATE: f32 : 0.062

workload_name :: proc(workload: Workload) -> string {
	return fmt.tprintf("%dx%d_s%d", workload.width, workload.height, workload.s)
}

workload_coefficients :: proc(workload: Workload) -> (D_A, D_B, f, k: f32) {
	s2 := f32(workload.s * workload.s)
	return s2, s2 / DIFFUSION_RATIO, FEED_RATE, KILL_RATE
}

// Creates the production GPU simulation of a workload in the trivial state
// A = 1, B = 0, for the caller to replace, with the resources of the RKC2
// capability. Fails unless the simulation represents the workload's
// dimensions and canonical coefficients exactly.
workload_gpu_sim_create :: proc(
	workload: Workload,
	rkc2_capability := rds_gpu.RKC2_Capability.None,
) -> rds_gpu.Reaction_Diffusion_Sim {
	name := workload_name(workload)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = DIFFUSION_RATIO, s = f64(workload.s)},
		fk = rds.Feed_Kill_Rate_Explicit{f = f64(FEED_RATE), k = f64(KILL_RATE)},
		dims = [2]int{workload.width, workload.height},
		// Initializers cannot receive the spatial scale.
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, 1)
			slice.fill(B, 0)
		},
	}
	sim, created := rds_gpu.sim_create(settings, rkc2_capability)
	if !created do fatal("Could not create the %s GPU simulation", name)

	// The shared model derives these; the workload must not change with it.
	D_A, D_B, f, k := workload_coefficients(workload)
	if sim.D_A != D_A || sim.D_B != D_B || sim.f != f || sim.k != k {
		fatal("GPU simulation coefficients differ from the %s workload", name)
	}
	if sim.width_logical != workload.width || sim.height_logical != workload.height {
		fatal("GPU simulation dimensions differ from the %s workload", name)
	}
	return sim
}

// Parses command arguments naming workloads, all by default, and --replace.
select_workloads :: proc(args: []string) -> (selected: [len(WORKLOADS)]bool, replace: bool) {
	for arg in args {
		if arg == "--replace" {
			replace = true
			continue
		}
		index := -1
		for workload, i in WORKLOADS {
			if arg == workload_name(workload) do index = i
		}
		if index < 0 {
			names := make([dynamic]string, context.temp_allocator)
			for workload in WORKLOADS do append(&names, workload_name(workload))
			fatal("Unknown workload %q. Workloads: %s", arg, strings.join(names[:], ", ", context.temp_allocator))
		}
		selected[index] = true
	}
	if !slice.contains(selected[:], true) do slice.fill(selected[:], true)
	return
}
