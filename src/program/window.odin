package program

import "core:fmt"
import "core:math"
import "vendor:glfw"

// The widest window requested, within the X11 limit of 32767 and common OpenGL
// viewport limits, for when no monitor work area bounds it more tightly.
MAX_WINDOW_WIDTH :: 16384

// Request enough room between the sidebars for the controls and for the
// fitted grid, up to the available width of the primary monitor.
window_width_for_grid :: proc(dims: [2]int, content_height: f64) -> i32 {
	central_width := max(MIN_CENTRAL_WIDTH, math.round(content_height * f64(dims.x) / f64(dims.y)))
	width := min(2 * SIDEBAR_WIDTH + central_width, MAX_WINDOW_WIDTH)
	if monitor := glfw.GetPrimaryMonitor(); monitor != nil {
		_, _, work_width, _ := glfw.GetMonitorWorkarea(monitor)
		if work_width > 0 do width = min(width, f64(work_width))
	}
	return i32(width)
}

Windowed_Geometry :: struct {
	size, position: [2]i32,
	grid_width:     i32, // updated windowed width requested by a grid edit in fullscreen
}

toggle_fullscreen :: proc(window: glfw.WindowHandle, windowed: ^Windowed_Geometry) -> bool {
	// The monitor association tracks GLFW requests. The compositor can also
	// fullscreen the surface independently, which GLFW leaves private.
	fullscreen := glfw.GetWindowMonitor(window) != nil
	wayland := glfw.GetPlatform() == glfw.PLATFORM_WAYLAND
	glfw.GetError()
	if fullscreen {
		x, y := windowed.position.x, windowed.position.y
		width := windowed.grid_width if windowed.grid_width > 0 else windowed.size.x
		glfw.SetWindowMonitor(window, nil, x, y, width, windowed.size.y, glfw.DONT_CARE)
	} else {
		width, height := glfw.GetWindowSize(window)
		geometry := Windowed_Geometry {
			size = {width, height},
		}
		monitor := glfw.GetPrimaryMonitor()
		// Wayland exposes neither a global window position nor the output
		// containing a window. Ask for its primary output.
		if !wayland {
			x, y := glfw.GetWindowPos(window)
			geometry.position = {x, y}
			largest_overlap: i64
			for candidate in glfw.GetMonitors() {
				mode := glfw.GetVideoMode(candidate)
				if mode == nil do continue
				mx, my := glfw.GetMonitorPos(candidate)
				overlap_width := max(0, min(x + width, mx + mode.width) - max(x, mx))
				overlap_height := max(0, min(y + height, my + mode.height) - max(y, my))
				overlap := i64(overlap_width) * i64(overlap_height)
				if overlap > largest_overlap {
					monitor, largest_overlap = candidate, overlap
				}
			}
		}
		if monitor == nil {
			fmt.eprintln("Cannot enter fullscreen without a monitor")
			return false
		}
		mode := glfw.GetVideoMode(monitor)
		if mode == nil {
			fmt.eprintln("Cannot enter fullscreen without the monitor's current video mode")
			return false
		}
		windowed^ = geometry
		// Use the current mode to avoid a display-mode switch. The compositor
		// chooses the actual Wayland dimensions and configures them asynchronously.
		glfw.SetWindowMonitor(window, monitor, 0, 0, mode.width, mode.height, mode.refresh_rate)
	}
	if description, code := glfw.GetError(); code != glfw.NO_ERROR {
		fmt.eprintfln("Could not change fullscreen mode (%#x): %s", code, description)
	}
	now_fullscreen := glfw.GetWindowMonitor(window) != nil
	if !wayland && !now_fullscreen do windowed.grid_width = 0
	return now_fullscreen != fullscreen
}
