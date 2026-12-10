package program

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "primordia:visualization"

import "../../vendor/imgui"

ZOOM_INCREMENT :: 1.2
BOX_DRAG_THRESHOLD :: 6 // window coordinates

// The center is in cells from the upper-left domain edge. Magnification
// scales both axes relative to the fitted, full-domain view.
Camera :: struct {
	center:        [2]f64,
	magnification: f64,
}

Viewport_Gesture :: enum {
	None,
	Pan,
	Box,
}

Viewport_Navigation :: struct {
	camera:     Camera,
	gesture:    Viewport_Gesture,
	pan_start:  [2]f64,
	pointer:    [2]f64, // window coordinates, including outside the viewport
	box_anchor: [2]f64, // fractions of the viewport from its upper-left corner
}

camera_fit :: proc(camera: ^Camera, grid: [2]f64) {
	camera^ = {grid / 2, 1}
}

camera_max_magnification :: proc(grid: [2]f64) -> f64 {
	// Show at least half a cell on the shorter axis. The field shader keeps
	// the large integer translation separate from local FP32 fractions.
	return 2 * min(grid.x, grid.y)
}

camera_region :: proc(camera: Camera, grid: [2]f64) -> visualization.Visible_Region {
	size := grid / camera.magnification
	return {camera.center - size / 2, size}
}

camera_move :: proc(camera: ^Camera, grid, center: [2]f64) {
	half := grid / (2 * camera.magnification)
	camera.center = linalg.clamp(center, half, grid - half)
}

camera_zoom :: proc(camera: ^Camera, grid: [2]f64, anchor: [2]f64, increments: f64) {
	magnification := clamp(
		camera.magnification * math.pow(ZOOM_INCREMENT, increments),
		1,
		camera_max_magnification(grid),
	)
	if magnification == camera.magnification do return

	size := grid / magnification
	shift := (anchor - 0.5) * (grid / camera.magnification - size)
	camera.magnification = magnification
	camera_move(camera, grid, camera.center + shift)
}

cancel_viewport_gesture :: proc(navigation: ^Viewport_Navigation) {
	if navigation.gesture == .Pan do navigation.camera.center = navigation.pan_start
	navigation.gesture = .None
}

gui_popup_open :: proc() -> bool {
	return imgui.IsPopupOpen("", imgui.PopupFlags_AnyPopupId | imgui.PopupFlags_AnyPopupLevel)
}

gui_captures_keyboard :: proc() -> bool {
	return imgui.GetIO().WantCaptureKeyboard || imgui.IsAnyItemActive() || gui_popup_open()
}

