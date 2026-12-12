#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod crypto;
mod input;
mod keymap;
mod network;
mod protocol;
mod qr_art;
mod theme;
mod updater;

use std::sync::{Arc, Mutex};
use std::time::Duration;
use eframe::egui;
use rand::Rng;

use crate::config::HostConfig;
use crate::keymap::KeymapProfile;
use crate::network::{start_servers, ConnectionStatus, SharedHostState};
use crate::theme::*;

struct FrameSnapshot {
    uri: String,
    pin: String,
    lan_ip: String,
    port: u16,
    peer: Option<String>,
    device_name: Option<String>,
    peer_port: Option<u16>,
    conn_status: ConnectionStatus,
    inj_enabled: bool,
    keymap: KeymapProfile,
    last_buttons: u32,
    last_gamepad: crate::protocol::GamepadState,
    mouse_dx: i16,
    mouse_dy: i16,
    mouse_active: bool,
    pkt_count: u64,
    bytes_rx: u64,
    decrypt_errs: u64,
    uptime_secs: u64,
    recently_active: bool,
    launch_at_login: bool,
    trusted_devices: Vec<String>,
    latest_clipboard: Option<String>,
    clipboard_seq: u64,
    logs: Vec<String>,
}

fn save_host_config(st: &SharedHostState) {
    st.save_to_config();
}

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
    last_clipboard_seq: u64,
    ax_trusted: bool,
    update_state: Arc<Mutex<updater::UpdateState>>,
}

impl PokePadHostApp {
    fn new(shared: Arc<Mutex<SharedHostState>>) -> Self {
        let update_state = Arc::new(Mutex::new(updater::UpdateState::Idle));
        updater::check_for_updates(Arc::clone(&update_state), Arc::clone(&shared));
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
            last_clipboard_seq: 0,
            ax_trusted: if cfg!(target_os = "macos") {
                crate::input::is_accessibility_trusted()
            } else {
                true
            },
            update_state,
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
            FrameSnapshot {
                uri: st.qr_uri(),
                pin: st.pin.clone(),
                lan_ip: st.lan_ip.clone(),
                port: st.port,
                peer: st.connected_peer.clone(),
                device_name: st.connected_device_name.clone(),
                peer_port: st.connected_port,
                conn_status: st.connection_status(),
                inj_enabled: st.injection_enabled,
                keymap: st.keymap_profile,
                last_buttons: st.last_buttons,
                last_gamepad: st.last_gamepad,
                mouse_dx: st.last_mouse_dx,
                mouse_dy: st.last_mouse_dy,
                mouse_active,
                pkt_count: st.packet_count,
                bytes_rx: st.bytes_received,
                decrypt_errs: st.decrypt_errors,
                uptime_secs,
                recently_active,
                launch_at_login: st.launch_at_login,
                trusted_devices: st.trusted_devices.clone(),
                latest_clipboard: st.latest_clipboard.clone(),
                clipboard_seq: st.clipboard_seq,
                logs: st.logs.clone(),
            }
        };

        if snap.clipboard_seq != self.last_clipboard_seq {
            self.last_clipboard_seq = snap.clipboard_seq;
            if let Some(ref txt) = snap.latest_clipboard {
                ctx.copy_text(txt.clone());
            }
        }

        if cfg!(target_os = "macos") {
            let trusted_now = crate::input::is_accessibility_trusted();
            if !self.ax_trusted && trusted_now {
                let mut st = self.shared.lock().unwrap();
                st.reinit_injector = true;
                st.wake_udp();
                st.push_log("Accessibility permission granted".to_string());
            }
            self.ax_trusted = trusted_now;
            if !self.ax_trusted {
                ctx.request_repaint_after(Duration::from_millis(850));
            }
        }

        // Battery-friendly adaptive redraw: event-driven wakeup via ui_ctx on Standby (0 Hz),
        // slow 1.5s status tick when idle-connected, 200ms only during live input.
        if snap.recently_active {
            ctx.request_repaint_after(Duration::from_millis(200));
        } else if snap.conn_status != ConnectionStatus::Waiting {
            ctx.request_repaint_after(Duration::from_millis(1500));
        }

