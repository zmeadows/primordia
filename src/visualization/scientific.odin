package visualization

import "core:fmt"
import "core:math"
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

Palette :: enum i32 {
	Grayscale,
	Inferno,
	Blue_Neutral_Red,
	Pearson,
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

@(rodata, private)
GRAYSCALE := [2][3]f32{{0, 0, 0}, {1, 1, 1}}

// 11-class RdBu in reverse order, from https://colorbrewer2.org/export/colorbrewer.json.
// This product includes color specifications and designs developed by Cynthia Brewer
// (http://colorbrewer.org/). See COLORBREWER-LICENSE.txt.
@(rodata, private)
DIVERGING := [?][3]f32 {
	{5.0 / 255, 48.0 / 255, 97.0 / 255},
	{33.0 / 255, 102.0 / 255, 172.0 / 255},
	{67.0 / 255, 147.0 / 255, 195.0 / 255},
	{146.0 / 255, 197.0 / 255, 222.0 / 255},
	{209.0 / 255, 229.0 / 255, 240.0 / 255},
	{247.0 / 255, 247.0 / 255, 247.0 / 255},
	{253.0 / 255, 219.0 / 255, 199.0 / 255},
	{244.0 / 255, 165.0 / 255, 130.0 / 255},
	{214.0 / 255, 96.0 / 255, 77.0 / 255},
	{178.0 / 255, 24.0 / 255, 43.0 / 255},
	{103.0 / 255, 0.0 / 255, 31.0 / 255},
}

// Pearson (Science 261, 1993, Fig. 2) puts blue at A = 0.2 and red at
// A = 1. We put yellow at A = 0.6 and interpolate in linear light.
@(rodata, private)
PEARSON := [3][3]f32{{0, 0, 1}, {1, 1, 0}, {1, 0, 0}}

@(private)
palette_stops :: proc(palette: Palette) -> [][3]f32 {
	switch palette {
	case .Grayscale:
		return GRAYSCALE[:]
	case .Inferno:
		return INFERNO[:]
	case .Blue_Neutral_Red:
		return DIVERGING[:]
	case .Pearson:
		return PEARSON[:]
	}
	unreachable()
}

@(private)
srgb_to_linear :: proc(color: [3]f32) -> [3]f32 {
	linear: [3]f32
	for c, i in color {
		linear[i] = c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
	}
	return linear
}

// The preview uses the same stops and linear interpolation as the renderer.
palette_color_srgb :: proc(palette: Palette, t: f32) -> [3]f32 {
	stops := palette_stops(palette)
	position := clamp(t, 0, 1) * f32(len(stops) - 1)
	i := int(position)
	weight := position - f32(i)
	linear := srgb_to_linear(stops[i]) * (1 - weight) + srgb_to_linear(stops[min(i + 1, len(stops) - 1)]) * weight
	color: [3]f32
	for c, channel in linear {
		color[channel] = 12.92 * c if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
	}
	return color
}

@(private)
Scientific_Renderer :: struct {
	program, palettes: u32,
}

@(private)
scientific_create :: proc(renderer: ^Scientific_Renderer) -> bool {
	renderer.program = graphics.render_program_create(
		#load("fullscreen.vert", string),
		#load("scientific.frag", string),
	)
	if renderer.program == 0 do return false

	// Each row holds the linear-light stops of one palette.
	gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &renderer.palettes)
	gl.impl_TextureStorage2D(renderer.palettes, 1, gl.RGB32F, len(INFERNO), len(Palette))
	gl.impl_TextureParameteri(renderer.palettes, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.impl_TextureParameteri(renderer.palettes, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	for palette in Palette {
		stops := palette_stops(palette)
		linear: [len(INFERNO)][3]f32
		for color, i in stops do linear[i] = srgb_to_linear(color)
		gl.impl_TextureSubImage2D(renderer.palettes, 0, 0, i32(palette), i32(len(stops)), 1, gl.RGB, gl.FLOAT, &linear)
	}
	if err := gl.impl_GetError(); err != gl.NO_ERROR {
		fmt.eprintfln("OpenGL error %#x while creating scientific palettes", err)
		return false
	}
	return true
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
) {
	interpretation := effective_interpretation(settings.interpretation, observable)
	gl.UseProgram(renderer.program)
	gl.Uniform2i(0, origin.x, origin.y)
	gl.Uniform1i(1, factor)
	gl.Uniform1i(2, i32(interpretation))
	gl.Uniform1i(3, i32(settings.distribution))
	gl.Uniform1i(4, i32(settings.palette))
	gl.Uniform1i(5, i32(len(palette_stops(settings.palette)) - 1))
	gl.Uniform1i(6, i32(settings.invert_palette))
	gl.Uniform1i(7, settings.bands)
	gl.Uniform1i(8, i32(settings.blend_by_confidence && interpretation != .Confidence))
	background := srgb_to_linear(settings.background)
	gl.Uniform3f(9, background.x, background.y, background.z)
	levels: i32
	if settings.show_contours || settings.distribution == .Contours_Only {
		levels = settings.levels
		line := srgb_to_linear(settings.line_color)
		gl.Uniform3f(11, line.x, line.y, line.z)
		// The contour search radius, in samples, grows with the scaled
		// thickness. It covers about the same distance in cells as in the
		// interactive view, and bisection keeps its cost logarithmic.
		gl.Uniform1f(12, settings.thickness * pixel_scale)
	}
	gl.Uniform1i(10, levels)
	gl.BindTextureUnit(1, renderer.palettes)
	gl.BindSampler(1, 0)
	gl.DrawArrays(gl.TRIANGLES, 0, 3)
}
