//! Editable scientific appearance. Camera and sampling are independent of the view.

use super::{Equilibrium, Field, Observable::*, Species::*, palettes::*};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Interpretation {
    Magnitude,
    Signed,
    /// Show the active curvature or shape weight without attenuating it again.
    Confidence,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Fill {
    Continuous,
    /// 2–65 bands. An interior boundary belongs to the higher band.
    Bands(u32),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Background {
    Neutral,
    /// sRGB, each channel in [0,1].
    Custom([f64; 3]),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Style {
    pub interpretation: Interpretation,
    pub palette: Palette,
    pub reversed: bool,
    pub fill: Fill,
    pub background: Background,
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
    let mut bands = Visualization::default();
    bands.style.fill = Fill::Bands(10);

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
        ("Concentration bands", bands),
    ];
    views
}
