package rds_cpu_tests

import cmn "primordia:common"
import "primordia:rds"
import rds_cpu "primordia:rds/cpu"

import "core:log"
import "core:math"
import "core:math/rand"
import "core:slice"
import "core:testing"

TEST_DT: f64 : 0.5

Integration_Method :: enum {
	Euler,
	RK4,
}

@(test)
homogeneous_trivial :: proc(t: ^testing.T) {
	NSTEPS :: 32
	TOL :: f64(0)
	EXPECTED_A :: f64(1)
	EXPECTED_B :: f64(0)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0.0545, k = 0.0620},
		dims = [2]int{32, 32},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, 1.)
			slice.fill(B, 0.)
			return true
		},
	}

	for method in Integration_Method {
		sim, created := rds_cpu.sim_create(settings)
		if !testing.expect(t, created, "CPU simulation creation failed") do return
		defer rds_cpu.sim_destroy(&sim)

		A := make([]f64, sim.N_logical)
		defer delete(A)
		B := make([]f64, sim.N_logical)
		defer delete(B)

		for step in 1 ..= NSTEPS {
			switch method {
			case .Euler:
				rds_cpu.sim_integrate_euler(&sim, TEST_DT)
			case .RK4:
				rds_cpu.sim_integrate_rk4(&sim, TEST_DT)
			}
			rds_cpu.sim_read_state(&sim, A, B)

			for index in 0 ..< sim.N_logical {
				actual_a := A[index]
				if actual_a != EXPECTED_A {
					testing.expectf(
						t,
						false,
						"[%s] A mismatch: method=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						method,
						step,
						index,
						actual_a,
						EXPECTED_A,
						abs(actual_a - EXPECTED_A),
						TOL,
					)
					return
				}

				actual_b := B[index]
				if actual_b != EXPECTED_B {
					testing.expectf(
						t,
						false,
						"[%s] B mismatch: method=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						method,
						step,
						index,
						actual_b,
						EXPECTED_B,
						abs(actual_b - EXPECTED_B),
						TOL,
					)
					return
				}
			}
		}

		log.infof("[%s] method=%v, steps=%i, equilibrium preserved exactly", #procedure, method, NSTEPS)
	}
}

@(test)
homogeneous_nontrivial :: proc(t: ^testing.T) {
	NSTEPS :: 32
	TOL :: f64(0)
	EXPECTED_A :: f64(0.5)
	EXPECTED_B :: f64(0.125)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0.015625, k = 0.046875},
		dims = [2]int{65, 49},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, EXPECTED_A)
			slice.fill(B, EXPECTED_B)
			return true
		},
	}

	for method in Integration_Method {
		sim, created := rds_cpu.sim_create(settings)
		if !testing.expect(t, created, "CPU simulation creation failed") do return
		defer rds_cpu.sim_destroy(&sim)

		A := make([]f64, sim.N_logical)
		defer delete(A)
		B := make([]f64, sim.N_logical)
		defer delete(B)

		for step in 1 ..= NSTEPS {
			switch method {
			case .Euler:
				rds_cpu.sim_integrate_euler(&sim, TEST_DT)
			case .RK4:
				rds_cpu.sim_integrate_rk4(&sim, TEST_DT)
			}
			rds_cpu.sim_read_state(&sim, A, B)

			for index in 0 ..< sim.N_logical {
				actual_a := A[index]
				if actual_a != EXPECTED_A {
					testing.expectf(
						t,
						false,
						"[%s] A mismatch: method=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						method,
						step,
						index,
						actual_a,
						EXPECTED_A,
						abs(actual_a - EXPECTED_A),
						TOL,
					)
					return
				}

				actual_b := B[index]
				if actual_b != EXPECTED_B {
					testing.expectf(
						t,
						false,
						"[%s] B mismatch: method=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						method,
						step,
						index,
						actual_b,
						EXPECTED_B,
						abs(actual_b - EXPECTED_B),
						TOL,
					)
					return
				}
			}
		}

		log.infof("[%s] method=%v, steps=%i, equilibrium preserved exactly", #procedure, method, NSTEPS)
	}
}

