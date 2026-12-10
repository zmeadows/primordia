package common

import "core:mem"
_ :: mem

import "base:intrinsics"

Kahan_Sum :: struct($FP: typeid) where intrinsics.type_is_float(FP) {
	sum: FP,
	c:   FP,
}

@(fast_math = {})
kahan_add :: #force_inline proc "contextless" (kahan: ^Kahan_Sum($FP), x: FP) {
	y := x - kahan.c
	t := kahan.sum + y
	kahan.c = (t - kahan.sum) - y
	kahan.sum = t
}

copy_non_overlapping :: #force_inline proc "contextless" (dst, src: []$T) {
	assert_contextless(len(dst) >= len(src))
	mem.copy_non_overlapping(raw_data(dst), raw_data(src), len(src) * size_of(T))
}
