package program

import "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:math"
import "core:strings"

import "primordia:rds"
import "primordia:visualization"

import "../../vendor/imgui"

HEADING_FONT_SIZE :: 26

// The width of the label column, in font sizes.
LABEL_COLUMN_WIDTH :: 7.5

@(rodata)
OBSERVABLE_NAMES := [visualization.Observable]cstring {
	.Concentration = "Concentration",
	.Deviation     = "Concentration deviation",
	.Rate          = "Species rate",
	.Activity      = "Total activity",
	.Total_Rate    = "Total concentration rate",
	.Curvature     = "Level-set curvature",
	.Shape_Index   = "Hessian shape index",
}

@(rodata)
OBSERVABLE_DESCRIPTIONS := [visualization.Observable]cstring {
	.Concentration = "The concentration c of the selected species.",
	.Deviation     = "c - c_ref, the concentration of the selected species relative to a reference concentration.",
	.Rate          = "dc/dt, the instantaneous rate of change of the selected species: diffusion plus reaction on the simulation lattice.",
	.Activity      = "|(dA/dt, dB/dt)|, the magnitude of both rates of change. It vanishes only where the state is stationary.",
	.Total_Rate    = "d(A + B)/dt, the rate of change of the total concentration. The autocatalytic term AB² cancels, leaving diffusion, feed and kill.",
	.Curvature     = "div(grad c / |grad c|), the curvature of the contour lines of the selected species in inverse cells. It is positive where contours enclose lower concentration.",
	.Shape_Index   = "The local shape of the concentration surface of the selected species, from its Hessian: -1 is a cup (minimum), 0 a saddle and +1 a cap (maximum).",
}

@(rodata)
REFERENCE_NAMES := [visualization.Reference]cstring {
	.Explicit             = "Explicit concentration",
	.Trivial_Equilibrium  = "Trivial equilibrium",
	.Higher_B_Equilibrium = "Higher-B equilibrium",
	.Lower_B_Equilibrium  = "Lower-B equilibrium",
}

@(rodata)
REFERENCE_DESCRIPTIONS := [visualization.Reference]cstring {
	.Explicit             = "A concentration entered below, compared with the selected species.",
	.Trivial_Equilibrium  = "The homogeneous state A = 1, B = 0, which exists for all f and k.",
	.Higher_B_Equilibrium = "The nontrivial homogeneous equilibrium with the higher B, and so the lower A, of the current f and k. Both nontrivial equilibria exist only when (f + k)²/f is at most 1/4.",
	.Lower_B_Equilibrium  = "The nontrivial homogeneous equilibrium with the lower B, and so the higher A, of the current f and k. Both nontrivial equilibria exist only when (f + k)²/f is at most 1/4.",
}

@(rodata)
TRANSFORM_NAMES := [visualization.Transform]cstring {
	.Linear      = "Linear",
	.Logarithmic = "Logarithmic",
	.Asinh       = "Asinh",
}

@(rodata)
TRANSFORM_DESCRIPTIONS := [visualization.Transform]cstring {
	.Linear      = "Intensity proportional to the value between the limits.",
	.Logarithmic = "Intensity proportional to the logarithm of the magnitude between a hard floor and the ceiling.",
	.Asinh       = "asinh(x / knee): nearly linear well below the soft knee and logarithmic above it, without a hard floor.",
}

Sampling_Choice :: struct {
	sampling:    visualization.Sampling,
	name:        cstring,
	description: cstring,
}

@(rodata)
SAMPLING_CHOICES := [?]Sampling_Choice {
	{
		.Automatic,
		"Automatic",
		"2 × 2 or 4 × 4 samples per pixel where cells are smaller than about a pixel, and 2 × 2 for curvature and shape index below two pixels per cell. Lowered if the field would exceed the OpenGL texture size limit.",
	},
	{.X1, "1 × 1", "One sample per pixel."},
	{.X2, "2 × 2", "Four samples per pixel, averaged in linear light."},
	{.X4, "4 × 4", "Sixteen samples per pixel, averaged in linear light."},
}