@(test)
homogeneous_exponential_relaxation :: proc(t: ^testing.T) {
	NSTEPS :: 400
	TOL :: 1e-13

	A0 :: 0.25
	F :: 0.0545

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = F, k = 0.0620},
		dims = [2]int{31, 23},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, A0)
			slice.fill(B, 0.)
			return true
		},
	}

	sim, created := rds_cpu.sim_create(settings)
	if !testing.expect(t, created, "CPU simulation creation failed") do return
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, sim.N_logical)
	defer delete(A)
	B := make([]f64, sim.N_logical)
	defer delete(B)

	max_error: f64 = 0.
	max_error_step := 1
	max_error_index := 0

	for step in 1 ..= NSTEPS {
		rds_cpu.sim_integrate_euler(&sim, TEST_DT)
		rds_cpu.sim_read_state(&sim, A, B)

		Atest := 1. + (A0 - 1) * math.pow(1 - F * TEST_DT, f64(step))

		for index in 0 ..< sim.N_logical {
			Aactual := A[index]
			error := abs(Aactual - Atest)

			if !(error <= TOL) {
				testing.expectf(
					t,
					false,
					"[%s] A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					Aactual,
					Atest,
					error,
					TOL,
				)
				return
			}

			Bactual := B[index]
			if Bactual != 0. {
				testing.expectf(
					t,
					false,
					"[%s] B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					Bactual,
					f64(0),
					abs(Bactual),
					f64(0),
				)
				return
			}

			if error > max_error {
				max_error = error
				max_error_step = step
				max_error_index = index
			}
		}
	}

	log.infof(
		"[%s] steps=%i, max_error=%.6e, tol=%.1e, max_error_step=%i, max_error_index=%i",
		#procedure,
		NSTEPS,
		max_error,
		TOL,
		max_error_step,
		max_error_index,
	)
}

@(test)
rk4_homogeneous_nonlinear_reaction :: proc(t: ^testing.T) {
	DT: f64 : 1. / 32.
	NSTEPS :: 128
	RESIDUAL_TOL :: 5e-9
	CONSERVATION_TOL :: 1e-13

	A0 :: 0.75
	B0 :: 0.25
	C :: A0 + B0

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = [2]int{31, 23},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, A0)
			slice.fill(B, B0)
			return true
		},
	}

	// With f = k = 0 and uniform concentrations, A + B = C is conserved and dB/dt = (C - B) B^2, whose exact
	// solution satisfies G(B(t)) - G(B0) = t. G is undefined outside 0 < B < C, where the residual becomes NaN or
	// infinite and fails the NaN-rejecting comparison below.
	G :: proc(B: f64) -> f64 {
		return math.ln(B / (C - B)) / (C * C) - 1. / (C * B)
	}

	sim, created := rds_cpu.sim_create(settings)
	if !testing.expect(t, created, "CPU simulation creation failed") do return
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, sim.N_logical)
	defer delete(A)
	B := make([]f64, sim.N_logical)
	defer delete(B)

	G0 := G(B0)
	max_residual: f64 = 0.
	max_residual_step := 1
	max_conservation_error: f64 = 0.
	max_conservation_error_step := 1

	for step in 1 ..= NSTEPS {
		rds_cpu.sim_integrate_rk4(&sim, DT)
		rds_cpu.sim_read_state(&sim, A, B)

		time := f64(step) * DT

		for index in 0 ..< sim.N_logical {
			Aactual := A[index]
			Bactual := B[index]

			conservation_error := abs(Aactual + Bactual - C)
			if !(conservation_error <= CONSERVATION_TOL) {
				testing.expectf(
					t,
					false,
					"[%s] A+B mismatch: step=%i, index=%i, A=%.17g, B=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					Aactual,
					Bactual,
					f64(C),
					conservation_error,
					CONSERVATION_TOL,
				)
				return
			}

			residual := abs(G(Bactual) - G0 - time)
			if !(residual <= RESIDUAL_TOL) {
				testing.expectf(
					t,
					false,
					"[%s] analytical residual mismatch: step=%i, index=%i, time=%.17g, B=%.17g, residual=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					time,
					Bactual,
					residual,
					RESIDUAL_TOL,
				)
				return
			}

			if conservation_error > max_conservation_error {
				max_conservation_error = conservation_error
				max_conservation_error_step = step
			}

			if residual > max_residual {
				max_residual = residual
				max_residual_step = step
			}
		}
	}

	log.infof(
		"[%s] steps=%i, final_B=%.12f, max_residual=%.6e, tol=%.1e, max_residual_step=%i, max_conservation_error=%.6e, tol=%.1e, max_conservation_error_step=%i",
		#procedure,
		NSTEPS,
		B[0],
		max_residual,
		RESIDUAL_TOL,
		max_residual_step,
		max_conservation_error,
		CONSERVATION_TOL,
		max_conservation_error_step,
	)
}

