package rds

@(require) import cmn "primordia:common"

// TODO[@zmeadows][P1]: add more interesting configurations...
REACTION_DIFFUSION_SETTINGS_DEFAULT :: Reaction_Diffusion_Settings {
	diffusion = .A_Double,
	fk        = .Coral,
	dims      = .Square_256,
	init      = .SingleSquare_Large,
}
