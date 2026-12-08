package program

import "core:fmt"
import "core:math"
import "core:os"
import "core:time"

import cmn "primordia:common"
import "primordia:graphics"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import gl "vendor:OpenGL"
import "vendor:glfw"

import "../../vendor/imgui"

GRID_VERTEX_SOURCE :: #load("shaders/grid.vert", string)
GRAYSCALE_SOURCE :: #load("shaders/grayscale.frag", string)
INK_CONTOURS_SOURCE :: #load("shaders/ink_contours.frag", string)

// Tab and Shift+Tab cycle through the visualizations in declaration order.
Visualization :: enum {
	Grayscale,
	Ink_Contours,
}
VISUALIZATION_SOURCES :: [Visualization]string {
	.Grayscale    = GRAYSCALE_SOURCE,
	.Ink_Contours = INK_CONTOURS_SOURCE,
}
DEFAULT_VISUALIZATION :: Visualization.Ink_Contours

// Simulated time advances by 900 units per second of real time, the pace of
// the earlier CPU application at 30 steps of 0.5 per 60 Hz frame. Smaller
// timesteps take proportionally more steps. When the GPU cannot keep up, the
// frame limit below slows the simulation rather than letting work accumulate.
SIMULATED_TIME_PER_SECOND :: 900.0

// The most real time credited to the simulation in one frame. Time lost to
// longer stalls is skipped rather than caught up with a burst of steps. On
// Wayland, a hidden window is not reported as minimized; SwapBuffers blocks
// until it is shown again, which ends in such a stall.
MAX_FRAME_SECONDS :: 0.1

// Configuration edits the settings of an unevolved simulation, shown as a
// preview. Starting integrates that simulation, and returning to configuration
// discards its evolved state. A simulation exists while running or paused.
Phase :: enum {
	Configuring,
	Running,
	Paused,
}

STARTUP_PRESET :: rds.Pattern_Preset.Kappa_Coral_Maze

// The widest window requested, within the X11 limit of 32767 and common OpenGL
// viewport limits, for when no monitor work area bounds it more tightly.
MAX_WINDOW_WIDTH :: 16384

// Key presses received since the last frame, in the order the frame applies
// them: return to configuration, then pause toggle, which configuration
// ignores, then visualization steps. Key repeats are ignored.
Key_Presses :: struct {
	return_to_configuration: bool,
	toggle_pause:            bool,
	visualization_step:      int, // +1 per Tab, -1 per Shift+Tab
}

key_callback :: proc "c" (window: glfw.WindowHandle, key, scancode, action, mods: i32) {
	if action != glfw.PRESS do return

	presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
	switch key {
	case glfw.KEY_SPACE:
		presses.toggle_pause = !presses.toggle_pause
	case glfw.KEY_ESCAPE:
		presses.return_to_configuration = true
	case glfw.KEY_TAB:
		presses.visualization_step += -1 if mods & glfw.MOD_SHIFT != 0 else 1
	}
}

// The width giving the simulation viewport the grid's aspect ratio at the window
// height, bounded by the primary monitor's work area when GLFW reports one.
// Within a narrower window, the renderer letterboxes the grid.
window_width_for_grid :: proc(dims: [2]int) -> i32 {
	viewport_width := max(1, math.round(WINDOW_HEIGHT * f64(dims[0]) / f64(dims[1])))
	width := min(SIDEBAR_WIDTH + viewport_width, MAX_WINDOW_WIDTH)
	if monitor := glfw.GetPrimaryMonitor(); monitor != nil {
		_, _, work_width, _ := glfw.GetMonitorWorkarea(monitor)
		if work_width > SIDEBAR_WIDTH do width = min(width, f64(work_width))
	}
	return i32(width)
}

main :: proc() {
	if !run() do os.exit(1)
}