@(test)
sinusoidal_diffusion :: proc(t: ^testing.T) {
	NSTEPS :: 200
	TOL :: 1e-13
	DIMS :: [2]int{63, 47}

	C :: 0.5
	K :: 0.25
	M :: 3
	N :: 2
	D_A :: 1.0

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = DIMS,
		seed = 0,
		init = proc(settings: rds.Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
			dims := settings.dims
			if !rds.valid_grid_dimensions(dims) do return
			w, h := dims[0], dims[1]

			qx := 2.0 * math.PI * f64(M) / f64(w)
			qy := 2.0 * math.PI * f64(N) / f64(h)

			for i in 0 ..< w * h {
				ix := f64(i % w)
				iy := f64(i / w)

				A[i] = C + K * math.cos(qx * ix) * math.cos(qy * iy)
			}

			slice.fill(B, 0.)
			return true
		},
	}

	sim, created := rds_cpu.sim_create(settings)
	if !testing.expect(t, created, "CPU simulation creation failed") do return
	defer rds_cpu.sim_destroy(&sim)

	W, H := DIMS[0], DIMS[1]

	A := make([]f64, W * H)
	defer delete(A)
	B := make([]f64, W * H)
	defer delete(B)

	qx := 2.0 * math.PI * f64(M) / f64(W)
	qy := 2.0 * math.PI * f64(N) / f64(H)

	// Exact Fourier eigenvalue of the nine-point Mehrstellen stencil.
	sx := math.sin(qx / 2.0)
	sy := math.sin(qy / 2.0)

	sx2 := sx * sx
	sy2 := sy * sy

	lambda := -1.2 * (sx2 + sy2) + 0.8 * sx2 * sy2

	// Exact amplitude multiplier for one forward Euler step.
	decay := 1.0 + D_A * lambda * TEST_DT

	amplitude := f64(K)
	max_error: f64 = 0.
	max_error_step := 0
	max_error_index := 0

	for step in 0 ..= NSTEPS {
		if step > 0 {
			rds_cpu.sim_integrate_euler(&sim, TEST_DT)
			amplitude *= decay
		}
		rds_cpu.sim_read_state(&sim, A, B)

		for i in 0 ..< W * H {
			ix := f64(i % W)
			iy := f64(i / W)

			Atest := C + amplitude * math.cos(qx * ix) * math.cos(qy * iy)
			Aactual := A[i]

			error := abs(Aactual - Atest)

			if !(error <= TOL) {
				testing.expectf(
					t,
					false,
					"[%s] A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					i,
					Aactual,
					Atest,
					error,
					TOL,
				)
				return
			}

			Bactual := B[i]
			if Bactual != 0. {
				testing.expectf(
					t,
					false,
					"[%s] B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					i,
					Bactual,
					f64(0),
					abs(Bactual),
					f64(0),
				)
				return
			}

			if error > max_error {
				max_error = error
				max_error_step = step
				max_error_index = i
			}
		}
	}

	log.infof(
		"[%s] steps=%i, max_error=%.6e, tol=%.1e, max_error_step=%i, max_error_index=%i",
		#procedure,
		NSTEPS,
		max_error,
		TOL,
		max_error_step,
		max_error_index,
	)
}

