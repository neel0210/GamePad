#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod crypto;
mod input;
mod network;
mod protocol;
mod qr_art;

use std::sync::{Arc, Mutex};
use eframe::egui;
use rand::Rng;

use crate::input::KeymapProfile;
use crate::network::{start_servers, ConnectionStatus, SharedHostState};

const BG_DEEP: egui::Color32 = egui::Color32::from_rgb(11, 14, 20);
const HEADER_BG: egui::Color32 = egui::Color32::from_rgb(17, 21, 32);
const CARD_SURFACE: egui::Color32 = egui::Color32::from_rgb(22, 27, 38);
const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(13, 16, 23);
const CARD_BORDER: egui::Color32 = egui::Color32::from_rgb(39, 48, 68);
const POKE_RED: egui::Color32 = egui::Color32::from_rgb(239, 83, 80);
const POKE_RED_BTN: egui::Color32 = egui::Color32::from_rgb(211, 47, 47);
const POKE_GOLD: egui::Color32 = egui::Color32::from_rgb(255, 202, 40);
const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(74, 222, 128);
const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(236, 240, 246);
const TEXT_MUTED: egui::Color32 = egui::Color32::from_rgb(139, 149, 170);

const BUTTON_LABELS: &[(u32, &str)] = &[
    (0, "A"),
    (1, "B"),
    (2, "X"),
    (3, "Y"),
    (4, "L"),
    (5, "R"),
    (6, "ZL"),
    (7, "ZR"),
    (8, "START"),
    (9, "SELECT"),
    (11, "UP"),
    (12, "DOWN"),
    (13, "LEFT"),
    (14, "RIGHT"),
    (17, "SAVE"),
    (18, "LOAD"),
    (19, "SHOT"),
];

struct PokePadHostApp {
    shared: Arc<Mutex<SharedHostState>>,
    qr_texture: Option<egui::TextureHandle>,
    rendered_qr_uri: String,
    copied_until: Option<std::time::Instant>,
}

impl PokePadHostApp {
    fn new(shared: Arc<Mutex<SharedHostState>>) -> Self {
        Self {
            shared,
            qr_texture: None,
            rendered_qr_uri: String::new(),
            copied_until: None,
        }
    }

    fn ensure_qr_texture(&mut self, ctx: &egui::Context, uri: &str) {
        if self.rendered_qr_uri == uri && self.qr_texture.is_some() {
            return;
        }
        if let Some(img) = qr_art::build_pokeball_qr_image(uri) {
            self.qr_texture = Some(ctx.load_texture("pairing_qr", img, egui::TextureOptions::LINEAR));
            self.rendered_qr_uri = uri.to_string();
        }
    }
}

