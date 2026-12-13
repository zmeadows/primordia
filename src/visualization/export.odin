package visualization

import "core:fmt"
import "core:slice"

import "primordia:graphics"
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
	gl.impl_GetIntegerv(gl.MAX_VIEWPORT_DIMS, &viewport_limit[0])
	if !graphics.gl_succeeded("querying viewport limits") do return "Could not check the GPU viewport limits."
	limit := min(int(engine.max_texture_size), int(viewport_limit.x), int(viewport_limit.y))
	factor := int(sampling)
	if max(size.x, size.y) > min(limit, int(engine.max_texture_size) / factor) {
		// A missing diagnostic buffer must never turn rejection into approval.
		message, err := make([]u8, 256, context.temp_allocator)
		if err != nil || message == nil do return "The export exceeds the GPU size limit."
		if max(size.x, size.y) > limit {
			fmt.bprintf(message[:len(message) - 1], "The GPU supports images of at most %d pixels per axis.", limit)
		} else {
			fmt.bprintf(
				message[:len(message) - 1],
				"%d × %d sampling needs a %d × %d sample field, but the GPU supports at most %d samples per axis.",
				factor,
				factor,
				size.x * factor,
				size.y * factor,
				engine.max_texture_size,
			)
		}
		return cstring(raw_data(message))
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
	if !graphics.gl_succeeded("allocating the export target") do return {}, "Could not allocate the export target."
	status := gl.impl_CheckNamedFramebufferStatus(target.framebuffer, gl.DRAW_FRAMEBUFFER)
	if !graphics.gl_succeeded("checking the export framebuffer") || status != gl.FRAMEBUFFER_COMPLETE {
		return {}, "The offscreen framebuffer is incomplete."
	}
	return target, nil
}

export_destroy :: proc(target: ^Export_Target) {
	if target.framebuffer != 0 do gl.DeleteFramebuffers(1, &target.framebuffer)
	if target.color != 0 do gl.DeleteTextures(1, &target.color)
	if target.engine != nil do _ = release_field(target.engine)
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
	gl.impl_GetIntegerv(gl.DRAW_FRAMEBUFFER_BINDING, &window_framebuffer)
	gl.impl_GetIntegerv(gl.VIEWPORT, &window_viewport[0])
	if !graphics.gl_succeeded("saving the window framebuffer and viewport") do return "Could not save the window state."

	gl.impl_BindFramebuffer(gl.DRAW_FRAMEBUFFER, target.framebuffer)
	drawn := draw(engine, {{0, 0}, pixel_size}, settings.artistic, pixel_scale)
	gl.impl_BindFramebuffer(gl.DRAW_FRAMEBUFFER, u32(window_framebuffer))
	gl.impl_Viewport(window_viewport[0], window_viewport[1], window_viewport[2], window_viewport[3])
	if !graphics.gl_succeeded("restoring the window framebuffer and viewport") || !drawn {
		return "Could not draw the export image."
	}

	// DSA readback still observes pixel buffers, byte order and row layout.
	buffer: i32
	gl.impl_GetIntegerv(gl.PIXEL_PACK_BUFFER_BINDING, &buffer)
	pack :: [?]u32{gl.PACK_ALIGNMENT, gl.PACK_SWAP_BYTES, gl.PACK_ROW_LENGTH, gl.PACK_SKIP_ROWS, gl.PACK_SKIP_PIXELS}
	saved: [len(pack)]i32
	for param, i in pack do gl.impl_GetIntegerv(param, &saved[i])
	if !graphics.gl_succeeded("saving pixel pack state") do return "Could not save pixel pack state."

	if buffer != 0 do gl.impl_BindBuffer(gl.PIXEL_PACK_BUFFER, 0)
	for param in pack do gl.impl_PixelStorei(param, 1 if param == gl.PACK_ALIGNMENT else 0)
	ok := graphics.gl_succeeded("preparing export readback")

	// GLsizei limits one read to a signed 32-bit byte count.
	type: u32 = gl.UNSIGNED_BYTE if depth == .Eight else gl.UNSIGNED_SHORT
	rows_per_read := int(max(i32)) / row_bytes
	for y := 0; ok && y < size.y; y += rows_per_read {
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
		ok = graphics.gl_succeeded("reading the export image")
	}
	for param, i in pack do gl.impl_PixelStorei(param, saved[i])
	if buffer != 0 do gl.impl_BindBuffer(gl.PIXEL_PACK_BUFFER, u32(buffer))
	if !graphics.gl_succeeded("restoring pixel pack state") || !ok do return "Could not read the export image."

	// OpenGL rows start at the bottom of the image.
	for top, bottom := 0, size.y - 1; top < bottom; top, bottom = top + 1, bottom - 1 {
		slice.swap_between(pixels[top * row_bytes:][:row_bytes], pixels[bottom * row_bytes:][:row_bytes])
	}
	return nil
}
