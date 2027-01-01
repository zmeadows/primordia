use super::{
    rds::GrayScott,
    theme::{self, CONTROL, Colors, Theme},
};
use eframe::egui::{self, Align, Button, Frame, Key, Margin, Panel, Popup, Stroke, Ui, vec2};

const TOOLBAR: f32 = 42.;
const STRIP: f32 = 26.;
const THEME: f32 = 1560.;
const NAVIGATION: f32 = 1080.;
const FULL: f32 = 1280.;
const COMPACT: f32 = 900.;
const REGENERATE: f32 = 610.;
const STATUS: f32 = 460.;

#[derive(Clone, Copy, PartialEq)]
enum Side {
    Simulation,
    Visualization,
}

impl Side {
    fn title(self) -> &'static str {
        match self {
            Self::Simulation => "Simulation",
            Self::Visualization => "Visualization",
        }
    }

    fn show(self, ui: &mut Ui, mode: &mut GrayScott, colors: &Colors, max: f32) -> bool {
        let title = self.title();
        let (panel, direction) = match self {
            Self::Simulation => (Panel::left(title), -1.),
            Self::Visualization => (Panel::right(title), 1.),
        };
        let frame = Frame::new()
            .fill(colors.panel)
            .inner_margin(Margin::symmetric(14, 8));
        let panel = panel
            .default_size(320.)
            .size_range(248. ..=max)
            .frame(frame);
        let id = ui.make_persistent_id(title);
        let previous = egui::PanelState::load(ui.ctx(), id);
        let response = panel.show(ui, |ui| {
            let close = |ui: &mut Ui| {
                let button = Button::new(chevron(vec2(direction, 0.))).frame_when_inactive(false);
                ui.add(button).on_hover_text("Collapse").clicked()
            };
            let header = ui.horizontal(|ui| match self {
                Self::Simulation => {
                    ui.heading(title);
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), close)
                        .inner
                }
                Self::Visualization => {
                    let clicked = close(ui);
                    ui.heading(title);
                    clicked
                }
            });
            ui.separator();
            if self == Self::Simulation && ui.available_height() > 90. {
                Panel::bottom("export")
                    .exact_size(40.)
                    .frame(Frame::new())
                    .show(ui, |ui| {
                        ui.horizontal_centered(|ui| {
                            ui.disable();
                            let width = (ui.available_width() - ui.spacing().item_spacing.x) / 2.;
                            for label in ["Export image", "Export video"] {
                                ui.add_sized([width.floor(), CONTROL], Button::new(label));
                            }
                        });
                    });
            }
            egui::ScrollArea::vertical()
                .auto_shrink(false)
                .min_scrolled_height(0.)
                .show(ui, |ui| match self {
                    Self::Simulation => mode.simulation(ui, colors),
                    Self::Visualization => mode.visualization(ui, colors),
                });
            header.inner
        });
        preserve_size(ui, id, previous, 0, max);
        let rect = response.response.rect;
        let edge = if self == Self::Simulation {
            rect.right_center()
        } else {
            rect.left_center()
        };
        grip(ui, edge + vec2(direction, 0.), vec2(2., 36.));
        response.inner
    }

    fn icon(self) -> egui::Atom<'static> {
        egui::Atom::paint(vec2(15., 12.), move |ui, args| {
            let stroke = Stroke::new(1., args.fallback_text_color);
            let x = match self {
                Self::Simulation => args.rect.left() + 5.,
                Self::Visualization => args.rect.right() - 5.,
            };
            ui.painter()
                .rect_stroke(args.rect, 0., stroke, egui::StrokeKind::Inside);
            ui.painter().vline(x, args.rect.y_range(), stroke);
        })
    }
}

pub(super) struct Layout {
    theme: Theme,
    hidden: bool,
    // The single-sidebar layout never overwrites desktop preferences.
    open: [bool; 2],
    compact: Option<Side>,
    timeline: bool,
    // Snapshot before egui processes Escape, which can clear focus at begin_pass.
    pub keyboard_owned: bool,
}

impl Layout {
    pub fn new(ctx: &egui::Context) -> Self {
        let theme = Theme::default();
        theme.apply(ctx);
        Self {
            theme,
            hidden: false,
            open: [true; 2],
            compact: None,
            timeline: false,
            keyboard_owned: false,
        }
    }

