package visualization

import "core:fmt"
import "primordia:graphics"
import gl "vendor:OpenGL"

Shader :: enum {
	Scientific,
}

Artistic_Settings :: struct {
	shader:     Shader,
	scientific: Scientific_Settings,
}

Interpretation :: enum i32 {
	Magnitude,
	Signed,
	Confidence,
}

Distribution :: enum i32 {
	Continuous,
	Bands,
	Contours_Only,
}

// Colors are sRGB, as supplied by the GUI color picker.
Scientific_Settings :: struct {
	interpretation:      Interpretation,
	distribution:        Distribution,
	palette:             Palette,
	invert_palette:      bool,
	bands:               i32,
	show_contours:       bool,
	levels:              i32,
	thickness:           f32, // interactive framebuffer pixels
	line_color:          [3]f32,
	blend_by_confidence: bool,
	background:          [3]f32, // uniform fill or confidence neutral
}

effective_interpretation :: proc(interpretation: Interpretation, observable: Observable) -> Interpretation {
	if interpretation == .Signed && is_unsigned(observable) do return .Magnitude
	return interpretation
}

@(private)
Scientific_Renderer :: struct {
	program, palettes: u32,
}

// The provisional Engine owns this renderer even on partial failure.
@(private)
scientific_create :: proc(renderer: ^Scientific_Renderer) -> bool {
	renderer.program = graphics.render_program_create(
		#load("fullscreen.vert", string),
		#load("scientific.frag", string),
	)
	if renderer.program == 0 do return false

	// Each row holds the linear-light stops of one palette.
	width := 0
	for info in PALETTES do width = max(width, len(info.samples))
	linear, err := non_zero_make([][3]f32, width)
	if err != nil || linear == nil {
		fmt.eprintln("Could not allocate the scientific palette staging buffer")
		return false
	}
	defer delete(linear)
	gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &renderer.palettes)
	gl.impl_TextureStorage2D(renderer.palettes, 1, gl.RGB32F, i32(width), len(Palette))
	gl.impl_TextureParameteri(renderer.palettes, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.impl_TextureParameteri(renderer.palettes, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	for info, palette in PALETTES {
		for color, i in info.samples do linear[i] = srgb_to_linear(color)
		gl.impl_TextureSubImage2D(
			renderer.palettes,
			0,
			0,
			i32(palette),
			i32(len(info.samples)),
			1,
			gl.RGB,
			gl.FLOAT,
			raw_data(linear),
		)
	}
	return graphics.gl_succeeded("creating scientific palettes")
}

@(private)
scientific_destroy :: proc(renderer: ^Scientific_Renderer) {
	if renderer.palettes != 0 do gl.DeleteTextures(1, &renderer.palettes)
	if renderer.program != 0 do gl.DeleteProgram(renderer.program)
}

@(private)
scientific_draw :: proc(
	renderer: ^Scientific_Renderer,
	settings: Scientific_Settings,
	observable: Observable,
	origin: [2]i32,
	factor: i32,
	pixel_scale: f32,
) -> bool {
	interpretation := effective_interpretation(settings.interpretation, observable)
	gl.impl_UseProgram(renderer.program)
	gl.impl_Uniform2i(0, origin.x, origin.y)
	gl.impl_Uniform1i(1, factor)
	gl.impl_Uniform1i(2, i32(interpretation))
	gl.impl_Uniform1i(3, i32(settings.distribution))
	// Grayscale is an exact linear-light ramp and needs no texture lookup.
	gl.impl_Uniform1i(4, -1 if settings.palette == .Grayscale else i32(settings.palette))
	gl.impl_Uniform1i(5, i32(len(PALETTES[settings.palette].samples) - 1))
	gl.impl_Uniform1i(6, i32(settings.invert_palette))
	gl.impl_Uniform1i(7, settings.bands)
	gl.impl_Uniform1i(8, i32(settings.blend_by_confidence && interpretation != .Confidence))
	background := srgb_to_linear(settings.background)
	gl.impl_Uniform3f(9, background.x, background.y, background.z)
	levels: i32
	if settings.show_contours || settings.distribution == .Contours_Only {
		levels = settings.levels
		line := srgb_to_linear(settings.line_color)
		gl.impl_Uniform3f(11, line.x, line.y, line.z)
		// The contour search radius, in samples, grows with the scaled
		// thickness. It covers about the same distance in cells as in the
		// interactive view, and bisection keeps its cost logarithmic.
		gl.impl_Uniform1f(12, settings.thickness * pixel_scale)
	}
	gl.impl_Uniform1i(10, levels)
	gl.impl_BindTextureUnit(1, renderer.palettes)
	gl.impl_BindSampler(1, 0)
	if !graphics.gl_succeeded("preparing the scientific draw") do return false
	gl.impl_DrawArrays(gl.TRIANGLES, 0, 3)
	return graphics.gl_succeeded("drawing the scientific visualization")
}
