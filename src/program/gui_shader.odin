package program

import "primordia:visualization"

import "../../vendor/imgui"

@(rodata)
SHADER_NAMES := [visualization.Shader]cstring {
	.Scientific = "Scientific Visualization",
}

@(rodata)
INTERPRETATION_NAMES := [visualization.Interpretation]cstring {
	.Magnitude  = "Magnitude",
	.Signed     = "Signed",
	.Confidence = "Confidence",
}

@(rodata)
DISTRIBUTION_NAMES := [visualization.Distribution]cstring {
	.Continuous    = "Continuous",
	.Bands         = "Discrete bands",
	.Contours_Only = "Contours only",
}

@(rodata)
PALETTE_NAMES := [visualization.Palette]cstring {
	.Grayscale        = "Grayscale",
	.Inferno          = "Inferno",
	.Blue_Neutral_Red = "Blue–neutral–red",
	.Pearson          = "Pearson-style",
}

gui_shader :: proc(settings: ^visualization.Artistic_Settings, observable: visualization.Observable) {
	section("Shader")
	imgui.SetNextItemWidth(FILL)
	choice_combo("##shader", &settings.shader, SHADER_NAMES, {})
	switch settings.shader {
	case .Scientific:
		gui_scientific_shader(&settings.scientific, observable)
	}
}

gui_scientific_shader :: proc(settings: ^visualization.Scientific_Settings, observable: visualization.Observable) {
	section("Signal")
	interpretation := visualization.effective_interpretation(settings.interpretation, observable)
	row_label("Interpretation", "Map magnitude, signed signal, or field confidence to the palette and contour levels.")
	if imgui.BeginCombo("##interpretation", INTERPRETATION_NAMES[interpretation]) {
		for name, choice in INTERPRETATION_NAMES {
			selected := choice == interpretation
			unavailable := choice == .Signed && visualization.is_unsigned(observable)
			if imgui.Selectable(name, selected, {.Disabled} if unavailable else {}) {
				settings.interpretation = choice
				interpretation = choice
			}
			if selected do imgui.SetItemDefaultFocus()
		}
		imgui.EndCombo()
	}

	section("Color Mapping")
	row_label(
		"Distribution",
		"Fill with a continuous palette, use evenly spaced bands, or draw contours on a uniform background.",
	)
	choice_combo("##distribution", &settings.distribution, DISTRIBUTION_NAMES, {})
	contours_only := settings.distribution == .Contours_Only
	if !contours_only {
		row_label("Palette", "Colors used across the normalized domain.")
		choice_combo("##palette", &settings.palette, PALETTE_NAMES, {})
		scientific_palette_preview(settings^, interpretation)
		imgui.Checkbox("Invert palette", &settings.invert_palette)
		if settings.distribution == .Bands {
			row_label("Band count", "The number of equal intervals across the normalized domain.")
			imgui.SliderInt("##bands", &settings.bands, 2, 32, flags = {.NoInput})
		}
	}

	section("Contours")
	if !contours_only do imgui.Checkbox("Show contours", &settings.show_contours)
	if contours_only || settings.show_contours {
		row_label("Levels", "Evenly spaced interior levels of the normalized signal.")
		imgui.SliderInt("##levels", &settings.levels, 1, 20, flags = {.NoInput})
		row_label("Line thickness", "Width in framebuffer pixels.")
		imgui.SliderFloat("##thickness", &settings.thickness, 0.5, 4, "%.2f px", {.NoInput})
		row_label("Line color", "The contour color before confidence blending.")
		imgui.ColorEdit3("##line", &settings.line_color, {.NoInputs, .NoOptions})
	}

	if contours_only || interpretation != .Confidence {
		section("Background & Confidence")
		if interpretation != .Confidence {
			imgui.Checkbox("Blend by confidence", &settings.blend_by_confidence)
			tooltip("Fade the entire result, including contours, toward the neutral color as confidence decreases.")
		}
		if contours_only {
			row_label("Background", "The uniform color beneath the contours.")
			imgui.ColorEdit3("##background", &settings.background, {.NoInputs, .NoOptions})
		} else if settings.blend_by_confidence {
			row_label("Neutral color", "The color at zero mathematical confidence.")
			imgui.ColorEdit3("##background", &settings.background, {.NoInputs, .NoOptions})
		}
	}
}

// Draw the palette in display encoding, the same encoding used by ImGui.
// The preview of discrete bands uses hard edges at the same fractions as the shader.
scientific_palette_preview :: proc(
	settings: visualization.Scientific_Settings,
	interpretation: visualization.Interpretation,
) {
	start := imgui.GetCursorScreenPos()
	x := imgui.GetCursorPosX()
	width := imgui.GetContentRegionAvail().x
	height := imgui.GetFontSize() * 0.65
	imgui.Dummy({width, height})
	if imgui.IsItemVisible() {
		banded := settings.distribution == .Bands
		count := settings.bands if banded else 64
		draw_list := imgui.GetWindowDrawList()

		preview_color :: proc(settings: visualization.Scientific_Settings, t: f32) -> u32 {
			rgb := visualization.palette_color_srgb(settings.palette, 1 - t if settings.invert_palette else t)
			return imgui.ColorConvertFloat4ToU32({rgb.x, rgb.y, rgb.z, 1})
		}

		color := preview_color(settings, 0)
		for i in 0 ..< count {
			left := start.x + width * f32(i) / f32(count)
			right := start.x + width * f32(i + 1) / f32(count)
			if banded {
				color = preview_color(settings, f32(i) / f32(count - 1))
				imgui.DrawList_AddRectFilled(draw_list, {left, start.y}, {right, start.y + height}, color)
			} else {
				next := preview_color(settings, f32(i + 1) / f32(count))
				imgui.DrawList_AddRectFilledMultiColor(
					draw_list,
					{left, start.y},
					{right, start.y + height},
					color,
					next,
					next,
					color,
				)
				color = next
			}
		}
	}

	signed := interpretation == .Signed
	middle: cstring = "0" if signed else "0.5"
	imgui.TextDisabledUnformatted("-1" if signed else "0")
	imgui.SameLine(x + (width - imgui.CalcTextSize(middle).x) / 2)
	imgui.TextDisabledUnformatted(middle)
	imgui.SameLine(x + width - imgui.CalcTextSize("1").x)
	imgui.TextDisabledUnformatted("1")
}
