package rds_gpu

import "core:fmt"
import "core:math"
import "core:mem"
import "primordia:graphics"
import gl "vendor:OpenGL"

// Resources allocated at creation. A capability never selects an integrator:
// each supports the integrators of the capabilities before it.
RKC2_Capability :: enum {
	None,
	Fixed,
	Adaptive,
}

RKC2_Status :: enum {
	Submitted, // fixed: the step was submitted
	Reached_Boundary, // adaptive: accepted steps reached the requested boundary
	Invalid_Input,
	Invalid_Base, // adaptive: nonfinite accepted state, RHS or reaction bounds
	Invalid_Startup, // adaptive: invalid curvature probe
	Coefficient_Resolution, // an FP32 time coefficient is subnormal, nonfinite or distorted
	Time_Resolution, // the FP64 clock cannot represent the next attempt
	Concentration_Resolution, // FP32 storage cannot resolve the change or the tolerance
	Retry_Limit,
	GL_Error,
}

// Local controller tolerances per field (A, B), not global error bounds.
RKC2_Tolerances :: struct {
	atol: [2]f64,
	rtol: f64,
}

// The numerical work of one adaptive call, including initialization and
// rejected attempts. A full RHS evaluation and a direct RHS difference are
// each one RHS equivalent; stage 1 and reconstruction are pointwise and are not.
RKC2_Work :: struct {
	accepted_steps:           int,
	rejected_attempts:        int,
	total_stages:             int, // sum of the degrees of all attempts
	max_stages:               int,
	base_rhs_evaluations:     int, // full RHS of an accepted state without a cached RHS
	endpoint_rhs_evaluations: int, // one full RHS per attempt, at its rounded candidate
	stage_rhs_differences:    int, // m - 1 per attempt
	startup_rhs_differences:  int, // curvature probes
	dispatches:               int, // compute dispatches, including reductions
	scalar_waits:             int, // blocking decision-record readbacks
}

RKC2_Advance :: struct {
	time:     f64, // the accepted time of the current texture
	advanced: f64, // time minus the call's starting time
	status:   RKC2_Status,
	work:     RKC2_Work,
}

@(private)
RKC2_MIN_STAGES :: 2
@(private)
RKC2_MAX_STAGES :: 64
@(private)
RKC2_DAMPING :: 2.0 / 13.0

// Phase 1C controller policy (.agents/rkc2_research.md, Proposed algorithm).
@(private)
RKC2_REAL_MARGIN :: 0.9 // of the symmetric real stability length L_m
@(private)
RKC2_POINTWISE_ALLOWANCE :: 4.0 // normalized maximum per unit of normalized RMS
@(private)
RKC2_SAFETY :: 0.8
@(private)
RKC2_MIN_FACTOR :: 0.1
@(private)
RKC2_MAX_GROWTH :: 4.0
@(private)
RKC2_INVALID_SHRINK :: 0.25
@(private)
RKC2_MAX_FAILURES :: 12 // consecutive rejected attempts from one accepted state
@(private)
RKC2_SPLIT_RANGE :: 1.1 // natural steps below which the remaining interval is halved
@(private)
RKC2_PROBE_FACTOR :: 0.1
@(private)
RKC2_PACK_TOLERANCE :: 1e-5 // relative distortion of the packed unit-slope response

@(private)
GLSL_VERSION_LINE :: "#version 460 core\n"
@(private)
RKC2_SOURCE :: #load("rkc2.comp", string)
@(private)
RKC2_ERROR_SOURCE :: #load("rkc2_error.comp", string)
@(private)
RKC2_REDUCE_SOURCE :: #load("rkc2_reduce.comp", string)
@(private)
RKC2_WORKGROUP_SIZE :: 16
@(private)
RKC2_REDUCE_WORKGROUP_SIZE :: 256

// The adaptive variants define ADAPTIVE after the version line and keep the
// line numbers of the source in compiler messages.
@(private)
RKC2_ADAPTIVE_DEFINITION :: "#define ADAPTIVE\n#line 2\n"
@(private)
RKC2_ADAPTIVE_SOURCE :: GLSL_VERSION_LINE + RKC2_ADAPTIVE_DEFINITION + RKC2_SOURCE[len(GLSL_VERSION_LINE):]
@(private)
RKC2_ADAPTIVE_ERROR_SOURCE :: GLSL_VERSION_LINE + RKC2_ADAPTIVE_DEFINITION + RKC2_ERROR_SOURCE[len(GLSL_VERSION_LINE):]
#assert(RKC2_SOURCE[:len(GLSL_VERSION_LINE)] == GLSL_VERSION_LINE)
#assert(RKC2_ERROR_SOURCE[:len(GLSL_VERSION_LINE)] == GLSL_VERSION_LINE)

