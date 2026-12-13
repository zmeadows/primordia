package rds_gpu

import "core:fmt"
import "core:math"
import "primordia:graphics"
import "primordia:rds"
import gl "vendor:OpenGL"

@(private)
State_Textures :: struct {
	current: u32,
	scratch: [3]u32, // Euler uses only scratch[0].
}

// Workgroup size, bindings, and uniform locations declared in euler.comp.
@(private)
EULER_SOURCE :: #load("euler.comp", string)
@(private)
EULER_WORKGROUP_SIZE :: 16
@(private)
Euler_Uniform :: enum i32 {
	D_A,
	D_B,
	f,
	k,
	dt,
}

// A live simulation has one owner. Keep its creating context current for all
// operations, with the OpenGL entry points loaded and error flags clear.
// Destroy it before releasing the context.
Reaction_Diffusion_Sim :: struct {
	width_logical, height_logical: int,
	N_logical:                     int,
	D_A, D_B, f, k:                f32,
	storage:                       State_Textures,
	rkc2:                          RKC2_Resources,
	euler_program:                 u32, // Euler compute program, 0 when not owned
	sampler:                       u32, // periodic nearest-texel sampler, 0 when not owned
}

// Defaults to Euler-only allocation. Fixed RKC2 capability also supports Euler,
// and adaptive capability also supports fixed RKC2. Returns a zero simulation
// and false on configuration, allocation or OpenGL failure.
@(require_results)
sim_create :: proc(
	settings: rds.Reaction_Diffusion_Settings,
	rkc2_capability := RKC2_Capability.None,
) -> (
	result: Reaction_Diffusion_Sim,
	ok: bool,
) {
	dims := settings.dims
	if !rds.valid_grid_dimensions(dims) do return
	D_A, D_B := rds.extract_diffusion_params(settings.diffusion) or_return
	F, K := rds.extract_feed_kill_rates(settings.fk) or_return
	if settings.init == nil do return {}, false

	// GLSL can flush subnormals to zero. Keep zero coefficients valid, and
	// ensure the combined loss rate also fits after rounding the two rates.
	for value in ([4]f64{D_A, D_B, F, K}) {
		if value > math.F32_MAX || (value != 0 && f32(value) < math.F32_MIN) do return {}, false
	}
	if f64(f32(F)) + f64(f32(K)) > math.F32_MAX do return {}, false

	W, H := dims[0], dims[1]
	N := W * H

	max_size: i32
	gl.impl_GetIntegerv(gl.MAX_TEXTURE_SIZE, &max_size)
	if !graphics.gl_succeeded("querying the simulation size limit") do return {}, false
	max_row_width :: int(max(i32)) / size_of([2]f32) // GLsizei readback byte count
	if W > min(int(max_size), max_row_width) || H > int(max_size) || N > max(int) / size_of(f64) {
		fmt.eprintfln("GPU simulation grid is too large: %d x %d", W, H)
		return {}, false
	}

	sim := Reaction_Diffusion_Sim {
		width_logical  = W,
		height_logical = H,
		N_logical      = N,
		D_A            = f32(D_A),
		D_B            = f32(D_B),
		f              = f32(F),
		k              = f32(K),
	}

	A, a_err := non_zero_make([]f64, N)
	if a_err != nil || A == nil do return {}, false
	defer delete(A)

	B, b_err := non_zero_make([]f64, N)
	if b_err != nil || B == nil do return {}, false
	defer delete(B)

	if !rds.apply_initial_condition(settings, A, B) do return {}, false

	defer if !ok do sim_destroy(&sim)
	if !allocate_resources(&sim, rkc2_capability) do return {}, false
	if !pack_and_upload(&sim, A, B) do return {}, false
	return sim, true
}

// Copies the current concentrations and model parameters on the GPU. Scratch
// storage and any adaptive controller start fresh. This is a state copy, not
// a checkpoint of an adaptive integration history.
@(require_results)
sim_clone :: proc(source: ^Reaction_Diffusion_Sim) -> (result: Reaction_Diffusion_Sim, ok: bool) {
	if source.storage.current == 0 do return {}, false
	sim := Reaction_Diffusion_Sim {
		width_logical  = source.width_logical,
		height_logical = source.height_logical,
		N_logical      = source.N_logical,
		D_A            = source.D_A,
		D_B            = source.D_B,
		f              = source.f,
		k              = source.k,
	}
	capability := RKC2_Capability.None
	if source.rkc2.stage_program != 0 do capability = .Fixed
	if source.rkc2.adaptive_stage_program != 0 do capability = .Adaptive
	defer if !ok do sim_destroy(&sim)
	if !allocate_resources(&sim, capability) do return {}, false

	// As in benchmark restoration, use all barriers after shader stores.
	// No individual barrier bit explicitly names CopyImageSubData.
	W, H := i32(sim.width_logical), i32(sim.height_logical)
	src, dst := source.storage.current, sim.storage.current
	gl.impl_MemoryBarrier(gl.ALL_BARRIER_BITS)
	gl.impl_CopyImageSubData(src, gl.TEXTURE_2D, 0, 0, 0, 0, dst, gl.TEXTURE_2D, 0, 0, 0, 0, W, H, 1)
	if !graphics.gl_succeeded("copying simulation concentrations") do return {}, false
	return sim, true
}

