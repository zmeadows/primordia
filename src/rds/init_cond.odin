package rds

import "core:math"
import "core:math/rand"
@(require) import "core:slice"

import cmn "primordia:common"

// Both slices contain w * h elements in row-major order. On success,
// an initializer must assign every element. Discard both slices on failure.
InitCond_Apply_Fn :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> bool

@(require_results)
apply_initial_condition :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	dims := cmn.extract_dimensions(settings.dims) or_return
	N := dims[0] * dims[1]
	if len(A) != N || len(B) != N || settings.init == nil do return false

	if !settings.init(settings, A, B) do return false
	for Ai, i in A {
		if !valid_concentration(Ai) || !valid_concentration(B[i]) do return false
	}
	return true
}

@(private)
valid_concentration :: #force_inline proc(value: f64) -> bool {
	// Preserve the [0, 1] check even for values the CPU treats as signed zero.
	bits := transmute(u64)value
	return bits <= transmute(u64)f64(1.) || bits == 1 << 63
}

make_square_apply_fn :: proc($RATIO: f64) -> InitCond_Apply_Fn {
	#assert(RATIO > 0)
	#assert(RATIO <= 1)

	apply :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
		dims := cmn.extract_dimensions(settings.dims) or_return
		w, h := dims[0], dims[1]

		slice.fill(A, 1.)
		slice.fill(B, 0.)

		// Truncate the domain-relative width to whole cells, with a one-cell minimum.
		blob_width := max(1, int(RATIO * f64(min(w, h))))

		x0 := (w - blob_width) / 2
		y0 := (h - blob_width) / 2

		for iy in y0 ..< y0 + blob_width {
			for ix in x0 ..< x0 + blob_width {
				i := iy * w + ix
				A[i] = 0.5
				B[i] = 0.25
			}
		}
		return true
	}

	return apply
}

apply_pearson_square :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	dims := cmn.extract_dimensions(settings.dims) or_return
	w, h := dims[0], dims[1]
	s := settings.diffusion.s
	if !(0 < s && s <= max(f64)) do return false

	slice.fill(A, 1.)
	slice.fill(B, 0.)

	// Pearson (1993) used a 20-cell square and +/-1% noise. Round its
	// physical width to the nearest cell, with a one-cell minimum, and fit
	// the square inside the grid. The noise is independent and multiplicative.
	state := rand.create(settings.seed)
	gen := rand.default_random_generator(&state)
	width := int(clamp(math.round(20 * s / PEARSON_DIFFUSION.s), 1, f64(min(w, h))))
	x0, y0 := (w - width) / 2, (h - width) / 2
	for y in y0 ..< y0 + width {
		for x in x0 ..< x0 + width {
			i := y * w + x
			A[i] = 0.5 * rand.float64_range(0.99, 1.01, gen)
			B[i] = 0.25 * rand.float64_range(0.99, 1.01, gen)
		}
	}
	return true
}

blue_equilibrium :: proc(rates: Feed_Kill_Rates) -> (A, B: f64, ok: bool) {
	f, k := extract_feed_kill_rates(rates) or_return
	if f == 0 do return 0, 0, false

	loss := f + k
	discriminant := 1 - 4 * loss * loss / f
	if !(0 <= discriminant && discriminant < 1) do return 0, 0, false

	// The lower-A, higher-B branch can itself be unstable.
	A = (1 - math.sqrt(discriminant)) / 2
	B = loss / A
	if A == 0 || !valid_concentration(A) || !valid_concentration(B) do return 0, 0, false
	return A, B, true
}

apply_equilibrium_noise :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	A_blue, B_blue := blue_equilibrium(settings.fk) or_return

	// Munafo, Fig. 5e. Sample each concentration independently from
	// a uniform band of the published amplitude about equilibrium.
	AMPLITUDE :: 1e-4
	state := rand.create(settings.seed)
	gen := rand.default_random_generator(&state)
	for i in 0 ..< len(A) {
		A[i] = A_blue + rand.float64_range(-AMPLITUDE, AMPLITUDE, gen)
		B[i] = B_blue + rand.float64_range(-AMPLITUDE, AMPLITUDE, gen)
	}
	return true
}

@(private)
apply_random_rectangles :: proc(
	settings: Reaction_Diffusion_Settings,
	A, B: []f64,
	A_background, B_background: f64,
) -> (
	ok: bool,
) {
	dims := cmn.extract_dimensions(settings.dims) or_return
	w, h := dims[0], dims[1]
	s := settings.diffusion.s
	if !(0 < s && s <= max(f64)) do return false

	// Munafo, Sec. 2 and Fig. 1. Use 20 rectangles per square length unit,
	// areas log-uniform over [0.005, 0.04), and aspect ratios log-uniform
	// over [1/2, 2). Round lengths to the nearest cell, allowing zero.
	// If half a cell exceeds the largest possible shorter side, every
	// rectangle rounds to zero on at least one axis.
	// The ratio is exactly one at the reference scale.
	spacing := MUNAFO_CELL_SPACING * (MUNAFO_DIFFUSION.s / s)
	if spacing <= 0 do return false
	slice.fill(A, A_background)
	slice.fill(B, B_background)
	if spacing > 2 * math.sqrt(0.04) do return true

	state := rand.create(settings.seed)
	gen := rand.default_random_generator(&state)
	area := f64(w) * f64(h) * spacing * spacing
	// The spacing bound above limits the count to about 3.2 per cell.
	count := int(math.round(20 * area))
	for _ in 0 ..< count {
		seed_area := 0.005 * math.pow_f64(8, rand.float64(gen))
		aspect := math.pow_f64(2, rand.float64_range(-1, 1, gen))
		// A rectangle spanning a full period only needs to write it once.
		width := int(min(f64(w), math.round(math.sqrt(seed_area * aspect) / spacing)))
		height := int(min(f64(h), math.round(math.sqrt(seed_area / aspect) / spacing)))
		x0, y0 := rand.int_max(w, gen), rand.int_max(h, gen)
		A_seed, B_seed := rand.float64(gen), rand.float64(gen)

		if width == 0 do continue
		for y in y0 ..< y0 + height {
			row := (y % h) * w
			for x in x0 ..< x0 + width {
				i := row + x % w
				A[i] = A_seed
				B[i] = B_seed
			}
		}
	}
	return true
}

