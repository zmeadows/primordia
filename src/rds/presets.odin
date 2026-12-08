package rds

Pattern_Preset :: enum {
	Alpha_Wave_Chaos,
	Beta_Phase_Turbulence,
	Gamma_Oscillating_Stripes,
	Delta_Hexagonal_Lattice,
	Delta_Turing_Instability,
	Epsilon_Chaotic_Mitosis,
	Zeta_Disturbed_Lattice,
	Eta_Spots_And_Worms,
	Theta_Connected_Labyrinth,
	Iota_Negative_Spots,
	Kappa_Coral_Maze,
	Lambda_Stable_Mitosis,
	Mu_Growing_Worms,
	Nu_Autosolitons,
	Xi_Spiral_Waves,
	Pi_Localized_Structures,
	Rho_Negative_Bubbles,
	Sigma_Positive_Bubbles,
}

// Pearson and Munafo use physical D_A = 2e-5, D_B = 1e-5. Since the
// nine-point stencil is 0.3 h^2 times the Laplacian to leading order,
// r = 2 and s = sqrt(2e-5 / (0.3 h^2)). Grid dimensions at fixed h
// change the physical domain size. The reaction rates use the same time units.
// Pearson's 2.5-unit domain has 256 cells per side.
@(private)
PEARSON_DIFFUSION :: Diffusion_Parameters {
	r = 2,
	s = 0.8360924988699915,
}
@(private)
MUNAFO_CELL_SPACING :: 1. / 143
@(private)
MUNAFO_DIFFUSION :: Diffusion_Parameters {
	r = 2,
	s = 1.1675901107266482,
}

// Candidate configurations based on Pearson (1993), Munafo (arXiv:1501.01990),
// and the parameter examples in Xmorphia's extended classification.
// https://www.mrob.com/pub/comp/xmorphia/pearson-classes.html
// The experiments here use Primordia's stencil and timestep policy.
pattern_preset_settings :: proc(preset: Pattern_Preset) -> Reaction_Diffusion_Settings {
	switch preset {
	case .Alpha_Wave_Chaos:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.010, 0.047},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Beta_Phase_Turbulence:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.014, 0.039},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Gamma_Oscillating_Stripes:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.026, 0.055},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Delta_Hexagonal_Lattice:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.030, 0.055},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Delta_Turing_Instability:
		// Munafo, Fig. 5e. Small noise suffices on the blue branch at these rates.
		F: f64 : 0.060
		K: f64 : 0.062
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {F, K},
			init = make_equilibrium_noise_apply_fn(F, K),
			dims = [2]int{256, 256},
		}
	case .Epsilon_Chaotic_Mitosis:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.018, 0.055},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Zeta_Disturbed_Lattice:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.022, 0.061},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Eta_Spots_And_Worms:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.034, 0.063},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Theta_Connected_Labyrinth:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.030, 0.057},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Iota_Negative_Spots:
		F: f64 : 0.046
		K: f64 : 0.0594
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {F, K},
			init = make_negative_spot_clusters_apply_fn(F, K),
			dims = [2]int{458, 458},
		}
	case .Kappa_Coral_Maze:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.050, 0.063},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Lambda_Stable_Mitosis:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.034, 0.065},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Mu_Growing_Worms:
		return {
			diffusion = PEARSON_DIFFUSION,
			fk = {0.046, 0.065},
			init = apply_pearson_square,
			dims = [2]int{256, 256},
		}
	case .Nu_Autosolitons:
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {0.040, 0.070},
			init = apply_sparse_positive_spots,
			dims = [2]int{256, 256},
		}
	case .Xi_Spiral_Waves:
		// Munafo, Sec. 3. At this spacing 960 cells span about 6.7 length units.
		return {diffusion = MUNAFO_DIFFUSION, fk = {0.014, 0.047}, init = apply_xi_rectangles, dims = [2]int{960, 960}}
	case .Pi_Localized_Structures:
		F: f64 : 0.060
		K: f64 : 0.0609
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {F, K},
			init = make_blue_rectangle_apply_fn(F, K),
			dims = [2]int{256, 256},
		}
	case .Rho_Negative_Bubbles:
		F: f64 : 0.090
		K: f64 : 0.059
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {F, K},
			init = make_bubble_islands_apply_fn(F, K, false),
			dims = [2]int{458, 458},
		}
	case .Sigma_Positive_Bubbles:
		F: f64 : 0.090
		K: f64 : 0.057
		return {
			diffusion = MUNAFO_DIFFUSION,
			fk = {F, K},
			init = make_bubble_islands_apply_fn(F, K, true),
			dims = [2]int{458, 458},
		}
	}

	panic("Invalid reaction-diffusion pattern preset")
}
