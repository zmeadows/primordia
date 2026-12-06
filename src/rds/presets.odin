package rds

@(require) import cmn "primordia:common"

Reaction_Diffusion_Preset :: struct {
	name:     string,
	settings: Reaction_Diffusion_Settings,
}

REACTION_DIFFUSION_PRESETS := [?]Reaction_Diffusion_Preset {
	{name = "default", settings = REACTION_DIFFUSION_SETTINGS_DEFAULT},
	// TODO[@zmeadows][P1]: add more interesting configurations...
}

REACTION_DIFFUSION_SETTINGS_DEFAULT :: Reaction_Diffusion_Settings {
	diffusion = .A_Double,
	fk        = .Coral,
	dims      = .Square_576,
	init      = .SingleSquare_Large,
}
