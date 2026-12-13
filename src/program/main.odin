package program

import "core:fmt"
import "core:math/rand"
import "core:os"
import "core:time"

import "primordia:graphics"
import "primordia:rds"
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

Restart :: enum {
	None,
	Same_Seed,
	New_Seed,
}

// Input received since the last frame. Shortcuts ignore repeats; dropdown
// cycling uses the native arrow repeats. A key acts at most once per frame.
Key_Presses :: struct {
	space, escape, backspace, export_image, fullscreen: bool,
	zoom_in, zoom_out, fit:                             bool,
	restart:                                            Restart,
	focus_lost:                                         bool,
	dropdown:                                           Dropdown_Input,
}

key_callback :: proc "c" (window: glfw.WindowHandle, key, scancode, action, modifiers: i32) {
	if action != glfw.PRESS && action != glfw.REPEAT do return

	presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
	if key == glfw.KEY_UP || key == glfw.KEY_DOWN {
		arrow := &presses.dropdown.up if key == glfw.KEY_UP else &presses.dropdown.down
		dropdown_arrow_event(arrow, action, modifiers)
		return
	}
	if action != glfw.PRESS do return

	mods := modifiers & (glfw.MOD_SHIFT | glfw.MOD_CONTROL | glfw.MOD_ALT | glfw.MOD_SUPER)
	switch key {
	case glfw.KEY_SPACE:
		if mods == 0 do presses.space = true
	case glfw.KEY_ESCAPE:
		if mods == 0 do presses.escape = true
	case glfw.KEY_BACKSPACE:
		if mods == 0 do presses.backspace = true
	case glfw.KEY_R:
		if mods == glfw.MOD_SHIFT do presses.restart = .New_Seed
		if mods == 0 && presses.restart == .None do presses.restart = .Same_Seed
	case glfw.KEY_S:
		if mods == glfw.MOD_CONTROL do presses.export_image = true
	case glfw.KEY_F11:
		if mods == 0 do presses.fullscreen = true
	case glfw.KEY_EQUAL, glfw.KEY_KP_ADD:
		if mods == 0 || mods == glfw.MOD_SHIFT do presses.zoom_in = true
	case glfw.KEY_MINUS, glfw.KEY_KP_SUBTRACT:
		if mods == 0 || mods == glfw.MOD_SHIFT do presses.zoom_out = true
	case glfw.KEY_PERIOD:
		if mods == 0 do presses.fit = true
	}
}

