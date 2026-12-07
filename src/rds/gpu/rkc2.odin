package rds_gpu

import "core:math"
import "core:mem"
import "primordia:graphics"
import gl "vendor:OpenGL"

RKC2_Capability :: enum {
	None,
	Fixed,
}

RKC2_Status :: enum {
	Submitted,
	Invalid_Input,
	Coefficient_Resolution,
	GL_Error,
}

@(private)
RKC2_MIN_STAGES :: 2
@(private)
RKC2_MAX_STAGES :: 64
@(private)
RKC2_DAMPING :: 2.0 / 13.0

@(private)
RKC2_SOURCE :: #load("rkc2.comp", string)
@(private)
RKC2_ERROR_SOURCE :: #load("rkc2_error.comp", string)
@(private)
RKC2_WORKGROUP_SIZE :: 16

@(private)
RKC2_Uniform :: enum i32 {
	Model,
	Mode,
	Stage,
}

@(private)
RKC2_Mode :: enum i32 {
	Second,
	Recurrence,
	Reconstruct,
}

@(private)
RKC2_Error_Uniform :: enum i32 {
	Model,
	Mode,
	H1,
}

@(private)
RKC2_FIXED_BASE :: 0

@(private)
RKC2_Stage :: struct {
	mu, nu:     f64,
	mu_tilde:   f64,
	q_previous: f64,
}

@(private)
RKC2_Degree :: struct {
	first:            f64, // b[1] * w1
	real_length:      f64, // 2 * w0 / w1
	error_correction: f64, // degree-dependent factor of the Phase 1C estimator
	stage:            [RKC2_MAX_STAGES + 1]RKC2_Stage,
}

@(private)
RKC2_Resources :: struct {
	base_rhs, stage_program, error_program: u32,
	coefficients:                           []RKC2_Degree, // immutable after creation
	coefficient_allocator:                  mem.Allocator,
}

@(private)
rkc2_resources_create :: proc(resources: ^RKC2_Resources) -> bool {
	resources.stage_program = graphics.compute_program_create(RKC2_SOURCE)
	if resources.stage_program == 0 do return false

	resources.error_program = graphics.compute_program_create(RKC2_ERROR_SOURCE)
	if resources.error_program == 0 do return false

	resources.coefficient_allocator = context.allocator
	rows, err := non_zero_make([]RKC2_Degree, RKC2_MAX_STAGES - RKC2_MIN_STAGES + 1, resources.coefficient_allocator)
	if err != nil || rows == nil do return false
	resources.coefficients = rows

	for &degree, index in rows {
		degree = rkc2_degree(index + RKC2_MIN_STAGES)
	}
	return true
}

@(private)
rkc2_resources_destroy :: proc(resources: ^RKC2_Resources) {
	if resources.stage_program != 0 do gl.DeleteProgram(resources.stage_program)
	if resources.error_program != 0 do gl.DeleteProgram(resources.error_program)
	if resources.coefficients != nil do delete(resources.coefficients, resources.coefficient_allocator)
}

@(private)
rkc2_degree :: proc(m: int) -> (degree: RKC2_Degree) {
	w0 := 1 + RKC2_DAMPING / f64(m * m)
	T, D, DD, b: [RKC2_MAX_STAGES + 1]f64
	T[0], T[1], D[1] = 1, w0, 1

	// Differentiate the Chebyshev recurrence twice at w0.
	for j in 2 ..= m {
		T[j] = 2 * w0 * T[j - 1] - T[j - 2]
		D[j] = (2 * w0 * D[j - 1] - D[j - 2]) + 2 * T[j - 1]
		DD[j] = (2 * w0 * DD[j - 1] - DD[j - 2]) + 4 * D[j - 1]
		b[j] = DD[j] / (D[j] * D[j])
	}
	w1 := D[m] / DD[m]
	b[0], b[1] = b[2], b[2]

	degree.first = b[1] * w1
	degree.real_length = 2 * w0 / w1

	// Taylor coefficients of h F0, h² J F0, h³ J² F0 and h³ F''[F0,F0].
	previous2: [4]f64
	previous := [4]f64{degree.first, 0, 0, 0}
	for j in 2 ..= m {
		stage := RKC2_Stage {
			mu         = 2 * w0 * b[j] / b[j - 1],
			nu         = -b[j] / b[j - 2],
			mu_tilde   = 2 * w1 * b[j] / b[j - 1],
			q_previous = b[j - 1] * T[j - 1],
		}
		degree.stage[j] = stage
		c, u := previous[0], previous[1]
		forcing := stage.mu_tilde * [4]f64{stage.q_previous, c, u, c * c / 2}
		next := (stage.mu * previous + stage.nu * previous2) + forcing
		previous2, previous = previous, next
	}
	r3, r32 := previous[2], previous[3]
	degree.error_correction = (r3 - r32) / (15 * (1.0 / 6.0 - r3))
	return
}

@(private)
RKC2_Pack :: struct {
	H1:    f32,
	stage: [RKC2_MAX_STAGES + 1][4]f32, // mu, nu, H, K
	h_eff: f64,
}