    fn shortcuts(&mut self, ctx: &egui::Context, mode: &mut GrayScott) {
        if ctx.current_pass_index() != 0 || self.keyboard_owned && !self.hidden {
            return;
        }
        // egui has classified repeats by this point. Consume bare shortcuts
        // before focused widgets can interpret Space as a click.
        let mut toggle_interface = false;
        let mut space = false;
        #[cfg(not(target_arch = "wasm32"))]
        let mut fullscreen = None;
        ctx.input_mut(|input| {
            #[cfg(not(target_arch = "wasm32"))]
            let on = input.viewport().fullscreen.unwrap_or(false);
            input.events.retain(|event| {
                let egui::Event::Key {
                    key,
                    pressed: true,
                    repeat,
                    modifiers,
                    ..
                } = event
                else {
                    return true;
                };
                if modifiers.any() {
                    return true;
                }
                if mode.navigation_key(*key, *repeat) {
                    return false;
                }
                if *repeat {
                    return true;
                }
                match key {
                    Key::Tab => toggle_interface = true,
                    Key::Space => space = true,
                    Key::Escape if self.hidden => toggle_interface = true,
                    #[cfg(not(target_arch = "wasm32"))]
                    Key::Escape if on => fullscreen = Some(false),
                    #[cfg(not(target_arch = "wasm32"))]
                    Key::F | Key::F11 => fullscreen = Some(!on),
                    _ => return true,
                }
                false
            });
        });
        if toggle_interface {
            ctx.memory_mut(|m| m.move_focus(egui::FocusDirection::None));
            self.hidden = !self.hidden;
        }
        if space {
            mode.toggle_playback();
        }
        #[cfg(not(target_arch = "wasm32"))]
        if let Some(fullscreen) = fullscreen {
            ctx.send_viewport_cmd(egui::ViewportCommand::Fullscreen(fullscreen));
        }
    }

    pub fn show(&mut self, ui: &mut Ui, mode: &mut GrayScott) {
        self.shortcuts(ui.ctx(), mode);
        let colors = &self.theme.colors();
        if !self.hidden {
            let width = ui.available_width();
            let compact = width < COMPACT;
            let sides = [Side::Simulation, Side::Visualization];
            let shown = if compact {
                sides.map(|side| self.compact == Some(side))
            } else {
                self.open
            };
            let mut toggle = self.toolbar(ui, mode, shown, width, colors);
            self.timeline(ui, colors);
            let both = shown == [true; 2];
            let limit = if both {
                (width - 320.) / 2.
            } else {
                width - (width * 0.4).min(320.)
            };
            for side in sides {
                if !shown[side as usize] {
                    continue;
                }
                if side.show(ui, mode, colors, limit.clamp(248., 520.).floor()) {
                    toggle = Some(side);
                }
            }
            if let Some(side) = toggle {
                if compact {
                    self.compact = (self.compact != Some(side)).then_some(side);
                } else {
                    self.open[side as usize] ^= true;
                }
                ui.ctx().request_repaint();
            }
        }
        egui::CentralPanel::no_frame()
            .frame(
                Frame::new()
                    .fill(colors.viewport)
                    .inner_margin(if self.hidden { 0 } else { 12 }),
            )
            .show(ui, |ui| mode.viewport(ui));
    }

    fn toolbar(
        &mut self,
        ui: &mut Ui,
        mode: &mut GrayScott,
        shown: [bool; 2],
        width: f32,
        colors: &Colors,
    ) -> Option<Side> {
        let mut toggle = None;
        let frame = Frame::new()
            .fill(colors.panel)
            .inner_margin(Margin::symmetric(12, 0));
        Panel::top("toolbar")
            .exact_size(TOOLBAR)
            .frame(frame)
            .show(ui, |ui| {
                ui.horizontal_centered(|ui| {
                    let spacing = ((width - FULL) * 0.05).clamp(4., 8.);
                    ui.spacing_mut().item_spacing.x = spacing;
                    let gap = ((width - 1360.) * 0.095).clamp(6., 156.);
                    let divider = |ui: &mut Ui| {
                        ui.add(egui::Separator::default().spacing(gap).shrink(10.));
                    };
                    if width >= FULL {
                        ui.label(theme::wordmark());
                        divider(ui);
                    }
                    if width >= COMPACT {
                        ui.label("Gray–Scott");
                        divider(ui);
                    }
                    if width >= STATUS {
                        mode.status(ui, colors, width >= FULL);
                        divider(ui);
                    }
                    ui.push_id("play", |ui| mode.play(ui));
                    if width >= REGENERATE {
                        mode.regenerate(ui);
                    }
                    if width >= COMPACT {
                        divider(ui);
                        mode.speed(ui, colors);
                    }
                    if width >= NAVIGATION {
                        divider(ui);
                        mode.navigation_controls(ui);
                    }
                    ui.with_layout(egui::Layout::right_to_left(Align::Center), |ui| {
                        self.more(ui, mode, width, colors);
                        if width >= THEME {
                            egui::ComboBox::from_id_salt("theme")
                                .selected_text(self.theme.name())
                                .width(184.)
                                .show_ui(ui, |ui| self.themes(ui));
                            divider(ui);
                        }
                        for side in [Side::Visualization, Side::Simulation] {
                            let button = Button::new(side.icon()).selected(shown[side as usize]);
                            if ui.add(button).on_hover_text(side.title()).clicked() {
                                toggle = Some(side);
                            }
                        }
                    });
                });
            });
        toggle
    }

