package rds

@(require) import cmn "primordia:common"

Diffusion_Preset :: enum u8 {
	Null,
	Equal,
	A_Double,
	A_Double_Slow,
	A_Triple,
	B_Double,
}

Diffusion_Explicit :: struct {
	r: f64,
	s: f64,
}

Diffusion_Parameters :: union {
	Diffusion_Explicit,
	Diffusion_Preset,
}

extract_diffusion_params :: proc(params: Diffusion_Parameters) -> [2]f64 {
	@(rodata, static)
	DIFFUSION_PARAM_PRESET_VALUES := [Diffusion_Preset][2]f64 {
		.Null          = {1.0, 0.0},
		.Equal         = {1.0, 1.0},
		.A_Double      = {2.0, 1.0},
		.A_Double_Slow = {2.0, 0.5},
		.A_Triple      = {3.0, 1.0},
		.B_Double      = {0.5, 0.5},
	}

	switch p in params {
	case Diffusion_Explicit:
		// TODO[@zmeadows][P2]: validate non NaN, etc
		if p.r <= 0 do panic(#procedure + ": invalid diffusion parameter p encountered")
		if p.s < 0 do panic(#procedure + ": invalid diffusion parameter s encountered")

		return {p.r, p.s}

	case Diffusion_Preset:
		return DIFFUSION_PARAM_PRESET_VALUES[p]
	}

	unreachable()
}

Feed_Kill_Rate_Preset :: enum u8 {
	Null,
	Mitosis,
	Coral,
	Spots,
	Worms,
	Spirals,
}

Feed_Kill_Rate_Explicit :: struct {
	f: f64, // feed rate
	k: f64, // kill rate
}

Feed_Kill_Rates :: union {
	Feed_Kill_Rate_Explicit,
	Feed_Kill_Rate_Preset,
}

extract_feed_kill_rates :: proc(rates: Feed_Kill_Rates) -> [2]f64 {
	@(rodata, static) // NOTE: these may not work perfectly outside r = 2
	FEED_KILL_RATE_PRESET_VALUES := [Feed_Kill_Rate_Preset][2]f64 {
		.Null    = {0., 0.},
		.Mitosis = {0.0367, 0.0649},
		.Coral   = {0.0545, 0.0620},
		.Spots   = {0.0300, 0.0620},
		.Worms   = {0.0580, 0.0650},
		.Spirals = {0.0180, 0.0510},
	}

	switch r in rates {
	case Feed_Kill_Rate_Explicit:
		// TODO[@zmeadows][P2]: validate non NaN, etc
		if r.f < 0 do panic(#procedure + ": invalid diffusion parameter f encountered")
		if r.k < 0 do panic(#procedure + ": invalid diffusion parameter k encountered")
		return {r.f, r.k}

	case Feed_Kill_Rate_Preset:
		return FEED_KILL_RATE_PRESET_VALUES[r]
	}

	unreachable()
}

// TODO[@zmeadows][P1]: validate explicit inputs when given, replace invalid inputs with known good defaults
Reaction_Diffusion_Settings :: struct #all_or_none {
	diffusion: Diffusion_Parameters,
	fk:        Feed_Kill_Rates,
	init:      Reaction_Diffusion_InitCond,
	dims:      cmn.Grid_Dimensions,
	// NOTE: D_A = s^2, D_B = s^2 / r => r = D_A / D_B
}

// TODO[@zmeadows][P2]: If we let other sim parameters vary over space/time, they should be included in this struct
Reaction_Diffusion_Cell :: struct {
	A, B: f64,
}
