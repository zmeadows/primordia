package program

import "vendor:glfw"

import "../../vendor/imgui"

Dropdown_Arrow :: enum {
	None,
	Press,
	Repeat,
}

Dropdown_Input :: struct {
	up, down: Dropdown_Arrow,
	clicked:  bool,
}

Dropdown :: struct {
	id:   imgui.ID,
	open: bool,
	step: int,
}

@(private = "file")
dropdown_focus: struct {
	id:          imgui.ID,
	repeat_step: int,
	seen:        bool,
}

@(private = "file")
dropdown_frame: struct {
	input:          Dropdown_Input,
	window_focused: bool,
	clicked:        bool,
	escape_pending: bool,
	dismissal:      struct {
		combo_id, popup_id: imgui.ID,
	},
}

dropdown_clear_focus :: proc() {
	dropdown_focus = {}
	dropdown_frame.dismissal = {}
}

dropdown_arrow_event :: proc "contextless" (arrow: ^Dropdown_Arrow, action, mods: i32) {
	// Every new hold starts unarmed, including a press with modifiers.
	if action == glfw.PRESS do dropdown_focus.repeat_step = 0
	if mods & (glfw.MOD_SHIFT | glfw.MOD_CONTROL | glfw.MOD_ALT | glfw.MOD_SUPER) != 0 do return
	if action == glfw.PRESS {
		arrow^ = .Press
	} else if action == glfw.REPEAT && arrow^ == .None {
		arrow^ = .Repeat
	}
}

// The app uses GLFW Escape presses before ImGui processes its event queue.
dropdown_cancel_before_frame :: proc(escape, focus_lost: bool) -> (consumed: bool) {
	consumed = escape && dropdown_focus.id != 0
	if consumed || focus_lost do dropdown_clear_focus()
	if consumed do dropdown_frame.escape_pending = true
	return
}

dropdown_begin_frame :: proc(input: Dropdown_Input, window_focused: bool) {
	if !window_focused do dropdown_clear_focus()
	dropdown_frame.window_focused = window_focused
	dropdown_frame.input = input
	dropdown_frame.clicked = false
	dropdown_focus.seen = false
	for clicked in imgui.GetIO().MouseClicked do dropdown_frame.clicked |= clicked
}

dropdown_escape_pending :: proc() -> bool {
	return dropdown_frame.escape_pending
}

// ImGui finalizes outside-click dismissal during Render's EndFrame.
dropdown_end_frame :: proc(escape_pressed: bool) {
	if !dropdown_focus.seen do dropdown_focus = {}
	dismissal := dropdown_frame.dismissal
	dropdown_frame.dismissal = {}
	if dismissal.combo_id != 0 &&
	   !escape_pressed &&
	   !dropdown_frame.escape_pending &&
	   !imgui.IsPopupOpenID(dismissal.popup_id, imgui.PopupFlags_AnyPopupLevel) {
		dropdown_focus = {
			id = dismissal.combo_id,
		}
	}

	// ImGui may defer the Escape press behind a mouse event. Keep it
	// reserved through delivery, even if an active widget owned the key.
	if !dropdown_frame.escape_pending do return
	escape := imgui.GetKeyData(.Escape)
	if (escape.Down && escape.DownDuration == 0) || !dropdown_frame.window_focused {
		dropdown_frame.escape_pending = false
	}
}

dropdown_begin :: proc(label, preview: cstring, flags: imgui.ComboFlags = {}) -> (combo: Dropdown) {
	combo.id = imgui.GetID(label)
	combo.open = imgui.BeginCombo(label, preview, flags)
	if combo.open {
		if dropdown_focus.id != combo.id do dropdown_clear_focus()
		dropdown_focus.repeat_step = 0
		// ImGui closes popups on Escape only with keyboard navigation, which
		// the app leaves off. Keep focus on the combo, as a selection does.
		if imgui.IsKeyPressed(.Escape, false) && !imgui.IsAnyItemActive() {
			imgui.CloseCurrentPopup()
			if dropdown_frame.window_focused do dropdown_focus = {
				id = combo.id,
			}
		}
		return
	}

	if !dropdown_keep_focus(combo.id) do return
	imgui.DrawList_AddRect(
		imgui.GetWindowDrawList(),
		imgui.GetItemRectMin(),
		imgui.GetItemRectMax(),
		imgui.GetColorU32(.NavCursor),
		imgui.GetStyle().FrameRounding,
	)

	// A native mouse press takes priority even if ImGui trickles it into a
	// later frame. Query popups at this level so the host modal can cycle.
	input := dropdown_frame.input
	if input.clicked ||
	   dropdown_frame.clicked ||
	   imgui.IsAnyItemActive() ||
	   imgui.IsPopupOpen("", imgui.PopupFlags_AnyPopupId) ||
	   (input.up != .None && input.down != .None) {
		dropdown_focus.repeat_step = 0
		return
	}
	arrow, step := input.down, 1
	if input.up != .None do arrow, step = input.up, -1
	if arrow == .Press do dropdown_focus.repeat_step = step
	if arrow != .None && dropdown_focus.repeat_step == step do combo.step = step
	return
}