Numeric_Field :: enum {
	None,
	Explicit_Reference,
	Lower_Limit,
	Upper_Limit,
	Confidence_Midpoint,
}

// The outcome of the latest numeric edit, shown under its field until the
// configuration next changes. A rejected edit leaves the configuration
// unchanged. A notice explains an accepted edit that also moved the other
// normalization limit.
Visualization_Sidebar :: struct {
	feedback_field: Numeric_Field,
	feedback:       cstring,
	rejected:       bool,
}

// Field status describes the update and draw just completed. Configuration
// edits reach both stages together on the next frame.
gui_visualization_sidebar :: proc(
	sidebar: ^Visualization_Sidebar,
	layout: Gui_Layout,
	preset: ^visualization.Preset,
	settings: ^visualization.Settings,
	sampling: ^visualization.Sampling,
	rates: rds.Feed_Kill_Rates,
	field_error: cstring,
	sample_factor: i32,
	bold_font: ^imgui.Font,
) {
	color_edit_resolve()
	defer imgui.End()
	if !sidebar_begin("Visualization", {SIDEBAR_WIDTH + layout.central_width, 0}, layout.sidebar_height) do return

	heading: cstring = "Visualization"
	imgui.PushFontFloat(nil, HEADING_FONT_SIZE)
	imgui.SetCursorPosX((imgui.GetWindowWidth() - imgui.CalcTextSize(heading).x) / 2)
	imgui.TextUnformatted(heading)
	imgui.PopFont()

	imgui.SetNextItemWidth(FILL)
	if _, picked := choice_combo("##visualization_preset", preset, visualization.PRESET_NAMES, {}); picked {
		settings^ = visualization.preset_settings(preset^)
		sidebar^ = {}
	}
	preset_settings := visualization.preset_settings(preset^)
	modified := settings^ != preset_settings
	imgui.BeginDisabled(!modified)
	restored := imgui.Button("Restore Preset")
	imgui.EndDisabled()
	if restored {
		settings^ = preset_settings
		sidebar^ = {}
	} else if modified {
		imgui.SameLine()
		imgui.TextColored(MODIFIED_COLOR, "Modified")
	}

	if field_error != nil do error_text(field_error)
	if primary_section("Mathematical Field", bold_font) {
		gui_mathematical_field(sidebar, &settings.field, rates)
	} else if sidebar.rejected {
		show_feedback(sidebar, sidebar.feedback_field)
	}
	if primary_section("Shader", bold_font) {
		gui_shader(&settings.artistic, settings.field.observable)
	}

	if primary_section("Sampling", bold_font) {
		row_label("Samples", "Field samples per viewport pixel, averaged in linear light.")
		sampling_combo("##sampling", sampling, SAMPLING_CHOICES[:], {.HeightLargest}, true)
		if sampling^ == .Automatic && sample_factor > 0 {
			imgui.TextDisabledUnformatted(
				fmt.ctprintf("Using %d × %d samples per pixel", sample_factor, sample_factor),
			)
		}
	}
}