impl eframe::App for PokePadHostApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        ctx.request_repaint_after(std::time::Duration::from_millis(120));

        let (uri, pin, lan_ip, port, host_name, peer, conn_status, inj_enabled, keymap, last_buttons, pkt_count, decrypt_errs, logs) = {
            let st = self.shared.lock().unwrap();
            (
                st.qr_uri(),
                st.pin.clone(),
                st.lan_ip.clone(),
                st.port,
                st.host_name.clone(),
                st.connected_peer.clone(),
                st.connection_status(),
                st.injection_enabled,
                st.keymap_profile,
                st.last_buttons,
                st.packet_count,
                st.decrypt_errors,
                st.logs.clone(),
            )
        };

        self.ensure_qr_texture(ctx, &uri);

        egui::TopBottomPanel::top("top_header")
            .frame(
                egui::Frame::NONE
                    .fill(HEADER_BG)
                    .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                    .inner_margin(egui::Margin::symmetric(18, 11)),
            )
            .show(ctx, |ui| {
                render_header(ui, &host_name, peer.as_deref(), conn_status, pkt_count);
            });

        egui::TopBottomPanel::bottom("dev_footer")
            .frame(
                egui::Frame::NONE
                    .fill(HEADER_BG)
                    .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                    .inner_margin(egui::Margin::symmetric(18, 8)),
            )
            .show(ctx, |ui| {
                render_footer(ui);
            });

        egui::CentralPanel::default()
            .frame(
                egui::Frame::central_panel(&ctx.style())
                    .fill(BG_DEEP)
                    .inner_margin(16.0),
            )
            .show(ctx, |ui| {
                if cfg!(target_os = "macos") && !crate::input::is_accessibility_trusted() {
                    egui::Frame::NONE
                        .fill(CARD_SURFACE)
                        .stroke(egui::Stroke::new(1.0_f32, POKE_GOLD))
                        .corner_radius(10.0)
                        .inner_margin(egui::Margin::symmetric(12, 8))
                        .show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("Accessibility permission required for key & click injection.")
                                        .size(12.0)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    if ui.add(egui::Button::new("Reset Old Entries").corner_radius(8.0)).clicked() {
                                        let ok = crate::input::reset_old_accessibility_entries();
                                        let mut st = self.shared.lock().unwrap();
                                        st.reinit_injector = true;
                                        st.push_log(if ok {
                                            "Reset old Accessibility TCC entries; re-enable in Settings".to_string()
                                        } else {
                                            "tccutil reset failed; remove old entries manually in Settings".to_string()
                                        });
                                    }
                                    if ui.add(egui::Button::new("↻ Refresh").corner_radius(8.0)).clicked() {
                                        let granted = crate::input::is_accessibility_trusted();
                                        let mut st = self.shared.lock().unwrap();
                                        st.reinit_injector = true;
                                        st.push_log(if granted {
                                            "Accessibility verified: GRANTED".to_string()
                                        } else {
                                            "Accessibility verified: NOT GRANTED".to_string()
                                        });
                                    }
                                    if ui.add(egui::Button::new("Grant Accessibility").corner_radius(8.0)).clicked() {
                                        crate::input::request_accessibility_prompt();
                                    }
                                });
                            });
                        });
                    ui.add_space(10.0);
                }

                ui.columns(2, |cols| {
                    // Left column: Pokeball-in-Pokeball QR & 6-digit Trainer PIN
                    card_frame().show(&mut cols[0], |ui| {
                        ui.vertical_centered(|ui| {
                            ui.label(
                                egui::RichText::new("PAIRING BEACON")
                                    .size(11.0)
                                    .strong()
                                    .color(POKE_GOLD),
                            );
                            ui.add_space(10.0);

                            let outer_size = egui::vec2(264.0, 264.0);
                            let (outer_rect, _) = ui.allocate_exact_size(outer_size, egui::Sense::hover());
                            let qr_side = 192.0;
                            let qr_rect = egui::Rect::from_center_size(
                                outer_rect.center(),
                                egui::vec2(qr_side, qr_side),
                            );
                            qr_art::paint_outer_pokeball_frame(ui.painter(), qr_rect, peer.is_some());
                            if let Some(tex) = &self.qr_texture {
                                ui.put(
                                    qr_rect,
                                    egui::Image::new((tex.id(), egui::vec2(qr_side, qr_side))).corner_radius(10.0),
                                );
                            }

                            ui.add_space(12.0);
                            render_pin_tiles(ui, &pin);
                            ui.add_space(12.0);

                            ui.horizontal(|ui| {
                                pill_badge(ui, &format!("WiFi {lan_ip}:{port}"), TEXT_PRIMARY, CARD_INSET);
                                if ui.add(egui::Button::new("↻ IP").corner_radius(8.0)).clicked() {
                                    self.shared.lock().unwrap().refresh_lan_ip();
                                }
                                let copied_active = self
                                    .copied_until
                                    .is_some_and(|t| t > std::time::Instant::now());
                                let copy_label = if copied_active { "Copied!" } else { "Copy URI" };
                                if ui.add(egui::Button::new(copy_label).corner_radius(8.0)).clicked() {
                                    ctx.copy_text(uri.clone());
                                    self.copied_until = Some(
                                        std::time::Instant::now() + std::time::Duration::from_secs(2),
                                    );
                                }
                                let regen_btn = egui::Button::new(
                                    egui::RichText::new("New PIN & QR").color(egui::Color32::WHITE).strong(),
                                )
                                .fill(POKE_RED_BTN)
                                .corner_radius(8.0);
                                if ui.add(regen_btn).clicked() {
                                    let mut st = self.shared.lock().unwrap();
                                    st.pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
                                    st.push_log("Regenerated pairing PIN & QR".to_string());
                                }
                            });
                        });
                    });

                    // Right column: Controls, Live Input Telemetry & Logs
                    cols[1].vertical(|ui| {
                        card_frame().show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("SESSION & INPUT")
                                        .size(11.0)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    let (tag, fg) = if inj_enabled {
                                        ("INPUT ACTIVE", STATUS_GREEN)
                                    } else {
                                        ("INPUT PAUSED", POKE_RED)
                                    };
                                    pill_badge(ui, tag, fg, CARD_INSET);
                                });
                            });
                            ui.add_space(8.0);

                            let (status_text, status_color) = match &peer {
                                Some(ip) => (format!("Connected to {ip}"), STATUS_GREEN),
                                None => ("Waiting for QR scan on same WiFi...".to_string(), POKE_GOLD),
                            };
                            ui.label(egui::RichText::new(status_text).size(13.5).strong().color(status_color));
                            ui.add_space(6.0);

                            let mut inj = inj_enabled;
                            if ui.checkbox(&mut inj, "Enable Keyboard / Mouse Input").changed() {
                                self.shared.lock().unwrap().injection_enabled = inj;
                            }
                            ui.add_space(4.0);
                            ui.horizontal(|ui| {
                                ui.label(egui::RichText::new("Keymap:").size(11.5).color(TEXT_MUTED));
                                egui::ComboBox::from_id_salt("keymap_profile")
                                    .selected_text(keymap.label())
                                    .show_ui(ui, |ui| {
                                        for &p in KeymapProfile::ALL {
                                            if ui.selectable_label(keymap == p, p.label()).clicked() {
                                                let mut st = self.shared.lock().unwrap();
                                                st.keymap_profile = p;
                                                st.push_log(format!("Keymap switched to {}", p.label()));
                                            }
                                        }
                                    });
                                if ui.add(egui::Button::new("Test Key").corner_radius(8.0)).clicked() {
                                    let s = Arc::clone(&self.shared);
                                    std::thread::spawn(move || {
                                        std::thread::sleep(std::time::Duration::from_secs(2));
                                        s.lock().unwrap().test_key_requested = true;
                                    });
                                    self.shared.lock().unwrap().push_log(
                                        "Test Key armed — focus your game window within 2s!".to_string(),
                                    );
                                }
                            });
                            ui.label(egui::RichText::new(keymap.hint()).size(10.5).color(TEXT_MUTED));
                            if decrypt_errs > 0 {
                                ui.label(
                                    egui::RichText::new(format!(
                                        "⚠ {decrypt_errs} rejected packet(s) — re-scan QR if host restarted"
                                    ))
                                    .size(11.0)
                                    .color(POKE_RED),
                                );
                            }
                            ui.add_space(6.0);
                            if ui
                                .add_enabled(
                                    peer.is_some(),
                                    egui::Button::new("Disconnect / Clear Session").corner_radius(8.0),
                                )
                                .clicked()
                            {
                                let mut st = self.shared.lock().unwrap();
                                st.session_key = None;
                                st.connected_peer = None;
                                st.last_buttons = 0;
                                st.push_log("Session disconnected".to_string());
                            }
                            if cfg!(target_os = "macos") {
                                ui.add_space(6.0);
                                ui.horizontal(|ui| {
                                    let granted = crate::input::is_accessibility_trusted();
                                    let (lbl, col) = if granted {
                                        ("Accessibility OK", STATUS_GREEN)
                                    } else {
                                        ("Accessibility Off", POKE_RED)
                                    };
                                    status_pill_badge(ui, lbl, col, CARD_INSET);
                                    if ui.add(egui::Button::new("↻ Refresh").corner_radius(8.0)).clicked() {
                                        let ok = crate::input::is_accessibility_trusted();
                                        let mut st = self.shared.lock().unwrap();
                                        st.reinit_injector = true;
                                        st.push_log(if ok {
                                            "Accessibility verified: GRANTED".to_string()
                                        } else {
                                            "Accessibility verified: NOT GRANTED".to_string()
                                        });
                                    }
                                    if ui.add(egui::Button::new("Reset Old Entries").corner_radius(8.0)).clicked() {
                                        let ok = crate::input::reset_old_accessibility_entries();
                                        let mut st = self.shared.lock().unwrap();
                                        st.reinit_injector = true;
                                        st.push_log(if ok {
                                            "Reset old Accessibility TCC entries".to_string()
                                        } else {
                                            "tccutil reset failed".to_string()
                                        });
                                    }
                                });
                            }
                        });

                        ui.add_space(10.0);

                        card_frame().show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("LIVE INPUT TELEMETRY")
                                        .size(11.0)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    ui.label(
                                        egui::RichText::new(format!("0x{last_buttons:08X}"))
                                            .monospace()
                                            .size(11.0)
                                            .color(TEXT_MUTED),
                                    );
                                });
                            });
                            ui.add_space(6.0);
                            render_button_pills(ui, last_buttons);
                        });

                        ui.add_space(10.0);

                        card_frame().show(ui, |ui| {
                            ui.label(
                                egui::RichText::new("ACTIVITY LOG")
                                    .size(11.0)
                                    .strong()
                                    .color(POKE_GOLD),
                            );
                            ui.add_space(6.0);
                            egui::Frame::NONE
                                .fill(CARD_INSET)
                                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                                .corner_radius(8.0)
                                .inner_margin(8.0)
                                .show(ui, |ui| {
                                    egui::ScrollArea::vertical().max_height(132.0).show(ui, |ui| {
                                        for line in logs.iter().rev() {
                                            let col = log_line_color(line);
                                            ui.label(
                                                egui::RichText::new(line)
                                                    .monospace()
                                                    .size(11.0)
                                                    .color(col),
                                            );
                                        }
                                    });
                                });
                        });
                    });
                });
            });
    }
}

