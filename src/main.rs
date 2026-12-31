mod app;

#[cfg(not(target_arch = "wasm32"))]
fn main() -> eframe::Result {
    let options = eframe::NativeOptions {
        renderer: eframe::Renderer::Wgpu,
        dithering: false,
        viewport: eframe::egui::ViewportBuilder::default().with_inner_size([1280.0, 800.0]),
        ..Default::default()
    };
    eframe::run_native("Primordia", options, Box::new(app::create))
}

#[cfg(target_arch = "wasm32")]
fn main() {
    use eframe::wasm_bindgen::JsCast as _;
    use eframe::web_sys;

    let document = web_sys::window()
        .expect("browser window")
        .document()
        .expect("browser document");
    let canvas = document
        .get_element_by_id("primordia")
        .expect("canvas in index.html")
        .dyn_into::<web_sys::HtmlCanvasElement>()
        .expect("primordia element is a canvas");
    let status = document
        .get_element_by_id("startup-status")
        .expect("startup status in index.html");

    let options = eframe::WebOptions {
        renderer: eframe::Renderer::Wgpu,
        dithering: false,
        ..Default::default()
    };
    wasm_bindgen_futures::spawn_local(async move {
        let result = eframe::WebRunner::new()
            .start(canvas, options, Box::new(app::create))
            .await;
        match result {
            Ok(()) => status.set_text_content(None),
            Err(error) => {
                status
                    .set_text_content(Some("Primordia could not start. See the browser console."));
                web_sys::console::error_1(&error);
            }
        }
    });
}