        self.ensure_qr_texture(ctx, &snap.uri);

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
                    snap.device_name.as_deref(),
                    snap.peer.as_deref(),
                    snap.conn_status,
                );
            });

        egui::CentralPanel::default()
            .frame(
                egui::Frame::central_panel(&ctx.style())
                    .fill(BG_DEEP)
                    .inner_margin(egui::Margin::symmetric(20, 16)),
            )
            .show(ctx, |ui| {
                egui::ScrollArea::vertical().show(ui, |ui| {
                    if cfg!(target_os = "macos") && !self.ax_trusted {
                        self.show_accessibility_banner(ui);
                        ui.add_space(16.0);
                    }
                    self.show_update_banner(ui);

                    // Responsive breakpoint: wide >= 700px uses asymmetric 34%/66% split; narrow stacks cleanly
                    let avail_w = ui.available_width();
                    let wide = avail_w >= 700.0;
                    let gutter = 16.0;
                    let left_w = if wide {
                        (avail_w * 0.34).clamp(272.0, 324.0)
                    } else {
                        avail_w
                    };
                    let right_w = if wide {
                        (avail_w - left_w - gutter).max(320.0)
                    } else {
                        avail_w
                    };

                    if wide {
                        ui.horizontal_top(|ui| {
                            ui.allocate_ui_with_layout(
                                egui::vec2(left_w, 0.0),
                                egui::Layout::top_down(egui::Align::Min),
                                |ui| {
                                    ui.set_width(left_w);
                                    self.show_left_rail(ui, ctx, left_w, &snap);
                                },
                            );
                            ui.add_space(gutter);
                            ui.allocate_ui_with_layout(
                                egui::vec2(right_w, 0.0),
                                egui::Layout::top_down(egui::Align::Min),
                                |ui| {
                                    ui.set_width(right_w);
                                    self.show_right_stage(ui, ctx, &snap);
                                },
                            );
                        });
                    } else {
                        ui.vertical(|ui| {
                            self.show_left_rail(ui, ctx, left_w, &snap);
                            ui.add_space(16.0);
                            self.show_right_stage(ui, ctx, &snap);
                        });
                    }
                });
            });

        if self.qr_zoom_open {
            egui::Window::new("Pairing QR")
                .collapsible(false)
                .resizable(false)
                .anchor(egui::Align2::CENTER_CENTER, egui::vec2(0.0, 0.0))
                .show(ctx, |ui| {
                    ui.vertical_centered(|ui| {
                        let zoom_size = egui::vec2(320.0, 320.0);
                        let (outer_rect, _) = ui.allocate_exact_size(zoom_size, egui::Sense::hover());
                        let qr_rect = egui::Rect::from_center_size(
                            outer_rect.center(),
                            egui::vec2(248.0, 248.0),
                        );
                        qr_art::paint_outer_pokeball_frame(ui.painter(), qr_rect, snap.peer.is_some());
                        if let Some(tex) = &self.qr_texture {
                            ui.put(
                                qr_rect,
                                egui::Image::new((tex.id(), egui::vec2(248.0, 248.0))).corner_radius(10.0),
                            );
                        }
                        ui.add_space(12.0);
                        render_pin_tiles(ui, &snap.pin);
                        ui.add_space(12.0);
                        if ui.button("Close").clicked() {
                            self.qr_zoom_open = false;
                        }
                    });
                });
        }
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        crate::network::send_disconnect_notice(&self.shared);
    }
}

