package visualization

import "core:fmt"
import "core:slice"

import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import gl "vendor:OpenGL"

// Bits per channel of exported RGB pixels.
Color_Depth :: enum {
	Eight,
	Sixteen,
}

// The reason this OpenGL implementation cannot render an image of size pixels
// from config at the sampling factor, or nil. Checks the reported limits and
// the configuration, not available memory, so rendering can still fail.
export_problem :: proc(
	engine: ^Engine,
	rates: rds.Feed_Kill_Rates,
	config: Configuration,
	size: [2]int,
	sampling: Sampling,
) -> cstring {
	if sampling != .X1 && sampling != .X2 && sampling != .X4 {
		return "Select 1 × 1, 2 × 2 or 4 × 4 samples per pixel."
	}
	if size.x < 1 || size.y < 1 do return "Dimensions must be at least 1 pixel."

	// The image is a texture drawn through a viewport, which OpenGL would
	// silently clamp, and its sample field is a texture factor times larger.
	viewport_limit: [2]i32
	gl.GetIntegerv(gl.MAX_VIEWPORT_DIMS, &viewport_limit[0])
	limit := min(int(engine.max_texture_size), int(viewport_limit.x), int(viewport_limit.y))
	if max(size.x, size.y) > limit {
		return fmt.ctprintf("The GPU supports images of at most %d pixels per axis.", limit)
	}
	factor := int(sampling)
	if max(size.x, size.y) * factor > int(engine.max_texture_size) {
		return fmt.ctprintf(
			"%d × %d sampling needs a %d × %d sample field, but the GPU supports at most %d samples per axis.",
			factor,
			factor,
			size.x * factor,
			size.y * factor,
			engine.max_texture_size,
		)
	}

	// The widest RGB row must fit one GLsizei read. Check the larger
	// RG32F sample allocation as well, which also bounds the color buffers.
	if size.x > int(max(i32)) / 6 || size.x > max(int) / 8 / factor / factor / size.y {
		return "The export exceeds the supported buffer size."
	}

	_, problem := field_parameters(config, rates)
	return problem
}

// Owns the color target and borrows an engine exclusively until destruction.
// PNG can reuse the paused viewport engine without retaining a second field.
// To interleave viewport updates, supply a separate engine.
Export_Target :: struct {
	engine:             ^Engine,
	color, framebuffer: u32,
	size:               [2]int,
	sampling:           Sampling,
	depth:              Color_Depth,
}

@(require_results)
export_create :: proc(
	engine: ^Engine,
	rates: rds.Feed_Kill_Rates,
	config: Configuration,
	size: [2]int,
	sampling: Sampling,
	depth: Color_Depth,
) -> (
	result: Export_Target,
	problem: cstring,
) {
	problem = export_problem(engine, rates, config, size, sampling)
	if problem != nil do return {}, problem

	target := Export_Target {
		engine   = engine,
		size     = size,
		sampling = sampling,
		depth    = depth,
	}
	defer if problem != nil do export_destroy(&target)
	invalidate(engine)
	pixel_size := [2]i32{i32(size.x), i32(size.y)}
	problem = ensure_field(engine, pixel_size * i32(sampling))
	if problem != nil do return {}, problem

	// Both unsigned normalized formats store the shader's sRGB encoding without
	// conversion. Sixteen bits keep precision that eight would quantize.
	internal_format: u32 = gl.RGBA8 if depth == .Eight else gl.RGBA16
	gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &target.color)
	if target.color != 0 do gl.impl_TextureStorage2D(target.color, 1, internal_format, pixel_size.x, pixel_size.y)
	gl.impl_CreateFramebuffers(1, &target.framebuffer)
	if target.framebuffer != 0 do gl.impl_NamedFramebufferTexture(target.framebuffer, gl.COLOR_ATTACHMENT0, target.color, 0)
	if err := gl.impl_GetError(); err != gl.NO_ERROR {
		return {}, fmt.ctprintf("OpenGL error %#x while allocating the %d × %d image.", err, size.x, size.y)
	}
	if gl.impl_CheckNamedFramebufferStatus(target.framebuffer, gl.DRAW_FRAMEBUFFER) != gl.FRAMEBUFFER_COMPLETE {
		return {}, "The offscreen framebuffer is incomplete."
	}
	return target, nil
}