gui_navigate_viewport :: proc(
	navigation: ^Viewport_Navigation,
	viewport: Simulation_Viewport,
	grid: [2]f64,
	accept_input: bool,
	keys: Key_Presses,
) {
	if !accept_input || imgui.IsAnyItemActive() || gui_popup_open() {
		cancel_viewport_gesture(navigation)
		return
	}

	io := imgui.GetIO()
	camera := &navigation.camera
	mouse := [2]f64{f64(io.MousePos.x), f64(io.MousePos.y)}
	mouse_valid := imgui.IsMousePosValid()
	// A click may activate an input field when a sidebar is drawn later in
	// this frame, before WantCaptureKeyboard reflects that widget's focus.
	gui_click := io.WantCaptureMouse && imgui.IsMouseClicked(.Left)
	if navigation.gesture == .None && !io.WantCaptureKeyboard && !gui_click {
		if keys.fit do camera_fit(camera, grid)
		increments := int(keys.zoom_in) - int(keys.zoom_out)
		if increments != 0 && viewport.size.x > 0 do camera_zoom(camera, grid, {0.5, 0.5}, f64(increments))
	}
	if viewport.size.x <= 0 {
		cancel_viewport_gesture(navigation)
		return
	}

	if navigation.gesture == .None {
		if !mouse_valid || io.WantCaptureMouse || io.KeyCtrl || io.KeyAlt || io.KeySuper do return

		anchor := (mouse - viewport.origin) / viewport.size
		if anchor.x < 0 || anchor.y < 0 || anchor.x >= 1 || anchor.y >= 1 do return
		if io.MouseWheel != 0 do camera_zoom(camera, grid, anchor, f64(io.MouseWheel))

		button := imgui.MouseButton.Middle
		gesture := Viewport_Gesture.Pan
		if !imgui.IsMouseClicked(button) {
			if !io.KeyShift do return
			imgui.SetMouseCursor(.ResizeNWSE)
			button, gesture = .Left, .Box
			if !imgui.IsMouseClicked(button) do return
		}
		click := io.MouseClickedPos[button]
		pointer := [2]f64{f64(click.x), f64(click.y)}
		start := (pointer - viewport.origin) / viewport.size
		if start.x < 0 || start.y < 0 || start.x >= 1 || start.y >= 1 do return

		navigation.gesture = gesture
		navigation.pointer = pointer
		navigation.pan_start = camera.center
		navigation.box_anchor = start
	}

	// An owned drag can cross letterboxing and panels. A missing pointer
	// position leaves the last endpoint intact, including on button release.
	button := imgui.MouseButton.Middle if navigation.gesture == .Pan else imgui.MouseButton.Left
	held := imgui.IsMouseDown(button)
	if navigation.gesture == .Pan {
		if mouse_valid {
			size := grid / camera.magnification
			delta := (mouse - navigation.pointer) * (size / viewport.size)
			camera_move(camera, grid, camera.center - delta)
		}
		if held do imgui.SetMouseCursor(.ResizeAll)
	} else {
		endpoint := mouse if mouse_valid else navigation.pointer
		end := linalg.clamp((endpoint - viewport.origin) / viewport.size, [2]f64{0, 0}, [2]f64{1, 1})
		start := navigation.box_anchor
		fraction := linalg.abs(end - start)
		drag_size := fraction * viewport.size
		if max(drag_size.x, drag_size.y) >= BOX_DRAG_THRESHOLD {
			// Fit both endpoints and keep the result inside the current view,
			// so the overlay can show the entire region that release will reveal.
			zoom := min(camera_max_magnification(grid), camera.magnification / max(fraction.x, fraction.y))
			half := 0.5 * camera.magnification / zoom
			midpoint := linalg.clamp((start + end) / 2, [2]f64{half, half}, [2]f64{1 - half, 1 - half})
			if held {
				lo := viewport.origin + (midpoint - half) * viewport.size
				hi := viewport.origin + (midpoint + half) * viewport.size
				p0 := imgui.Vec2{f32(lo.x), f32(lo.y)}
				p1 := imgui.Vec2{f32(hi.x), f32(hi.y)}
				draw_list := imgui.GetForegroundDrawList()
				view_min := imgui.Vec2{f32(viewport.origin.x), f32(viewport.origin.y)}
				view_max := view_min + imgui.Vec2{f32(viewport.size.x), f32(viewport.size.y)}
				imgui.DrawList_PushClipRect(draw_list, view_min, view_max, true)
				imgui.DrawList_AddRectFilled(draw_list, p0, p1, imgui.GetColorU32(.NavCursor, 0.18))
				imgui.DrawList_AddRect(draw_list, p0, p1, imgui.GetColorU32(.NavCursor, 0.85))
				imgui.DrawList_PopClipRect(draw_list)
			} else {
				center := camera.center + (midpoint - 0.5) * (grid / camera.magnification)
				camera.magnification = zoom
				camera_move(camera, grid, center)
			}
		}
		if held do imgui.SetMouseCursor(.ResizeNWSE)
	}
	if mouse_valid do navigation.pointer = mouse
	if !held do navigation.gesture = .None
}