gui_mathematical_field :: proc(
	sidebar: ^Visualization_Sidebar,
	config: ^visualization.Configuration,
	rates: rds.Feed_Kill_Rates,
) {
	before := config^
	edited := false

	imgui.TextUnformatted("Observable")
	imgui.SetNextItemWidth(FILL)
	if changed, _ := choice_combo("##observable", &config.observable, OBSERVABLE_NAMES, OBSERVABLE_DESCRIPTIONS);
	   changed {
		config.normalization = visualization.default_normalization(
			config.observable,
			visualization.initial_transform(config.observable),
		)
	}
	if visualization.uses_species(config.observable) {
		row_label("Species", "The species whose concentration the observable describes.")
		if imgui.RadioButton("A", config.species == .A) do config.species = .A
		imgui.SameLine(0, 2 * imgui.GetFontSize())
		if imgui.RadioButton("B", config.species == .B) do config.species = .B
	}

	if config.observable == .Deviation {
		section("Reference Concentration")
		imgui.SetNextItemWidth(FILL)
		choice_combo("##reference", &config.reference, REFERENCE_NAMES, REFERENCE_DESCRIPTIONS)

		if config.reference == .Explicit {
			// Entered text and steps propose a reference the same way.
			propose_reference :: proc(
				sidebar: ^Visualization_Sidebar,
				config: ^visualization.Configuration,
				rates: rds.Feed_Kill_Rates,
				value: f64,
				problem: cstring,
			) {
				problem := problem
				if problem == nil {
					candidate := config^
					candidate.explicit_reference = value
					_, problem = visualization.reference_concentration(candidate, rates)
				}
				if problem == nil do config.explicit_reference = value
				sidebar^ = {.Explicit_Reference, problem, problem != nil}
			}

			stacked_label("Concentration", "The reference concentration, in double precision.")
			imgui.SetNextItemWidth(step_field_width())
			applied, value, problem := numeric_field("##explicit_reference", config.explicit_reference, single = false)
			if applied do propose_reference(sidebar, config, rates, value, problem)
			direction, fine := step_buttons("Step by 0.0001, or by 1e-05 with Shift.", applied && sidebar.rejected)
			if direction != 0 {
				step := f64(direction) * (0.00001 if fine else 0.0001)
				value, problem = number_in_range(add_decimal(config.explicit_reference, step), single = false)
				propose_reference(sidebar, config, rates, value, problem)
			}
			edited |= applied || direction != 0
			show_feedback(sidebar, .Explicit_Reference)
		} else {
			// The field resolves the reference the same way from the same rates.
			species := "A" if config.species == .A else "B"
			value, problem := visualization.reference_concentration(config^, rates)
			imgui.AlignTextToFramePadding()
			if problem == nil {
				imgui.TextUnformatted(fmt.ctprintf("%s = %s", species, format_number(value, single = false)))
				tooltip("The concentration of the selected species at this equilibrium of the current f and k.")
			} else {
				imgui.PushStyleColorImVec4(.Text, ERROR_COLOR)
				imgui.TextUnformatted(fmt.ctprintf("%s unavailable", species))
				imgui.PopStyleColor()
				tooltip(problem)
			}
		}
	}

	section("Normalization")
	n := &config.normalization
	unsigned := visualization.is_unsigned(config.observable)
	row_label(
		"Transform",
		"Maps the observable to display intensity. Signed observables keep their sign; their limits apply to magnitudes.",
	)
	if changed, _ := choice_combo("##transform", &n.transform, TRANSFORM_NAMES, TRANSFORM_DESCRIPTIONS); changed {
		n^ = visualization.default_normalization(config.observable, n.transform)
	}
	switch n.transform {
	case .Linear:
		if unsigned {
			stacked_label("Minimum", "Values at or below the minimum have zero intensity.")
			edited |= edit_limit(sidebar, config, .Lower_Limit)
			stacked_label("Maximum", "Values at or above the maximum have full intensity.")
			edited |= edit_limit(sidebar, config, .Upper_Limit)
		} else {
			stacked_label(
				"Magnitude limit",
				"Values map linearly to [-1, 1]. Magnitudes at or above the limit saturate.",
			)
			edited |= edit_limit(sidebar, config, .Upper_Limit)
		}
	case .Logarithmic:
		stacked_label("Floor", "Magnitudes at or below the floor have zero intensity.")
		edited |= edit_limit(sidebar, config, .Lower_Limit)
		stacked_label("Ceiling", "Magnitudes at or above the ceiling have full intensity.")
		edited |= edit_limit(sidebar, config, .Upper_Limit)
	case .Asinh:
		stacked_label("Soft knee", "Smaller knees bring weaker values out of the linear regime and emphasize them.")
		edited |= edit_limit(sidebar, config, .Lower_Limit)
		stacked_label("Ceiling", "Magnitudes at or above the ceiling have full intensity.")
		edited |= edit_limit(sidebar, config, .Upper_Limit)
	}
	defaults := visualization.default_normalization(config.observable, n.transform)
	imgui.BeginDisabled(n^ == defaults)
	if imgui.Button("Restore Defaults") do n^ = defaults
	imgui.EndDisabled()
	tooltip("Restore the default limits of this observable and transform.")

	#partial switch config.observable {
	case .Curvature:
		section("Confidence")
		stacked_label(
			"Midpoint",
			"The gradient magnitude, in concentration/cell, at which curvature confidence is one half. Increasing it suppresses more weakly defined contours.",
		)
		edited |= edit_midpoint(sidebar, &config.gradient_midpoint)
		imgui.TextDisabledUnformatted("Gradient magnitude, concentration/cell")
	case .Shape_Index:
		section("Confidence")
		stacked_label(
			"Midpoint",
			"The curvedness of the Hessian, in concentration/cell², at which shape confidence is one half. Increasing it suppresses more weakly defined shapes.",
		)
		edited |= edit_midpoint(sidebar, &config.curvedness_midpoint)
		imgui.TextDisabledUnformatted("Curvedness, concentration/cell²")
	}

	// Feedback describes the latest edit and becomes stale once anything else
	// changes the configuration.
	if config^ != before && !edited do sidebar^ = {}
}

