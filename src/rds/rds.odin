package rds

@(require) import cmn "primordia:common"

import "core:math"
import "core:mem"
import "core:slice"

// TODO[@zmeadows][P2]: will disappear after separate simulation / rendering threads implemented
MAX_DT: f32 : 0.25
WALL_TIME_SF: f32 : MAX_DT * 3000.

Feed_Kill_Rate_Preset :: enum u8 {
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

extract_feed_kill_rates :: proc "contextless" (rates: Feed_Kill_Rates) -> [2]f32 {
	@(rodata, static) // NOTE: these may not work perfectly outside r = 2
	FEED_KILL_RATE_PRESET_VALUES := [Feed_Kill_Rate_Preset][2]f32 {
		.Mitosis = {0.0367, 0.0649},
		.Coral   = {0.0545, 0.0620},
		.Spots   = {0.0300, 0.0620},
		.Worms   = {0.0580, 0.0650},
		.Spirals = {0.0180, 0.0510},
	}

	switch r in rates {
	case Feed_Kill_Rate_Explicit:
		return {r.f, r.k}
	case Feed_Kill_Rate_Preset:
		return FEED_KILL_RATE_PRESET_VALUES[r]
	}

	unreachable()
}

Grid_Dimensions :: enum {
	Square_256,
	Square_384,
	Square_576,
	Square_768,
	Square_960,
	Square_1152,
	Square_1440,
	Square_1536,
	Square_1920,
	Square_2304,
	Square_2688,
	Square_2880,
	Landscape_384,
	Landscape_512,
	Landscape_768,
	Landscape_1024,
	Landscape_1280,
	Landscape_1536,
	Landscape_1920,
	Landscape_2048,
	Landscape_2560,
	Landscape_3072,
	Landscape_3584,
	Landscape_3840,
}

extract_dimensions :: proc(res: Grid_Dimensions) -> [2]int {
	@(static, rodata)
	RESOLUTION_DIMENSIONS := [Grid_Dimensions][2]int {
		.Square_256     = {256, 256},
		.Square_384     = {384, 384},
		.Square_576     = {576, 576},
		.Square_768     = {768, 768},
		.Square_960     = {960, 960},
		.Square_1152    = {1152, 1152},
		.Square_1440    = {1440, 1440},
		.Square_1536    = {1536, 1536},
		.Square_1920    = {1920, 1920},
		.Square_2304    = {2304, 2304},
		.Square_2688    = {2688, 2688},
		.Square_2880    = {2880, 2880},
		.Landscape_384  = {384, 216},
		.Landscape_512  = {512, 288},
		.Landscape_768  = {768, 432},
		.Landscape_1024 = {1024, 576},
		.Landscape_1280 = {1280, 720},
		.Landscape_1536 = {1536, 864},
		.Landscape_1920 = {1920, 1080},
		.Landscape_2048 = {2048, 1152},
		.Landscape_2560 = {2560, 1440},
		.Landscape_3072 = {3072, 1728},
		.Landscape_3584 = {3584, 2016},
		.Landscape_3840 = {3840, 2160},
	}

	return RESOLUTION_DIMENSIONS[res]
}

InitCond_Apply_Fn :: proc(w, h: int, A, B: []f32)

InitCond_Preset :: enum u8 {
	Homogeneous_Trivial,
	Homogeneous_NonTrivial,
	SingleSquare_Small,
	SingleSquare_Medium,
	SingleSquare_Large,
}

Reaction_Diffusion_InitCond :: union {
	InitCond_Preset,
	InitCond_Apply_Fn,
}

extract_initial_condition :: proc(init_cond: Reaction_Diffusion_InitCond) -> InitCond_Apply_Fn {
	make_square_apply_fn :: proc($RATIO: f32) -> InitCond_Apply_Fn {
		apply :: proc(w, h: int, A, B: []f32) {
			blob_width := int(RATIO * f32(min(w, h)))

			start_index_x := int(w / 2 - blob_width / 2)
			end_index_x := int(w / 2 + blob_width / 2 - 1)

			start_index_y := int(h / 2 - blob_width / 2)
			end_index_y := int(h / 2 + blob_width / 2 - 1)

			for ix in start_index_x ..= end_index_x {
				for iy in start_index_y ..= end_index_y {
					i := cmn.flatten(ix, iy, w, h)
					A[i] = 0.5
					B[i] = 0.25
				}
			}
		}

		return apply
	}

	switch init in init_cond {
	case InitCond_Apply_Fn:
		return init

	case InitCond_Preset:
		switch init {
		case .Homogeneous_Trivial:
			return proc(w, h: int, A, B: []f32) {
					slice.fill(A, 1.)
					slice.fill(B, 0.)
				}

		case .Homogeneous_NonTrivial:
			return proc(w, h: int, A, B: []f32) {
					slice.fill(A, 0.5)
					slice.fill(B, 0.25)
				}

		case .SingleSquare_Small:
			return make_square_apply_fn(1 / 15.)

		case .SingleSquare_Medium:
			return make_square_apply_fn(1 / 7.)

		case .SingleSquare_Large:
			return make_square_apply_fn(1 / 2.)
		}
	}

	unreachable()
}

Reaction_Diffusion_Settings :: struct #all_or_none {
	r:    f32, // diffusion ratio
	s:    f32, // spatial scale
	fk:   Feed_Kill_Rates,
	init: Reaction_Diffusion_InitCond,
	dims: Grid_Dimensions,
	// NOTE: D_A = s^2, D_B = s^2 / r => r = D_A / D_B
}

