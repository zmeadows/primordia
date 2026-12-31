mod controls;

use eframe::{egui, egui_wgpu::RenderState};
use primordia::{Playback, rds::*};
use std::pin::Pin;
use std::sync::{
    Arc, OnceLock,
    atomic::{AtomicUsize, Ordering},
};
use std::task::{Context, Poll, Waker};
use wgpu::{FilterMode, TextureFormat};

const PRESET: (&str, Configuration) = PRESETS[7];

type Creation<T> = Pin<Box<dyn Future<Output = Result<T, String>>>>;

enum Resources {
    Creating(Creation<Box<Simulation>>),
    Ready(Box<Simulation>),
    Failed(String),
}

struct Simulation {
    solver: GpuSolver,
    player: Player,
    status: Option<PlaybackStatus>,
    // A resize future temporarily owns the renderer. Integration stays available.
    renderer: Option<Renderer>,
    allocation: Option<Creation<(Renderer, Output)>>,
}

impl Simulation {
    async fn new(
        config: Configuration,
        solver: GpuSolver,
        renderer: Renderer,
        error: Arc<OnceLock<String>>,
    ) -> Result<Box<Self>, String> {
        let sim = solver
            .create_sim(config.model()?, config.initial_state())
            .await?;
        let trajectory = Trajectory::new(sim, Time::ZERO, error)?;
        let player = Player::start(&mut Some(trajectory)).expect("fresh trajectory");
        Ok(Box::new(Self {
            solver,
            player,
            status: None,
            renderer: Some(renderer),
            allocation: None,
        }))
    }
}

#[derive(Default)]
struct Preview {
    pixels: [u32; 2],
    last_size: [u32; 2],
    output: Option<(Output, egui::TextureId)>,
    // Cleared on every generation change, even when reusing the allocation.
    submitted: Option<(Time, Visualization)>,
    pending: Arc<AtomicUsize>,
    deadline: f64,
}

#[derive(Default)]
struct Actions {
    toggle: bool,
    reset: bool,
    new_seed: bool,
    configure: Option<Configuration>,
    maximum: Option<bool>,
    reversed: Option<bool>,
}

pub(super) struct GrayScott {
    config: Configuration,
    playback: Playback,
    view: Visualization,
    actions: Actions,
    resources: Resources,
    preview: Preview,
}

impl GrayScott {
    pub(super) fn new(gpu: &RenderState, error: Arc<OnceLock<String>>) -> Self {
        let config = PRESET.1; // η, 768²
        let mut view = visualizations()[5].1.clone(); // Activity, Batlow
        view.style.fill = Fill::Bands(9);
        let device = gpu.device.clone();
        let queue = gpu.queue.clone();
        let resources = Resources::Creating(Box::pin(async move {
            let solver = GpuSolver::new(&device, &queue).await?;
            let renderer = Renderer::new(&solver, error.clone()).await?;
            Simulation::new(config, solver, renderer, error).await
        }));
        Self {
            config,
            playback: Playback {
                paused: true,
                ..Default::default()
            },
            view,
            actions: Actions::default(),
            resources,
            preview: Preview::default(),
        }
    }

    pub(super) fn release(&mut self, gpu: &RenderState) {
        if let Some((_, id)) = self.preview.output.take() {
            gpu.renderer.write().free_texture(&id);
        }
    }

    pub(super) fn fail(&mut self, reason: String) {
        self.resources = Resources::Failed(reason);
        self.preview.submitted = None;
    }

    pub(super) fn failed(&self) -> bool {
        matches!(self.resources, Resources::Failed(_))
    }

    pub(super) fn idle(&self) -> bool {
        let Resources::Ready(sim) = &self.resources else {
            return false;
        };
        let Some(status) = &sim.status else {
            return false;
        };
        self.playback.paused
            && !status.repaint
            && sim.allocation.is_none()
            && self
                .preview
                .submitted
                .as_ref()
                .is_some_and(|(age, _)| *age == status.submitted)
            && self.preview.pending.load(Ordering::Relaxed) == 0
    }

