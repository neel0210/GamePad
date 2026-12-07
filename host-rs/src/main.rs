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
use crate::protocol::GamepadState;

const BG_DEEP: egui::Color32 = egui::Color32::from_rgb(11, 14, 20);
const CARD_SURFACE: egui::Color32 = egui::Color32::from_rgb(19, 24, 34);
const CARD_INSET: egui::Color32 = egui::Color32::from_rgb(13, 17, 25);
const CARD_BORDER: egui::Color32 = egui::Color32::from_rgb(35, 43, 59);
const POKE_RED: egui::Color32 = egui::Color32::from_rgb(239, 83, 80);
const POKE_GOLD: egui::Color32 = egui::Color32::from_rgb(255, 202, 40);
const STATUS_GREEN: egui::Color32 = egui::Color32::from_rgb(52, 211, 153);
const TEXT_PRIMARY: egui::Color32 = egui::Color32::from_rgb(241, 245, 249);
const TEXT_MUTED: egui::Color32 = egui::Color32::from_rgb(139, 149, 170);

const DPAD_BUTTONS: &[(u32, &str)] = &[(11, "UP"), (12, "DN"), (13, "LT"), (14, "RT")];
const FACE_BUTTONS: &[(u32, &str)] = &[(0, "A"), (1, "B"), (2, "X"), (3, "Y")];
const SHOULDER_BUTTONS: &[(u32, &str)] = &[(4, "L"), (5, "R"), (6, "ZL"), (7, "ZR")];
const SYSTEM_BUTTONS: &[(u32, &str)] = &[(8, "START"), (9, "SEL")];
const MACRO_BUTTONS: &[(u32, &str)] = &[(17, "SAVE"), (18, "LOAD"), (19, "SHOT")];

