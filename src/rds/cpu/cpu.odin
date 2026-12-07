package rds_cpu

@(require) import cmn "primordia:common"
@(require) import "primordia:rds"

import "core:mem"

alloc_f64_array :: #force_inline proc(n: int) -> []f64 {
	data, err := mem.make_aligned([]f64, n, 64)
	if err != .None {
		panic("out of memory.")
	}
	return data
}

Reaction_Diffusion_Sim :: struct #all_or_none {
	A, B, A_next, B_next:            []f64, // data storage (including halo)
	A_stage, B_stage:                []f64, // RK4 intermediate states (including halo)
	A_accumulator, B_accumulator:    []f64, // RK4 weighted derivative sums (halo unused)
	width_logical, height_logical:   int, // logical grid dimensions (independent of physical data layout)
	width_physical, height_physical: int, // physical array dimensions (including halo)
	N_logical, N_physical:           int,
	D_A, D_B, f, k:                  f64, // mathematical simulation parameters
}

logical_coords_to_physical_index :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	ix, iy: int,
) -> int {
	assert_contextless(0 <= ix && ix < sim.width_logical)
	assert_contextless(0 <= iy && iy < sim.height_logical)

	return (iy + 1) * sim.width_physical + (ix + 1)
}

// returns the half-open physical index range of a logical row
logical_row_to_physical_span :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	irow: int,
) -> (
	int,
	int,
) {
	assert_contextless(0 <= irow && irow < sim.height_logical)

	physical_start_index := logical_coords_to_physical_index(sim, 0, irow)
	return physical_start_index, physical_start_index + sim.width_logical
}

// Refreshes the periodic halos of a pair of concentration arrays with the simulation's physical layout.
sim_halo_refresh :: proc "contextless" (sim: ^Reaction_Diffusion_Sim, #no_alias A: []f64, #no_alias B: []f64) {
	assert_contextless(len(A) == sim.N_physical)
	assert_contextless(len(B) == sim.N_physical)

	W := sim.width_physical
	H := sim.height_physical

	// Left and right halos.
	for irow in 1 ..< H - 1 {
		start := irow * W
		end := start + W - 1

		A[start] = A[end - 1]
		A[end] = A[start + 1]
		B[start] = B[end - 1]
		B[end] = B[start + 1]
	}

	// Top and bottom halos, including corners.
	bottom_logical := (H - 2) * W
	bottom_halo := (H - 1) * W

	cmn.copy_non_overlapping(A[:W], A[bottom_logical:bottom_logical + W])
	cmn.copy_non_overlapping(B[:W], B[bottom_logical:bottom_logical + W])
	cmn.copy_non_overlapping(A[bottom_halo:], A[W:2 * W])
	cmn.copy_non_overlapping(B[bottom_halo:], B[W:2 * W])
}

sim_create :: proc(settings: rds.Reaction_Diffusion_Settings) -> Reaction_Diffusion_Sim {
	dims := cmn.extract_dimensions(settings.dims)

	W_logical := dims[0]
	H_logical := dims[1]
	N_logical := W_logical * H_logical

	W_physical := W_logical + 2
	H_physical := H_logical + 2
	N_physical := W_physical * H_physical

	D_A, D_B := rds.extract_diffusion_params(settings.diffusion)

	rates := rds.extract_feed_kill_rates(settings.fk)
	F := rates[0]
	K := rates[1]

	sim := Reaction_Diffusion_Sim {
		A               = alloc_f64_array(N_physical),
		B               = alloc_f64_array(N_physical),
		A_next          = alloc_f64_array(N_physical),
		B_next          = alloc_f64_array(N_physical),
		A_stage         = alloc_f64_array(N_physical),
		B_stage         = alloc_f64_array(N_physical),
		A_accumulator   = alloc_f64_array(N_physical),
		B_accumulator   = alloc_f64_array(N_physical),
		D_A             = D_A,
		D_B             = D_B,
		f               = F,
		k               = K,
		width_logical   = W_logical,
		height_logical  = H_logical,
		width_physical  = W_physical,
		height_physical = H_physical,
		N_logical       = N_logical,
		N_physical      = N_physical,
	}

	// temporary non-halo arrays to hold initial state
	A_init := make([]f64, N_logical)
	B_init := make([]f64, N_logical)
	defer delete(A_init)
	defer delete(B_init)

	rds.apply_initial_condition(settings.init, sim.width_logical, sim.height_logical, A_init, B_init)

	sim_write_state(&sim, A_init, B_init)

	return sim
}

sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	delete(sim.A)
	delete(sim.B)
	delete(sim.A_next)
	delete(sim.B_next)
	delete(sim.A_stage)
	delete(sim.B_stage)
	delete(sim.A_accumulator)
	delete(sim.B_accumulator)
}

sim_integrate_euler :: #force_no_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, dt: f64) {
	sim_integrate_euler_kernel(
		sim.A,
		sim.B,
		sim.A_next,
		sim.B_next,
		sim.width_logical,
		sim.height_logical,
		sim.width_physical,
		sim.D_A,
		sim.D_B,
		sim.f,
		sim.k,
		dt,
	)

	sim.A, sim.A_next = sim.A_next, sim.A
	sim.B, sim.B_next = sim.B_next, sim.B

	sim_halo_refresh(sim, sim.A, sim.B)
}

// Preserve the rounding of the written expressions in the CPU reference.
@(fast_math = {})
sim_integrate_euler_kernel :: #force_inline proc "contextless" (
	#no_alias A: []f64,
	#no_alias B: []f64,
	#no_alias A_next: []f64,
	#no_alias B_next: []f64,
	W_logical, H_logical, W_physical: int,
	D_A, D_B, f, k, dt: f64,
) {
	for irow_logical in 0 ..< H_logical {
		start_physical := (irow_logical + 1) * W_physical + 1
		end_physical := start_physical + W_logical

		for i_physical in start_physical ..< end_physical {
			dA_dt, dB_dt := gray_scott_rhs(A, B, i_physical, W_physical, D_A, D_B, f, k)

			A_next[i_physical] = A[i_physical] + dA_dt * dt
			B_next[i_physical] = B[i_physical] + dB_dt * dt
		}
	}
}

// Classical fourth-order Runge-Kutta step for the coupled state U = (A, B):
//
//     k1 = F(U), k2 = F(U + dt/2 k1), k3 = F(U + dt/2 k2), k4 = F(U + dt k3)
//     U_next = U + dt/6 (k1 + 2 k2 + 2 k3 + k4)
//
// Each pass evaluates one stage derivative, adds its weight to the accumulator, and builds the next stage state, so
// no derivative field is stored. Stage states alternate between the next and stage arrays because a pass reads the
// neighbors of its input while writing the following state. U stays intact until the final pass adds the accumulated
// increment to it in the accumulator, which then becomes the new state.
sim_integrate_rk4 :: #force_no_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, dt: f64) {
	half_dt := 0.5 * dt

	// Y1 = U + dt/2 k1
	sim_integrate_rk4_first_stage_kernel(
		sim.A,
		sim.B,
		sim.A_accumulator,
		sim.B_accumulator,
		sim.A_next,
		sim.B_next,
		sim.width_logical,
		sim.height_logical,
		sim.width_physical,
		sim.D_A,
		sim.D_B,
		sim.f,
		sim.k,
		half_dt,
	)
	sim_halo_refresh(sim, sim.A_next, sim.B_next)

	// Y2 = U + dt/2 k2
	sim_integrate_rk4_middle_stage_kernel(
		sim.A,
		sim.B,
		sim.A_next,
		sim.B_next,
		sim.A_accumulator,
		sim.B_accumulator,
		sim.A_stage,
		sim.B_stage,
		sim.width_logical,
		sim.height_logical,
		sim.width_physical,
		sim.D_A,
		sim.D_B,
		sim.f,
		sim.k,
		half_dt,
	)
	sim_halo_refresh(sim, sim.A_stage, sim.B_stage)

	// Y3 = U + dt k3
	sim_integrate_rk4_middle_stage_kernel(
		sim.A,
		sim.B,
		sim.A_stage,
		sim.B_stage,
		sim.A_accumulator,
		sim.B_accumulator,
		sim.A_next,
		sim.B_next,
		sim.width_logical,
		sim.height_logical,
		sim.width_physical,
		sim.D_A,
		sim.D_B,
		sim.f,
		sim.k,
		dt,
	)
	sim_halo_refresh(sim, sim.A_next, sim.B_next)

	// U_next = U + dt/6 (k1 + 2 k2 + 2 k3 + k4)
	sim_integrate_rk4_final_stage_kernel(
		sim.A,
		sim.B,
		sim.A_next,
		sim.B_next,
		sim.A_accumulator,
		sim.B_accumulator,
		sim.width_logical,
		sim.height_logical,
		sim.width_physical,
		sim.D_A,
		sim.D_B,
		sim.f,
		sim.k,
		dt,
	)

	sim.A, sim.A_accumulator = sim.A_accumulator, sim.A
	sim.B, sim.B_accumulator = sim.B_accumulator, sim.B

	sim_halo_refresh(sim, sim.A, sim.B)
}