export_destroy :: proc(target: ^Export_Target) {
	if target.framebuffer != 0 do gl.DeleteFramebuffers(1, &target.framebuffer)
	if target.color != 0 do gl.DeleteTextures(1, &target.color)
	if target.engine != nil do release_field(target.engine)
	target^ = {}
}

// Synchronous readback of tightly packed, top-down sRGB rows with 8-bit or
// native-endian 16-bit channels. Leaves program, vertex array and shader
// bindings as for update/draw. Restores framebuffer, viewport and pack state.
export_render :: proc(
	target: ^Export_Target,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	rates: rds.Feed_Kill_Rates,
	region: Visible_Region,
	settings: Settings,
	pixel_scale: f32,
	pixels: []u8,
) -> (
	problem: cstring,
) {
	engine, size, depth := target.engine, target.size, target.depth
	channel_bytes := 1 if depth == .Eight else 2
	row_bytes := 3 * channel_bytes * size.x
	if len(pixels) != row_bytes * size.y do panic("The pixel buffer does not hold the image")
	pixel_size := [2]i32{i32(size.x), i32(size.y)}

	// Neither simulation identity nor concentration changes are cache keys.
	invalidate(engine)
	problem = update(engine, sim, rates, pixel_size, region, settings.field, target.sampling)
	if problem != nil do return problem

	// The interactive draw leaves blending, depth and scissor tests disabled,
	// and so does the GUI renderer after drawing.
	window_framebuffer: i32
	window_viewport: [4]i32
	gl.GetIntegerv(gl.DRAW_FRAMEBUFFER_BINDING, &window_framebuffer)
	gl.GetIntegerv(gl.VIEWPORT, &window_viewport[0])
	gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, target.framebuffer)
	draw(engine, {{0, 0}, pixel_size}, settings.artistic, pixel_scale)
	gl.BindFramebuffer(gl.DRAW_FRAMEBUFFER, u32(window_framebuffer))
	gl.Viewport(window_viewport[0], window_viewport[1], window_viewport[2], window_viewport[3])

	// DSA readback still observes pixel buffers, byte order and row layout.
	buffer: i32
	gl.GetIntegerv(gl.PIXEL_PACK_BUFFER_BINDING, &buffer)
	if buffer != 0 do gl.BindBuffer(gl.PIXEL_PACK_BUFFER, 0)
	defer if buffer != 0 do gl.BindBuffer(gl.PIXEL_PACK_BUFFER, u32(buffer))

	pack :: [?]u32{gl.PACK_ALIGNMENT, gl.PACK_SWAP_BYTES, gl.PACK_ROW_LENGTH, gl.PACK_SKIP_ROWS, gl.PACK_SKIP_PIXELS}
	saved: [len(pack)]i32
	for param, i in pack {
		gl.GetIntegerv(param, &saved[i])
		gl.PixelStorei(param, 1 if param == gl.PACK_ALIGNMENT else 0)
	}
	defer for param, i in pack do gl.PixelStorei(param, saved[i])

	// GLsizei limits one read to a signed 32-bit byte count.
	type: u32 = gl.UNSIGNED_BYTE if depth == .Eight else gl.UNSIGNED_SHORT
	rows_per_read := int(max(i32)) / row_bytes
	for y := 0; y < size.y; y += rows_per_read {
		rows := min(rows_per_read, size.y - y)
		gl.impl_GetTextureSubImage(
			target.color,
			0,
			0,
			i32(y),
			0,
			pixel_size.x,
			i32(rows),
			1,
			gl.RGB,
			type,
			i32(rows * row_bytes),
			&pixels[y * row_bytes],
		)
		if err := gl.impl_GetError(); err != gl.NO_ERROR {
			return fmt.ctprintf("OpenGL error %#x while reading the %d × %d image.", err, size.x, size.y)
		}
	}

	// OpenGL rows start at the bottom of the image.
	for top, bottom := 0, size.y - 1; top < bottom; top, bottom = top + 1, bottom - 1 {
		slice.swap_between(pixels[top * row_bytes:][:row_bytes], pixels[bottom * row_bytes:][:row_bytes])
	}
	return nil
}
