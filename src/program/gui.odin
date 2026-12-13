package program

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:os"
import "primordia:visualization"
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
MIN_CENTRAL_WIDTH :: 1000
FONT_SIZE :: 18
FRAME_PADDING_Y :: 5
INITIAL_BAR_HEIGHT :: FONT_SIZE + 2 * FRAME_PADDING_Y

// System fonts with Greek glyphs for the preset names, in order of preference.
// Noto Sans has narrower digits than DejaVu Sans, which lets the sidebar show
// every significant digit of the preset diffusion scales. If none is installed,
// ImGui's built-in font draws Greek letters as its fallback glyph, and the rest
// of each name still identifies the preset.
FONT_PATHS :: [?]struct {
	regular, bold: cstring,
} {
	{"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf", "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf"},
	{"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"},
	{
		"/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
		"/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
	},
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
// cell count and diffusion scale. A zero cell count denotes no reference.
Gui :: struct {
	imgui_context:         ^imgui.Context,
	bold_font:             ^imgui.Font,
	logo:                  ^image.Image,
	logo_texture:          u32,
	logo_texture_size:     [2]i32,
	auto_scale_diffusion:  bool,
	scale_reference_cells: int,
	scale_reference_s:     f64,
	simulation_feedback:   Simulation_Feedback,
	visualization_sidebar: Visualization_Sidebar,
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

	font, bold_font: ^imgui.Font
	for path in FONT_PATHS {
		if !os.exists(string(path.regular)) do continue
		font = imgui.FontAtlas_AddFontFromFileTTF(io.Fonts, path.regular, FONT_SIZE)
		if font == nil do continue
		if os.exists(string(path.bold)) {
			bold_font = imgui.FontAtlas_AddFontFromFileTTF(io.Fonts, path.bold, FONT_SIZE)
		}
		break
	}
	if font == nil {
		fmt.eprintln("No system font with Greek glyphs was found; using the Dear ImGui default font")
		font = imgui.FontAtlas_AddFontDefaultVector(io.Fonts)
	}
	if bold_font == nil do bold_font = font

	imgui.StyleColorsDark()
	style := imgui.GetStyle()
	style.FontSizeBase = FONT_SIZE
	style.WindowPadding = {12, 14}
	style.WindowRounding = 0
	style.WindowBorderSize = 0
	style.FramePadding = {8, FRAME_PADDING_Y}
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
	colors[imgui.Col.MenuBarBg] = {0.196, 0.188, 0.184, 1}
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
	colors[imgui.Col.ModalWindowDimBg] = {0.114, 0.125, 0.129, 0.6}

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

	return {imgui_context = imgui_context, bold_font = bold_font, logo = logo, auto_scale_diffusion = true}, true
}

gui_destroy :: proc(gui: ^Gui) {
	gl.DeleteTextures(1, &gui.logo_texture)
	image.destroy(gui.logo)
	imgui_opengl3.Shutdown()
	imgui_glfw.Shutdown()
	imgui.DestroyContext(gui.imgui_context)
}

// False for the first drawable frame after any focus loss, even if
// focus has already returned. Shared by dropdowns and numeric inputs.
gui_window_focused: bool

gui_begin_frame :: proc(window_focused: bool) {
	gui_window_focused = window_focused
	imgui_opengl3.NewFrame()
	imgui_glfw.NewFrame()
	imgui.NewFrame()
}

gui_render :: proc() {
	imgui.Render()
	imgui_opengl3.RenderDrawData(imgui.GetDrawData())
}

Gui_Layout :: struct {
	bar_height, central_width, central_content_height: f32,
	sidebar_height, footer_y:                          f32,
	framebuffer_size:                                  [2]i32,
	framebuffer_scale:                                 [2]f64,
}

gui_layout :: proc(framebuffer_size: [2]i32) -> Gui_Layout {
	io := imgui.GetIO()
	style := imgui.GetStyle()
	sidebar_height := io.DisplaySize.y
	bar_height := min(imgui.GetFrameHeight(), sidebar_height)
	// A section heading and a row of buttons, as gui_export_footer draws them.
	footer_height :=
		2 * style.WindowPadding.y +
		imgui.GetFontSize() +
		2 * style.SeparatorTextPadding.y +
		style.ItemSpacing.y +
		imgui.GetFrameHeight()
	return {
		bar_height = bar_height,
		central_width = max(0, io.DisplaySize.x - 2 * SIDEBAR_WIDTH),
		central_content_height = sidebar_height - bar_height,
		sidebar_height = sidebar_height,
		footer_y = max(0, sidebar_height - footer_height),
		framebuffer_size = framebuffer_size,
		framebuffer_scale = {f64(io.DisplayFramebufferScale.x), f64(io.DisplayFramebufferScale.y)},
	}
}

Simulation_Viewport :: struct {
	framebuffer:  visualization.Viewport,
	origin, size: [2]f64, // upper-left origin in GLFW/ImGui window coordinates
}

simulation_viewport :: proc(layout: Gui_Layout, dims: [2]int) -> Simulation_Viewport {
	if layout.central_content_height <= 0 || layout.central_width <= 0 do return {}
	scale := layout.framebuffer_scale
	if scale.x <= 0 || scale.y <= 0 do return {}

	// Round the GUI edges to pixel boundaries, then fit in framebuffer
	// pixels. Input and the selection overlay use that same fitted rectangle.
	left := i32(math.round(SIDEBAR_WIDTH * scale.x))
	right := i32(math.round(f64(SIDEBAR_WIDTH + layout.central_width) * scale.x))
	top := i32(math.round(f64(layout.bar_height) * scale.y))
	height := layout.framebuffer_size.y - top
	viewport := visualization.fit_viewport({{left, 0}, {right - left, height}}, dims)
	if viewport.size.x == 0 do return {}

	framebuffer_top := layout.framebuffer_size.y - viewport.origin.y - viewport.size.y
	return {
		viewport,
		[2]f64{f64(viewport.origin.x), f64(framebuffer_top)} / scale,
		[2]f64{f64(viewport.size.x), f64(viewport.size.y)} / scale,
	}
}

// Each sidebar scrolls independently. Always call imgui.End afterwards.
sidebar_begin :: proc(name: cstring, position: imgui.Vec2, height: f32, extra_flags: imgui.WindowFlags = {}) -> bool {
	flags :=
		imgui.WindowFlags{.NoTitleBar, .NoResize, .NoMove, .NoCollapse, .NoSavedSettings, .NoDocking, .NoNavInputs} |
		extra_flags
	imgui.SetNextWindowPos(position)
	imgui.SetNextWindowSize({SIDEBAR_WIDTH, height})
	imgui.PushStyleVarImVec2(.WindowMinSize, {1, 1})
	visible := imgui.Begin(name, nil, flags)
	imgui.PopStyleVar()
	return visible
}

primary_section :: proc(title: cstring, bold_font: ^imgui.Font) -> bool {
	imgui.Spacing()
	imgui.PushFontFloat(bold_font, 0)
	open := imgui.CollapsingHeader(title, {.DefaultOpen})
	imgui.PopFont()
	return open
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

show_rejection :: proc(label, reason, current: cstring) {
	error_text(fmt.ctprintf("%s not applied. %s Using %s.", label, reason, current))
}
