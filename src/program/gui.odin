package program

import "core:c/libc"
import "core:fmt"
import "core:image"
import "core:image/png"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:strings"
import gl "vendor:OpenGL"
import "vendor:glfw"
import stbi "vendor:stb/image"

import cmn "primordia:common"
import "primordia:rds"
import "primordia:visualization"

import "../../vendor/imgui"
import imgui_glfw "../../vendor/imgui/imgui_impl_glfw"
import imgui_opengl3 "../../vendor/imgui/imgui_impl_opengl3"

// Layout in GLFW screen coordinates. The simulation fills the window to the
// right of the sidebar. The font size is in pixels at an output scale of 1.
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

@(rodata)
PATTERN_PRESET_NAMES := [rds.Pattern_Preset]cstring {
	.Alpha_Wave_Chaos          = "α — Wave Chaos",
	.Beta_Phase_Turbulence     = "β — Phase Turbulence",
	.Gamma_Oscillating_Stripes = "γ — Oscillating Stripes",
	.Delta_Hexagonal_Lattice   = "δ — Hexagonal Lattice",
	.Delta_Turing_Instability  = "δ — Turing Instability",
	.Epsilon_Chaotic_Mitosis   = "ε — Chaotic Mitosis",
	.Zeta_Disturbed_Lattice    = "ζ — Disturbed Lattice",
	.Eta_Spots_And_Worms       = "η — Spots and Worms",
	.Theta_Connected_Labyrinth = "θ — Connected Labyrinth",
	.Iota_Negative_Spots       = "ι — Negative Spots",
	.Kappa_Coral_Maze          = "κ — Coral Maze",
	.Lambda_Stable_Mitosis     = "λ — Stable Mitosis",
	.Mu_Growing_Worms          = "μ — Growing Worms",
	.Nu_Autosolitons           = "ν — Autosolitons",
	.Xi_Spiral_Waves           = "ξ — Spiral Waves",
	.Pi_Localized_Structures   = "π — Localized Structures",
	.Rho_Negative_Bubbles      = "ρ — Negative Bubbles",
	.Sigma_Positive_Bubbles    = "σ — Positive Bubbles",
}

// The interface follows the gruvbox dark palette, like the logo.
ACCENT :: imgui.Vec4{0.259, 0.482, 0.345, 1}
ACCENT_HOVERED :: imgui.Vec4{0.31, 0.55, 0.40, 1}
ACCENT_ACTIVE :: imgui.Vec4{0.22, 0.42, 0.30, 1}
SECTION_COLOR :: imgui.Vec4{0.659, 0.600, 0.518, 1}
MODIFIED_COLOR :: imgui.Vec4{0.980, 0.741, 0.184, 1}
ERROR_COLOR :: imgui.Vec4{0.984, 0.286, 0.204, 1}

// The PNG has straight (non-premultiplied) alpha, which matches the blending of
// the ImGui OpenGL backend. The arbitrary colors of its transparent pixels
// matter only to filtering that ignores alpha.
LOGO_PNG :: #load("../../assets/primordia_logo.png")

// The fraction of the sidebar width that the logo spans.
LOGO_WIDTH_FRACTION :: 0.75

// The logo texture holds the logo resampled to the pixel size at which the
// sidebar draws it, and is replaced when that size changes.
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

// Copies a preset's settings with explicit grid dimensions, which the sidebar
// edits. The preset definitions themselves are never modified.
preset_settings :: proc(preset: rds.Pattern_Preset) -> rds.Reaction_Diffusion_Settings {
	settings := rds.pattern_preset_settings(preset)
	dims, ok := cmn.extract_dimensions(settings.dims)
	assert(ok, "Invalid preset grid dimensions")
	settings.dims = dims
	return settings
}

