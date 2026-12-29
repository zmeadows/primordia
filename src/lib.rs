mod playback;
pub use playback::Playback;

pub mod rds;

use eframe::egui;

#[derive(Default)]
pub struct SmokeApp {
    result: Option<&'static str>,
}

impl eframe::App for SmokeApp {
    fn ui(&mut self, ui: &mut egui::Ui, _frame: &mut eframe::Frame) {
        egui::CentralPanel::default().show(ui, |ui| {
            ui.label("Primordia smoke test");
            if ui.button("Run RDS check").clicked() {
                self.result = Some(rds::smoke_check());
            }
            if let Some(result) = self.result {
                ui.label(result);
            }
        });
    }
}
