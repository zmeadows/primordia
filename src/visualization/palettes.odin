package visualization

import "core:math"

// Catalog order is also the selector's collection and palette order.
Palette :: enum i32 {
	Fake_Parula,
	Inferno,
	Magma,
	Plasma,
	Viridis,
	Acton,
	Bam,
	Bamako,
	Batlow,
	BatlowK,
	BatlowW,
	Berlin,
	Bilbao,
	Broc,
	Buda,
	Bukavu,
	Cork,
	Davos,
	Delphi,
	Devon,
	Fes,
	Glasgow,
	GrayC,
	Hawaii,
	Imola,
	Lajolla,
	Lapaz,
	Lipari,
	Lisbon,
	Managua,
	Navia,
	Nuuk,
	Oleron,
	Oslo,
	Roma,
	Ston,
	Tofino,
	Tokyo,
	Turku,
	Vanimo,
	Vik,
	Algae,
	Amp,
	Balance,
	Curl,
	Deep,
	Delta,
	Dense,
	Diff,
	Gray,
	Haline,
	Ice,
	Matter,
	Oxy,
	Rain,
	Solar,
	Speed,
	Tarn,
	Tempo,
	Thermal,
	Topo,
	Turbid,
	Grayscale,
}

Palette_Collection :: enum {
	Bids,
	Crameri,
	Cmocean,
	Built_In,
}

@(rodata)
PALETTE_COLLECTION_NAMES := [Palette_Collection]cstring {
	.Bids     = "bids",
	.Crameri  = "crameri",
	.Cmocean  = "cmocean",
	.Built_In = "built-in",
}

Palette_Class :: enum {
	Sequential,
	Diverging,
	Multi_Sequential,
	Hybrid,
}

Palette_Info :: struct {
	name:           cstring,
	collection:     Palette_Collection,
	classification: Palette_Class, // descriptive upstream designation
	samples:        [][3]f32, // sRGB
}

