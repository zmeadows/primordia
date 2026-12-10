package program

import "core:fmt"
import "core:math"
import "core:math/rand"
import "core:os"
import "core:time"

import "primordia:graphics"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"
import "primordia:visualization"

import gl "vendor:OpenGL"
import "vendor:glfw"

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

// Input received since the last frame. Key repeats are ignored, and
// presses of one key within a frame act once.
Key_Presses :: struct {
	space, enter, escape, r: bool,
	zoom_in, zoom_out, fit:  bool,
	focus_lost:              bool,
}

key_callback :: proc "c" (window: glfw.WindowHandle, key, scancode, action, mods: i32) {
	if action != glfw.PRESS do return

	presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
	navigation_mods_allowed := mods & (glfw.MOD_CONTROL | glfw.MOD_ALT | glfw.MOD_SUPER) == 0
	switch key {
	case glfw.KEY_SPACE:
		presses.space = true
	case glfw.KEY_ENTER, glfw.KEY_KP_ENTER:
		presses.enter = true
	case glfw.KEY_ESCAPE:
		presses.escape = true
	case glfw.KEY_R:
		presses.r = true
	case glfw.KEY_EQUAL, glfw.KEY_KP_ADD:
		if navigation_mods_allowed do presses.zoom_in = true
	case glfw.KEY_MINUS, glfw.KEY_KP_SUBTRACT:
		if navigation_mods_allowed do presses.zoom_out = true
	case glfw.KEY_PERIOD:
		if navigation_mods_allowed && mods & glfw.MOD_SHIFT == 0 do presses.fit = true
	}
}

focus_callback :: proc "c" (window: glfw.WindowHandle, focused: i32) {
	if focused == 0 {
		presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
		presses.focus_lost = true
	}
}

// Statistics shown in the top bar. The rates cover the latest complete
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

// The width giving the viewport between the sidebars the grid's aspect ratio at
// the height below the top bar, bounded by the primary monitor's work area
// when GLFW reports one. A narrower window letterboxes the grid.
window_width_for_grid :: proc(dims: [2]int, content_height: f64) -> i32 {
	viewport_width := max(1, math.round(content_height * f64(dims[0]) / f64(dims[1])))
	width := min(2 * SIDEBAR_WIDTH + viewport_width, MAX_WINDOW_WIDTH)
	if monitor := glfw.GetPrimaryMonitor(); monitor != nil {
		_, _, work_width, _ := glfw.GetMonitorWorkarea(monitor)
		if work_width > 2 * SIDEBAR_WIDTH do width = min(width, f64(work_width))
	}
	return i32(width)
}

main :: proc() {
	if !run() do os.exit(1)
}