dropdown_selectable :: proc(
	combo: Dropdown,
	label: cstring,
	selected: bool,
	flags: imgui.SelectableFlags = {},
) -> bool {
	if !imgui.Selectable(label, selected, flags) do return false
	if dropdown_frame.window_focused && !dropdown_frame.escape_pending {
		dropdown_focus = {
			id = combo.id,
		}
	}
	return true
}

dropdown_end :: proc(combo: Dropdown) {
	in_popup := dropdown_frame.clicked && imgui.IsWindowHovered(imgui.HoveredFlags_AllowWhenBlockedByActiveItem)
	popup_to_check: imgui.ID
	if dropdown_frame.window_focused && dropdown_frame.clicked && !in_popup {
		popup_id := imgui.GetCurrentWindowRead().PopupId
		if imgui.IsPopupOpenID(popup_id, imgui.PopupFlags_AnyPopupLevel) do popup_to_check = popup_id
	}
	imgui.EndCombo()
	dropdown_keep_focus(combo.id, in_popup)
	if popup_to_check != 0 && dropdown_item_available(combo.id) {
		dropdown_frame.dismissal.combo_id = combo.id
		dropdown_frame.dismissal.popup_id = popup_to_check
	}
}

@(private = "file")
dropdown_item_available :: proc(id: imgui.ID) -> bool {
	return imgui.GetItemID() == id && imgui.IsItemVisible() && .Disabled not_in imgui.GetItemFlags()
}

@(private = "file")
dropdown_keep_focus :: proc(id: imgui.ID, click_in_popup := false) -> bool {
	if dropdown_focus.id != id do return false
	hover_flags :: imgui.HoveredFlags_AllowWhenBlockedByPopup | imgui.HoveredFlags_AllowWhenBlockedByActiveItem
	if !dropdown_item_available(id) ||
	   (dropdown_frame.clicked && !click_in_popup && !imgui.IsItemHovered(hover_flags)) {
		dropdown_clear_focus()
		return false
	}
	dropdown_focus.seen = true
	return true
}

// An off-list value (such as a custom grid size) enters at the nearest end
// in the requested direction. The caller supplies the actual option order.
dropdown_cycle_index :: proc(current, count, step: int) -> int {
	if current < 0 do return 0 if step > 0 else count - 1
	return (current + step + count) % count
}

// The indexed choice tables and catalogs use contiguous enum values in order.
dropdown_cycle_enum :: proc(value: $E, step: int, unavailable: bit_set[E] = nil) -> E {
	first := int(min(E))
	count := int(max(E)) - first + 1
	index := int(value) - first
	for _ in 0 ..< count {
		index = dropdown_cycle_index(index, count, step)
		candidate := E(first + index)
		if candidate not_in unavailable do return candidate
	}
	return value
}

// A dropdown of named enum choices with optional descriptions. A mouse
// selection can pick the current value, for example to reload a preset.
choice_combo :: proc(
	label: cstring,
	value: ^$E,
	names: [E]cstring,
	descriptions: [E]cstring,
	unavailable: bit_set[E] = nil,
	flags: imgui.ComboFlags = {.HeightLargest},
) -> (
	changed, picked: bool,
) {
	combo := dropdown_begin(label, names[value^], flags)
	choice := value^
	if combo.open {
		for name, candidate in names {
			selected := candidate == value^
			item_flags := imgui.SelectableFlags{.Disabled} if candidate in unavailable else {}
			if dropdown_selectable(combo, name, selected, item_flags) {
				choice, picked = candidate, true
			}
			if descriptions[candidate] != nil do tooltip(descriptions[candidate])
			if selected do imgui.SetItemDefaultFocus()
		}
		dropdown_end(combo)
	} else {
		if descriptions[value^] != nil do tooltip(descriptions[value^])
		if combo.step != 0 {
			choice = dropdown_cycle_enum(value^, combo.step, unavailable)
			picked = choice != value^
		}
	}
	changed = choice != value^
	if changed do value^ = choice
	return
}
