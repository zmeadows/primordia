package rds

import "core:fmt"
import "core:math"
import "core:math/rand"
@(require) import "core:slice"

// Initializers must assign every element of A and B.
// Both slices contain w * h elements in row-major order.
InitCond_Apply_Fn :: proc(w, h: int, A, B: []f64)

apply_initial_condition :: proc(init: InitCond_Apply_Fn, W_logical, H_logical: int, A_init, B_init: []f64) {
	assert(W_logical > 0 && H_logical > 0)

	N_logical := W_logical * H_logical
	assert(len(A_init) == N_logical)
	assert(len(B_init) == N_logical)

	init(W_logical, H_logical, A_init, B_init)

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

@(private)
apply_pearson_square :: proc(w, h: int, A, B: []f64) {
	slice.fill(A, 1.)
	slice.fill(B, 0.)

	// Pearson (1993) used a 20-cell square and +/-1% noise. Here the noise is
	// independent, multiplicative, and uniform within the square only.
	state := rand.create(42)
	gen := rand.default_random_generator(&state)
	width := min(20, w, h)
	x0, y0 := (w - width) / 2, (h - width) / 2
	for y in y0 ..< y0 + width {
		for x in x0 ..< x0 + width {
			i := y * w + x
			A[i] = 0.5 * rand.float64_range(0.99, 1.01, gen)
			B[i] = 0.25 * rand.float64_range(0.99, 1.01, gen)
		}
	}
}

@(private)
blue_equilibrium :: proc($F, $K: f64) -> (A, B: f64) {
	#assert(F > 0 && K >= 0)
	LOSS :: F + K
	DISCRIMINANT :: 1 - 4 * LOSS * LOSS / F
	#assert(0 <= DISCRIMINANT && DISCRIMINANT < 1)

	// The lower-A, higher-B branch can itself be unstable.
	A = (1 - math.sqrt(DISCRIMINANT)) / 2
	return A, LOSS / A
}

@(private)
make_equilibrium_noise_apply_fn :: proc($F, $K: f64) -> InitCond_Apply_Fn {
	apply :: proc(w, h: int, A, B: []f64) {
		A_blue, B_blue := blue_equilibrium(F, K)

		// Munafo, Fig. 5e. Sample each concentration independently from
		// a uniform band of the published amplitude about equilibrium.
		AMPLITUDE :: 1e-4
		state := rand.create(42)
		gen := rand.default_random_generator(&state)
		for i in 0 ..< w * h {
			A[i] = A_blue + rand.float64_range(-AMPLITUDE, AMPLITUDE, gen)
			B[i] = B_blue + rand.float64_range(-AMPLITUDE, AMPLITUDE, gen)
		}
	}
	return apply
}

@(private)
apply_random_rectangles :: proc(w, h: int, A, B: []f64, A_background, B_background: f64) {
	slice.fill(A, A_background)
	slice.fill(B, B_background)

	// Munafo, Sec. 2 and Fig. 1. Use 20 rectangles per square length unit,
	// areas log-uniform over [0.005, 0.04), and aspect ratios log-uniform
	// over [1/2, 2). Round lengths to cells and let later rectangles overwrite.
	state := rand.create(42)
	gen := rand.default_random_generator(&state)
	area := f64(w) * f64(h) * MUNAFO_CELL_SPACING * MUNAFO_CELL_SPACING
	count := int(math.round(20 * area))
	for _ in 0 ..< count {
		seed_area := 0.005 * math.pow_f64(8, rand.float64(gen))
		aspect := math.pow_f64(2, rand.float64_range(-1, 1, gen))
		width := int(math.round(math.sqrt(seed_area * aspect) / MUNAFO_CELL_SPACING))
		height := int(math.round(math.sqrt(seed_area / aspect) / MUNAFO_CELL_SPACING))
		x0, y0 := rand.int_max(w, gen), rand.int_max(h, gen)
		A_seed, B_seed := rand.float64(gen), rand.float64(gen)

		for y in y0 ..< y0 + height {
			row := (y % h) * w
			for x in x0 ..< x0 + width {
				i := row + x % w
				A[i] = A_seed
				B[i] = B_seed
			}
		}
	}
}

@(private)
apply_xi_rectangles :: proc(w, h: int, A, B: []f64) {
	// At these rates only the red equilibrium exists. Use it as a background
	// for finite disturbances in place of Munafo's alternative (0, 1).
	apply_random_rectangles(w, h, A, B, 1, 0)
}

@(private)
make_blue_rectangle_apply_fn :: proc($F, $K: f64) -> InitCond_Apply_Fn {
	apply :: proc(w, h: int, A, B: []f64) {
		A_blue, B_blue := blue_equilibrium(F, K)
		apply_random_rectangles(w, h, A, B, A_blue, B_blue)
	}
	return apply
}

@(private)
fill_disk :: proc(w, h: int, A, B: []f64, x, y, radius: int, A_seed, B_seed: f64) {
	for dy in -radius ..= radius {
		row := ((y + dy) %% h) * w
		for dx in -radius ..= radius {
			if dx * dx + dy * dy > radius * radius do continue
			i := row + (x + dx) %% w
			A[i] = A_seed
			B[i] = B_seed
		}
	}
}

@(private)
make_negative_spot_clusters_apply_fn :: proc($F, $K: f64) -> InitCond_Apply_Fn {
	apply :: proc(w, h: int, A, B: []f64) {
		A_blue, B_blue := blue_equilibrium(F, K)
		slice.fill(A, A_blue)
		slice.fill(B, B_blue)

		// Xmorphia shows negatons relying on nearby neighbors. Start with
		// triangles of red disks so each seed has two close neighbors.
		centers := [?][2]int{{w / 4, h / 4}, {3 * w / 4, h / 3}, {w / 2, 3 * h / 4}}
		for center in centers {
			x, y := center[0], center[1]
			fill_disk(w, h, A, B, x - 12, y - 7, 8, 1, 0)
			fill_disk(w, h, A, B, x + 12, y - 7, 8, 1, 0)
			fill_disk(w, h, A, B, x, y + 14, 8, 1, 0)
		}
	}
	return apply
}

@(private)
apply_sparse_positive_spots :: proc(w, h: int, A, B: []f64) {
	slice.fill(A, 1.)
	slice.fill(B, 0.)

	// Munafo's Nu examples favor isolated seeds. A finite disturbance is
	// needed here because this parameter pair has no blue equilibrium.
	centers := [?][2]int{{w / 4, h / 4}, {3 * w / 4, h / 3}, {w / 2, 3 * h / 4}}
	for center in centers {
		fill_disk(w, h, A, B, center[0], center[1], 10, 0.5, 0.25)
	}
}

@(private)
make_bubble_islands_apply_fn :: proc($F, $K: f64, $BLUE_ISLANDS: bool) -> InitCond_Apply_Fn {
	apply :: proc(w, h: int, A, B: []f64) {
		A_blue, B_blue := blue_equilibrium(F, K)
		A_background, B_background := A_blue, B_blue
		A_seed, B_seed: f64 = 1, 0
		when BLUE_ISLANDS {
			A_background, B_background = 1, 0
			A_seed, B_seed = A_blue, B_blue
		}
		slice.fill(A, A_background)
		slice.fill(B, B_background)

		// Xmorphia describes opposite-polarity spots for Rho and Sigma.
		// Use the same island layout and size for both reconstructions.
		centers := [?][2]int{{w / 5, h / 4}, {3 * w / 4, h / 5}, {w / 3, 3 * h / 4}, {4 * w / 5, 2 * h / 3}}
		for center in centers {
			fill_disk(w, h, A, B, center[0], center[1], 22, A_seed, B_seed)
		}
	}
	return apply
}
