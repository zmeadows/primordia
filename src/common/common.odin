package common

// TODO[@zmeadows][P2]: separate render package from common (no raylib/graphics in common)

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

import "core:math"
import "core:mem"
_ :: mem

import "base:intrinsics"

texture_create :: proc(width, height: i32, format: rl.PixelFormat) -> rl.Texture2D {
	return rl.Texture2D {
		id = rlgl.LoadTexture(nil, width, height, i32(format), 1),
		width = width,
		height = height,
		mipmaps = 1,
		format = format,
	}
}

Grid_Dimensions_Preset :: enum {
	Square_32,
	Square_64,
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

Grid_Dimensions :: union {
	[2]int,
	Grid_Dimensions_Preset,
}

// TODO[@zmeadows][P1]: might need careful SIMD rules/consideration (especially w/ halo cells, alternate strides, etc)
extract_dimensions :: proc(res: Grid_Dimensions) -> [2]int {
	@(static, rodata)
	RESOLUTION_DIMENSIONS := [Grid_Dimensions_Preset][2]int {
		.Square_32      = {32, 32},
		.Square_64      = {64, 64},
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

	switch dims in res {
	case [2]int:
		width, height := dims[0], dims[1]
		if width <= 2 || height <= 2 || width > max(int) / height {
			panic("Invalid grid dimensions")
		}
		return dims

	case Grid_Dimensions_Preset:
		return RESOLUTION_DIMENSIONS[dims]
	}

	panic("Missing grid dimensions")
}

suggested_window_resolution :: proc(res: Grid_Dimensions) -> [2]i32 {
	dims := extract_dimensions(res)
	width, height := f64(dims[0]), f64(dims[1])
	scale := min(2048 / width, 1152 / height)
	return {max(1, i32(math.round(width * scale))), max(1, i32(math.round(height * scale)))}
}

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

@(fast_math = {})
kahan_sum :: #force_inline proc "contextless" (xs: []$T) -> T {
	kahan := Kahan_Sum(T)

	for x in xs {
		kahan_add(&kahan, x)
	}

	return kahan.sum
}

copy_non_overlapping :: #force_inline proc "contextless" (dst, src: []$T) {
	assert_contextless(len(dst) >= len(src))
	mem.copy_non_overlapping(raw_data(dst), raw_data(src), len(src) * size_of(T))
}
