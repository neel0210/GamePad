#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod crypto;
mod input;
mod network;
mod protocol;
mod qr_art;

use std::sync::{Arc, Mutex};
use std::time::Duration;
use eframe::egui;
use rand::Rng;

use crate::config::HostConfig;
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

const VIOLET_TID: &str = "01008F6008C5E000";
const VIOLET_BID: &str = "709BFD6611529864";
const VIOLET_VERIFIED_CHEATS: &[(&str, &str)] = &[
    ("Game Speed (L3+Up/Down)", "v3.0.1/4.0.0 • Speed up/slow down via L3 + Up/Down"),
    ("990x Item Use / Max Money (Sell)", "v3.0.1/4.0.0 • Items don't decrease; sell to max cash"),
    ("Infinite HP", "v3.0.1/4.0.0 • Keep party HP full in battle"),
    ("100% Capture Rate", "v3.0.1/4.0.0 • Guaranteed Pokeball catch"),
    ("Max BP / LP", "v3.0.1/4.0.0 • Max Blueberry Points & League Points"),
];

struct PokePadHostApp {
    shared: Arc<Mutex<SharedHostState>>,
    qr_texture: Option<egui::TextureHandle>,
    rendered_qr_uri: String,
    copied_until: Option<std::time::Instant>,
    logs_copied_until: Option<std::time::Instant>,
    qr_zoom_open: bool,
    always_on_top: bool,
    log_errors_only: bool,
    dark_titlebar_applied: bool,
    nx_cheat_text: String,
    last_clipboard_seq: u64,
}

fn save_host_config(st: &SharedHostState) {
    HostConfig {
        keymap_label: st.keymap_profile.label().to_string(),
        injection_enabled: st.injection_enabled,
        launch_at_login: st.launch_at_login,
        trusted_devices: st.trusted_devices.clone(),
    }
    .save();
}

