package program

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:os"
import gl "vendor:OpenGL"
import "vendor:glfw"

import "../../vendor/imgui"
import imgui_glfw "../../vendor/imgui/imgui_impl_glfw"
import imgui_opengl3 "../../vendor/imgui/imgui_impl_opengl3"

// Layout in GLFW screen coordinates. The simulation sidebar runs along the
// left edge and the visualization sidebar along the right; the simulation
// fills the region between them. The font size is in pixels at an output
// scale of 1.
WINDOW_HEIGHT :: 1200
SIDEBAR_WIDTH :: 320
FONT_SIZE :: 18

// System fonts with Greek glyphs for the preset names, in order of preference.
// Noto Sans has narrower digits than DejaVu Sans, which lets the sidebar show
// every significant digit of the preset diffusion scales. If none is installed,
// ImGui's built-in font draws Greek letters as its fallback glyph, and the rest
// of each name still identifies the preset.
FONT_PATHS :: [?]cstring {
	"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
}

// The interface follows the gruvbox dark palette, like the logo.
ACCENT :: imgui.Vec4{0.259, 0.482, 0.345, 1}
ACCENT_HOVERED :: imgui.Vec4{0.31, 0.55, 0.40, 1}
ACCENT_ACTIVE :: imgui.Vec4{0.22, 0.42, 0.30, 1}
SECTION_COLOR :: imgui.Vec4{0.659, 0.600, 0.518, 1}
MODIFIED_COLOR :: imgui.Vec4{0.980, 0.741, 0.184, 1}
ERROR_COLOR :: imgui.Vec4{0.984, 0.286, 0.204, 1}

// Item width that fills the rest of the line.
FILL :: -math.F32_MIN

// The PNG has straight (non-premultiplied) alpha, which matches the blending of
// the ImGui OpenGL backend. The arbitrary colors of its transparent pixels
// matter only to filtering that ignores alpha.
LOGO_PNG :: #load("../../assets/primordia_logo.png")

// The fraction of the sidebar width that the logo spans.
LOGO_WIDTH_FRACTION :: 0.75

// The logo texture holds the logo resampled to the pixel size at which the
// simulation sidebar draws it, and is replaced when that size changes.
//
// While auto-scaling is enabled, grid changes set s from a valid reference
// pair of grid dimensions and diffusion scale rather than from the previous s,
// so returning to the reference dimensions restores its s exactly.
Gui :: struct {
	imgui_context:         ^imgui.Context,
	logo:                  ^image.Image,
	logo_texture:          u32,
	logo_texture_size:     [2]i32,
	auto_scale_diffusion:  bool,
	scale_reference_valid: bool,
	scale_reference_dims:  [2]int,
	scale_reference_s:     f64,
}

