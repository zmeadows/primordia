package rds_tests

import cmn "primordia:common"
import "primordia:rds"
import rds_cpu "primordia:rds/cpu"

import "core:log"
import "core:math"
import "core:math/rand"
import "core:slice"
import "core:testing"

TEST_DT: f64 : 0.5

// TODO[@zmeadows][P2]: Support debug, release, and AddressSanitizer configurations through the existing just test recipe. Validate the CPU reference under all three configurations.

@(test)
homogeneous_trivial :: proc(t: ^testing.T) {
	NSTEPS :: 32
	TOL :: f64(0)
	EXPECTED_A :: f64(1)
	EXPECTED_B :: f64(0)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = 0.0545, k = 0.0620},
		dims = [2]int{32, 32},
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, 1.)
			slice.fill(B, 0.)
		},
	}

	sim := rds_cpu.sim_create(settings)
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, sim.N_logical)
	defer delete(A)
	B := make([]f64, sim.N_logical)
	defer delete(B)

	for step in 1 ..= NSTEPS {
		rds_cpu.sim_integrate(&sim, TEST_DT)
		rds_cpu.sim_read_state(&sim, A, B)

		for index in 0 ..< sim.N_logical {
			actual_a := A[index]
			if actual_a != EXPECTED_A {
				testing.expectf(
					t,
					false,
					"[%s] A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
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
					"[%s] B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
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

	log.infof("[%s] steps=%i, equilibrium preserved exactly", #procedure, NSTEPS)
}

@(test)
homogeneous_nontrivial :: proc(t: ^testing.T) {
	NSTEPS :: 32
	TOL :: f64(0)
	EXPECTED_A :: f64(0.5)
	EXPECTED_B :: f64(0.125)

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = 0.015625, k = 0.046875},
		dims = [2]int{65, 49},
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, EXPECTED_A)
			slice.fill(B, EXPECTED_B)
		},
	}

	sim := rds_cpu.sim_create(settings)
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, sim.N_logical)
	defer delete(A)
	B := make([]f64, sim.N_logical)
	defer delete(B)

	for step in 1 ..= NSTEPS {
		rds_cpu.sim_integrate(&sim, TEST_DT)
		rds_cpu.sim_read_state(&sim, A, B)

		for index in 0 ..< sim.N_logical {
			actual_a := A[index]
			if actual_a != EXPECTED_A {
				testing.expectf(
					t,
					false,
					"[%s] A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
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
					"[%s] B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
					#procedure,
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

	log.infof("[%s] steps=%i, equilibrium preserved exactly", #procedure, NSTEPS)
}

@(test)
homogeneous_exponential_relaxation :: proc(t: ^testing.T) {
	NSTEPS :: 400
	TOL :: 1e-13

	A0 :: 0.25
	F :: 0.0545

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = F, k = 0.0620},
		dims = [2]int{31, 23},
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, A0)
			slice.fill(B, 0.)
		},
	}

	sim := rds_cpu.sim_create(settings)
	defer rds_cpu.sim_destroy(&sim)

	A := make([]f64, sim.N_logical)
	defer delete(A)
	B := make([]f64, sim.N_logical)
	defer delete(B)

	max_error: f64 = 0.
	max_error_step := 1
	max_error_index := 0

	for step in 1 ..= NSTEPS {
		rds_cpu.sim_integrate(&sim, TEST_DT)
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
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = 0, k = 0},
		dims = DIMS,
		init = proc(w, h: int, A, B: []f64) {
			qx := 2.0 * math.PI * f64(M) / f64(w)
			qy := 2.0 * math.PI * f64(N) / f64(h)

			for i in 0 ..< w * h {
				ix := f64(i % w)
				iy := f64(i / w)

				A[i] = C + K * math.cos(qx * ix) * math.cos(qy * iy)
			}

			slice.fill(B, 0.)
		},
	}

	sim := rds_cpu.sim_create(settings)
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
			rds_cpu.sim_integrate(&sim, TEST_DT)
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
b_diffusion_corner_impulse :: proc(t: ^testing.T) {
	NSTEPS :: 1
	DT: f64 : 0.25
	TOL :: 1e-13
	W :: 17
	H :: 11

	settings := rds.Reaction_Diffusion_Settings {
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = 0, k = 0},
		dims = [2]int{W, H},
		init = proc(w, h: int, A, B: []f64) {
			slice.fill(A, 0.)
			slice.fill(B, 0.)
		},
	}

	sim := rds_cpu.sim_create(settings)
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
			rds_cpu.sim_integrate(&sim, DT)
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
		diffusion = rds.Diffusion_Explicit{r = 2.0, s = 1.0},
		fk = rds.Feed_Kill_Rate_Explicit{f = 0, k = 0},
		dims = [2]int{127, 93},
		init = proc(w, h: int, A, B: []f64) {
			state := rand.create(u64(SEED))
			gen := rand.default_random_generator(&state)

			for i in 0 ..< w * h {
				A[i] = rand.float64_range(0.5, 0.75, gen)
				B[i] = rand.float64_range(0.05, 0.25, gen)
			}
		},
	}

	sim := rds_cpu.sim_create(settings)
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
		rds_cpu.sim_integrate(&sim, TEST_DT)
		rds_cpu.sim_read_state(&sim, A, B)

		actual := mean_concentration(A, B)
		error := abs(actual - expected)

		if !(error <= TOL) {
			testing.expectf(
				t,
				false,
				"[%s] mean(A+B) mismatch: step=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
				#procedure,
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
		"[%s] steps=%i, max_error=%.6e, tol=%.1e, max_error_step=%i, initial_mean=%.12f",
		#procedure,
		NSTEPS,
		max_error,
		TOL,
		max_error_step,
		expected,
	)
}