    fn can_configure(&self) -> bool {
        self.idle() && matches!(self.preview.submitted, Some((Time::ZERO, _)))
    }

    pub(super) fn viewport(&mut self, ui: &mut egui::Ui) {
        let area = ui.available_rect_before_wrap();
        let scale = ui.ctx().pixels_per_point();
        let origin = (area.min.to_vec2() * scale).ceil();
        let available = (area.max.to_vec2() * scale).floor() - origin;
        let grid = self.config.grid;
        let cells = egui::vec2(grid.width as f32, grid.height as f32);
        let size = (cells * (available / cells).min_elem().max(0.)).round();
        self.preview.pixels = [size.x as u32, size.y as u32];
        if !self.has_area() {
            return;
        }
        if self.preview.submitted.is_some()
            && !self.actions.reset
            && !self.actions.new_seed
            && self.actions.configure.is_none()
            && let Some((_, id)) = &self.preview.output
        {
            // Bindings are looked up after output_hook. During allocation the
            // previous image stays fitted to the new viewport.
            let min = origin + ((available - size) * 0.5).floor();
            let rect = egui::Rect::from_min_size((min / scale).to_pos2(), size / scale);
            let uv = egui::Rect::from_min_max(egui::Pos2::ZERO, egui::pos2(1., 1.));
            ui.painter().image(*id, rect, uv, egui::Color32::WHITE);
        } else if let Resources::Failed(reason) = &self.resources {
            egui::ScrollArea::vertical().show(ui, |ui| {
                ui.colored_label(
                    ui.visuals().error_fg_color,
                    "Simulation stopped. Restart Primordia.",
                );
                ui.label(reason);
            });
        } else {
            ui.centered_and_justified(|ui| ui.weak("Preparing simulation…"));
        }
    }

    pub(super) fn has_area(&self) -> bool {
        !self.preview.pixels.contains(&0)
    }

