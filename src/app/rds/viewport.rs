use super::{GrayScott, Resources};
use eframe::egui::{self, Color32, CursorIcon, Key, PointerButton, Rect, Sense, Shape, Stroke};
use primordia::rds::{Camera, Grid};

#[derive(Default)]
enum Navigation {
    #[default]
    Fit,
    Manual {
        center: [f64; 2],
        zoom: f64,
    },
}

#[derive(Default)]
pub(super) struct Viewport {
    // Physical edges of the final layout pass, including the panel inset.
    origin: egui::Vec2,
    pub size: [u32; 2],
    navigation: Navigation,
    grid: bool,
}

#[derive(Clone, Copy, PartialEq)]
pub(super) struct Image {
    pub camera: Camera,
    pub pixels: [u32; 2],
    // In physical pixels relative to the viewport at submission.
    offset: [u32; 2],
}

fn scale(pixels: [u32; 2], extent: [f64; 2]) -> f64 {
    (f64::from(pixels[0]) / extent[0]).min(f64::from(pixels[1]) / extent[1])
}

impl Image {
    // Domain origin relative to the rendered rectangle. Use the renderer's
    // common scale, including the rounded short side of a fitted image.
    fn transform(self) -> ([f64; 2], f64) {
        let zoom = scale(self.pixels, self.camera.extent);
        let origin =
            std::array::from_fn(|a| 0.5 * f64::from(self.pixels[a]) - self.camera.center[a] * zoom);
        (origin, zoom)
    }
}

impl Viewport {
    fn limit_zoom(&self, grid: Grid, zoom: f64) -> f64 {
        let fit = scale(self.size, Camera::full(grid).extent);
        zoom.clamp((0.5 * fit).min(1.), fit.max(128.))
    }

    pub fn fit(&mut self) {
        self.navigation = Navigation::Fit;
    }

    fn actual_size(&mut self, grid: Grid) {
        let center = match self.navigation {
            Navigation::Fit => Camera::full(grid).center,
            Navigation::Manual { center, .. } => center,
        };
        self.navigation = Navigation::Manual { center, zoom: 1. };
    }

    fn pan(&mut self, delta: [f64; 2]) {
        // There is no movable axis in Fit.
        if let Navigation::Manual { center, zoom } = &mut self.navigation {
            for a in 0..2 {
                center[a] -= delta[a] / *zoom;
            }
        }
    }

    fn zoom(&mut self, grid: Grid, pointer: [f64; 2], factor: f64) {
        if factor == 1. || !factor.is_finite() || factor <= 0. {
            return;
        }
        // A drag or resize in this same pass may have moved the whole
        // domain outside the viewport. Anchor against the bounded image.
        self.constrain(grid);
        let image = self.image(grid);
        let (origin, old) = image.transform();
        let zoom = self.limit_zoom(grid, old * factor);
        if zoom == old {
            return;
        }
        let mut center = [0.; 2];
        for a in 0..2 {
            let cell = (pointer[a] - f64::from(image.offset[a]) - origin[a]) / old;
            center[a] = cell - (pointer[a] - 0.5 * f64::from(self.size[a])) / zoom;
        }
        self.navigation = Navigation::Manual { center, zoom };
    }

    pub fn constrain(&mut self, grid: Grid) {
        let Navigation::Manual { mut center, zoom } = self.navigation else {
            return;
        };
        let cells = Camera::full(grid).extent;
        let zoom = self.limit_zoom(grid, zoom);
        for a in 0..2 {
            // Leave at most a tenth of a cropped axis empty at either edge.
            let span = f64::from(self.size[a]) / zoom;
            center[a] = if span >= cells[a] {
                0.5 * cells[a]
            } else {
                center[a].clamp(0.4 * span, cells[a] - 0.4 * span)
            };
        }
        self.navigation = Navigation::Manual { center, zoom };
    }