// Starts a row with a label in the label column. The row's item fills the rest
// of the line.
row_label :: proc(label: cstring, description: cstring) {
	imgui.AlignTextToFramePadding()
	imgui.TextUnformatted(label)
	tooltip(description)
	imgui.SameLine(imgui.GetStyle().WindowPadding.x + LABEL_COLUMN_WIDTH * imgui.GetFontSize())
	imgui.SetNextItemWidth(FILL)
}

// A label above a row whose field and step buttons span the sidebar, leaving
// room for every significant digit of the field's value.
stacked_label :: proc(label: cstring, description: cstring) {
	imgui.TextUnformatted(label)
	tooltip(description)
}

// A wrapped tooltip for the previous item.
tooltip :: proc(text: cstring) {
	if imgui.BeginItemTooltip() {
		imgui.PushTextWrapPos(22 * imgui.GetFontSize())
		imgui.TextUnformatted(text)
		imgui.PopTextWrapPos()
		imgui.EndTooltip()
	}
}

sampling_combo :: proc(
	label: cstring,
	sampling: ^visualization.Sampling,
	choices: []Sampling_Choice,
	flags: imgui.ComboFlags = {},
	preview_tooltip := false,
) {
	current := -1
	preview: Sampling_Choice
	for choice, i in choices {
		if choice.sampling == sampling^ {
			current, preview = i, choice
			break
		}
	}
	combo := dropdown_begin(label, preview.name, flags)
	next := current
	if combo.open {
		for choice, i in choices {
			selected := i == current
			if dropdown_selectable(combo, choice.name, selected) do next = i
			tooltip(choice.description)
			if selected do imgui.SetItemDefaultFocus()
		}
		dropdown_end(combo)
	} else {
		if preview_tooltip do tooltip(preview.description)
		if combo.step != 0 do next = dropdown_cycle_index(current, len(choices), combo.step)
	}
	if next >= 0 do sampling^ = choices[next].sampling
}

