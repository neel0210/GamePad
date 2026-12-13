use std::collections::HashMap;

use eframe::egui;

use crate::keymap::{display_key_for_bit, KeymapProfile, BUTTON_LABELS};
use crate::network::ConnectionStatus;
use crate::protocol::GamepadState;

pub const BG_DEEP: egui::Color32 = egui::Color32::from_rgb(18, 16, 34);       // #121022
pub const HEADER_BG: egui::Color32 = egui::Color32::from_rgb(18, 16, 34);     // #121022
pub const CARD_SURFACE: egui::Color32 = egui::Color32::from_rgb(29, 26, 53);  // #1D1A35
pub const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(40, 36, 74);    // #28244A
pub const CARD_BORDER: egui::Color32 = egui::Color32::from_rgb(53, 48, 94);   // #35305E
pub const SHELL_INDIGO: egui::Color32 = egui::Color32::from_rgb(61, 52, 139); // #3D348B
pub const SHELL_WELL: egui::Color32 = egui::Color32::from_rgb(43, 36, 109);   // #2B246D
pub const SHELL_ACCENT: egui::Color32 = egui::Color32::from_rgb(91, 82, 176); // #5B52B0
pub const ACCENT_RED: egui::Color32 = egui::Color32::from_rgb(255, 99, 105);  // #FF6369
pub const AMBER: egui::Color32 = egui::Color32::from_rgb(217, 155, 38);       // #D99B26
pub const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(76, 195, 138);// #4CC38A
pub const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(242, 240, 255);// #F2F0FF
pub const TEXT_SECONDARY: egui::Color32 = egui::Color32::from_rgb(171, 167, 201);// #ABA7C9

pub fn configure_native_style(ctx: &egui::Context) {
    #[cfg(target_os = "windows")]
    {
        let mut fonts = egui::FontDefinitions::default();
        if let Ok(bytes) = std::fs::read(r"C:\Windows\Fonts\segoeui.ttf") {
            fonts.font_data.insert(
                "segoe_ui".to_owned(),
                std::sync::Arc::new(egui::FontData::from_owned(bytes)),
            );
            fonts
                .families
                .entry(egui::FontFamily::Proportional)
                .or_default()
                .insert(0, "segoe_ui".to_owned());
        }
        if let Ok(bytes) = std::fs::read(r"C:\Windows\Fonts\consola.ttf") {
            fonts.font_data.insert(
                "consolas".to_owned(),
                std::sync::Arc::new(egui::FontData::from_owned(bytes)),
            );
            fonts
                .families
                .entry(egui::FontFamily::Monospace)
                .or_default()
                .insert(0, "consolas".to_owned());
        }
        ctx.set_fonts(fonts);
    }

    ctx.set_theme(egui::Theme::Dark);
    let mut visuals = egui::Visuals::dark();
    visuals.dark_mode = true;
    visuals.panel_fill = BG_DEEP;
    visuals.window_fill = CARD_SURFACE;
    visuals.extreme_bg_color = CARD_INSET;
    visuals.faint_bg_color = CARD_INSET;
    visuals.window_corner_radius = egui::CornerRadius::same(10);
    visuals.window_stroke = egui::Stroke::new(1.0_f32, CARD_BORDER);
    visuals.selection.bg_fill = SHELL_ACCENT;
    visuals.selection.stroke = egui::Stroke::new(1.0_f32, TEXT_PRIMARY);

    let btn_fill = CARD_INSET;
    let btn_hover = egui::Color32::from_rgb(52, 47, 94);
    let btn_active = egui::Color32::from_rgb(64, 58, 114);

    visuals.widgets.noninteractive.bg_fill = CARD_SURFACE;
    visuals.widgets.noninteractive.weak_bg_fill = CARD_INSET;
    visuals.widgets.noninteractive.bg_stroke = egui::Stroke::new(1.0_f32, CARD_BORDER);
    visuals.widgets.noninteractive.fg_stroke = egui::Stroke::new(1.0_f32, TEXT_PRIMARY);
    visuals.widgets.noninteractive.corner_radius = egui::CornerRadius::same(6);

    visuals.widgets.inactive.bg_fill = btn_fill;
    visuals.widgets.inactive.weak_bg_fill = btn_fill;
    visuals.widgets.inactive.bg_stroke = egui::Stroke::new(1.0_f32, CARD_BORDER);
    visuals.widgets.inactive.fg_stroke = egui::Stroke::new(1.0_f32, TEXT_PRIMARY);
    visuals.widgets.inactive.corner_radius = egui::CornerRadius::same(6);

    visuals.widgets.hovered.bg_fill = btn_hover;
    visuals.widgets.hovered.weak_bg_fill = btn_hover;
    visuals.widgets.hovered.bg_stroke = egui::Stroke::new(1.0_f32, egui::Color32::from_rgb(86, 86, 102));
    visuals.widgets.hovered.fg_stroke = egui::Stroke::new(1.0_f32, TEXT_PRIMARY);
    visuals.widgets.hovered.corner_radius = egui::CornerRadius::same(6);

    visuals.widgets.active.bg_fill = btn_active;
    visuals.widgets.active.weak_bg_fill = btn_active;
    visuals.widgets.active.bg_stroke = egui::Stroke::new(1.0_f32, SHELL_ACCENT);
    visuals.widgets.active.fg_stroke = egui::Stroke::new(1.0_f32, TEXT_PRIMARY);
    visuals.widgets.active.corner_radius = egui::CornerRadius::same(6);

    ctx.set_visuals(visuals);

    let mut style = (*ctx.style()).clone();
    style.spacing.button_padding = egui::vec2(10.0, 5.0);
    style.spacing.item_spacing = egui::vec2(8.0, 7.0);
    ctx.set_style(style);
}