// Starts the accumulator at k1 = F(U) and builds the stage state U + stage_dt k1.
// Preserve the rounding of the written expressions in the CPU reference.
@(fast_math = {})
sim_integrate_rk4_first_stage_kernel :: #force_inline proc "contextless" (
	#no_alias A: []f64,
	#no_alias B: []f64,
	#no_alias A_accumulator: []f64,
	#no_alias B_accumulator: []f64,
	#no_alias A_next_stage: []f64,
	#no_alias B_next_stage: []f64,
	W_logical, H_logical, W_physical: int,
	D_A, D_B, f, k, stage_dt: f64,
) {
	for irow_logical in 0 ..< H_logical {
		start_physical := (irow_logical + 1) * W_physical + 1
		end_physical := start_physical + W_logical

		for i_physical in start_physical ..< end_physical {
			dA_dt, dB_dt := gray_scott_rhs(A, B, i_physical, W_physical, D_A, D_B, f, k)

			A_accumulator[i_physical] = dA_dt
			B_accumulator[i_physical] = dB_dt

			A_next_stage[i_physical] = A[i_physical] + dA_dt * stage_dt
			B_next_stage[i_physical] = B[i_physical] + dB_dt * stage_dt
		}
	}
}

// Adds 2 F(Y) to the accumulator and builds the stage state U + stage_dt F(Y), where U is (A, B) and Y is the
// current stage state.
// Preserve the rounding of the written expressions in the CPU reference.
@(fast_math = {})
sim_integrate_rk4_middle_stage_kernel :: #force_inline proc "contextless" (
	#no_alias A: []f64,
	#no_alias B: []f64,
	#no_alias A_stage: []f64,
	#no_alias B_stage: []f64,
	#no_alias A_accumulator: []f64,
	#no_alias B_accumulator: []f64,
	#no_alias A_next_stage: []f64,
	#no_alias B_next_stage: []f64,
	W_logical, H_logical, W_physical: int,
	D_A, D_B, f, k, stage_dt: f64,
) {
	for irow_logical in 0 ..< H_logical {
		start_physical := (irow_logical + 1) * W_physical + 1
		end_physical := start_physical + W_logical

		for i_physical in start_physical ..< end_physical {
			dA_dt, dB_dt := gray_scott_rhs(A_stage, B_stage, i_physical, W_physical, D_A, D_B, f, k)

			A_accumulator[i_physical] += 2 * dA_dt
			B_accumulator[i_physical] += 2 * dB_dt

			A_next_stage[i_physical] = A[i_physical] + dA_dt * stage_dt
			B_next_stage[i_physical] = B[i_physical] + dB_dt * stage_dt
		}
	}
}

