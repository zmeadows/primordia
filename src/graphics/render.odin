package graphics

import "core:math"
import gl "vendor:OpenGL"

// Draws a grid texture through a caller-owned render program into the largest
// viewport with the grid's aspect ratio centered in a framebuffer region. The program's vertex shader
// must cover the viewport with one triangle generated from gl_VertexID, without
// vertex attributes. Its fragment shader samples the texture through binding 0.
// Requires a current OpenGL context; destroy it before releasing the context.
Grid_Renderer :: struct {
	vertex_array: u32, // empty, since core profile draws require a bound vertex array
	sampler:      u32, // linear filtering for display
}

grid_renderer_create :: proc() -> Grid_Renderer {
	renderer: Grid_Renderer
	gl.CreateVertexArrays(1, &renderer.vertex_array)

	// A sampler object overrides the sampling state of whichever texture is
	// bound to its unit, so display filtering stays independent of any other
	// sampler used with the same texture, such as the integrator's.
	gl.CreateSamplers(1, &renderer.sampler)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_MAG_FILTER, gl.LINEAR)

	return renderer
}

// Deletes all renderer resources and clears the owner. A zero renderer owns nothing.
grid_renderer_destroy :: proc(renderer: ^Grid_Renderer) {
	if renderer.vertex_array != 0 do gl.DeleteVertexArrays(1, &renderer.vertex_array)
	if renderer.sampler != 0 do gl.DeleteSamplers(1, &renderer.sampler)
	renderer^ = {}
}

// Borrows the program and texture for the draw. The region is in framebuffer
// pixels, with its origin at the lower left, and must have a nonzero size. The
// area outside the viewport is left untouched for the caller to clear. Leaves the
// viewport set, the program and vertex array bound, and the texture and display
// sampler on texture unit 0.
grid_renderer_draw :: proc(
	renderer: ^Grid_Renderer,
	program: u32,
	texture: u32,
	grid_width, grid_height: int,
	region_x, region_y, region_width, region_height: i32,
) {
	scale := min(f64(region_width) / f64(grid_width), f64(region_height) / f64(grid_height))
	width := max(1, i32(math.round(f64(grid_width) * scale)))
	height := max(1, i32(math.round(f64(grid_height) * scale)))
	gl.Viewport(region_x + (region_width - width) / 2, region_y + (region_height - height) / 2, width, height)

	gl.UseProgram(program)
	gl.BindVertexArray(renderer.vertex_array)
	gl.BindTextureUnit(0, texture)
	gl.BindSampler(0, renderer.sampler)
	gl.DrawArrays(gl.TRIANGLES, 0, 3)
}