impl PokePadHostApp {
    fn new(shared: Arc<Mutex<SharedHostState>>) -> Self {
        Self {
            shared,
            qr_texture: None,
            rendered_qr_uri: String::new(),
            copied_until: None,
            logs_copied_until: None,
            qr_zoom_open: false,
            always_on_top: false,
            log_errors_only: false,
            dark_titlebar_applied: false,
            nx_cheat_text: format!("[Game Speed (L3+Up/Down)]\n; Paste v3.0.1/4.0.0 hex for {VIOLET_BID}\n"),
            last_clipboard_seq: 0,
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
        if !self.dark_titlebar_applied {
            self.dark_titlebar_applied = true;
            apply_win_dark_titlebar();
        }
        let snap = {
            let st = self.shared.lock().unwrap();
            let recently_active = st
                .last_seen
                .is_some_and(|t| t.elapsed() < Duration::from_secs(3))
                || st.last_buttons != 0;
            let uptime_secs = st
                .paired_at
                .filter(|_| st.connected_peer.is_some() || st.session_key.is_some())
                .map(|t| t.elapsed().as_secs())
                .unwrap_or(0);
            let mouse_active = st
                .last_mouse_at
                .is_some_and(|t| t.elapsed() < Duration::from_millis(800));
            (
                st.qr_uri(),
                st.pin.clone(),
                st.lan_ip.clone(),
                st.port,
                st.host_name.clone(),
                st.connected_peer.clone(),
                st.connected_device_name.clone(),
                st.connected_port,
                st.connection_status(),
                st.injection_enabled,
                st.keymap_profile,
                st.last_buttons,
                st.last_gamepad,
                st.last_mouse_dx,
                st.last_mouse_dy,
                mouse_active,
                st.packet_count,
                st.input_packets,
                st.bytes_received,
                st.decrypt_errors,
                uptime_secs,
                recently_active,
                st.launch_at_login,
                st.trusted_devices.clone(),
                st.latest_clipboard.clone(),
                st.clipboard_seq,
                st.logs.clone(),
            )
        };
        let (
            uri,
            pin,
            lan_ip,
            port,
            host_name,
            peer,
            device_name,
            peer_port,
            conn_status,
            inj_enabled,
            keymap,
            last_buttons,
            last_gamepad,
            mouse_dx,
            mouse_dy,
            mouse_active,
            pkt_count,
            input_pkts,
            bytes_rx,
            decrypt_errs,
            uptime_secs,
            recently_active,
            launch_at_login,
            trusted_devices,
            latest_clipboard,
            clipboard_seq,
            logs,
        ) = snap;

        if clipboard_seq != self.last_clipboard_seq {
            self.last_clipboard_seq = clipboard_seq;
            if let Some(txt) = latest_clipboard {
                ctx.copy_text(txt);
            }
        }

        // Battery-friendly adaptive redraw: event-driven wakeup via ui_ctx on Standby (0 Hz),
        // slow 1.5s status tick when idle-connected, 200ms only during live input.
        if recently_active {
            ctx.request_repaint_after(Duration::from_millis(200));
        } else if conn_status != ConnectionStatus::Waiting {
            ctx.request_repaint_after(Duration::from_millis(1500));
        }

        self.ensure_qr_texture(ctx, &uri);

        egui::TopBottomPanel::top("top_header")
            .frame(
                egui::Frame::NONE
                    .fill(HEADER_BG)
                    .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                    .inner_margin(egui::Margin::symmetric(20, 12)),
            )
            .show(ctx, |ui| {
                render_header(
                    ui,
                    &mut self.always_on_top,
                    &host_name,
                    device_name.as_deref(),
                    peer.as_deref(),
                    conn_status,
                    pkt_count,
                );
            });

        egui::TopBottomPanel::bottom("dev_footer")
            .frame(
                egui::Frame::NONE
                    .fill(HEADER_BG)
                    .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                    .inner_margin(egui::Margin::symmetric(20, 9)),
            )
            .show(ctx, |ui| {
                render_footer(ui);
            });

        egui::CentralPanel::default()
            .frame(
                egui::Frame::central_panel(&ctx.style())
                    .fill(BG_DEEP)
                    .inner_margin(egui::Margin::symmetric(20, 16)),
            )
            .show(ctx, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| {
                    if cfg!(target_os = "macos") && !crate::input::is_accessibility_trusted() {
                        egui::Frame::NONE
                            .fill(CARD_SURFACE)
                            .stroke(egui::Stroke::new(1.0_f32, POKE_GOLD))
                            .corner_radius(10.0)
                            .inner_margin(egui::Margin::symmetric(14, 9))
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
                                            st.wake_udp();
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
                                            st.wake_udp();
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
                        ui.add_space(14.0);
                    }

                    // Asymmetric studio layout: ~35% compact Left Rail + ~65% Right Workspace
                    let avail_w = ui.available_width();
                    let left_w = (avail_w * 0.35).clamp(290.0, 340.0);
                    let gutter = 16.0;
                    let right_w = (avail_w - left_w - gutter).max(340.0);

                    ui.horizontal_top(|ui| {
                        // LEFT RAIL: Pairing Beacon + Mapped Device & Connection Info
                        ui.allocate_ui_with_layout(
                            egui::vec2(left_w, 0.0),
                            egui::Layout::top_down(egui::Align::Min),
                            |ui| {
                                ui.set_width(left_w);
                                card_frame().show(ui, |ui| {
                                    ui.vertical_centered(|ui| {
                                        ui.label(
                                            egui::RichText::new("PAIRING BEACON")
                                                .size(11.0)
                                                .strong()
                                                .color(POKE_GOLD),
                                        );
                                        ui.add_space(10.0);

                                        let outer_size = egui::vec2(236.0, 236.0);
                                        let (outer_rect, _) = ui.allocate_exact_size(outer_size, egui::Sense::hover());
                                        let qr_side = 176.0;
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
                                            let resp = ui
                                                .interact(qr_rect, ui.id().with("qr_zoom_click"), egui::Sense::click())
                                                .on_hover_text("Click QR to enlarge");
                                            if resp.clicked() {
                                                self.qr_zoom_open = true;
                                            }
                                        }

                                        ui.add_space(12.0);
                                        render_pin_tiles(ui, &pin);
                                        ui.add_space(12.0);

                                        pill_badge(ui, &format!("WiFi {lan_ip}:{port}"), TEXT_PRIMARY, CARD_INSET);
                                        ui.add_space(8.0);

                                        ui.horizontal(|ui| {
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
                                                egui::RichText::new("New PIN").color(egui::Color32::WHITE).strong(),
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

                                ui.add_space(14.0);

                                // MAPPED DEVICE CONNECTION CARD
                                card_frame().show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.label(
                                            egui::RichText::new("DEVICE CONNECTION")
                                                .size(11.0)
                                                .strong()
                                                .color(POKE_GOLD),
                                        );
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            let (lbl, col) = match conn_status {
                                                ConnectionStatus::Connected => ("Live", STATUS_GREEN),
                                                ConnectionStatus::Stale => ("Idle", POKE_GOLD),
                                                ConnectionStatus::Disconnected => ("Lost", POKE_RED),
                                                ConnectionStatus::Waiting => ("Standby", POKE_GOLD),
                                            };
                                            status_pill_badge(ui, lbl, col, CARD_INSET);
                                        });
                                    });
                                    ui.add_space(10.0);

                                    let display_name = device_name
                                        .as_deref()
                                        .or(peer.as_deref())
                                        .unwrap_or("Waiting for device...");
                                    let name_color = if conn_status == ConnectionStatus::Connected {
                                        STATUS_GREEN
                                    } else if peer.is_some() {
                                        POKE_GOLD
                                    } else {
                                        TEXT_MUTED
                                    };
                                    ui.label(
                                        egui::RichText::new(display_name)
                                            .size(14.5)
                                            .strong()
                                            .color(name_color),
                                    );
                                    ui.add_space(8.0);

                                    let endpoint = match (&peer, peer_port) {
                                        (Some(ip), Some(pt)) => format!("{ip}:{pt}"),
                                        (Some(ip), None) => format!("{ip}:{port}"),
                                        _ => "—".to_string(),
                                    };
                                    let up_str = if peer.is_some() {
                                        format!("{:02}:{:02}", uptime_secs / 60, uptime_secs % 60)
                                    } else {
                                        "--:--".to_string()
                                    };
                                    let kb = bytes_rx as f64 / 1024.0;
                                    let traffic = if kb >= 1024.0 {
                                        format!("{pkt_count} pkts ({:.1} MB)", kb / 1024.0)
                                    } else {
                                        format!("{pkt_count} pkts ({kb:.0} KB)")
                                    };

                                    egui::Frame::NONE
                                        .fill(CARD_INSET)
                                        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                                        .corner_radius(10.0)
                                        .inner_margin(10.0)
                                        .show(ui, |ui| {
                                            ui.set_width(ui.available_width());
                                            render_kv_row(ui, "Endpoint", &endpoint);
                                            render_kv_row(ui, "Transport", "WiFi UDP · ChaCha20");
                                            render_kv_row(ui, "Uptime", &up_str);
                                            render_kv_row(ui, "Traffic", &traffic);
                                        });

                                    ui.add_space(10.0);
                                    if ui
                                        .add_enabled(
                                            peer.is_some(),
                                            egui::Button::new("Disconnect / Clear Session")
                                                .min_size(egui::vec2(ui.available_width(), 28.0))
                                                .corner_radius(8.0),
                                        )
                                        .clicked()
                                    {
                                        let mut st = self.shared.lock().unwrap();
                                        st.session_key = None;
                                        st.connected_peer = None;
                                        st.connected_device_name = None;
                                        st.connected_port = None;
                                        st.paired_at = None;
                                        st.last_buttons = 0;
                                        st.last_gamepad = Default::default();
                                        st.push_log("Session disconnected".to_string());
                                    }
                                });
                            },
                        );

                        ui.add_space(gutter);

                        // RIGHT WORKSPACE: Session, Keymap & Packet Security, Telemetry, Logs
                        ui.allocate_ui_with_layout(
                            egui::vec2(right_w, 0.0),
                            egui::Layout::top_down(egui::Align::Min),
                            |ui| {
                                ui.set_width(right_w);

                                // 1. SESSION & INPUT CONTROLS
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
                                    ui.add_space(10.0);

                                    ui.horizontal(|ui| {
                                        let mut inj = inj_enabled;
                                        if ui.checkbox(&mut inj, "Enable Keyboard & Mouse Injection").changed() {
                                            let mut st = self.shared.lock().unwrap();
                                            st.injection_enabled = inj;
                                            save_host_config(&st);
                                        }
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            if ui.add(egui::Button::new("Test Key (2s)").corner_radius(8.0)).clicked() {
                                                let s = Arc::clone(&self.shared);
                                                std::thread::spawn(move || {
                                                    std::thread::sleep(Duration::from_secs(2));
                                                    let mut st = s.lock().unwrap();
                                                    st.test_key_requested = true;
                                                    st.wake_udp();
                                                });
                                                self.shared.lock().unwrap().push_log(
                                                    "Test Key armed — focus your game window within 2s!".to_string(),
                                                );
                                            }
                                            egui::ComboBox::from_id_salt("keymap_profile")
                                                .selected_text(keymap.label())
                                                .show_ui(ui, |ui| {
                                                    for &p in KeymapProfile::ALL {
                                                        if ui.selectable_label(keymap == p, p.label()).clicked() {
                                                            let mut st = self.shared.lock().unwrap();
                                                            st.keymap_profile = p;
                                                            save_host_config(&st);
                                                            st.push_log(format!("Keymap switched to {}", p.label()));
                                                        }
                                                    }
                                                });
                                        });
                                    });

                                    if cfg!(target_os = "windows") {
                                        ui.add_space(6.0);
                                        ui.horizontal(|ui| {
                                            let mut autostart = launch_at_login;
                                            if ui.checkbox(&mut autostart, "Launch at Windows Startup").changed() {
                                                match HostConfig::set_windows_autostart(autostart) {
                                                    Ok(()) => {
                                                        let mut st = self.shared.lock().unwrap();
                                                        st.launch_at_login = autostart;
                                                        save_host_config(&st);
                                                        st.push_log(format!("Windows startup: {autostart}"));
                                                    }
                                                    Err(err) => {
                                                        self.shared.lock().unwrap().push_log(format!("Startup toggle error: {err}"));
                                                    }
                                                }
                                            }
                                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                                if ui.add(egui::Button::new("Minimize").corner_radius(8.0)).clicked() {
                                                    ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(true));
                                                }
                                            });
                                        });
                                    }

                                    if !trusted_devices.is_empty() {
                                        ui.add_space(6.0);
                                        ui.horizontal(|ui| {
                                            ui.label(
                                                egui::RichText::new("TRUSTED DEVICES:")
                                                    .size(10.5)
                                                    .strong()
                                                    .color(TEXT_MUTED),
                                            );
                                            for dev in &trusted_devices {
                                                ui.horizontal(|ui| {
                                                    pill_badge(ui, dev, TEXT_PRIMARY, CARD_INSET);
                                                    if ui.small_button("Revoke").clicked() {
                                                        let mut st = self.shared.lock().unwrap();
                                                        st.trusted_devices.retain(|d| d != dev);
                                                        save_host_config(&st);
                                                        st.push_log(format!("Revoked device: {dev}"));
                                                    }
                                                });
                                            }
                                        });
                                    }

                                    if cfg!(target_os = "macos") {
                                        ui.add_space(8.0);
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
                                                st.wake_udp();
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
                                                st.wake_udp();
                                                st.push_log(if ok {
                                                    "Reset old Accessibility TCC entries".to_string()
                                                } else {
                                                    "tccutil reset failed".to_string()
                                                });
                                            }
                                        });
                                    }
                                });

                                ui.add_space(14.0);

                                // 2. DEDICATED SECTION: KEYMAP BINDINGS & PACKET SECURITY
                                card_frame().show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.label(
                                            egui::RichText::new("KEYMAP & PACKET HEALTH")
                                                .size(11.0)
                                                .strong()
                                                .color(POKE_GOLD),
                                        );
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            pill_badge(ui, keymap.label(), TEXT_PRIMARY, CARD_INSET);
                                        });
                                    });
                                    ui.add_space(8.0);

                                    egui::Frame::NONE
                                        .fill(CARD_INSET)
                                        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                                        .corner_radius(10.0)
                                        .inner_margin(10.0)
                                        .show(ui, |ui| {
                                            ui.set_width(ui.available_width());
                                            ui.horizontal_wrapped(|ui| {
                                                for token in keymap.hint().split_whitespace() {
                                                    if token == "+" {
                                                        continue;
                                                    }
                                                    pill_badge(ui, token, TEXT_PRIMARY, CARD_SURFACE);
                                                }
                                            });
                                        });

                                    ui.add_space(8.0);

                                    if decrypt_errs > 0 {
                                        egui::Frame::NONE
                                            .fill(egui::Color32::from_rgb(38, 16, 20))
                                            .stroke(egui::Stroke::new(1.0_f32, POKE_RED))
                                            .corner_radius(10.0)
                                            .inner_margin(egui::Margin::symmetric(10, 7))
                                            .show(ui, |ui| {
                                                ui.set_width(ui.available_width());
                                                ui.horizontal(|ui| {
                                                    ui.label(
                                                        egui::RichText::new(format!(
                                                            "⚠ {decrypt_errs} rejected packet(s) — re-scan QR if host restarted"
                                                        ))
                                                        .size(11.5)
                                                        .strong()
                                                        .color(POKE_RED),
                                                    );
                                                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                                        if ui.add(egui::Button::new("Dismiss").corner_radius(6.0)).clicked() {
                                                            let mut st = self.shared.lock().unwrap();
                                                            st.decrypt_errors = 0;
                                                            st.unpaired_warned = false;
                                                        }
                                                    });
                                                });
                                            });
                                    } else {
                                        ui.horizontal(|ui| {
                                            status_pill_badge(
                                                ui,
                                                "0 rejected packets • Key integrity OK",
                                                STATUS_GREEN,
                                                CARD_INSET,
                                            );
                                            pill_badge(
                                                ui,
                                                &format!("{input_pkts} input pkts"),
                                                TEXT_MUTED,
                                                CARD_INSET,
                                            );
                                        });
                                    }
                                });

                                ui.add_space(14.0);

                                // 3. LIVE INPUT TELEMETRY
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
                                    ui.add_space(8.0);
                                    draw_visual_controller(ui, last_buttons, last_gamepad);
                                    ui.add_space(8.0);
                                    render_button_pills(ui, last_buttons);
                                    ui.add_space(6.0);
                                    ui.horizontal(|ui| {
                                        let ls = format!(
                                            "L-Stick ({:.0}%, {:.0}%)",
                                            last_gamepad.left_stick_x as f32 / 327.67,
                                            last_gamepad.left_stick_y as f32 / 327.67
                                        );
                                        let touch = if mouse_active {
                                            format!("Touch {mouse_dx:+},{mouse_dy:+}")
                                        } else {
                                            "Touch Idle".to_string()
                                        };
                                        pill_badge(ui, &ls, TEXT_MUTED, CARD_INSET);
                                        pill_badge(
                                            ui,
                                            &touch,
                                            if mouse_active { STATUS_GREEN } else { TEXT_MUTED },
                                            CARD_INSET,
                                        );
                                    });
                                });

                                ui.add_space(14.0);

                                // 4. DEDICATED LOGS SECTION
                                card_frame().show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.label(
                                            egui::RichText::new("LOGS")
                                                .size(11.0)
                                                .strong()
                                                .color(POKE_GOLD),
                                        );
                                        let filtered: Vec<&String> = logs
                                            .iter()
                                            .rev()
                                            .filter(|l| {
                                                if !self.log_errors_only {
                                                    return true;
                                                }
                                                let low = l.to_ascii_lowercase();
                                                low.contains("err")
                                                    || low.contains("fail")
                                                    || low.contains("warn")
                                                    || low.contains("disconnect")
                                                    || low.contains("timeout")
                                                    || low.contains("unpaired")
                                            })
                                            .collect();
                                        pill_badge(ui, &format!("{}", filtered.len()), TEXT_MUTED, CARD_INSET);
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            if ui.add(egui::Button::new("Clear").corner_radius(7.0)).clicked() {
                                                self.shared.lock().unwrap().logs.clear();
                                            }
                                            let copied_logs = self
                                                .logs_copied_until
                                                .is_some_and(|t| t > std::time::Instant::now());
                                            if ui
                                                .add(egui::Button::new(if copied_logs { "Copied!" } else { "Copy" }).corner_radius(7.0))
                                                .clicked()
                                            {
                                                ctx.copy_text(logs.join("\n"));
                                                self.logs_copied_until = Some(
                                                    std::time::Instant::now() + Duration::from_secs(2),
                                                );
                                            }
                                            let flt_lbl = if self.log_errors_only { "Warn/Err" } else { "All" };
                                            if ui.selectable_label(self.log_errors_only, flt_lbl).clicked() {
                                                self.log_errors_only = !self.log_errors_only;
                                            }
                                        });
                                    });
                                    ui.add_space(8.0);
                                    egui::Frame::NONE
                                        .fill(CARD_INSET)
                                        .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                                        .corner_radius(10.0)
                                        .inner_margin(10.0)
                                        .show(ui, |ui| {
                                            ui.set_width(ui.available_width());
                                            egui::ScrollArea::vertical()
                                                .min_scrolled_height(120.0)
                                                .max_height(160.0)
                                                .show(ui, |ui| {
                                                    let visible: Vec<&String> = logs
                                                        .iter()
                                                        .rev()
                                                        .filter(|l| {
                                                            if !self.log_errors_only {
                                                                return true;
                                                            }
                                                            let low = l.to_ascii_lowercase();
                                                            low.contains("err")
                                                                || low.contains("fail")
                                                                || low.contains("warn")
                                                                || low.contains("disconnect")
                                                                || low.contains("timeout")
                                                                || low.contains("unpaired")
                                                        })
                                                        .collect();
                                                    if visible.is_empty() {
                                                        ui.label(
                                                            egui::RichText::new("No matching logs")
                                                                .monospace()
                                                                .size(11.0)
                                                                .color(TEXT_MUTED),
                                                        );
                                                    } else {
                                                        for line in visible {
                                                            let col = log_line_color(line);
                                                            ui.label(
                                                                egui::RichText::new(line)
                                                                    .monospace()
                                                                    .size(11.0)
                                                                    .color(col),
                                                            );
                                                        }
                                                    }
                                                });
                                        });
                                });

                                ui.add_space(14.0);

                                // 5. NX POKÉMON VIOLET CHEAT CODES
                                card_frame().show(ui, |ui| {
                                    ui.horizontal(|ui| {
                                        ui.label(
                                            egui::RichText::new("NX POKÉMON VIOLET CHEATS")
                                                .size(11.0)
                                                .strong()
                                                .color(POKE_GOLD),
                                        );
                                        pill_badge(ui, &format!("TID {VIOLET_TID}"), TEXT_PRIMARY, CARD_INSET);
                                        pill_badge(ui, &format!("BID {VIOLET_BID}"), POKE_GOLD, CARD_INSET);
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            ui.hyperlink_to(
                                                egui::RichText::new("CheatSlips").size(11.0).color(POKE_GOLD),
                                                "https://www.cheatslips.com/game/pokemon-violet",
                                            );
                                        });
                                    });
                                    ui.add_space(8.0);
                                    for &(name, desc) in VIOLET_VERIFIED_CHEATS {
                                        egui::Frame::NONE
                                            .fill(CARD_INSET)
                                            .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                                            .corner_radius(8.0)
                                            .inner_margin(egui::Margin::symmetric(10, 6))
                                            .show(ui, |ui| {
                                                ui.horizontal(|ui| {
                                                    ui.vertical(|ui| {
                                                        ui.label(egui::RichText::new(name).size(11.5).strong().color(TEXT_PRIMARY));
                                                        ui.label(egui::RichText::new(desc).size(10.5).color(TEXT_MUTED));
                                                    });
                                                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                                        if ui.add(egui::Button::new("Insert").corner_radius(7.0)).clicked() {
                                                            self.nx_cheat_text.push_str(&format!("\n[{name}]\n; paste hex for {VIOLET_BID}\n"));
                                                        }
                                                    });
                                                });
                                            });
                                    }
                                    ui.add_space(6.0);
                                    ui.add(
                                        egui::TextEdit::multiline(&mut self.nx_cheat_text)
                                            .font(egui::TextStyle::Monospace)
                                            .desired_rows(3)
                                            .desired_width(f32::INFINITY),
                                    );
                                    ui.add_space(6.0);
                                    ui.horizontal(|ui| {
                                        let write_btn = egui::Button::new(
                                            egui::RichText::new(format!("Write {VIOLET_BID}.txt to NX Mods"))
                                                .color(egui::Color32::WHITE)
                                                .strong(),
                                        )
                                        .fill(POKE_RED_BTN)
                                        .corner_radius(8.0);
                                        if ui.add(write_btn).clicked() {
                                            match write_violet_nx_cheat(&self.nx_cheat_text) {
                                                Ok(path) => self.shared.lock().unwrap().push_log(format!("Wrote NX cheat: {path}")),
                                                Err(err) => self.shared.lock().unwrap().push_log(format!("NX cheat write error: {err}")),
                                            }
                                        }
                                    });
                                });
                            },
                        );
                    });
                });
            });

        if self.qr_zoom_open {
            egui::Window::new("Pairing QR Zoom")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, egui::vec2(0.0, 0.0))
                .show(ctx, |ui| {
                    ui.vertical_centered(|ui| {
                        let zoom_size = egui::vec2(330.0, 330.0);
                        let (outer_rect, _) = ui.allocate_exact_size(zoom_size, egui::Sense::hover());
                        let qr_rect = egui::Rect::from_center_size(
                            outer_rect.center(),
                            egui::vec2(256.0, 256.0),
                        );
                        qr_art::paint_outer_pokeball_frame(ui.painter(), qr_rect, peer.is_some());
                        if let Some(tex) = &self.qr_texture {
                            ui.put(
                                qr_rect,
                                egui::Image::new((tex.id(), egui::vec2(256.0, 256.0))).corner_radius(12.0),
                            );
                        }
                        ui.add_space(10.0);
                        render_pin_tiles(ui, &pin);
                        ui.add_space(10.0);
                        if ui.button("Close").clicked() {
                            self.qr_zoom_open = false;
                        }
                    });
                });
        }
    }
}