// Edits one normalization limit, returning true if the field applied text or
// a step. Ordered limits, of a linear window or a logarithmic range, cannot
// cross. When an edit would cross them, the other limit moves to keep the
// window's width or the range's ratio, so the range can be moved by editing
// its limits in either order.
//
// Linear limits step by 1% of the observable's default window or magnitude
// limit, independent of the current limits, so that the step suits the
// observable's scale. Logarithmic and asinh limits step by powers of ten.
edit_limit :: proc(
	sidebar: ^Visualization_Sidebar,
	config: ^visualization.Configuration,
	field: Numeric_Field,
) -> (
	applied: bool,
) {
	// Entered text and steps propose a limit the same way.
	propose_limit :: proc(
		sidebar: ^Visualization_Sidebar,
		config: ^visualization.Configuration,
		field: Numeric_Field,
		value: f64,
		problem: cstring,
	) {
		n := config.normalization
		lower := field == .Lower_Limit
		problem := problem
		candidate := n
		notice: cstring
		if problem == nil {
			if lower {
				candidate.lower = f32(value)
			} else {
				candidate.upper = f32(value)
			}
			_, problem = visualization.normalization_span(config.observable, candidate)

			linear := n.transform == .Linear
			ordered := n.transform == .Logarithmic || (linear && visualization.is_unsigned(config.observable))
			if problem != nil && ordered && candidate.lower >= candidate.upper {
				// The committed limits are valid, so the width and ratio are positive.
				moved := candidate
				switch {
				case linear && lower:
					moved.upper = f32(f64(moved.lower) + (f64(n.upper) - f64(n.lower)))
					notice = "The maximum moved with the minimum to keep the window width."
				case linear:
					moved.lower = f32(f64(moved.upper) - (f64(n.upper) - f64(n.lower)))
					notice = "The minimum moved with the maximum to keep the window width."
				case lower:
					moved.upper = f32(f64(moved.lower) * (f64(n.upper) / f64(n.lower)))
					notice = "The ceiling moved with the floor to keep the range ratio."
				case:
					moved.lower = f32(f64(moved.upper) / (f64(n.upper) / f64(n.lower)))
					notice = "The floor moved with the ceiling to keep the range ratio."
				}
				_, moved_problem := visualization.normalization_span(config.observable, moved)
				if moved_problem == nil do candidate, problem = moved, nil
			}
		}
		if problem == nil {
			config.normalization = candidate
			sidebar^ = {field, notice, false}
		} else {
			sidebar^ = {field, problem, true}
		}
	}

	lower := field == .Lower_Limit
	label: cstring = "##lower" if lower else "##upper"
	limit := &config.normalization.lower if lower else &config.normalization.upper
	value: f64
	problem: cstring
	imgui.SetNextItemWidth(step_field_width())
	applied, value, problem = numeric_field(label, f64(limit^), single = true)
	if applied do propose_limit(sidebar, config, field, value, problem)

	linear := config.normalization.transform == .Linear
	defaults := visualization.default_normalization(config.observable, .Linear)
	width, _, _ := shortest_decimal(f64(defaults.upper - defaults.lower), single = true)
	description: cstring = POWER_OF_TEN_STEPS
	if linear {
		description = fmt.ctprintf(
			"Step by %s, or by %s with Shift.",
			format_number(width / 100, single = false),
			format_number(width / 1000, single = false),
		)
	}
	direction, fine := step_buttons(description, applied && sidebar.rejected)
	if direction != 0 {
		candidate: f64
		if linear {
			candidate = add_decimal(f64(limit^), f64(direction) * width / (1000 if fine else 100), single = true)
		} else {
			candidate = scale_number(f64(limit^), true, 10, direction, fine)
		}
		value, problem = number_in_range(candidate, single = true)
		propose_limit(sidebar, config, field, value, problem)
		applied = true
	}
	show_feedback(sidebar, field)
	return applied
}

POWER_OF_TEN_STEPS :: "Multiply or divide by 10, or by 10^0.1 (about 1.259) with Shift."