fn card_frame() -> egui::Frame {
    egui::Frame::NONE
        .fill(CARD_SURFACE)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(14.0)
        .inner_margin(14.0)
}

fn render_header(ui: &mut egui::Ui, host_name: &str, peer: Option<&str>, status: ConnectionStatus, pkt_count: u64) {
    ui.horizontal(|ui| {
        let (badge_rect, _) = ui.allocate_exact_size(egui::vec2(26.0, 26.0), egui::Sense::hover());
        paint_mini_pokeball(ui.painter(), badge_rect.center(), 12.0);
        ui.add_space(6.0);

        ui.label(
            egui::RichText::new("PokePad Host")
                .size(19.0)
                .strong()
                .color(TEXT_PRIMARY),
        );
        let platform = if cfg!(target_os = "macos") { "macOS" } else { "Windows" };
        pill_badge(ui, "v0.1.0", TEXT_MUTED, CARD_SURFACE);
        pill_badge(ui, platform, POKE_GOLD, CARD_SURFACE);
        pill_badge(ui, host_name, TEXT_MUTED, CARD_SURFACE);

        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            pill_badge(ui, &format!("{pkt_count} pkts"), TEXT_PRIMARY, CARD_SURFACE);
            let name = peer.unwrap_or("Device");
            let (label, col) = match status {
                ConnectionStatus::Connected => (name.to_string(), STATUS_GREEN),
                ConnectionStatus::Stale => (format!("{name} (Idle)"), POKE_GOLD),
                ConnectionStatus::Disconnected => (format!("{name} (Lost)"), POKE_RED),
                ConnectionStatus::Waiting => ("Standby".to_string(), POKE_GOLD),
            };
            status_pill_badge(ui, &label, col, CARD_SURFACE);
        });
    });
}

