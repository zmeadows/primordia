package common

import rl "vendor:raylib"
import rlgl "vendor:raylib/rlgl"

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
