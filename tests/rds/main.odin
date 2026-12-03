package rds_tests

import "primordia:rds"

import "core:log"
import "core:math"
import "core:math/rand"
import "core:slice"
import "core:testing"

TEST_DT :: 0.5

@(test)
homogeneous_trivial :: proc(t: ^testing.T) {
	NSTEPS :: 200

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	settings.init = .Homogeneous_Trivial

	rsim: rds.Reaction_Diffusion_Sim_Ref = rds.ref_sim_create(settings)
	defer rds.ref_sim_destroy(&rsim)

	for _ in 0 ..< NSTEPS {
		rds.ref_sim_integrate(&rsim, TEST_DT)

		for index in 0 ..< len(rsim.A) {
			testing.expect(t, rsim.A[index] == 1.0)
			testing.expect(t, rsim.B[index] == 0.0)
		}
	}
}

@(test)
homogeneous_nontrivial :: proc(t: ^testing.T) {
	NSTEPS :: 200

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

	settings.fk = rds.Feed_Kill_Rate_Explicit {
		f = .0625,
		k = .0625,
	}

	settings.init = .Homogeneous_NonTrivial

	rsim: rds.Reaction_Diffusion_Sim_Ref = rds.ref_sim_create(settings)
	defer rds.ref_sim_destroy(&rsim)

	for _ in 0 ..< NSTEPS {
		rds.ref_sim_integrate(&rsim, TEST_DT)

		for index in 0 ..< len(rsim.A) {
			testing.expect(t, rsim.A[index] == 0.5)
			testing.expect(t, rsim.B[index] == 0.25)
		}
	}
}

@(test)
homogeneous_exponential_relaxation :: proc(t: ^testing.T) {
	NSTEPS :: 400
	TOL :: 1e-13

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

	A0 :: 0.25
	settings.init = proc(w, h: int, A, B: []f32) {
		slice.fill(A, A0)
		slice.fill(B, 0.)
	}

	rsim: rds.Reaction_Diffusion_Sim_Ref = rds.ref_sim_create(settings)
	defer rds.ref_sim_destroy(&rsim)

	F := rsim.f

	success := true

	for n in 1 ..= NSTEPS {
		rds.ref_sim_integrate(&rsim, TEST_DT)
		Atest := 1. + (A0 - 1) * math.pow(1 - F * TEST_DT, f64(n))

		for index in 0 ..< len(rsim.A) {
			success &&= abs(rsim.A[index] - Atest) < TOL
			success &&= rsim.B[index] == 0.
		}

		if !success {
			testing.expectf(t, false, "A[0] = %.9f, Atest = %.9f", rsim.A[0], Atest)
			return
		}
	}
}

@(test)
sinusoidal_diffusion :: proc(t: ^testing.T) {
	NSTEPS :: 200
	TOL :: 1e-13

	C :: 0.5
	K :: 0.25
	M :: 3
	N :: 2

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	settings.fk = rds.Feed_Kill_Rate_Explicit{0, 0}

	rsim := rds.ref_sim_create(settings)
	defer rds.ref_sim_destroy(&rsim)

	W := rsim.width
	H := rsim.height

	qx := 2.0 * math.PI * f64(M) / f64(W)
	qy := 2.0 * math.PI * f64(N) / f64(H)

	for i in 0 ..< W * H {
		ix := f64(i % W)
		iy := f64(i / W)

		rsim.A[i] = C + K * math.cos(qx * ix) * math.cos(qy * iy)
	}

	slice.fill(rsim.B, 0.)

	// Exact Fourier eigenvalue of the nine-point Mehrstellen stencil.
	sx := math.sin(qx / 2.0)
	sy := math.sin(qy / 2.0)

	sx2 := sx * sx
	sy2 := sy * sy

	lambda := -1.2 * (sx2 + sy2) + 0.8 * sx2 * sy2

	// Exact amplitude multiplier for one forward Euler step.
	decay := 1.0 + f64(rsim.D_A) * lambda * TEST_DT

	amplitude := f64(K)
	max_error: f64 = 0.

	for step in 0 ..= NSTEPS {
		if step > 0 {
			rds.ref_sim_integrate(&rsim, TEST_DT)
			amplitude *= decay
		}

		for i in 0 ..< W * H {
			ix := f64(i % W)
			iy := f64(i / W)

			Atest := C + amplitude * math.cos(qx * ix) * math.cos(qy * iy)
			Aactual := f64(rsim.A[i])

			error := abs(Aactual - Atest)

			if !(error <= TOL) {
				testing.expectf(
					t,
					false,
					"A mismatch: step=%i, i=%i, actual=%.12f, expected=%.12f, error=%.6e",
					step,
					i,
					Aactual,
					Atest,
					error,
				)
				return
			}

			if rsim.B[i] != 0. {
				testing.expectf(t, false, "B mismatch: step=%i, i=%i, actual=%.12f, expected=0", step, i, rsim.B[i])
				return
			}

			max_error = max(max_error, error)
		}
	}

	log.infof("Maximum absolute error: %.6e", max_error)
}

@(test)
conservation_of_concentration :: proc(t: ^testing.T) {
	NSTEPS :: 200
	TOL :: 1e-13
	SEED :: 42

	mean_concentration :: proc(A, B: []f64) -> f64 {
		total: f64 = 0.

		for i in 0 ..< len(A) {
			total += A[i] + B[i]
		}

		return total / f64(len(A))
	}

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	settings.fk = rds.Feed_Kill_Rate_Explicit{0, 0}

	settings.init = proc(w, h: int, A, B: []f32) {
		state := rand.create(u64(SEED))
		gen := rand.default_random_generator(&state)

		for i in 0 ..< w * h {
			A[i] = rand.float32_range(0.5, 0.75, gen)
			B[i] = rand.float32_range(0.05, 0.25, gen)
		}
	}

	rsim := rds.ref_sim_create(settings)
	defer rds.ref_sim_destroy(&rsim)

	expected := mean_concentration(rsim.A, rsim.B)
	max_error: f64 = 0.

	for step in 1 ..= NSTEPS {
		rds.ref_sim_integrate(&rsim, TEST_DT)

		actual := mean_concentration(rsim.A, rsim.B)
		error := abs(actual - expected)

		if !(error <= TOL) {
			testing.expectf(
				t,
				false,
				"Concentration mismatch: step=%i, actual=%.12f, expected=%.12f, error=%.6e",
				step,
				actual,
				expected,
				error,
			)
			return
		}

		max_error = max(max_error, error)
	}

	log.infof("Initial mean concentration: %.12f", expected)
	log.infof("Maximum absolute error: %.6e", max_error)
}
