package program

import "core:fmt"
import "core:math"

import "primordia:rds"

import "../../vendor/imgui"

Grid_Aspect :: struct {
	ratio:       [2]int, // reduced landscape ratio
	labels:      [2]cstring, // landscape, portrait
	description: cstring,
}

@(rodata)
GRID_ASPECTS := [?]Grid_Aspect {
	{{1, 1}, {"1:1", "1:1"}, "Square"},
	{{5, 4}, {"5:4", "4:5"}, "Fine-art print"},
	{{14, 11}, {"14:11", "11:14"}, "Framed print"},
	{{4, 3}, {"4:3", "3:4"}, "Classic print and display"},
	{{7, 5}, {"7:5", "5:7"}, "Photographic print"},
	{{17, 12}, {"17:12", "12:17"}, "ISO A-series (approx.)"},
	{{3, 2}, {"3:2", "2:3"}, "Photography and posters"},
	{{8, 5}, {"16:10", "10:16"}, "Computer display"},
	{{16, 9}, {"16:9", "9:16"}, "Widescreen and video"},
	{{13, 6}, {"19.5:9", "9:19.5"}, "Smartphone wallpaper"},
	{{20, 9}, {"20:9", "9:20"}, "Smartphone wallpaper"},
	{{43, 18}, {"43:18", "18:43"}, "Ultrawide display"},
}

GRID_SIZE_TIERS :: [?]int{32, 64, 128, 256, 512, 1024, 2048, 4096}

grid_aspect_index :: proc(dims: [2]int) -> int {
	if min(dims[0], dims[1]) <= 0 do return -1
	landscape := dims.yx if dims.y > dims.x else dims
	reduced := landscape / math.gcd(landscape.x, landscape.y)
	for aspect, i in GRID_ASPECTS {
		if aspect.ratio == reduced do return i
	}
	return -1
}

grid_dimensions_for_target :: proc(ratio: [2]int, longest: int, portrait: bool) -> (dims: [2]int, ok: bool) {
	// Divide before rounding so a large target cannot overflow on the addition.
	axis := ratio.x
	k := longest / axis
	if longest % axis >= (axis + 1) / 2 do k += 1
	k = max(1, k)
	if k > max(int) / axis do return {}, false
	dims = k * ratio
	return dims.yx if portrait else dims, true
}