run :: proc() -> bool {
	// The window starts at the width of a square grid. The first preview
	// requests the width of the startup grid if it differs.
	requested_window_width: i32 = SIDEBAR_WIDTH + WINDOW_HEIGHT
	window := graphics.context_create(visible = true, width = requested_window_width, height = WINDOW_HEIGHT)
	if window == nil do return false
	defer graphics.context_destroy(window)

	// Presenting at the display rate also limits how far submitted
	// integration steps can run ahead of the GPU.
	glfw.SwapInterval(1)
	fmt.printfln("OpenGL %s; %s", gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

	// Link every visualization up front so that switching only selects a program.
	visualization_programs: [Visualization]u32
	defer for program in visualization_programs {
		if program != 0 do gl.DeleteProgram(program)
	}
	for source, visualization in VISUALIZATION_SOURCES {
		visualization_programs[visualization] = graphics.render_program_create(GRID_VERTEX_SOURCE, source)
		if visualization_programs[visualization] == 0 do return false
	}
	visualization := DEFAULT_VISUALIZATION

	renderer := graphics.grid_renderer_create()
	defer graphics.grid_renderer_destroy(&renderer)

	key_presses: Key_Presses
	glfw.SetWindowUserPointer(window, &key_presses)
	glfw.SetKeyCallback(window, key_callback)

	gui := gui_create(window)
	if gui == nil do return false
	defer gui_destroy(gui)

	preset := STARTUP_PRESET
	settings := preset_settings(preset)
	phase := Phase.Configuring
	previous_phase := phase

	// The simulation, if any, was created from sim_settings. It is zero, with
	// an error to report, when creation failed. The zero settings never match
	// the editable settings, so the first frame creates the preview.
	sim: rds_gpu.Reaction_Diffusion_Sim
	sim_created := false
	defer rds_gpu.sim_destroy(&sim)
	sim_settings: rds.Reaction_Diffusion_Settings
	sim_evolved := false
	simulation_error: cstring

	dt: f32
	step_seconds := 0.0
	unsimulated_seconds := 0.0
	previous_tick := time.tick_now()

	for !glfw.WindowShouldClose(window) {
		free_all(context.temp_allocator)
		glfw.PollEvents()

		// Use ImGui's capture state before NewFrame updates it. A widget can
		// become active after the capture flag is computed. Keys are also ignored
		// while a dropdown is open, so that an Escape meant to close it cannot
		// discard the simulation. Without keyboard navigation, ImGui closes
		// dropdowns only by clicking.
		any_popup := imgui.PopupFlags_AnyPopupId | imgui.PopupFlags_AnyPopupLevel
		if imgui.GetIO().WantCaptureKeyboard || imgui.IsAnyItemActive() || imgui.IsPopupOpen("", any_popup) {
			key_presses = {}
		}

		if key_presses.return_to_configuration do phase = .Configuring
		if key_presses.toggle_pause {
			#partial switch phase {
			case .Running:
				phase = .Paused
			case .Paused:
				phase = .Running
			}
		}

		// Floored modulo wraps steps in either direction.
		visualization = Visualization((int(visualization) + key_presses.visualization_step) %% len(Visualization))

		key_presses = {}

		// A minimized window has nothing to show. Sleep until the next event
		// and pause the simulation rather than spinning.
		framebuffer_width, framebuffer_height := glfw.GetFramebufferSize(window)
		minimized := glfw.GetWindowAttrib(window, glfw.ICONIFIED) != 0
		if minimized || framebuffer_width == 0 || framebuffer_height == 0 {
			glfw.WaitEvents()
			previous_tick = time.tick_now()
			continue
		}

		gui_begin_frame()
		gui_sidebar(&preset, &settings, &visualization, &phase, simulation_error)

		// Bring the simulation in line with this frame's settings and phase
		// before integrating or drawing it. Replace it when the settings change,
		// coalescing a frame's edits, and regenerate the initial state on
		// returning to configuration. An edit committed by clicking Start thus
		// applies before the simulation runs.
		if settings != sim_settings || (phase == .Configuring && sim_evolved) {
			rds_gpu.sim_destroy(&sim)
			sim, sim_created = rds_gpu.sim_create(settings)
			sim_settings = settings
			sim_evolved = false
			simulation_error = nil
			if sim_created {
				// Forward Euler with the nine-point stencil is stable for diffusion alone
				// up to dt = 1.25 / D, where D is the larger diffusion coefficient. The
				// reaction rates, up to about 1 for concentrations in [0, 1], narrow this
				// when D is small: dt = 1 diverged at D = 1 with zero feed and kill rates.
				// This keeps the linearized step stable for reaction rates up to 2 + 0.4 D,
				// tends to 80% of the diffusion bound as D grows, and needs no floor without
				// diffusion. It was tested on the presets and guarantees neither nonlinear
				// stability nor accuracy.
				dt = 1 / (1 + max(sim.D_A, sim.D_B))
				step_seconds = f64(dt) / SIMULATED_TIME_PER_SECOND
			} else {
				simulation_error = explain_simulation_failure(settings)
			}

			// Only an aspect ratio change alters the width, and the window is
			// never asked again for a size it was already asked for.
			if dims, valid := cmn.extract_dimensions(settings.dims); valid {
				width := window_width_for_grid(dims)
				if width != requested_window_width {
					glfw.SetWindowSize(window, width, WINDOW_HEIGHT)
					requested_window_width = width
				}
			}
		}
		if !sim_created do phase = .Configuring

		// Take fixed steps to keep pace with real time, independently of the
		// frame rate. Real time is credited only between frames that both run
		// the simulation, so time spent configuring, paused or creating the
		// simulation is never owed. Starting or resuming sets the origin here.
		now := time.tick_now()
		frame_seconds := time.duration_seconds(time.tick_diff(previous_tick, now))
		previous_tick = now
		if phase == .Running && previous_phase == .Running {
			unsimulated_seconds += min(frame_seconds, MAX_FRAME_SECONDS)
			for unsimulated_seconds >= step_seconds {
				rds_gpu.sim_integrate_euler(&sim, dt)
				unsimulated_seconds -= step_seconds
				sim_evolved = true
			}
		} else {
			unsimulated_seconds = 0
		}
		previous_phase = phase

		// ImGui lays out the sidebar in window coordinates, which differ from
		// framebuffer pixels on scaled outputs. The simulation takes the rest of
		// the framebuffer, whatever size the compositor gave the window.
		window_width, _ := glfw.GetWindowSize(window)
		sidebar_pixels := i32(math.round(f64(SIDEBAR_WIDTH) * f64(framebuffer_width) / f64(window_width)))
		region_width := framebuffer_width - sidebar_pixels

		gl.ClearColor(0, 0, 0, 1)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		if sim_created && region_width > 0 {
			graphics.grid_renderer_draw(
				&renderer,
				visualization_programs[visualization],
				rds_gpu.sim_current_texture(&sim),
				sim.width_logical,
				sim.height_logical,
				sidebar_pixels,
				0,
				region_width,
				framebuffer_height,
			)
		}

		gui_render()
		glfw.SwapBuffers(window)
	}

	return true
}
