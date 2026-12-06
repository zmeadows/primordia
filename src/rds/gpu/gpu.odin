package rds_gpu

import "core:fmt"
import cmn "primordia:common"
import "primordia:rds"
import gl "vendor:OpenGL"

@(private)
State_Textures :: distinct [enum {Current, Next}]u32

// A live simulation has one owner. Keep its creating context current for all
// operations, with the OpenGL entry points loaded and error flags clear.
// Destroy it before releasing the context.
Reaction_Diffusion_Sim :: struct {
	width_logical, height_logical: int,
	N_logical:                     int,
	D_A, D_B, f, k:                f32,

	storage: Maybe(State_Textures), // nil for a zero or destroyed simulation
}

// Returns a zero simulation and false on allocation or OpenGL failure.
@(require_results)
sim_create :: proc(settings: rds.Reaction_Diffusion_Settings) -> (result: Reaction_Diffusion_Sim, ok: bool) {
	dims := cmn.extract_dimensions(settings.dims)
	W, H := dims[0], dims[1]
	N := W * H

	max_size: i32
	gl.GetIntegerv(gl.MAX_TEXTURE_SIZE, &max_size)
	max_row_width :: int(max(i32)) / size_of([2]f32) // GLsizei readback byte count
	if W > min(int(max_size), max_row_width) || H > int(max_size) || N > max(int) / size_of([2]f32) {
		fmt.eprintfln("GPU simulation grid is too large: %d x %d", W, H)
		return {}, false
	}

	D_A, D_B := rds.extract_diffusion_params(settings.diffusion)
	rates := rds.extract_feed_kill_rates(settings.fk)
	sim := Reaction_Diffusion_Sim {
		width_logical  = W,
		height_logical = H,
		N_logical      = N,
		D_A            = f32(D_A),
		D_B            = f32(D_B),
		f              = f32(rates[0]),
		k              = f32(rates[1]),
	}

	A, a_err := non_zero_make([]f64, N)
	if a_err != nil || A == nil do return {}, false
	defer delete(A)

	B, b_err := non_zero_make([]f64, N)
	if b_err != nil || B == nil do return {}, false
	defer delete(B)

	rds.apply_initial_condition(settings.init, W, H, A, B)

	// The binding's debug wrappers consume GL errors. Check the underlying
	// calls directly so allocation and transfer failures reach the caller.
	textures: State_Textures
	gl.impl_CreateTextures(gl.TEXTURE_2D, len(textures), raw_data(&textures))
	sim.storage = textures
	defer if !ok do sim_destroy(&sim)
	if !gl_succeeded("creating simulation textures") do return {}, false

	for texture in textures {
		gl.impl_TextureStorage2D(texture, 1, gl.RG32F, i32(W), i32(H))
		if !gl_succeeded("allocating RG32F storage") do return {}, false
	}

	if !pack_and_upload(&sim, A, B) do return {}, false
	return sim, true
}

// Deletes both textures and clears the owner. A zero simulation owns nothing.
sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	if textures, live := sim.storage.(State_Textures); live {
		gl.DeleteTextures(len(textures), raw_data(&textures))
	}
	sim^ = {}
}

@(private)
gl_succeeded :: proc(operation: string) -> bool {
	err := gl.impl_GetError()
	if err != gl.NO_ERROR {
		fmt.eprintfln("OpenGL error %#x while %s", err, operation)
		return false
	}
	return true
}

// Each output holds N_logical values in row-major order. Readback waits for the
// current texture data to reach CPU memory. On allocation or GL failure it
// returns false and leaves both outputs intact.
@(require_results)
sim_read_state :: proc(sim: ^Reaction_Diffusion_Sim, #no_alias A_out: []f32, #no_alias B_out: []f32) -> bool {
	if len(A_out) != sim.N_logical || len(B_out) != sim.N_logical do panic("Invalid concentration buffer length")

	rg, err := non_zero_make([][2]f32, sim.N_logical)
	if err != nil || rg == nil do return false
	defer delete(rg)

	if !transfer_rg(sim, rg, readback = true) do return false
	for cell, i in rg {
		A_out[i], B_out[i] = cell[0], cell[1]
	}
	return true
}

// Replaces the current texture from two row-major slices of N_logical values.
// Returns false on staging allocation or OpenGL failure.
@(require_results)
sim_write_state :: proc(sim: ^Reaction_Diffusion_Sim, A_in, B_in: []f32) -> bool {
	if len(A_in) != sim.N_logical || len(B_in) != sim.N_logical do panic("Invalid concentration buffer length")
	return pack_and_upload(sim, A_in, B_in)
}

@(private)
pack_and_upload :: proc(sim: ^Reaction_Diffusion_Sim, A, B: []$T) -> bool where T == f64 || T == f32 {
	rg, err := non_zero_make([][2]f32, sim.N_logical)
	if err != nil || rg == nil do return false
	defer delete(rg)

	for &cell, i in rg {
		cell = {f32(A[i]), f32(B[i])}
	}
	return transfer_rg(sim, rg, readback = false)
}

@(private)
transfer_rg :: proc(sim: ^Reaction_Diffusion_Sim, rg: [][2]f32, $readback: bool) -> bool {
	// DSA still uses the context's pixel buffer, byte order and row addressing.
	// RG32F rows already satisfy every legal GL pixel alignment.
	buffer_target :: gl.PIXEL_PACK_BUFFER when readback else gl.PIXEL_UNPACK_BUFFER
	buffer_binding :: gl.PIXEL_PACK_BUFFER_BINDING when readback else gl.PIXEL_UNPACK_BUFFER_BINDING
	pack :: [4]u32{gl.PACK_SWAP_BYTES, gl.PACK_ROW_LENGTH, gl.PACK_SKIP_ROWS, gl.PACK_SKIP_PIXELS}
	unpack :: [4]u32{gl.UNPACK_SWAP_BYTES, gl.UNPACK_ROW_LENGTH, gl.UNPACK_SKIP_ROWS, gl.UNPACK_SKIP_PIXELS}
	pixel_store :: pack when readback else unpack

	buffer: i32
	gl.GetIntegerv(buffer_binding, &buffer)
	if buffer != 0 do gl.BindBuffer(buffer_target, 0)
	defer if buffer != 0 do gl.BindBuffer(buffer_target, u32(buffer))

	saved: [len(pixel_store)]i32
	for param, i in pixel_store {
		gl.GetIntegerv(param, &saved[i])
		if saved[i] != 0 do gl.PixelStorei(param, 0)
	}
	defer {
		for param, i in pixel_store {
			if saved[i] != 0 do gl.PixelStorei(param, saved[i])
		}
	}

	texture := sim.storage.(State_Textures)[.Current]
	W, H := sim.width_logical, sim.height_logical
	when readback {
		// GLsizei limits a single read to a signed 32-bit byte count.
		row_bytes := W * size_of([2]f32)
		rows_per_read := int(max(i32)) / row_bytes
		for y := 0; y < H; y += rows_per_read {
			rows := min(rows_per_read, H - y)
			gl.impl_GetTextureSubImage(
				texture, 0, 0, i32(y), 0, i32(W), i32(rows), 1,
				gl.RG, gl.FLOAT, i32(rows * row_bytes), &rg[y * W],
			)
			if !gl_succeeded("reading simulation concentrations") do return false
		}
		return true
	} else {
		gl.impl_TextureSubImage2D(texture, 0, 0, 0, i32(W), i32(H), gl.RG, gl.FLOAT, raw_data(rg))
		return gl_succeeded("writing simulation concentrations")
	}
}
