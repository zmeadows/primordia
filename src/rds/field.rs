//! One active mathematical view of the reaction–diffusion state.

use super::Rates;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Species {
    A = 0,
    B = 1,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Equilibrium {
    Red,
    /// Higher-B branch, including the fold.
    Blue,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Observable {
    Concentration(Species),
    Deviation(Species, Equilibrium),
    Rate(Species),
    TotalRate,
    Activity,
    Curvature(Species),
    Shape(Species),
    Gradient(Species),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Transform {
    Linear,
    /// Knee in raw signal units.
    Asinh {
        knee: f64,
    },
    Square,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum FieldRange {
    Window {
        low: f64,
        high: f64,
    },
    /// Outer magnitude D. Signed observables use [-D,D], others [0,D].
    Limit(f64),
    /// Shape index always maps linearly on [-1,1].
    Fixed,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Field {
    pub observable: Observable,
    pub range: FieldRange,
    pub transform: Transform,
    /// Optional squared Hill blend on gradient magnitude (curvature) or
    /// curvedness (shape). Weight never determines validity or scales the signal.
    pub confidence_midpoint: Option<f64>,
}

impl Observable {
    pub fn is_signed(self) -> bool {
        !matches!(
            self,
            Self::Concentration(_) | Self::Activity | Self::Gradient(_)
        )
    }

    pub fn defaults(self) -> Field {
        use Equilibrium::*;
        use FieldRange::*;
        use Observable::*;
        use Species::*;
        use Transform::*;

        let (range, transform, confidence_midpoint) = match self {
            Concentration(species) => {
                let high = if species == A { 1.0 } else { 0.5 };
                (Window { low: 0.0, high }, Linear, None)
            }
            Deviation(A, Red) => (Limit(0.9), Linear, None),
            Deviation(B, Red) => (Limit(0.5), Linear, None),
            Deviation(A, Blue) => (Limit(0.6), Asinh { knee: 0.001 }, None),
            Deviation(B, Blue) => (Limit(0.4), Asinh { knee: 0.001 }, None),
            Rate(A) => (Limit(0.014), Asinh { knee: 1e-5 }, None),
            Rate(B) => (Limit(0.010), Asinh { knee: 1e-5 }, None),
            TotalRate => (Limit(0.006), Asinh { knee: 1e-5 }, None),
            Activity => (Limit(0.016), Asinh { knee: 1e-5 }, None),
            Curvature(_) => (Limit(0.8), Asinh { knee: 0.03 }, Some(0.001)),
            Shape(_) => (Fixed, Linear, Some(0.00003)),
            Gradient(A) => (Limit(0.16), Asinh { knee: 0.015 }, None),
            Gradient(B) => (Limit(0.12), Asinh { knee: 0.012 }, None),
        };
        Field {
            observable: self,
            range,
            transform,
            confidence_midpoint,
        }
    }
}

impl Field {
    /// Validate the active settings and resolve the concentration reference
    /// (window origin or equilibrium) and normalization span in canonical units.
    pub(super) fn reference_and_span(self, rates: Rates) -> Result<(f64, f64), &'static str> {
        use Observable::*;

        if let Transform::Asinh { knee } = self.transform
            && !(knee.is_finite() && knee > 0.0)
        {
            return Err("asinh knee must be finite and positive");
        }
        if let Some(mid) = self.confidence_midpoint {
            if !matches!(self.observable, Curvature(_) | Shape(_)) {
                return Err("confidence applies only to curvature and shape");
            }
            if !(mid.is_finite() && mid > 0.0) {
                return Err("confidence midpoint must be finite and positive");
            }
        }

        let (reference, span) = match (self.observable, self.range) {
            (Concentration(_), FieldRange::Window { low, high }) => (low, high - low),
            (Concentration(_), _) => return Err("concentration requires a window"),
            (Shape(_), FieldRange::Fixed) if self.transform == Transform::Linear => (0.0, 1.0),
            (Shape(_), _) => return Err("shape requires a fixed linear range"),
            (Deviation(species, equilibrium), FieldRange::Limit(d)) => {
                let pair = match equilibrium {
                    Equilibrium::Red => [1.0, 0.0],
                    Equilibrium::Blue => rates.blue_equilibrium()?,
                };
                (pair[species as usize], d)
            }
            (_, FieldRange::Limit(d)) => (0.0, d),
            _ => return Err("observable requires a magnitude limit"),
        };
        if !(span.is_finite() && span > 0.0) {
            return Err("window width or magnitude limit must be finite and positive");
        }
        Ok((reference, span))
    }
}