pub fn section_heading(ui: &mut egui::Ui, title: &str) {
    ui.label(
        egui::RichText::new(title)
            .size(14.0)
            .strong()
            .color(TEXT_PRIMARY),
    );
}

pub fn render_kv_row(ui: &mut egui::Ui, label: &str, value: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new(label).size(12.0).color(TEXT_SECONDARY));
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
        .corner_radius(18.0)
        .inner_margin(20.0)
}

pub fn outlined_button(text: &str) -> egui::Button<'_> {
    egui::Button::new(egui::RichText::new(text).size(12.5).color(TEXT_PRIMARY))
        .fill(CARD_INSET)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(8.0)
        .min_size(egui::vec2(64.0, 28.0))
}

pub fn render_pin_tiles(ui: &mut egui::Ui, pin: &str) {
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 6.0;
        for ch in pin.chars() {
            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                .corner_radius(8.0)
                .inner_margin(egui::Margin::symmetric(10, 6))
                .show(ui, |ui| {
                    ui.label(
                        egui::RichText::new(ch.to_string())
                            .size(16.0)
                            .strong()
                            .monospace()
                            .color(TEXT_PRIMARY),
                    );
                });
        }
    });
}

pub fn hairline_separator(ui: &mut egui::Ui) {
    let w = ui.available_width();
    let (rect, _) = ui.allocate_exact_size(egui::vec2(w, 1.0), egui::Sense::hover());
    ui.painter().line_segment(
        [rect.left_center(), rect.right_center()],
        egui::Stroke::new(1.0_f32, CARD_BORDER),
    );
}

