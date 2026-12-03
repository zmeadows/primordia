package common

import "core:simd/x86"

@(init, enable_target_feature = "sse")
configure_floating_point :: proc "contextless" () {
	DAZ :: 1 << 6
	FTZ :: 1 << 15

	x86._mm_setcsr(x86._mm_getcsr() | DAZ | FTZ)
}
