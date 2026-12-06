package rds

import "core:fmt"
import "core:math/rand"
import "core:slice"

// Fixed seed for reproducible random initial conditions.
INIT_COND_SEED :: u64(42)

// Initializers must assign every element of A and B.
// Both slices contain w * h elements in row-major order.
InitCond_Apply_Fn :: proc(w, h: int, A, B: []f64)

InitCond_Preset :: enum u8 {
	SingleSquare_Small,
	SingleSquare_Medium,
	SingleSquare_Large,
	SingleCell,
	Checkerboard,
	Boundary_Seeds,
	Random_Uniform_Seeded,
	Random_Sparse_Seeded,
	Random_Binary_Seeded,
}

Reaction_Diffusion_InitCond :: union {
	InitCond_Preset,
	InitCond_Apply_Fn,
}

@(private = "file")
extract_initial_condition :: proc(init_cond: Reaction_Diffusion_InitCond) -> InitCond_Apply_Fn {
	switch init in init_cond {
	case InitCond_Apply_Fn:
		return init

	case InitCond_Preset:
		switch init {
		case .SingleSquare_Small:
			return make_square_apply_fn(1 / 15.)

		case .SingleSquare_Medium:
			return make_square_apply_fn(1 / 7.)

		case .SingleSquare_Large:
			return make_square_apply_fn(1 / 2.)

		case .Random_Uniform_Seeded:
			return init_random_uniform_seeded

		case .Boundary_Seeds:
			return init_boundary_seeds

		case .Checkerboard:
			return init_checkerboard

		case .SingleCell:
			return init_single_cell

		case .Random_Sparse_Seeded:
			return init_random_sparse_seeded

		case .Random_Binary_Seeded:
			return init_random_binary_seeded
		}
	}

	unreachable()
}

apply_initial_condition :: proc(init: Reaction_Diffusion_InitCond, W_logical, H_logical: int, A_init, B_init: []f64) {
	assert(W_logical > 0 && H_logical > 0)

	N_logical := W_logical * H_logical
	assert(len(A_init) == N_logical)
	assert(len(B_init) == N_logical)

	apply_fn := extract_initial_condition(init)
	apply_fn(W_logical, H_logical, A_init, B_init)

	for i in 0 ..< N_logical {
		Ai := A_init[i]
		Bi := B_init[i]

		if !(Ai >= 0 && Ai <= 1) {
			panic(fmt.tprintf("%s: invalid initial A[%d] = %v", #procedure, i, Ai))
		}

		if !(Bi >= 0 && Bi <= 1) {
			panic(fmt.tprintf("%s: invalid initial B[%d] = %v", #procedure, i, Bi))
		}
	}
}

make_square_apply_fn :: proc($RATIO: f64) -> InitCond_Apply_Fn {
	#assert(RATIO > 0)
	#assert(RATIO <= 1)

	apply :: proc(w, h: int, A, B: []f64) {
		slice.fill(A, 1.)
		slice.fill(B, 0.)

		blob_width := max(1, int(RATIO * f64(min(w, h))))

		x0 := (w - blob_width) / 2
		y0 := (h - blob_width) / 2

		for iy in y0 ..< y0 + blob_width {
			for ix in x0 ..< x0 + blob_width {
				i := iy * w + ix
				A[i] = 0.5
				B[i] = 0.25
			}
		}
	}

	return apply
}

// Independently sample both concentrations at every cell.
init_random_uniform_seeded :: proc(w, h: int, A, B: []f64) {
	state := rand.create(INIT_COND_SEED)
	gen := rand.default_random_generator(&state)

	for i in 0 ..< w * h {
		A[i] = rand.float64_range(0.5, 1.0, gen)
		B[i] = rand.float64_range(0.0, 0.5, gen)
	}
}

// Distinct square seeds touching all four corners and all four edges.
init_boundary_seeds :: proc(w, h: int, A, B: []f64) {
	slice.fill(A, 1.)
	slice.fill(B, 0.)

	seed_width := max(1, min(w, h) / 32)

	origins := [?][2]int {
		{0, 0},
		{w - seed_width, 0},
		{0, h - seed_width},
		{w - seed_width, h - seed_width},
		{w / 3, 0},
		{0, h / 3},
		{w - seed_width, 2 * h / 3},
		{2 * w / 3, h - seed_width},
	}

	for origin, seed_index in origins {
		b := 0.125 + f64(seed_index) * 0.03125
		for iy in origin[1] ..< origin[1] + seed_width {
			for ix in origin[0] ..< origin[0] + seed_width {
				i := iy * w + ix
				A[i] = 0.5
				B[i] = b
			}
		}
	}
}

// Alternate two states in both spatial dimensions.
init_checkerboard :: proc(w, h: int, A, B: []f64) {
	for iy in 0 ..< h {
		for ix in 0 ..< w {
			i := iy * w + ix
			if (ix + iy) % 2 == 0 {
				A[i] = 1.
				B[i] = 0.
			} else {
				A[i] = 0.25
				B[i] = 0.5
			}
		}
	}
}

// A single perturbed cell in the center of the grid.
init_single_cell :: proc(w, h: int, A, B: []f64) {
	slice.fill(A, 1.)
	slice.fill(B, 0.)

	i := (h / 2) * w + w / 2
	A[i] = 0.5
	B[i] = 0.25
}

// Independently perturb each cell with a probability of 1%.
init_random_sparse_seeded :: proc(w, h: int, A, B: []f64) {
	state := rand.create(INIT_COND_SEED)
	gen := rand.default_random_generator(&state)

	for i in 0 ..< w * h {
		if rand.float64(gen) < 0.01 {
			A[i] = 0.5
			B[i] = 0.25
		} else {
			A[i] = 1.
			B[i] = 0.
		}
	}
}

// Randomly select between the same two states as the checkerboard.
init_random_binary_seeded :: proc(w, h: int, A, B: []f64) {
	state := rand.create(INIT_COND_SEED)
	gen := rand.default_random_generator(&state)

	for i in 0 ..< w * h {
		if rand.float64(gen) < 0.5 {
			A[i] = 1.
			B[i] = 0.
		} else {
			A[i] = 0.25
			B[i] = 0.5
		}
	}
}