mouse_button_callback :: proc "c" (window: glfw.WindowHandle, button, action, mods: i32) {
	if action == glfw.PRESS {
		presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
		presses.dropdown.clicked = true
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

main :: proc() {
	if !run() do os.exit(1)
}

run :: proc() -> bool {
	preset := STARTUP_PRESET
	settings := rds.pattern_preset_settings(preset)
	// Work-area information is available once GLFW is initialized. Set the
	// constrained size before mapping the fixed-size window.
	window := graphics.context_create(height = WINDOW_HEIGHT)
	if window == nil do return false
	defer graphics.context_destroy(window)
	initial_width := window_width_for_grid(settings.dims, WINDOW_HEIGHT - INITIAL_BAR_HEIGHT)
	glfw.SetWindowSize(window, initial_width, WINDOW_HEIGHT)
	glfw.ShowWindow(window)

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
	glfw.SetMouseButtonCallback(window, mouse_button_callback)
	glfw.SetWindowFocusCallback(window, focus_callback)

	gui, gui_ok := gui_create(window)
	if !gui_ok do return false
	defer gui_destroy(&gui)
	export_dialog := export_dialog_create()

	phase := Phase.Configuring
	previous_phase := phase
	navigation: Viewport_Navigation
	windowed: Windowed_Geometry
	previous_geometry: [4]i32

	// Retain the attempted settings even on failure, so we only retry on
	// edit or restart. The zero settings force creation on the first frame.
	sim: Simulation_Instance
	defer simulation_destroy(&sim)
	video := video_dialog_create()
	defer video_dialog_shutdown(&video, &sim)
	uncapped := false
	sim_created := false
	simulation_error: cstring
	previous_tick := time.tick_now()

	// FPS measures application frames. The numerical rates measure only
	// completed work within an uninterrupted run of the current simulation.
	statistics: Runtime_Statistics
	fps_interval_start := previous_tick
	interval_frames := 0
	rate_interval_start := previous_tick
	interval_completed_steps := 0

	for !glfw.WindowShouldClose(window) {
		free_all(context.temp_allocator)
		glfw.PollEvents()
		if glfw.WindowShouldClose(window) do break
		export_open := export_dialog.stage != .Closed || video.job.stage != .Closed

		window_width, window_height := glfw.GetWindowSize(window)
		framebuffer_width, framebuffer_height := glfw.GetFramebufferSize(window)
		focus_lost := key_presses.focus_lost
		window_focused := !focus_lost && glfw.GetWindowAttrib(window, glfw.FOCUSED) != 0
		escape := key_presses.escape
		if dropdown_cancel_before_frame(escape, focus_lost) do key_presses.escape = false
		if navigation.gesture != .None && (escape || focus_lost) {
			cancel_viewport_gesture(&navigation)
			key_presses.escape = false
		}
		geometry := [4]i32{window_width, window_height, framebuffer_width, framebuffer_height}
		if geometry != previous_geometry {
			// Keep any pan already applied and release the drag's old geometry.
			navigation.gesture = .None
			previous_geometry = geometry
		}

		// Honor the GUI state in which events arrived. Give a simultaneous
		// mouse press priority, including one ImGui delivers in a later frame.
		keys := Key_Presses{}
		dropdown_input := key_presses.dropdown
		if window_focused && !dropdown_input.clicked && !gui_captures_keyboard() && !export_open {
			keys = key_presses
		}
		key_presses = {}
		if (dropdown_input.up != .None || dropdown_input.down != .None) &&
		   glfw.GetKey(window, glfw.KEY_UP) == glfw.PRESS &&
		   glfw.GetKey(window, glfw.KEY_DOWN) == glfw.PRESS {
			dropdown_input.up, dropdown_input.down = .None, .None
		}

		// Suspend interactive playback without a drawable surface. Offline
		// work still has its own simulation, clock and offscreen target.
		minimized := glfw.GetWindowAttrib(window, glfw.ICONIFIED) != 0
		if minimized || framebuffer_width == 0 || framebuffer_height == 0 {
			dropdown_clear_focus()
			cancel_viewport_gesture(&navigation)
			if video_active(&video.job) || video.check.encoder.pid != 0 {
				video_dialog_update(&video, &sim)
				if !video_active(&video.job) do glfw.WaitEventsTimeout(0.015)
			} else {
				glfw.WaitEvents()
			}
			previous_tick = time.tick_now()
			continue
		}

		// Waiting here for the previous frame's integration, before this frame
		// can change the simulation, also bounds the work left on the GPU after
		// a pause, a return to configuration or a request to close.
		completed_steps, completion_error := integration_batch_complete(&sim)
		if completion_error != nil {
			sim_created, phase, simulation_error = false, .Configuring, completion_error
			visualization.invalidate(&visual)
		}

		// PNG export blocks the application once its progress dialog is on
		// screen. The simulation is paused or configuring, so no batch is in
		// flight, and keys pressed meanwhile are discarded.
		if export_dialog.stage == .Exporting && export_dialog.progress_frames >= EXPORT_PROGRESS_FRAMES {
			export_dialog_run(&export_dialog, &visual, &sim.gpu)
			key_presses = {}
		}

		gui_begin_frame()
		dropdown_begin_frame(dropdown_input, window_focused)
		layout := gui_layout({framebuffer_width, framebuffer_height})
		phase_before_gui := phase
		restart := Restart.None
		if layout.footer_y > 0 {
			gui_simulation_sidebar(&gui, layout, &preset, &settings, &phase, &restart, simulation_error)
		}
		open_image, open_video := gui_export_footer(layout, sim_created)
		if gui_captures_keyboard() do keys = {}

		// An explicit GUI action wins. For simultaneous shortcuts, returning
		// to configuration, restarting, and playback take priority over export.
		if phase == phase_before_gui && restart == .None && !open_image && !open_video && navigation.gesture == .None {
			if keys.backspace {
				phase = .Configuring
			} else if keys.restart != .None {
				restart = keys.restart
			} else if keys.space && sim_created {
				phase = .Paused if phase == .Running else .Running
			} else {
				open_image = keys.export_image
			}
		}
		if restart == .New_Seed do settings.seed = rand.uint64()

		fullscreen := glfw.GetWindowMonitor(window) != nil
		previous_dims := sim.settings.dims
		grid := [2]f64{f64(settings.dims.x), f64(settings.dims.y)}
		requested_width: i32
		if settings.dims != previous_dims {
			cancel_viewport_gesture(&navigation)
			camera_fit(&navigation.camera, grid)
			if rds.valid_grid_dimensions(settings.dims) &&
			   (!rds.valid_grid_dimensions(previous_dims) ||
					   grid.x / grid.y != f64(previous_dims.x) / f64(previous_dims.y)) {
				height := f32(windowed.size.y) if fullscreen else layout.sidebar_height
				content_height := max(0, height - layout.bar_height)
				requested_width = window_width_for_grid(settings.dims, f64(content_height))
			}
		}

		// Bring the simulation in line with this frame's settings and phase
		// before integrating or drawing it. Replace it when the settings change,
		// coalescing a frame's edits, and regenerate the initial state on
		// returning to configuration. An edit committed by clicking Start thus
		// applies before the simulation runs.
		recreated :=
			restart != .None || settings != sim.settings || (sim_created && phase == .Configuring && sim.steps > 0)
		if recreated {
			visualization.invalidate(&visual)
			simulation_destroy(&sim)
			sim, sim_created = simulation_create(settings)
			simulation_error = nil
			if !sim_created {
				sim.settings = settings
				simulation_error = explain_simulation_failure(settings)
			}
		}
		// Clicking Start can commit an invalid edit in the same frame.
		if !sim_created do phase = .Configuring
		// Open on the state selected by this frame's edits. Exporting pauses
		// a running simulation, which then stays paused.
		if (open_image || open_video) && sim_created && !export_open {
			if phase == .Running do phase = .Paused
			export_open = true
			if open_video {
				video_dialog_open(&video, simulated_time(&sim))
			} else {
				export_dialog_open(&export_dialog)
			}
			keys.fullscreen = false
		}

		// All submitted steps shown here have completed. The next batch may
		// still be in flight when the top bar is drawn.
		statistics.simulated_time = simulated_time(&sim)
		// Real time is credited only between frames that both run the
		// simulation, so time spent configuring, paused or creating the
		// simulation is never owed. Start, resume and restart set the origin here.
		now := time.tick_now()
		frame_seconds := time.duration_seconds(time.tick_diff(previous_tick, now))
		previous_tick = now
		started := phase == .Running && (previous_phase != .Running || recreated)
		if phase == .Running && !started {
			submitted, problem := advance_interactive(&sim, frame_seconds)
			if problem != nil {
				sim_created, phase, simulation_error = false, .Configuring, problem
			}
			if submitted > 0 || problem != nil do visualization.invalidate(&visual)
		} else {
			sim.schedule.owed_steps = 0
		}
		previous_phase = phase

		interval_frames += 1
		if seconds := time.duration_seconds(time.tick_diff(fps_interval_start, now));
		   seconds >= STATISTICS_INTERVAL_SECONDS {
			statistics.frames_per_second = f64(interval_frames) / seconds
			fps_interval_start = now
			interval_frames = 0
		}
		if phase != .Running || started {
			statistics.rates_measured = false
			rate_interval_start = now
			interval_completed_steps = 0
		} else {
			interval_completed_steps += completed_steps
			if seconds := time.duration_seconds(time.tick_diff(rate_interval_start, now));
			   seconds >= STATISTICS_INTERVAL_SECONDS {
				statistics.rates_measured = true
				statistics.mcups = f64(interval_completed_steps) * f64(sim.gpu.N_logical) / seconds / 1e6
				statistics.simulated_time_per_second = f64(interval_completed_steps) * f64(sim.dt) / seconds
				rate_interval_start = now
				interval_completed_steps = 0
			}
		}

		viewport: Simulation_Viewport
		if sim_created {
			viewport = simulation_viewport(layout, settings.dims)
		}
		accept_navigation := !escape && window_focused && !export_open
		gui_navigate_viewport(&navigation, viewport, grid, accept_navigation, keys)
		gui_top_bar(layout, &navigation.camera, grid, statistics, gui.bold_font)

		visualization_error := visualization.update(
			&visual,
			&sim.gpu,
			sim.settings.fk,
			viewport.framebuffer.size,
			camera_region(navigation.camera, grid),
			visualization_settings.field,
			sampling,
		)
		gl.impl_ClearColor(0.114, 0.125, 0.129, 1)
		gl.impl_Clear(gl.COLOR_BUFFER_BIT)
		if visual.field_valid {
			if !visualization.draw(&visual, viewport.framebuffer, visualization_settings.artistic, pixel_scale = 1) {
				visualization_error = "Could not draw the visualization."
			}
		} else if !graphics.gl_succeeded("clearing the viewport") {
			visualization_error = "Could not clear the viewport."
		}

		sample_factor := visual.sample_factor if visual.field_valid else 0
		if layout.sidebar_height > 0 {
			gui_visualization_sidebar(
				&visualization_sidebar,
				layout,
				&visualization_preset,
				&visualization_settings,
				&sampling,
				sim.settings.fk,
				visualization_error,
				sample_factor,
				gui.bold_font,
			)
		}

		if export_dialog.stage != .Closed {
			provenance := Simulation_Provenance {
				preset          = preset,
				preset_modified = sim.settings != rds.pattern_preset_settings(preset),
				settings        = sim.settings,
				steps           = sim.steps,
				simulated_time  = simulated_time(&sim),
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
		} else if video.job.stage != .Closed {
			gui_video_dialog(
				&video,
				&sim,
				&visual,
				camera_region(navigation.camera, grid),
				viewport.framebuffer.size,
				visualization_settings,
				gui.bold_font,
			)
		}

		gui_render()
		dropdown_end_frame(escape)
		// On Wayland even a hidden window can block in a synchronized swap.
		// Pace export presentations by the work budget, independent of vsync.
		if active := video_active(&video.job); active != uncapped {
			uncapped = active
			glfw.SwapInterval(0 if uncapped else 1)
		}
		glfw.SwapBuffers(window)
		video_dialog_update(&video, &sim)
		// Keep this frame's GUI and GL geometry on the same window size.
		if fullscreen {
			if requested_width > 0 {
				windowed.grid_width = requested_width if requested_width != windowed.size.x else 0
			}
		} else {
			// Sway can configure the pre-fullscreen size after GLFW requests
			// the updated size on exit. Apply the grid's width once in response.
			if requested_width == 0 &&
			   windowed.grid_width > 0 &&
			   window_width == windowed.size.x &&
			   window_height == windowed.size.y {
				requested_width = windowed.grid_width
			}
			if requested_width > 0 {
				windowed.grid_width = 0
				if window_width != requested_width do glfw.SetWindowSize(window, requested_width, window_height)
			}
		}
		if keys.fullscreen && toggle_fullscreen(window, &windowed) {
			navigation.gesture = .None
		}
	}

	return true
}