// Draws the fixed sidebar along the left edge of the window. Mathematical edits
// replace settings, whose grid dimensions must be explicit, and are accepted
// only while configuring. The buttons change the phase. A simulation error
// disables starting.
gui_sidebar :: proc(
	gui: ^Gui,
	preset: ^rds.Pattern_Preset,
	settings: ^rds.Reaction_Diffusion_Settings,
	phase: ^Phase,
	simulation_error: cstring,
	statistics: Runtime_Statistics,
	visual_config: ^visualization.Configuration,
	appearance: ^visualization.Appearance,
	visualization_error: cstring,
) {
	flags := imgui.WindowFlags {
		.NoTitleBar,
		.NoResize,
		.NoMove,
		.NoCollapse,
		.NoSavedSettings,
		.NoDocking,
		.NoNavInputs,
	}
	imgui.SetNextWindowPos({0, 0})
	imgui.SetNextWindowSize({SIDEBAR_WIDTH, imgui.GetIO().DisplaySize.y})
	defer imgui.End()
	if !imgui.Begin("Configuration", nil, flags) do return

	style := imgui.GetStyle()
	FILL :: -math.F32_MIN

	section :: proc(title: cstring) {
		imgui.Spacing()
		imgui.PushStyleColorImVec4(.Text, SECTION_COLOR)
		imgui.SeparatorText(title)
		imgui.PopStyleColor()
	}

	// A narrow label column for the domain symbols, leaving the decimal fields
	// wide enough for all significant digits.
	symbol_label :: proc(symbol: cstring, description: cstring) {
		imgui.AlignTextToFramePadding()
		imgui.TextUnformatted(symbol)
		imgui.SetItemTooltip("%s", description)
		imgui.SameLine(imgui.GetStyle().WindowPadding.x + 2 * imgui.GetFontSize())
	}

	// GPU filtering of the logo several times smaller than its pixel size would
	// blur or alias it, and would blend the colors of transparent pixels into
	// its edges. Instead it is resampled once, with premultiplied alpha in linear
	// light, to exactly the framebuffer pixels it covers, and drawn 1:1 at a
	// whole-pixel position. It is drawn before the disabled block, which would
	// dim it.
	scale := imgui.GetIO().DisplayFramebufferScale.x
	logo_pixels: [2]i32
	logo_pixels.x = i32(math.round(LOGO_WIDTH_FRACTION * imgui.GetWindowWidth() * scale))
	logo_pixels.y = i32(math.round(f32(logo_pixels.x) * f32(gui.logo.height) / f32(gui.logo.width)))
	if logo_pixels != gui.logo_texture_size {
		resampled := make([]u8, 4 * logo_pixels.x * logo_pixels.y, context.temp_allocator)
		stbi.resize_uint8_srgb(
			raw_data(gui.logo.pixels),
			i64(gui.logo.width),
			i64(gui.logo.height),
			0,
			raw_data(resampled),
			i64(logo_pixels.x),
			i64(logo_pixels.y),
			0,
			.RGBA,
		)

		gl.DeleteTextures(1, &gui.logo_texture)
		gl.CreateTextures(gl.TEXTURE_2D, 1, &gui.logo_texture)
		gl.TextureStorage2D(gui.logo_texture, 1, gl.RGBA8, logo_pixels.x, logo_pixels.y)
		gl.TextureSubImage2D(
			gui.logo_texture,
			0,
			0,
			0,
			logo_pixels.x,
			logo_pixels.y,
			gl.RGBA,
			gl.UNSIGNED_BYTE,
			raw_data(resampled),
		)
		gl.TextureParameteri(gui.logo_texture, gl.TEXTURE_MIN_FILTER, gl.LINEAR)
		gl.TextureParameteri(gui.logo_texture, gl.TEXTURE_MAG_FILTER, gl.LINEAR)
		gl.TextureParameteri(gui.logo_texture, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE)
		gl.TextureParameteri(gui.logo_texture, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE)
		gui.logo_texture_size = logo_pixels
	}
	// The sidebar window sits at the origin, so its coordinates are screen coordinates.
	logo_x := math.round((imgui.GetWindowWidth() * scale - f32(logo_pixels.x)) / 2) / scale
	logo_y := math.round(imgui.GetCursorPosY() * scale) / scale
	imgui.SetCursorPos({logo_x, logo_y})
	imgui.Image({_TexID = imgui.TextureID(gui.logo_texture)}, {f32(logo_pixels.x), f32(logo_pixels.y)} / scale)

	imgui.BeginDisabled(phase^ != .Configuring)

	previous_dims := settings.dims.([2]int)
	previous_s := settings.diffusion.s
	preset_loaded := false

	section("Preset")
	imgui.SetNextItemWidth(FILL)
	if imgui.BeginCombo("##preset", PATTERN_PRESET_NAMES[preset^], {.HeightLargest}) {
		for name, candidate in PATTERN_PRESET_NAMES {
			selected := candidate == preset^
			if imgui.Selectable(name, selected) {
				preset^ = candidate
				settings^ = preset_settings(candidate)
				preset_loaded = true
			}
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	modified := settings^ != preset_settings(preset^)
	imgui.BeginDisabled(!modified)
	if imgui.Button("Restore Preset") {
		settings^ = preset_settings(preset^)
		preset_loaded = true
	}
	imgui.EndDisabled()
	if modified {
		imgui.SameLine()
		imgui.TextColored(MODIFIED_COLOR, "Modified")
	}

	section("Reaction")
	symbol_label("f", "Feed rate")
	input_decimal("##f", &settings.fk.f, 0.0001)
	symbol_label("k", "Kill rate")
	input_decimal("##k", &settings.fk.k, 0.0001)

	section("Diffusion")
	symbol_label("r", "Diffusion ratio D_A / D_B")
	input_decimal("##r", &settings.diffusion.r, 0.1)
	symbol_label("s", "Diffusion scale, with D_A = s²")
	input_decimal("##s", &settings.diffusion.s, 0.1)
	imgui.Checkbox("Auto-scale with resolution", &gui.auto_scale_diffusion)
	imgui.SetItemTooltip(
		"Adjust s when changing grid dimensions to preserve physical domain area.\nDisable to change domain size instead.",
	)

	section("Grid")
	// ImGui edits the dimensions as 64-bit integers in place.
	#assert(size_of(int) == size_of(i64))
	dims := &settings.dims.([2]int)
	grid_preset_name :: proc(grid: cmn.Grid_Dimensions_Preset, dims: [2]int) -> cstring {
		name, _ := strings.replace_all(fmt.tprint(grid), "_", " ", context.temp_allocator)
		return fmt.ctprintf("%s (%d × %d)", name, dims[0], dims[1])
	}
	grid_preview: cstring = "Custom"
	for grid in cmn.Grid_Dimensions_Preset {
		grid_dims, _ := cmn.extract_dimensions(grid)
		if grid_dims == dims^ do grid_preview = grid_preset_name(grid, grid_dims)
	}
	imgui.SetNextItemWidth(FILL)
	if imgui.BeginCombo("##grid", grid_preview, {.HeightLargest}) {
		for grid in cmn.Grid_Dimensions_Preset {
			grid_dims, _ := cmn.extract_dimensions(grid)
			selected := grid_dims == dims^
			if imgui.Selectable(grid_preset_name(grid, grid_dims), selected) do dims^ = grid_dims
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	times_width := imgui.CalcTextSize("×").x
	dimension_width := (imgui.GetContentRegionAvail().x - times_width - 2 * style.ItemSpacing.x) / 2
	imgui.SetNextItemWidth(dimension_width)
	imgui.InputScalar("##width", .S64, &dims[0])
	imgui.SetItemTooltip("Width in cells")
	imgui.SameLine()
	imgui.TextUnformatted("×")
	imgui.SameLine()
	imgui.SetNextItemWidth(FILL)
	imgui.InputScalar("##height", .S64, &dims[1])
	imgui.SetItemTooltip("Height in cells")

	// The physical domain spans W/s by H/s, so scaling s by the square root of
	// the change in cell count preserves its area, and its shape when the aspect
	// ratio is kept. A loaded preset or an edited s is authoritative and becomes
	// the new reference once the dimensions are valid; so does the current s on
	// enabling. Invalid intermediate dimensions leave s and the reference alone.
	// A scaled s that the model rejects is shown as an error like any other.
	if !gui.auto_scale_diffusion || preset_loaded || settings.diffusion.s != previous_s {
		gui.scale_reference_valid = false
	}
	if _, valid := cmn.extract_dimensions(dims^); valid && gui.auto_scale_diffusion {
		if !gui.scale_reference_valid {
			gui.scale_reference_valid = true
			gui.scale_reference_dims = dims^
			gui.scale_reference_s = settings.diffusion.s
		} else if dims^ != previous_dims {
			width_ratio := f64(dims[0]) / f64(gui.scale_reference_dims[0])
			height_ratio := f64(dims[1]) / f64(gui.scale_reference_dims[1])
			settings.diffusion.s = gui.scale_reference_s * math.sqrt(width_ratio * height_ratio)
		}
	}

	section("Initial Condition")
	Initial_Condition :: struct {
		name: cstring,
		init: rds.InitCond_Apply_Fn,
	}
	initial_conditions := [?]Initial_Condition {
		{"Pearson Square", rds.apply_pearson_square},
		{"Symmetric Square", rds.make_square_apply_fn(1 / 2.)},
		{"Equilibrium Noise", rds.apply_equilibrium_noise},
		{"Random Rectangles — Red", rds.apply_xi_rectangles},
		{"Random Rectangles — Blue", rds.apply_blue_rectangles},
		{"Negative Spot Clusters", rds.apply_negative_spot_clusters},
		{"Sparse Positive Spots", rds.apply_sparse_positive_spots},
		{"Red Islands", rds.make_bubble_islands_apply_fn(false)},
		{"Blue Islands", rds.make_bubble_islands_apply_fn(true)},
	}
	initial_condition_preview: cstring = "Custom"
	for candidate in initial_conditions {
		if candidate.init == settings.init do initial_condition_preview = candidate.name
	}
	imgui.SetNextItemWidth(FILL)
	if imgui.BeginCombo("##initial_condition", initial_condition_preview, {.HeightLargest}) {
		for candidate in initial_conditions {
			selected := candidate.init == settings.init
			if imgui.Selectable(candidate.name, selected) do settings.init = candidate.init
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}
	imgui.AlignTextToFramePadding()
	imgui.TextUnformatted("Seed")
	imgui.SameLine()
	randomize_width := imgui.CalcTextSize("Randomize").x + 2 * style.FramePadding.x
	imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - randomize_width - style.ItemSpacing.x)
	imgui.InputScalar("##seed", .U64, &settings.seed)
	imgui.SameLine()
	if imgui.Button("Randomize") do settings.seed = rand.uint64()

	imgui.EndDisabled()

	imgui.Spacing()
	imgui.Spacing()
	if simulation_error != nil {
		imgui.PushStyleColorImVec4(.Text, ERROR_COLOR)
		imgui.TextWrappedUnformatted(simulation_error)
		imgui.PopStyleColor()
	}
	button_height := 2 * imgui.GetFrameHeight()
	switch phase^ {
	case .Configuring:
		imgui.BeginDisabled(simulation_error != nil)
		imgui.PushStyleColorImVec4(.Button, ACCENT)
		imgui.PushStyleColorImVec4(.ButtonHovered, ACCENT_HOVERED)
		imgui.PushStyleColorImVec4(.ButtonActive, ACCENT_ACTIVE)
		if imgui.Button("Start Simulation", {FILL, button_height}) do phase^ = .Running
		imgui.PopStyleColor(3)
		imgui.EndDisabled()
		imgui.TextDisabled("Space or Enter starts, R randomizes.")
	case .Running:
		if imgui.Button("Pause", {FILL, button_height}) do phase^ = .Paused
		if imgui.Button("Return to Configuration", {FILL, 0}) do phase^ = .Configuring
		imgui.TextDisabled("Space pauses, Esc returns.")
	case .Paused:
		if imgui.Button("Resume", {FILL, button_height}) do phase^ = .Running
		if imgui.Button("Return to Configuration", {FILL, 0}) do phase^ = .Configuring
		imgui.TextDisabled("Space resumes, Esc returns.")
	}

	section("Statistics")
	statistic :: proc(label: cstring, description: cstring, value: cstring) {
		imgui.TextUnformatted(label)
		imgui.SetItemTooltip("%s", description)
		imgui.SameLine(imgui.GetStyle().WindowPadding.x + 4 * imgui.GetFontSize())
		imgui.TextUnformatted(value)
	}
	INACTIVE :: "—"
	statistic("Time", "Simulated time since the initial state", fmt.ctprintf("%.1f", statistics.simulated_time))
	rate: cstring = INACTIVE
	mcups: cstring = INACTIVE
	if statistics.rates_measured {
		rate = fmt.ctprintf("%.0f of %.0f per s", statistics.simulated_time_per_second, SIMULATED_TIME_PER_SECOND)
		mcups = fmt.ctprintf("%.0f", statistics.mcups)
	}
	statistic("Rate", "Simulated time per real second, and the target", rate)
	statistic("MCUPS", "Millions of completed cell updates per real second", mcups)
	fps: cstring = INACTIVE
	if statistics.frames_per_second > 0 do fps = fmt.ctprintf("%.0f", statistics.frames_per_second)
	statistic("FPS", "Frames drawn per real second", fps)

	imgui.Spacing()
	if imgui.CollapsingHeader("Visualization diagnostics") {
		gui_visualization(visual_config, appearance)
	}
	if visualization_error != nil {
		imgui.PushStyleColorImVec4(.Text, ERROR_COLOR)
		imgui.TextWrappedUnformatted(visualization_error)
		imgui.PopStyleColor()
	}
}

// Temporary diagnostics in the existing sidebar. Mathematical ranges and
// references are available through Configuration.
gui_visualization :: proc(config: ^visualization.Configuration, appearance: ^visualization.Appearance) {
	imgui.SetNextItemWidth(155)
	observable := i32(config.observable)
	if imgui.Combo(
		"Observable",
		&observable,
		"Concentration\x00Deviation\x00Species rate\x00Activity\x00Total rate\x00Curvature\x00Shape index\x00",
	) {
		config.observable = visualization.Observable(observable)
		config.normalization = visualization.default_normalization(
			config.observable,
			visualization.initial_transform(config.observable),
		)
		// Match each observable's existing default weighted view.
		appearance.signed_signal =
			config.observable == .Rate || config.observable == .Total_Rate || config.observable == .Shape_Index
	}
	if config.observable != .Activity && config.observable != .Total_Rate {
		imgui.SetNextItemWidth(155)
		species := i32(config.species)
		if imgui.Combo("Species", &species, "A\x00B\x00") do config.species = visualization.Species(species)
	}

	imgui.SetNextItemWidth(155)
	transform := i32(config.normalization.transform)
	if imgui.Combo("Transform", &transform, "Linear\x00Logarithmic\x00Asinh\x00") {
		config.normalization = visualization.default_normalization(
			config.observable,
			visualization.Transform(transform),
		)
	}

	imgui.SetNextItemWidth(155)
	sampling := i32(config.sampling)
	if config.sampling == .X4 do sampling = 3
	if imgui.Combo("Samples", &sampling, "Automatic\x001 × 1\x002 × 2\x004 × 4\x00") {
		config.sampling = .X4 if sampling == 3 else visualization.Sampling(sampling)
	}
	imgui.SetNextItemWidth(155)
	view := i32(appearance.diagnostic)
	if imgui.Combo("Display", &view, "Weighted\x00Magnitude\x00Signed signal\x00Confidence\x00") {
		appearance.diagnostic = visualization.Diagnostic(view)
	}
	if appearance.diagnostic == .Weighted && config.observable != .Concentration && config.observable != .Activity {
		imgui.Checkbox("Signed appearance", &appearance.signed_signal)
	}
}

// An FP64 field showing the shortest decimal that parses back to its value.
// ImGui parses the displayed text again when a field loses focus, so a shorter
// display format would round the value merely by clicking the field. The step
// buttons add in decimal: the sum is rounded to the decimal places of the value
// or the step, so 0.05 + 0.0001 gives 0.0501 rather than accumulating binary
// representation error. Values are neither clamped nor validated here.
input_decimal :: proc(label: cstring, value: ^f64, step: f64) {
	value_digits, value_exponent := shortest_decimal(value^)
	format := fmt.ctprintf("%%.%dg", value_digits)

	button_size := imgui.GetFrameHeight()
	spacing := imgui.GetStyle().ItemInnerSpacing.x
	imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - 2 * (button_size + spacing))
	imgui.InputScalar(label, .Double, value, format = format, flags = {.CharsScientific})

	imgui.PushID(label)
	imgui.PushItemFlag({.ButtonRepeat}, true)
	for direction, i in ([2]f64{-1, 1}) {
		imgui.SameLine(0, spacing)
		if !imgui.Button("-" if i == 0 else "+", {button_size, button_size}) do continue

		step_digits, step_exponent := shortest_decimal(step)
		places := max(int(value_digits) - 1 - value_exponent, int(step_digits) - 1 - step_exponent, 0)
		sum := value^ + direction * step
		_, sum_exponent := shortest_decimal(sum)
		digits := i32(clamp(sum_exponent + places + 1, 1, 17))

		buffer: [32]u8
		libc.snprintf(raw_data(buffer[:]), len(buffer), "%.*e", digits - 1, sum)
		value^ = libc.strtod(cstring(raw_data(buffer[:])), nil)
	}
	imgui.PopItemFlag()
	imgui.PopID()
}

// The fewest significant digits, at most 17, whose correctly rounded decimal
// parses back to value, and the decimal exponent of that decimal. Uses the C
// library that ImGui uses to format and parse its fields.
shortest_decimal :: proc(value: f64) -> (digits: i32, exponent: int) {
	buffer: [32]u8
	text := cstring(raw_data(buffer[:]))
	for digits = 1;; digits += 1 {
		libc.snprintf(raw_data(buffer[:]), len(buffer), "%.*e", digits - 1, value)
		if digits == 17 || libc.strtod(text, nil) == value do break
	}
	for c, i in buffer {
		if c == 'e' {
			exponent = int(libc.strtol(cstring(&buffer[i + 1]), nil, 10))
			break
		}
	}
	return digits, exponent
}

// Explains a failed simulation creation where the settings identify the cause.
explain_simulation_failure :: proc(settings: rds.Reaction_Diffusion_Settings) -> cstring {
	if _, ok := cmn.extract_dimensions(settings.dims); !ok {
		return "Invalid grid dimensions: width and height must each be at least 3 cells."
	}
	if _, _, ok := rds.extract_diffusion_params(settings.diffusion); !ok {
		return(
			"Invalid diffusion parameters: r must be positive, s nonnegative, and both diffusion coefficients finite." \
		)
	}
	if _, _, ok := rds.extract_feed_kill_rates(settings.fk); !ok {
		return "Invalid reaction rates: f and k must be finite and nonnegative."
	}

	// Telling whether the initial condition rejected the settings would need
	// another initialization, which would not show that it supports this grid.
	return "Could not create the simulation. The initial condition or the GPU solver may not support these settings."
}
