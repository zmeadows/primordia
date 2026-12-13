package program

import "core:fmt"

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

gui_shader :: proc(settings: ^visualization.Artistic_Settings, observable: visualization.Observable) {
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
	unavailable := bit_set[visualization.Interpretation]{.Signed} if visualization.is_unsigned(observable) else {}
	_, picked := choice_combo(
		"##interpretation",
		&interpretation,
		INTERPRETATION_NAMES,
		{},
		unavailable = unavailable,
		flags = {},
	)
	if picked do settings.interpretation = interpretation

	section("Color Mapping")
	row_label(
		"Distribution",
		"Fill with a continuous palette, use evenly spaced bands, or draw contours on a uniform background.",
	)
	choice_combo("##distribution", &settings.distribution, DISTRIBUTION_NAMES, {})
	contours_only := settings.distribution == .Contours_Only
	if !contours_only {
		gui_palette(&settings.palette)
		scientific_palette_preview(settings^, interpretation)
		imgui.Checkbox("Invert palette", &settings.invert_palette)
		if settings.distribution == .Bands {
			row_label("Band count", "The number of equal intervals across the normalized domain.")
			imgui.SetNextItemWidth(step_field_width())
			imgui.SliderInt("##bands", &settings.bands, 2, 32, flags = {.NoInput})
			if direction, _ := step_buttons("Step by 1."); direction != 0 {
				settings.bands = clamp(settings.bands + i32(direction), 2, 32)
			}
		}
	}

	section("Contours")
	if !contours_only do imgui.Checkbox("Show contours", &settings.show_contours)
	if contours_only || settings.show_contours {
		row_label("Levels", "Evenly spaced interior levels of the normalized signal.")
		imgui.SetNextItemWidth(step_field_width())
		imgui.SliderInt("##levels", &settings.levels, 1, 20, flags = {.NoInput})
		if direction, _ := step_buttons("Step by 1."); direction != 0 {
			settings.levels = clamp(settings.levels + i32(direction), 1, 20)
		}
		row_label("Line thickness", "Width in framebuffer pixels.")
		imgui.SetNextItemWidth(step_field_width())
		imgui.SliderFloat("##thickness", &settings.thickness, 0.5, 4, "%.2f px", {.NoInput})
		if direction, fine := step_buttons("Step by 0.1 px, or by 0.01 px with Shift."); direction != 0 {
			thickness := add_decimal(f64(settings.thickness), f64(direction) * (0.01 if fine else 0.1), single = true)
			settings.thickness = f32(clamp(thickness, 0.5, 4))
		}
		row_label("Line color", "The contour color before confidence blending.")
		color_setting("##line", &settings.line_color)
	}

	if contours_only || interpretation != .Confidence {
		section("Background & Confidence")
		if interpretation != .Confidence {
			imgui.Checkbox("Blend by confidence", &settings.blend_by_confidence)
			tooltip("Fade the entire result, including contours, toward the neutral color as confidence decreases.")
		}
		if contours_only {
			row_label("Background", "The uniform color beneath the contours.")
			color_setting("##background", &settings.background)
		} else if settings.blend_by_confidence {
			row_label("Neutral color", "The color at zero mathematical confidence.")
			color_setting("##background", &settings.background)
		}
	}
}

// The color being edited in the open picker popup. Edits apply live; the
// original is restored unless the picker is closed with Done.
@(private = "file")
color_edit: struct {
	color:    ^[3]f32,
	popup:    imgui.ID,
	original: [4]f32,
}

@(private = "file")
color_setting :: proc(id: cstring, color: ^[3]f32) {
	if imgui.ColorButton(id, {color.r, color.g, color.b, 1}, {.NoAlpha}) {
		// The settings outlive the GUI frames that use the picker.
		color_edit = {(^[3]f32)(rawptr(color)), imgui.GetID(id), {color.r, color.g, color.b, 1}}
		imgui.OpenPopup(id)
	}
	if !imgui.BeginPopup(id) do return
	defer imgui.EndPopup()

	// Escape cancels like Cancel, unless it is meant for an active picker
	// field, which it reverts.
	if imgui.IsKeyPressed(.Escape, false) && !imgui.IsAnyItemActive() {
		color^ = color_edit.original.rgb
		color_edit = {}
		imgui.CloseCurrentPopup()
		return
	}

	rgba := [4]f32{color.r, color.g, color.b, 1}
	flags := imgui.ColorEditFlags{.NoAlpha, .NoLabel} + imgui.ColorEditFlags_DisplayMask_
	if imgui.ColorPicker4("##picker", &rgba, flags, &color_edit.original[0]) {
		// Native hex input accepts signed components. Preview only valid sRGB.
		if 0 <= rgba.r && rgba.r <= 1 && 0 <= rgba.g && rgba.g <= 1 && 0 <= rgba.b && rgba.b <= 1 {
			color^ = rgba.rgb
		}
	}

	width := dialog_buttons({"Cancel", "Done"})
	if imgui.Button("Cancel", {width, 0}) {
		color^ = color_edit.original.rgb
		color_edit = {}
		imgui.CloseCurrentPopup()
	}
	imgui.SameLine()
	if accent_button("Done", width) {
		color_edit = {}
		imgui.CloseCurrentPopup()
	}
}