pub fn render_header(
    ui: &mut egui::Ui,
    inj_enabled: &mut bool,
    show_settings: &mut bool,
    device_name: Option<&str>,
    peer: Option<&str>,
    status: ConnectionStatus,
    on_toggle_inj: &mut bool,
) {
    ui.horizontal(|ui| {
        let name = device_name.or(peer).unwrap_or("Phone");
        let (label, dot_col, text_col) = match status {
            ConnectionStatus::Connected => (format!("{name} · Connected"), STATUS_GREEN, TEXT_SECONDARY),
            ConnectionStatus::Stale => (format!("{name} · Quiet"), AMBER, AMBER),
            ConnectionStatus::Disconnected => (format!("{name} · Lost"), ACCENT_RED, ACCENT_RED),
            ConnectionStatus::Waiting => ("Waiting to pair".to_string(), TEXT_SECONDARY, TEXT_SECONDARY),
        };
        ui.horizontal(|ui| {
            ui.spacing_mut().item_spacing.x = 10.0;
            ui.label(
                egui::RichText::new("GamePad Host")
                    .size(20.0)
                    .strong()
                    .color(TEXT_PRIMARY),
            );
            let (dot, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
            ui.painter().circle_filled(dot.center(), 4.0, dot_col);
            ui.label(egui::RichText::new(label).size(13.0).color(text_col));
        });

        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            if ui.add(outlined_button("Settings")).clicked() {
                *show_settings = !*show_settings;
            }

            let pause_lbl = if *inj_enabled { "Pause input" } else { "Resume input" };
            let pause_btn = if *inj_enabled {
                outlined_button(pause_lbl)
            } else {
                egui::Button::new(egui::RichText::new(pause_lbl).size(12.5).color(egui::Color32::WHITE))
                    .fill(ACCENT_RED)
                    .corner_radius(8.0)
                    .min_size(egui::vec2(96.0, 28.0))
            };
            if ui.add(pause_btn).clicked() {
                *inj_enabled = !*inj_enabled;
                *on_toggle_inj = true;
            }
        });
    });
}

