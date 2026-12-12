package program

import "core:c/libc"
import "core:fmt"
import "core:math"
import gl "vendor:OpenGL"
import stbi "vendor:stb/image"

import "primordia:rds"

import "../../vendor/imgui"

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

Initial_Condition :: struct {
	name: cstring,
	init: rds.InitCond_Apply_Fn,
}

Simulation_Field :: enum {
	None,
	F,
	K,
	R,
	S,
	Seed,
	Width,
	Height,
}

// A rejected edit's field and reason, until the next edit of a numeric field or
// a preset load. A rejected edit leaves the settings unchanged.
Simulation_Feedback :: struct {
	field:   Simulation_Field,
	problem: cstring,
}

initial_conditions :: proc() -> [9]Initial_Condition {
	return {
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
}

initial_condition_index :: proc(conditions: []Initial_Condition, init: rds.InitCond_Apply_Fn) -> int {
	for candidate, i in conditions {
		if candidate.init == init do return i
	}
	return -1
}

initial_condition_name :: proc(init: rds.InitCond_Apply_Fn) -> cstring {
	conditions := initial_conditions()
	index := initial_condition_index(conditions[:], init)
	return conditions[index].name if index >= 0 else "Custom"
}

// Draws the simulation sidebar along the left edge of the window. Mathematical
// edits are accepted only while configuring. The buttons change the phase.
// A simulation error disables starting.
gui_simulation_sidebar :: proc(
	gui: ^Gui,
	layout: Gui_Layout,
	preset: ^rds.Pattern_Preset,
	settings: ^rds.Reaction_Diffusion_Settings,
	phase: ^Phase,
	restart: ^Restart,
	simulation_error: cstring,
) {
	defer imgui.End()
	if !sidebar_begin("Simulation", {0, 0}, layout.footer_y) do return

	style := imgui.GetStyle()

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
	logo_x := math.round((imgui.GetWindowWidth() * scale - f32(logo_pixels.x)) / 2) / scale
	screen_y := imgui.GetCursorScreenPos().y
	logo_y := imgui.GetCursorPosY() + (math.round(screen_y * scale) / scale - screen_y)
	imgui.SetCursorPos({logo_x, logo_y})
	imgui.Image({_TexID = imgui.TextureID(gui.logo_texture)}, {f32(logo_pixels.x), f32(logo_pixels.y)} / scale)

	configuration_disabled := phase^ != .Configuring
	previous_dims := settings.dims
	previous_s := settings.diffusion.s
	preset_loaded := false

	imgui.BeginDisabled(configuration_disabled)
	section("Preset")
	imgui.SetNextItemWidth(FILL)
	if _, picked := choice_combo("##preset", preset, PATTERN_PRESET_NAMES, {}); picked {
		settings^ = rds.pattern_preset_settings(preset^)
		preset_loaded = true
		gui.simulation_feedback = {}
	}
	modified := settings^ != rds.pattern_preset_settings(preset^)
	imgui.BeginDisabled(!modified)
	if imgui.Button("Restore Preset") {
		settings^ = rds.pattern_preset_settings(preset^)
		preset_loaded = true
		gui.simulation_feedback = {}
	}
	imgui.EndDisabled()
	if modified {
		imgui.SameLine()
		imgui.TextColored(MODIFIED_COLOR, "Modified")
	}
	imgui.EndDisabled()

	if primary_section("Reaction", gui.bold_font) {
		imgui.BeginDisabled(configuration_disabled)
		symbol_label("f", "Feed rate")
		input_decimal("##f", .F, &settings.fk.f, 0.0001, 0.00001, &gui.simulation_feedback)
		symbol_label("k", "Kill rate")
		input_decimal("##k", .K, &settings.fk.k, 0.0001, 0.00001, &gui.simulation_feedback)
		imgui.EndDisabled()
	}

	if primary_section("Diffusion", gui.bold_font) {
		imgui.BeginDisabled(configuration_disabled)
		symbol_label("r", "Diffusion ratio D_A / D_B")
		input_decimal("##r", .R, &settings.diffusion.r, 0.1, 0.01, &gui.simulation_feedback)
		symbol_label("s", "Diffusion scale, with D_A = s²")
		input_decimal("##s", .S, &settings.diffusion.s, 0.1, 0.01, &gui.simulation_feedback)
		imgui.Checkbox("Auto-scale with resolution", &gui.auto_scale_diffusion)
		imgui.SetItemTooltip(
			"Adjust s when changing grid dimensions to preserve physical domain area.\nDisable to change domain size instead.",
		)
		imgui.EndDisabled()
	}

	if primary_section("Grid", gui.bold_font) {
		imgui.BeginDisabled(configuration_disabled)
		gui_grid(&settings.dims, &gui.simulation_feedback)
		imgui.EndDisabled()
	}

	// The physical domain spans W/s by H/s, so scaling s by the square root of
	// the change in cell count preserves its area, and its shape when the aspect
	// ratio is kept. A loaded preset or an edited s is authoritative and becomes
	// the new reference once the dimensions are valid; so does the current s on
	// enabling. Invalid intermediate dimensions leave s and the reference alone.
	// A scaled s that the model rejects is shown as an error like any other.
	if !gui.auto_scale_diffusion || preset_loaded || settings.diffusion.s != previous_s {
		gui.scale_reference_cells = 0
	}
	if gui.auto_scale_diffusion && rds.valid_grid_dimensions(settings.dims) {
		cell_count := settings.dims.x * settings.dims.y
		if gui.scale_reference_cells == 0 {
			gui.scale_reference_cells = cell_count
			gui.scale_reference_s = settings.diffusion.s
		} else if settings.dims != previous_dims {
			// Form exact cell counts before converting so transposing either
			// grid yields the same scale, even at FP64 rounding boundaries.
			area_ratio := f64(cell_count) / f64(gui.scale_reference_cells)
			settings.diffusion.s = gui.scale_reference_s * math.sqrt(area_ratio)
		}
	}

	if primary_section("Initial Condition", gui.bold_font) {
		imgui.BeginDisabled(configuration_disabled)
		imgui.SetNextItemWidth(FILL)
		conditions := initial_conditions()
		current := initial_condition_index(conditions[:], settings.init)
		preview := conditions[current].name if current >= 0 else cstring("Custom")
		combo := dropdown_begin("##initial_condition", preview, {.HeightLargest})
		next := current
		if combo.open {
			for candidate, i in conditions {
				selected := i == current
				if dropdown_selectable(combo, candidate.name, selected) do next = i
				if selected do imgui.SetItemDefaultFocus()
			}
			dropdown_end(combo)
		} else if combo.step != 0 {
			next = dropdown_cycle_index(current, len(conditions), combo.step)
		}
		if next >= 0 do settings.init = conditions[next].init
		imgui.AlignTextToFramePadding()
		imgui.TextUnformatted("Seed")
		imgui.SameLine()
		randomize_width := imgui.CalcTextSize("Randomize").x + 2 * style.FramePadding.x
		imgui.SetNextItemWidth(imgui.GetContentRegionAvail().x - randomize_width - style.ItemSpacing.x)
		applied, seed, problem := whole_number_field(
			"##seed",
			settings.seed,
			max(u64),
			"Seeds are limited to 18446744073709551615.",
		)
		if applied {
			gui.simulation_feedback = {.Seed, problem}
			if problem == nil do settings.seed = seed
		}
		imgui.EndDisabled()
		imgui.SameLine()
		if imgui.Button("Randomize") do restart^ = .New_Seed
		imgui.SetItemTooltip("Restart with a new random seed (Shift+R).")
		show_simulation_feedback(gui.simulation_feedback, .Seed)
	}

	imgui.Spacing()
	imgui.Spacing()
	if simulation_error != nil do error_text(simulation_error)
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
		imgui.TextDisabled("Space starts.")
	case .Running:
		if imgui.Button("Pause", {FILL, button_height}) do phase^ = .Paused
		if imgui.Button("Return to Configuration", {FILL, 0}) do phase^ = .Configuring
		imgui.TextDisabled("Space pauses, Backspace returns.")
	case .Paused:
		if imgui.Button("Resume", {FILL, button_height}) do phase^ = .Running
		if imgui.Button("Return to Configuration", {FILL, 0}) do phase^ = .Configuring
		imgui.TextDisabled("Space resumes, Backspace returns.")
	}
	imgui.TextDisabled("R restarts with the same seed.\nShift+R restarts with a new seed.")
}

