package rds

@(require) import cmn "primordia:common"

Diffusion_Parameters :: struct {
	r: f64,
	s: f64,
}

extract_diffusion_params :: proc(params: Diffusion_Parameters) -> (D_A, D_B: f64) {
	if !(params.r > 0) do panic(#procedure + ": invalid diffusion parameter r")
	if !(params.s >= 0) do panic(#procedure + ": invalid diffusion parameter s")

	S2 := params.s * params.s
	return S2, S2 / params.r
}

Feed_Kill_Rates :: struct {
	f: f64, // feed rate
	k: f64, // kill rate
}

extract_feed_kill_rates :: proc(rates: Feed_Kill_Rates) -> (f, k: f64) {
	if !(rates.f >= 0) do panic(#procedure + ": invalid feed rate")
	if !(rates.k >= 0) do panic(#procedure + ": invalid kill rate")

	return rates.f, rates.k
}

// TODO[@zmeadows][P1]: validate explicit inputs when given, replace invalid inputs with known good defaults
Reaction_Diffusion_Settings :: struct #all_or_none {
	diffusion: Diffusion_Parameters,
	fk:        Feed_Kill_Rates,
	init:      InitCond_Apply_Fn,
	dims:      cmn.Grid_Dimensions,
	// NOTE: D_A = s^2, D_B = s^2 / r => r = D_A / D_B
}