pub fn draw_visual_controller(
    ui: &mut egui::Ui,
    mask: u32,
    gp: GamepadState,
    selected_bit: Option<u32>,
    profile: KeymapProfile,
    overrides: &HashMap<u32, String>,
) -> Option<u32> {
    let eff = mask
        | if gp.left_trigger > 64 { 1u32 << 6 } else { 0 }
        | if gp.right_trigger > 64 { 1u32 << 7 } else { 0 };
    let on = |bit: u32| (eff & (1u32 << bit)) != 0;

    let s = (ui.available_width() / 450.0).clamp(0.55, 1.0);
    let (outer, _) = ui.allocate_exact_size(egui::vec2(450.0 * s, 224.0 * s), egui::Sense::hover());
    let mut clicked_bit: Option<u32> = None;

    // Shoulder & center pills
    let pill = |ui: &mut egui::Ui, rect: egui::Rect, bit: u32, lbl: &str| -> Option<u32> {
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let resp = ui.interact(rect, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let p = ui.painter();
        let fill = if active { ACCENT_RED } else { SHELL_ACCENT };
        p.rect_filled(rect, 12.0 * s, fill);
        if selected || resp.hovered() {
            let stroke_col = if selected { ACCENT_RED } else { egui::Color32::WHITE };
            p.rect_stroke(rect, 12.0 * s, egui::Stroke::new(2.0_f32, stroke_col), egui::StrokeKind::Outside);
        }
        p.text(
            rect.center(),
            egui::Align2::CENTER_CENTER,
            lbl,
            egui::FontId::proportional(11.0 * s),
            egui::Color32::WHITE,
        );
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.min.x + 74.0 * s, outer.min.y + 14.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 6, "ZL"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.min.x + 154.0 * s, outer.min.y + 22.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 4, "L"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.max.x - 154.0 * s, outer.min.y + 22.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 5, "R"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(outer.max.x - 74.0 * s, outer.min.y + 14.0 * s), egui::vec2(72.0 * s, 22.0 * s)), 7, "ZR"));

    // Handheld indigo shell
    let shell_rect = egui::Rect::from_min_max(
        egui::pos2(outer.min.x + 8.0 * s, outer.min.y + 40.0 * s),
        egui::pos2(outer.max.x - 8.0 * s, outer.max.y - 6.0 * s),
    );
    ui.painter().rect_filled(shell_rect, 84.0 * s, SHELL_INDIGO);

    // D-Pad cross on left (UP=11, DOWN=12, LEFT=13, RIGHT=14)
    let dc = egui::pos2(shell_rect.min.x + 70.0 * s, shell_rect.center().y - 6.0 * s);
    ui.painter().rect_filled(egui::Rect::from_center_size(dc, egui::vec2(24.0 * s, 24.0 * s)), 3.0 * s, egui::Color32::WHITE);
    let dpad_arm = |ui: &mut egui::Ui, offset: egui::Vec2, bit: u32, lbl: &str| -> Option<u32> {
        let rect = egui::Rect::from_center_size(dc + offset * s, egui::vec2(24.0 * s, 24.0 * s));
        let resp = ui.interact(rect, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let col = if active { ACCENT_RED } else { egui::Color32::WHITE };
        let p = ui.painter();
        p.rect_filled(rect, 4.0 * s, col);
        if selected || resp.hovered() {
            p.rect_stroke(
                rect,
                4.0 * s,
                egui::Stroke::new(2.0_f32, if selected { ACCENT_RED } else { SHELL_ACCENT }),
                egui::StrokeKind::Outside,
            );
        }
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(0.0, -22.0), 11, "D-Pad Up"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(0.0, 22.0), 12, "D-Pad Down"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(-22.0, 0.0), 13, "D-Pad Left"));
    clicked_bit = clicked_bit.or(dpad_arm(ui, egui::vec2(22.0, 0.0), 14, "D-Pad Right"));

    // SELECT(9) / START(8) center pills
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(shell_rect.center().x - 32.0 * s, shell_rect.center().y - 26.0 * s), egui::vec2(54.0 * s, 20.0 * s)), 9, "SELECT"));
    clicked_bit = clicked_bit.or(pill(ui, egui::Rect::from_center_size(egui::pos2(shell_rect.center().x + 32.0 * s, shell_rect.center().y - 26.0 * s), egui::vec2(54.0 * s, 20.0 * s)), 8, "START"));

    // Left Stick (15) & Right Stick (16) wells
    let draw_stick = |ui: &mut egui::Ui, center: egui::Pos2, sx: i16, sy: i16, bit: u32, lbl: &str| -> Option<u32> {
        let hit = egui::Rect::from_center_size(center, egui::vec2(48.0 * s, 48.0 * s));
        let resp = ui.interact(hit, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let p = ui.painter();
        p.circle_filled(center, 25.0 * s, SHELL_WELL);
        let nx = (sx as f32 / 32767.0).clamp(-1.0, 1.0) * 8.0 * s;
        let ny = (sy as f32 / 32767.0).clamp(-1.0, 1.0) * 8.0 * s;
        let active = on(bit) || nx.abs() > s || ny.abs() > s;
        let selected = selected_bit == Some(bit);
        p.circle_filled(
            center + egui::vec2(nx, ny),
            14.5 * s,
            if active { ACCENT_RED } else { egui::Color32::WHITE },
        );
        if selected || resp.hovered() {
            p.circle_stroke(
                center,
                25.0 * s,
                egui::Stroke::new(2.0_f32, if selected { ACCENT_RED } else { egui::Color32::WHITE }),
            );
        }
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(draw_stick(ui, egui::pos2(shell_rect.center().x - 44.0 * s, shell_rect.center().y + 24.0 * s), gp.left_stick_x, gp.left_stick_y, 15, "L3"));
    clicked_bit = clicked_bit.or(draw_stick(ui, egui::pos2(shell_rect.center().x + 44.0 * s, shell_rect.center().y + 24.0 * s), gp.right_stick_x, gp.right_stick_y, 16, "R3"));

    // Face diamond on right: X(2) top, Y(3) left, B(1) bottom, A(0) right
    let fc = egui::pos2(shell_rect.max.x - 70.0 * s, shell_rect.center().y - 4.0 * s);
    let face_btn = |ui: &mut egui::Ui, offset: egui::Vec2, bit: u32, lbl: &str| -> Option<u32> {
        let c = fc + offset * s;
        let hit = egui::Rect::from_center_size(c, egui::vec2(32.0 * s, 32.0 * s));
        let resp = ui.interact(hit, ui.id().with(("ctrl_btn", bit)), egui::Sense::click());
        let clicked = resp.clicked();
        let active = on(bit);
        let selected = selected_bit == Some(bit);
        let p = ui.painter();
        p.circle_filled(c, 15.0 * s, if active { ACCENT_RED } else { egui::Color32::WHITE });
        if selected || resp.hovered() {
            p.circle_stroke(
                c,
                16.0 * s,
                egui::Stroke::new(2.0_f32, if selected { ACCENT_RED } else { egui::Color32::WHITE }),
            );
        }
        p.text(
            c,
            egui::Align2::CENTER_CENTER,
            lbl,
            egui::FontId::proportional(12.0 * s),
            if active { egui::Color32::WHITE } else { SHELL_INDIGO },
        );
        let mapped = display_key_for_bit(bit, profile, overrides);
        resp.on_hover_text(format!("{lbl} → {mapped} (click to remap)"));
        clicked.then_some(bit)
    };
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(0.0, -26.0), 2, "X"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(-26.0, 0.0), 3, "Y"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(0.0, 26.0), 1, "B"));
    clicked_bit = clicked_bit.or(face_btn(ui, egui::vec2(26.0, 0.0), 0, "A"));

    clicked_bit
}

