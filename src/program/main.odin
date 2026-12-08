package program

import "core:fmt"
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

// Key presses received since the last frame, in the order the frame applies
// them: reset, then pause toggle, then visualization steps. A reset discards
// earlier toggles so that a later Space still resumes. Key repeats are ignored.
Key_Presses :: struct {
	reset:              bool,
	toggle_pause:       bool,
	visualization_step: int, // +1 per Tab, -1 per Shift+Tab
}

key_callback :: proc "c" (window: glfw.WindowHandle, key, scancode, action, mods: i32) {
	if action != glfw.PRESS do return

	presses := (^Key_Presses)(glfw.GetWindowUserPointer(window))
	switch key {
	case glfw.KEY_SPACE:
		presses.toggle_pause = !presses.toggle_pause
	case glfw.KEY_ESCAPE:
		presses.reset = true
		presses.toggle_pause = false
	case glfw.KEY_TAB:
		presses.visualization_step += -1 if mods & glfw.MOD_SHIFT != 0 else 1
	}
}

main :: proc() {
	if !run() do os.exit(1)
}

run :: proc() -> bool {
	// TODO[@zmeadows][P1]: add more interesting configurations...
	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0.0545, k = 0.0620},
		init = rds.make_square_apply_fn(1 / 2.),
		dims = .Square_256,
		seed = 42,
	}
	window_size, valid := cmn.suggested_window_resolution(settings.dims)
	if !valid {
		fmt.eprintln("Invalid simulation grid dimensions")
		return false
	}

	window := graphics.context_create(visible = true, width = window_size[0], height = window_size[1])
	if window == nil do return false
	defer graphics.context_destroy(window)

	// Presenting at the display rate also limits how far submitted
	// integration steps can run ahead of the GPU.
	glfw.SwapInterval(1)
	fmt.printfln("OpenGL %s; %s", gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

	sim, sim_created := rds_gpu.sim_create(settings)
	if !sim_created {
		fmt.eprintln("Could not create the GPU simulation")
		return false
	}
	defer rds_gpu.sim_destroy(&sim)

	// Forward Euler with the nine-point stencil is stable for diffusion alone
	// up to dt = 1.25 / D, where D is the larger diffusion coefficient. The
	// reaction rates, up to about 1 for concentrations in [0, 1], narrow this
	// when D is small: dt = 1 diverged at D = 1 with zero feed and kill rates.
	// This keeps the linearized step stable for reaction rates up to 2 + 0.4 D,
	// tends to 80% of the diffusion bound as D grows, and needs no floor without
	// diffusion. It was tested on the presets and guarantees neither nonlinear
	// stability nor accuracy. A reset keeps the settings and so the timestep.
	dt := 1 / (1 + max(sim.D_A, sim.D_B))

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

	paused := false
	step_seconds := f64(dt) / SIMULATED_TIME_PER_SECOND
	unsimulated_seconds := 0.0
	previous_tick := time.tick_now()

	for !glfw.WindowShouldClose(window) {
		glfw.PollEvents()

		// Use ImGui's capture state before NewFrame updates it. A widget can
		// become active after the capture flag is computed.
		if imgui.GetIO().WantCaptureKeyboard || imgui.IsAnyItemActive() do key_presses = {}

		// Recreating the simulation reproduces its deterministic initial conditions.
		if key_presses.reset {
			rds_gpu.sim_destroy(&sim)
			sim, sim_created = rds_gpu.sim_create(settings)
			if !sim_created {
				fmt.eprintln("Could not recreate the GPU simulation")
				return false
			}
			paused = true
			unsimulated_seconds = 0
		}
		if key_presses.toggle_pause do paused = !paused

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

		// Take fixed steps to keep pace with real time, independently of the frame
		// rate. Time spent paused is discarded rather than caught up on resume.
		now := time.tick_now()
		if paused {
			unsimulated_seconds = 0
		} else {
			unsimulated_seconds += min(time.duration_seconds(time.tick_diff(previous_tick, now)), MAX_FRAME_SECONDS)
		}
		previous_tick = now
		for unsimulated_seconds >= step_seconds {
			rds_gpu.sim_integrate_euler(&sim, dt)
			unsimulated_seconds -= step_seconds
		}

		gl.ClearColor(0, 0, 0, 1)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		graphics.grid_renderer_draw(
			&renderer,
			visualization_programs[visualization],
			rds_gpu.sim_current_texture(&sim),
			sim.width_logical,
			sim.height_logical,
			framebuffer_width,
			framebuffer_height,
		)

		gui_render()
		glfw.SwapBuffers(window)
	}

	return true
}
