package program

import "core:fmt"
import "core:math"
import "core:math/rand"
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
GRUVBOX_CONTOURS_SOURCE :: #load("shaders/gruvbox_contours.frag", string)
GRUVBOX_SPECTRUM_SOURCE :: #load("shaders/gruvbox_spectrum.frag", string)

// Tab and Shift+Tab cycle through the visualizations in declaration order.
Visualization :: enum {
	Grayscale,
	Ink_Contours,
	Gruvbox_Contours,
	Gruvbox_Spectrum,
}
VISUALIZATION_SOURCES :: [Visualization]string {
	.Grayscale        = GRAYSCALE_SOURCE,
	.Ink_Contours     = INK_CONTOURS_SOURCE,
	.Gruvbox_Contours = GRUVBOX_CONTOURS_SOURCE,
	.Gruvbox_Spectrum = GRUVBOX_SPECTRUM_SOURCE,
}
DEFAULT_VISUALIZATION :: Visualization.Gruvbox_Spectrum

// Simulated time advances by 900 units per second of real time, the pace of
// the earlier CPU application at 30 steps of 0.5 per 60 Hz frame, when the
// integration schedule allows. Smaller timesteps take proportionally more steps.
SIMULATED_TIME_PER_SECOND :: 900.0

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

// Key presses received since the last frame. Key repeats are ignored, and
// presses of one key within a frame act once.
Key_Presses :: struct {
	space, enter, escape, r: bool,
	visualization_step:      int, // +1 per Tab, -1 per Shift+Tab
}

key_callback :: proc "c" (window: glfw.WindowHandle, key, scancode, action, mods: i32) {
	if action != glfw.PRESS do return

	presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
	switch key {
	case glfw.KEY_SPACE:
		presses.space = true
	case glfw.KEY_ENTER, glfw.KEY_KP_ENTER:
		presses.enter = true
	case glfw.KEY_ESCAPE:
		presses.escape = true
	case glfw.KEY_R:
		presses.r = true
	case glfw.KEY_TAB:
		presses.visualization_step += -1 if mods & glfw.MOD_SHIFT != 0 else 1
	}
}

// Statistics shown in the sidebar. The rates cover the latest complete
// measurement interval, and are measured only when the simulation ran
// throughout it.
Runtime_Statistics :: struct {
	simulated_time:            f64,
	frames_per_second:         f64,
	rates_measured:            bool,
	mcups:                     f64,
	simulated_time_per_second: f64,
}

STATISTICS_INTERVAL_SECONDS :: 0.5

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

	gui, gui_ok := gui_create(window)
	if !gui_ok do return false
	defer gui_destroy(&gui)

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
	simulation_error: cstring

	// Steps submitted to the simulation since its creation. Each frame waits
	// for the previous frame's steps, so all of them have completed when the
	// sidebar shows the simulated time.
	dt: f32
	sim_steps := 0
	schedule := integration_schedule_create() or_return
	defer integration_schedule_destroy(&schedule)
	previous_tick := time.tick_now()

	// The numerical rates count the steps whose completion a frame observed,
	// at most one frame after it occurred, and the real time between frames.
	statistics: Runtime_Statistics
	interval_start := previous_tick
	interval_frames := 0
	interval_completed_steps := 0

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

		// Space starts, pauses and resumes. Enter only starts, and only
		// Escape discards an evolved simulation. The preview exists only if
		// the settings are valid.
		switch phase {
		case .Configuring:
			if (key_presses.space || key_presses.enter) && sim_created do phase = .Running
			if key_presses.r do settings.seed = rand.uint64()
		case .Running:
			if key_presses.space do phase = .Paused
			if key_presses.escape do phase = .Configuring
		case .Paused:
			if key_presses.space do phase = .Running
			if key_presses.escape do phase = .Configuring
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

		// Waiting here for the previous frame's integration, before this frame
		// can change the simulation, also bounds the work left on the GPU after
		// a pause, a return to configuration or a request to close.
		completed_steps := integration_batch_complete(&schedule)

		gui_begin_frame()
		statistics.simulated_time = f64(sim_steps) * f64(dt)
		gui_sidebar(&gui, &preset, &settings, &visualization, &phase, simulation_error, statistics)

		// Bring the simulation in line with this frame's settings and phase
		// before integrating or drawing it. Replace it when the settings change,
		// coalescing a frame's edits, and regenerate the initial state on
		// returning to configuration. An edit committed by clicking Start thus
		// applies before the simulation runs.
		if settings != sim_settings || (phase == .Configuring && sim_steps > 0) {
			rds_gpu.sim_destroy(&sim)
			sim, sim_created = rds_gpu.sim_create(settings)
			sim_settings = settings
			sim_steps = 0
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
				schedule.step_seconds = 0 // A new grid has a new cost.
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
		// Clicking Start can commit an invalid edit in the same frame.
		if !sim_created do phase = .Configuring

		// Real time is credited only between frames that both run the
		// simulation, so time spent configuring, paused or creating the
		// simulation is never owed. Starting or resuming sets the origin here.
		now := time.tick_now()
		frame_seconds := time.duration_seconds(time.tick_diff(previous_tick, now))
		previous_tick = now
		started := phase == .Running && previous_phase != .Running
		if phase == .Running && !started {
			sim_steps += integration_batch_submit(&schedule, &sim, dt, frame_seconds)
		} else {
			schedule.owed_steps = 0
		}
		previous_phase = phase

		// A frame ends an interval at the time it measured above. Starting or
		// resuming begins a new interval, so that intervals ending while
		// running were spent running.
		interval_frames += 1
		if phase == .Running do interval_completed_steps += completed_steps
		if phase != .Running do statistics.rates_measured = false
		if started {
			interval_start = now
			interval_frames = 0
			interval_completed_steps = 0
		}
		if interval_seconds := time.duration_seconds(time.tick_diff(interval_start, now));
		   interval_seconds >= STATISTICS_INTERVAL_SECONDS {
			statistics.frames_per_second = f64(interval_frames) / interval_seconds
			if phase == .Running {
				statistics.rates_measured = true
				statistics.mcups = f64(interval_completed_steps) * f64(sim.N_logical) / interval_seconds / 1e6
				statistics.simulated_time_per_second = f64(interval_completed_steps) * f64(dt) / interval_seconds
			}
			interval_start = now
			interval_frames = 0
			interval_completed_steps = 0
		}

		// ImGui lays out the sidebar in window coordinates, which differ from
		// framebuffer pixels on scaled outputs. The simulation takes the rest of
		// the framebuffer, whatever size the compositor gave the window.
		window_width, _ := glfw.GetWindowSize(window)
		sidebar_pixels := i32(math.round(f64(SIDEBAR_WIDTH) * f64(framebuffer_width) / f64(window_width)))
		region_width := framebuffer_width - sidebar_pixels

		gl.ClearColor(0.114, 0.125, 0.129, 1)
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
