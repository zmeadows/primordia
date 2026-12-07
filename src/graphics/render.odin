package graphics

import "core:math"
import gl "vendor:OpenGL"

// Draws a grid texture through a render program into the largest centered
// viewport with the grid's aspect ratio. The vertex shader must cover the
// viewport with one triangle generated from gl_VertexID, without vertex
// attributes. The fragment shader samples the texture through binding 0.
// Requires a current OpenGL context; destroy it before releasing the context.
Grid_Renderer :: struct {
	program:      u32, // 0 when not owned
	vertex_array: u32, // empty, since core profile draws require a bound vertex array
	sampler:      u32, // linear filtering for display
}

// Returns a zero renderer and false when the program fails to compile or link.
@(require_results)
grid_renderer_create :: proc(vertex_source, fragment_source: string) -> (result: Grid_Renderer, ok: bool) {
	renderer: Grid_Renderer
	renderer.program = render_program_create(vertex_source, fragment_source)
	if renderer.program == 0 do return {}, false

	gl.CreateVertexArrays(1, &renderer.vertex_array)

	// A sampler object overrides the sampling state of whichever texture is
	// bound to its unit, so display filtering stays independent of any other
	// sampler used with the same texture, such as the integrator's.
	gl.CreateSamplers(1, &renderer.sampler)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
	gl.SamplerParameteri(renderer.sampler, gl.TEXTURE_MAG_FILTER, gl.LINEAR)

	return renderer, true
}

// Deletes all renderer resources and clears the owner. A zero renderer owns nothing.
grid_renderer_destroy :: proc(renderer: ^Grid_Renderer) {
	if renderer.program != 0 do gl.DeleteProgram(renderer.program)
	if renderer.vertex_array != 0 do gl.DeleteVertexArrays(1, &renderer.vertex_array)
	if renderer.sampler != 0 do gl.DeleteSamplers(1, &renderer.sampler)
	renderer^ = {}
}

// Borrows the texture for the draw. The framebuffer size is in pixels and must
// be nonzero. The area outside the viewport is left untouched for the caller
// to clear. Leaves the viewport set, the program and vertex array bound, and
// the texture and display sampler on texture unit 0.
grid_renderer_draw :: proc(
	renderer: ^Grid_Renderer,
	texture: u32,
	grid_width, grid_height: int,
	framebuffer_width, framebuffer_height: i32,
) {
	scale := min(f64(framebuffer_width) / f64(grid_width), f64(framebuffer_height) / f64(grid_height))
	width := max(1, i32(math.round(f64(grid_width) * scale)))
	height := max(1, i32(math.round(f64(grid_height) * scale)))
	gl.Viewport((framebuffer_width - width) / 2, (framebuffer_height - height) / 2, width, height)

	gl.UseProgram(renderer.program)
	gl.BindVertexArray(renderer.vertex_array)
	gl.BindTextureUnit(0, texture)
	gl.BindSampler(0, renderer.sampler)
	gl.DrawArrays(gl.TRIANGLES, 0, 3)
}