// The caller owns even a partial allocation and supplies the initial state.
@(private)
allocate_resources :: proc(sim: ^Reaction_Diffusion_Sim, rkc2_capability: RKC2_Capability) -> bool {
	W, H := sim.width_logical, sim.height_logical
	// The binding's debug wrappers consume GL errors. Check the underlying
	// calls directly so allocation and transfer failures reach the caller.
	texture_count := 2
	if rkc2_capability != .None do texture_count = 5
	textures: [5]u32
	gl.impl_CreateTextures(gl.TEXTURE_2D, i32(texture_count), raw_data(&textures))
	sim.storage.current = textures[0]
	sim.storage.scratch = {textures[1], textures[2], textures[3]}
	sim.rkc2.base_rhs = textures[4]
	if !graphics.gl_succeeded("creating simulation textures") do return false

	for texture in textures[:texture_count] {
		gl.impl_TextureStorage2D(texture, 1, gl.RG32F, i32(W), i32(H))
		if !graphics.gl_succeeded("allocating RG32F storage") do return false
	}

	sim.euler_program = graphics.compute_program_create(EULER_SOURCE)
	if sim.euler_program == 0 do return false

	if rkc2_capability != .None && !rkc2_resources_create(&sim.rkc2, rkc2_capability, W, H) do return false

	// A sampler object overrides the sampling state of whichever texture is
	// bound to its unit, so the integrator controls wrapping and filtering.
	gl.impl_CreateSamplers(1, &sim.sampler)
	if !graphics.gl_succeeded("creating the simulation sampler") do return false
	gl.impl_SamplerParameteri(sim.sampler, gl.TEXTURE_WRAP_S, gl.REPEAT)
	gl.impl_SamplerParameteri(sim.sampler, gl.TEXTURE_WRAP_T, gl.REPEAT)
	gl.impl_SamplerParameteri(sim.sampler, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.impl_SamplerParameteri(sim.sampler, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	if !graphics.gl_succeeded("configuring the simulation sampler") do return false

	return true
}

// Deletes all simulation resources and clears the owner. A zero simulation owns nothing.
sim_destroy :: proc(sim: ^Reaction_Diffusion_Sim) {
	textures := [5]u32 {
		sim.storage.current,
		sim.storage.scratch[0],
		sim.storage.scratch[1],
		sim.storage.scratch[2],
		sim.rkc2.base_rhs,
	}
	if textures != ([5]u32{}) {
		gl.DeleteTextures(len(textures), raw_data(&textures))
	}
	if sim.euler_program != 0 do gl.DeleteProgram(sim.euler_program)
	rkc2_resources_destroy(&sim.rkc2)
	if sim.sampler != 0 do gl.DeleteSamplers(1, &sim.sampler)
	sim^ = {}
}

// Submit steps at dt without waiting. A positive final_dt overrides
// the duration of the last step.
// On GL failure either texture may have been overwritten. Destroy the
// simulation rather than publishing a texture or attempting rollback.
@(require_results)
sim_integrate_euler :: proc(sim: ^Reaction_Diffusion_Sim, dt: f32, steps := 1, final_dt: f32 = 0) -> (ok: bool) {
	if sim.storage.current == 0 || steps < 1 do return false
	defer if !ok do sim_destroy(sim)
	sim_invalidate_rkc2_after_state_replacement(sim)
	textures := &sim.storage

	gl.impl_UseProgram(sim.euler_program)
	gl.impl_ProgramUniform1f(sim.euler_program, i32(Euler_Uniform.D_A), sim.D_A)
	gl.impl_ProgramUniform1f(sim.euler_program, i32(Euler_Uniform.D_B), sim.D_B)
	gl.impl_ProgramUniform1f(sim.euler_program, i32(Euler_Uniform.f), sim.f)
	gl.impl_ProgramUniform1f(sim.euler_program, i32(Euler_Uniform.k), sim.k)
	gl.impl_BindSampler(0, sim.sampler)

	// Cover every logical cell; the shader discards the excess invocations.
	groups_x := (sim.width_logical + EULER_WORKGROUP_SIZE - 1) / EULER_WORKGROUP_SIZE
	groups_y := (sim.height_logical + EULER_WORKGROUP_SIZE - 1) / EULER_WORKGROUP_SIZE
	for step in 0 ..< steps {
		h := final_dt if step == steps - 1 && final_dt > 0 else dt
		gl.impl_ProgramUniform1f(sim.euler_program, i32(Euler_Uniform.dt), h)
		gl.impl_BindTextureUnit(0, textures.current)
		gl.impl_BindImageTexture(0, textures.scratch[0], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
		// Don't dispatch with a previous owner's program or writable image.
		// Subsequent rotations stay within this owner until the batch check.
		if step == 0 && !graphics.gl_succeeded("binding the Euler batch") do return false
		gl.impl_DispatchCompute(u32(groups_x), u32(groups_y), 1)

		// Expose stores to the next fetches and order those fetches before
		// recycling their texture for stores. Transfers issue their own barrier.
		gl.impl_MemoryBarrier(gl.TEXTURE_FETCH_BARRIER_BIT | gl.SHADER_IMAGE_ACCESS_BARRIER_BIT)
		textures.current, textures.scratch[0] = textures.scratch[0], textures.current
	}
	return graphics.gl_succeeded("submitting the Euler batch")
}

// Zero for an empty owner. Otherwise the current RG32F texture, A in red and B in green, with
// row-major cell order starting at texel row 0. The simulation keeps ownership.
// Integration swaps textures, so fetch the handle again after each step.
// Sampling it between steps needs no further synchronization. Each step's
// barrier makes its writes visible to later texture fetches. Before recycling
// the old current texture, a field pass's barrier orders its last fetches,
// including any earlier rendering, before later image stores.
sim_current_texture :: proc(sim: ^Reaction_Diffusion_Sim) -> u32 {
	return sim.storage.current
}

// The bytes of the simulation's explicitly allocated textures and buffers, as
// requested from OpenGL. Excludes driver metadata and padding, programs,
// samplers and uniform state.
sim_storage_bytes :: proc(sim: ^Reaction_Diffusion_Sim) -> int {
	textures := 2
	if sim.rkc2.base_rhs != 0 do textures = 5
	bytes := textures * sim.N_logical * size_of([2]f32)

	buffers := [3]u32{sim.rkc2.reduction[0], sim.rkc2.reduction[1], sim.rkc2.stage_validity}
	for buffer in buffers {
		if buffer == 0 do continue
		size: i64
		gl.GetNamedBufferParameteri64v(buffer, gl.BUFFER_SIZE, &size)
		bytes += int(size)
	}
	return bytes
}

// Each output holds N_logical values in row-major order. Readback waits for the
// current texture data to reach CPU memory. On allocation or GL failure it
// returns false and leaves both outputs intact.
@(require_results)
sim_read_state :: proc(sim: ^Reaction_Diffusion_Sim, #no_alias A_out: []f32, #no_alias B_out: []f32) -> bool {
	if sim.storage.current == 0 do return false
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
	if sim.storage.current == 0 do return false
	if len(A_in) != sim.N_logical || len(B_in) != sim.N_logical do panic("Invalid concentration buffer length")
	// Invalidate first, so a failed replacement leaves no stale RHS marked valid.
	sim_invalidate_rkc2_after_state_replacement(sim)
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
	gl.impl_GetIntegerv(buffer_binding, &buffer)
	saved: [len(pixel_store)]i32
	for param, i in pixel_store do gl.impl_GetIntegerv(param, &saved[i])
	if !graphics.gl_succeeded("saving simulation pixel transfer state") do return false

	if buffer != 0 do gl.impl_BindBuffer(buffer_target, 0)
	for param, i in pixel_store {
		if saved[i] != 0 do gl.impl_PixelStorei(param, 0)
	}

	// Integration writes the current texture with incoherent image stores.
	// Order both readback and replacement after those writes complete.
	gl.impl_MemoryBarrier(gl.TEXTURE_UPDATE_BARRIER_BIT)
	ok := graphics.gl_succeeded("preparing simulation pixel transfer")

	texture := sim.storage.current
	W, H := sim.width_logical, sim.height_logical
	when readback {
		// GLsizei limits a single read to a signed 32-bit byte count.
		row_bytes := W * size_of([2]f32)
		rows_per_read := int(max(i32)) / row_bytes
		for y := 0; ok && y < H; y += rows_per_read {
			rows := min(rows_per_read, H - y)
			gl.impl_GetTextureSubImage(
				texture,
				0,
				0,
				i32(y),
				0,
				i32(W),
				i32(rows),
				1,
				gl.RG,
				gl.FLOAT,
				i32(rows * row_bytes),
				&rg[y * W],
			)
			ok = graphics.gl_succeeded("reading simulation concentrations")
		}
	} else {
		if ok {
			gl.impl_TextureSubImage2D(texture, 0, 0, 0, i32(W), i32(H), gl.RG, gl.FLOAT, raw_data(rg))
			ok = graphics.gl_succeeded("writing simulation concentrations")
		}
	}

	for param, i in pixel_store {
		if saved[i] != 0 do gl.impl_PixelStorei(param, saved[i])
	}
	if buffer != 0 do gl.impl_BindBuffer(buffer_target, u32(buffer))
	return graphics.gl_succeeded("restoring simulation pixel transfer state") && ok
}
