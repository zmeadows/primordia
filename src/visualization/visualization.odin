package visualization

import "core:math"

import "primordia:graphics"
import "primordia:rds"
import rds_gpu "primordia:rds/gpu"

import gl "vendor:OpenGL"

Observable :: enum i32 {
	Concentration,
	Deviation,
	Rate,
	Activity,
	Total_Rate,
	Curvature,
	Shape_Index,
}

Species :: enum i32 {
	A,
	B,
}

Reference :: enum {
	Explicit,
	Trivial_Equilibrium,
	Higher_B_Equilibrium,
	Lower_B_Equilibrium,
}

Transform :: enum i32 {
	Linear,
	Logarithmic,
	Asinh,
}

Normalization :: struct {
	transform:    Transform,
	lower, upper: f32,
}

Sampling :: enum i32 {
	Automatic = 0,
	X1        = 1,
	X2        = 2,
	X4        = 4,
}

// Linear limits describe a window for unsigned observables and ±upper for
// signed observables. Log limits are a hard magnitude floor and ceiling.
// Asinh uses lower as its soft knee and upper as its magnitude ceiling.
Configuration :: struct {
	observable:          Observable,
	species:             Species,
	reference:           Reference,
	explicit_reference:  f64,
	normalization:       Normalization,
	gradient_midpoint:   f32, // concentration/cell
	curvedness_midpoint: f32, // concentration/cell²
}

default_normalization :: proc(observable: Observable, transform: Transform) -> Normalization {
	upper: f32 = 1
	floor: f32 = 1e-3
	knee: f32 = 1e-3
	switch observable {
	case .Concentration, .Shape_Index, .Curvature:
	case .Deviation:
		upper, floor, knee = .01, 1e-5, 1e-5
	case .Rate, .Activity, .Total_Rate:
		upper, floor, knee = .01, 1e-7, 1e-6
	}
	switch transform {
	case .Linear:
		return {transform, 0, upper}
	case .Logarithmic:
		return {transform, floor, upper}
	case .Asinh:
		return {transform, knee, upper}
	}
	return {}
}

initial_transform :: proc(observable: Observable) -> Transform {
	switch observable {
	case .Concentration, .Shape_Index:
		return .Linear
	case .Rate, .Total_Rate:
		return .Asinh
	case .Activity, .Curvature, .Deviation:
		return .Logarithmic
	}
	return .Linear
}

// Naturally unsigned observables normalize a window of values. Signed
// observables normalize magnitude and preserve sign.
is_unsigned :: proc(observable: Observable) -> bool {
	return observable == .Concentration || observable == .Activity
}

// Activity and total rate combine both species.
uses_species :: proc(observable: Observable) -> bool {
	return observable != .Activity && observable != .Total_Rate
}

// The FP64 concentration of the selected species at the selected reference.
// The shader receives it split into FP32 parts, so it must lie within the
// FP32 range. An equilibrium that does not exist for the rates is a problem
// until the rates change.
reference_concentration :: proc(config: Configuration, rates: rds.Feed_Kill_Rates) -> (value: f64, problem: cstring) {
	switch config.reference {
	case .Explicit:
		value = config.explicit_reference
	case .Trivial_Equilibrium:
		value = 1 if config.species == .A else 0
	case .Higher_B_Equilibrium, .Lower_B_Equilibrium:
		A, B, exists := rds.nontrivial_equilibrium(rates, config.reference == .Higher_B_Equilibrium)
		if !exists do return 0, "The selected homogeneous equilibrium does not exist for the current f and k."
		value = A if config.species == .A else B
	case:
		return 0, "Select a reference concentration or a specific equilibrium."
	}
	if !(-math.F32_MAX <= value && value <= math.F32_MAX) {
		return 0, "The reference concentration must lie within ±3.4028235e38, the FP32 range."
	}
	return value, nil
}

// A geometric confidence midpoint is the gradient magnitude or curvedness at
// which confidence is one half.
validate_confidence_midpoint :: proc(midpoint: f32) -> (problem: cstring) {
	if !(math.F32_MIN <= midpoint && midpoint <= math.F32_MAX) {
		return "The midpoint must be finite and at least 1.1754944e-38, the smallest normal FP32 value."
	}
	return nil
}

Viewport :: struct {
	origin, size: [2]i32, // lower-left origin in framebuffer pixels
}

fit_viewport :: proc(region: Viewport, dims: [2]int) -> Viewport {
	if region.size.x <= 0 || region.size.y <= 0 do return {}
	scale := min(f64(region.size.x) / f64(dims.x), f64(region.size.y) / f64(dims.y))
	size := [2]i32 {
		clamp(i32(math.round(f64(dims.x) * scale)), 1, region.size.x),
		clamp(i32(math.round(f64(dims.y) * scale)), 1, region.size.y),
	}
	return {region.origin + (region.size - size) / 2, size}
}