@(private)
rkc2_pack :: proc(degree: ^RKC2_Degree, h: f64, stages: int) -> (pack: RKC2_Pack, ok: bool) {
	// GLSL may flush subnormals. The host response check must not count a
	// time coefficient that the shader may treat as zero.
	pack.H1 = f32(h * degree.first)
	if !(pack.H1 >= math.F32_MIN && pack.H1 <= max(f32)) do return

	// The unit-slope response uses the rounded pack with FP64 recurrence arithmetic.
	previous2, previous := f64(0), f64(pack.H1)
	for j in 2 ..= stages {
		stage := degree.stage[j]
		H64 := h * stage.mu_tilde
		H := f32(H64)
		K := f32(H64 * stage.q_previous)
		if !(H >= math.F32_MIN && H <= max(f32) && K >= math.F32_MIN && K <= max(f32)) do return

		mu, nu := f32(stage.mu), f32(stage.nu)
		pack.stage[j] = {mu, nu, H, K}
		next := (f64(mu) * previous + f64(nu) * previous2) + f64(K)
		previous2, previous = previous, next
	}
	pack.h_eff = previous
	ok = abs(pack.h_eff / h - 1) <= 1e-5
	return
}

// Submits one fixed step on an RKC2-capable simulation, with finite h > 0
// and 2–64 stages. Model coefficients must be finite and nonnegative.
// The caller qualifies the state, timestep and stage count for stability
// and accuracy and owns the simulation clock. The coefficient
// pack requires normal time coefficients. Submitted publishes the new
// current texture in GL command order, asynchronously and without numerical
// checks. Invalid input and coefficient resolution failures issue no GL
// work. A reported GL error prevents publication.
@(require_results)
sim_integrate_rkc2_fixed :: proc(sim: ^Reaction_Diffusion_Sim, h: f64, stages: int) -> RKC2_Status {
	if sim == nil ||
	   sim.rkc2.coefficients == nil ||
	   stages < RKC2_MIN_STAGES ||
	   stages > RKC2_MAX_STAGES ||
	   !(h > 0 && h <= max(f64)) {
		return .Invalid_Input
	}
	for value in ([4]f32{sim.D_A, sim.D_B, sim.f, sim.k}) {
		if !(value >= 0 && value <= max(f32)) do return .Invalid_Input
	}

	resources := &sim.rkc2
	pack, ok := rkc2_pack(&resources.coefficients[stages - RKC2_MIN_STAGES], h, stages)
	if !ok do return .Coefficient_Resolution

	textures := &sim.storage
	current, base_rhs := textures.current, resources.base_rhs
	groups_x := u32((sim.width_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	groups_y := u32((sim.height_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	dispatch :: proc(groups_x, groups_y: u32) {
		gl.impl_DispatchCompute(groups_x, groups_y, 1)
		// Publish stores to sampler reads and order all reads before image reuse.
		gl.impl_MemoryBarrier(gl.TEXTURE_FETCH_BARRIER_BIT | gl.SHADER_IMAGE_ACCESS_BARRIER_BIT)
	}

	// Use raw entry points so the binding cannot consume a submission error.
	for unit in 0 ..< 4 do gl.impl_BindSampler(u32(unit), sim.sampler)
	base_program := resources.error_program
	gl.impl_UseProgram(base_program)
	gl.impl_ProgramUniform4f(base_program, i32(RKC2_Error_Uniform.Model), sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_ProgramUniform1i(base_program, i32(RKC2_Error_Uniform.Mode), RKC2_FIXED_BASE)
	gl.impl_ProgramUniform1f(base_program, i32(RKC2_Error_Uniform.H1), pack.H1)
	gl.impl_BindTextureUnit(0, current)
	gl.impl_BindImageTexture(0, base_rhs, 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	gl.impl_BindImageTexture(1, textures.scratch[0], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	dispatch(groups_x, groups_y)

	stage_program := resources.stage_program
	gl.impl_UseProgram(stage_program)
	gl.impl_ProgramUniform4f(stage_program, i32(RKC2_Uniform.Model), sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_ProgramUniform1i(stage_program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Second))
	gl.impl_BindTextureUnit(1, current)
	gl.impl_BindTextureUnit(2, base_rhs)

	// The shader supplies literal zero at stage 2. The unused prev2 slot
	// becomes the stage 3 destination after the first rotation.
	prev2, prev, out := 2, 0, 1
	for j in 2 ..= stages {
		if j == 3 do gl.impl_ProgramUniform1i(stage_program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Recurrence))
		if j >= 3 do gl.impl_BindTextureUnit(3, textures.scratch[prev2])
		gl.impl_BindTextureUnit(0, textures.scratch[prev])
		gl.impl_BindImageTexture(0, textures.scratch[out], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
		c := pack.stage[j]
		gl.impl_ProgramUniform4f(stage_program, i32(RKC2_Uniform.Stage), c[0], c[1], c[2], c[3])
		dispatch(groups_x, groups_y)
		prev2, prev, out = prev, out, prev2
	}

	// The final increment and old concentration are live. The older
	// increment is dead and its slot becomes the new concentration.
	gl.impl_ProgramUniform1i(stage_program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Reconstruct))
	gl.impl_BindTextureUnit(0, textures.scratch[prev])
	gl.impl_BindImageTexture(0, textures.scratch[prev2], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	dispatch(groups_x, groups_y)

	if !gl_succeeded("submitting fixed RKC2") do return .GL_Error
	textures.current, textures.scratch[prev2] = textures.scratch[prev2], current
	return .Submitted
}