gui_grid :: proc(dims: ^[2]int, feedback: ^Simulation_Feedback) {
	style := imgui.GetStyle()
	preview_width: f32 = 108
	controls_width := imgui.GetContentRegionAvail().x - preview_width - style.ItemSpacing.x
	frame_height := imgui.GetFrameHeight()
	dimensions_text :: proc(dims: [2]int) -> cstring {
		return fmt.ctprintf("%d × %d", dims.x, dims.y)
	}

	imgui.BeginGroup()
	controls_origin := imgui.GetCursorPos()

	// Apply a text edit before handling a dropdown or transpose click that
	// takes focus away from the input. The fields occupy the bottom row.
	label_and_combo_height := imgui.GetTextLineHeightWithSpacing() + imgui.GetFrameHeightWithSpacing()
	imgui.SetCursorPosY(controls_origin.y + 2 * label_and_combo_height)
	times_width := imgui.CalcTextSize("×").x
	input_width := (controls_width - times_width - 2 * style.ItemSpacing.x) / 2
	// The model validates the dimensions; the fields accept any whole number
	// that an int holds.
	input_dimension :: proc(
		label, tooltip: cstring,
		field: Simulation_Field,
		value: ^int,
		width: f32,
		feedback: ^Simulation_Feedback,
	) {
		imgui.SetNextItemWidth(width)
		applied, result, problem := whole_number_field(
			label,
			u64(value^),
			u64(max(int)),
			"Each axis is limited to 9223372036854775807 cells.",
		)
		imgui.SetItemTooltip("%s", tooltip)
		if applied {
			feedback^ = {field, problem}
			if problem == nil do value^ = int(result)
		}
	}
	input_dimension("##width", "Width in cells", .Width, &dims.x, input_width, feedback)
	imgui.SameLine()
	imgui.TextUnformatted("×")
	imgui.SameLine()
	input_dimension("##height", "Height in cells", .Height, &dims.y, input_width, feedback)

	imgui.SetCursorPos(controls_origin)
	imgui.TextUnformatted("Aspect ratio")
	aspect_index := grid_aspect_index(dims^)
	portrait := dims.y > dims.x
	orientation := int(portrait)
	ratio_label: cstring = "Custom"
	if aspect_index >= 0 do ratio_label = GRID_ASPECTS[aspect_index].labels[orientation]
	imgui.SetNextItemWidth(controls_width - frame_height - style.ItemInnerSpacing.x)
	aspect_combo := dropdown_begin("##aspect_ratio", ratio_label, {.HeightLargest})
	if aspect_combo.open || aspect_combo.step != 0 {
		valid := rds.valid_grid_dimensions(dims^)
		target := max(dims.x, dims.y) if valid else 1024
		if aspect_combo.open {
			for aspect, i in GRID_ASPECTS {
				candidate, fits := grid_dimensions_for_target(aspect.ratio, target, portrait)
				label := fmt.ctprintf("%s — %s", aspect.labels[orientation], aspect.description)
				selected := aspect_index == i
				if dropdown_selectable(aspect_combo, label, selected, {.Disabled} if !fits else {}) &&
				   (!selected || !valid) {
					dims^ = candidate
				}
				if selected do imgui.SetItemDefaultFocus()
			}
			dropdown_end(aspect_combo)
		} else {
			next := aspect_index
			for _ in GRID_ASPECTS {
				next = dropdown_cycle_index(next, len(GRID_ASPECTS), aspect_combo.step)
				if next == aspect_index do break
				candidate, fits := grid_dimensions_for_target(GRID_ASPECTS[next].ratio, target, portrait)
				if fits {
					dims^ = candidate
					break
				}
			}
		}
	}
	imgui.SameLine(0, style.ItemInnerSpacing.x)
	if imgui.Button("##transpose", {frame_height, frame_height}) do dims^ = dims^.yx
	imgui.SetItemTooltip("Transpose width and height")

	// Draw the transpose icon so it is available with every sidebar font.
	button_center := (imgui.GetItemRectMin() + imgui.GetItemRectMax()) / 2
	draw_list := imgui.GetWindowDrawList()
	icon_color := imgui.GetColorU32(.Text)
	for direction in ([2]f32{-1, 1}) {
		tip := button_center + direction * imgui.Vec2{7, -3}
		imgui.DrawList_AddLine(draw_list, tip - imgui.Vec2{14 * direction, 0}, tip, icon_color)
		imgui.DrawList_AddLine(draw_list, tip - imgui.Vec2{3 * direction, -3}, tip, icon_color)
		imgui.DrawList_AddLine(draw_list, tip - imgui.Vec2{3 * direction, 3}, tip, icon_color)
	}

	imgui.TextUnformatted("Grid size")
	aspect_index = grid_aspect_index(dims^)
	sizes: [len(GRID_SIZE_TIERS)][2]int
	size_count := 0
	size_index := -1
	size_label: cstring = "Custom"
	if aspect_index >= 0 {
		ratio := GRID_ASPECTS[aspect_index].ratio
		for tier in GRID_SIZE_TIERS {
			size, _ := grid_dimensions_for_target(ratio, tier, dims.y > dims.x)
			if size_count > 0 && size == sizes[size_count - 1] do continue
			sizes[size_count] = size
			if size == dims^ {
				size_index, size_label = size_count, dimensions_text(size)
			}
			size_count += 1
		}
	}
	imgui.BeginDisabled(size_count == 0)
	imgui.SetNextItemWidth(controls_width)
	size_combo := dropdown_begin("##grid_size", size_label)
	next_size := size_index
	if size_combo.open {
		for size, i in sizes[:size_count] {
			selected := i == size_index
			if dropdown_selectable(size_combo, dimensions_text(size), selected) do next_size = i
			if selected do imgui.SetItemDefaultFocus()
		}
		dropdown_end(size_combo)
	} else if size_combo.step != 0 {
		next_size = dropdown_cycle_index(size_index, size_count, size_combo.step)
	}
	if next_size >= 0 do dims^ = sizes[next_size]
	imgui.EndDisabled()
	imgui.EndGroup()

	imgui.SameLine()
	imgui.BeginGroup()
	preview_x := imgui.GetCursorPosX()
	preview_origin := imgui.GetCursorScreenPos()
	preview_box := imgui.Vec2{preview_width, 88}
	imgui.Dummy(preview_box)

	cell_text: cstring = "Invalid grid"
	if rds.valid_grid_dimensions(dims^) {
		// Fit the exact ratio into a fixed box. Skip geometry that is
		// narrower than a pixel rather than exaggerating an extreme ratio.
		W, H := f64(dims.x), f64(dims.y)
		scale := min(f64(preview_box.x - 8) / W, f64(preview_box.y - 8) / H)
		size := imgui.Vec2{f32(W * scale), f32(H * scale)}
		if min(size.x, size.y) >= 1 {
			first := preview_origin + (preview_box - size) / 2
			last := first + size
			fill := imgui.GetColorU32ImVec4({0.23, 0.30, 0.24, 1})
			lattice := imgui.GetColorU32ImVec4({0.40, 0.50, 0.39, 0.38})
			outline := imgui.GetColorU32ImVec4({0.40, 0.55, 0.50, 1})
			imgui.DrawList_AddRectFilled(draw_list, first, last, fill)
			columns, rows := int(size.x / 9), int(size.y / 9)
			for i in 1 ..< columns {
				x := first.x + size.x * (f32(i) / f32(columns))
				imgui.DrawList_AddLineV(draw_list, x, first.y, last.y, lattice)
			}
			for i in 1 ..< rows {
				y := first.y + size.y * (f32(i) / f32(rows))
				imgui.DrawList_AddLineH(draw_list, first.x, last.x, y, lattice)
			}
			imgui.DrawList_AddRect(draw_list, first, last, outline)
		}

		digits := fmt.tprintf("%d", dims.x * dims.y)
		grouped: [25]u8 // Up to 19 decimal digits and six separators.
		n := 0
		for digit, i in digits {
			if i > 0 && (len(digits) - i) % 3 == 0 {
				grouped[n] = ','
				n += 1
			}
			grouped[n] = u8(digit)
			n += 1
		}
		cell_text = fmt.ctprintf("%s cells", string(grouped[:n]))
	}

	imgui.PushFontFloat(nil, 16)
	imgui.PushTextWrapPos(preview_x + preview_width)
	for text in ([2]cstring{dimensions_text(dims^), cell_text}) {
		imgui.SetCursorPosX(preview_x + max(0, (preview_width - imgui.CalcTextSize(text).x) / 2))
		imgui.TextUnformatted(text)
	}
	imgui.PopTextWrapPos()
	imgui.PopFont()
	imgui.EndGroup()

	show_simulation_feedback(feedback^, .Width)
	show_simulation_feedback(feedback^, .Height)
}