// Simulation coordinates in cell units, with (0, 0) at the upper-left
// domain edge and the first native cell centered at (0.5, 0.5).
Visible_Region :: struct {
	origin, size: [2]f64,
}

// Owns the sample field and its GL resources. Keep the context current
// throughout its lifetime. Samples are row-major, with row zero at the top.
// Valid RG32F samples store signal in [-1, 1] (unsigned: [0, 1]) and
// confidence in [0, 1]. Invalid samples store (0, -1). Valid confidence
// can underflow to zero even when the signal is also zero.
Engine :: struct {
	compute, vertex_array, sampler: u32,
	scientific:                     Scientific_Renderer,
	max_texture_size:               i32,
	field:                          u32,
	field_size:                     [2]i32,
	field_valid:                    bool,
	sample_factor:                  i32,
	generated_config:               Configuration,
	generated_sampling:             Sampling,
	generated_region:               Visible_Region,
}

@(require_results)
create :: proc() -> (result: Engine, ok: bool) {
	engine: Engine
	engine.compute = graphics.compute_program_create(#load("field.comp", string))
	defer if !ok do destroy(&engine)
	if engine.compute == 0 do return {}, false

	gl.impl_CreateVertexArrays(1, &engine.vertex_array)
	gl.impl_CreateSamplers(1, &engine.sampler)
	gl.impl_SamplerParameteri(engine.sampler, gl.TEXTURE_MIN_FILTER, gl.NEAREST)
	gl.impl_SamplerParameteri(engine.sampler, gl.TEXTURE_MAG_FILTER, gl.NEAREST)
	gl.impl_SamplerParameteri(engine.sampler, gl.TEXTURE_WRAP_S, gl.REPEAT)
	gl.impl_SamplerParameteri(engine.sampler, gl.TEXTURE_WRAP_T, gl.REPEAT)
	gl.impl_GetIntegerv(gl.MAX_TEXTURE_SIZE, &engine.max_texture_size)
	if !graphics.gl_succeeded("creating visualization resources") {
		return {}, false
	}
	if !scientific_create(&engine.scientific) do return {}, false
	return engine, true
}

destroy :: proc(engine: ^Engine) {
	if engine.field != 0 do gl.DeleteTextures(1, &engine.field)
	if engine.sampler != 0 do gl.DeleteSamplers(1, &engine.sampler)
	if engine.vertex_array != 0 do gl.DeleteVertexArrays(1, &engine.vertex_array)
	if engine.compute != 0 do gl.DeleteProgram(engine.compute)
	scientific_destroy(&engine.scientific)
	engine^ = {}
}

// Call when the simulation is replaced or advanced, including a batch that
// returns to the same texture name. The view and configuration are checked
// by update.
invalidate :: proc(engine: ^Engine) {
	engine.field_valid = false
}

@(private)
automatic_factor :: proc(observable: Observable, pixel_size: [2]i32, visible_size: [2]f64) -> i32 {
	pixels_per_cell := min(f64(pixel_size.x) / visible_size.x, f64(pixel_size.y) / visible_size.y)
	if pixels_per_cell < 0.5 do return 4
	if pixels_per_cell < 1.25 do return 2
	if (observable == .Curvature || observable == .Shape_Index) && pixels_per_cell < 2 do return 2
	return 1
}

// The span of the transformed limits that the shader divides by, or the
// reason the limits cannot normalize the observable.
normalization_span :: proc(observable: Observable, n: Normalization) -> (span: f32, problem: cstring) {
	if math.is_nan(n.lower) || math.is_inf(n.lower) || math.is_nan(n.upper) || math.is_inf(n.upper) {
		return 0, "Normalization limits must be finite."
	}

	lower, upper := f64(n.lower), f64(n.upper)
	switch n.transform {
	case .Linear:
		if is_unsigned(observable) {
			if upper <= lower do return 0, "The maximum must exceed the minimum."
			if upper - lower > math.F32_MAX do return 0, "The range from minimum to maximum exceeds the FP32 range."
			span = f32(upper - lower)
		} else {
			span = n.upper
			if span < math.F32_MIN {
				return 0, "The magnitude limit must be at least 1.1754944e-38, the smallest normal FP32 value."
			}
		}
	case .Logarithmic:
		if n.lower < math.F32_MIN do return 0, "The floor must be at least 1.1754944e-38, the smallest normal FP32 value."
		if n.upper <= n.lower do return 0, "The ceiling must exceed the floor."
		span = f32(math.log1p((upper - lower) / lower) / math.LN2)
	case .Asinh:
		if n.lower < math.F32_MIN {
			return 0, "The soft knee must be at least 1.1754944e-38, the smallest normal FP32 value."
		}
		if n.upper < math.F32_MIN do return 0, "The ceiling must be at least 1.1754944e-38, the smallest normal FP32 value."
		// The shader uses the normalized linear limit when the entire range
		// is close to zero relative to the knee.
		span = max(math.F32_MIN, f32(math.asinh(upper / lower)))
	case:
		return 0, "Invalid normalization transform."
	}
	if !(span >= math.F32_MIN && span <= math.F32_MAX) do return 0, "The normalization range is too narrow for FP32."
	return span, nil
}

// The uniforms a configuration gives the field shader.
@(private)
Field_Parameters :: struct {
	span, midpoint: f32,
	reference:      [2]f32, // FP32 high and low parts of the FP64 reference
}

// The field shader's parameters for a configuration, or the reason it cannot
// generate a field. The canonical rates resolve equilibrium references.
@(private)
field_parameters :: proc(
	config: Configuration,
	rates: rds.Feed_Kill_Rates,
) -> (
	parameters: Field_Parameters,
	problem: cstring,
) {
	if config.observable < min(Observable) ||
	   config.observable > max(Observable) ||
	   (config.species != .A && config.species != .B) {
		return {}, "Invalid mathematical observable."
	}
	parameters.span, problem = normalization_span(config.observable, config.normalization)
	if problem != nil do return {}, problem

	parameters.midpoint = 1
	#partial switch config.observable {
	case .Curvature:
		parameters.midpoint = config.gradient_midpoint
	case .Shape_Index:
		parameters.midpoint = config.curvedness_midpoint
	case:
	}
	problem = validate_confidence_midpoint(parameters.midpoint)
	if problem != nil do return {}, problem

	if config.observable == .Deviation {
		value: f64
		value, problem = reference_concentration(config, rates)
		if problem != nil do return {}, problem
		parameters.reference = {f32(value), f32(value - f64(f32(value)))}
	}
	return parameters, nil
}

