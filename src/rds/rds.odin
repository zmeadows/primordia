package rds

@(require) import cmn "primordia:common"

import "core:mem"
import "core:time"

MAX_DT: f32 : 0.5

// TODO[@zmeadows][P1]: speed improvement with non-aliasing versions of copy?

Diffusion_Preset :: enum u8 {
	Null,
	Equal,
	A_Double,
	A_Double_Slow,
	A_Triple,
	B_Double,
}

Diffusion_Explicit :: struct {
	r: f32,
	s: f32,
}

Diffusion_Parameters :: union {
	Diffusion_Explicit,
	Diffusion_Preset,
}

extract_diffusion_params :: proc(params: Diffusion_Parameters) -> [2]f32 {
	@(rodata, static)
	DIFFUSION_PARAM_PRESET_VALUES := [Diffusion_Preset][2]f32 {
		.Null          = {1.0, 0.0},
		.Equal         = {1.0, 1.0},
		.A_Double      = {2.0, 1.0},
		.A_Double_Slow = {2.0, 0.5},
		.A_Triple      = {3.0, 1.0},
		.B_Double      = {0.5, 0.5},
	}

	switch p in params {
	case Diffusion_Explicit:
		// TODO[@zmeadows][P2]: validate non NaN, etc
		if p.r <= 0 do panic(#procedure + ": invalid diffusion parameter p encountered")
		if p.s < 0 do panic(#procedure + ": invalid diffusion parameter s encountered")

		return {p.r, p.s}

	case Diffusion_Preset:
		return DIFFUSION_PARAM_PRESET_VALUES[p]
	}

	unreachable()
}

Feed_Kill_Rate_Preset :: enum u8 {
	Null,
	Mitosis,
	Coral,
	Spots,
	Worms,
	Spirals,
}

Feed_Kill_Rate_Explicit :: struct {
	f: f32, // feed rate
	k: f32, // kill rate
}

Feed_Kill_Rates :: union {
	Feed_Kill_Rate_Explicit,
	Feed_Kill_Rate_Preset,
}

extract_feed_kill_rates :: proc(rates: Feed_Kill_Rates) -> [2]f32 {
	@(rodata, static) // NOTE: these may not work perfectly outside r = 2
	FEED_KILL_RATE_PRESET_VALUES := [Feed_Kill_Rate_Preset][2]f32 {
		.Null    = {0., 0.},
		.Mitosis = {0.0367, 0.0649},
		.Coral   = {0.0545, 0.0620},
		.Spots   = {0.0300, 0.0620},
		.Worms   = {0.0580, 0.0650},
		.Spirals = {0.0180, 0.0510},
	}

	switch r in rates {
	case Feed_Kill_Rate_Explicit:
		// TODO[@zmeadows][P2]: validate non NaN, etc
		if r.f < 0 do panic(#procedure + ": invalid diffusion parameter f encountered")
		if r.k < 0 do panic(#procedure + ": invalid diffusion parameter k encountered")
		return {r.f, r.k}

	case Feed_Kill_Rate_Preset:
		return FEED_KILL_RATE_PRESET_VALUES[r]
	}

	unreachable()
}

// TODO[@zmeadows][P1]: validate explicit inputs when given, replace invalid inputs with known good defaults
Reaction_Diffusion_Settings :: struct #all_or_none {
	diffusion: Diffusion_Parameters,
	fk:        Feed_Kill_Rates,
	init:      Reaction_Diffusion_InitCond,
	dims:      cmn.Grid_Dimensions,
	// NOTE: D_A = s^2, D_B = s^2 / r => r = D_A / D_B
}

Reaction_Diffusion_Sim :: struct #all_or_none {
	A, B, A_next, B_next:            []f32, // data storage (including halo)
	pixels:                          []f32, // pixel buffer for GPU (logical dimensions, no halo)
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
	settings: Reaction_Diffusion_Settings = REACTION_DIFFUSION_SETTINGS_DEFAULT,
) -> Reaction_Diffusion_Sim {
	dims := cmn.extract_dimensions(settings.dims)

	W_logical := dims[0]
	H_logical := dims[1]
	N_logical := W_logical * H_logical

	W_physical := W_logical + 2
	H_physical := H_logical + 2
	N_physical := W_physical * H_physical

	diffusion := extract_diffusion_params(settings.diffusion)
	R := diffusion[0]
	S := diffusion[1]

	rates := extract_feed_kill_rates(settings.fk)
	F := rates[0]
	K := rates[1]

	alloc_f32_array :: proc(n: int) -> []f32 {
		data, err := mem.make_aligned([]f32, n, 64)
		if err != .None {
			panic("out of memory.")
		}
		return data
	}

	sim := Reaction_Diffusion_Sim {
		A               = alloc_f32_array(N_physical),
		B               = alloc_f32_array(N_physical),
		A_next          = alloc_f32_array(N_physical),
		B_next          = alloc_f32_array(N_physical),
		pixels          = alloc_f32_array(N_logical),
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

	apply_fn := extract_initial_condition(settings.init)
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
	delete(sim.pixels)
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
sim_pixels :: proc(sim: ^Reaction_Diffusion_Sim) -> [^]f32 {
	for irow in 0 ..< sim.height_logical {
		from_start, from_end := logical_row_to_physical_span(sim, irow)
		to_start := irow * sim.width_logical
		to_end := to_start + sim.width_logical
		cmn.copy_non_overlapping(sim.pixels[to_start:to_end], sim.B[from_start:from_end])
	}

	return raw_data(sim.pixels)
}

// TODO[@zmeadows][P2]: If we let other sim parameters vary over space/time, they should be included in this struct
Reaction_Diffusion_Cell :: struct {
	A, B: f32,
}

cell_from_logical_index :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	i_logical: int,
) -> Reaction_Diffusion_Cell {
	assert_contextless(0 <= i_logical && i_logical <= sim.N_logical)

	i_physical := logical_index_to_physical_index(sim, i_logical)
	return Reaction_Diffusion_Cell{A = sim.A[i_physical], B = sim.B[i_physical]}
}