edit_midpoint :: proc(sidebar: ^Visualization_Sidebar, midpoint: ^f32) -> (applied: bool) {
	propose_midpoint :: proc(sidebar: ^Visualization_Sidebar, midpoint: ^f32, value: f64, problem: cstring) {
		problem := problem
		if problem == nil do problem = visualization.validate_confidence_midpoint(f32(value))
		if problem == nil do midpoint^ = f32(value)
		sidebar^ = {.Confidence_Midpoint, problem, problem != nil}
	}

	value: f64
	problem: cstring
	imgui.SetNextItemWidth(step_field_width())
	applied, value, problem = numeric_field("##midpoint", f64(midpoint^), single = true)
	if applied do propose_midpoint(sidebar, midpoint, value, problem)
	direction, fine := step_buttons(POWER_OF_TEN_STEPS, applied && sidebar.rejected)
	if direction != 0 {
		value, problem = number_in_range(scale_number(f64(midpoint^), true, 10, direction, fine), single = true)
		propose_midpoint(sidebar, midpoint, value, problem)
		applied = true
	}
	show_feedback(sidebar, .Confidence_Midpoint)
	return applied
}

show_feedback :: proc(sidebar: ^Visualization_Sidebar, field: Numeric_Field) {
	if sidebar.feedback == nil || sidebar.feedback_field != field do return
	if sidebar.rejected {
		error_text(fmt.ctprintf("Not applied. %s", sidebar.feedback))
	} else {
		imgui.PushStyleColorImVec4(.Text, imgui.GetStyle().Colors[imgui.Col.TextDisabled])
		imgui.TextWrappedUnformatted(sidebar.feedback)
		imgui.PopStyleColor()
	}
}

// A number field that applies its text only on Enter or on losing focus, so
// that incomplete text never reaches the configuration. Escape restores the
// committed value. Returns true when text was applied, with its value or the
// reason it is not a number. A single-precision field holds an FP32 value.
//
// The field filters no characters, so that malformed text is rejected rather
// than silently becoming another number, as ImGui's character filters turned
// "1 2" into 12. Pasted control characters arrive as spaces through
// get_clipboard_text.
//
// ImGui silently truncates an insertion that overflows the buffer at the start
// of the UTF-8 character before the buffer's end, so a full buffer does not
// mark truncated text, which can still read as a number. ImGui inserts only
// valid UTF-8, where that start is at most 3 bytes back, so truncated text
// holds at least CAPACITY - 1 - 3 bytes. The buffer's headroom beyond
// MAX_LENGTH makes that too long, so truncated text is rejected.
numeric_field :: proc(
	label: cstring,
	value: f64,
	single: bool,
	minimum_digits: i32 = 1,
) -> (
	applied: bool,
	result: f64,
	problem: cstring,
) {
	MAX_LENGTH :: 126
	CAPACITY :: 132
	#assert(CAPACITY - 1 - 3 > MAX_LENGTH)

	buffer: [CAPACITY]u8
	copy(buffer[:CAPACITY - 1], string(format_number(value, single, minimum_digits)))
	text := cstring(raw_data(buffer[:]))

	imgui.PushItemFlag({.LiveEditOnInputText}, false)
	applied = imgui.InputText(label, text, CAPACITY, {.AutoSelectAll})
	imgui.PopItemFlag()

	if !applied do return false, 0, nil
	if len(text) > MAX_LENGTH do return true, 0, "The text is too long. Numbers are limited to 126 characters."
	result, problem = parse_number(text, single)
	return true, result, problem
}

