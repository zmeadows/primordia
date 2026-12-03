package rds_tests

import "core:testing"

import "primordia:rds"

@(test)
homogeneous_equilibrium :: proc(t: ^testing.T) {
	NSTEPS :: 100

	{ 	// trivial
		settings := rds.REACTION_DIFFUSION_SETTINGS_DEFAULT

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
				testing.expect(t, sim.A[index] == 1.0, "expected all A[i] == 1.0")
				testing.expect(t, sim.B[index] == 0.0, "expected all B[i] == 0.0")
			}
		}
	}

	{ 	// non-trivial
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
				testing.expect(t, sim.A[index] == 0.5, "expected all A[i] == 0.5")
				testing.expect(t, sim.B[index] == 0.25, "expected all B[i] == 0.25")
			}
		}
	}
}
