//! Original sRGB stops in selector order. See assets/palettes/NOTICE.md.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Classification {
    Sequential,
    Diverging,
    MultiSequential,
    Hybrid,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    pub name: &'static str,
    pub collection: &'static str,
    pub class: Classification,
    pub(super) first: u32,
    count: u32,
}

impl Palette {
    pub fn samples(self) -> u32 {
        self.count
    }
}

pub(super) fn linear(c: f64) -> f32 {
    if c <= 0.04045 {
        (c / 12.92) as f32
    } else {
        ((c + 0.055) / 1.055).powf(2.4) as f32
    }
}

// One immutable storage buffer for all palettes. vec4f stride, RGB only.
#[cfg_attr(not(test), expect(dead_code, reason = "awaiting the fused renderer"))]
pub(super) fn linear_stops() -> Vec<u8> {
    let data = include_bytes!("../../assets/palettes/srgb.f32le");
    let mut bytes = Vec::with_capacity(data.len() / 12 * 16);
    for rgb in data.as_chunks::<12>().0 {
        for &c in rgb.as_chunks::<4>().0 {
            bytes.extend_from_slice(&linear(f64::from(f32::from_le_bytes(c))).to_le_bytes());
        }
        bytes.extend_from_slice(&0u32.to_le_bytes());
    }
    bytes
}

const fn palette(
    name: &'static str,
    collection: &'static str,
    class: Classification,
    first: u32,
    count: u32,
) -> Palette {
    Palette {
        name,
        collection,
        class,
        first,
        count,
    }
}