// A field for a whole number from 0 to maximum, applied and truncation-checked
// like numeric_field. Only decimal digits, optionally surrounded by spaces, are
// accepted: no sign, separator or prefix. Returns true when text was applied,
// with its value or the reason it was rejected, too_large for a number beyond
// maximum. Reasons outlive the frame.
whole_number_field :: proc(
	label: cstring,
	value, maximum: u64,
	too_large: cstring,
) -> (
	applied: bool,
	result: u64,
	problem: cstring,
) {
	MAX_LENGTH :: 24
	CAPACITY :: 32
	#assert(CAPACITY - 1 - 3 > MAX_LENGTH)

	buffer: [CAPACITY]u8
	fmt.bprintf(buffer[:CAPACITY - 1], "%d", value)
	text := cstring(raw_data(buffer[:]))

	imgui.PushItemFlag({.LiveEditOnInputText}, false)
	applied = imgui.InputText(label, text, CAPACITY, {.AutoSelectAll})
	imgui.PopItemFlag()
	if !applied do return false, 0, nil

	digits := strings.trim(string(text), " ")
	if len(text) > MAX_LENGTH || digits == "" || strings.trim_left(digits, "0123456789") != "" {
		return true, 0, "Enter a whole number."
	}
	for c in transmute([]u8)digits {
		digit := u64(c - '0')
		if result > maximum / 10 || (result == maximum / 10 && digit > maximum % 10) do return true, 0, too_large
		result = 10 * result + digit
	}
	return true, result, nil
}

// ImGui drops pasted control characters other than line breaks, which it
// pastes into a single-line field as spaces, so that a pasted "1<Tab>2" would
// read as 12 before any character filter or callback could see it. This
// clipboard getter, wrapping the backend's, pastes every control character as
// a space so that a number field rejects such text. The copy lives in
// temporary memory, which is freed after ImGui has inserted it.
backend_get_clipboard_text: proc "c" (ctx: ^imgui.Context) -> cstring

get_clipboard_text :: proc "c" (ctx: ^imgui.Context) -> cstring {
	context = runtime.default_context()
	text := backend_get_clipboard_text(ctx)
	if text == nil do return nil

	pasted := strings.clone_to_cstring(string(text), context.temp_allocator)
	for &c in ([^]u8)(pasted)[:len(text)] {
		if c < ' ' do c = ' '
	}
	return pasted
}

// The first %g text, through 17 significant digits, that parse_number
// reads back as value, so that applying it unedited never changes the value.
format_number :: proc(value: f64, single: bool, minimum_digits: i32 = 1) -> cstring {
	buffer: [32]u8
	text := cstring(raw_data(buffer[:]))
	for digits in minimum_digits ..= 17 {
		libc.snprintf(raw_data(buffer[:]), len(buffer), "%.*g", digits, value)
		parsed := libc.strtod(text, nil)
		matches := f32(parsed) == f32(value) if single else parsed == value
		if matches do break
	}
	return fmt.ctprint(text)
}

// Parses a decimal or scientific number: an optional sign, digits with at most
// one decimal point, and an optional exponent of optionally signed digits.
// Surrounding spaces, such as a pasted line break that ImGui turns into a
// space, are ignored. strtod would also accept leading whitespace,
// hexadecimal, infinities and NaNs, so it reads only text of this form. It must
// consume all of it, so a locale with another decimal point rejects the text
// rather than misreading it. The value is rounded to FP32 for a
// single-precision field.
parse_number :: proc(text: cstring, single: bool) -> (value: f64, problem: cstring) {
	SYNTAX :: "Enter a decimal or scientific number, such as 0.25 or -2.5e-4."
	s := strings.trim(string(text), " ")

	is_digit :: proc(c: u8) -> bool { return '0' <= c && c <= '9' }
	i, digits := 0, 0
	if i < len(s) && (s[i] == '+' || s[i] == '-') do i += 1
	for i < len(s) && is_digit(s[i]) do i, digits = i + 1, digits + 1
	if i < len(s) && s[i] == '.' do i += 1
	for i < len(s) && is_digit(s[i]) do i, digits = i + 1, digits + 1
	if digits == 0 do return 0, SYNTAX
	if i < len(s) && (s[i] == 'e' || s[i] == 'E') {
		i += 1
		if i < len(s) && (s[i] == '+' || s[i] == '-') do i += 1
		exponent_digits := 0
		for i < len(s) && is_digit(s[i]) do i, exponent_digits = i + 1, exponent_digits + 1
		if exponent_digits == 0 do return 0, SYNTAX
	}
	if i != len(s) do return 0, SYNTAX

	number := strings.clone_to_cstring(s, context.temp_allocator)
	end: [^]libc.char
	value = libc.strtod(number, &end)
	if end != ([^]libc.char)(number)[len(s):] do return 0, SYNTAX
	return number_in_range(value, single)
}