// Not @(rodata): Odin requires constant initialization there, and slices of
// global arrays are not constant.
@(private)
PALETTES := [Palette]Palette_Info {
	.Fake_Parula = {"Fake Parula", .Bids, .Sequential, FAKE_PARULA[:]},
	.Inferno     = {"Inferno", .Bids, .Sequential, INFERNO[:]},
	.Magma       = {"Magma", .Bids, .Sequential, MAGMA[:]},
	.Plasma      = {"Plasma", .Bids, .Sequential, PLASMA[:]},
	.Viridis     = {"Viridis", .Bids, .Sequential, VIRIDIS[:]},
	.Acton       = {"Acton", .Crameri, .Sequential, ACTON[:]},
	.Bam         = {"Bam", .Crameri, .Diverging, BAM[:]},
	.Bamako      = {"Bamako", .Crameri, .Sequential, BAMAKO[:]},
	.Batlow      = {"Batlow", .Crameri, .Sequential, BATLOW[:]},
	.BatlowK     = {"BatlowK", .Crameri, .Sequential, BATLOWK[:]},
	.BatlowW     = {"BatlowW", .Crameri, .Sequential, BATLOWW[:]},
	.Berlin      = {"Berlin", .Crameri, .Diverging, BERLIN[:]},
	.Bilbao      = {"Bilbao", .Crameri, .Sequential, BILBAO[:]},
	.Broc        = {"Broc", .Crameri, .Diverging, BROC[:]},
	.Buda        = {"Buda", .Crameri, .Sequential, BUDA[:]},
	.Bukavu      = {"Bukavu", .Crameri, .Multi_Sequential, BUKAVU[:]},
	.Cork        = {"Cork", .Crameri, .Diverging, CORK[:]},
	.Davos       = {"Davos", .Crameri, .Sequential, DAVOS[:]},
	.Delphi      = {"Delphi", .Crameri, .Diverging, DELPHI[:]},
	.Devon       = {"Devon", .Crameri, .Sequential, DEVON[:]},
	.Fes         = {"Fes", .Crameri, .Multi_Sequential, FES[:]},
	.Glasgow     = {"Glasgow", .Crameri, .Sequential, GLASGOW[:]},
	.GrayC       = {"GrayC", .Crameri, .Sequential, GRAYC[:]},
	.Hawaii      = {"Hawaii", .Crameri, .Sequential, HAWAII[:]},
	.Imola       = {"Imola", .Crameri, .Sequential, IMOLA[:]},
	.Lajolla     = {"Lajolla", .Crameri, .Sequential, LAJOLLA[:]},
	.Lapaz       = {"Lapaz", .Crameri, .Sequential, LAPAZ[:]},
	.Lipari      = {"Lipari", .Crameri, .Sequential, LIPARI[:]},
	.Lisbon      = {"Lisbon", .Crameri, .Diverging, LISBON[:]},
	.Managua     = {"Managua", .Crameri, .Diverging, MANAGUA[:]},
	.Navia       = {"Navia", .Crameri, .Sequential, NAVIA[:]},
	.Nuuk        = {"Nuuk", .Crameri, .Sequential, NUUK[:]},
	.Oleron      = {"Oleron", .Crameri, .Multi_Sequential, OLERON[:]},
	.Oslo        = {"Oslo", .Crameri, .Sequential, OSLO[:]},
	.Roma        = {"Roma", .Crameri, .Diverging, ROMA[:]},
	.Ston        = {"Ston", .Crameri, .Diverging, STON[:]},
	.Tofino      = {"Tofino", .Crameri, .Diverging, TOFINO[:]},
	.Tokyo       = {"Tokyo", .Crameri, .Sequential, TOKYO[:]},
	.Turku       = {"Turku", .Crameri, .Sequential, TURKU[:]},
	.Vanimo      = {"Vanimo", .Crameri, .Diverging, VANIMO[:]},
	.Vik         = {"Vik", .Crameri, .Diverging, VIK[:]},
	.Algae       = {"Algae", .Cmocean, .Sequential, ALGAE[:]},
	.Amp         = {"Amp", .Cmocean, .Sequential, AMP[:]},
	.Balance     = {"Balance", .Cmocean, .Diverging, BALANCE[:]},
	.Curl        = {"Curl", .Cmocean, .Diverging, CURL[:]},
	.Deep        = {"Deep", .Cmocean, .Sequential, DEEP[:]},
	.Delta       = {"Delta", .Cmocean, .Diverging, DELTA[:]},
	.Dense       = {"Dense", .Cmocean, .Sequential, DENSE[:]},
	.Diff        = {"Diff", .Cmocean, .Diverging, DIFF[:]},
	.Gray        = {"Gray", .Cmocean, .Sequential, GRAY[:]},
	.Haline      = {"Haline", .Cmocean, .Sequential, HALINE[:]},
	.Ice         = {"Ice", .Cmocean, .Sequential, ICE[:]},
	.Matter      = {"Matter", .Cmocean, .Sequential, MATTER[:]},
	.Oxy         = {"Oxy", .Cmocean, .Hybrid, OXY[:]},
	.Rain        = {"Rain", .Cmocean, .Sequential, RAIN[:]},
	.Solar       = {"Solar", .Cmocean, .Sequential, SOLAR[:]},
	.Speed       = {"Speed", .Cmocean, .Sequential, SPEED[:]},
	.Tarn        = {"Tarn", .Cmocean, .Diverging, TARN[:]},
	.Tempo       = {"Tempo", .Cmocean, .Sequential, TEMPO[:]},
	.Thermal     = {"Thermal", .Cmocean, .Sequential, THERMAL[:]},
	.Topo        = {"Topo", .Cmocean, .Multi_Sequential, TOPO[:]},
	.Turbid      = {"Turbid", .Cmocean, .Sequential, TURBID[:]},
	.Grayscale   = {"Grayscale", .Built_In, .Sequential, GRAYSCALE[:]},
}

palette_info :: proc(palette: Palette) -> Palette_Info {
	return PALETTES[palette]
}

@(rodata, private)
GRAYSCALE := [2][3]f32{{0, 0, 0}, {1, 1, 1}}

@(private)
srgb_to_linear :: proc(color: [3]f32) -> [3]f32 {
	linear: [3]f32
	for c, i in color {
		linear[i] = c / 12.92 if c <= 0.04045 else math.pow((c + 0.055) / 1.055, 2.4)
	}
	return linear
}

// The preview uses the same stops and linear interpolation as the renderer.
palette_color_srgb :: proc(palette: Palette, t: f32) -> [3]f32 {
	stops := PALETTES[palette].samples
	position := clamp(t, 0, 1) * f32(len(stops) - 1)
	i := int(position)
	weight := position - f32(i)
	linear := srgb_to_linear(stops[i]) * (1 - weight) + srgb_to_linear(stops[min(i + 1, len(stops) - 1)]) * weight
	color: [3]f32
	for c, channel in linear {
		color[channel] = 12.92 * c if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
	}
	return color
}
