package rds_tests

import "primordia:rds"

import "core:log"
import "core:math"
import "core:math/rand"
import "core:slice"
import "core:testing"

// TODO[@zmeadows][P1]: modify logging to print test name?
// TODO[@zmeadows][P1]: factor out simple re-usable test proc

@(test)
homogeneous_trivial :: proc(t: ^testing.T) {
	NSTEPS :: 100

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

	// TODO[@zmeadows][P0]: remove this?
	settings.fk = rds.Feed_Kill_Rate_Explicit {
		f = .0625,
		k = .0625,
	}

	settings.init = .Homogeneous_Trivial

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	testing.expect(t, len(sim.A) == len(sim.B))

	for _ in 0 ..< NSTEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)

		for index in 0 ..< len(sim.A) {
			testing.expect(t, sim.A[index] == 1.0)
			testing.expect(t, sim.B[index] == 0.0)
		}
	}
}

@(test)
homogeneous_nontrivial :: proc(t: ^testing.T) {
	NSTEPS :: 100

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

	settings.fk = rds.Feed_Kill_Rate_Explicit {
		f = .0625,
		k = .0625,
	}

	settings.init = .Homogeneous_NonTrivial

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	testing.expect(t, len(sim.A) == len(sim.B))

	for _ in 0 ..< NSTEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)

		for index in 0 ..< len(sim.A) {
			testing.expect(t, sim.A[index] == 0.5)
			testing.expect(t, sim.B[index] == 0.25)
		}
	}
}

@(test)
homogenous_exponential_relaxation :: proc(t: ^testing.T) {
	NSTEPS :: 200
	TOL :: 1e-6

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

	A0 :: 0.25
	settings.init = proc(w, h: int, A, B: []f32) {
		slice.fill(A, A0)
		slice.fill(B, 0.)
	}

	sim: rds.Reaction_Diffusion_Sim = rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	F := sim.f

	success := true
	for n in 1 ..= NSTEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)
		Atest := 1. + (f64(A0) - 1) * math.pow(1 - f64(F) * f64(rds.MAX_DT), f64(n))

		for index in 0 ..< len(sim.A) {
			success &&= abs(f64(sim.A[index]) - Atest) < TOL
			success &&= sim.B[index] == 0.
		}

		if !success {
			testing.expectf(t, false, "A[0] = %.9f, Atest = %.9f", sim.A[0], Atest)
			break
		}
	}
}

@(test)
sinusoidal_diffusion :: proc(t: ^testing.T) {
	NSTEPS :: 100
	TOL :: 1e-5

	C :: 0.5
	K :: 0.25
	M :: 3
	N :: 2

	settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT
	settings.fk = rds.Feed_Kill_Rate_Explicit{0, 0}

	settings.init = proc(w, h: int, A, B: []f32) {
		slice.fill(B, 0.)

		qx := 2.0 * math.PI * f64(M) / f64(w)
		qy := 2.0 * math.PI * f64(N) / f64(h)

		for i in 0 ..< w * h {
			ix := f64(i % w)
			iy := f64(i / w)

			A[i] = f32(C + K * math.cos(qx * ix) * math.cos(qy * iy))
		}
	}

	sim := rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	W := sim.width
	H := sim.height

	qx := 2.0 * math.PI * f64(M) / f64(W)
	qy := 2.0 * math.PI * f64(N) / f64(H)

	// Exact Fourier eigenvalue of the nine-point Mehrstellen stencil.
	sx := math.sin(qx / 2.0)
	sy := math.sin(qy / 2.0)

	sx2 := sx * sx
	sy2 := sy * sy

	lambda := -1.2 * (sx2 + sy2) + 0.8 * sx2 * sy2

	// Exact amplitude multiplier for one forward Euler step.
	decay := 1.0 + f64(sim.D_A) * lambda * f64(rds.MAX_DT)

	amplitude := f64(K)
	max_error: f64 = 0.

	for step in 0 ..= NSTEPS {
		if step > 0 {
			rds.sim_integrate(&sim, rds.MAX_DT)
			amplitude *= decay
		}

		for i in 0 ..< W * H {
			ix := f64(i % W)
			iy := f64(i / W)

			Atest := C + amplitude * math.cos(qx * ix) * math.cos(qy * iy)
			Aactual := f64(sim.A[i])

			error := abs(Aactual - Atest)

			if error > TOL {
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

			if sim.B[i] != 0. {
				testing.expectf(t, false, "B mismatch: step=%i, i=%i, actual=%.12f, expected=0", step, i, sim.B[i])
				return
			}

			max_error = max(max_error, error)
		}
	}

	log.infof("Maximum absolute error: %.6e", max_error)
}

@(test)
conservation_of_concentration :: proc(t: ^testing.T) {
	NSTEPS :: 100
	TOL :: 1e-6
	SEED :: 42

	mean_concentration :: proc(A, B: []f32) -> f64 {
		total: f64 = 0.

		for i in 0 ..< len(A) {
			total += f64(A[i]) + f64(B[i])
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

	sim := rds.sim_create(settings)
	defer rds.sim_destroy(&sim)

	expected := mean_concentration(sim.A, sim.B)
	max_error: f64 = 0.

	for step in 1 ..= NSTEPS {
		rds.sim_integrate(&sim, rds.MAX_DT)

		actual := mean_concentration(sim.A, sim.B)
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