REACTION_DIFFUSION_SETTINGS_DEFAULT :: Reaction_Diffusion_Settings {
	r    = 2,
	s    = 1,
	fk   = .Spots,
	dims = .Square_256,
	init = .SingleSquare_Small,
}

Reaction_Diffusion_Sim :: struct #all_or_none {
	A, B, A_next, B_next: []f32, // data storage
	D_A, D_B, f, k:       f32, // simulation parameters
	width, height:        int, // grid dimensions
}

sim_create :: proc(
	settings: Reaction_Diffusion_Settings = REACTION_DIFFUSION_SETTINGS_DEFAULT,
) -> Reaction_Diffusion_Sim {
	dims := extract_dimensions(settings.dims)
	W := dims[0]
	H := dims[1]
	N := W * H

	// TODO[@zmeadows][P0]: make presets for these values
	S := settings.s
	R := settings.r

	rates := extract_feed_kill_rates(settings.fk)
	F := rates[0]
	K := rates[1]

	alloc_f32_array :: proc(n: int, fill: Maybe(f32) = nil) -> []f32 {
		data, err := mem.make_aligned([]f32, n, 64)
		assert(err == .None)
		if fval, ok := fill.?; ok {
			slice.fill(data, fval)
		}
		return data
	}

	rds := Reaction_Diffusion_Sim {
		A      = alloc_f32_array(N, 1.),
		B      = alloc_f32_array(N, 0.),
		A_next = alloc_f32_array(N, 0.),
		B_next = alloc_f32_array(N, 0.),
		D_A    = S * S,
		D_B    = S * S / R,
		f      = F,
		k      = K,
		width  = W,
		height = H,
	}

	apply_fn := extract_initial_condition(settings.init)
	apply_fn(rds.width, rds.height, rds.A, rds.B)

	return rds
}

sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	delete(sim.A)
	delete(sim.B)
	delete(sim.A_next)
	delete(sim.B_next)
}

@(fast_math = {.Allow_Reassoc, .Allow_Contract, .Allow_Reciprocal, .No_Signed_Zeros})
sim_integrate :: #force_inline proc "contextless" (sim: ^Reaction_Diffusion_Sim, dt: f32) {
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

// returns number of cells updated
sim_update :: proc(sim: ^Reaction_Diffusion_Sim, dt_wall: f32) -> int {
	sim_duration := WALL_TIME_SF * dt_wall
	nsteps := int(math.ceil(sim_duration / MAX_DT))
	dt_sim := sim_duration / f32(nsteps)

	for _ in 0 ..< nsteps {
		sim_integrate(sim, dt_sim)
	}

	return nsteps * sim.width * sim.height
}

sim_pixels :: proc(sim: ^Reaction_Diffusion_Sim) -> [^]f32 {
	return raw_data(sim.B)
}
