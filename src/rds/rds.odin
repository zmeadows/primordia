package rds

@(require) import cmn "primordia:common"

import "core:mem"
import "core:time"

MAX_DT: f32 : 0.5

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
	A, B, A_next, B_next: []f32, // data storage
	D_A, D_B, f, k:       f32, // simulation parameters
	width, height:        int, // grid dimensions
}

sim_create :: proc(
	settings: Reaction_Diffusion_Settings = REACTION_DIFFUSION_SETTINGS_DEFAULT,
) -> Reaction_Diffusion_Sim {
	dims := cmn.extract_dimensions(settings.dims)
	W := dims[0]
	H := dims[1]
	N := W * H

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
		A      = alloc_f32_array(N),
		B      = alloc_f32_array(N),
		A_next = alloc_f32_array(N),
		B_next = alloc_f32_array(N),
		D_A    = S * S,
		D_B    = S * S / R,
		f      = F,
		k      = K,
		width  = W,
		height = H,
	}

	apply_fn := extract_initial_condition(settings.init)
	apply_fn(sim.width, sim.height, sim.A, sim.B)

	for i in 0 ..< len(sim.A) {
		Ai := sim.A[i]
		Bi := sim.B[i]

		if !(Ai >= 0 && Ai <= 1) {
			panic(#procedure + ": invalid initial conditions for A encountered.")
		}

		if !(Bi >= 0 && Bi <= 1) {
			panic(#procedure + ": invalid initial conditions for B encountered.")
		}
	}

	return sim
}

sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	delete(sim.A)
	delete(sim.B)
	delete(sim.A_next)
	delete(sim.B_next)
}

@(fast_math = {.Allow_Reassoc, .Allow_Contract, .Allow_Reciprocal, .No_Signed_Zeros})
sim_integrate :: #force_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, dt: f32) {
	// TODO[@zmeadows][P0]: first optimization: weighted difference method from ref impl
	mehrstellen_stencil :: #force_inline proc "contextless" (M: []f32, i, ix, iy, W, H: int) -> f32 {
		L: f32 = 0.

		L += 5e-2 * M[cmn.flatten(ix - 1, iy - 1, W, H)]
		L += 0.2 * M[cmn.flatten(ix, iy - 1, W, H)]
		L += 5e-2 * M[cmn.flatten(ix + 1, iy - 1, W, H)]

		L += 0.2 * M[cmn.flatten(ix - 1, iy, W, H)]
		L += -1 * M[i]
		L += 0.2 * M[cmn.flatten(ix + 1, iy, W, H)]

		L += 5e-2 * M[cmn.flatten(ix - 1, iy + 1, W, H)]
		L += 0.2 * M[cmn.flatten(ix, iy + 1, W, H)]
		L += 5e-2 * M[cmn.flatten(ix + 1, iy + 1, W, H)]

		return L
	}

	W := sim.width
	H := sim.height
	N := W * H

	A := sim.A
	B := sim.B

	for i in 0 ..< N {
		ix := i % W
		iy := i / W

		LA: f32 = mehrstellen_stencil(A, i, ix, iy, W, H)
		LB: f32 = mehrstellen_stencil(B, i, ix, iy, W, H)

		Ai, Bi := A[i], B[i]
		sim.A_next[i] = Ai + (sim.D_A * LA - Ai * Bi * Bi + sim.f * (1. - Ai)) * dt
		sim.B_next[i] = Bi + (sim.D_B * LB + Ai * Bi * Bi - (sim.k + sim.f) * Bi) * dt
	}

	sim.A, sim.A_next = sim.A_next, sim.A
	sim.B, sim.B_next = sim.B_next, sim.B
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

// CONTRACT: return value treated as read-only
sim_pixels :: proc(sim: ^Reaction_Diffusion_Sim) -> [^]f32 {
	return raw_data(sim.B)
}

// TODO[@zmeadows][P2]: If we let other sim parameters vary over space/time, they should be included in this struct
Reaction_Diffusion_Cell :: struct {
	A, B: f32,
}

sim_get_cell :: #force_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, x, y: int) -> Reaction_Diffusion_Cell {
	i := cmn.flatten(x, y, sim.width, sim.height)
	return Reaction_Diffusion_Cell{A = sim.A[i], B = sim.B[i]}
}

// TODO[@zmeadows][P0]: use this (or another opaque accessor) elsewhere in code (e.g. tests)
sim_get_cell_flat :: #force_inline proc "contextless" (
	sim: ^Reaction_Diffusion_Sim,
	i: int,
) -> Reaction_Diffusion_Cell {
	return Reaction_Diffusion_Cell{A = sim.A[i], B = sim.B[i]}
}

// CONTRACT: input slices are the correct size for simulation grid dimensions
sim_copy_state :: proc(sim: ^Reaction_Diffusion_Sim, dst_A, dst_B: []f32) {
	// TODO[@zmeadows][P1]: ensure dst_A/dst_B don't overlap each other or sim A/B storage
	N := sim.width * sim.height

	if len(dst_A) != N || len(dst_B) != N {
		panic(#procedure + ": invalid-length input buffer(s)")
	}

	copy(dst_A, sim.A)
	copy(dst_B, sim.B)
}
