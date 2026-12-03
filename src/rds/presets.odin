package rds

@(require) import cmn "primordia:common"

REACTION_DIFFUSION_SETTINGS_DEFAULT :: Reaction_Diffusion_Settings {
	diffusion = .A_Double,
	fk        = .Coral,
	dims      = .Square_256,
	init      = .SingleSquare_Small,
}