    fn more(&mut self, ui: &mut Ui, mode: &mut GrayScott, width: f32, colors: &Colors) {
        let more = ui.button("…").on_hover_text("More controls");
        Popup::from_toggle_button_response(&more)
            .close_behavior(egui::PopupCloseBehavior::CloseOnClickOutside)
            .width(250.)
            .show(|ui| {
                let height = (ui.ctx().content_rect().height() - 64.).max(0.);
                ui.set_max_height(height);
                egui::ScrollArea::vertical()
                    .auto_shrink([false, true])
                    .show(ui, |ui| {
                        if width < COMPACT {
                            ui.heading("Gray–Scott");
                            if width < STATUS {
                                ui.horizontal(|ui| mode.status(ui, colors, false));
                            }
                            if width < REGENERATE {
                                ui.horizontal(|ui| mode.regenerate(ui));
                            }
                            ui.horizontal(|ui| mode.speed(ui, colors));
                            ui.separator();
                        }
                        if width < NAVIGATION {
                            ui.horizontal(|ui| mode.navigation_controls(ui));
                            ui.separator();
                        }
                        if width < THEME {
                            self.themes(ui);
                            ui.separator();
                        }
                        if ui.button("Hide interface    [Tab]").clicked() {
                            self.hidden = true;
                            ui.close();
                        }
                        #[cfg(not(target_arch = "wasm32"))]
                        if ui.button("Fullscreen    [F or F11]").clicked() {
                            let on = ui.input(|i| i.viewport().fullscreen.unwrap_or(false));
                            ui.ctx()
                                .send_viewport_cmd(egui::ViewportCommand::Fullscreen(!on));
                            ui.close();
                        }
                    });
            });
    }

    fn themes(&mut self, ui: &mut Ui) {
        for theme in [Theme::Kanagawa, Theme::Gruvbox] {
            if ui
                .selectable_value(&mut self.theme, theme, theme.name())
                .clicked()
            {
                self.theme.apply(ui.ctx());
                ui.close();
            }
        }
    }

    fn timeline(&mut self, ui: &mut Ui, colors: &Colors) {
        let max = (ui.available_height() - 180.)
            .min(ui.available_height() * 0.55)
            .floor();
        let expanded = self.timeline && max >= 72.;
        let title = if expanded {
            "timeline"
        } else {
            "timeline strip"
        };
        let panel = Panel::bottom(title).frame(Frame::new().fill(colors.panel));
        let panel = if expanded {
            panel
                .resizable(true)
                .default_size(180.)
                .size_range(72. ..=max)
        } else {
            panel.exact_size(STRIP).resizable(false)
        };
        let id = ui.make_persistent_id(title);
        let previous = egui::PanelState::load(ui.ctx(), id);
        let response = panel.show(ui, |ui| {
            ui.take_available_space();
            let label = (
                chevron(if expanded { vec2(0., 1.) } else { vec2(1., 0.) }),
                theme::caption("TIMELINE"),
            );
            if ui
                .add_enabled(max >= 72., Button::new(label).frame_when_inactive(false))
                .clicked()
            {
                self.timeline = !expanded;
                ui.ctx().request_repaint();
            }
        });
        if expanded {
            preserve_size(ui, id, previous, 1, max);
            grip(
                ui,
                response.response.rect.center_top() + vec2(0., 1.),
                vec2(48., 2.),
            );
        }
    }
}

fn grip(ui: &Ui, center: egui::Pos2, size: egui::Vec2) {
    let rect = egui::Rect::from_center_size(center, size);
    ui.painter().rect_filled(
        rect,
        0.,
        ui.visuals().weak_text_color().gamma_multiply(0.65),
    );
}

fn chevron(dir: egui::Vec2) -> egui::Atom<'static> {
    egui::Atom::paint(vec2(10., 10.), move |ui, args| {
        let center = args.rect.center();
        let end = center - 2. * dir;
        let offset = 3.5 * dir.rot90();
        ui.painter().add(egui::Shape::line(
            vec![end - offset, center + 2. * dir, end + offset],
            Stroke::new(1.7, ui.visuals().weak_text_color()),
        ));
    })
}

// egui stores even a temporarily clamped size. Keep the preferred size unless
// the user resized below the constraint. PanelState stays the sole size owner.
fn preserve_size(ui: &Ui, id: egui::Id, previous: Option<egui::PanelState>, axis: usize, max: f32) {
    if previous.is_none_or(|s| s.size()[axis] > max)
        && egui::PanelState::load(ui.ctx(), id).is_some_and(|s| s.size()[axis] >= max)
    {
        ui.data_mut(|d| match previous {
            Some(before) => d.insert_persisted(id, before),
            None => d.remove::<egui::PanelState>(id),
        });
    }
}
