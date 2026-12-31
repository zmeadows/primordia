use eframe::egui::{self, Color32, FontId, RichText, Stroke, TextStyle};

pub(super) const CONTROL: f32 = 25.;

#[derive(Clone, Copy, Default, PartialEq)]
pub(super) enum Theme {
    #[default]
    Kanagawa,
    Gruvbox,
}

pub(super) struct Colors {
    pub panel: Color32,
    pub viewport: Color32,
    raised: Color32,
    pub recessed: Color32,
    border: Color32,
    separator: Color32,
    text: Color32,
    pub secondary: Color32,
    pub accent: Color32,
    selection: Color32,
    hover: Color32,
    pub running: Color32,
    pub paused: Color32,
    warning: Color32,
    error: Color32,
}

const fn rgb(hex: u32) -> Color32 {
    let [_, r, g, b] = hex.to_be_bytes();
    Color32::from_rgb(r, g, b)
}

impl Theme {
    pub fn name(self) -> &'static str {
        match self {
            Self::Kanagawa => "Kanagawa Wave",
            Self::Gruvbox => "Gruvbox Material Dark",
        }
    }

    pub fn colors(self) -> Colors {
        match self {
            Self::Kanagawa => Colors {
                panel: rgb(0x1f1f28),
                viewport: rgb(0x16161d),
                raised: rgb(0x2a2a37),
                recessed: rgb(0x181820),
                border: rgb(0x45455a),
                separator: rgb(0x363646),
                text: rgb(0xdcd7ba),
                secondary: rgb(0x9cabca),
                accent: rgb(0x7fb4ca),
                selection: rgb(0x2d4f67),
                hover: rgb(0x363646),
                running: rgb(0x7aa89f),
                paused: rgb(0xe6c384),
                warning: rgb(0xff9e3b),
                error: rgb(0xff5d62),
            },
            Self::Gruvbox => Colors {
                panel: rgb(0x282828),
                viewport: rgb(0x1b1b1b),
                raised: rgb(0x32302f),
                recessed: rgb(0x1d2021),
                border: rgb(0x5a524c),
                separator: rgb(0x45403d),
                text: rgb(0xd4be98),
                secondary: rgb(0xa89984),
                accent: rgb(0xe78a4e),
                selection: rgb(0x594533),
                hover: rgb(0x45403d),
                running: rgb(0xa9b665),
                paused: rgb(0xd8a657),
                warning: rgb(0xe78a4e),
                error: rgb(0xea6962),
            },
        }
    }

    pub fn apply(self, ctx: &egui::Context) {
        let c = self.colors();
        ctx.set_theme(egui::Theme::Dark);
        ctx.global_style_mut(|style| {
            style.text_styles = [
                (TextStyle::Small, FontId::proportional(12.)),
                (TextStyle::Body, FontId::proportional(14.)),
                (TextStyle::Button, FontId::proportional(14.)),
                (TextStyle::Heading, FontId::proportional(17.)),
                (TextStyle::Monospace, FontId::monospace(14.)),
            ]
            .into();
            style.animation_time = 0.;
            style.spacing.interact_size = egui::vec2(CONTROL, CONTROL);
            style.spacing.item_spacing = egui::vec2(7., 5.);
            style.spacing.button_padding = egui::vec2(8., 3.);
            let v = &mut style.visuals;
            v.panel_fill = c.panel;
            v.window_fill = c.panel;
            v.window_stroke = Stroke::new(1., c.border);
            v.window_corner_radius = egui::CornerRadius::ZERO;
            v.menu_corner_radius = egui::CornerRadius::ZERO;
            v.faint_bg_color = c.raised;
            v.extreme_bg_color = c.recessed;
            v.text_edit_bg_color = Some(c.recessed);
            v.weak_text_color = Some(c.secondary);
            v.disabled_alpha = 0.56;
            v.selection.bg_fill = c.selection;
            v.selection.stroke = Stroke::new(1., c.text);
            v.text_cursor.stroke = Stroke::new(1.5, c.accent);
            v.hyperlink_color = c.accent;
            v.warn_fg_color = c.warning;
            v.error_fg_color = c.error;
            let widget = |fill, edge| egui::style::WidgetVisuals {
                bg_fill: fill,
                weak_bg_fill: fill,
                bg_stroke: Stroke::new(1., edge),
                fg_stroke: Stroke::new(1.5, c.text),
                corner_radius: egui::CornerRadius::ZERO,
                expansion: 0.,
            };
            v.widgets.noninteractive = widget(c.panel, c.separator);
            v.widgets.inactive = widget(c.raised, c.border);
            v.widgets.hovered = widget(c.hover, c.secondary);
            v.widgets.active = widget(c.selection, c.accent);
            v.widgets.open = v.widgets.active;
        });
        ctx.request_repaint();
    }
}

pub(super) fn wordmark() -> RichText {
    RichText::new("Primordia")
        .font(FontId::monospace(19.))
        .strong()
}

pub(super) fn caption(title: &str) -> RichText {
    RichText::new(title)
        .small()
        .strong()
        .extra_letter_spacing(1.)
}