// An FP64 field whose text and steps propose a value the same way, through
// numeric_field and add_decimal, stepping by the fine step while Shift is held.
// A rejected proposal is reported under the field and leaves the value
// unchanged. Values are otherwise neither clamped nor validated here; the model
// validates them when the simulation is created.
input_decimal :: proc(
	label: cstring,
	field: Simulation_Field,
	value: ^f64,
	step, fine_step: f64,
	feedback: ^Simulation_Feedback,
) {
	imgui.SetNextItemWidth(step_field_width())
	applied, result, problem := numeric_field(label, value^, single = false)
	if applied {
		feedback^ = {field, problem}
		if problem == nil do value^ = result
	}

	description := fmt.ctprintf(
		"Step by %s, or by %s with Shift.",
		format_number(step, single = false),
		format_number(fine_step, single = false),
	)
	direction, fine := step_buttons(description, applied && problem != nil)
	if direction != 0 {
		result, problem = number_in_range(
			add_decimal(value^, f64(direction) * (fine_step if fine else step)),
			single = false,
		)
		feedback^ = {field, problem}
		if problem == nil do value^ = result
	}
	show_simulation_feedback(feedback^, field)
}

show_simulation_feedback :: proc(feedback: Simulation_Feedback, field: Simulation_Field) {
	if feedback.problem == nil || feedback.field != field do return
	error_text(fmt.ctprintf("Not applied. %s", feedback.problem))
}