fn render_footer(ui: &mut egui::Ui) {
    ui.horizontal(|ui| {
        ui.label(
            egui::RichText::new("PokePad Remote Host v0.1.0  •  E2E X25519 + ChaCha20-Poly1305")
                .size(11.0)
                .color(TEXT_MUTED),
        );
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            ui.hyperlink_to(
                egui::RichText::new("github.com/neel0210/PokePad")
                    .size(11.0)
                    .color(POKE_GOLD),
                "https://github.com/neel0210/PokePad",
            );
            ui.label(
                egui::RichText::new("Made by Neel0210  •")
                    .size(11.0)
                    .strong()
                    .color(TEXT_PRIMARY),
            );
        });
    });
}

fn paint_mini_pokeball(painter: &egui::Painter, c: egui::Pos2, r: f32) {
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

fn render_pin_tiles(ui: &mut egui::Ui, pin: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new("PIN").size(12.0).strong().color(TEXT_MUTED));
        ui.add_space(4.0);
        for ch in pin.chars() {
            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, POKE_RED))
                .corner_radius(7.0)
                .inner_margin(egui::Margin::symmetric(8, 5))
                .show(ui, |ui| {
                    ui.label(
                        egui::RichText::new(ch.to_string())
                            .size(18.0)
                            .monospace()
                            .strong()
                            .color(POKE_RED),
                    );
                });
        }
    });
}

