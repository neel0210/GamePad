use eframe::egui;

use crate::keymap::BUTTON_LABELS;
use crate::network::ConnectionStatus;
use crate::protocol::GamepadState;

pub const BG_DEEP: egui::Color32 = egui::Color32::from_rgb(14, 15, 18);
pub const HEADER_BG: egui::Color32 = egui::Color32::from_rgb(17, 18, 22);
pub const CARD_SURFACE: egui::Color32 = egui::Color32::from_rgb(21, 23, 28);
pub const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(28, 31, 38);
pub const CARD_BORDER: egui::Color32 = egui::Color32::from_rgb(42, 45, 54);
pub const POKE_RED: egui::Color32 = egui::Color32::from_rgb(229, 72, 77);
pub const POKE_RED_BTN: egui::Color32 = egui::Color32::from_rgb(209, 58, 63);
pub const AMBER: egui::Color32 = egui::Color32::from_rgb(217, 155, 38);
pub const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(76, 195, 138);
pub const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(238, 240, 245);
pub const TEXT_SECONDARY: egui::Color32 = egui::Color32::from_rgb(161, 166, 179);
pub const TEXT_MUTED: egui::Color32 = egui::Color32::from_rgb(111, 118, 133);

pub fn section_heading(ui: &mut egui::Ui, title: &str) {
    ui.label(
        egui::RichText::new(title)
            .size(13.5)
            .strong()
            .color(TEXT_PRIMARY),
    );
}

pub fn keycap(ui: &mut egui::Ui, text: &str) {
    egui::Frame::NONE
        .fill(CARD_INSET)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(6.0)
        .inner_margin(egui::Margin::symmetric(8, 4))
        .show(ui, |ui| {
            ui.label(
                egui::RichText::new(text)
                    .monospace()
                    .size(11.5)
                    .color(TEXT_SECONDARY),
            );
        });
}

pub fn render_kv_row(ui: &mut egui::Ui, label: &str, value: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new(label).size(12.0).color(TEXT_MUTED));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            ui.label(
                egui::RichText::new(value)
                    .monospace()
                    .size(12.0)
                    .color(TEXT_PRIMARY),
            );
        });
    });
}

pub fn card_frame() -> egui::Frame {
    egui::Frame::NONE
        .fill(CARD_SURFACE)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(12.0)
        .inner_margin(16.0)
}

pub fn render_header(
    ui: &mut egui::Ui,
    always_on_top: &mut bool,
    device_name: Option<&str>,
    peer: Option<&str>,
    status: ConnectionStatus,
) {
    let ctx = ui.ctx().clone();
    ui.horizontal(|ui| {
        let (badge_rect, _) = ui.allocate_exact_size(egui::vec2(22.0, 22.0), egui::Sense::hover());
        paint_mini_pokeball(ui.painter(), badge_rect.center(), 10.0);
        ui.add_space(8.0);

        ui.label(
            egui::RichText::new("PokePad Host")
                .size(16.0)
                .strong()
                .color(TEXT_PRIMARY),
        );

        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if ui.add(egui::Button::new("Min").corner_radius(6.0)).clicked() {
                ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(true));
            }
            let pin_lbl = if *always_on_top { "Pinned" } else { "Pin" };
            if ui.selectable_label(*always_on_top, pin_lbl).clicked() {
                *always_on_top = !*always_on_top;
                let lvl = if *always_on_top {
                    egui::WindowLevel::AlwaysOnTop
                } else {
                    egui::WindowLevel::Normal
                };
                ctx.send_viewport_cmd(egui::ViewportCommand::WindowLevel(lvl));
            }
            let name = device_name.or(peer).unwrap_or("Device");
            let (label, col) = match status {
                ConnectionStatus::Connected => (name.to_string(), STATUS_GREEN),
                ConnectionStatus::Stale => (format!("{name} (Idle)"), AMBER),
                ConnectionStatus::Disconnected => (format!("{name} (Lost)"), POKE_RED),
                ConnectionStatus::Waiting => ("Standby".to_string(), TEXT_MUTED),
            };
            status_dot_label(ui, &label, col);
        });
    });
}

