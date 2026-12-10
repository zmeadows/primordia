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

@(rodata)
DIAGNOSTIC_NAMES := [visualization.Diagnostic]cstring {
	.Weighted      = "Weighted",
	.Magnitude     = "Magnitude",
	.Signed_Signal = "Signed signal",
	.Confidence    = "Confidence",
}

@(rodata)
DIAGNOSTIC_DESCRIPTIONS := [visualization.Diagnostic]cstring {
	.Weighted      = "The normalized signal, fading to a neutral color as confidence falls.",
	.Magnitude     = "The magnitude of the normalized signal, ignoring confidence.",
	.Signed_Signal = "The normalized signal, negative in blue and positive in orange, ignoring confidence.",
	.Confidence    = "Confidence alone. It is one for observables other than curvature and shape index, and zero for invalid samples.",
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

// Draws the visualization sidebar along the right edge of the window. It edits
// the mathematical configuration, which the next field update applies, and
// the appearance of this frame's draw, but never the simulation. field_error
// and sample_factor describe the field updated this frame. sample_factor is
// zero without a field. Equilibrium references are resolved from the rates of
// that field's simulation.
gui_visualization_sidebar :: proc(
	sidebar: ^Visualization_Sidebar,
	config: ^visualization.Configuration,
	appearance: ^visualization.Appearance,
	rates: rds.Feed_Kill_Rates,
	field_error: cstring,
	sample_factor: i32,
) {
	// A window too narrow for both sidebars clips this one at its edge rather
	// than overlapping the simulation sidebar.
	x := max(imgui.GetIO().DisplaySize.x - SIDEBAR_WIDTH, SIDEBAR_WIDTH)
	defer imgui.End()
	if !sidebar_begin("Visualization", x) do return

	heading: cstring = "Visualization"
	imgui.PushFontFloat(nil, HEADING_FONT_SIZE)
	imgui.SetCursorPosX((imgui.GetWindowWidth() - imgui.CalcTextSize(heading).x) / 2)
	imgui.TextUnformatted(heading)
	imgui.PopFont()
	if field_error != nil do error_text(field_error)

	before := config^
	edited := false

	section("Observable")
	imgui.SetNextItemWidth(FILL)
	if choice_combo("##observable", &config.observable, OBSERVABLE_NAMES, OBSERVABLE_DESCRIPTIONS) {
		config.normalization = visualization.default_normalization(
			config.observable,
			visualization.initial_transform(config.observable),
		)
		// Each observable's default weighted view.
		appearance.signed_signal =
			config.observable == .Rate || config.observable == .Total_Rate || config.observable == .Shape_Index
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
			row_label("Concentration", "The reference concentration, in double precision.")
			applied, value, problem := numeric_field("##explicit_reference", config.explicit_reference, single = false)
			if applied {
				if problem == nil {
					candidate := config^
					candidate.explicit_reference = value
					_, problem = visualization.reference_concentration(candidate, rates)
				}
				if problem == nil do config.explicit_reference = value
				sidebar^ = {.Explicit_Reference, problem, problem != nil}
				edited = true
			}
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
	if choice_combo("##transform", &n.transform, TRANSFORM_NAMES, TRANSFORM_DESCRIPTIONS) {
		n^ = visualization.default_normalization(config.observable, n.transform)
	}
	switch n.transform {
	case .Linear:
		if unsigned {
			row_label("Minimum", "Values at or below the minimum have zero intensity.")
			edited |= edit_limit(sidebar, config, .Lower_Limit)
			row_label("Maximum", "Values at or above the maximum have full intensity.")
			edited |= edit_limit(sidebar, config, .Upper_Limit)
		} else {
			row_label("Magnitude limit", "Values map linearly to [-1, 1]. Magnitudes at or above the limit saturate.")
			edited |= edit_limit(sidebar, config, .Upper_Limit)
		}
	case .Logarithmic:
		row_label("Floor", "Magnitudes at or below the floor have zero intensity.")
		edited |= edit_limit(sidebar, config, .Lower_Limit)
		row_label("Ceiling", "Magnitudes at or above the ceiling have full intensity.")
		edited |= edit_limit(sidebar, config, .Upper_Limit)
	case .Asinh:
		row_label("Soft knee", "Smaller knees bring weaker values out of the linear regime and emphasize them.")
		edited |= edit_limit(sidebar, config, .Lower_Limit)
		row_label("Ceiling", "Magnitudes at or above the ceiling have full intensity.")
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
		row_label(
			"Midpoint",
			"The gradient magnitude, in concentration/cell, at which curvature confidence is one half. Increasing it suppresses more weakly defined contours.",
		)
		edited |= edit_midpoint(sidebar, &config.gradient_midpoint)
		imgui.TextDisabledUnformatted("Gradient magnitude, concentration/cell")
	case .Shape_Index:
		section("Confidence")
		row_label(
			"Midpoint",
			"The curvedness of the Hessian, in concentration/cell², at which shape confidence is one half. Increasing it suppresses more weakly defined shapes.",
		)
		edited |= edit_midpoint(sidebar, &config.curvedness_midpoint)
		imgui.TextDisabledUnformatted("Curvedness, concentration/cell²")
	}

	section("Sampling")
	row_label("Samples", "Field samples per viewport pixel, averaged in linear light.")
	selected_sampling: Sampling_Choice
	for choice in SAMPLING_CHOICES {
		if choice.sampling == config.sampling do selected_sampling = choice
	}
	if imgui.BeginCombo("##sampling", selected_sampling.name, {.HeightLargest}) {
		for choice in SAMPLING_CHOICES {
			selected := choice.sampling == config.sampling
			if imgui.Selectable(choice.name, selected) do config.sampling = choice.sampling
			tooltip(choice.description)
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	} else {
		tooltip(selected_sampling.description)
	}
	if config.sampling == .Automatic && sample_factor > 0 {
		imgui.TextDisabledUnformatted(fmt.ctprintf("Using %d × %d samples per pixel", sample_factor, sample_factor))
	}

	section("Appearance")
	row_label("Display", "How the field is drawn. Changing it reuses the field.")
	choice_combo("##display", &appearance.diagnostic, DIAGNOSTIC_NAMES, DIAGNOSTIC_DESCRIPTIONS)
	if appearance.diagnostic == .Weighted && !unsigned {
		imgui.Checkbox("Signed appearance", &appearance.signed_signal)
		tooltip("Color negative values blue and positive values orange instead of showing magnitude.")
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

// A wrapped tooltip for the previous item.
tooltip :: proc(text: cstring) {
	if imgui.BeginItemTooltip() {
		imgui.PushTextWrapPos(22 * imgui.GetFontSize())
		imgui.TextUnformatted(text)
		imgui.PopTextWrapPos()
		imgui.EndTooltip()
	}
}

// A dropdown of an enumeration's named choices, each described in a tooltip.
// Returns true when the user selects a different choice.
choice_combo :: proc(label: cstring, value: ^$E, names, descriptions: [E]cstring) -> (changed: bool) {
	if imgui.BeginCombo(label, names[value^], {.HeightLargest}) {
		for name, choice in names {
			selected := choice == value^
			if imgui.Selectable(name, selected) && !selected {
				value^ = choice
				changed = true
			}
			tooltip(descriptions[choice])
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	} else {
		tooltip(descriptions[value^])
	}
	return changed
}

// Applies an edit of one normalization limit, returning true if the field
// applied text. Ordered limits, of a linear window or a logarithmic range,
// cannot cross. When an edit would cross them, the other limit moves to keep
// the window's width or the range's ratio, so the range can be moved by
// editing its limits in either order.
edit_limit :: proc(
	sidebar: ^Visualization_Sidebar,
	config: ^visualization.Configuration,
	field: Numeric_Field,
) -> (
	applied: bool,
) {
	n := config.normalization
	lower := field == .Lower_Limit
	label: cstring = "##lower" if lower else "##upper"
	value: f64
	problem: cstring
	applied, value, problem = numeric_field(label, f64(n.lower if lower else n.upper), single = true)
	if applied {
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
	show_feedback(sidebar, field)
	return applied
}

edit_midpoint :: proc(sidebar: ^Visualization_Sidebar, midpoint: ^f32) -> (applied: bool) {
	value: f64
	problem: cstring
	applied, value, problem = numeric_field("##midpoint", f64(midpoint^), single = true)
	if applied {
		if problem == nil do problem = visualization.validate_confidence_midpoint(f32(value))
		if problem == nil do midpoint^ = f32(value)
		sidebar^ = {.Confidence_Midpoint, problem, problem != nil}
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
numeric_field :: proc(label: cstring, value: f64, single: bool) -> (applied: bool, result: f64, problem: cstring) {
	MAX_LENGTH :: 126
	CAPACITY :: 132
	#assert(CAPACITY - 1 - 3 > MAX_LENGTH)

	buffer: [CAPACITY]u8
	copy(buffer[:CAPACITY - 1], string(format_number(value, single)))
	text := cstring(raw_data(buffer[:]))

	imgui.PushItemFlag({.LiveEditOnInputText}, false)
	applied = imgui.InputText(label, text, CAPACITY, {.AutoSelectAll})
	imgui.PopItemFlag()

	if !applied do return false, 0, nil
	if len(text) > MAX_LENGTH do return true, 0, "The text is too long. Numbers are limited to 126 characters."
	result, problem = parse_number(text, single)
	return true, result, problem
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

// The shortest %g text, of at most 17 significant digits, that parse_number
// reads back as value, so that applying it unedited never changes the value.
format_number :: proc(value: f64, single: bool) -> cstring {
	buffer: [32]u8
	text := cstring(raw_data(buffer[:]))
	for digits in i32(1) ..= 17 {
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
	if math.is_inf(value) || math.is_nan(value) do return 0, "The value exceeds the FP64 range."
	if single {
		rounded := f32(value)
		if math.is_inf(rounded) do return 0, "The value exceeds the FP32 range of ±3.4028235e38."
		value = f64(rounded)
	}
	return value, nil
}