@(test)
rk4_sinusoidal_diffusion :: proc(t: ^testing.T) {
	NSTEPS :: 32
	TOL :: 1e-13
	W :: 31
	H :: 23

	C :: 0.5
	K :: 0.25
	M :: 10
	N :: 7

	// Diffusion parameters give D_A = s^2 and D_B = s^2 / r.
	D_A :: 1.0
	D_B :: 0.5

	Species :: enum {
		A,
		B,
	}

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = [2]int{W, H},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, 0.)
			slice.fill(B, 0.)
			return true
		},
	}

	A := make([]f64, W * H)
	defer delete(A)
	B := make([]f64, W * H)
	defer delete(B)

	qx := 2.0 * math.PI * f64(M) / f64(W)
	qy := 2.0 * math.PI * f64(N) / f64(H)

	mode := make([]f64, W * H)
	defer delete(mode)

	for i in 0 ..< W * H {
		ix := f64(i % W)
		iy := f64(i / W)

		mode[i] = math.cos(qx * ix) * math.cos(qy * iy)
	}

	// Exact Fourier eigenvalue of the nine-point Mehrstellen stencil.
	sx := math.sin(qx / 2.0)
	sy := math.sin(qy / 2.0)

	sx2 := sx * sx
	sy2 := sy * sy

	lambda := -1.2 * (sx2 + sy2) + 0.8 * sx2 * sy2

	// The high-frequency mode makes z = D lambda dt about -0.64 for A and -0.32 for B, so the RK4 polynomial
	// differs from both the exact exponential and the third-order polynomial far beyond TOL.
	for diffusing in Species {
		D := D_A if diffusing == .A else D_B

		// Exact amplitude multiplier for one classical RK4 step.
		z := D * lambda * TEST_DT
		decay := 1.0 + z + z * z / 2.0 + z * z * z / 6.0 + z * z * z * z / 24.0

		sim, created := rds_cpu.sim_create(settings)
		if !testing.expect(t, created, "CPU simulation creation failed") do return
		defer rds_cpu.sim_destroy(&sim)

		slice.fill(A, 0.)
		slice.fill(B, 0.)

		active := A if diffusing == .A else B
		for i in 0 ..< W * H {
			active[i] = C + K * mode[i]
		}

		rds_cpu.sim_write_state(&sim, A, B)

		amplitude := f64(K)
		max_error: f64 = 0.
		max_error_step := 0
		max_error_index := 0

		for step in 0 ..= NSTEPS {
			if step > 0 {
				rds_cpu.sim_integrate_rk4(&sim, TEST_DT)
				amplitude *= decay
			}
			rds_cpu.sim_read_state(&sim, A, B)

			for i in 0 ..< W * H {
				Utest := C + amplitude * mode[i]

				// The species that does not diffuse must remain exactly zero.
				Atest, Btest := Utest, f64(0)
				Atol, Btol := f64(TOL), f64(0)
				if diffusing == .B {
					Atest, Btest = Btest, Atest
					Atol, Btol = Btol, Atol
				}

				Aactual := A[i]
				Aerror := abs(Aactual - Atest)

				if !(Aerror <= Atol) {
					testing.expectf(
						t,
						false,
						"[%s] A mismatch: diffusing=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						diffusing,
						step,
						i,
						Aactual,
						Atest,
						Aerror,
						Atol,
					)
					return
				}

				Bactual := B[i]
				Berror := abs(Bactual - Btest)

				if !(Berror <= Btol) {
					testing.expectf(
						t,
						false,
						"[%s] B mismatch: diffusing=%v, step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						#procedure,
						diffusing,
						step,
						i,
						Bactual,
						Btest,
						Berror,
						Btol,
					)
					return
				}

				error := max(Aerror, Berror)
				if error > max_error {
					max_error = error
					max_error_step = step
					max_error_index = i
				}
			}
		}

		log.infof(
			"[%s] diffusing=%v, z=%.6f, steps=%i, max_error=%.6e, tol=%.1e, max_error_step=%i, max_error_index=%i",
			#procedure,
			diffusing,
			z,
			NSTEPS,
			max_error,
			TOL,
			max_error_step,
			max_error_index,
		)
	}
}

