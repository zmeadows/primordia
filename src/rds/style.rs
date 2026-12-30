//! Editable scientific appearance. Camera and sampling are independent of the view.

use super::{Equilibrium, Field, Observable::*, Species::*, palettes::*};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Interpretation {
    Magnitude,
    Signed,
    /// Show the active curvature or shape weight. Automatic lines still
    /// trace signed observable levels. No second attenuation is applied.
    Confidence,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fill {
    Continuous,
    /// 2–65 includes a band for every interval between up to 64 lines.
    Bands(u32),
    Uniform,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Background {
    Neutral,
    /// sRGB, each channel in [0,1].
    Custom([f64; 3]),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Levels {
    /// 1–64 interior thresholds, before expanding signed magnitudes.
    Automatic(u32),
    /// 1–64 distinct levels in the observable's original units.
    Explicit(Vec<f64>),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Contours {
    pub levels: Levels,
    /// Diameter in pixels when the short fitted side is 1080 pixels.
    pub thickness: f64,
    pub opacity: f64,
    /// sRGB, each channel in [0,1].
    pub color: [f64; 3],
}

impl Default for Contours {
    fn default() -> Self {
        Self {
            levels: Levels::Automatic(8),
            thickness: 1.0,
            opacity: 1.0,
            color: [0.12, 0.14, 0.16],
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Style {
    pub interpretation: Interpretation,
    pub palette: Palette,
    pub reversed: bool,
    pub fill: Fill,
    pub background: Background,
    pub contours: Option<Contours>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Visualization {
    pub field: Field,
    pub style: Style,
}

impl Default for Visualization {
    fn default() -> Self {
        Self {
            field: Concentration(B).defaults(),
            style: Style {
                interpretation: Interpretation::Magnitude,
                palette: INFERNO,
                reversed: false,
                fill: Fill::Continuous,
                background: Background::Neutral,
                contours: None,
            },
        }
    }
}

/// Fresh values for editing. Red exists even when the blue branch is absent.
pub fn visualizations() -> [(&'static str, Visualization); 10] {
    use Interpretation::*;
    let preset = |observable: super::Observable, palette, interpretation| Visualization {
        field: observable.defaults(),
        style: Style {
            palette,
            interpretation,
            ..Visualization::default().style
        },
    };
    let mut ink = Visualization::default();
    ink.style.fill = Fill::Uniform;
    ink.style.background = Background::Custom([0.95, 0.93, 0.87]);
    ink.style.contours = Some(Contours::default());

    #[rustfmt::skip]
    let views = [
        ("Concentration B", Visualization::default()),
        ("Concentration A", preset(Concentration(A), MATTER, Magnitude)),
        ("Concentration deviation", preset(Deviation(B, Equilibrium::Red), VIK, Signed)),
        ("Species dynamics", preset(Rate(B), CURL, Signed)),
        ("Total concentration dynamics", preset(TotalRate, BERLIN, Signed)),
        ("Dynamical activity", preset(Activity, BATLOW, Magnitude)),
        ("Level-set curvature", preset(Curvature(B), ROMA, Signed)),
        ("Hessian shape index", preset(Shape(B), BALANCE, Signed)),
        ("Gradient magnitude", preset(Gradient(B), HALINE, Magnitude)),
        ("Concentration contours", ink),
    ];
    views
}
