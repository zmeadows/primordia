package rds

import "base:intrinsics"
import "core:math"

Diffusion_Parameters :: struct {
	r: f64,
	s: f64,
}

@(private)
valid_nonnegative_parameter :: proc(value: f64) -> bool {
	// The floating-point environment treats subnormals as zero in comparisons.
	magnitude := transmute(u64)value & (1 << 63 - 1)
	if 0 < magnitude && magnitude < transmute(u64)f64(math.F64_MIN) do return false
	return 0 <= value && value <= max(f64)
}

@(require_results)
extract_diffusion_params :: proc(params: Diffusion_Parameters) -> (D_A, D_B: f64, ok: bool) {
	r, s := params.r, params.s
	if !(math.F64_MIN <= r && r <= max(f64)) || !valid_nonnegative_parameter(s) do return 0, 0, false

	D_A = s * s
	D_B = D_A / r
	if !(D_A <= max(f64) && D_B <= max(f64)) do return 0, 0, false
	if s > 0 && (D_A < math.F64_MIN || D_B < math.F64_MIN) do return 0, 0, false
	return D_A, D_B, true
}

Feed_Kill_Rates :: struct {
	f: f64, // feed rate
	k: f64, // kill rate
}

@(require_results)
extract_feed_kill_rates :: proc(rates: Feed_Kill_Rates) -> (f, k: f64, ok: bool) {
	f, k = rates.f, rates.k
	if !valid_nonnegative_parameter(f) || !valid_nonnegative_parameter(k) || f + k > max(f64) do return 0, 0, false
	return f, k, true
}

// The lower-A, higher-B branch can itself be unstable.
blue_equilibrium :: proc(rates: Feed_Kill_Rates) -> (A, B: f64, ok: bool) {
	return nontrivial_equilibrium(rates, higher_B = true)
}

// Both branches satisfy A B = f+k. They coincide at the fold.
nontrivial_equilibrium :: proc(rates: Feed_Kill_Rates, higher_B: bool) -> (A, B: f64, ok: bool) {
	f, k := extract_feed_kill_rates(rates) or_return
	if f == 0 do return 0, 0, false

	loss := f + k
	// loss/f is at least one, so a valid z never needs a subnormal square.
	// Overflow in the ratio or product already implies z > 1/4.
	z := loss * (loss / f)
	discriminant := 1 - 4 * z
	if 1.0 / 8 <= z && z <= 1.0 / 2 {
		// When 4*z is within a factor of two of one, form (f - (2*loss)^2)/f
		// at a common binary scale so the residual stays normal even for tiny f.
		// Recover the roundoff of f+k before subtracting the square.
		loss_error := min(f, k) - (loss - max(f, k))
		fraction, exponent := math.frexp(loss)
		p := 2 * fraction
		tail := math.ldexp(loss_error, 1 - exponent)
		scaled_f := math.ldexp(f, -2 * exponent)
		difference := intrinsics.fused_mul_add(-p, p, scaled_f)
		difference = intrinsics.fused_mul_add(-2 * p, tail, difference) - tail * tail
		discriminant = difference / scaled_f
	}
	if !(0 <= discriminant && discriminant <= 1) do return 0, 0, false

	root := math.sqrt(discriminant)
	// Rationalize the smaller root to avoid cancellation as z approaches zero.
	A = 2 * z / (1 + root) if higher_B else (1 + root) / 2
	if A == 0 do return 0, 0, false
	B = loss / A
	if !valid_concentration(A) || !valid_concentration(B) do return 0, 0, false
	return A, B, true
}

Reaction_Diffusion_Settings :: struct #all_or_none {
	diffusion: Diffusion_Parameters,
	fk:        Feed_Kill_Rates,
	init:      InitCond_Apply_Fn,
	dims:      [2]int,
	seed:      u64,
}

// The periodic stencil needs at least three cells per axis, and logical
// cell indices and counts must fit in int.
@(require_results)
valid_grid_dimensions :: proc(dims: [2]int) -> bool {
	width, height := dims[0], dims[1]
	return width >= 3 && height >= 3 && width <= max(int) / height
}
