use super::{GrayScott, PRESET, Resources};
use crate::app::theme::{self, CONTROL, Colors};
use eframe::egui::{self, Align, Button, Layout, RichText, Ui, vec2};
use primordia::rds::{Configuration, Grid, Time};

impl GrayScott {
    pub(in crate::app) fn status(&self, ui: &mut Ui, colors: &Colors, full: bool) {
        let (state, color) = match self.resources {
            Resources::Failed(_) => ("Stopped", ui.visuals().error_fg_color),
            Resources::Creating(_) => ("Preparing", colors.secondary),
            Resources::Ready(_) if self.playback.paused => ("Paused", colors.paused),
            Resources::Ready(_) => ("Running", colors.running),
        };
        ui.add_sized(
            [72., CONTROL],
            egui::Label::new(RichText::new(state).strong().color(color)),
        );
        ui.label(if full { "Sim time" } else { "T" });
        let time = self
            .preview
            .submitted
            .as_ref()
            .map_or(0., |s| s.age.as_f64());
        ui.allocate_ui_with_layout(
            vec2(104., CONTROL),
            Layout::right_to_left(Align::Center),
            |ui| {
                ui.set_width(104.);
                let time = if time < 1e9 {
                    format!("{time:.2}")
                } else {
                    format!("{time:.5e}")
                };
                ui.label(RichText::new(time).monospace().color(colors.accent));
            },
        );
    }

    // Accumulate across UI passes. Frame service consumes each intent once.
    pub(in crate::app) fn toggle_playback(&mut self) {
        self.actions.toggle |= matches!(self.resources, Resources::Ready(_));
    }

    pub(in crate::app) fn play(&mut self, ui: &mut Ui) {
        let paused = self.playback.paused;
        let icon = egui::Atom::paint(vec2(10., 11.), move |ui, args| {
            let rect = args.rect;
            let color = args.fallback_text_color;
            if paused {
                ui.painter().add(egui::Shape::convex_polygon(
                    vec![rect.left_top(), rect.right_center(), rect.left_bottom()],
                    color,
                    egui::Stroke::NONE,
                ));
            } else {
                for x in [-3., 3.] {
                    let bar =
                        egui::Rect::from_center_size(rect.center() + vec2(x, 0.), vec2(3., 11.));
                    ui.painter().rect_filled(bar, 0., color);
                }
            }
        });
        let text = if paused { "Play" } else { "Pause" };
        let button = Button::new((icon, text))
            .min_size(vec2(82., CONTROL))
            .fill(ui.visuals().selection.bg_fill);
        if ui
            .add_enabled(matches!(self.resources, Resources::Ready(_)), button)
            .on_hover_text("Play / Pause  [Space]")
            .clicked()
        {
            self.toggle_playback();
        }
    }

    pub(in crate::app) fn regenerate(&mut self, ui: &mut Ui) {
        ui.add_enabled_ui(matches!(self.resources, Resources::Ready(_)), |ui| {
            self.actions.reset |= ui
                .button("Reset")
                .on_hover_text("Return to the initial state and pause")
                .clicked();
            self.actions.new_seed |= ui
                .button("New seed")
                .on_hover_text("Regenerate with the next seed")
                .clicked();
        });
    }

    pub(in crate::app) fn speed(&mut self, ui: &mut Ui, colors: &Colors) {
        ui.label("Speed");
        // Keep the same editor across toolbar and overflow layouts.
        ui.scope_builder(
            egui::UiBuilder::new().scope_id(egui::Id::unique("requested speed")),
            |ui| {
                ui.visuals_mut().widgets.inactive.weak_bg_fill = colors.recessed;
                ui.add_enabled(
                    !self.failed(),
                    egui::DragValue::new(&mut self.playback.requested)
                        .min_size(vec2(100., CONTROL))
                        .clip_text(true)
                        .speed(5.)
                        .range(1.0..=1_000_000.)
                        .max_decimals(1)
                        .update_while_editing(false)
                        .custom_parser(|s| {
                            s.parse::<f64>()
                                .ok()
                                .filter(|v| (1.0..=1_000_000.).contains(v))
                        }),
                );
            },
        );
        ui.weak("u/s");
        if ui
            .add_enabled(
                !self.failed(),
                Button::new("Max").selected(self.playback.maximum),
            )
            .on_hover_text("Maximum speed")
            .clicked()
        {
            self.actions.maximum = Some(!self.playback.maximum);
        }
    }

    pub(in crate::app) fn simulation(&mut self, ui: &mut Ui, colors: &Colors) {
        section(ui, colors, "PRESET");
        ui.label(PRESET.0);
        section(ui, colors, "GRID");
        let editable = self.can_configure();
        ui.add_enabled_ui(editable, |ui| {
            ui.horizontal(|ui| {
                let width = (ui.available_width() - 2. * ui.spacing().item_spacing.x) / 3.;
                for side in [512, 768, 1024] {
                    let selected = self.config.grid.width == side;
                    let label = RichText::new(format!("{side}²")).monospace();
                    if ui
                        .add_sized(
                            [width.floor(), CONTROL],
                            Button::new(label).selected(selected),
                        )
                        .clicked()
                        && !selected
                    {
                        self.actions.configure = Some(Configuration {
                            grid: Grid {
                                width: side,
                                height: side,
                            },
                            ..self.config
                        });
                    }
                }
            });
        });
        let advanced = self
            .preview
            .submitted
            .as_ref()
            .is_some_and(|s| s.age != Time::ZERO);
        if !self.failed() && (!self.playback.paused || advanced) {
            ui.weak("Reset to change the grid.");
        }
        section(ui, colors, "INITIAL CONDITIONS");
        row(
            ui,
            "Seed",
            RichText::new(self.config.generator.seed.to_string())
                .monospace()
                .color(colors.secondary),
        );
    }

    pub(in crate::app) fn visualization(&mut self, ui: &mut Ui, colors: &Colors) {
        section(ui, colors, "MATHEMATICAL FIELD");
        row(ui, "Observable", "Activity");
        section(ui, colors, "COLOR MAPPING");
        row(ui, "Palette", self.view.style.palette.name);
        let mut reversed = self.view.style.reversed;
        if ui
            .add_enabled(
                !self.failed(),
                egui::Checkbox::new(&mut reversed, "Reverse palette"),
            )
            .changed()
        {
            self.actions.reversed = Some(reversed);
        }
    }
}

fn section(ui: &mut Ui, colors: &Colors, title: &str) {
    ui.add_space(8.);
    ui.horizontal(|ui| {
        ui.label(theme::caption(title).color(colors.accent));
        ui.add(egui::Separator::default().horizontal());
    });
}

fn row(ui: &mut Ui, label: &str, value: impl Into<egui::WidgetText>) {
    ui.horizontal(|ui| {
        ui.label(label);
        ui.with_layout(Layout::right_to_left(Align::Center), |ui| ui.label(value));
    });
}