@(test)
b_diffusion_corner_impulse :: proc(t: ^testing.T) {
	NSTEPS :: 1
	DT: f64 : 0.25
	TOL :: 1e-13
	W :: 17
	H :: 11

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = [2]int{W, H},
		seed = 0,
		init = proc(_: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			slice.fill(A, 0.)
			slice.fill(B, 0.)
			return true
		},
	}

	sim, created := rds_cpu.sim_create(settings)
	if !testing.expect(t, created, "CPU simulation creation failed") do return
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, W * H)
	defer delete(A)
	B := make([]f64, W * H)
	defer delete(B)

	// The wrapped neighbors depend on sim_write_state refreshing the halo.
	A_initial, B_initial: [W * H]f64
	B_initial[0] = 1.0
	rds_cpu.sim_write_state(&sim, A_initial[:], B_initial[:])

	B_expected: [W * H]f64
	B_expected[0] = 0.875
	B_expected[1] = 0.025
	B_expected[W - 1] = 0.025

	B_expected[W] = 0.025
	B_expected[W + 1] = 0.00625
	B_expected[W + (W - 1)] = 0.00625

	B_expected[(H - 1) * W] = 0.025
	B_expected[(H - 1) * W + 1] = 0.00625
	B_expected[(H - 1) * W + (W - 1)] = 0.00625

	max_error: f64 = 0.
	max_error_index := 0

	for step in 0 ..= NSTEPS {
		Btest := B_initial[:]
		tol := f64(0)
		if step > 0 {
			rds_cpu.sim_integrate_euler(&sim, DT)
			Btest = B_expected[:]
			tol = TOL
		}
		rds_cpu.sim_read_state(&sim, A, B)

		for index in 0 ..< W * H {
			Aactual := A[index]
			if Aactual != 0. {
				testing.expectf(
					t,
					false,
					"[%s] A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					Aactual,
					f64(0),
					abs(Aactual),
					f64(0),
				)
				return
			}

			Bactual := B[index]
			error := abs(Bactual - Btest[index])
			if !(error <= tol) {
				testing.expectf(
					t,
					false,
					"[%s] B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					step,
					index,
					Bactual,
					Btest[index],
					error,
					tol,
				)
				return
			}

			if error > max_error {
				max_error = error
				max_error_index = index
			}
		}
	}

	log.infof(
		"[%s] steps=%i, max_error=%.6e, tol=%.1e, max_error_index=%i",
		#procedure,
		NSTEPS,
		max_error,
		TOL,
		max_error_index,
	)
}

@(test)
conservation_of_concentration :: proc(t: ^testing.T) {
	NSTEPS :: 200
	TOL :: 1e-13
	SEED :: 42

	mean_concentration :: proc(A, B: []f64) -> f64 {
		kahan: cmn.Kahan_Sum(f64) = {}

		for i in 0 ..< len(A) {
			cmn.kahan_add(&kahan, A[i])
			cmn.kahan_add(&kahan, B[i])
		}

		return kahan.sum / f64(len(A))
	}

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = [2]int{127, 93},
		seed = SEED,
		init = proc(settings: rds.Reaction_Diffusion_Settings, A, B: []f64) -> bool {
			state := rand.create(settings.seed)
			gen := rand.default_random_generator(&state)

			for i in 0 ..< len(A) {
				A[i] = rand.float64_range(0.5, 0.75, gen)
				B[i] = rand.float64_range(0.05, 0.25, gen)
			}
			return true
		},
	}

	for method in Integration_Method {
		sim, created := rds_cpu.sim_create(settings)
		if !testing.expect(t, created, "CPU simulation creation failed") do return
		defer rds_cpu.sim_destroy(&sim)

		A := make([]f64, sim.N_logical)
		defer delete(A)
		B := make([]f64, sim.N_logical)
		defer delete(B)

		rds_cpu.sim_read_state(&sim, A, B)
		expected := mean_concentration(A, B)
		max_error: f64 = 0.
		max_error_step := 1

		for step in 1 ..= NSTEPS {
			switch method {
			case .Euler:
				rds_cpu.sim_integrate_euler(&sim, TEST_DT)
			case .RK4:
				rds_cpu.sim_integrate_rk4(&sim, TEST_DT)
			}
			rds_cpu.sim_read_state(&sim, A, B)

			actual := mean_concentration(A, B)
			error := abs(actual - expected)

			if !(error <= TOL) {
				testing.expectf(
					t,
					false,
					"[%s] mean(A+B) mismatch: method=%v, step=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
					method,
					step,
					actual,
					expected,
					error,
					TOL,
				)
				return
			}

			if error > max_error {
				max_error = error
				max_error_step = step
			}
		}

		log.infof(
			"[%s] method=%v, steps=%i, max_error=%.6e, tol=%.1e, max_error_step=%i, initial_mean=%.12f",
			#procedure,
			method,
			NSTEPS,
			max_error,
			TOL,
			max_error_step,
			expected,
		)
	}
}

