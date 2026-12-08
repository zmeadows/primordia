package rds_gpu_tests

import "core:math/rand"
import "core:slice"

// Fixed seed for reproducible random initial conditions.
INIT_COND_SEED :: u64(42)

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
