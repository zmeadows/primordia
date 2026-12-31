mod rds;

use eframe::{egui, egui_wgpu::RenderState};
use std::sync::{
    Arc, OnceLock,
    atomic::{AtomicBool, Ordering},
};

struct App {
    gpu: RenderState,
    error: Arc<OnceLock<String>>,
    device_lost: Arc<AtomicBool>,
    ctx: Arc<egui::Context>,
    mode: rds::GrayScott,
    display: Display,
    now: f64,
    #[cfg(target_arch = "wasm32")]
    visibility: Visibility,
}

pub fn create(
    cc: &eframe::CreationContext<'_>,
) -> Result<Box<dyn eframe::App>, Box<dyn std::error::Error + Send + Sync>> {
    let gpu = cc
        .wgpu_render_state
        .clone()
        .ok_or("Primordia requires wgpu")?;
    let ctx = Arc::new(cc.egui_ctx.clone());
    let error = Arc::<OnceLock<String>>::default();
    // eframe retains the device. Its callbacks must not keep the app alive.
    let report = {
        let error = Arc::downgrade(&error);
        let ctx = Arc::downgrade(&ctx);
        move |message: String| {
            if let Some(error) = error.upgrade() {
                error.get_or_init(|| message);
                if let Some(ctx) = ctx.upgrade() {
                    ctx.request_repaint();
                }
            }
        }
    };
    let device_lost = Arc::<AtomicBool>::default();
    let lost = device_lost.clone();
    let report_loss = report.clone();
    gpu.device.set_device_lost_callback(move |reason, message| {
        lost.store(true, Ordering::Relaxed);
        report_loss(format!("GPU device lost ({reason:?}): {message}"));
    });
    gpu.device
        .on_uncaptured_error(Arc::new(move |e: wgpu::Error| report(e.to_string())));

    Ok(Box::new(App {
        mode: rds::GrayScott::new(&gpu, error.clone()),
        #[cfg(target_arch = "wasm32")]
        visibility: Visibility::install(&ctx)?,
        gpu,
        ctx,
        error,
        device_lost,
        display: Display::default(),
        now: 0.,
    }))
}

impl Drop for App {
    fn drop(&mut self) {
        self.mode.release(&self.gpu);
    }
}

impl eframe::App for App {
    fn raw_input_hook(&mut self, _: &egui::Context, input: &mut egui::RawInput) {
        // Both integrations supply monotonic seconds, even for logic-only calls.
        self.now = input.time.expect("eframe frame clock");
    }

    fn logic(&mut self, ctx: &egui::Context, _: &mut eframe::Frame) {
        // run_logic updates visibility but leaves the last UI timestamp intact.
        // Wayland can also withhold redraws without reporting occlusion.
        if ctx.current_pass_index() == 0
            && ctx.input(|i| i.viewport().visible() == Some(false) || i.raw.time != Some(self.now))
        {
            self.advance(false);
        }
    }

    fn ui(&mut self, ui: &mut egui::Ui, _: &mut eframe::Frame) {
        let panel = if ui.available_width() < 480. && ui.available_height() > 600. {
            egui::Panel::top("compact").exact_size(360.)
        } else {
            egui::Panel::left("controls").exact_size(204.)
        };
        panel.resizable(false).show(ui, |ui| {
            egui::ScrollArea::vertical().show(ui, |ui| self.mode.controls(ui));
        });
        egui::CentralPanel::no_frame().show(ui, |ui| self.mode.viewport(ui));
    }

    fn output_hook(&mut self, ctx: &egui::Context, output: &mut egui::FullOutput) {
        // Once per run_ui, after the final layout pass and before texture lookup.
        #[cfg(target_arch = "wasm32")]
        if self.visibility.changed.replace(false) {
            self.display.interrupt();
        }
        if ctx.input(|i| i.viewport().visible() != Some(false)) {
            self.advance(self.mode.has_area());
        }
        // egui-wgpu stages this frame's meshes after the hook, even during
        // shutdown. Staging on a lost device can panic before the window closes.
        if self.device_lost.load(Ordering::Relaxed) {
            output.shapes.clear();
            output.textures_delta.clear();
            #[cfg(not(target_arch = "wasm32"))]
            ctx.send_viewport_cmd(egui::ViewportCommand::Close);
        }
    }
}

impl App {
    fn advance(&mut self, visible: bool) {
        if self.mode.failed() {
            return;
        }
        let now = self.now;
        let interrupted = if visible {
            self.display.frame(&self.ctx, now, self.mode.idle())
        } else {
            self.display.interrupt();
            true
        };

        match self.mode.frame(
            &self.gpu,
            &self.error,
            now,
            self.display.hz(),
            visible,
            interrupted,
        ) {
            Ok(false) => return,
            Ok(true) => (),
            Err(message) => {
                let reason = self.error.get_or_init(|| message).clone();
                // A lost device may no longer be able to paint the error.
                #[cfg(not(target_arch = "wasm32"))]
                eprintln!("Primordia stopped. Restart the application. {reason}");
                #[cfg(target_arch = "wasm32")]
                if let Some(status) = eframe::web_sys::window()
                    .and_then(|w| w.document())
                    .and_then(|d| d.get_element_by_id("startup-status"))
                {
                    status.set_text_content(Some(&format!(
                        "Primordia stopped. Reload the page. {reason}"
                    )));
                }
                self.mode.fail(reason);
            }
        }
        self.ctx.request_repaint();
    }
}