impl PokePadHostApp {
    fn show_update_banner(&self, ui: &mut egui::Ui) {
        let st = self.update_state.lock().unwrap().clone();
        let (msg, install_url) = match st {
            updater::UpdateState::Available { label, url } => (format!("Update available: {label}"), Some(url)),
            updater::UpdateState::Installing => ("Downloading & installing update...".to_string(), None),
            _ => return,
        };
        egui::Frame::NONE
            .fill(CARD_SURFACE)
            .stroke(egui::Stroke::new(1.0_f32, AMBER))
            .corner_radius(10.0)
            .inner_margin(egui::Margin::symmetric(12, 8))
            .show(ui, |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.label(egui::RichText::new(msg).size(12.5).color(AMBER));
                    if let Some(url) = install_url {
                        let btn = egui::Button::new(
                            egui::RichText::new("Install update").color(egui::Color32::WHITE),
                        )
                        .fill(POKE_RED_BTN)
                        .corner_radius(8.0);
                        if ui.add(btn).clicked() {
                            updater::install_update(
                                url,
                                Arc::clone(&self.update_state),
                                Arc::clone(&self.shared),
                            );
                        }
                    }
                });
            });
        ui.add_space(16.0);
    }

    fn show_accessibility_banner(&self, ui: &mut egui::Ui) {
        egui::Frame::NONE
            .fill(CARD_SURFACE)
            .stroke(egui::Stroke::new(1.0_f32, AMBER))
            .corner_radius(10.0)
            .inner_margin(egui::Margin::symmetric(12, 8))
            .show(ui, |ui| {
                ui.horizontal_wrapped(|ui| {
                    ui.label(
                        egui::RichText::new("Accessibility permission required for input.")
                            .size(12.5)
                            .color(AMBER),
                    );
                    if ui.add(egui::Button::new("Grant access").corner_radius(8.0)).clicked() {
                        crate::input::request_accessibility_prompt();
                    }
                    if ui.add(egui::Button::new("Refresh").corner_radius(8.0)).clicked() {
                        let granted = crate::input::is_accessibility_trusted();
                        let mut st = self.shared.lock().unwrap();
                        st.reinit_injector = true;
                        st.wake_udp();
                        st.push_log(if granted {
                            "Accessibility granted".to_string()
                        } else {
                            "Accessibility not granted".to_string()
                        });
                    }
                    if ui.add(egui::Button::new("Reset entries").corner_radius(8.0)).clicked() {
                        let ok = crate::input::reset_old_accessibility_entries();
                        let mut st = self.shared.lock().unwrap();
                        st.reinit_injector = true;
                        st.wake_udp();
                        st.push_log(if ok {
                            "Reset Accessibility TCC entries".to_string()
                        } else {
                            "tccutil reset failed".to_string()
                        });
                    }
                });
            });
    }

    fn show_left_rail(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, left_w: f32, snap: &FrameSnapshot) {
        card_frame().show(ui, |ui| {
            ui.vertical_centered(|ui| {
                section_heading(ui, "Pairing");
                ui.add_space(12.0);

                let outer_side = (left_w - 48.0).clamp(164.0, 212.0);
                let (outer_rect, _) = ui.allocate_exact_size(egui::vec2(outer_side, outer_side), egui::Sense::hover());
                let qr_side = outer_side * 0.74;
                let qr_rect = egui::Rect::from_center_size(
                    outer_rect.center(),
                    egui::vec2(qr_side, qr_side),
                );
                qr_art::paint_outer_pokeball_frame(ui.painter(), qr_rect, snap.peer.is_some());
                if let Some(tex) = &self.qr_texture {
                    ui.put(
                        qr_rect,
                        egui::Image::new((tex.id(), egui::vec2(qr_side, qr_side))).corner_radius(8.0),
                    );
                    if ui
                        .interact(qr_rect, ui.id().with("qr_zoom_click"), egui::Sense::click())
                        .on_hover_text("Click to enlarge")
                        .clicked()
                    {
                        self.qr_zoom_open = true;
                    }
                }

                ui.add_space(12.0);
                render_pin_tiles(ui, &snap.pin);
                ui.add_space(8.0);
                ui.label(
                    egui::RichText::new(format!("{}:{}", snap.lan_ip, snap.port))
                        .monospace()
                        .size(12.0)
                        .color(TEXT_SECONDARY),
                );
                ui.add_space(12.0);

                ui.horizontal_wrapped(|ui| {
                    if ui.add(egui::Button::new("Refresh IP").corner_radius(8.0)).clicked() {
                        self.shared.lock().unwrap().refresh_lan_ip();
                    }
                    let copied_active = self
                        .copied_until
                        .is_some_and(|t| t > std::time::Instant::now());
                    let copy_label = if copied_active { "Copied" } else { "Copy URI" };
                    if ui.add(egui::Button::new(copy_label).corner_radius(8.0)).clicked() {
                        ctx.copy_text(snap.uri.clone());
                        self.copied_until = Some(
                            std::time::Instant::now() + Duration::from_secs(2),
                        );
                    }
                    let regen_btn = egui::Button::new(
                        egui::RichText::new("New PIN").color(egui::Color32::WHITE),
                    )
                    .fill(POKE_RED_BTN)
                    .corner_radius(8.0);
                    if ui.add(regen_btn).clicked() {
                        let mut st = self.shared.lock().unwrap();
                        st.pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
                        st.push_log("Regenerated pairing PIN".to_string());
                    }
                });
            });
        });

        ui.add_space(16.0);

        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                section_heading(ui, "Connection");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let (lbl, col) = match snap.conn_status {
                        ConnectionStatus::Connected => ("Connected", STATUS_GREEN),
                        ConnectionStatus::Stale => ("Idle", AMBER),
                        ConnectionStatus::Disconnected => ("Disconnected", POKE_RED),
                        ConnectionStatus::Waiting => ("Standby", TEXT_MUTED),
                    };
                    status_dot_label(ui, lbl, col);
                });
            });
            ui.add_space(8.0);

            let display_name = snap
                .device_name
                .as_deref()
                .or(snap.peer.as_deref())
                .unwrap_or("No device");
            ui.label(
                egui::RichText::new(display_name)
                    .size(15.0)
                    .strong()
                    .color(if snap.peer.is_some() { TEXT_PRIMARY } else { TEXT_MUTED }),
            );
            ui.add_space(10.0);

            let endpoint = match (&snap.peer, snap.peer_port) {
                (Some(ip), Some(pt)) => format!("{ip}:{pt}"),
                (Some(ip), None) => format!("{ip}:{}", snap.port),
                _ => "—".to_string(),
            };
            let up_str = if snap.peer.is_some() {
                format!("{:02}:{:02}", snap.uptime_secs / 60, snap.uptime_secs % 60)
            } else {
                "00:00".to_string()
            };
            let kb = snap.bytes_rx as f64 / 1024.0;
            let traffic = if kb >= 1024.0 {
                format!("{} ({:.1} MB)", snap.pkt_count, kb / 1024.0)
            } else {
                format!("{} ({kb:.0} KB)", snap.pkt_count)
            };

            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                .corner_radius(8.0)
                .inner_margin(12.0)
                .show(ui, |ui| {
                    ui.set_width(ui.available_width());
                    render_kv_row(ui, "Endpoint", &endpoint);
                    render_kv_row(ui, "Transport", "Wi-Fi UDP");
                    render_kv_row(ui, "Uptime", &up_str);
                    render_kv_row(ui, "Packets", &traffic);
                });

            ui.add_space(12.0);
            if ui
                .add_enabled(
                    snap.peer.is_some(),
                    egui::Button::new("Disconnect")
                        .min_size(egui::vec2(ui.available_width(), 32.0))
                        .corner_radius(8.0),
                )
                .clicked()
            {
                crate::network::send_disconnect_notice(&self.shared);
                let mut st = self.shared.lock().unwrap();
                st.disconnect_session("Session disconnected");
            }
        });

        ui.add_space(16.0);
        self.show_updates_card(ui);
    }

    fn show_updates_card(&self, ui: &mut egui::Ui) {
        let state_snapshot = self.update_state.lock().unwrap().clone();
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                section_heading(ui, "Updates");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(
                        egui::RichText::new(format!("{} ({})", env!("CARGO_PKG_VERSION"), updater::current_short_sha()))
                            .monospace()
                            .size(11.5)
                            .color(TEXT_MUTED),
                    );
                });
            });
            ui.add_space(8.0);

            match &state_snapshot {
                updater::UpdateState::Idle => {
                    ui.label(
                        egui::RichText::new("Check GitHub Releases for newer builds.")
                            .size(12.0)
                            .color(TEXT_SECONDARY),
                    );
                }
                updater::UpdateState::Checking => {
                    status_dot_label(ui, "Checking for updates...", AMBER);
                }
                updater::UpdateState::UpToDate(msg) => {
                    status_dot_label(ui, msg, STATUS_GREEN);
                }
                updater::UpdateState::Available { label, .. } => {
                    status_dot_label(ui, &format!("Available: {label}"), AMBER);
                }
                updater::UpdateState::Installing => {
                    status_dot_label(ui, "Downloading & installing...", AMBER);
                }
                updater::UpdateState::Done(msg) => {
                    status_dot_label(ui, msg, STATUS_GREEN);
                }
                updater::UpdateState::Error(msg) => {
                    ui.label(
                        egui::RichText::new(msg)
                            .size(12.0)
                            .color(POKE_RED),
                    );
                }
            }

            ui.add_space(10.0);
            ui.horizontal_wrapped(|ui| {
                let busy = matches!(
                    state_snapshot,
                    updater::UpdateState::Checking | updater::UpdateState::Installing
                );
                if ui
                    .add_enabled(
                        !busy,
                        egui::Button::new("Check updates").corner_radius(8.0),
                    )
                    .clicked()
                {
                    updater::check_for_updates(
                        Arc::clone(&self.update_state),
                        Arc::clone(&self.shared),
                    );
                }
                if let updater::UpdateState::Available { url, .. } = state_snapshot {
                    let install_btn = egui::Button::new(
                        egui::RichText::new("Install update").color(egui::Color32::WHITE),
                    )
                    .fill(POKE_RED_BTN)
                    .corner_radius(8.0);
                    if ui.add(install_btn).clicked() {
                        updater::install_update(
                            url,
                            Arc::clone(&self.update_state),
                            Arc::clone(&self.shared),
                        );
                    }
                }
            });
        });
    }

    fn show_right_stage(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, snap: &FrameSnapshot) {
        // 1. Session controls
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                section_heading(ui, "Session");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let (tag, col) = if snap.inj_enabled {
                        ("Enabled", STATUS_GREEN)
                    } else {
                        ("Paused", POKE_RED)
                    };
                    status_dot_label(ui, tag, col);
                });
            });
            ui.add_space(10.0);

            ui.horizontal_wrapped(|ui| {
                let mut inj = snap.inj_enabled;
                if ui.checkbox(&mut inj, "Enable input").changed() {
                    let mut st = self.shared.lock().unwrap();
                    st.injection_enabled = inj;
                    save_host_config(&st);
                }
                ui.add_space(12.0);
                egui::ComboBox::from_id_salt("keymap_profile")
                    .selected_text(snap.keymap.label())
                    .show_ui(ui, |ui| {
                        for &p in KeymapProfile::ALL {
                            if ui.selectable_label(snap.keymap == p, p.label()).clicked() {
                                let mut st = self.shared.lock().unwrap();
                                st.keymap_profile = p;
                                save_host_config(&st);
                                st.push_log(format!("Keymap: {}", p.label()));
                            }
                        }
                    });
                if ui.add(egui::Button::new("Test key").corner_radius(8.0)).clicked() {
                    let s = Arc::clone(&self.shared);
                    std::thread::spawn(move || {
                        std::thread::sleep(Duration::from_secs(2));
                        let mut st = s.lock().unwrap();
                        st.test_key_requested = true;
                        st.wake_udp();
                    });
                    self.shared.lock().unwrap().push_log(
                        "Test key in 2s (focus game window)".to_string(),
                    );
                }
            });

            if cfg!(target_os = "windows") {
                ui.add_space(8.0);
                ui.horizontal_wrapped(|ui| {
                    let mut autostart = snap.launch_at_login;
                    if ui.checkbox(&mut autostart, "Launch at Windows startup").changed() {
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
                });
            }

            if !snap.trusted_devices.is_empty() {
                ui.add_space(8.0);
                ui.horizontal_wrapped(|ui| {
                    ui.label(egui::RichText::new("Trusted devices").size(12.0).color(TEXT_MUTED));
                    for dev in &snap.trusted_devices {
                        keycap(ui, dev);
                        if ui.small_button("Revoke").clicked() {
                            crate::network::send_disconnect_notice(&self.shared);
                            let mut st = self.shared.lock().unwrap();
                            st.trusted_devices.retain(|d| d != dev);
                            st.saved_peer_ip.clear();
                            st.saved_device_name.clear();
                            st.disconnect_session("Revoked paired device");
                            save_host_config(&st);
                        }
                    }
                });
            }

            if cfg!(target_os = "macos") {
                ui.add_space(8.0);
                ui.horizontal_wrapped(|ui| {
                    let granted = crate::input::is_accessibility_trusted();
                    status_dot_label(
                        ui,
                        if granted { "Accessibility ready" } else { "Accessibility off" },
                        if granted { STATUS_GREEN } else { POKE_RED },
                    );
                    if ui.add(egui::Button::new("Refresh").corner_radius(8.0)).clicked() {
                        let ok = crate::input::is_accessibility_trusted();
                        let mut st = self.shared.lock().unwrap();
                        st.reinit_injector = true;
                        st.wake_udp();
                        st.push_log(if ok {
                            "Accessibility granted".to_string()
                        } else {
                            "Accessibility not granted".to_string()
                        });
                    }
                    if ui.add(egui::Button::new("Reset entries").corner_radius(8.0)).clicked() {
                        let ok = crate::input::reset_old_accessibility_entries();
                        let mut st = self.shared.lock().unwrap();
                        st.reinit_injector = true;
                        st.wake_udp();
                        st.push_log(if ok {
                            "Reset Accessibility entries".to_string()
                        } else {
                            "Reset entries failed".to_string()
                        });
                    }
                });
            }
        });

        ui.add_space(16.0);

        // 2. Dedicated key bindings & rejected packets section
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                section_heading(ui, "Key bindings");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(
                        egui::RichText::new(snap.keymap.label())
                            .size(12.0)
                            .color(TEXT_MUTED),
                    );
                });
            });
            ui.add_space(10.0);

            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                .corner_radius(8.0)
                .inner_margin(12.0)
                .show(ui, |ui| {
                    ui.set_width(ui.available_width());
                    ui.horizontal_wrapped(|ui| {
                        for token in snap.keymap.hint().split_whitespace() {
                            if token == "+" {
                                continue;
                            }
                            keycap(ui, token);
                        }
                    });
                });

            if snap.decrypt_errs > 0 {
                ui.add_space(10.0);
                egui::Frame::NONE
                    .fill(egui::Color32::from_rgb(36, 18, 21))
                    .stroke(egui::Stroke::new(1.0_f32, POKE_RED))
                    .corner_radius(8.0)
                    .inner_margin(egui::Margin::symmetric(12, 8))
                    .show(ui, |ui| {
                        ui.set_width(ui.available_width());
                        ui.horizontal_wrapped(|ui| {
                            ui.label(
                                egui::RichText::new(format!(
                                    "{} rejected packets — re-scan QR if host restarted",
                                    snap.decrypt_errs
                                ))
                                .size(12.0)
                                .color(POKE_RED),
                            );
                            if ui.add(egui::Button::new("Dismiss").corner_radius(6.0)).clicked() {
                                let mut st = self.shared.lock().unwrap();
                                st.decrypt_errors = 0;
                                st.unpaired_warned = false;
                            }
                        });
                    });
            }
        });

        ui.add_space(16.0);

        // 3. Live input telemetry
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                section_heading(ui, "Live input");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    ui.label(
                        egui::RichText::new(format!("0x{:08X}", snap.last_buttons))
                            .monospace()
                            .size(11.5)
                            .color(TEXT_MUTED),
                    );
                });
            });
            ui.add_space(10.0);
            draw_visual_controller(ui, snap.last_buttons, snap.last_gamepad);
            ui.add_space(8.0);
            render_button_pills(ui, snap.last_buttons);
            ui.add_space(8.0);
            ui.horizontal_wrapped(|ui| {
                let ls = format!(
                    "L {:.0}%, {:.0}%",
                    snap.last_gamepad.left_stick_x as f32 / 327.67,
                    snap.last_gamepad.left_stick_y as f32 / 327.67
                );
                let touch = if snap.mouse_active {
                    format!("Touch {:+},{:+}", snap.mouse_dx, snap.mouse_dy)
                } else {
                    "Touch idle".to_string()
                };
                keycap(ui, &ls);
                keycap(ui, &touch);
            });
        });

        ui.add_space(16.0);

        // 4. Dedicated logs section
        card_frame().show(ui, |ui| {
            let filtered: Vec<&String> = snap
                .logs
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
            ui.horizontal(|ui| {
                section_heading(ui, "Activity log");
                ui.label(
                    egui::RichText::new(format!("({})", filtered.len()))
                        .monospace()
                        .size(12.0)
                        .color(TEXT_MUTED),
                );
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.add(egui::Button::new("Clear").corner_radius(6.0)).clicked() {
                        self.shared.lock().unwrap().logs.clear();
                    }
                    let copied_logs = self
                        .logs_copied_until
                        .is_some_and(|t| t > std::time::Instant::now());
                    if ui
                        .add(egui::Button::new(if copied_logs { "Copied" } else { "Copy" }).corner_radius(6.0))
                        .clicked()
                    {
                        ctx.copy_text(snap.logs.join("\n"));
                        self.logs_copied_until = Some(
                            std::time::Instant::now() + Duration::from_secs(2),
                        );
                    }
                    let flt_lbl = if self.log_errors_only { "Errors" } else { "All" };
                    if ui.selectable_label(self.log_errors_only, flt_lbl).clicked() {
                        self.log_errors_only = !self.log_errors_only;
                    }
                });
            });
            ui.add_space(10.0);
            egui::Frame::NONE
                .fill(CARD_INSET)
                .stroke(egui::Stroke::new(1.0_f32, CARD_BORDER))
                .corner_radius(8.0)
                .inner_margin(12.0)
                .show(ui, |ui| {
                    ui.set_width(ui.available_width());
                    egui::ScrollArea::vertical()
                        .min_scrolled_height(112.0)
                        .max_height(152.0)
                        .show(ui, |ui| {
                            if filtered.is_empty() {
                                ui.label(
                                    egui::RichText::new("Empty")
                                        .monospace()
                                        .size(11.5)
                                        .color(TEXT_MUTED),
                                );
                            } else {
                                for line in filtered {
                                    let col = log_line_color(line);
                                    ui.label(
                                        egui::RichText::new(line)
                                            .monospace()
                                            .size(11.5)
                                            .color(col),
                                    );
                                }
                            }
                        });
                });
        });
    }
}

fn main() -> eframe::Result<()> {
    updater::cleanup_old_exe();
    let shared = Arc::new(Mutex::new(SharedHostState::new(47890)));
    {
        let cfg = HostConfig::load();
        let mut st = shared.lock().unwrap();
        st.injection_enabled = cfg.injection_enabled;
        st.launch_at_login = cfg.launch_at_login;
        st.trusted_devices = cfg.trusted_devices;
        st.saved_peer_ip = cfg.last_peer_ip.clone();
        st.saved_device_name = cfg.last_device_name.clone();
        if let Some(key) = crate::config::decode_hex_32(&cfg.session_key_hex) {
            st.session_key = Some(key);
            if !cfg.last_peer_ip.is_empty() && !cfg.last_device_name.is_empty() {
                st.peer_names.insert(cfg.last_peer_ip, cfg.last_device_name);
            }
        }
        if let Some(&prof) = KeymapProfile::ALL.iter().find(|p| p.label() == cfg.keymap_label) {
            st.keymap_profile = prof;
        }
    }
    start_servers(Arc::clone(&shared));

    let mut viewport = egui::ViewportBuilder::default()
        .with_inner_size([920.0, 620.0])
        .with_min_inner_size([380.0, 480.0])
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
