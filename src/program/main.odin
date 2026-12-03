package program

@(require) import cmn "primordia:common"
import "primordia:rds"

import rl "vendor:raylib"

import "core:fmt"
import "core:time"

// TODO[@zmeadows][P0]: add rds test
// TODO[@zmeadows][P0]: push to github

// TODO[@zmeadows][P1]: keyboard shortcuts: clear, reset, pause, resume, screenshot

// TODO[@zmeadows][P2]: separate render vs sim threads

SCREEN_DIMS: [2]i32 : {1024, 1024}
SIM_DIMS: [2]i32 : {256, 256}

SCREEN_RECT := rl.Rectangle {
	width  = f32(SCREEN_DIMS[0]),
	height = f32(SCREEN_DIMS[1]),
	x      = 0,
	y      = 0,
}

SIM_RECT := rl.Rectangle {
	width  = f32(SIM_DIMS[0]),
	height = f32(SIM_DIMS[1]),
	x      = 0,
	y      = 0,
}

#assert(SCREEN_DIMS[0] % SIM_DIMS[0] == 0)
#assert(SCREEN_DIMS[1] % SIM_DIMS[1] == 0)

#assert(SCREEN_DIMS[0] % 8 == 0)
#assert(SCREEN_DIMS[1] % 8 == 0)
#assert(SIM_DIMS[0] % 8 == 0)
#assert(SIM_DIMS[1] % 8 == 0)

main :: proc() {
	rl.SetTraceLogLevel(.ERROR)

	//rl.SetConfigFlags({.VSYNC_HINT})
	rl.SetTargetFPS(0)

	rl.InitWindow(SCREEN_DIMS[0], SCREEN_DIMS[1], "primordia")
	defer rl.CloseWindow()

	texture := cmn.texture_create(SIM_DIMS[0], SIM_DIMS[1], .UNCOMPRESSED_R32)
	defer rl.UnloadTexture(texture)

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create()
	defer rds.sim_destroy(&sim)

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