pub fn apply_win_dark_titlebar() -> bool {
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
                let caption_bgr: i32 = 0x0022_1012; // #121022 in COLORREF (0x00BBGGRR)
                let _ = DwmSetWindowAttribute(hwnd, 35, &caption_bgr as *const i32, 4);
                return true;
            }
        }
        false
    }
    #[cfg(not(target_os = "windows"))]
    {
        true
    }
}

pub fn render_button_pills(ui: &mut egui::Ui, mask: u32) {
    if mask == 0 {
        ui.label(
            egui::RichText::new("Press anything on your phone")
                .size(12.0)
                .color(TEXT_SECONDARY),
        );
        return;
    }
    ui.horizontal_wrapped(|ui| {
        for &(bit, label) in BUTTON_LABELS {
            if (mask & (1u32 << bit)) != 0 {
                pill_badge(ui, label, egui::Color32::WHITE, ACCENT_RED);
            }
        }
    });
}

pub fn status_dot_label(ui: &mut egui::Ui, text: &str, dot_color: egui::Color32) {
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 6.0;
        let (dot, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
        ui.painter().circle_filled(dot.center(), 4.0, dot_color);
        ui.label(egui::RichText::new(text).size(12.5).color(TEXT_SECONDARY));
    });
}

pub fn pill_badge(ui: &mut egui::Ui, text: &str, fg: egui::Color32, bg: egui::Color32) {
    egui::Frame::NONE
        .fill(bg)
        .corner_radius(6.0)
        .inner_margin(egui::Margin::symmetric(8, 4))
        .show(ui, |ui| {
            ui.label(egui::RichText::new(text).size(11.5).strong().color(fg));
        });
}

pub fn log_line_color(line: &str) -> egui::Color32 {
    let lower = line.to_ascii_lowercase();
    if lower.contains("paired") || (lower.contains("connected") && !lower.contains("disconnected")) {
        STATUS_GREEN
    } else if lower.contains("disconnect") || lower.contains("error") || lower.contains("fail") {
        ACCENT_RED
    } else if lower.contains("regenerated") || lower.contains("listening") {
        AMBER
    } else {
        TEXT_SECONDARY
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