const ALL_BUTTONS: &[(u32, &str)] = &[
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
            gamepad,
            mouse_dx,
            mouse_dy,
            mouse_active,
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
                st.last_gamepad = GamepadState::default();
                let p = st.connected_peer.clone().unwrap_or_else(|| "peer".to_string());
                st.push_log(format!("Connection timed out ({p} silent >20s)"));
            } else if st.last_buttons != 0
                && st.last_input_at.is_some_and(|t| t.elapsed().as_secs_f32() > 2.0)
            {
                st.last_buttons = 0;
                st.last_gamepad = GamepadState::default();
            }
            let mouse_active = st.last_mouse_at.is_some_and(|t| t.elapsed().as_secs_f32() < 0.8);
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
                st.last_gamepad,
                st.last_mouse_dx,
                st.last_mouse_dy,
                mouse_active,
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
                ui.add_space(12.0);

                let mut render_beacon = |ui: &mut egui::Ui| {
                    card_frame().show(ui, |ui| {
                        ui.vertical_centered(|ui| {
                            ui.label(
                                egui::RichText::new("PAIRING BEACON")
                                    .size(10.5)
                                    .strong()
                                    .color(POKE_GOLD),
                            );
                            ui.add_space(10.0);

                            let outer_side = (ui.available_width() * 0.70).clamp(170.0, 240.0);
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

                            pill_badge(ui, &format!("WiFi {lan_ip}:{port}"), TEXT_PRIMARY, CARD_INSET);
                            ui.add_space(8.0);

                            ui.horizontal(|ui| {
                                if ui.button("Refresh IP").clicked() {
                                    self.shared.lock().unwrap().refresh_lan_ip();
                                }
                                let copied_active = self
                                    .copied_until
                                    .is_some_and(|t| t > std::time::Instant::now());
                                if ui.button(if copied_active { "Copied" } else { "Copy URI" }).clicked() {
                                    ctx.copy_text(uri.clone());
                                    self.copied_until = Some(
                                        std::time::Instant::now() + std::time::Duration::from_secs(2),
                                    );
                                }
                                if ui.button("New PIN").clicked() {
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
                        // 1. Session & Connection Health Card
                        card_frame().show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("SESSION & CONNECTION")
                                        .size(10.5)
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
                                ConnectionStatus::Connected => {
                                    (format!("Connected to {peer_str} (live)"), STATUS_GREEN)
                                }
                                ConnectionStatus::Stale => (
                                    format!("Signal idle ({peer_str}, {:.0}s ago)", age_s.unwrap_or(0.0)),
                                    POKE_GOLD,
                                ),
                                ConnectionStatus::Disconnected => {
                                    (format!("Disconnected ({peer_str} timed out)"), POKE_RED)
                                }
                                ConnectionStatus::Waiting => {
                                    ("Waiting for QR scan on same WiFi...".to_string(), POKE_GOLD)
                                }
                            };
                            ui.horizontal(|ui| {
                                let (dot, _) = ui.allocate_exact_size(egui::vec2(10.0, 10.0), egui::Sense::hover());
                                ui.painter().circle_filled(dot.center(), 4.5, status_color);
                                ui.label(egui::RichText::new(status_text).size(13.5).strong().color(status_color));
                            });
                            ui.add_space(8.0);

                            let uptime = paired_at
                                .map(|t| {
                                    let s = t.elapsed().as_secs();
                                    format!("{:02}:{:02}", s / 60, s % 60)
                                })
                                .unwrap_or_else(|| "--:--".to_string());
                            let last_pkt = age_s
                                .map(|a| if a < 1.0 { "live".to_string() } else { format!("{a:.0}s") })
                                .unwrap_or_else(|| "--".to_string());

                            ui.columns(4, |mc| {
                                metric_tile(&mut mc[0], "RATE", &format!("{:.0}/s", self.pps), &format!("{:.1} KB/s", self.kbps), TEXT_PRIMARY);
                                metric_tile(&mut mc[1], "UPTIME", &uptime, if encrypted { "Encrypted" } else { "Standby" }, TEXT_PRIMARY);
                                metric_tile(&mut mc[2], "LAST PKT", &last_pkt, &format!("Ping {ping_pkts}"), TEXT_PRIMARY);
                                let err_col = if decrypt_errs > 0 { POKE_RED } else { TEXT_MUTED };
                                metric_tile(&mut mc[3], "INPUTS", &format!("{input_pkts}"), &format!("Mouse {mouse_pkts} · Err {decrypt_errs}"), err_col);
                            });

                            ui.add_space(8.0);
                            ui.horizontal(|ui| {
                                let mut inj = inj_enabled;
                                if ui.checkbox(&mut inj, "Enable Keyboard / Mouse Input").changed() {
                                    self.shared.lock().unwrap().injection_enabled = inj;
                                }
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    if ui
                                        .add_enabled(peer.is_some(), egui::Button::new("Disconnect"))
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
                                        st.last_gamepad = GamepadState::default();
                                        st.last_mouse_dx = 0;
                                        st.last_mouse_dy = 0;
                                        st.last_mouse_at = None;
                                        st.push_log("Session disconnected".to_string());
                                    }
                                });
                            });
                        });

                        ui.add_space(10.0);

                        // 2. Live Controller & Analog Telemetry Card
                        card_frame().show(ui, |ui| {
                            let active_summary = active_buttons_summary(gamepad.buttons);
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("LIVE INPUT TELEMETRY")
                                        .size(10.5)
                                        .strong()
                                        .color(POKE_GOLD),
                                );
                                ui.add_space(6.0);
                                if active_summary.is_empty() {
                                    ui.label(egui::RichText::new("Idle").size(11.0).color(TEXT_MUTED));
                                } else {
                                    ui.label(egui::RichText::new(active_summary).size(11.0).strong().color(STATUS_GREEN));
                                }
                                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                    ui.label(
                                        egui::RichText::new(format!("0x{:08X}", gamepad.buttons))
                                            .monospace()
                                            .size(11.0)
                                            .color(TEXT_MUTED),
                                    );
                                });
                            });
                            ui.add_space(8.0);

                            render_grouped_telemetry(ui, gamepad, mouse_dx, mouse_dy, mouse_active);
                        });

                        ui.add_space(10.0);

                        // 3. Activity Log Card
                        card_frame().show(ui, |ui| {
                            ui.horizontal(|ui| {
                                ui.label(
                                    egui::RichText::new("ACTIVITY LOG")
                                        .size(10.5)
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
                                    egui::ScrollArea::vertical().max_height(110.0).show(ui, |ui| {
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
                    let avail = ui.available_width();
                    if avail >= 680.0 {
                        let left_w = (avail * 0.37).clamp(270.0, 340.0);
                        let right_w = (avail - left_w - 12.0).max(320.0);
                        ui.horizontal_top(|ui| {
                            ui.allocate_ui(egui::vec2(left_w, 0.0), |ui| render_beacon(ui));
                            ui.add_space(4.0);
                            ui.allocate_ui(egui::vec2(right_w, 0.0), |ui| render_controls(ui));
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
        .corner_radius(12.0)
        .inner_margin(12.0)
}

fn metric_tile(ui: &mut egui::Ui, title: &str, value: &str, sub: &str, sub_col: egui::Color32) {
    egui::Frame::NONE
        .fill(CARD_INSET)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(8.0)
        .inner_margin(egui::Margin::symmetric(8, 6))
        .show(ui, |ui| {
            ui.set_min_width(ui.available_width());
            ui.label(egui::RichText::new(title).size(9.5).strong().color(TEXT_MUTED));
            ui.label(egui::RichText::new(value).size(14.0).monospace().strong().color(TEXT_PRIMARY));
            ui.label(egui::RichText::new(sub).size(10.0).color(sub_col));
        });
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
        pill_badge(ui, platform, POKE_GOLD, CARD_SURFACE);
        pill_badge(ui, host_name, TEXT_MUTED, CARD_SURFACE);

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
        ui.label(egui::RichText::new("PIN").size(11.5).strong().color(TEXT_MUTED));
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
                            .size(17.0)
                            .monospace()
                            .strong()
                            .color(POKE_RED),
                    );
                });
        }
    });
}

fn active_buttons_summary(mask: u32) -> String {
    if mask == 0 {
        return String::new();
    }
    ALL_BUTTONS
        .iter()
        .filter(|&&(bit, _)| (mask & (1u32 << bit)) != 0)
        .map(|&(_, label)| label)
        .collect::<Vec<_>>()
        .join(" + ")
}

fn render_grouped_telemetry(
    ui: &mut egui::Ui,
    gp: GamepadState,
    mouse_dx: i16,
    mouse_dy: i16,
    mouse_active: bool,
) {
    ui.columns(2, |cols| {
        button_group_row(&mut cols[0], "D-PAD", DPAD_BUTTONS, gp.buttons);
        cols[0].add_space(6.0);
        button_group_row(&mut cols[0], "SHOULDERS", SHOULDER_BUTTONS, gp.buttons);

        button_group_row(&mut cols[1], "FACE", FACE_BUTTONS, gp.buttons);
        cols[1].add_space(6.0);
        cols[1].horizontal(|ui| {
            ui.vertical(|ui| button_group_row(ui, "SYS", SYSTEM_BUTTONS, gp.buttons));
            ui.add_space(8.0);
            ui.vertical(|ui| button_group_row(ui, "MACROS", MACRO_BUTTONS, gp.buttons));
        });
    });

    ui.add_space(8.0);
    egui::Frame::NONE
        .fill(CARD_INSET)
        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
        .corner_radius(8.0)
        .inner_margin(egui::Margin::symmetric(10, 7))
        .show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.spacing_mut().item_spacing.x = 8.0;
                stick_indicator(ui, "L-STK", gp.left_stick_x, gp.left_stick_y);
                stick_indicator(ui, "R-STK", gp.right_stick_x, gp.right_stick_y);
                trigger_bar(ui, "LT", gp.left_trigger);
                trigger_bar(ui, "RT", gp.right_trigger);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let (m_txt, m_col) = if mouse_active {
                        (format!("Touch {mouse_dx:+},{mouse_dy:+}"), STATUS_GREEN)
                    } else {
                        ("Touch idle".to_string(), TEXT_MUTED)
                    };
                    ui.add(egui::Label::new(egui::RichText::new(m_txt).monospace().size(10.5).color(m_col)).extend());
                });
            });
        });
}