    pub fn image(&self, grid: Grid) -> Image {
        let mut camera = Camera::full(grid);
        let mut offset = [0; 2];
        let mut pixels = [0; 2];
        match self.navigation {
            Navigation::Fit => {
                let fit = scale(self.size, camera.extent);
                for a in 0..2 {
                    pixels[a] = (camera.extent[a] * fit).round().max(1.) as u32;
                    offset[a] = (self.size[a] - pixels[a]) / 2;
                }
            }
            Navigation::Manual { center, zoom } => {
                for a in 0..2 {
                    let side = f64::from(self.size[a]);
                    let length = camera.extent[a] * zoom;
                    if length < 1. {
                        // A temporarily tiny viewport can miss every pixel
                        // center on a thin axis. Sample its midpoint once.
                        offset[a] = (self.size[a] - 1) / 2;
                        pixels[a] = 1;
                        camera.extent[a] = 1. / zoom;
                        continue;
                    }
                    let mut start = 0.5 * side - center[a] * zoom;
                    if zoom == 1. {
                        // Snap only the derived translation. Keep fractional drag
                        // motion and avoid walking a pixel on every parity change.
                        start = start.round();
                    }
                    // Keep exactly the pixel centers in [start, start + length).
                    let edge = |p: f64| (p - 0.5).ceil().clamp(0., side) as u32;
                    offset[a] = edge(start);
                    pixels[a] = edge(start + length) - offset[a];
                    let middle = f64::from(offset[a]) + 0.5 * f64::from(pixels[a]);
                    camera.center[a] = (middle - start) / zoom;
                    camera.extent[a] = f64::from(pixels[a]) / zoom;
                }
            }
        }
        Image {
            camera,
            pixels,
            offset,
        }
    }

    fn interact(&mut self, ui: &egui::Ui, area: Rect, grid: Grid, ppp: f32) {
        let response = ui.interact(
            area,
            ui.scope_id().with("viewport"),
            Sense::CLICK | Sense::DRAG,
        );
        let dragging = response.dragged_by(PointerButton::Primary);
        if dragging {
            ui.ctx().set_cursor_icon(CursorIcon::Grabbing);
        } else if response.hovered() && matches!(self.navigation, Navigation::Manual { .. }) {
            ui.ctx().set_cursor_icon(CursorIcon::Grab);
        }
        if ui.ctx().current_pass_index() != 0 || egui::Popup::is_any_open(ui.ctx()) {
            return;
        }
        if response.double_clicked() {
            self.fit();
            return;
        }
        let hover = response.hovered() || dragging;
        let stopped = response.drag_stopped_by(PointerButton::Primary);
        ui.input(|input| {
            let touch = input.multi_touch();
            if touch.is_none() && (dragging || stopped) {
                let delta = if response.drag_started() {
                    input.pointer.total_drag_delta().unwrap_or_default()
                } else {
                    input.pointer.delta()
                };
                if delta.is_finite() {
                    self.pan([delta.x, delta.y].map(|x| f64::from(x) * f64::from(ppp)));
                }
            }
            if !hover {
                return;
            }
            let Some(pos) = touch.map(|t| t.center_pos).or(input.pointer.hover_pos()) else {
                return;
            };
            if !area.contains(pos) {
                return;
            }
            // Use actual events, never egui's residual smoothed scroll or
            // ctrl-wheel zoom as well. Touch already supplies its own scale.
            let factor = if let Some(touch) = touch {
                f64::from(touch.zoom_delta)
            } else {
                let mut factor = 1.;
                for event in &input.events {
                    match event {
                        egui::Event::Zoom(z) => factor *= f64::from(*z),
                        egui::Event::MouseWheel { unit, delta, .. } => {
                            let sensitivity = match unit {
                                egui::MouseWheelUnit::Point => 0.002,
                                egui::MouseWheelUnit::Line => 0.18,
                                egui::MouseWheelUnit::Page => 0.7,
                            };
                            factor *= (f64::from(delta.y) * sensitivity).exp();
                        }
                        _ => (),
                    }
                }
                factor
            };
            let local = std::array::from_fn(|a| {
                f64::from(pos[a]) * f64::from(ppp) - f64::from(self.origin[a])
            });
            self.zoom(grid, local, factor);
        });
    }
}

impl GrayScott {
    pub(in crate::app) fn navigation_key(&mut self, key: Key, repeat: bool) -> bool {
        match key {
            Key::ArrowLeft => self.viewport.pan([40., 0.]),
            Key::ArrowRight => self.viewport.pan([-40., 0.]),
            Key::ArrowUp => self.viewport.pan([0., 40.]),
            Key::ArrowDown => self.viewport.pan([0., -40.]),
            Key::Period if !repeat => self.viewport.fit(),
            Key::Num1 if !repeat => self.viewport.actual_size(self.config.grid),
            Key::G if !repeat => self.viewport.grid ^= true,
            _ => return false,
        }
        true
    }