// A value for a numeric field, rounded to FP32 for a single-precision field,
// or the reason it is out of range. A stepped value meets the same check as
// parsed text.
number_in_range :: proc(value: f64, single: bool) -> (rounded: f64, problem: cstring) {
	if math.is_inf(value) || math.is_nan(value) do return 0, "The value exceeds the FP64 range."
	if !single do return value, nil
	narrowed := f32(value)
	if math.is_inf(narrowed) do return 0, "The value exceeds the FP32 range of ±3.4028235e38."
	return f64(narrowed), nil
}

// Multiplies value by base for a positive direction or divides it otherwise,
// by base^0.1 for a fine step. A single-precision value starts from its
// shortest FP32 decimal, so that 3.5e-6 times 10 rounds to the FP32 value
// nearest 3.5e-5 rather than to a neighbor. The result is not rounded.
scale_number :: proc(value: f64, single: bool, base: f64, direction: int, fine: bool) -> f64 {
	start, _, _ := shortest_decimal(value, single)
	factor := math.pow(base, 0.1) if fine else base
	return start * factor if direction > 0 else start / factor
}

// The width that leaves room for step_buttons after a field on this line.
step_field_width :: proc() -> f32 {
	return imgui.GetContentRegionAvail().x - 2 * (imgui.GetFrameHeight() + imgui.GetStyle().ItemInnerSpacing.x)
}

// Minus and plus buttons after the preceding item, on its line, which repeat
// while held. Returns -1 or 1 for a press or repeat, with whether Shift asks
// for a fine step, read on every repeat. The description serves as both
// buttons' tooltip.
//
// Pass rejected when the item's own pending text was rejected in this frame.
// A repeat button presses on mouse-down, and a text field submitted earlier in
// the frame applies its text on that same click, so the caller resolves the
// field's text before the step. A press that ends a rejected edit, or a text
// edit in another item, only ends that edit, for as long as it is held: it
// would otherwise step from a value the user did not see. A field submitted
// later applies its text through ImGui's record of the item deactivated by the
// press, which clearing the button's active ID would overwrite, so the hold is
// ignored instead.
step_buttons :: proc(description: cstring, rejected := false) -> (direction: int, fine: bool) {
	field := imgui.GetItemID()
	size := imgui.GetFrameHeight()
	spacing := imgui.GetStyle().ItemInnerSpacing.x
	imgui.PushIDInt(i32(field))
	imgui.PushItemFlag({.ButtonRepeat}, true)
	for sign in ([2]int{-1, 1}) {
		imgui.SameLine(0, spacing)
		pressed := imgui.Button("-" if sign < 0 else "+", {size, size})
		tooltip(description)

		id := imgui.GetItemID()
		if imgui.IsItemActivated() {
			previous := imgui.GetCurrentContext().ActiveIdPreviousFrame
			ended_edit := rejected || (previous != 0 && previous != field)
			if ended_edit {
				ignored_step_hold = id
			} else if ignored_step_hold == id {
				ignored_step_hold = 0
			}
		}
		if pressed && id != ignored_step_hold do direction = sign
	}
	imgui.PopItemFlag()
	imgui.PopID()
	return direction, imgui.GetIO().KeyShift
}

// The step button whose current hold ended a text edit. Each activation
// replaces it, so a stale value is harmless.
@(private = "file")
ignored_step_hold: imgui.ID