fn button_group_row(ui: &mut egui::Ui, group: &str, items: &[(u32, &str)], mask: u32) {
    ui.label(egui::RichText::new(group).size(9.5).strong().color(TEXT_MUTED));
    ui.add_space(3.0);
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 4.0;
        for &(bit, label) in items {
            let active = (mask & (1u32 << bit)) != 0;
            let (fg, bg, stroke_col) = if active {
                (BG_DEEP, POKE_GOLD, POKE_GOLD)
            } else {
                (TEXT_MUTED, CARD_INSET, CARD_BORDER)
            };
            egui::Frame::NONE
                .fill(bg)
                .stroke(egui::Stroke::new(1.0_f32, stroke_col))
                .corner_radius(6.0)
                .inner_margin(egui::Margin::symmetric(7, 4))
                .show(ui, |ui| {
                    ui.add(egui::Label::new(egui::RichText::new(label).size(10.5).strong().color(fg)).extend());
                });
        }
    });
}

fn stick_indicator(ui: &mut egui::Ui, label: &str, x: i16, y: i16) {
    let nx = (x as f32 / 32767.0).clamp(-1.0, 1.0);
    let ny = (y as f32 / 32767.0).clamp(-1.0, 1.0);
    let moved = nx.abs() > 0.08 || ny.abs() > 0.08;
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 5.0;
        let (rect, _) = ui.allocate_exact_size(egui::vec2(22.0, 22.0), egui::Sense::hover());
        let c = rect.center();
        let r = 9.5;
        ui.painter().circle_stroke(c, r, egui::Stroke::new(1.0_f32, if moved { POKE_GOLD } else { CARD_BORDER }));
        let dot_pos = egui::pos2(c.x + nx * (r - 3.0), c.y + ny * (r - 3.0));
        ui.painter().circle_filled(dot_pos, 3.0, if moved { POKE_GOLD } else { TEXT_MUTED });
        ui.add(egui::Label::new(egui::RichText::new(label).size(10.0).strong().color(if moved { TEXT_PRIMARY } else { TEXT_MUTED })).extend());
    });
}

