package visualization

Preset :: enum {
	Concentration_Grayscale,
	Level_Set_Curvature,
	Hessian_Shape_Index,
	Pearson,
	Dynamical_Activity,
	Concentration_Deviation,
	Species_Dynamics,
	Total_Concentration_Dynamics,
	Concentration_Contours,
}

STARTUP_PRESET :: Preset.Concentration_Grayscale

@(rodata)
PRESET_NAMES := [Preset]cstring {
	.Concentration_Grayscale      = "Concentration — Grayscale",
	.Level_Set_Curvature          = "Level-set Curvature",
	.Hessian_Shape_Index          = "Hessian Shape Index",
	.Pearson                      = "Pearson",
	.Dynamical_Activity           = "Dynamical Activity",
	.Concentration_Deviation      = "Concentration Deviation",
	.Species_Dynamics             = "Species Dynamics",
	.Total_Concentration_Dynamics = "Total Concentration Dynamics",
	.Concentration_Contours       = "Concentration Contours",
}

// Value settings for both stages. Sampling is an independent preference.
Settings :: struct {
	field:    Configuration,
	artistic: Artistic_Settings,
}

preset_settings :: proc(preset: Preset) -> Settings {
	settings := Settings {
		field = {
			observable = .Concentration,
			species = .B,
			reference = .Trivial_Equilibrium,
			normalization = {.Linear, 0, 1},
			gradient_midpoint = 1e-3,
			curvedness_midpoint = 3e-4,
		},
		artistic = {
			shader = .Scientific,
			scientific = {
				interpretation = .Magnitude,
				distribution = .Continuous,
				palette = .Grayscale,
				bands = 8,
				levels = 8,
				thickness = 1,
				line_color = {0.12, 0.14, 0.16},
				background = {0.95, 0.93, 0.87},
			},
		},
	}
	field := &settings.field
	science := &settings.artistic.scientific
	switch preset {
	case .Concentration_Grayscale:
	case .Level_Set_Curvature:
		field.observable = .Curvature
		field.normalization = {.Logarithmic, 1e-3, 1}
		science.palette = .Inferno
		science.blend_by_confidence = true
		science.background = INFERNO[0]
	case .Hessian_Shape_Index:
		field.observable = .Shape_Index
		science.palette = .Blue_Neutral_Red
		science.interpretation = .Signed
		science.blend_by_confidence = true
		science.background = DIVERGING[len(DIVERGING) / 2]
	case .Pearson:
		field.species = .A
		field.normalization.lower = 0.2
		science.palette = .Pearson
	case .Dynamical_Activity:
		field.observable = .Activity
		field.normalization = {.Asinh, 1e-6, 1e-2}
		science.palette = .Inferno
	case .Concentration_Deviation:
		field.observable = .Deviation
		field.normalization = {.Asinh, 1e-5, 1e-2}
		science.palette = .Inferno
	case .Species_Dynamics:
		field.observable = .Rate
		field.normalization = {.Asinh, 1e-6, 1e-2}
		science.palette = .Blue_Neutral_Red
		science.interpretation = .Signed
	case .Total_Concentration_Dynamics:
		field.observable = .Total_Rate
		field.normalization = {.Asinh, 1e-6, 1e-2}
		science.palette = .Blue_Neutral_Red
		science.interpretation = .Signed
	case .Concentration_Contours:
		science.distribution = .Contours_Only
	}
	return settings
}