@(private)
RKC2_Uniform :: enum i32 {
	Model,
	Mode,
	Stage,
	H1, // adaptive variant
}

@(private)
RKC2_Mode :: enum i32 {
	Second,
	Recurrence,
	Reconstruct,
	First, // adaptive variant
}

@(private)
RKC2_Error_Uniform :: enum i32 {
	Model,
	Mode, // the remaining uniforms belong to the adaptive variant, except H1
	H1, // fixed variant
	Probe_Scale,
	Probe_Interval,
	Slope_Scale,
	Curvature_Scale,
	Atol,
	Rtol,
}

@(private)
RKC2_Error_Mode :: enum i32 {
	Base,
	Probe,
	Endpoint,
}

// Shader storage bindings of the adaptive field programs. The reducer reads
// binding 0 and writes binding 1.
@(private)
RKC2_RECORD_BINDING :: 0
@(private)
RKC2_STAGE_VALIDITY_BINDING :: 1

// Publishes image stores to later texture fetches, including rendering, and
// holds later image stores until earlier reads of their storage complete.
@(private)
RKC2_FIELD_BARRIER :: gl.TEXTURE_FETCH_BARRIER_BIT | gl.SHADER_IMAGE_ACCESS_BARRIER_BIT

@(private)
RKC2_Flag :: enum u32 {
	Changed, // some candidate concentration differs from the accepted one
	Nonzero_RHS,
	Invalid_Concentration,
	Invalid_RHS,
	Invalid_Diagnostic,
	Invalid_Stage,
}

@(private)
RKC2_INVALID :: bit_set[RKC2_Flag;u32]{.Invalid_Concentration, .Invalid_RHS, .Invalid_Diagnostic, .Invalid_Stage}

// The std430 decision record of rkc2_error.comp and rkc2_reduce.comp. Sums
// and maxima of normalized magnitudes are per field, A then B.
@(private)
RKC2_Record :: struct {
	error_squared_sum:    [2]f32,
	error_max:            [2]f32,
	rounding_squared_sum: [2]f32,
	rounding_max:         [2]f32,
	g_squared:            f32, // largest squared Frobenius norm of the reaction block
	omega:                f32, // largest norm of its skew part
	flags:                bit_set[RKC2_Flag;u32],
	padding:              u32,
}
#assert(size_of(RKC2_Record) == 48)
#assert(offset_of(RKC2_Record, error_max) == 8)
#assert(offset_of(RKC2_Record, rounding_squared_sum) == 16)
#assert(offset_of(RKC2_Record, rounding_max) == 24)
#assert(offset_of(RKC2_Record, g_squared) == 32)
#assert(offset_of(RKC2_Record, omega) == 36)
#assert(offset_of(RKC2_Record, flags) == 40)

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

// Persistent adaptive state, kept apart from the per-call work counters. A
// valid cache means base_rhs holds the full RHS of the current texture under
// the recorded model bits, and g, omega and nonzero_rhs describe that state.
// A valid proposal was made for the recorded tolerances.
@(private)
RKC2_Controller :: struct {
	cache_valid:      bool,
	model:            [4]u32, // D_A, D_B, f, k
	diffusion_radius: f64,
	g, omega:         f64, // reaction norm and imaginary bounds
	nonzero_rhs:      bool,
	proposal_valid:   bool,
	tolerances:       RKC2_Tolerances,
	proposal:         f64,
}

@(private)
RKC2_Resources :: struct {
	base_rhs, stage_program, error_program: u32,
	coefficients:                           []RKC2_Degree, // immutable after creation
	coefficient_allocator:                  mem.Allocator,

	// Adaptive capability only. reduction[0] receives one record per field
	// workgroup, and record reduction alternates between the two buffers.
	adaptive_stage_program:                 u32,
	adaptive_error_program:                 u32,
	reduce_program:                         u32,
	reduction:                              [2]u32,
	stage_validity:                         u32, // one uint per field workgroup
	controller:                             RKC2_Controller,
}