// value + step, rounded to the decimal places of value or step, so that
// 0.05 + 0.0001 gives 0.0501 rather than accumulating binary representation
// error. A single-precision value starts from its shortest FP32 decimal; the
// caller rounds the result to FP32.
add_decimal :: proc(value, step: f64, single := false) -> f64 {
	start, value_digits, value_exponent := shortest_decimal(value, single)
	_, step_digits, step_exponent := shortest_decimal(step)
	places := max(int(value_digits) - 1 - value_exponent, int(step_digits) - 1 - step_exponent, 0)
	sum := start + step
	_, _, sum_exponent := shortest_decimal(sum)
	digits := i32(clamp(sum_exponent + places + 1, 1, 17))

	buffer: [32]u8
	libc.snprintf(raw_data(buffer[:]), len(buffer), "%.*e", digits - 1, sum)
	return libc.strtod(cstring(raw_data(buffer[:])), nil)
}

// The fewest significant digits, at most 17, whose correctly rounded decimal
// parses back to value, or to its FP32 value for a single-precision value,
// with that decimal and its exponent. Uses the C library that ImGui uses to
// format and parse its fields.
shortest_decimal :: proc(value: f64, single := false) -> (decimal: f64, digits: i32, exponent: int) {
	buffer: [32]u8
	text := cstring(raw_data(buffer[:]))
	for digits = 1;; digits += 1 {
		libc.snprintf(raw_data(buffer[:]), len(buffer), "%.*e", digits - 1, value)
		decimal = libc.strtod(text, nil)
		matches := f32(decimal) == f32(value) if single else decimal == value
		if digits == 17 || matches do break
	}
	for c, i in buffer {
		if c == 'e' {
			exponent = int(libc.strtol(cstring(&buffer[i + 1]), nil, 10))
			break
		}
	}
	return decimal, digits, exponent
}

// Explains a failed simulation creation where the settings identify the cause.
explain_simulation_failure :: proc(settings: rds.Reaction_Diffusion_Settings) -> cstring {
	if !rds.valid_grid_dimensions(settings.dims) {
		return(
			"Invalid grid dimensions: each axis needs at least 3 cells and the cell count must fit in a signed integer." \
		)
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
