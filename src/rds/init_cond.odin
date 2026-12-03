package rds

import "core:slice"

// Initializers must assign every element of A and B.
// Both slices contain w * h elements in row-major order.
InitCond_Apply_Fn :: proc(w, h: int, A, B: []f32)

InitCond_Preset :: enum u8 {
	SingleSquare_Small,
	SingleSquare_Medium,
	SingleSquare_Large,
}

Reaction_Diffusion_InitCond :: union {
	InitCond_Preset,
	InitCond_Apply_Fn,
}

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
		}
	}

	unreachable()
}

make_square_apply_fn :: proc($RATIO: f32) -> InitCond_Apply_Fn {
	#assert(RATIO > 0)
	#assert(RATIO <= 1)

	apply :: proc(w, h: int, A, B: []f32) {
		slice.fill(A, 1.)
		slice.fill(B, 0.)

		blob_width := max(1, int(RATIO * f32(min(w, h))))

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
