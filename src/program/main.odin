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

GRID_VERTEX_SOURCE :: #load("shaders/grid.vert", string)
GRAYSCALE_SOURCE :: #load("shaders/grayscale.frag", string)
INK_CONTOURS_SOURCE :: #load("shaders/ink_contours.frag", string)

// The active visualization: GRAYSCALE_SOURCE or INK_CONTOURS_SOURCE.
VISUALIZATION_SOURCE :: INK_CONTOURS_SOURCE

// Simulated time advances by STEPS_PER_SECOND * DT = 900 units per second of
// real time, the pace of the earlier CPU application at 30 steps per 60 Hz frame.
DT :: f32(rds.MAX_DT)
STEPS_PER_SECOND :: 1800.0

// The most real time credited to the simulation in one frame. Time lost to
// longer stalls is skipped rather than caught up with a burst of steps. On
// Wayland, a hidden window is not reported as minimized; SwapBuffers blocks
// until it is shown again, which ends in such a stall.
MAX_FRAME_SECONDS :: 0.1

main :: proc() {
	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	window_size := cmn.suggested_window_resolution(settings.dims)

	window := graphics.context_create(visible = true, width = window_size[0], height = window_size[1])
	if window == nil do os.exit(1)
	defer graphics.context_destroy(window)

	// Presenting at the display rate also limits how far submitted
	// integration steps can run ahead of the GPU.
	glfw.SwapInterval(1)
	fmt.printfln("OpenGL %s; %s", gl.GetString(gl.VERSION), gl.GetString(gl.RENDERER))

	sim, sim_created := rds_gpu.sim_create(settings)
	if !sim_created {
		fmt.eprintln("Could not create the GPU simulation")
		os.exit(1)
	}
	defer rds_gpu.sim_destroy(&sim)

	renderer, renderer_created := graphics.grid_renderer_create(GRID_VERTEX_SOURCE, VISUALIZATION_SOURCE)
	if !renderer_created do os.exit(1)
	defer graphics.grid_renderer_destroy(&renderer)

	step_seconds := 1 / STEPS_PER_SECOND
	unsimulated_seconds := 0.0
	previous_tick := time.tick_now()

	for !glfw.WindowShouldClose(window) {
		glfw.PollEvents()

		// A minimized window has nothing to show. Sleep until the next event
		// and pause the simulation rather than spinning.
		framebuffer_width, framebuffer_height := glfw.GetFramebufferSize(window)
		minimized := glfw.GetWindowAttrib(window, glfw.ICONIFIED) != 0
		if minimized || framebuffer_width == 0 || framebuffer_height == 0 {
			glfw.WaitEvents()
			previous_tick = time.tick_now()
			continue
		}

		// Take fixed steps to keep pace with real time, independently of the frame rate.
		now := time.tick_now()
		unsimulated_seconds += min(time.duration_seconds(time.tick_diff(previous_tick, now)), MAX_FRAME_SECONDS)
		previous_tick = now
		for unsimulated_seconds >= step_seconds {
			rds_gpu.sim_integrate(&sim, DT)
			unsimulated_seconds -= step_seconds
		}

		gl.ClearColor(0, 0, 0, 1)
		gl.Clear(gl.COLOR_BUFFER_BIT)
		graphics.grid_renderer_draw(
			&renderer,
			rds_gpu.sim_current_texture(&sim),
			sim.width_logical,
			sim.height_logical,
			framebuffer_width,
			framebuffer_height,
		)

		glfw.SwapBuffers(window)
	}
}
