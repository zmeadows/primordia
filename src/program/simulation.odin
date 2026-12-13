package program

import "core:math"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

// Owns the GPU state and its integration timer. Settings are the applied
// creation values, including the original seed. Only completed batches
// contribute to steps and time.
Simulation_Instance :: struct {
	gpu:         rds_gpu.Reaction_Diffusion_Sim,
	settings:    rds.Reaction_Diffusion_Settings,
	schedule:    Integration_Schedule,
	dt:          f32,
	steps:       int,
	anchor_step: int,
	anchor_time: f64,
}

// Count nominal steps from the last requested endpoint. For interactive
// playback the origin remains zero throughout the simulation.
simulated_time :: proc(sim: ^Simulation_Instance) -> f64 {
	return sim.anchor_time + f64(sim.steps - sim.anchor_step) * f64(sim.dt)
}

@(require_results)
simulation_create :: proc(
	settings: rds.Reaction_Diffusion_Settings,
) -> (
	instance: Simulation_Instance,
	problem: cstring,
) {
	instance.settings = settings
	ok: bool
	instance.gpu, ok = rds_gpu.sim_create(settings)
	if !ok do return {}, explain_simulation_failure(settings)

	// Forward Euler with the nine-point stencil is stable for diffusion alone
	// up to dt = 1.25 / D, where D is the larger diffusion coefficient. The
	// reaction rates, up to about 1 for concentrations in [0, 1], narrow this
	// when D is small: dt = 1 diverged at D = 1 with zero feed and kill rates.
	// This keeps the linearized step stable for reaction rates up to 2 + 0.4 D,
	// tends to 80% of the diffusion bound as D grows, and needs no floor without
	// diffusion. It was tested on the presets and guarantees neither nonlinear
	// stability nor accuracy.
	instance.dt = 1 / (1 + max(instance.gpu.D_A, instance.gpu.D_B))
	// A subnormal step can flush to zero on the GPU while the clock advances.
	if !(math.F32_MIN <= instance.dt && instance.dt <= math.F32_MAX) {
		rds_gpu.sim_destroy(&instance.gpu)
		return {}, "Diffusion gives an unsupported Euler timestep. Reduce s to obtain a normal FP32 step."
	}
	instance.schedule, ok = integration_schedule_create()
	if !ok {
		rds_gpu.sim_destroy(&instance.gpu)
		return {}, "Could not create the GPU integration timer."
	}
	return instance, nil
}

// Explains a failed simulation creation where the settings identify the cause.
explain_simulation_failure :: proc(settings: rds.Reaction_Diffusion_Settings) -> cstring {
	if !rds.valid_grid_dimensions(settings.dims) {
		return(
			"Invalid grid dimensions: each axis needs at least 3 cells and the cell count must fit in a signed integer." \
		)
	}
	if _, _, ok := rds.extract_diffusion_params(settings.diffusion); !ok {
		return(
			"Invalid diffusion parameters: r must be positive, s nonnegative, and both diffusion coefficients finite." \
		)
	}
	if _, _, ok := rds.extract_feed_kill_rates(settings.fk); !ok {
		return "Invalid reaction rates: f and k must be finite and nonnegative."
	}

	// Telling whether the initial condition rejected the settings would need
	// another initialization, which would not show that it supports this grid.
	return "Could not create the simulation. The initial condition or the GPU solver may not support these settings."
}

// Complete outstanding work first so the copied texture and clock agree.
// Wall-time demand and timing measurements belong to the original schedule.
@(require_results)
simulation_clone :: proc(source: ^Simulation_Instance) -> (instance: Simulation_Instance, ok: bool) {
	if source.schedule.batch_steps != 0 do panic("Cannot clone an outstanding batch")
	instance.gpu, ok = rds_gpu.sim_clone(&source.gpu)
	if !ok do return {}, false
	instance.schedule, ok = integration_schedule_create()
	if !ok {
		rds_gpu.sim_destroy(&instance.gpu)
		return {}, false
	}
	instance.settings = source.settings
	instance.dt = source.dt
	instance.steps = source.steps
	instance.anchor_step = source.anchor_step
	instance.anchor_time = source.anchor_time
	return instance, true
}

simulation_destroy :: proc(sim: ^Simulation_Instance) {
	integration_schedule_destroy(&sim.schedule)
	rds_gpu.sim_destroy(&sim.gpu)
	sim^ = {}
}