run :: proc() -> bool {
	// The window starts at the width of a square grid. The first preview
	// requests the width of the startup grid if it differs.
	initial_width :: 2 * SIDEBAR_WIDTH + WINDOW_HEIGHT - INITIAL_BAR_HEIGHT
	window := graphics.context_create(visible = true, width = initial_width, height = WINDOW_HEIGHT)
	if window == nil do return false
	defer graphics.context_destroy(window)

	glfw.SwapInterval(1)
	fmt.printfln("OpenGL %s; %s", gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

	visual, visual_ok := visualization.create()
	if !visual_ok do return false
	defer visualization.destroy(&visual)
	visualization_preset := visualization.STARTUP_PRESET
	visualization_settings := visualization.preset_settings(visualization_preset)
	sampling := visualization.Sampling.Automatic
	visualization_sidebar: Visualization_Sidebar

	key_presses: Key_Presses
	glfw.SetWindowUserPointer(window, &key_presses)
	glfw.SetKeyCallback(window, key_callback)
	glfw.SetWindowFocusCallback(window, focus_callback)

	gui, gui_ok := gui_create(window)
	if !gui_ok do return false
	defer gui_destroy(&gui)
	export_dialog := export_dialog_create()

	preset := STARTUP_PRESET
	settings := rds.pattern_preset_settings(preset)
	phase := Phase.Configuring
	previous_phase := phase
	navigation: Viewport_Navigation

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
	// top bar shows the simulated time.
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

		focus_lost := key_presses.focus_lost
		escape := key_presses.escape
		if navigation.gesture != .None && (escape || focus_lost) {
			cancel_viewport_gesture(&navigation)
			key_presses.escape = false
		}

		// Use ImGui's capture state before NewFrame updates it. A widget can
		// become active after the capture flag is computed. Keys are also ignored
		// while a dropdown or the export dialog is open, so that an Escape meant
		// to close it cannot discard the simulation. Without keyboard navigation,
		// ImGui closes dropdowns only by clicking.
		keys := Key_Presses{}
		if !gui_captures_keyboard() && export_dialog.stage == .Closed do keys = key_presses
		key_presses = {}

		// Space starts, pauses and resumes. Enter only starts, and only
		// Escape discards an evolved simulation. The preview exists only if
		// the settings are valid.
		switch phase {
		case .Configuring:
			if (keys.space || keys.enter) && sim_created do phase = .Running
			if keys.r do settings.seed = rand.uint64()
		case .Running:
			if keys.space do phase = .Paused
			if keys.escape do phase = .Configuring
		case .Paused:
			if keys.space do phase = .Running
			if keys.escape do phase = .Configuring
		}

		// A minimized window has nothing to show. Sleep until the next event
		// and pause the simulation rather than spinning.
		framebuffer_width, framebuffer_height := glfw.GetFramebufferSize(window)
		minimized := glfw.GetWindowAttrib(window, glfw.ICONIFIED) != 0
		if minimized || framebuffer_width == 0 || framebuffer_height == 0 {
			cancel_viewport_gesture(&navigation)
			glfw.WaitEvents()
			previous_tick = time.tick_now()
			continue
		}

		// Waiting here for the previous frame's integration, before this frame
		// can change the simulation, also bounds the work left on the GPU after
		// a pause, a return to configuration or a request to close.
		completed_steps := integration_batch_complete(&schedule)

		// Exporting blocks the application once its progress dialog is on
		// screen. The simulation is paused or configuring, so no batch is in
		// flight, and keys pressed meanwhile are discarded.
		if export_dialog.stage == .Exporting && export_dialog.progress_frames >= EXPORT_PROGRESS_FRAMES {
			export_dialog_run(&export_dialog, &visual, &sim)
			key_presses = {}
		}

		gui_begin_frame()
		layout := gui_layout({framebuffer_width, framebuffer_height})
		statistics.simulated_time = f64(sim_steps) * f64(dt)
		displayed_statistics := statistics
		if layout.sidebar_height > 0 {
			gui_simulation_sidebar(&gui, layout, &preset, &settings, &phase, simulation_error)
			// Exporting pauses a running simulation, which then stays paused.
			if gui_export_footer(layout, sim_created) {
				if phase == .Running do phase = .Paused
				export_dialog_open(&export_dialog)
			}
		}

		previous_dims := sim_settings.dims
		grid := [2]f64{f64(settings.dims.x), f64(settings.dims.y)}
		requested_width: i32
		if settings.dims != previous_dims {
			cancel_viewport_gesture(&navigation)
			camera_fit(&navigation.camera, grid)
			if rds.valid_grid_dimensions(settings.dims) &&
			   (!rds.valid_grid_dimensions(previous_dims) ||
					   grid.x / grid.y != f64(previous_dims.x) / f64(previous_dims.y)) {
				requested_width = window_width_for_grid(settings.dims, f64(layout.sidebar_height))
			}
		}

		// Bring the simulation in line with this frame's settings and phase
		// before integrating or drawing it. Replace it when the settings change,
		// coalescing a frame's edits, and regenerate the initial state on
		// returning to configuration. An edit committed by clicking Start thus
		// applies before the simulation runs.
		if settings != sim_settings || (phase == .Configuring && sim_steps > 0) {
			visualization.invalidate(&visual)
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
			steps := integration_batch_submit(&schedule, &sim, dt, frame_seconds)
			sim_steps += steps
			if steps > 0 do visualization.invalidate(&visual)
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

		viewport: Simulation_Viewport
		if sim_created {
			viewport = simulation_viewport(layout, settings.dims)
		}
		accept_navigation :=
			!escape && !focus_lost && export_dialog.stage == .Closed && glfw.GetWindowAttrib(window, glfw.FOCUSED) != 0
		gui_navigate_viewport(&navigation, viewport, grid, accept_navigation, keys)
		gui_top_bar(&navigation.camera, grid, viewport.size.x > 0, displayed_statistics, gui.bold_font)

		visualization_error := visualization.update(
			&visual,
			&sim,
			sim_settings.fk,
			viewport.framebuffer.size,
			camera_region(navigation.camera, grid),
			visualization_settings.field,
			sampling,
		)
		gl.ClearColor(0.114, 0.125, 0.129, 1)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		visualization.draw(&visual, viewport.framebuffer, visualization_settings.artistic, pixel_scale = 1)

		sample_factor := visual.sample_factor if visual.field_valid else 0
		if layout.sidebar_height > 0 {
			gui_visualization_sidebar(
				&visualization_sidebar,
				layout,
				&visualization_preset,
				&visualization_settings,
				&sampling,
				sim_settings.fk,
				visualization_error,
				sample_factor,
			)
		}

		if export_dialog.stage != .Closed {
			provenance := Simulation_Provenance {
				preset          = preset,
				preset_modified = sim_settings != rds.pattern_preset_settings(preset),
				settings        = sim_settings,
				steps           = sim_steps,
				simulated_time  = f64(sim_steps) * f64(dt),
			}
			gui_export_dialog(
				&export_dialog,
				&visual,
				sim_created,
				provenance,
				camera_region(navigation.camera, grid),
				viewport.framebuffer.size,
				visualization_settings,
				gui.bold_font,
			)
		}

		gui_render()
		glfw.SwapBuffers(window)
		// Keep this frame's GUI and GL geometry on the same window size.
		if requested_width > 0 {
			width, height := glfw.GetWindowSize(window)
			if width != requested_width do glfw.SetWindowSize(window, requested_width, height)
		}
	}

	return true
}