#[derive(Default)]
struct Display {
    previous: Option<f64>,
    regular_frames: u8,
    rate: Option<f64>,
    provisional: Option<f64>,
    scale: Option<f32>,
    samples: Vec<f64>,
}

impl Display {
    fn hz(&self) -> f64 {
        self.rate.or(self.provisional).unwrap_or(60.)
    }

    fn interrupt(&mut self) {
        self.previous = None;
        self.regular_frames = 0;
        self.samples.clear();
    }

    fn frame(&mut self, ctx: &egui::Context, now: f64, idle: bool) -> bool {
        let (metadata, scale) = ctx.input(|i| {
            let v = i.viewport();
            (v.monitor_refresh_rate, v.native_pixels_per_point)
        });
        // An isolated missed redraw can mean suspension without a visibility
        // event. Repeated slow frames are overload. After a pause the player
        // needs one service to anchor and another to admit work before we
        // can safely infer another interruption from timing alone.
        let interrupted = match self.previous.replace(now) {
            None => true,
            Some(last) if now - last > 0.25 => std::mem::take(&mut self.regular_frames) >= 2,
            Some(_) => {
                self.regular_frames = self.regular_frames.saturating_add(1);
                false
            }
        };
        if scale != self.scale {
            self.scale = scale;
            self.rate = None;
            self.provisional = None;
            self.samples.clear();
        }
        if let Some(hz) = metadata.filter(|hz| hz.is_finite() && *hz > 0.) {
            self.rate = Some(f64::from(hz));
        }
        // Keep the bounded startup sample even if Play arrives immediately.
        // Freeze it during playback and check again once unloaded. A stable
        // callback cadence under load can be a divisor of the display rate.
        let sampling = self.rate.is_none() && (idle || self.provisional.is_none());
        if interrupted || !sampling {
            self.samples.clear();
        }
        if sampling {
            self.samples.push(now);
            // Startup can be noisy even with a static preview. Allow the
            // window to move past those frames, then freeze the estimate.
            let estimate = self.estimate();
            if estimate.is_some() || self.samples.len() >= 80 || now - self.samples[0] >= 1.25 {
                let rate = estimate.unwrap_or(60.);
                if idle {
                    self.rate = Some(rate);
                } else {
                    self.provisional = Some(rate);
                }
                self.samples.clear();
            } else if idle {
                ctx.request_repaint();
            }
        }
        interrupted
    }

    fn estimate(&self) -> Option<f64> {
        // Median of 16-frame spans dilutes delivery jitter. Require a
        // consistent middle half before accepting the clock.
        let frames = self.samples.last_chunk::<33>()?;
        let mut spans = [0.; 17];
        for (i, span) in spans.iter_mut().enumerate() {
            *span = frames[i + 16] - frames[i];
        }
        spans.sort_unstable_by(f64::total_cmp);
        let hz = (16. / spans[8]).round();
        ((24.0..=500.).contains(&hz) && spans[12] < 1.01 * spans[4]).then_some(hz)
    }
}

// A whole hide/show interval can pass without a single eframe callback.
#[cfg(target_arch = "wasm32")]
struct Visibility {
    changed: std::rc::Rc<std::cell::Cell<bool>>,
    document: eframe::web_sys::Document,
    listener: eframe::wasm_bindgen::closure::Closure<dyn Fn()>,
}

#[cfg(target_arch = "wasm32")]
impl Visibility {
    fn install(ctx: &egui::Context) -> Result<Self, &'static str> {
        use eframe::wasm_bindgen::{JsCast, closure::Closure};

        let document = eframe::web_sys::window()
            .and_then(|w| w.document())
            .ok_or("missing document")?;
        let changed = std::rc::Rc::new(std::cell::Cell::new(false));
        let flag = changed.clone();
        let ctx = ctx.clone();
        let listener = Closure::<dyn Fn()>::new(move || {
            flag.set(true);
            ctx.request_repaint();
        });
        document
            .add_event_listener_with_callback("visibilitychange", listener.as_ref().unchecked_ref())
            .map_err(|_| "cannot monitor page visibility")?;
        Ok(Self {
            changed,
            document,
            listener,
        })
    }
}

#[cfg(target_arch = "wasm32")]
impl Drop for Visibility {
    fn drop(&mut self) {
        use eframe::wasm_bindgen::JsCast;
        if let Err(error) = self.document.remove_event_listener_with_callback(
            "visibilitychange",
            self.listener.as_ref().unchecked_ref(),
        ) {
            eframe::web_sys::console::error_1(&error);
        }
    }
}