@(test)
rk4_nonlinear_convergence :: proc(t: ^testing.T) {
	FINAL_TIME :: 4.0
	NSTEPS :: [3]int{8, 16, 32}
	MIN_ORDER :: 3.7
	MAX_ORDER :: 4.3
	W :: 31
	H :: 23

	Species :: enum {
		A,
		B,
	}

	// Spatially varying fields in both species exercise the coupled nonlinear reaction together with diffusion.
	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0.0545, k = 0.0620},
		dims = [2]int{W, H},
		seed = 0,
		init = proc(settings: rds.Reaction_Diffusion_Settings, A, B: []f64) -> (ok: bool) {
			dims := settings.dims
			if !rds.valid_grid_dimensions(dims) do return
			w, h := dims[0], dims[1]

			for i in 0 ..< w * h {
				qx := 2.0 * math.PI * f64(i % w) / f64(w)
				qy := 2.0 * math.PI * f64(i / w) / f64(h)

				A[i] = 0.6 + 0.15 * math.cos(5 * qx) * math.cos(4 * qy)
				B[i] = 0.2 + 0.1 * math.sin(3 * qx + 2 * qy)
			}
			return true
		},
	}

	// Independent solutions at the same final time, with the timestep halved between successive runs.
	solutions: [len(NSTEPS)][Species][W * H]f64

	for nsteps, run in NSTEPS {
		dt := FINAL_TIME / f64(nsteps)

		sim, created := rds_cpu.sim_create(settings)
		if !testing.expect(t, created, "CPU simulation creation failed") do return
		defer rds_cpu.sim_destroy(&sim)

		for _ in 0 ..< nsteps {
			rds_cpu.sim_integrate_rk4(&sim, dt)
		}
		rds_cpu.sim_read_state(&sim, solutions[run][.A][:], solutions[run][.B][:])

		for species in Species {
			for value, index in solutions[run][species] {
				if math.is_nan(value) || math.is_inf(value) {
					testing.expectf(
						t,
						false,
						"[%s] non-finite %v: dt=%.17g, steps=%i, index=%i, actual=%.17g",
						#procedure,
						species,
						dt,
						nsteps,
						index,
						value,
					)
					return
				}
			}
		}
	}

	// For a fourth-order method, halving the timestep divides the difference between successive solutions by 16.
	// The observed order is about 4.2 here and approaches 4 from above as the timesteps are refined.
	for species in Species {
		E1: f64 = 0.
		E2: f64 = 0.
		E1_index := 0
		E2_index := 0

		for index in 0 ..< W * H {
			difference_1 := abs(solutions[0][species][index] - solutions[1][species][index])
			difference_2 := abs(solutions[1][species][index] - solutions[2][species][index])

			if difference_1 > E1 {
				E1 = difference_1
				E1_index = index
			}

			if difference_2 > E2 {
				E2 = difference_2
				E2_index = index
			}
		}

		if !(0 < E2 && E2 < E1 && E1 < math.INF_F64) {
			testing.expectf(
				t,
				false,
				"[%s] %v successive differences are not finite, positive and decreasing: E1=%.6e, E2=%.6e",
				#procedure,
				species,
				E1,
				E2,
			)
			return
		}

		order := math.log2(E1 / E2)

		if !(MIN_ORDER <= order && order <= MAX_ORDER) {
			testing.expectf(
				t,
				false,
				"[%s] %v convergence order mismatch: order=%.4f, expected=[%.2f, %.2f], E1=%.6e, E2=%.6e",
				#procedure,
				species,
				order,
				MIN_ORDER,
				MAX_ORDER,
				E1,
				E2,
			)
			return
		}

		log.infof(
			"[%s] species=%v, final_time=%.1f, steps=%v, E1=%.6e, E1_index=%i, E2=%.6e, E2_index=%i, order=%.4f, expected=[%.2f, %.2f]",
			#procedure,
			species,
			FINAL_TIME,
			NSTEPS,
			E1,
			E1_index,
			E2,
			E2_index,
			order,
			MIN_ORDER,
			MAX_ORDER,
		)
	}
}
