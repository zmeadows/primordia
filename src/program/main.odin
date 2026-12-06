package program

@(require) import cmn "primordia:common"
import "primordia:rds"

import rl "vendor:raylib"

import "core:fmt"
import "core:time"

// TODO[@zmeadows][P1]: keyboard shortcuts: clear, reset, pause, resume, screenshot
// TODO[@zmeadows][P2]: separate render vs sim threads

main :: proc() {
	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	Abuf := rds.alloc_f32_array(sim.N_logical)
	Bbuf := rds.alloc_f32_array(sim.N_logical)

	WIN_DIMS := cmn.suggested_window_resolution(settings.dims)

	SCREEN_RECT := rl.Rectangle {
		width  = f32(WIN_DIMS[0]),
		height = f32(WIN_DIMS[1]),
		x      = 0,
		y      = 0,
	}

	SIM_RECT := rl.Rectangle {
		width  = f32(sim.width_logical),
		height = f32(sim.height_logical),
		x      = 0,
		y      = 0,
	}

	rl.SetTraceLogLevel(.ERROR)
	rl.SetConfigFlags({.VSYNC_HINT})

	FPS: int = 60
	FRAME_BUDGET := time.Duration(1. / f64(FPS) * 0.75 * f64(time.Second))
	rl.SetTargetFPS(i32(FPS))

	rl.InitWindow(WIN_DIMS[0], WIN_DIMS[1], "primordia")
	defer rl.CloseWindow()

	texture_A := cmn.texture_create(i32(sim.width_logical), i32(sim.height_logical), .UNCOMPRESSED_R32)
	defer rl.UnloadTexture(texture_A)

	texture_B := cmn.texture_create(i32(sim.width_logical), i32(sim.height_logical), .UNCOMPRESSED_R32)
	defer rl.UnloadTexture(texture_B)

	TEXTURES := [2]rl.Texture2D{texture_A, texture_B}

	for texture in TEXTURES {
		rl.SetTextureFilter(texture, .BILINEAR)
		rl.SetTextureWrap(texture, .REPEAT)
	}

	shader_source :: #load("shaders/ink_contours.frag", cstring)

	shader := rl.LoadShaderFromMemory(nil, shader_source)
	defer rl.UnloadShader(shader)

	texture_B_loc := rl.GetShaderLocation(shader, "texture1")

	time_prev: time.Tick = time.tick_now()
	time_start := time_prev
	mcup: f64 = 0.
	nframes := 0

	for !rl.WindowShouldClose() {
		time_now := time.tick_now()
		time_prev = time_now

		nsteps := rds.sim_update_budgeted(&sim, FRAME_BUDGET)
		if nframes % 100 == 0 {
			fmt.println(nsteps)
		}
		mcup += 1e-6 * f64(nsteps * sim.N_logical)

		rds.sim_retrieve_pixels(&sim, Abuf, Bbuf)

		rl.UpdateTexture(texture_A, raw_data(Abuf))
		rl.UpdateTexture(texture_B, raw_data(Bbuf))

		rl.BeginDrawing()

		rl.BeginShaderMode(shader)

		rl.SetShaderValueTexture(shader, texture_B_loc, texture_B)
		rl.DrawTexturePro(texture_A, SIM_RECT, SCREEN_RECT, 0, 0, rl.WHITE)

		rl.EndShaderMode()

		rl.DrawFPS(10, 10)
		rl.EndDrawing()
		nframes += 1
	}

	time_elapsed_sec: f64 = time.duration_seconds(time.tick_since(time_start))
	MCUPS := mcup / time_elapsed_sec
	fmt.printf("MCUPS: %.2f\n", MCUPS)
}
