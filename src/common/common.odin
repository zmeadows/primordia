package common

// TODO[@zmeadows][P0]: separate render package from common (no raylib/graphics in common)

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

import "base:intrinsics"

flatten :: #force_inline proc "contextless" (ix, iy, W, H: int) -> int {
	return (iy %% H) * W + (ix %% W)
}

texture_create :: proc(width, height: i32, format: rl.PixelFormat) -> rl.Texture2D {
	return rl.Texture2D {
		id = rlgl.LoadTexture(nil, width, height, i32(format), 1),
		width = width,
		height = height,
		mipmaps = 1,
		format = format,
	}
}

Grid_Dimensions :: enum {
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

// TODO[@zmeadows][P1]: need careful SIMD rules/consideration (especially w/ halo cells, alternate strides, etc)
extract_dimensions :: proc(res: Grid_Dimensions) -> [2]int {
	@(static, rodata)
	RESOLUTION_DIMENSIONS := [Grid_Dimensions][2]int {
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

	return RESOLUTION_DIMENSIONS[res]
}

suggested_window_resolution :: proc(res: Grid_Dimensions) -> [2]i32 {
	WINDOW_DIMENSIONS := [Grid_Dimensions][2]i32 {
		.Square_32      = {1152, 1152},
		.Square_64      = {1152, 1152},
		.Square_256     = {1152, 1152},
		.Square_384     = {1152, 1152},
		.Square_576     = {1152, 1152},
		.Square_768     = {1152, 1152},
		.Square_960     = {1152, 1152},
		.Square_1152    = {1152, 1152},
		.Square_1440    = {1152, 1152},
		.Square_1536    = {1152, 1152},
		.Square_1920    = {1152, 1152},
		.Square_2304    = {1152, 1152},
		.Square_2688    = {1152, 1152},
		.Square_2880    = {1152, 1152},
		.Landscape_384  = {2048, 1152},
		.Landscape_512  = {2048, 1152},
		.Landscape_768  = {2048, 1152},
		.Landscape_1024 = {2048, 1152},
		.Landscape_1280 = {2048, 1152},
		.Landscape_1536 = {2048, 1152},
		.Landscape_1920 = {2048, 1152},
		.Landscape_2048 = {2048, 1152},
		.Landscape_2560 = {2048, 1152},
		.Landscape_3072 = {2048, 1152},
		.Landscape_3584 = {2048, 1152},
		.Landscape_3840 = {2048, 1152},
	}

	return WINDOW_DIMENSIONS[res]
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
