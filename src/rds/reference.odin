package rds

Reaction_Diffusion_Sim_Ref :: struct #all_or_none {
	A, B, A_next, B_next: []f64,
	D_A, D_B, f, k:       f64,
	width, height:        int,
}

ref_sim_create :: proc(settings: Reaction_Diffusion_Settings) -> Reaction_Diffusion_Sim_Ref {
	sim: Reaction_Diffusion_Sim = sim_create(settings)
	defer sim_destroy(&sim)

	rsim: Reaction_Diffusion_Sim_Ref = ref_sim_from(&sim)
	return rsim
}

ref_sim_from :: proc(sim: ^Reaction_Diffusion_Sim) -> Reaction_Diffusion_Sim_Ref {
	make_f64_array_copy :: proc(xs: []f32) -> []f64 {
		new_data := make([]f64, len(xs))
		for x, i in xs {
			new_data[i] = f64(x)
		}
		return new_data
	}

	return Reaction_Diffusion_Sim_Ref {
		A = make_f64_array_copy(sim.A),
		B = make_f64_array_copy(sim.B),
		A_next = make([]f64, len(sim.A)),
		B_next = make([]f64, len(sim.B)),
		D_A = f64(sim.D_A),
		D_B = f64(sim.D_B),
		f = f64(sim.f),
		k = f64(sim.k),
		width = sim.width,
		height = sim.height,
	}
}

ref_sim_destroy :: proc(rsim: ^Reaction_Diffusion_Sim_Ref) {
	delete(rsim.A)
	delete(rsim.B)
	delete(rsim.A_next)
	delete(rsim.B_next)
}

ref_sim_sync :: proc(rsim: ^Reaction_Diffusion_Sim_Ref, sim: ^Reaction_Diffusion_Sim) {
	assert(rsim.width == sim.width)
	assert(rsim.height == sim.height)

	for i in 0 ..< len(sim.A) {
		rsim.A[i] = f64(sim.A[i])
		rsim.B[i] = f64(sim.B[i])
	}

	rsim.D_A = f64(sim.D_A)
	rsim.D_B = f64(sim.D_B)
	rsim.f = f64(sim.f)
	rsim.k = f64(sim.k)
}

@(fast_math = {})
ref_sim_integrate :: #force_inline proc "contextless" (rsim: ^Reaction_Diffusion_Sim_Ref, dt: f64) {
	flatten :: #force_inline proc "contextless" (ix, iy, W, H: int) -> int {
		return (iy %% H) * W + (ix %% W)
	}

	mehrstellen_stencil :: #force_inline proc "contextless" (M: []f64, i, ix, iy, W, H: int) -> f64 {
		C := M[i]

		axial :=
			(M[flatten(ix, iy - 1, W, H)] - C) +
			(M[flatten(ix - 1, iy, W, H)] - C) +
			(M[flatten(ix + 1, iy, W, H)] - C) +
			(M[flatten(ix, iy + 1, W, H)] - C)

		diagonal :=
			(M[flatten(ix - 1, iy - 1, W, H)] - C) +
			(M[flatten(ix + 1, iy - 1, W, H)] - C) +
			(M[flatten(ix - 1, iy + 1, W, H)] - C) +
			(M[flatten(ix + 1, iy + 1, W, H)] - C)

		return 0.2 * axial + 0.05 * diagonal
	}

	W := rsim.width
	H := rsim.height
	N := W * H

	A := rsim.A
	B := rsim.B

	for i in 0 ..< N {
		ix := i % W
		iy := i / W

		LA: f64 = mehrstellen_stencil(A, i, ix, iy, W, H)
		LB: f64 = mehrstellen_stencil(B, i, ix, iy, W, H)

		Ai, Bi := A[i], B[i]
		rsim.A_next[i] = Ai + (rsim.D_A * LA - Ai * Bi * Bi + rsim.f * (1. - Ai)) * dt
		rsim.B_next[i] = Bi + (rsim.D_B * LB + Ai * Bi * Bi - (rsim.k + rsim.f) * Bi) * dt
	}

	rsim.A, rsim.A_next = rsim.A_next, rsim.A
	rsim.B, rsim.B_next = rsim.B_next, rsim.B
}
