package program

@(require) import cmn "primordia:common"
import "primordia:rds"

import rl "vendor:raylib"

import "core:fmt"
import "core:time"

// TODO[@zmeadows][P0]: fix issue where just_runner launches a task after vim restart
// TODO[@zmeadows][P0]: create separate test_flags in justfile, same as release but include bounds checks and asserts
// TODO[@zmeadows][P0]: flush out five total core rds tests
// TODO[@zmeadows][P0]: fully self-contained reference integration proc for testing (sim as input, converts to f64)
// TODO[@zmeadows][P0]: begin benchmark/performance history (recorded numbers + git tags)

// TODO[@zmeadows][P1]: keyboard shortcuts: clear, reset, pause, resume, screenshot

// TODO[@zmeadows][P2]: separate render vs sim threads


main :: proc() {
	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	WIN_DIMS := cmn.suggested_window_resolution(settings.dims)

	SCREEN_RECT := rl.Rectangle {
		width  = f32(WIN_DIMS[0]),
		height = f32(WIN_DIMS[1]),
		x      = 0,
		y      = 0,
	}

	SIM_RECT := rl.Rectangle {
		width  = f32(sim.width),
		height = f32(sim.height),
		x      = 0,
		y      = 0,
	}

	rl.SetTraceLogLevel(.ERROR)
	//rl.SetConfigFlags({.VSYNC_HINT})
	rl.SetTargetFPS(0)

	rl.InitWindow(WIN_DIMS[0], WIN_DIMS[1], "primordia")
	defer rl.CloseWindow()

	texture := cmn.texture_create(i32(sim.width), i32(sim.height), .UNCOMPRESSED_R32)
	defer rl.UnloadTexture(texture)

	time_prev: time.Tick = time.tick_now()
	time_start := time_prev
	mcup: f64 = 0.

	for !rl.WindowShouldClose() {
		time_now := time.tick_now()
		frame_time := time.duration_seconds(time.tick_diff(time_prev, time_now))
		time_prev = time_now

		ncells := rds.sim_update(&sim, f32(frame_time))
		mcup += 1e-6 * f64(ncells)

		rl.UpdateTexture(texture, rds.sim_pixels(&sim))

		rl.BeginDrawing()
		rl.DrawTexturePro(texture, SIM_RECT, SCREEN_RECT, 0, 0, rl.WHITE)
		rl.DrawFPS(10, 10)
		rl.EndDrawing()
	}

	time_elapsed_sec: f64 = time.duration_seconds(time.tick_since(time_start))
	MCUPS := mcup / time_elapsed_sec
	fmt.printf("MCUPS: %.2f\n", MCUPS)
}