    pub(in crate::app) fn navigation_controls(&mut self, ui: &mut egui::Ui) {
        let viewport = &mut self.viewport;
        if ui
            .selectable_label(matches!(viewport.navigation, Navigation::Fit), "Fit")
            .on_hover_text("Fit the simulation  [.] • Double-click")
            .clicked()
        {
            viewport.fit();
        }
        if ui
            .selectable_label(
                matches!(viewport.navigation, Navigation::Manual { zoom: 1., .. }),
                "1:1",
            )
            .on_hover_text("One physical pixel per cell  [1]")
            .clicked()
        {
            viewport.actual_size(self.config.grid);
        }
        if ui
            .selectable_label(viewport.grid, "Grid")
            .on_hover_text("Cell grid at 8 pixels per cell or more  [G]")
            .clicked()
        {
            viewport.grid ^= true;
        }
    }

    pub(in crate::app) fn viewport(&mut self, ui: &mut egui::Ui) {
        let area = ui.available_rect_before_wrap();
        let ppp = ui.ctx().pixels_per_point();
        let origin = (area.min.to_vec2() * ppp).ceil();
        let size = (area.max.to_vec2() * ppp).floor() - origin;
        self.viewport.origin = origin;
        self.viewport.size = [size.x as u32, size.y as u32];
        if !self.has_area() {
            return;
        }
        if let Resources::Failed(reason) = &self.resources {
            egui::ScrollArea::vertical().show(ui, |ui| {
                ui.colored_label(
                    ui.visuals().error_fg_color,
                    "Simulation stopped. Restart Primordia.",
                );
                ui.label(reason);
            });
            return;
        }
        self.viewport.interact(ui, area, self.config.grid, ppp);
        if self.preview.submitted.is_some()
            && !self.actions.reset
            && !self.actions.new_seed
            && self.actions.configure.is_none()
            && let Some((_, id)) = &self.preview.output
        {
            // Reserve the image's place below popups. The output hook fills
            // this mesh slot once the native texture binding is final.
            ui.painter().add(egui::Mesh::with_texture(*id));
        } else {
            // Keep the entire viewport interactive during initialization.
            ui.painter().text(
                area.center(),
                egui::Align2::CENTER_CENTER,
                "Preparing simulation…",
                egui::TextStyle::Body.resolve(ui.style()),
                ui.visuals().weak_text_color(),
            );
        }
    }

    pub(in crate::app) fn paint(&self, output: &mut egui::FullOutput) {
        let Some((texture, id)) = &self.preview.output else {
            return;
        };
        let Some(submitted) = &self.preview.submitted else {
            return;
        };
        let Some(slot) = output
            .shapes
            .iter_mut()
            .find(|s| s.shape.texture_id() == *id)
        else {
            return;
        };
        let ppp = output.pixels_per_point;
        let viewport = &self.viewport;
        let image = submitted.image;
        let size = egui::Vec2::from(image.pixels.map(|v| v as f32));
        let capacity = egui::Vec2::from(super::dimensions(texture).map(|v| v as f32));
        // While resizing, center and clip the previous composition at
        // its original physical scale until a new image is submitted.
        let available = egui::Vec2::from(viewport.size.map(|v| v as f32));
        let offset = egui::Vec2::from(image.offset.map(|v| v as f32));
        let min = viewport.origin + offset + ((available - capacity) * 0.5).floor();
        let rect = Rect::from_min_max((min / ppp).to_pos2(), ((min + size) / ppp).to_pos2());
        let bounds = Rect::from_min_size((viewport.origin / ppp).to_pos2(), available / ppp);
        slot.clip_rect = slot.clip_rect.intersect(bounds).intersect(rect);
        let uv = Rect::from_min_size(egui::Pos2::ZERO, size / capacity);
        let shape = Shape::image(*id, rect, uv, Color32::WHITE);

        let (origin, zoom) = image.transform();
        if viewport.grid && zoom >= 8. && slot.clip_rect.is_positive() {
            let mut shapes = vec![shape];
            let stroke = Stroke::new(1. / ppp, Color32::from_white_alpha(48));
            let cells = Camera::full(self.config.grid).extent;
            for a in 0..2 {
                let start = f64::from(min[a]) + origin[a];
                let cell = |p: f32| (f64::from(p * ppp) - start) / zoom;
                let first = cell(slot.clip_rect.min[a]).ceil().max(0.) as u32;
                let last = cell(slot.clip_rect.max[a]).floor().min(cells[a]) as u32;
                for i in first..=last {
                    let pos = (start + f64::from(i) * zoom) as f32 / ppp;
                    let mut line = [slot.clip_rect.min, slot.clip_rect.max];
                    line[0][a] = pos;
                    line[1][a] = pos;
                    shapes.push(Shape::line_segment(line, stroke));
                }
            }
            slot.shape = Shape::Vec(shapes);
        } else {
            slot.shape = shape;
        }
    }
}
