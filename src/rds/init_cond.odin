package rds

import "core:fmt"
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
