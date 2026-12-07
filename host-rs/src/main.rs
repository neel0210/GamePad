#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod crypto;
mod input;
mod network;
mod protocol;
mod qr_art;

use std::sync::{Arc, Mutex};
use eframe::egui;
use rand::Rng;

use crate::network::{start_servers, ConnectionStatus, SharedHostState};

const BG_DEEP: egui::Color32 = egui::Color32::from_rgb(13, 15, 20);
const CARD_SURFACE: egui::Color32 = egui::Color32::from_rgb(22, 26, 35);
const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(15, 18, 25);
const CARD_BORDER: egui::Color32 = egui::Color32::from_rgb(44, 50, 66);
const POKE_RED: egui::Color32 = egui::Color32::from_rgb(239, 83, 80);
const POKE_GOLD: egui::Color32 = egui::Color32::from_rgb(255, 202, 40);
const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(102, 187, 106);
const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(236, 240, 246);
const TEXT_MUTED: egui::Color32 = egui::Color32::from_rgb(150, 160, 180);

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
    rate_sample_at: std::time::Instant,
    prev_packets: u64,
    prev_bytes: u64,
    pps: f32,
    kbps: f32,
}

impl PokePadHostApp {
    fn new(shared: Arc<Mutex<SharedHostState>>) -> Self {
        Self {
            shared,
            qr_texture: None,
            rendered_qr_uri: String::new(),
            copied_until: None,
            rate_sample_at: std::time::Instant::now(),
            prev_packets: 0,
            prev_bytes: 0,
            pps: 0.0,
            kbps: 0.0,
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
        ctx.request_repaint_after(std::time::Duration::from_millis(50));

        let (
            uri,
            pin,
            lan_ip,
            port,
            host_name,
            peer,
            status,
            paired_at,
            last_seen,
            encrypted,
            inj_enabled,
            last_buttons,
            pkt_count,
            input_pkts,
            mouse_pkts,
            ping_pkts,
            bytes_rx,
            decrypt_errs,
            logs,
        ) = {
            let mut st = self.shared.lock().unwrap();
            let status = st.connection_status();
            if status == ConnectionStatus::Disconnected && !st.timed_out_logged {
                st.timed_out_logged = true;
                st.last_buttons = 0;
                let p = st.connected_peer.clone().unwrap_or_else(|| "peer".to_string());
                st.push_log(format!("Connection timed out ({p} silent >20s)"));
            } else if st.last_buttons != 0
                && st.last_input_at.is_some_and(|t| t.elapsed().as_secs_f32() > 2.0)
            {
                st.last_buttons = 0;
            }
            (
                st.qr_uri(),
                st.pin.clone(),
                st.lan_ip.clone(),
                st.port,
                st.host_name.clone(),
                st.connected_peer.clone(),
                status,
                st.paired_at,
                st.last_seen,
                st.session_key.is_some(),
                st.injection_enabled,
                st.last_buttons,
                st.packet_count,
                st.input_packets,
                st.mouse_packets,
                st.ping_packets,
                st.bytes_received,
                st.decrypt_errors,
                st.logs.clone(),
            )
        };

        let dt = self.rate_sample_at.elapsed().as_secs_f32();
        if dt >= 1.0 {
            self.pps = (pkt_count.saturating_sub(self.prev_packets)) as f32 / dt;
            self.kbps = (bytes_rx.saturating_sub(self.prev_bytes)) as f32 / 1024.0 / dt;
            self.prev_packets = pkt_count;
            self.prev_bytes = bytes_rx;
            self.rate_sample_at = std::time::Instant::now();
        }

        self.ensure_qr_texture(ctx, &uri);

        egui::CentralPanel::default()
            .frame(egui::Frame::central_panel(&ctx.style()).fill(BG_DEEP).inner_margin(16.0))
            .show(ctx, |ui| {
                render_header(ui, &host_name, peer.as_deref(), status, pkt_count, self.pps);
                ui.add_space(10.0);

                let mut render_beacon = |ui: &mut egui::Ui| {
                    card_frame().show(ui, |ui| {
                        ui.vertical_centered(|ui| {
                            ui.label(
                                egui::RichText::new("PAIRING BEACON")
                                    .size(11.0)
                                    .strong()
                                    .color(POKE_GOLD),
                            );
                            ui.add_space(8.0);

                            let outer_side = (ui.available_width() * 0.72).clamp(170.0, 250.0);
                            let (outer_rect, _) = ui.allocate_exact_size(
                                egui::vec2(outer_side, outer_side),
                                egui::Sense::hover(),
                            );
                            let qr_side = outer_side * 0.68;
                            let qr_rect = egui::Rect::from_center_size(
                                outer_rect.center(),
                                egui::vec2(qr_side, qr_side),
                            );
                            qr_art::paint_outer_pokeball_frame(
                                ui.painter(),
                                qr_rect,
                                status == ConnectionStatus::Connected,
                            );
                            if let Some(tex) = &self.qr_texture {
                                ui.put(
                                    qr_rect,
                                    egui::Image::new((tex.id(), egui::vec2(qr_side, qr_side))).corner_radius(10.0),
                                );
                            }

                            ui.add_space(14.0);
                            render_pin_tiles(ui, &pin);
                            ui.add_space(10.0);

                            ui.horizontal_wrapped(|ui| {
                                pill_badge(ui, &format!("WiFi {lan_ip}:{port}"), TEXT_PRIMARY, CARD_INSET);
                                if ui.button("Refresh IP").clicked() {
                                    self.shared.lock().unwrap().refresh_lan_ip();
                                }
                                let copied_active = self
                                    .copied_until
                                    .is_some_and(|t| t > std::time::Instant::now());
                                let copy_label = if copied_active { "Copied" } else { "Copy URI" };
                                if ui.button(copy_label).clicked() {
                                    ctx.copy_text(uri.clone());
                                    self.copied_until = Some(
                                        std::time::Instant::now() + std::time::Duration::from_secs(2),
                                    );
                                }
                                if ui.button("New PIN & QR").clicked() {
                                    let mut st = self.shared.lock().unwrap();
                                    st.pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
                                    st.push_log("Regenerated pairing PIN & QR".to_string());
                                }
                            });
                        });
                    });
                };

                let render_controls = |ui: &mut egui::Ui| {
                    ui.vertical(|ui| {
                        card_frame().show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("SESSION & STATS")
                                        .size(11.0)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    let (enc_lbl, enc_col) = if encrypted {
                                        ("ChaCha20-Poly1305", STATUS_GREEN)
                                    } else {
                                        ("Unencrypted", TEXT_MUTED)
                                    };
                                    pill_badge(ui, enc_lbl, enc_col, CARD_INSET);
                                });
                            });
                            ui.add_space(6.0);

                            let peer_str = peer.as_deref().unwrap_or("device");
                            let age_s = last_seen.map(|t| t.elapsed().as_secs_f32());
                            let (status_text, status_color) = match status {
                                ConnectionStatus::Connected => (format!("Connected to {peer_str} (live)"), STATUS_GREEN),
                                ConnectionStatus::Stale => (
                                    format!("Signal idle ({peer_str}, {:.0}s ago)", age_s.unwrap_or(0.0)),
                                    POKE_GOLD,
                                ),
                                ConnectionStatus::Disconnected => (
                                    format!("Disconnected ({peer_str} timed out)"),
                                    POKE_RED,
                                ),
                                ConnectionStatus::Waiting => ("Waiting for QR scan on same WiFi...".to_string(), POKE_GOLD),
                            };
                            ui.label(egui::RichText::new(status_text).strong().color(status_color));
                            ui.add_space(4.0);

                            let uptime = paired_at.map(|t| {
                                let s = t.elapsed().as_secs();
                                format!("{:02}:{:02}", s / 60, s % 60)
                            }).unwrap_or_else(|| "--:--".to_string());
                            let last_pkt = age_s.map(|a| if a < 1.0 { "live".to_string() } else { format!("{a:.0}s ago") })
                                .unwrap_or_else(|| "--".to_string());
                            ui.label(
                                egui::RichText::new(format!(
                                    "Rate: {:.0} pkt/s ({:.1} KB/s)  |  Uptime: {}  |  Last pkt: {}",
                                    self.pps, self.kbps, uptime, last_pkt
                                ))
                                .size(11.0)
                                .monospace()
                                .color(TEXT_MUTED),
                            );
                            ui.label(
                                egui::RichText::new(format!(
                                    "Input: {input_pkts}  |  Mouse: {mouse_pkts}  |  Ping: {ping_pkts}  |  Auth err: {decrypt_errs}"
                                ))
                                .size(11.0)
                                .monospace()
                                .color(if decrypt_errs > 0 { POKE_RED } else { TEXT_MUTED }),
                            );
                            ui.add_space(6.0);

                            ui.horizontal(|ui| {
                                let mut inj = inj_enabled;
                                if ui.checkbox(&mut inj, "Enable Keyboard / Mouse Input").changed() {
                                    self.shared.lock().unwrap().injection_enabled = inj;
                                }
                            });
                            ui.add_space(4.0);
                            if ui
                                .add_enabled(
                                    peer.is_some(),
                                    egui::Button::new("Disconnect / Clear Session"),
                                )
                                .clicked()
                            {
                                let mut st = self.shared.lock().unwrap();
                                st.session_key = None;
                                st.connected_peer = None;
                                st.paired_at = None;
                                st.last_seen = None;
                                st.last_input_at = None;
                                st.last_input_seq = 0;
                                st.timed_out_logged = false;
                                st.last_buttons = 0;
                                st.push_log("Session disconnected".to_string());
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
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("ACTIVITY LOG")
                                        .size(11.0)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    if ui.small_button("Clear").clicked() {
                                        self.shared.lock().unwrap().logs.clear();
                                    }
                                });
                            });
                            ui.add_space(6.0);
                            egui::Frame::NONE
                                .fill(CARD_INSET)
                                .corner_radius(8.0)
                                .inner_margin(8.0)
                                .show(ui, |ui| {
                                    egui::ScrollArea::vertical().max_height(130.0).show(ui, |ui| {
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
                };

                egui::ScrollArea::vertical().auto_shrink([false, false]).show(ui, |ui| {
                    if ui.available_width() >= 640.0 {
                        ui.columns(2, |cols| {
                            render_beacon(&mut cols[0]);
                            render_controls(&mut cols[1]);
                        });
                    } else {
                        render_beacon(ui);
                        ui.add_space(10.0);
                        render_controls(ui);
                    }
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

fn render_header(
    ui: &mut egui::Ui,
    host_name: &str,
    peer: Option<&str>,
    status: ConnectionStatus,
    pkt_count: u64,
    pps: f32,
) {
    ui.horizontal(|ui| {
        // Mini Pokéball badge
        let (badge_rect, _) = ui.allocate_exact_size(egui::vec2(26.0, 26.0), egui::Sense::hover());
        paint_mini_pokeball(ui.painter(), badge_rect.center(), 12.0);
        ui.add_space(6.0);

        ui.vertical(|ui| {
            ui.horizontal(|ui| {
                ui.label(
                    egui::RichText::new("PokePad Host")
                        .size(20.0)
                        .strong()
                        .color(TEXT_PRIMARY),
                );
                let platform = if cfg!(target_os = "macos") { "macOS" } else { "Windows" };
                pill_badge(ui, platform, POKE_GOLD, CARD_SURFACE);
                pill_badge(ui, host_name, TEXT_MUTED, CARD_SURFACE);
            });
        });

        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            pill_badge(ui, &format!("{pkt_count} pkts · {pps:.0}/s"), TEXT_PRIMARY, CARD_SURFACE);
            let ip_lbl = peer.unwrap_or("peer");
            let (label, col) = match status {
                ConnectionStatus::Connected => (ip_lbl.to_string(), STATUS_GREEN),
                ConnectionStatus::Stale => (format!("{ip_lbl} (Idle)"), POKE_GOLD),
                ConnectionStatus::Disconnected => (format!("{ip_lbl} (Lost)"), POKE_RED),
                ConnectionStatus::Waiting => ("Standby".to_string(), POKE_GOLD),
            };
            status_pill_badge(ui, &label, col, CARD_SURFACE);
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
    let cols = ((ui.available_width() / 64.0).floor() as usize).clamp(4, 6);
    egui::Grid::new("live_btn_grid")
        .spacing([6.0, 6.0])
        .show(ui, |ui| {
            for (idx, &(bit, label)) in BUTTON_LABELS.iter().enumerate() {
                let active = (mask & (1u32 << bit)) != 0;
                let (fg, bg) = if active {
                    (BG_DEEP, POKE_GOLD)
                } else {
                    (TEXT_MUTED, CARD_INSET)
                };
                pill_badge(ui, label, fg, bg);
                if (idx + 1) % cols == 0 {
                    ui.end_row();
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
                let (dot_rect, _) = ui.allocate_exact_size(egui::vec2(8.0, 8.0), egui::Sense::hover());
                ui.painter().circle_filled(dot_rect.center(), 3.5, fg);
                ui.add(egui::Label::new(egui::RichText::new(text).size(11.5).strong().color(fg)).extend());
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
            ui.add(egui::Label::new(egui::RichText::new(text).size(11.5).strong().color(fg)).extend());
        });
}

fn log_line_color(line: &str) -> egui::Color32 {
    let lower = line.to_ascii_lowercase();
    if lower.contains("paired") || lower.contains("connected") && !lower.contains("disconnected") {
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
        .with_inner_size([860.0, 560.0])
        .with_min_inner_size([460.0, 380.0])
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