fn render_button_pills(ui: &mut egui::Ui, mask: u32) {
    if mask == 0 {
        ui.label(
            egui::RichText::new("Idle — no active buttons")
                .size(12.0)
                .color(TEXT_MUTED),
        );
        return;
    }
    ui.horizontal_wrapped(|ui| {
        for &(bit, label) in BUTTON_LABELS {
            if (mask & (1u32 << bit)) != 0 {
                pill_badge(ui, label, BG_DEEP, POKE_GOLD);
            }
        }
    });
}

fn status_pill_badge(ui: &mut egui::Ui, text: &str, fg: egui::Color32, bg: egui::Color32) {
    egui::Frame::NONE
        .fill(bg)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(10.0)
        .inner_margin(egui::Margin::symmetric(8, 3))
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 5.0;
                let (dot, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
                ui.painter().circle_filled(dot.center(), 3.5, fg);
                ui.label(egui::RichText::new(text).size(11.5).strong().color(fg));
            });
        });
}

fn pill_badge(ui: &mut egui::Ui, text: &str, fg: egui::Color32, bg: egui::Color32) {
    egui::Frame::NONE
        .fill(bg)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(10.0)
        .inner_margin(egui::Margin::symmetric(8, 3))
        .show(ui, |ui| {
            ui.label(egui::RichText::new(text).size(11.5).strong().color(fg));
        });
}

fn log_line_color(line: &str) -> egui::Color32 {
    let lower = line.to_ascii_lowercase();
    if lower.contains("paired") || (lower.contains("connected") && !lower.contains("disconnected")) {
        STATUS_GREEN
    } else if lower.contains("disconnect") || lower.contains("error") || lower.contains("fail") {
        POKE_RED
    } else if lower.contains("regenerated") || lower.contains("listening") {
        POKE_GOLD
    } else {
        TEXT_MUTED
    }
}

fn load_app_icon() -> Option<egui::IconData> {
    let bytes = include_bytes!("../assets/icon.png");
    let img = image::load_from_memory(bytes).ok()?.into_rgba8();
    let (width, height) = img.dimensions();
    Some(egui::IconData {
        rgba: img.into_raw(),
        width,
        height,
    })
}

fn main() -> eframe::Result<()> {
    let shared = Arc::new(Mutex::new(SharedHostState::new(47890)));
    start_servers(Arc::clone(&shared));

    let mut viewport = egui::ViewportBuilder::default()
        .with_inner_size([800.0, 525.0])
        .with_min_inner_size([700.0, 460.0])
        .with_resizable(true);
    if let Some(icon) = load_app_icon() {
        viewport = viewport.with_icon(Arc::new(icon));
    }

    let options = eframe::NativeOptions {
        viewport,
        ..Default::default()
    };
    eframe::run_native(
        "PokePad Host",
        options,
        Box::new(move |cc| {
            let mut visuals = egui::Visuals::dark();
            visuals.widgets.inactive.corner_radius = egui::CornerRadius::same(8);
            visuals.widgets.hovered.corner_radius = egui::CornerRadius::same(8);
            visuals.widgets.active.corner_radius = egui::CornerRadius::same(8);
            cc.egui_ctx.set_visuals(visuals);
            Ok(Box::new(PokePadHostApp::new(shared)))
        }),
    )
}