apply_xi_rectangles :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> bool {
	// At the preset rates only the red equilibrium exists. Use it as a
	// background in place of Munafo's alternative (0, 1).
	return apply_random_rectangles(settings, A, B, 1, 0)
}

apply_blue_rectangles :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	A_blue, B_blue := blue_equilibrium(settings.fk) or_return
	return apply_random_rectangles(settings, A, B, A_blue, B_blue)
}

@(private)
fill_disk :: proc(w, h: int, A, B: []f64, x, y: int, radius: f64, A_seed, B_seed: f64) {
	// Only visit the nearest periodic image of each cell. This bounds the
	// loop by the grid and avoids converting an oversized radius to an int.
	x_min, x_max := int(min(radius, f64(w / 2))), int(min(radius, f64((w - 1) / 2)))
	y_min, y_max := int(min(radius, f64(h / 2))), int(min(radius, f64((h - 1) / 2)))
	radius_squared := radius * radius
	for dy in -y_min ..= y_max {
		row := ((y + dy) %% h) * w
		dy_squared := f64(dy) * f64(dy)
		for dx in -x_min ..= x_max {
			if f64(dx) * f64(dx) + dy_squared > radius_squared do continue
			i := row + (x + dx) %% w
			A[i] = A_seed
			B[i] = B_seed
		}
	}
}

apply_negative_spot_clusters :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	dims := cmn.extract_dimensions(settings.dims) or_return
	w, h := dims[0], dims[1]
	s := settings.diffusion.s
	if !(0 < s && s <= max(f64)) do return false
	scale := s / MUNAFO_DIFFUSION.s
	if !(14 * scale <= max(f64)) do return false

	A_blue, B_blue := blue_equilibrium(settings.fk) or_return
	slice.fill(A, A_blue)
	slice.fill(B, B_blue)

	// Xmorphia shows negatons relying on nearby neighbors. Form triangles
	// of red disks, rounding radii and offsets to the nearest cell. Give
	// each disk a radius of at least one cell, and wrap offsets to the grid.
	radius := max(1, math.round(8 * scale))
	dx := int(math.mod(math.round(12 * scale), f64(w)))
	dy_top := int(math.mod(math.round(7 * scale), f64(h)))
	dy_bottom := int(math.mod(math.round(14 * scale), f64(h)))
	centers := [?][2]int{{w / 4, h / 4}, {3 * w / 4, h / 3}, {w / 2, 3 * h / 4}}
	for center in centers {
		x, y := center[0], center[1]
		fill_disk(w, h, A, B, x - dx, y - dy_top, radius, 1, 0)
		fill_disk(w, h, A, B, x + dx, y - dy_top, radius, 1, 0)
		fill_disk(w, h, A, B, x, y + dy_bottom, radius, 1, 0)
	}
	return true
}

apply_sparse_positive_spots :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
	dims := cmn.extract_dimensions(settings.dims) or_return
	w, h := dims[0], dims[1]
	s := settings.diffusion.s
	if !(0 < s && s <= max(f64)) do return false

	slice.fill(A, 1.)
	slice.fill(B, 0.)

	state := rand.create(settings.seed)
	gen := rand.default_random_generator(&state)

	// Randomly distributed seeds allow both isolated autosolitons and
	// interacting clusters. Keep radii within the viable initialization
	// range at the reference diffusion scale.
	scale := s / MUNAFO_DIFFUSION.s
	count := 24 + rand.int_max(17, gen)

	for _ in 0 ..< count {
		x := rand.int_max(w, gen)
		y := rand.int_max(h, gen)
		radius := max(1, math.round(f64(5 + rand.int_max(3, gen)) * scale))

		fill_disk(w, h, A, B, x, y, radius, 0.5, 0.25)
	}
	return true
}

make_bubble_islands_apply_fn :: proc($BLUE_ISLANDS: bool) -> InitCond_Apply_Fn {
	apply :: proc(settings: Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
		dims := cmn.extract_dimensions(settings.dims) or_return
		w, h := dims[0], dims[1]
		s := settings.diffusion.s
		if !(0 < s && s <= max(f64)) do return false

		A_blue, B_blue := blue_equilibrium(settings.fk) or_return
		A_background, B_background := A_blue, B_blue
		A_seed, B_seed: f64 = 1, 0
		when BLUE_ISLANDS {
			A_background, B_background = 1, 0
			A_seed, B_seed = A_blue, B_blue
		}
		slice.fill(A, A_background)
		slice.fill(B, B_background)

		// Xmorphia describes opposite-polarity spots for Rho and Sigma.
		// Use the same island layout and round the radius as for Iota.
		radius := max(1, math.round(22 * (s / MUNAFO_DIFFUSION.s)))
		centers := [?][2]int{{w / 5, h / 4}, {3 * w / 4, h / 5}, {w / 3, 3 * h / 4}, {4 * w / 5, 2 * h / 3}}
		for center in centers {
			fill_disk(w, h, A, B, center[0], center[1], radius, A_seed, B_seed)
		}
		return true
	}
	return apply
}