pub fn draw_visual_controller(ui: &mut egui::Ui, mask: u32, gp: GamepadState) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(250.0, 74.0), egui::Sense::hover());
    let p = ui.painter();
    p.rect_filled(rect, 14.0, CARD_INSET);
    p.rect_stroke(rect, 14.0, egui::Stroke::new(1.0_f32, CARD_BORDER), egui::StrokeKind::Inside);

    let on = |bit: u32| (mask & (1u32 << bit)) != 0;
    let col = |active: bool| if active { POKE_RED } else { CARD_BORDER };

    // L / R shoulders
    p.rect_filled(egui::Rect::from_min_size(rect.min + egui::vec2(14.0, 6.0), egui::vec2(38.0, 8.0)), 4.0, col(on(4) || on(6)));
    p.rect_filled(egui::Rect::from_min_size(egui::pos2(rect.max.x - 52.0, rect.min.y + 6.0), egui::vec2(38.0, 8.0)), 4.0, col(on(5) || on(7)));

    // D-Pad cross (UP=11, DOWN=12, LEFT=13, RIGHT=14)
    let dc = rect.min + egui::vec2(42.0, 38.0);
    p.rect_filled(egui::Rect::from_center_size(dc + egui::vec2(0.0, -10.0), egui::vec2(9.0, 9.0)), 2.0, col(on(11)));
    p.rect_filled(egui::Rect::from_center_size(dc + egui::vec2(0.0, 10.0), egui::vec2(9.0, 9.0)), 2.0, col(on(12)));
    p.rect_filled(egui::Rect::from_center_size(dc + egui::vec2(-10.0, 0.0), egui::vec2(9.0, 9.0)), 2.0, col(on(13)));
    p.rect_filled(egui::Rect::from_center_size(dc + egui::vec2(10.0, 0.0), egui::vec2(9.0, 9.0)), 2.0, col(on(14)));

    // SELECT=9 / START=8
    p.rect_filled(egui::Rect::from_center_size(rect.center() + egui::vec2(-16.0, 10.0), egui::vec2(18.0, 6.0)), 3.0, col(on(9)));
    p.rect_filled(egui::Rect::from_center_size(rect.center() + egui::vec2(16.0, 10.0), egui::vec2(18.0, 6.0)), 3.0, col(on(8)));

    // L-Stick & R-Stick
    let ls = rect.center() + egui::vec2(-32.0, -6.0);
    let rs = rect.center() + egui::vec2(32.0, -6.0);
    p.circle_stroke(ls, 10.0, egui::Stroke::new(1.2_f32, CARD_BORDER));
    p.circle_stroke(rs, 10.0, egui::Stroke::new(1.2_f32, CARD_BORDER));
    let lx = (gp.left_stick_x as f32 / 32767.0).clamp(-1.0, 1.0) * 6.0;
    let ly = (gp.left_stick_y as f32 / 32767.0).clamp(-1.0, 1.0) * 6.0;
    let rx = (gp.right_stick_x as f32 / 32767.0).clamp(-1.0, 1.0) * 6.0;
    let ry = (gp.right_stick_y as f32 / 32767.0).clamp(-1.0, 1.0) * 6.0;
    p.circle_filled(ls + egui::vec2(lx, ly), 4.0, if lx.abs() > 0.5 || ly.abs() > 0.5 { POKE_RED } else { TEXT_MUTED });
    p.circle_filled(rs + egui::vec2(rx, ry), 4.0, if rx.abs() > 0.5 || ry.abs() > 0.5 { POKE_RED } else { TEXT_MUTED });

    // A=0, B=1, X=2, Y=3 diamond
    let fc = egui::pos2(rect.max.x - 42.0, rect.min.y + 38.0);
    p.circle_filled(fc + egui::vec2(11.0, 0.0), 5.0, col(on(0)));
    p.circle_filled(fc + egui::vec2(0.0, 11.0), 5.0, col(on(1)));
    p.circle_filled(fc + egui::vec2(0.0, -11.0), 5.0, col(on(2)));
    p.circle_filled(fc + egui::vec2(-11.0, 0.0), 5.0, col(on(3)));
}