// Call with the window's OpenGL context current and application callbacks installed.
gui_create :: proc(window: glfw.WindowHandle) -> (gui: Gui, ok: bool) {
	imgui.CHECKVERSION()
	imgui_context := imgui.CreateContext()
	if imgui_context == nil {
		fmt.eprintln("Could not create the Dear ImGui context")
		return {}, false
	}
	defer if !ok do imgui.DestroyContext(imgui_context)
	io := imgui.GetIO()
	io.IniFilename = nil

	font: ^imgui.Font
	for path in FONT_PATHS {
		if !os.exists(string(path)) do continue
		font = imgui.FontAtlas_AddFontFromFileTTF(io.Fonts, path, FONT_SIZE)
		if font != nil do break
	}
	if font == nil {
		fmt.eprintln("No system font with Greek glyphs was found; using the Dear ImGui default font")
		imgui.FontAtlas_AddFontDefaultVector(io.Fonts)
	}

	imgui.StyleColorsDark()
	style := imgui.GetStyle()
	style.FontSizeBase = FONT_SIZE
	style.WindowPadding = {12, 14}
	style.WindowRounding = 0
	style.WindowBorderSize = 0
	style.FramePadding = {8, 5}
	style.FrameRounding = 4
	style.PopupRounding = 4
	style.GrabRounding = 4
	style.ItemSpacing = {8, 8}
	style.ItemInnerSpacing = {4, 6}
	style.ScrollbarSize = 10
	style.SeparatorTextBorderSize = 1
	style.SeparatorTextPadding = {0, 4}

	colors := &style.Colors
	colors[imgui.Col.Text] = {0.922, 0.859, 0.698, 1}
	colors[imgui.Col.TextDisabled] = {0.573, 0.514, 0.455, 1}
	colors[imgui.Col.WindowBg] = {0.157, 0.157, 0.157, 1}
	colors[imgui.Col.PopupBg] = {0.196, 0.188, 0.184, 0.98}
	colors[imgui.Col.Border] = {0.235, 0.220, 0.212, 1}
	colors[imgui.Col.FrameBg] = {0.235, 0.220, 0.212, 1}
	colors[imgui.Col.FrameBgHovered] = {0.314, 0.286, 0.271, 1}
	colors[imgui.Col.FrameBgActive] = {0.400, 0.361, 0.329, 1}
	colors[imgui.Col.Button] = {0.314, 0.286, 0.271, 1}
	colors[imgui.Col.ButtonHovered] = {0.400, 0.361, 0.329, 1}
	colors[imgui.Col.ButtonActive] = {0.486, 0.435, 0.392, 1}
	colors[imgui.Col.Header] = {0.314, 0.286, 0.271, 1}
	colors[imgui.Col.HeaderHovered] = {0.400, 0.361, 0.329, 1}
	colors[imgui.Col.HeaderActive] = {0.486, 0.435, 0.392, 1}
	colors[imgui.Col.Separator] = {0.314, 0.286, 0.271, 1}
	colors[imgui.Col.ScrollbarBg] = {0, 0, 0, 0}
	colors[imgui.Col.TextSelectedBg] = {0.271, 0.522, 0.533, 0.6}
	colors[imgui.Col.NavCursor] = {0.514, 0.647, 0.596, 1}

	// The GLFW backend chains the existing callbacks and restores them at shutdown.
	if !imgui_glfw.InitForOpenGL(window, true) {
		fmt.eprintln("Could not initialize the Dear ImGui GLFW backend")
		return {}, false
	}
	defer if !ok do imgui_glfw.Shutdown()

	platform := imgui.GetPlatformIO()
	backend_get_clipboard_text = platform.Platform_GetClipboardTextFn
	platform.Platform_GetClipboardTextFn = get_clipboard_text

	if !imgui_opengl3.Init("#version 460 core") {
		fmt.eprintln("Could not initialize the Dear ImGui OpenGL backend")
		return {}, false
	}
	defer if !ok do imgui_opengl3.Shutdown()

	if !imgui_opengl3.CreateDeviceObjects() {
		fmt.eprintln("Could not create the Dear ImGui OpenGL resources")
		return {}, false
	}

	logo, logo_error := png.load_from_bytes(LOGO_PNG, {.alpha_add_if_missing})
	if logo_error != nil {
		fmt.eprintln("Could not decode the logo:", logo_error)
		return {}, false
	}
	assert(logo.channels == 4 && logo.depth == 8)

	return {imgui_context = imgui_context, logo = logo, auto_scale_diffusion = true}, true
}

gui_destroy :: proc(gui: ^Gui) {
	gl.DeleteTextures(1, &gui.logo_texture)
	image.destroy(gui.logo)
	imgui_opengl3.Shutdown()
	imgui_glfw.Shutdown()
	imgui.DestroyContext(gui.imgui_context)
}

gui_begin_frame :: proc() {
	imgui_opengl3.NewFrame()
	imgui_glfw.NewFrame()
	imgui.NewFrame()
}

gui_render :: proc() {
	imgui.Render()
	imgui_opengl3.RenderDrawData(imgui.GetDrawData())
}

// Begins a fixed sidebar spanning the window height at x, in window
// coordinates, which scrolls independently when its content is taller. Always
// call imgui.End afterwards; draw the content only if this returns true.
sidebar_begin :: proc(name: cstring, x: f32) -> bool {
	flags := imgui.WindowFlags {
		.NoTitleBar,
		.NoResize,
		.NoMove,
		.NoCollapse,
		.NoSavedSettings,
		.NoDocking,
		.NoNavInputs,
	}
	imgui.SetNextWindowPos({x, 0})
	imgui.SetNextWindowSize({SIDEBAR_WIDTH, imgui.GetIO().DisplaySize.y})
	return imgui.Begin(name, nil, flags)
}

section :: proc(title: cstring) {
	imgui.Spacing()
	imgui.PushStyleColorImVec4(.Text, SECTION_COLOR)
	imgui.SeparatorText(title)
	imgui.PopStyleColor()
}

error_text :: proc(text: cstring) {
	imgui.PushStyleColorImVec4(.Text, ERROR_COLOR)
	imgui.TextWrappedUnformatted(text)
	imgui.PopStyleColor()
}