@(private)
release_field :: proc(engine: ^Engine) -> bool {
	field := engine.field
	engine.field, engine.field_size, engine.field_valid = 0, {}, false
	if field == 0 do return true
	gl.impl_DeleteTextures(1, &field)
	return graphics.gl_succeeded("releasing the visualization field")
}

@(private)
ensure_field :: proc(engine: ^Engine, size: [2]i32) -> cstring {
	if engine.field_size != size {
		// Delete before allocating to avoid retaining alternative sample grids.
		// GL keeps storage alive while already submitted work is using it.
		if !release_field(engine) do return "Could not release the previous field."
		engine.field_size = size
		gl.impl_CreateTextures(gl.TEXTURE_2D, 1, &engine.field)
		if engine.field != 0 do gl.impl_TextureStorage2D(engine.field, 1, gl.RG32F, size.x, size.y)
		if !graphics.gl_succeeded("allocating the visualization field") {
			if engine.field != 0 do gl.DeleteTextures(1, &engine.field)
			engine.field = 0
		}
	}
	// Retry a failed allocation when the requested sample dimensions change.
	if engine.field == 0 do return "Could not allocate the visualization field."
	return nil
}

// Generate the requested field from the borrowed, current state of sim.
// A positive viewport requires a live simulation, its canonical rates and
// a positive region within the simulation domain.
// The integrator's barrier already exposes the texture to fetches. A zero
// viewport releases the field and skips dispatch. Errors leave no drawable field.
update :: proc(
	engine: ^Engine,
	sim: ^rds_gpu.Reaction_Diffusion_Sim,
	rates: rds.Feed_Kill_Rates,
	pixel_size: [2]i32,
	region: Visible_Region,
	config: Configuration,
	sampling: Sampling,
) -> cstring {
	if pixel_size.x <= 0 || pixel_size.y <= 0 {
		if !release_field(engine) do return "Could not release the visualization field."
		return nil
	}

	texture := rds_gpu.sim_current_texture(sim)
	if texture == 0 {
		invalidate(engine)
		return "No valid simulation to visualize."
	}

	factor := i32(sampling)
	switch sampling {
	case .Automatic:
		factor = automatic_factor(config.observable, pixel_size, region.size)
		for factor > 1 && max(pixel_size.x, pixel_size.y) > engine.max_texture_size / factor {
			factor /= 2
		}
	case .X1, .X2, .X4:
	case:
		engine.field_valid = false
		return "Invalid visualization sample factor."
	}

	if max(pixel_size.x, pixel_size.y) > engine.max_texture_size / factor {
		_ = release_field(engine)
		return "Visualization exceeds the OpenGL texture size limit."
	}
	size := pixel_size * factor
	if engine.field_valid &&
	   engine.field_size == size &&
	   engine.sample_factor == factor &&
	   engine.generated_config == config &&
	   engine.generated_sampling == sampling &&
	   engine.generated_region == region {
		return nil
	}
	engine.field_valid = false

	parameters, problem := field_parameters(config, rates)
	if problem != nil do return problem

	if problem = ensure_field(engine, size); problem != nil do return problem

	program := engine.compute
	gl.impl_UseProgram(program)
	gl.impl_Uniform1i(0, i32(config.observable))
	gl.impl_Uniform1i(1, i32(config.species))
	gl.impl_Uniform1i(2, i32(config.normalization.transform))
	gl.impl_Uniform3f(3, config.normalization.lower, config.normalization.upper, parameters.span)
	gl.impl_Uniform1f(4, parameters.midpoint)
	gl.impl_Uniform4f(5, sim.D_A, sim.D_B, sim.f, sim.k)
	gl.impl_Uniform2f(6, parameters.reference.x, parameters.reference.y)
	// Round the coordinate scale once. In particular, a native-resolution
	// axis must have scale exactly one, independent of shader division.
	gl.impl_Uniform2f(7, f32(region.size.x / f64(size.x)), f32(region.size.y / f64(size.y)))
	// Keep the integer translation out of the interpolation fraction. Near
	// the far edge of a large grid, FP32 absolute coordinates would quantize
	// sub-cell views. The full-domain mapping still uses zero and -0.5.
	origin_cell := [2]i32{i32(region.origin.x), i32(region.origin.y)}
	offset := region.origin - [2]f64{f64(origin_cell.x), f64(origin_cell.y)} - 0.5
	gl.impl_Uniform2i(8, origin_cell.x, origin_cell.y)
	gl.impl_Uniform2f(9, f32(offset.x), f32(offset.y))

	// The image barrier orders earlier rendering reads before overwriting
	// the field. The post-dispatch barrier exposes the field to the draw and
	// orders the state fetches before the integrator can recycle that texture.
	gl.impl_MemoryBarrier(gl.SHADER_IMAGE_ACCESS_BARRIER_BIT)
	gl.impl_BindTextureUnit(0, texture)
	gl.impl_BindSampler(0, engine.sampler)
	gl.impl_BindImageTexture(0, engine.field, 0, false, 0, gl.WRITE_ONLY, gl.RG32F)
	// A failed image bind could otherwise direct stores into another owner's texture.
	if !graphics.gl_succeeded("binding the visualization field") do return "Could not prepare the visualization field."
	WORKGROUP_SIZE :: 16
	groups := (size + WORKGROUP_SIZE - 1) / WORKGROUP_SIZE
	gl.impl_DispatchCompute(u32(groups.x), u32(groups.y), 1)
	gl.impl_MemoryBarrier(gl.TEXTURE_FETCH_BARRIER_BIT | gl.SHADER_IMAGE_ACCESS_BARRIER_BIT)

	if !graphics.gl_succeeded("generating the visualization field") do return "Could not generate the visualization field."

	engine.sample_factor = factor
	engine.generated_config = config
	engine.generated_sampling = sampling
	engine.generated_region = region
	engine.field_valid = true
	return nil
}

// Draw into the bound framebuffer with GL_FRAMEBUFFER_SRGB disabled.
// The fragment shader resolves linear-light samples and encodes to sRGB.
// Artistic dimensions given in pixels, such as contour thickness, describe the
// interactive view. pixel_scale converts them to the bound framebuffer's
// pixels: 1 when drawing the interactive view, larger for a higher-resolution
// rendering of the same composition.
// Returns true only for a submitted draw. Skip empty interactive viewports at the caller.
@(require_results)
draw :: proc(engine: ^Engine, viewport: Viewport, artistic: Artistic_Settings, pixel_scale: f32) -> bool {
	if !engine.field_valid || viewport.size != engine.field_size / engine.sample_factor do return false

	gl.impl_Viewport(viewport.origin.x, viewport.origin.y, viewport.size.x, viewport.size.y)
	gl.impl_BindVertexArray(engine.vertex_array)
	gl.impl_BindTextureUnit(0, engine.field)
	gl.impl_BindSampler(0, engine.sampler)
	switch artistic.shader {
	case .Scientific:
		return scientific_draw(
			&engine.scientific,
			artistic.scientific,
			engine.generated_config.observable,
			viewport.origin,
			engine.sample_factor,
			pixel_scale,
		)
	}
	return false
}
