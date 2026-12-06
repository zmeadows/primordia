package rds_cpu

@(require) import cmn "primordia:common"
@(require) import "primordia:rds"

import "core:mem"
import "core:time"

MAX_DT: f32 : 0.5

alloc_f32_array :: #force_inline proc(n: int) -> []f32 {
	data, err := mem.make_aligned([]f32, n, 64)
	if err != .None {
		panic("out of memory.")
	}
	return data
}

Reaction_Diffusion_Sim :: struct #all_or_none {
	A, B, A_next, B_next:            []f32, // data storage (including halo)
	width_logical, height_logical:   int, // logical grid dimensions (independent of physical data layout)
	width_physical, height_physical: int, // physical array dimensions (including halo)
	N_logical, N_physical:           int,
	D_A, D_B, f, k:                  f32, // mathematical simulation parameters
}

logical_coords_to_physical_index :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	ix, iy: int,
) -> int {
	assert_contextless(0 <= ix && ix < sim.width_logical)
	assert_contextless(0 <= iy && iy < sim.height_logical)

	return (iy + 1) * sim.width_physical + (ix + 1)
}

logical_index_to_physical_index :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	i_logical: int,
) -> int {
	assert_contextless(0 <= i_logical && i_logical < sim.N_logical)

	iy := i_logical / sim.width_logical
	return iy * (sim.width_physical - sim.width_logical) + sim.width_physical + i_logical + 1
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

sim_halo_refresh :: proc "contextless" (sim: ^Reaction_Diffusion_Sim) {
	W := sim.width_physical
	H := sim.height_physical

	// Left and right halos.
	for irow in 1 ..< H - 1 {
		start := irow * W
		end := start + W - 1

		sim.A[start] = sim.A[end - 1]
		sim.A[end] = sim.A[start + 1]
		sim.B[start] = sim.B[end - 1]
		sim.B[end] = sim.B[start + 1]
	}

	// Top and bottom halos, including corners.
	bottom_logical := (H - 2) * W
	bottom_halo := (H - 1) * W

	cmn.copy_non_overlapping(sim.A[:W], sim.A[bottom_logical:bottom_logical + W])
	cmn.copy_non_overlapping(sim.B[:W], sim.B[bottom_logical:bottom_logical + W])
	cmn.copy_non_overlapping(sim.A[bottom_halo:], sim.A[W:2 * W])
	cmn.copy_non_overlapping(sim.B[bottom_halo:], sim.B[W:2 * W])
}

sim_create :: proc(
	settings: rds.Reaction_Diffusion_Settings = rds.REACTION_DIFFUSION_SETTINGS_DEFAULT,
) -> Reaction_Diffusion_Sim {
	dims := cmn.extract_dimensions(settings.dims)

	W_logical := dims[0]
	H_logical := dims[1]
	N_logical := W_logical * H_logical

	W_physical := W_logical + 2
	H_physical := H_logical + 2
	N_physical := W_physical * H_physical

	diffusion := rds.extract_diffusion_params(settings.diffusion)
	R := diffusion[0]
	S := diffusion[1]

	rates := rds.extract_feed_kill_rates(settings.fk)
	F := rates[0]
	K := rates[1]

	sim := Reaction_Diffusion_Sim {
		A               = alloc_f32_array(N_physical),
		B               = alloc_f32_array(N_physical),
		A_next          = alloc_f32_array(N_physical),
		B_next          = alloc_f32_array(N_physical),
		D_A             = S * S,
		D_B             = S * S / R,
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
	A_init := make([]f32, N_logical)
	B_init := make([]f32, N_logical)
	defer delete(A_init)
	defer delete(B_init)

	apply_fn := rds.extract_initial_condition(settings.init)
	apply_fn(sim.width_logical, sim.height_logical, A_init, B_init)

	for i in 0 ..< N_logical {
		Ai := A_init[i]
		Bi := B_init[i]

		if !(Ai >= 0 && Ai <= 1) {
			panic(#procedure + ": invalid initial conditions for A encountered.")
		}

		if !(Bi >= 0 && Bi <= 1) {
			panic(#procedure + ": invalid initial conditions for B encountered.")
		}
	}

	for irow in 0 ..< H_logical {
		start_logical := irow * W_logical
		end_logical := start_logical + W_logical

		start_physical, end_physical := logical_row_to_physical_span(&sim, irow)

		cmn.copy_non_overlapping(sim.A[start_physical:end_physical], A_init[start_logical:end_logical])
		cmn.copy_non_overlapping(sim.B[start_physical:end_physical], B_init[start_logical:end_logical])
	}

	sim_halo_refresh(&sim)

	return sim
}

sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	delete(sim.A)
	delete(sim.B)
	delete(sim.A_next)
	delete(sim.B_next)
}

sim_integrate :: #force_no_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, dt: f32) {
	sim_integrate_kernel(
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

	sim_halo_refresh(sim)
}

@(fast_math = {.Allow_Reassoc, .Allow_Contract, .Allow_Reciprocal, .No_Signed_Zeros})
sim_integrate_kernel :: #force_inline proc "contextless" (
	#no_alias A: []f32,
	#no_alias B: []f32,
	#no_alias A_next: []f32,
	#no_alias B_next: []f32,
	W_logical, H_logical, W_physical: int,
	D_A, D_B, f, k, dt: f32,
) {
	mehrstellen_stencil :: #force_inline proc "contextless" (M: []f32, i_physical, W_physical: int) -> f32 {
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

	for irow_logical in 0 ..< H_logical {
		start_physical := (irow_logical + 1) * W_physical + 1
		end_physical := start_physical + W_logical

		for i_physical in start_physical ..< end_physical {
			LA := mehrstellen_stencil(A, i_physical, W_physical)
			LB := mehrstellen_stencil(B, i_physical, W_physical)

			Ai, Bi := A[i_physical], B[i_physical]

			A_next[i_physical] = Ai + (D_A * LA - Ai * Bi * Bi + f * (1. - Ai)) * dt
			B_next[i_physical] = Bi + (D_B * LB + Ai * Bi * Bi - (k + f) * Bi) * dt
		}
	}
}

sim_update_budgeted :: proc(sim: ^Reaction_Diffusion_Sim, budget: time.Duration) -> int {
	start := time.tick_now()
	steps := 0

	for time.tick_since(start) < budget {
		sim_integrate(sim, MAX_DT)
		steps += 1
	}

	return steps
}

// TODO[@zmeadows][P1]: allow alternate visualization options (e.g. sqrt(B), log(A))
// CONTRACT: Result is borrowed read-only data, valid only until the next call to sim_pixels
sim_retrieve_pixels :: proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	#no_alias Abuf: []f32,
	#no_alias Bbuf: []f32,
) {
	for irow in 0 ..< sim.height_logical {
		from_start, from_end := logical_row_to_physical_span(sim, irow)
		to_start := irow * sim.width_logical
		to_end := to_start + sim.width_logical
		cmn.copy_non_overlapping(Abuf[to_start:to_end], sim.A[from_start:from_end])
		cmn.copy_non_overlapping(Bbuf[to_start:to_end], sim.B[from_start:from_end])
	}
}

cell_from_logical_index :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	i_logical: int,
) -> rds.Reaction_Diffusion_Cell {
	assert_contextless(0 <= i_logical && i_logical <= sim.N_logical)

	i_physical := logical_index_to_physical_index(sim, i_logical)
	return rds.Reaction_Diffusion_Cell{A = sim.A[i_physical], B = sim.B[i_physical]}
}