    pub(super) fn frame(
        &mut self,
        gpu: &RenderState,
        error: &Arc<OnceLock<String>>,
        now: f64,
        hz: f64,
        visible: bool,
        interrupted: bool,
    ) -> Result<bool, String> {
        if let Some(message) = error.get() {
            return Err(message.clone());
        }
        let actions = std::mem::take(&mut self.actions);
        if let Some(reversed) = actions.reversed {
            self.view.style.reversed = reversed;
        }
        if let Some(maximum) = actions.maximum {
            self.playback.maximum = maximum;
        }
        let configure = actions.configure.filter(|_| self.can_configure());
        self.playback.paused ^= actions.toggle;
        if actions.reset || configure.is_some() {
            self.playback.paused = true;
        }
        if (actions.reset || actions.new_seed || configure.is_some())
            && let Resources::Ready(sim) = &mut self.resources
        {
            let mut config = configure.unwrap_or(self.config);
            if actions.new_seed {
                config.generator.seed = config.generator.seed.wrapping_add(1);
            }
            if config.model()? == self.config.model()? {
                sim.player.replace(config.initial_state(), Time::ZERO)?;
            } else {
                // Ordinary model edits require a drained initial state.
                let renderer = sim.renderer.take().expect("idle renderer");
                self.resources = Resources::Creating(Box::pin(Simulation::new(
                    config,
                    sim.solver.clone(),
                    renderer,
                    error.clone(),
                )));
            }
            self.config = config;
            self.preview.submitted = None;
        }

        // Poll at most once per frame. Pending work requests another frame,
        // so no executor or cross-thread ownership is needed.
        let cx = &mut Context::from_waker(Waker::noop());
        if let Resources::Creating(task) = &mut self.resources {
            if !visible {
                return Ok(false);
            }
            #[cfg(not(target_arch = "wasm32"))]
            gpu.device
                .poll(wgpu::PollType::Poll)
                .map_err(|e| e.to_string())?;
            let Poll::Ready(result) = task.as_mut().poll(cx) else {
                return Ok(true);
            };
            self.resources = Resources::Ready(result?);
        }
        let Resources::Ready(sim) = &mut self.resources else {
            return Ok(false);
        };
        let preview = &mut self.preview;
        sim.player.playback = self.playback;
        sim.player.playback.paused |= !visible || interrupted || preview.submitted.is_none();
        let status = sim.status.insert(sim.player.service(now, hz)?);
        if sim.player.playback.paused {
            preview.deadline = 0.;
        }
        if !visible {
            return Ok(status.repaint || preview.pending.load(Ordering::Relaxed) != 0);
        }
        let pending = preview.pending.load(Ordering::Relaxed);
        if pending >= 2 {
            return Ok(true);
        }
        let size = preview.pixels;
        let previous = std::mem::replace(&mut preview.last_size, size);
        let resize = preview
            .output
            .as_ref()
            .is_none_or(|(output, _)| dimensions(output) != size);
        if resize && sim.allocation.is_none() {
            // Wait one frame for a live resize to settle. Keep the old
            // binding until the replacement can be drawn on this queue.
            if preview.output.is_some() && previous != size {
                return Ok(true);
            }
            let renderer = sim.renderer.take().expect("no concurrent allocation");
            sim.allocation = Some(Box::pin(async move {
                let output = renderer.output(size, TextureFormat::Rgba8Unorm).await?;
                Ok((renderer, output))
            }));
        }
        if let Some(task) = &mut sim.allocation {
            let Poll::Ready(result) = task.as_mut().poll(cx) else {
                return Ok(true);
            };
            let (renderer, output) = result?;
            sim.renderer = Some(renderer);
            sim.allocation = None;
            if dimensions(&output) != size {
                return Ok(true);
            }
            let mut painter = gpu.renderer.write();
            let id = if let Some((_, id)) = preview.output {
                painter.update_egui_texture_from_wgpu_texture(
                    &gpu.device,
                    output.view(),
                    FilterMode::Nearest,
                    id,
                );
                id
            } else {
                painter.register_native_texture(&gpu.device, output.view(), FilterMode::Nearest)
            };
            preview.output = Some((output, id));
        }

        let edit = resize
            || preview
                .submitted
                .as_ref()
                .is_none_or(|(_, view)| view != &self.view);
        let changed = preview
            .submitted
            .as_ref()
            .is_none_or(|(age, _)| *age != status.submitted);
        if edit || changed && (sim.player.playback.paused || now >= preview.deadline) {
            let (output, _) = preview.output.as_mut().expect("allocated preview");
            sim.renderer.as_mut().expect("allocation finished").draw(
                &mut sim.player,
                Camera::full(self.config.grid),
                Sampling::One,
                &self.view,
                output,
            )?;
            preview.submitted = Some((status.submitted, self.view.clone()));
            let pending = preview.pending.clone();
            pending.fetch_add(1, Ordering::Relaxed);
            gpu.queue.on_submitted_work_done(move || {
                pending.fetch_sub(1, Ordering::Relaxed);
            });
            // Advance by whole slots on an absolute grid. Never replay missed slots.
            let divisor = (hz / 60.).floor().max(1.);
            let period = if hz / divisor - 60. > 60. - hz / (divisor + 1.) {
                (divisor + 1.) / hz
            } else {
                divisor / hz
            };
            if preview.deadline == 0. {
                preview.deadline = now - 0.5 / hz;
            }
            if now >= preview.deadline {
                preview.deadline += (1. + ((now - preview.deadline) / period).floor()) * period;
                if preview.deadline <= now {
                    preview.deadline += period;
                }
            }
            return Ok(true);
        }
        Ok(status.repaint || pending > 0 || !self.playback.paused)
    }
}

fn dimensions(output: &Output) -> [u32; 2] {
    let texture = output.view().texture();
    [texture.width(), texture.height()]
}
