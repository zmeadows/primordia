package rds_gpu_tests

import "primordia:graphics"
import "primordia:rds"
import rds_cpu "primordia:rds/cpu"
import rds_gpu "primordia:rds/gpu"

import "core:log"
import "core:math"
import "core:testing"

// Compares the FP32 GPU integrator against the FP64 CPU reference from the
// same FP32-rounded initial state, parameters and timestep. Single-step mode
// restarts the reference from the GPU state before every step to isolate one
// step's integration error; multi-step mode evolves both independently and
// measures the accumulated difference.
//
// GLFW requires the main thread, so the test runner must run tests inline.
// Failures are reported through testing rather than assertions, which release
// builds disable.
compare_cpu_and_gpu :: proc(t: ^testing.T, settings: rds.Reaction_Diffusion_Settings, test_name: string) {
	NSTEPS :: 200
	TEST_DT: f32 : 0.5
	SINGLE_STEP_TOL :: 1e-6
	MULTI_STEP_TOL :: 1e-4

	window := graphics.context_create()
	if !testing.expectf(t, window != nil, "[%s] could not create an OpenGL context", test_name) do return
	defer graphics.context_destroy(window)

	MODES := [?]bool{true, false}

	for single_step in MODES {
		mode := "multi-step"
		tol: f64 = MULTI_STEP_TOL

		if single_step {
			mode = "single-step"
			tol = SINGLE_STEP_TOL
		}

		gpu_sim, created := rds_gpu.sim_create(settings)
		if !testing.expectf(t, created, "[%s] %s: GPU simulation creation failed", test_name, mode) do return
		defer rds_gpu.sim_destroy(&gpu_sim)

		cpu_sim, cpu_created := rds_cpu.sim_create(settings)
		if !testing.expectf(t, cpu_created, "[%s] %s: CPU simulation creation failed", test_name, mode) do return
		defer rds_cpu.sim_destroy(&cpu_sim)

		// Give the reference the GPU's FP32-rounded parameters; its arithmetic remains FP64.
		cpu_sim.D_A = f64(gpu_sim.D_A)
		cpu_sim.D_B = f64(gpu_sim.D_B)
		cpu_sim.f = f64(gpu_sim.f)
		cpu_sim.k = f64(gpu_sim.k)

		N := cpu_sim.N_logical

		A_cpu := make([]f64, N)
		defer delete(A_cpu)
		B_cpu := make([]f64, N)
		defer delete(B_cpu)

		A_gpu := make([]f32, N)
		defer delete(A_gpu)
		B_gpu := make([]f32, N)
		defer delete(B_gpu)

		// Start both solvers from the GPU's FP32-rounded initial condition.
		read := rds_gpu.sim_read_state(&gpu_sim, A_gpu, B_gpu)
		if !testing.expectf(t, read, "[%s] %s: GPU readback failed: step=0", test_name, mode) do return

		for i in 0 ..< N {
			A_cpu[i] = f64(A_gpu[i])
			B_cpu[i] = f64(B_gpu[i])
		}
		rds_cpu.sim_write_state(&cpu_sim, A_cpu, B_cpu)

		max_A_err: f64 = 0.
		max_A_err_step := 0
		max_A_err_index := 0

		max_B_err: f64 = 0.
		max_B_err_step := 0
		max_B_err_index := 0

		for step in 1 ..= NSTEPS {
			submitted := rds_gpu.sim_integrate_euler(&gpu_sim, TEST_DT)
			if !testing.expectf(t, submitted, "[%s] %s: Euler submission failed: step=%i", test_name, mode, step) do return
			rds_cpu.sim_integrate_euler(&cpu_sim, f64(TEST_DT))

			if !single_step && step < NSTEPS do continue

			read = rds_gpu.sim_read_state(&gpu_sim, A_gpu, B_gpu)
			if !testing.expectf(t, read, "[%s] %s: GPU readback failed: step=%i", test_name, mode, step) do return
			rds_cpu.sim_read_state(&cpu_sim, A_cpu, B_cpu)

			for i in 0 ..< N {
				A_ref, B_ref := A_cpu[i], B_cpu[i]
				A_act, B_act := f64(A_gpu[i]), f64(B_gpu[i])

				// The tolerance checks below also reject NaN; this names the cause.
				finite := true
				for x in ([4]f64{A_ref, B_ref, A_act, B_act}) {
					finite &&= !math.is_nan(x) && !math.is_inf(x)
				}
				if !finite {
					testing.expectf(
						t,
						false,
						"[%s] %s: non-finite concentration: step=%i, index=%i, A=%.17g, A_ref=%.17g, B=%.17g, B_ref=%.17g",
						test_name,
						mode,
						step,
						i,
						A_act,
						A_ref,
						B_act,
						B_ref,
					)
					return
				}

				A_err := abs(A_ref - A_act)
				B_err := abs(B_ref - B_act)

				if !(A_err <= tol) {
					testing.expectf(
						t,
						false,
						"[%s] %s: A mismatch: step=%i, index=%i, actual=%.17g, expected=%.17g, error=%.6e, tol=%.1e",
						test_name,
						mode,
						step,
						i,
						A_act,
						A_ref,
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
						B_act,
						B_ref,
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

			if single_step {
				// Restart the reference from the GPU state before the next step.
				for i in 0 ..< N {
					A_cpu[i] = f64(A_gpu[i])
					B_cpu[i] = f64(B_gpu[i])
				}
				rds_cpu.sim_write_state(&cpu_sim, A_cpu, B_cpu)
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
cpu_vs_gpu_coral_single_square :: proc(t: ^testing.T) {
	settings := rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0.0545, k = 0.0620},
		dims = {256, 256},
		init = rds.make_square_apply_fn(1 / 15.),
		seed = 0,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

@(test)
cpu_vs_gpu_reaction_only :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 1.0, s = 0.0},
		fk = {f = 0.0180, k = 0.0510},
		dims = {256, 256},
		init = init_random_uniform_seeded,
		seed = INIT_COND_SEED,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

// Odd, asymmetric dimensions leave partial workgroups along both axes.
@(test)
cpu_vs_gpu_periodic_boundaries :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 1.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = [2]int{385, 217},
		init = init_boundary_seeds,
		seed = 0,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

@(test)
cpu_vs_gpu_dense_gradients :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 0.5, s = 0.5},
		fk = {f = 0.0580, k = 0.0650},
		dims = {384, 384},
		init = init_random_uniform_seeded,
		seed = INIT_COND_SEED,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

@(test)
cpu_vs_gpu_high_frequency :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 1.0},
		fk = {f = 0, k = 0},
		dims = {256, 256},
		init = init_checkerboard,
		seed = 0,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

@(test)
cpu_vs_gpu_sparse_perturbations :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 2.0, s = 0.5},
		fk = {f = 0.0300, k = 0.0620},
		dims = {384, 216},
		init = init_random_sparse_seeded,
		seed = INIT_COND_SEED,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}

@(test)
cpu_vs_gpu_random_discontinuities :: proc(t: ^testing.T) {
	settings :: rds.Reaction_Diffusion_Settings {
		diffusion = {r = 3.0, s = 1.0},
		fk = {f = 0.0367, k = 0.0649},
		dims = {256, 256},
		init = init_random_binary_seeded,
		seed = INIT_COND_SEED,
	}
	compare_cpu_and_gpu(t, settings, #procedure)
}