fn trigger_bar(ui: &mut egui::Ui, label: &str, val: u8) {
    let frac = val as f32 / 255.0;
    ui.horizontal(|ui| {
        ui.spacing_mut().item_spacing.x = 4.0;
        ui.add(egui::Label::new(egui::RichText::new(label).size(10.0).strong().color(if val > 10 { POKE_GOLD } else { TEXT_MUTED })).extend());
        let (rect, _) = ui.allocate_exact_size(egui::vec2(32.0, 8.0), egui::Sense::hover());
        ui.painter().rect_filled(rect, 3.0, CARD_SURFACE);
        if frac > 0.01 {
            let fill = egui::Rect::from_min_size(rect.min, egui::vec2(rect.width() * frac, rect.height()));
            ui.painter().rect_filled(fill, 3.0, POKE_GOLD);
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
    if lower.contains("paired") || (lower.contains("connected") && !lower.contains("disconnected")) || lower.contains("resumed") {
        STATUS_GREEN
    } else if lower.contains("disconnect") || lower.contains("error") || lower.contains("fail") || lower.contains("timed out") {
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
        .with_inner_size([900.0, 600.0])
        .with_min_inner_size([480.0, 400.0])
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
            visuals.widgets.inactive.corner_radius = egui::CornerRadius::same(7);
            visuals.widgets.hovered.corner_radius = egui::CornerRadius::same(7);
            visuals.widgets.active.corner_radius = egui::CornerRadius::same(7);
            cc.egui_ctx.set_visuals(visuals);
            Ok(Box::new(PokePadHostApp::new(shared)))
        }),
    )
}