// Adds k4 = F(Y3) to the accumulator and overwrites it with U + dt/6 (k1 + 2 k2 + 2 k3 + k4), where U is (A, B).
// Preserve the rounding of the written expressions in the CPU reference.
@(fast_math = {})
sim_integrate_rk4_final_stage_kernel :: #force_inline proc "contextless" (
	#no_alias A: []f64,
	#no_alias B: []f64,
	#no_alias A_stage: []f64,
	#no_alias B_stage: []f64,
	#no_alias A_accumulator: []f64,
	#no_alias B_accumulator: []f64,
	W_logical, H_logical, W_physical: int,
	D_A, D_B, f, k, dt: f64,
) {
	sixth_dt := dt / 6

	for irow_logical in 0 ..< H_logical {
		start_physical := (irow_logical + 1) * W_physical + 1
		end_physical := start_physical + W_logical

		for i_physical in start_physical ..< end_physical {
			dA_dt, dB_dt := gray_scott_rhs(A_stage, B_stage, i_physical, W_physical, D_A, D_B, f, k)

			A_accumulator[i_physical] = A[i_physical] + (A_accumulator[i_physical] + dA_dt) * sixth_dt
			B_accumulator[i_physical] = B[i_physical] + (B_accumulator[i_physical] + dB_dt) * sixth_dt
		}
	}
}

// Time derivatives of both concentrations at one physical cell, whose halo neighbors must be current.
// Preserve the rounding of the written expressions in the CPU reference.
@(fast_math = {})
gray_scott_rhs :: #force_inline proc "contextless" (
	A, B: []f64,
	i_physical, W_physical: int,
	D_A, D_B, f, k: f64,
) -> (
	dA_dt, dB_dt: f64,
) {
	@(fast_math = {})
	mehrstellen_stencil :: #force_inline proc "contextless" (M: []f64, i_physical, W_physical: int) -> f64 {
		four_C := 4 * M[i_physical]

		axial :=
			M[i_physical - W_physical] + M[i_physical - 1] + M[i_physical + 1] + M[i_physical + W_physical] - four_C

		diagonal :=
			M[i_physical - W_physical - 1] +
			M[i_physical - W_physical + 1] +
			M[i_physical + W_physical - 1] +
			M[i_physical + W_physical + 1] -
			four_C

		return 0.2 * axial + 0.05 * diagonal
	}

	LA := mehrstellen_stencil(A, i_physical, W_physical)
	LB := mehrstellen_stencil(B, i_physical, W_physical)

	Ai, Bi := A[i_physical], B[i_physical]

	dA_dt = D_A * LA - Ai * Bi * Bi + f * (1. - Ai)
	dB_dt = D_B * LB + Ai * Bi * Bi - (k + f) * Bi
	return
}

// Each output buffer holds N_logical concentrations in row-major order.
sim_read_state :: proc "contextless" (sim: ^Reaction_Diffusion_Sim, #no_alias A_out: []f64, #no_alias B_out: []f64) {
	assert_contextless(len(A_out) == sim.N_logical)
	assert_contextless(len(B_out) == sim.N_logical)

	for irow in 0 ..< sim.height_logical {
		from_start, from_end := logical_row_to_physical_span(sim, irow)
		to_start := irow * sim.width_logical
		to_end := to_start + sim.width_logical

		cmn.copy_non_overlapping(A_out[to_start:to_end], sim.A[from_start:from_end])
		cmn.copy_non_overlapping(B_out[to_start:to_end], sim.B[from_start:from_end])
	}
}

// Each input buffer holds N_logical concentrations in row-major order.
sim_write_state :: proc "contextless" (sim: ^Reaction_Diffusion_Sim, #no_alias A_in: []f64, #no_alias B_in: []f64) {
	assert_contextless(len(A_in) == sim.N_logical)
	assert_contextless(len(B_in) == sim.N_logical)

	for irow in 0 ..< sim.height_logical {
		to_start, to_end := logical_row_to_physical_span(sim, irow)
		from_start := irow * sim.width_logical
		from_end := from_start + sim.width_logical

		cmn.copy_non_overlapping(sim.A[to_start:to_end], A_in[from_start:from_end])
		cmn.copy_non_overlapping(sim.B[to_start:to_end], B_in[from_start:from_end])
	}

	sim_halo_refresh(sim, sim.A, sim.B)
}