pub fn apply_win_dark_titlebar() {
    #[cfg(target_os = "windows")]
    {
        #[link(name = "user32")]
        extern "system" {
            fn GetActiveWindow() -> isize;
        }
        #[link(name = "dwmapi")]
        extern "system" {
            fn DwmSetWindowAttribute(hwnd: isize, attr: u32, val: *const i32, size: u32) -> i32;
        }
        unsafe {
            let hwnd = GetActiveWindow();
            if hwnd != 0 {
                let dark: i32 = 1;
                let _ = DwmSetWindowAttribute(hwnd, 20, &dark as *const i32, 4);
            }
        }
    }
}

pub fn paint_mini_pokeball(painter: &egui::Painter, c: egui::Pos2, r: f32) {
    painter.circle_filled(c, r, POKE_RED);
    let bottom = egui::Rect::from_min_max(
        egui::pos2(c.x - r, c.y),
        egui::pos2(c.x + r, c.y + r),
    );
    painter.rect_filled(bottom, 2.0, egui::Color32::from_rgb(240, 244, 248));
    painter.circle_stroke(c, r, egui::Stroke::new(2.0_f32, BG_DEEP));
    painter.line_segment(
        [egui::pos2(c.x - r, c.y), egui::pos2(c.x + r, c.y)],
        egui::Stroke::new(2.5_f32, BG_DEEP),
    );
    painter.circle_filled(c, 4.2, BG_DEEP);
    painter.circle_filled(c, 2.2, egui::Color32::WHITE);
}

pub fn render_pin_tiles(ui: &mut egui::Ui, pin: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new("PIN").size(12.0).color(TEXT_MUTED));
        ui.add_space(6.0);
        for ch in pin.chars() {
            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                .corner_radius(6.0)
                .inner_margin(egui::Margin::symmetric(8, 4))
                .show(ui, |ui| {
                    ui.label(
                        egui::RichText::new(ch.to_string())
                            .size(16.0)
                            .monospace()
                            .strong()
                            .color(TEXT_PRIMARY),
                    );
                });
        }
    });
}

pub fn render_button_pills(ui: &mut egui::Ui, mask: u32) {
    if mask == 0 {
        ui.label(
            egui::RichText::new("No active input")
                .size(12.0)
                .color(TEXT_MUTED),
        );
        return;
    }
    ui.horizontal_wrapped(|ui| {
        for &(bit, label) in BUTTON_LABELS {
            if (mask & (1u32 << bit)) != 0 {
                pill_badge(ui, label, egui::Color32::WHITE, POKE_RED_BTN);
            }
        }
    });
}

pub fn status_dot_label(ui: &mut egui::Ui, text: &str, dot_color: egui::Color32) {
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 6.0;
        let (dot, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
        ui.painter().circle_filled(dot.center(), 3.5, dot_color);
        ui.label(egui::RichText::new(text).size(12.0).color(TEXT_SECONDARY));
    });
}

pub fn pill_badge(ui: &mut egui::Ui, text: &str, fg: egui::Color32, bg: egui::Color32) {
    egui::Frame::NONE
        .fill(bg)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(6.0)
        .inner_margin(egui::Margin::symmetric(8, 4))
        .show(ui, |ui| {
            ui.label(egui::RichText::new(text).size(11.5).color(fg));
        });
}

pub fn log_line_color(line: &str) -> egui::Color32 {
    let lower = line.to_ascii_lowercase();
    if lower.contains("paired") || (lower.contains("connected") && !lower.contains("disconnected")) {
        STATUS_GREEN
    } else if lower.contains("disconnect") || lower.contains("error") || lower.contains("fail") {
        POKE_RED
    } else if lower.contains("regenerated") || lower.contains("listening") {
        AMBER
    } else {
        TEXT_MUTED
    }
}

pub fn load_app_icon() -> Option<egui::IconData> {
    let bytes = include_bytes!("../assets/icon.png");
    let img = image::load_from_memory(bytes).ok()?.into_rgba8();
    let (width, height) = img.dimensions();
    Some(egui::IconData {
        rgba: img.into_raw(),
        width,
        height,
    })
}