fn render_kv_row(ui: &mut egui::Ui, label: &str, value: &str) {
    ui.horizontal(|ui| {
        ui.label(egui::RichText::new(label).size(11.0).color(TEXT_MUTED));
        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
            ui.label(egui::RichText::new(value).size(11.5).strong().color(TEXT_PRIMARY));
        });
    });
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
    always_on_top: &mut bool,
    host_name: &str,
    device_name: Option<&str>,
    peer: Option<&str>,
    status: ConnectionStatus,
    pkt_count: u64,
) {
    let ctx = ui.ctx().clone();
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
            if ui.add(egui::Button::new("Min").corner_radius(8.0)).clicked() {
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
            pill_badge(ui, &format!("{pkt_count} pkts"), TEXT_PRIMARY, CARD_SURFACE);
            let name = device_name.or(peer).unwrap_or("Device");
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

fn draw_visual_controller(ui: &mut egui::Ui, mask: u32, gp: crate::protocol::GamepadState) {
    let (rect, _) = ui.allocate_exact_size(egui::vec2(250.0, 74.0), egui::Sense::hover());
    let p = ui.painter();
    p.rect_filled(rect, 14.0, CARD_INSET);
    p.rect_stroke(rect, 14.0, egui::Stroke::new(1.0_f32, CARD_BORDER), egui::StrokeKind::Inside);

    let on = |bit: u32| (mask & (1u32 << bit)) != 0;
    let col = |active: bool| if active { POKE_GOLD } else { CARD_BORDER };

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
    p.circle_filled(ls + egui::vec2(lx, ly), 4.0, if lx.abs() > 0.5 || ly.abs() > 0.5 { POKE_GOLD } else { TEXT_MUTED });
    p.circle_filled(rs + egui::vec2(rx, ry), 4.0, if rx.abs() > 0.5 || ry.abs() > 0.5 { POKE_GOLD } else { TEXT_MUTED });

    // A=0, B=1, X=2, Y=3 diamond
    let fc = egui::pos2(rect.max.x - 42.0, rect.min.y + 38.0);
    p.circle_filled(fc + egui::vec2(11.0, 0.0), 5.0, col(on(0)));
    p.circle_filled(fc + egui::vec2(0.0, 11.0), 5.0, col(on(1)));
    p.circle_filled(fc + egui::vec2(0.0, -11.0), 5.0, col(on(2)));
    p.circle_filled(fc + egui::vec2(-11.0, 0.0), 5.0, col(on(3)));
}

fn write_violet_nx_cheat(content: &str) -> Result<String, String> {
    #[cfg(target_os = "windows")]
    let base = std::env::var_os("APPDATA").map(std::path::PathBuf::from);
    #[cfg(target_os = "macos")]
    let base = std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join("Library/Application Support"));
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    let base = std::env::var_os("HOME").map(|h| std::path::PathBuf::from(h).join(".config"));

    let root = base.ok_or_else(|| "AppData/Home not found".to_string())?;
    let cheats_dir = root
        .join("Ryujinx")
        .join("mods")
        .join("contents")
        .join(VIOLET_TID)
        .join("cheats");
    std::fs::create_dir_all(&cheats_dir).map_err(|e| e.to_string())?;
    let dst = cheats_dir.join(format!("{VIOLET_BID}.txt"));
    std::fs::write(&dst, content).map_err(|e| e.to_string())?;
    Ok(dst.to_string_lossy().into_owned())
}

fn apply_win_dark_titlebar() {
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
    {
        let cfg = HostConfig::load();
        let mut st = shared.lock().unwrap();
        st.injection_enabled = cfg.injection_enabled;
        st.launch_at_login = cfg.launch_at_login;
        st.trusted_devices = cfg.trusted_devices;
        if let Some(&prof) = KeymapProfile::ALL.iter().find(|p| p.label() == cfg.keymap_label) {
            st.keymap_profile = prof;
        }
    }
    start_servers(Arc::clone(&shared));

    let mut viewport = egui::ViewportBuilder::default()
        .with_inner_size([920.0, 620.0])
        .with_min_inner_size([740.0, 500.0])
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
            shared.lock().unwrap().ui_ctx = Some(cc.egui_ctx.clone());
            Ok(Box::new(PokePadHostApp::new(shared)))
        }),
    )
}