/* TO BE LATER CONVERTED TO CPU vs. GPU COMPARISONS (IGNORE FOR NOW)
compare_reference_and_optimized :: proc(t: ^testing.T, settings: rds.Reaction_Diffusion_Settings, test_name: string) {
	NSTEPS :: 200
	TEST_DT :: 0.5
	SINGLE_STEP_TOL :: 1e-6
	MULTI_STEP_TOL :: 1e-4

	MODES := [?]bool{true, false}

	for single_step in MODES {
		mode := "multi-step"
		tol: f64 = MULTI_STEP_TOL

		if single_step {
			mode = "single-step"
			tol = SINGLE_STEP_TOL
		}

		sim := rds.sim_create(settings)
		defer rds.sim_destroy(&sim)

		rsim := rds.ref_sim_from(&sim)
		defer rds.ref_sim_destroy(&rsim)

		max_A_err: f64 = 0.
		max_A_err_step := 0
		max_A_err_index := 0

		max_B_err: f64 = 0.
		max_B_err_step := 0
		max_B_err_index := 0

		for step in 0 ..< NSTEPS {
			if single_step {
				rds.ref_sim_sync(&rsim, &sim)
			}

			rds.sim_integrate(&sim, TEST_DT)
			rds.ref_sim_integrate(&rsim, TEST_DT)

			for i in 0 ..< sim.N_logical {
				cell := rds.cell_from_logical_index(&sim, i)
				A_err := abs(rsim.A[i] - f64(cell.A))
				B_err := abs(rsim.B[i] - f64(cell.B))

				if !(A_err <= tol) {
					testing.expectf(
						t,
						false,
						"[%s] %s: A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						test_name,
						mode,
						step,
						i,
						f64(cell.A),
						rsim.A[i],
						A_err,
						tol,
					)
					return
				}

				if !(B_err <= tol) {
					testing.expectf(
						t,
						false,
						"[%s] %s: B mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						test_name,
						mode,
						step,
						i,
						f64(cell.B),
						rsim.B[i],
						B_err,
						tol,
					)
					return
				}

				if A_err > max_A_err {
					max_A_err = A_err
					max_A_err_step = step
					max_A_err_index = i
				}

				if B_err > max_B_err {
					max_B_err = B_err
					max_B_err_step = step
					max_B_err_index = i
				}
			}
		}

		log.infof(
			"[%s] %s: steps=%i, tol=%.1e, max_A_err=%.6e (step=%i, index=%i), max_B_err=%.6e (step=%i, index=%i)",
			test_name,
			mode,
			NSTEPS,
			tol,
			max_A_err,
			max_A_err_step,
			max_A_err_index,
			max_B_err,
			max_B_err_step,
			max_B_err_index,
		)
	}
}

@(test)
reference_vs_optimized_coral_single_square :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .A_Double,
		fk        = .Coral,
		dims      = .Square_256,
		init      = .SingleSquare_Small,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_reaction_only :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .Null,
		fk        = .Spirals,
		dims      = .Square_256,
		init      = .Random_Uniform_Seeded,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_periodic_boundaries :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .Equal,
		fk        = .Null,
		dims      = .Landscape_384,
		init      = .Boundary_Seeds,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_dense_gradients :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .B_Double,
		fk        = .Worms,
		dims      = .Square_384,
		init      = .Random_Uniform_Seeded,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_high_frequency :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .A_Double,
		fk        = .Null,
		dims      = .Square_256,
		init      = .Checkerboard,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_sparse_perturbations :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .A_Double_Slow,
		fk        = .Spots,
		dims      = .Landscape_384,
		init      = .Random_Sparse_Seeded,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}

@(test)
reference_vs_optimized_random_discontinuities :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = .A_Triple,
		fk        = .Mitosis,
		dims      = .Square_256,
		init      = .Random_Binary_Seeded,
	}
	compare_reference_and_optimized(t, settings, #procedure)
}
*/