@(private)
rkc2_resources_create :: proc(resources: ^RKC2_Resources, capability: RKC2_Capability, W, H: int) -> bool {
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
	if capability != .Adaptive do return true

	resources.adaptive_stage_program = graphics.compute_program_create(RKC2_ADAPTIVE_SOURCE)
	if resources.adaptive_stage_program == 0 do return false

	resources.adaptive_error_program = graphics.compute_program_create(RKC2_ADAPTIVE_ERROR_SOURCE)
	if resources.adaptive_error_program == 0 do return false

	resources.reduce_program = graphics.compute_program_create(RKC2_REDUCE_SOURCE)
	if resources.reduce_program == 0 do return false

	// Check the dispatch and storage limits of the reduction with wide arithmetic.
	groups_x := (W + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE
	groups_y := (H + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE
	records := groups_x * groups_y
	reduction_groups := (records + RKC2_REDUCE_WORKGROUP_SIZE - 1) / RKC2_REDUCE_WORKGROUP_SIZE
	max_groups_x, max_groups_y: i32
	gl.GetIntegeri_v(gl.MAX_COMPUTE_WORK_GROUP_COUNT, 0, &max_groups_x)
	gl.GetIntegeri_v(gl.MAX_COMPUTE_WORK_GROUP_COUNT, 1, &max_groups_y)
	max_block_bytes: i64
	gl.GetInteger64v(gl.MAX_SHADER_STORAGE_BLOCK_SIZE, &max_block_bytes)
	if groups_x > int(max_groups_x) ||
	   groups_y > int(max_groups_y) ||
	   reduction_groups > int(max_groups_x) ||
	   i64(records * size_of(RKC2_Record)) > max_block_bytes {
		fmt.eprintfln("GPU simulation grid is too large for adaptive RKC2 reductions: %d x %d", W, H)
		return false
	}

	// The binding's debug wrappers consume GL errors, so check the raw calls.
	buffers: [3]u32
	gl.impl_CreateBuffers(len(buffers), raw_data(&buffers))
	resources.reduction = {buffers[0], buffers[1]}
	resources.stage_validity = buffers[2]
	if !graphics.gl_succeeded("creating adaptive RKC2 buffers") do return false

	gl.impl_NamedBufferStorage(resources.reduction[0], records * size_of(RKC2_Record), nil, gl.MAP_READ_BIT)
	gl.impl_NamedBufferStorage(resources.reduction[1], reduction_groups * size_of(RKC2_Record), nil, gl.MAP_READ_BIT)
	gl.impl_NamedBufferStorage(resources.stage_validity, records * size_of(u32), nil, 0)
	return graphics.gl_succeeded("allocating adaptive RKC2 buffers")
}

@(private)
rkc2_resources_destroy :: proc(resources: ^RKC2_Resources) {
	programs := [?]u32 {
		resources.stage_program,
		resources.error_program,
		resources.adaptive_stage_program,
		resources.adaptive_error_program,
		resources.reduce_program,
	}
	for program in programs {
		if program != 0 do gl.DeleteProgram(program)
	}
	buffers := [3]u32{resources.reduction[0], resources.reduction[1], resources.stage_validity}
	if buffers != ([3]u32{}) do gl.DeleteBuffers(len(buffers), raw_data(&buffers))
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

// The interval h(rho_D + g) a degree may span. The adaptive cap and degree
// selection share this expression, so a capped step always finds a degree.
@(private)
rkc2_stable_length :: proc(degree: ^RKC2_Degree) -> f64 {
	return RKC2_REAL_MARGIN * degree.real_length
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
	ok = abs(pack.h_eff / h - 1) <= RKC2_PACK_TOLERANCE
	return
}

@(private)
rkc2_dispatch :: proc(sim: ^Reaction_Diffusion_Sim, barriers: u32) {
	groups_x := u32((sim.width_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	groups_y := u32((sim.height_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	gl.impl_DispatchCompute(groups_x, groups_y, 1)
	gl.impl_MemoryBarrier(barriers)
}

// Submits stages 2 through m of formulation C and the rounded reconstruction
// with a variant of the stage program, after stage 1 has written d_1 to
// scratch[0], issuing the barriers after each dispatch. Returns the scratch
// slots of d_m and the candidate, and the remaining dead slot.
@(private)
rkc2_submit_recurrence :: proc(
	sim: ^Reaction_Diffusion_Sim,
	program: u32,
	pack: ^RKC2_Pack,
	stages: int,
	barriers: u32,
) -> (
	increment, candidate, spare: int,
) {
	textures := &sim.storage
	gl.impl_UseProgram(program)
	gl.impl_ProgramUniform4f(program, i32(RKC2_Uniform.Model), sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_ProgramUniform1i(program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Second))
	gl.impl_BindTextureUnit(1, textures.current)
	gl.impl_BindTextureUnit(2, sim.rkc2.base_rhs)

	// The shader supplies literal zero at stage 2. The unused prev2 slot
	// becomes the stage 3 destination after the first rotation.
	prev2, prev, out := 2, 0, 1
	for j in 2 ..= stages {
		if j == 3 do gl.impl_ProgramUniform1i(program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Recurrence))
		if j >= 3 do gl.impl_BindTextureUnit(3, textures.scratch[prev2])
		gl.impl_BindTextureUnit(0, textures.scratch[prev])
		gl.impl_BindImageTexture(0, textures.scratch[out], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
		c := pack.stage[j]
		gl.impl_ProgramUniform4f(program, i32(RKC2_Uniform.Stage), c[0], c[1], c[2], c[3])
		rkc2_dispatch(sim, barriers)
		prev2, prev, out = prev, out, prev2
	}

	// The final increment and old concentration are live. The older
	// increment is dead and its slot receives the candidate.
	gl.impl_ProgramUniform1i(program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.Reconstruct))
	gl.impl_BindTextureUnit(0, textures.scratch[prev])
	gl.impl_BindImageTexture(0, textures.scratch[prev2], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	rkc2_dispatch(sim, barriers)
	return prev, prev2, out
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

	// The step replaces the state and overwrites the adaptive RHS cache.
	sim_invalidate_rkc2_after_state_replacement(sim)

	// Use raw entry points so the binding cannot consume a submission error.
	textures := &sim.storage
	current := textures.current
	for unit in 0 ..< 4 do gl.impl_BindSampler(u32(unit), sim.sampler)
	base_program := resources.error_program
	gl.impl_UseProgram(base_program)
	gl.impl_ProgramUniform4f(base_program, i32(RKC2_Error_Uniform.Model), sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_ProgramUniform1f(base_program, i32(RKC2_Error_Uniform.H1), pack.H1)
	gl.impl_BindTextureUnit(0, current)
	gl.impl_BindImageTexture(0, resources.base_rhs, 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	gl.impl_BindImageTexture(1, textures.scratch[0], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	rkc2_dispatch(sim, RKC2_FIELD_BARRIER)

	_, candidate, _ := rkc2_submit_recurrence(sim, resources.stage_program, &pack, stages, RKC2_FIELD_BARRIER)

	if !graphics.gl_succeeded("submitting fixed RKC2") do return .GL_Error
	textures.current, textures.scratch[candidate] = textures.scratch[candidate], current
	return .Submitted
}

// Discards the adaptive RHS cache, reaction statistics and proposal. Call it
// before replacing the current texture's contents outside this package, or
// immediately after an externally ordered GPU copy into it. State uploads and
// Euler and fixed steps invalidate the cache themselves.
sim_invalidate_rkc2_after_state_replacement :: proc(sim: ^Reaction_Diffusion_Sim) {
	sim.rkc2.controller.cache_valid = false
	sim.rkc2.controller.proposal_valid = false
}

// Advances an adaptive-capable simulation through accepted RKC2 steps from
// the caller's clock time to exactly boundary, finite and no earlier than
// time. The caller owns the clock: the current texture holds the state at
// time, and the next call continues from the returned time. Each attempted
// interval is at most max_dt > 0. Absolute tolerances must be positive normal
// values and the relative tolerance finite and nonnegative. Model coefficients
// must be finite and nonnegative.
//
// Reached_Boundary returns time = boundary, immediately when they are equal.
// Every other status returns the last accepted state and its time, after any
// accepted steps of this call; Invalid_Input issues no work. Each attempt
// waits for one scalar readback, and initializing the cached RHS and the
// timestep proposal waits for one more each. Changing the state or model
// reinitializes both, and changing tolerances the proposal.
@(require_results)
sim_integrate_rkc2_adaptive :: proc(
	sim: ^Reaction_Diffusion_Sim,
	time, boundary: f64,
	tolerances: RKC2_Tolerances,
	max_dt := math.INF_F64,
) -> (
	result: RKC2_Advance,
) {
	finite :: proc(x: f64) -> bool { return abs(x) <= max(f64) }

	result.time = time
	result.status = .Invalid_Input
	if sim == nil || sim.rkc2.reduce_program == 0 do return
	if !(finite(time) && finite(boundary) && boundary >= time && max_dt > 0) do return
	// Shader arithmetic may flush subnormal tolerances to zero weights.
	for atol in tolerances.atol {
		if !(atol >= math.F64_MIN && finite(atol)) do return
	}
	if !(tolerances.rtol >= 0 && finite(tolerances.rtol)) do return
	model := [4]f32{sim.D_A, sim.D_B, sim.f, sim.k}
	for value in model {
		if !(value >= 0 && value <= max(f32)) do return
	}

	result.status = .Reached_Boundary
	if boundary == time do return

	resources := &sim.rkc2
	controller := &resources.controller
	textures := &sim.storage
	work := &result.work
	N := f64(sim.N_logical)

	// Leave nothing cached from GPU work whose completion is in doubt.
	defer if result.status == .GL_Error do sim_invalidate_rkc2_after_state_replacement(sim)

	if transmute([4]u32)model != controller.model do sim_invalidate_rkc2_after_state_replacement(sim)
	if tolerances != controller.tolerances do controller.proposal_valid = false

	error_program := resources.adaptive_error_program
	for unit in 0 ..< 4 do gl.impl_BindSampler(u32(unit), sim.sampler)
	gl.impl_ProgramUniform4f(error_program, i32(RKC2_Error_Uniform.Model), sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_ProgramUniform2d(error_program, i32(RKC2_Error_Uniform.Atol), tolerances.atol[0], tolerances.atol[1])
	gl.impl_ProgramUniform1d(error_program, i32(RKC2_Error_Uniform.Rtol), tolerances.rtol)

	// Evaluate the full RHS of the accepted state and its reaction bounds,
	// and cache them only if valid.
	if !controller.cache_valid {
		gl.impl_UseProgram(error_program)
		gl.impl_ProgramUniform1i(error_program, i32(RKC2_Error_Uniform.Mode), i32(RKC2_Error_Mode.Base))
		gl.impl_BindTextureUnit(0, textures.current)
		gl.impl_BindImageTexture(0, resources.base_rhs, 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
		record, ok := rkc2_evaluate(sim, RKC2_FIELD_BARRIER, work)
		work.base_rhs_evaluations += 1
		if !ok {
			result.status = .GL_Error
			return
		}
		if !rkc2_record_valid(record) {
			result.status = .Invalid_Base
			return
		}

		// The exact largest decay rate of periodic diffusion is the nine-point
		// symbol 0.4(u + v) + 0.2uv - 1 at the least cosine of each dimension,
		// -1 when even and -cos(pi / n) when odd, times the larger diffusivity.
		least_cosine :: proc(n: int) -> f64 { return -1 if n % 2 == 0 else -math.cos(math.PI / f64(n)) }
		u, v := least_cosine(sim.width_logical), least_cosine(sim.height_logical)
		symbol := 0.4 * (u + v) + 0.2 * u * v - 1
		controller^ = {
			cache_valid      = true,
			model            = transmute([4]u32)model,
			diffusion_radius = -symbol * f64(max(sim.D_A, sim.D_B)),
			g                = math.sqrt(f64(record.g_squared)),
			omega            = f64(record.omega),
			nonzero_rhs      = .Nonzero_RHS in record.flags,
		}
	}

	// Size the first attempt from the curvature probe p * ΔF(fp32(p) F0).
	if !controller.proposal_valid {
		cap, rho := rkc2_limit(resources, max_dt)
		p := min(boundary - time, max_dt, 1 / rho)
		// The shader would flush a subnormal probe increment to zero.
		probe_scale := f32(p)
		if !(probe_scale >= math.F32_MIN && probe_scale <= max(f32)) {
			result.status = .Coefficient_Resolution
			return
		}

		gl.impl_UseProgram(error_program)
		gl.impl_ProgramUniform1i(error_program, i32(RKC2_Error_Uniform.Mode), i32(RKC2_Error_Mode.Probe))
		gl.impl_ProgramUniform1f(error_program, i32(RKC2_Error_Uniform.Probe_Scale), probe_scale)
		gl.impl_ProgramUniform1d(error_program, i32(RKC2_Error_Uniform.Probe_Interval), p)
		gl.impl_BindTextureUnit(0, resources.base_rhs)
		gl.impl_BindTextureUnit(1, textures.current)
		record, ok := rkc2_evaluate(sim, 0, work)
		work.startup_rhs_differences += 1
		if !ok {
			result.status = .GL_Error
			return
		}
		probe_error := rkc2_score(record.error_squared_sum, record.error_max, N)
		if !rkc2_record_valid(record) || !finite(probe_error) {
			result.status = .Invalid_Startup
			return
		}

		if probe_error == 0 {
			controller.proposal = cap if finite(cap) else boundary - time
		} else {
			controller.proposal = min(cap, RKC2_PROBE_FACTOR * p / math.sqrt(probe_error))
		}
		controller.proposal_valid = true
		controller.tolerances = tolerances
	}

	for result.time < boundary {
		// Attempts from one accepted state, until acceptance or failure.
		failures := 0
		grew_to_escape_stall := false
		for {
			if failures == RKC2_MAX_FAILURES {
				result.status = .Retry_Limit
				return
			}

			// Take the natural step, or finish at the boundary within it. A
			// remainder of less than 1.1 natural steps is split evenly rather
			// than leaving a small fragment. Round the clock inward.
			cap, rho := rkc2_limit(resources, max_dt)
			natural := min(controller.proposal, cap)
			remaining := boundary - result.time
			shortened := remaining <= natural
			target := boundary
			if !shortened {
				wanted := natural
				if remaining < RKC2_SPLIT_RANGE * natural {
					wanted = remaining / 2
					shortened = true
				}
				target = result.time + wanted
				if target - result.time > wanted do target = math.nextafter(target, result.time)
			}
			h := target - result.time
			if !(target > result.time && h > 0) {
				result.status = .Time_Resolution
				return
			}

			stages := RKC2_MIN_STAGES
			for stages < RKC2_MAX_STAGES &&
			    h * rho > rkc2_stable_length(&resources.coefficients[stages - RKC2_MIN_STAGES]) {
				stages += 1
			}
			degree := &resources.coefficients[stages - RKC2_MIN_STAGES]
			assert(h * rho <= rkc2_stable_length(degree))

			// The endpoint estimate needs normal FP32 and FP64 scales too.
			pack, packed := rkc2_pack(degree, h, stages)
			slope_scale := f32(0.4 * pack.h_eff)
			curvature_scale := h * h * h * degree.error_correction
			if !packed ||
			   !(slope_scale >= math.F32_MIN && slope_scale <= max(f32)) ||
			   !finite(curvature_scale) ||
			   (curvature_scale != 0 && abs(curvature_scale) < math.F64_MIN) {
				result.status = .Coefficient_Resolution
				return
			}

			record, candidate, spare, ok := rkc2_attempt(sim, &pack, stages, slope_scale, curvature_scale, work)
			work.total_stages += stages
			work.max_stages = max(work.max_stages, stages)
			work.stage_rhs_differences += stages - 1
			work.endpoint_rhs_evaluations += 1
			if !ok {
				result.status = .GL_Error
				return
			}

			// Test validity before using the scores.
			error := rkc2_score(record.error_squared_sum, record.error_max, N)
			rounding := rkc2_score(record.rounding_squared_sum, record.rounding_max, N)
			if !rkc2_record_valid(record) || !finite(error) || !finite(rounding) {
				work.rejected_attempts += 1
				failures += 1
				controller.proposal = RKC2_INVALID_SHRINK * h
				continue
			}
			// Shrinking cannot resolve a tolerance below FP32 storage resolution.
			if rounding > 1 {
				work.rejected_attempts += 1
				result.status = .Concentration_Resolution
				return
			}
			if error > 1 {
				work.rejected_attempts += 1
				failures += 1
				controller.proposal = h * max(RKC2_MIN_FACTOR, RKC2_SAFETY / math.cbrt(error))
				continue
			}
			// A nonzero slope that changes no concentration has stalled below
			// FP32 resolution. Allow one bounded growth retry to move it.
			if .Changed not_in record.flags && controller.nonzero_rhs {
				work.rejected_attempts += 1
				larger := min(cap, remaining)
				if grew_to_escape_stall || larger <= h {
					result.status = .Concentration_Resolution
					return
				}
				grew_to_escape_stall = true
				failures += 1
				controller.proposal = larger
				continue
			}

			// Commit the candidate and its RHS together by swapping names.
			accepted_state, accepted_rhs := textures.current, resources.base_rhs
			textures.current, resources.base_rhs = textures.scratch[candidate], textures.scratch[spare]
			textures.scratch[candidate], textures.scratch[spare] = accepted_state, accepted_rhs
			controller.g = math.sqrt(f64(record.g_squared))
			controller.omega = f64(record.omega)
			controller.nonzero_rhs = .Nonzero_RHS in record.flags
			result.time = target
			result.advanced = result.time - time
			work.accepted_steps += 1

			// Proportional cubic prediction. A shortened step keeps the natural
			// scale when the prediction would grow it, and no step grows right
			// after a rejection from the same state.
			factor := RKC2_MAX_GROWTH
			if error > 0 do factor = clamp(RKC2_SAFETY / math.cbrt(error), RKC2_MIN_FACTOR, RKC2_MAX_GROWTH)
			controller.proposal = h * factor
			if shortened && controller.proposal >= h do controller.proposal = max(controller.proposal, natural)
			if failures > 0 do controller.proposal = min(controller.proposal, h)
			break
		}
	}
	return
}

// The attempt cap and the bound rho = rho_D + g on the accepted state's
// frozen spectral radius. The cap combines the caller's limit, the real-axis
// margin of the largest degree, rounded inward, and the provisional reaction
// time scale 1 / omega.
@(private)
rkc2_limit :: proc(resources: ^RKC2_Resources, max_dt: f64) -> (cap, rho: f64) {
	controller := &resources.controller
	rho = controller.diffusion_radius + controller.g

	real_cap := math.INF_F64
	if rho > 0 {
		bound := rkc2_stable_length(&resources.coefficients[RKC2_MAX_STAGES - RKC2_MIN_STAGES])
		real_cap = bound / rho
		for real_cap * rho > bound do real_cap = math.nextafter(real_cap, 0)
	}
	reaction_cap := math.INF_F64 if controller.omega == 0 else 1 / controller.omega
	return min(max_dt, real_cap, reaction_cap), rho
}

// The Phase 1C score max(R_A, R_B, M_A / 4, M_B / 4) of one normalized
// quantity, from its per-field sums of squares and maxima over N cells.
@(private)
rkc2_score :: proc(squared_sum, maximum: [2]f32, N: f64) -> f64 {
	rms_A := math.sqrt(f64(squared_sum[0]) / N)
	rms_B := math.sqrt(f64(squared_sum[1]) / N)
	return max(rms_A, rms_B, f64(maximum[0]) / RKC2_POINTWISE_ALLOWANCE, f64(maximum[1]) / RKC2_POINTWISE_ALLOWANCE)
}

// Rechecks a returned record on the host: no invalid flag, and finite
// nonnegative sums and maxima.
@(private)
rkc2_record_valid :: proc(record: RKC2_Record) -> bool {
	if record.flags & RKC2_INVALID != {} do return false
	pairs := [?][2]f32 {
		record.error_squared_sum,
		record.error_max,
		record.rounding_squared_sum,
		record.rounding_max,
		{record.g_squared, record.omega},
	}
	for pair in pairs {
		for value in pair {
			if !(value >= 0 && value <= max(f32)) do return false
		}
	}
	return true
}

// Submits one adaptive attempt from the accepted state and RHS, which it only
// reads: stages 1 through m with validity monitoring, the rounded candidate,
// and the endpoint evaluation, which writes the candidate's full RHS to the
// spare scratch slot. Returns the decision record and the scratch slots of the
// candidate and its RHS.
@(private)
rkc2_attempt :: proc(
	sim: ^Reaction_Diffusion_Sim,
	pack: ^RKC2_Pack,
	stages: int,
	slope_scale: f32,
	curvature_scale: f64,
	work: ^RKC2_Work,
) -> (
	record: RKC2_Record,
	candidate, spare: int,
	ok: bool,
) {
	resources := &sim.rkc2
	textures := &sim.storage

	// Stage passes also publish the validity slots to later passes, and
	// order the next attempt's stage 1 after the endpoint has read them.
	stage_barrier := u32(RKC2_FIELD_BARRIER | gl.SHADER_STORAGE_BARRIER_BIT)
	stage_program := resources.adaptive_stage_program
	gl.impl_UseProgram(stage_program)
	gl.impl_ProgramUniform1i(stage_program, i32(RKC2_Uniform.Mode), i32(RKC2_Mode.First))
	gl.impl_ProgramUniform1f(stage_program, i32(RKC2_Uniform.H1), pack.H1)
	gl.impl_BindTextureUnit(0, resources.base_rhs)
	gl.impl_BindTextureUnit(1, textures.current)
	gl.impl_BindImageTexture(0, textures.scratch[0], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	gl.impl_BindBufferBase(gl.SHADER_STORAGE_BUFFER, RKC2_STAGE_VALIDITY_BINDING, resources.stage_validity)
	rkc2_dispatch(sim, stage_barrier)

	increment: int
	increment, candidate, spare = rkc2_submit_recurrence(sim, stage_program, pack, stages, stage_barrier)
	work.dispatches += stages + 1

	error_program := resources.adaptive_error_program
	gl.impl_UseProgram(error_program)
	gl.impl_ProgramUniform1i(error_program, i32(RKC2_Error_Uniform.Mode), i32(RKC2_Error_Mode.Endpoint))
	gl.impl_ProgramUniform1f(error_program, i32(RKC2_Error_Uniform.Slope_Scale), slope_scale)
	gl.impl_ProgramUniform1d(error_program, i32(RKC2_Error_Uniform.Curvature_Scale), curvature_scale)
	gl.impl_BindTextureUnit(0, textures.scratch[candidate])
	gl.impl_BindTextureUnit(1, textures.current)
	gl.impl_BindTextureUnit(2, resources.base_rhs)
	gl.impl_BindTextureUnit(3, textures.scratch[increment])
	gl.impl_BindImageTexture(0, textures.scratch[spare], 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	record, ok = rkc2_evaluate(sim, RKC2_FIELD_BARRIER, work)
	return
}

// Dispatches the adaptive error program over the grid with its mode, uniforms
// and field bindings set, merges the workgroup records to one and reads it,
// waiting for the GPU. A pass that writes a field passes the field barrier.
// Returns false on a GL error, a null mapping or a failed unmap.
@(private)
rkc2_evaluate :: proc(
	sim: ^Reaction_Diffusion_Sim,
	field_barrier: u32,
	work: ^RKC2_Work,
) -> (
	record: RKC2_Record,
	ok: bool,
) {
	resources := &sim.rkc2
	groups_x := u32((sim.width_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	groups_y := u32((sim.height_logical + RKC2_WORKGROUP_SIZE - 1) / RKC2_WORKGROUP_SIZE)
	records := groups_x * groups_y

	// The storage barrier publishes each level's records to the next and
	// orders its reuse of the buffers. A single record is final and must also
	// be visible to the mapping below.
	gl.impl_BindBufferBase(gl.SHADER_STORAGE_BUFFER, RKC2_RECORD_BINDING, resources.reduction[0])
	gl.impl_BindBufferBase(gl.SHADER_STORAGE_BUFFER, RKC2_STAGE_VALIDITY_BINDING, resources.stage_validity)
	gl.impl_DispatchCompute(groups_x, groups_y, 1)
	final_barrier := u32(gl.BUFFER_UPDATE_BARRIER_BIT) if records == 1 else 0
	gl.impl_MemoryBarrier(field_barrier | gl.SHADER_STORAGE_BARRIER_BIT | final_barrier)
	work.dispatches += 1

	source := 0
	if records > 1 do gl.impl_UseProgram(resources.reduce_program)
	for records > 1 {
		groups := (records + RKC2_REDUCE_WORKGROUP_SIZE - 1) / RKC2_REDUCE_WORKGROUP_SIZE
		gl.impl_ProgramUniform1ui(resources.reduce_program, 0, records)
		gl.impl_BindBufferBase(gl.SHADER_STORAGE_BUFFER, 0, resources.reduction[source])
		gl.impl_BindBufferBase(gl.SHADER_STORAGE_BUFFER, 1, resources.reduction[1 - source])
		gl.impl_DispatchCompute(groups, 1, 1)
		final_barrier = u32(gl.BUFFER_UPDATE_BARRIER_BIT) if groups == 1 else 0
		gl.impl_MemoryBarrier(gl.SHADER_STORAGE_BARRIER_BIT | final_barrier)
		work.dispatches += 1
		records = groups
		source = 1 - source
	}
	if !graphics.gl_succeeded("submitting an adaptive RKC2 evaluation") do return

	// Mapping waits for the reduction to complete.
	buffer := resources.reduction[source]
	mapped := gl.impl_MapNamedBufferRange(buffer, 0, size_of(RKC2_Record), gl.MAP_READ_BIT)
	work.scalar_waits += 1
	if mapped == nil {
		_ = graphics.gl_succeeded("mapping the adaptive RKC2 decision record")
		return
	}
	record = (^RKC2_Record)(mapped)^
	if !gl.impl_UnmapNamedBuffer(buffer) {
		fmt.eprintln("The adaptive RKC2 decision record became undefined while mapped")
		return
	}
	ok = graphics.gl_succeeded("reading the adaptive RKC2 decision record")
	return
}