use Classification::*;
pub const INFERNO: Palette = palette("Inferno", "BIDS", Sequential, 0, 256);
pub const MAGMA: Palette = palette("Magma", "BIDS", Sequential, 256, 256);
pub const PLASMA: Palette = palette("Plasma", "BIDS", Sequential, 512, 256);
pub const VIRIDIS: Palette = palette("Viridis", "BIDS", Sequential, 768, 256);
pub const ACTON: Palette = palette("Acton", "Crameri", Sequential, 1024, 256);
pub const BAM: Palette = palette("Bam", "Crameri", Diverging, 1280, 256);
pub const BAMAKO: Palette = palette("Bamako", "Crameri", Sequential, 1536, 256);
pub const BATLOW: Palette = palette("Batlow", "Crameri", Sequential, 1792, 256);
pub const BATLOWK: Palette = palette("BatlowK", "Crameri", Sequential, 2048, 256);
pub const BATLOWW: Palette = palette("BatlowW", "Crameri", Sequential, 2304, 256);
pub const BERLIN: Palette = palette("Berlin", "Crameri", Diverging, 2560, 256);
pub const BILBAO: Palette = palette("Bilbao", "Crameri", Sequential, 2816, 256);
pub const BROC: Palette = palette("Broc", "Crameri", Diverging, 3072, 256);
pub const BUDA: Palette = palette("Buda", "Crameri", Sequential, 3328, 256);
pub const BUKAVU: Palette = palette("Bukavu", "Crameri", MultiSequential, 3584, 256);
pub const CORK: Palette = palette("Cork", "Crameri", Diverging, 3840, 256);
pub const DAVOS: Palette = palette("Davos", "Crameri", Sequential, 4096, 256);
pub const DELPHI: Palette = palette("Delphi", "Crameri", Diverging, 4352, 256);
pub const DEVON: Palette = palette("Devon", "Crameri", Sequential, 4608, 256);
pub const FES: Palette = palette("Fes", "Crameri", MultiSequential, 4864, 256);
pub const GLASGOW: Palette = palette("Glasgow", "Crameri", Sequential, 5120, 256);
pub const GRAYC: Palette = palette("GrayC", "Crameri", Sequential, 5376, 256);
pub const HAWAII: Palette = palette("Hawaii", "Crameri", Sequential, 5632, 256);
pub const IMOLA: Palette = palette("Imola", "Crameri", Sequential, 5888, 256);
pub const LAJOLLA: Palette = palette("Lajolla", "Crameri", Sequential, 6144, 256);
pub const LAPAZ: Palette = palette("Lapaz", "Crameri", Sequential, 6400, 256);
pub const LIPARI: Palette = palette("Lipari", "Crameri", Sequential, 6656, 256);
pub const LISBON: Palette = palette("Lisbon", "Crameri", Diverging, 6912, 256);
pub const MANAGUA: Palette = palette("Managua", "Crameri", Diverging, 7168, 256);
pub const NAVIA: Palette = palette("Navia", "Crameri", Sequential, 7424, 256);
pub const NUUK: Palette = palette("Nuuk", "Crameri", Sequential, 7680, 256);
pub const OLERON: Palette = palette("Oleron", "Crameri", MultiSequential, 7936, 256);
pub const OSLO: Palette = palette("Oslo", "Crameri", Sequential, 8192, 256);
pub const ROMA: Palette = palette("Roma", "Crameri", Diverging, 8448, 256);
pub const STON: Palette = palette("Ston", "Crameri", Diverging, 8704, 256);
pub const TOFINO: Palette = palette("Tofino", "Crameri", Diverging, 8960, 256);
pub const TOKYO: Palette = palette("Tokyo", "Crameri", Sequential, 9216, 256);
pub const TURKU: Palette = palette("Turku", "Crameri", Sequential, 9472, 256);
pub const VANIMO: Palette = palette("Vanimo", "Crameri", Diverging, 9728, 256);
pub const VIK: Palette = palette("Vik", "Crameri", Diverging, 9984, 256);
pub const ALGAE: Palette = palette("Algae", "cmocean", Sequential, 10240, 256);
pub const AMP: Palette = palette("Amp", "cmocean", Sequential, 10496, 256);
pub const BALANCE: Palette = palette("Balance", "cmocean", Diverging, 10752, 256);
pub const CURL: Palette = palette("Curl", "cmocean", Diverging, 11008, 512);
pub const DEEP: Palette = palette("Deep", "cmocean", Sequential, 11520, 256);
pub const DELTA: Palette = palette("Delta", "cmocean", Diverging, 11776, 512);
pub const DENSE: Palette = palette("Dense", "cmocean", Sequential, 12288, 256);
pub const DIFF: Palette = palette("Diff", "cmocean", Diverging, 12544, 256);
pub const GRAY: Palette = palette("Gray", "cmocean", Sequential, 12800, 256);
pub const HALINE: Palette = palette("Haline", "cmocean", Sequential, 13056, 256);
pub const ICE: Palette = palette("Ice", "cmocean", Sequential, 13312, 256);
pub const MATTER: Palette = palette("Matter", "cmocean", Sequential, 13568, 256);
pub const OXY: Palette = palette("Oxy", "cmocean", Hybrid, 13824, 256);
pub const RAIN: Palette = palette("Rain", "cmocean", Sequential, 14080, 256);
pub const SOLAR: Palette = palette("Solar", "cmocean", Sequential, 14336, 256);
pub const SPEED: Palette = palette("Speed", "cmocean", Sequential, 14592, 256);
pub const TARN: Palette = palette("Tarn", "cmocean", Diverging, 14848, 256);
pub const TEMPO: Palette = palette("Tempo", "cmocean", Sequential, 15104, 256);
pub const THERMAL: Palette = palette("Thermal", "cmocean", Sequential, 15360, 256);
pub const TOPO: Palette = palette("Topo", "cmocean", MultiSequential, 15616, 256);
pub const TURBID: Palette = palette("Turbid", "cmocean", Sequential, 15872, 256);
pub const GRAYSCALE: Palette = palette("Grayscale", "Built-in", Sequential, 16128, 2);

pub const ALL: &[Palette] = &[
    INFERNO, MAGMA, PLASMA, VIRIDIS, ACTON, BAM, BAMAKO, BATLOW, BATLOWK, BATLOWW, BERLIN, BILBAO,
    BROC, BUDA, BUKAVU, CORK, DAVOS, DELPHI, DEVON, FES, GLASGOW, GRAYC, HAWAII, IMOLA, LAJOLLA,
    LAPAZ, LIPARI, LISBON, MANAGUA, NAVIA, NUUK, OLERON, OSLO, ROMA, STON, TOFINO, TOKYO, TURKU,
    VANIMO, VIK, ALGAE, AMP, BALANCE, CURL, DEEP, DELTA, DENSE, DIFF, GRAY, HALINE, ICE, MATTER,
    OXY, RAIN, SOLAR, SPEED, TARN, TEMPO, THERMAL, TOPO, TURBID, GRAYSCALE,
];
