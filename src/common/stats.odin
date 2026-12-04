package common

import "base:intrinsics"

import "core:slice"
_ :: slice

mean :: proc "contextless" (xs: []$FP) -> FP {
	#assert(intrinsics.type_is_float(FP))

	sum: f64 = 0.

	for x in xs {
		sum += f64(x)
	}

	return sum / f64(len(xs))
}

// side effect: reorders xs by sorting it in ascending order.
median_in_place :: proc(xs: []$FP) -> FP {
	#assert(intrinsics.type_is_float(FP))

	switch len(xs) {
	case 0:
		panic(#procedure + ": length-0 input encountered.")
	case 1:
		return xs[0]
	case:
		slice.sort(xs)

		N := len(xs)
		No2 := N / 2
		if N % 2 == 1 {
			return xs[No2]
		} else {
			return 0.5 * (xs[No2] + xs[No2 - 1])
		}
	}
}
// constraint: xs_median must be the median of the original input.
// side effect: replaces xs with sorted absolute deviations from xs_median.
mad_in_place :: proc(xs: []$FP, xs_median: FP) -> FP {
	#assert(intrinsics.type_is_float(FP))

	for &x in xs {
		x = abs(x - xs_median)
	}

	return median_in_place(xs)
}