gui_top_bar :: proc(
	layout: Gui_Layout,
	camera: ^Camera,
	grid: [2]f64,
	statistics: Runtime_Statistics,
	bold_font: ^imgui.Font,
) {
	if layout.central_width <= 0 || layout.bar_height <= 0 do return
	flags := imgui.WindowFlags {
		.NoTitleBar,
		.NoResize,
		.NoMove,
		.NoCollapse,
		.NoSavedSettings,
		.NoDocking,
		.NoNavInputs,
		.NoFocusOnAppearing,
		.NoScrollbar,
		.NoScrollWithMouse,
	}
	style := imgui.GetStyle()
	padding := style.WindowPadding.x
	imgui.SetNextWindowPos({SIDEBAR_WIDTH, 0})
	imgui.SetNextWindowSize({layout.central_width, layout.bar_height})
	imgui.PushStyleVarImVec2(.WindowPadding, {})
	imgui.PushStyleVarImVec2(.WindowMinSize, {1, 1})
	imgui.PushStyleColorImVec4(.WindowBg, style.Colors[imgui.Col.MenuBarBg])
	visible := imgui.Begin("Top bar", nil, flags)
	imgui.PopStyleColor()
	imgui.PopStyleVar(2)
	defer imgui.End()
	if !visible || layout.bar_height < imgui.GetFrameHeight() do return

	// Give Fit to View the row first. When the full label won't fit, keep
	// the button and its tooltip as long as there's room for the short label.
	left, right: f32
	{
		imgui.PushFontFloat(bold_font, 0)
		defer imgui.PopFont()

		fit_label: cstring = "Fit to View###fit"
		label_width := imgui.CalcTextSize(fit_label, hide_text_after_double_hash = true).x
		if label_width > layout.central_width {
			fit_label = "Fit###fit"
			label_width = imgui.CalcTextSize(fit_label, hide_text_after_double_hash = true).x
		}
		if label_width > layout.central_width do return

		button_padding := min(style.FramePadding.x, math.floor((layout.central_width - label_width) / 2))
		fit_width := label_width + 2 * button_padding
		margin := min(padding, math.floor((layout.central_width - fit_width) / 2))
		right = layout.central_width - margin
		imgui.SetCursorPosX(margin)
		imgui.PushStyleVarImVec2(.FramePadding, {button_padding, style.FramePadding.y})
		if imgui.Button(fit_label, {fit_width, 0}) do camera_fit(camera, grid)
		imgui.PopStyleVar()
		imgui.SetItemTooltip("Fit to View (.)")

		left = margin + fit_width
		magnification := camera.magnification
		label: cstring = "1×"
		if magnification > 1 {
			label = fmt.ctprintf("%.1f×" if magnification < 10 else "%.0f×", magnification)
		}
		if end := left + style.ItemSpacing.x + imgui.CalcTextSize(label).x; end <= right {
			imgui.SameLine()
			imgui.AlignTextToFramePadding()
			imgui.TextUnformatted(label)
			left = end
		}
	}
	left += 2 * style.ItemSpacing.x

	INACTIVE :: "—"
	rate, mcups, fps: cstring = INACTIVE, INACTIVE, INACTIVE
	rate_target := fmt.ctprintf("/%.0f", SIMULATED_TIME_PER_SECOND)
	if statistics.rates_measured {
		rate = fmt.ctprintf("%.0f", statistics.simulated_time_per_second)
		mcups = fmt.ctprintf("%.0f", statistics.mcups)
	}
	if statistics.frames_per_second > 0 do fps = fmt.ctprintf("%.0f", statistics.frames_per_second)

	Statistic :: struct {
		label, value, width_example, tooltip: cstring,
		value_x, value_width, width:          f32,
	}
	stats := [?]Statistic {
		{
			label = "Time",
			value = fmt.ctprintf("%.1f", statistics.simulated_time),
			width_example = "0000.0",
			tooltip = "Simulated time since the initial state",
		},
		{
			label = "Rate",
			value = rate,
			width_example = "000",
			tooltip = "Measured simulated time per real second / target simulated time per real second",
		},
		{
			label = "MCUPS",
			value = mcups,
			width_example = "00000",
			tooltip = "Millions of completed cell updates per real second",
		},
		{label = "FPS", value = fps, width_example = "000", tooltip = "Frames drawn per real second"},
	}
	RATE_INDEX :: 1
	target_width := imgui.CalcTextSize(rate_target).x
	for &stat in stats {
		stat.value_x = imgui.CalcTextSize(stat.label).x + style.ItemInnerSpacing.x
		if stat.value == INACTIVE do stat.value_width = imgui.CalcTextSize(INACTIVE).x
	}

	separator_gap := style.ItemSpacing.x
	separator_width := 2 * separator_gap + 1
	imgui.PushFontFloat(bold_font, 0)
	for &stat, i in stats {
		if stat.value != INACTIVE do stat.value_width = imgui.CalcTextSize(stat.value).x
		stat.value_x += max(0, imgui.CalcTextSize(stat.width_example).x - stat.value_width)
		stat.width = stat.value_x + stat.value_width
		if i == RATE_INDEX do stat.width += target_width
	}
	imgui.PopFont()

	// Omit the leftmost statistics first as the row narrows.
	first := len(stats)
	stats_x := right
	for i := len(stats) - 1; i >= 0; i -= 1 {
		x := stats_x - stats[i].width
		if first < len(stats) do x -= separator_width
		if x < left do break
		stats_x, first = x, i
	}

	draw_list := imgui.GetWindowDrawList()
	muted := imgui.GetColorU32ImVec4(SECTION_COLOR)
	emphasis := imgui.GetColorU32(.Text)
	font_size := imgui.GetFontSize()
	for i := first; i < len(stats); i += 1 {
		stat := stats[i]
		imgui.SetCursorPos({stats_x, 0})
		p := imgui.GetCursorScreenPos()
		imgui.Dummy({stat.width, imgui.GetFrameHeight()})
		imgui.SetItemTooltip("%s", stat.tooltip)

		p.y += style.FramePadding.y
		imgui.DrawList_AddText(draw_list, p, muted, stat.label)
		value_pos := p + imgui.Vec2{stat.value_x, 0}
		if stat.value == INACTIVE {
			imgui.DrawList_AddText(draw_list, value_pos, muted, stat.value)
		} else {
			imgui.DrawList_AddTextImFontPtr(draw_list, bold_font, font_size, value_pos, emphasis, stat.value)
			if i == RATE_INDEX {
				imgui.DrawList_AddText(draw_list, value_pos + imgui.Vec2{stat.value_width, 0}, muted, rate_target)
			}
		}
		stats_x += stat.width
		if i + 1 < len(stats) {
			x := p.x + stat.width + separator_gap
			imgui.DrawList_AddLineV(draw_list, x, p.y + 2, p.y + font_size - 2, imgui.GetColorU32(.Separator))
			stats_x += separator_width
		}
	}
}