// Clicking outside the picker cancels the edit. The click may also hide the
// swatch, so call this every frame, not only beside it.
color_edit_resolve :: proc() {
	if color_edit.color == nil || imgui.IsPopupOpenID(color_edit.popup, {}) do return
	color_edit.color^ = color_edit.original.rgb
	color_edit = {}
}

gui_palette :: proc(palette: ^visualization.Palette) {
	imgui.TextUnformatted("Palette")
	tooltip("Colors used across the normalized domain.")
	font_size := imgui.GetFontSize()
	width := imgui.GetContentRegionAvail().x
	// Leave room for ImGui to place the popup above or below the selector.
	height := min(20 * font_size, 0.45 * imgui.GetWindowViewport().WorkSize.y)
	imgui.SetNextItemWidth(FILL)
	imgui.SetNextWindowSizeConstraints({0, 0}, {width, height})
	combo := dropdown_begin("##palette", nil, {.PopupAlignLeft})
	if combo.open {
		popup_width := imgui.GetContentRegionAvail().x
		gradient_offset := min(7 * font_size, popup_width * 0.5)
		gradient_width := popup_width - gradient_offset
		gradient_height := font_size * 0.65
		segments := clamp(int(gradient_width / 4), 1, 64)
		collection: visualization.Palette_Collection
		for choice in visualization.Palette {
			info := visualization.palette_info(choice)
			if choice == min(visualization.Palette) || info.collection != collection {
				collection = info.collection
				imgui.PushStyleColor(.Text, imgui.GetColorU32(.TextDisabled))
				imgui.SeparatorText(visualization.PALETTE_COLLECTION_NAMES[collection])
				imgui.PopStyleColor()
			}

			start := imgui.GetCursorScreenPos()
			selected := choice == palette^
			if dropdown_selectable(combo, info.name, selected) do palette^ = choice
			if selected do imgui.SetItemDefaultFocus()
			gradient_start := start + {gradient_offset, (font_size - gradient_height) * 0.5}
			if imgui.IsRectVisible(gradient_start, gradient_start + {gradient_width, gradient_height}) {
				draw_palette_gradient(choice, false, 0, gradient_start, {gradient_width, gradient_height}, segments)
			}
		}
		dropdown_end(combo)
	} else if combo.step != 0 {
		palette^ = dropdown_cycle_enum(palette^, combo.step)
	}

	if imgui.BeginComboPreview() {
		info := visualization.palette_info(palette^)
		imgui.TextDisabledUnformatted(fmt.ctprintf("%s / ", visualization.PALETTE_COLLECTION_NAMES[info.collection]))
		imgui.SameLine(0, 0)
		start := imgui.GetCursorScreenPos()
		end := start + {imgui.GetContentRegionAvail().x, font_size}
		imgui.RenderTextEllipsis(imgui.GetWindowDrawList(), start, end, end.x, info.name, nil, nil)
		imgui.EndComboPreview()
	}
}

// Anchor continuous gradients at the original sRGB stops so a short, sharp
// transition isn't spread across several pixels. Subdivide sparse palettes
// to approximate their linear-light interpolation in ImGui's display encoding.
draw_palette_gradient :: proc(
	palette: visualization.Palette,
	inverted: bool,
	bands: int,
	start, size: imgui.Vec2,
	segments: int,
) {
	banded := bands > 0
	count := bands if banded else max(segments, len(visualization.palette_info(palette).samples) - 1)
	draw_list := imgui.GetWindowDrawList()

	preview_color :: proc(palette: visualization.Palette, inverted: bool, i, last: int) -> u32 {
		stops := visualization.palette_info(palette).samples
		rgb: [3]f32
		if last == len(stops) - 1 {
			rgb = stops[last - i if inverted else i]
		} else {
			t := f32(i) / f32(last)
			rgb = visualization.palette_color_srgb(palette, 1 - t if inverted else t)
		}
		return imgui.ColorConvertFloat4ToU32({rgb.x, rgb.y, rgb.z, 1})
	}

	color := preview_color(palette, inverted, 0, count)
	for i in 0 ..< count {
		left := start.x + size.x * f32(i) / f32(count)
		right := start.x + size.x * f32(i + 1) / f32(count)
		top_left := imgui.Vec2{left, start.y}
		bottom_right := imgui.Vec2{right, start.y + size.y}
		if banded {
			color = preview_color(palette, inverted, i, count - 1)
			imgui.DrawList_AddRectFilled(draw_list, top_left, bottom_right, color)
		} else {
			next := preview_color(palette, inverted, i + 1, count)
			imgui.DrawList_AddRectFilledMultiColor(draw_list, top_left, bottom_right, color, next, next, color)
			color = next
		}
	}
}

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
		bands := int(settings.bands) if settings.distribution == .Bands else 0
		draw_palette_gradient(settings.palette, settings.invert_palette, bands, start, {width, height}, 64)
	}

	signed := interpretation == .Signed
	middle: cstring = "0" if signed else "0.5"
	imgui.TextDisabledUnformatted("-1" if signed else "0")
	imgui.SameLine(x + (width - imgui.CalcTextSize(middle).x) / 2)
	imgui.TextDisabledUnformatted(middle)
	imgui.SameLine(x + width - imgui.CalcTextSize("1").x)
	imgui.TextDisabledUnformatted("1")
}
