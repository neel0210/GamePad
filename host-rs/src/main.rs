#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod config;
mod crypto;
mod input;
mod keymap;
mod license;
mod network;
mod protocol;
mod qr_art;
mod sessions;
mod theme;
mod updater;
mod vigem;
mod win_sys;
mod wired;

use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use eframe::egui;

use crate::config::{decode_hex, encode_hex, load_trusted_devices, HostConfig, TrustedDeviceRecord};
use crate::keymap::{display_key_for_bit, key_name_from_egui, KeymapProfile, BUTTON_LABELS};
use crate::network::{lock_shared, start_servers, ConnectionStatus, DeviceSnapshot, SharedHostState};
use crate::theme::*;
use crate::win_sys::{FirewallStatus, TrayAction, TrayController};

struct FrameSnapshot {
    uri: String,
    pin: String,
    lan_ip: String,
    port: u16,
    peer: Option<String>,
    device_name: Option<String>,
    peer_version: Option<String>,
    peer_port: Option<u16>,
    conn_status: ConnectionStatus,
    inj_enabled: bool,
    keymap: KeymapProfile,
    custom_keys: HashMap<u32, String>,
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
    keep_awake: bool,
    mute_key_sound: bool,
    clipboard_sync: bool,
    trusted_devices: Vec<TrustedDeviceRecord>,
    devices: Vec<DeviceSnapshot>,
    vigem_enabled: bool,
    vigem_status: String,
    last_error: Option<String>,
    latest_clipboard: Option<String>,
    clipboard_seq: u64,
    logs: Vec<String>,
    usb_status_message: String,
    usb_ready: bool,
    tether_adapter: Option<String>,
    peer_pro: bool,
    accent_pro: bool,
    local_pro: bool,
}

fn save_host_config(st: &mut SharedHostState) {
    st.save_to_config();
}

fn button_display_name(bit: u32) -> &'static str {
    BUTTON_LABELS
        .iter()
        .find(|&&(b, _)| b == bit)
        .map(|&(_, label)| label)
        .unwrap_or("Button")
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum SettingsTab {
    General,
    Permissions,
    Connection,
    Devices,
    UpdatesLogs,
}

impl SettingsTab {
    fn label(self) -> &'static str {
        match self {
            SettingsTab::General => "General",
            SettingsTab::Permissions => "Permissions",
            SettingsTab::Connection => "Connection",
            SettingsTab::Devices => "Devices",
            SettingsTab::UpdatesLogs => "Updates & Logs",
        }
    }
}

struct GamePadHostApp {
    shared: Arc<Mutex<SharedHostState>>,
    qr_texture: Option<egui::TextureHandle>,
    rendered_qr_uri: String,
    copied_until: Option<Instant>,
    logs_copied_until: Option<Instant>,
    force_pair_hero: bool,
    show_settings: bool,
    settings_tab: SettingsTab,
    always_on_top: bool,
    log_errors_only: bool,
    titlebar_applied: bool,
    last_clipboard_seq: u64,
    mac_perms: crate::input::MacPermissionReport,
    last_mac_perm_check: Instant,
    selected_btn: Option<u32>,
    firewall_status: FirewallStatus,
    fg_elevated: bool,
    last_elev_check: Instant,
    last_pkt_count: u64,
    last_pps_sample: Instant,
    packets_per_sec: u64,
    tray: Option<TrayController>,
    allow_quit: bool,
    dismissed_peer_ver: Option<String>,
    update_state: Arc<Mutex<updater::UpdateState>>,
    fixing_firewall: bool,
    firewall_result: Arc<Mutex<Option<Result<FirewallStatus, String>>>>,
    checking_perms: bool,
    perms_result: Arc<Mutex<Option<crate::input::MacPermissionReport>>>,
    qr_copied_until: Option<Instant>,
    license_state: Arc<Mutex<license::LicenseState>>,
    license_input: String,
    activating_license: bool,
    license_result: Arc<Mutex<Option<license::LicenseState>>>,
}

impl GamePadHostApp {
    fn new(shared: Arc<Mutex<SharedHostState>>) -> Self {
        let update_state = Arc::new(Mutex::new(updater::UpdateState::Idle));
        updater::check_for_updates(Arc::clone(&update_state), Arc::clone(&shared));
        let initial_lic = license::load_and_verify();
        let license_state = Arc::new(Mutex::new(initial_lic));
        {
            let lic_bg = Arc::clone(&license_state);
            let shared_bg = Arc::clone(&shared);
            std::thread::spawn(move || loop {
                std::thread::sleep(Duration::from_secs(60));
                let has_key = lic_bg
                    .lock()
                    .ok()
                    .is_some_and(|g| g.is_activated || g.payload.is_some());
                if has_key {
                    let next = license::load_and_verify();
                    if let Ok(mut g) = lic_bg.lock() {
                        *g = next;
                    }
                    lock_shared(&shared_bg).notify_ui();
                }
            });
        }
        let tray = TrayController::new();
        if let Some(t) = tray.as_ref() {
            let inj = lock_shared(&shared).injection_enabled;
            t.set_paused_label(!inj);
        }
        // §4c step 4: one-time first-run Windows Firewall rule (private
        // networks) so USB tethering/Wi-Fi inbound is not silently blocked.
        let firewall_result: Arc<Mutex<Option<Result<FirewallStatus, String>>>> =
            Arc::new(Mutex::new(None));
        let fixing_firewall = if win_sys::firewall_first_run_pending() {
            let slot = Arc::clone(&firewall_result);
            let port = lock_shared(&shared).port;
            std::thread::spawn(move || {
                let out = match win_sys::ensure_firewall_first_run(port) {
                    Some(Ok(())) | None => Ok(win_sys::check_firewall()),
                    Some(Err(e)) => Err(e),
                };
                if let Ok(mut guard) = slot.lock() {
                    *guard = Some(out);
                }
            });
            true
        } else {
            false
        };
        Self {
            shared: Arc::clone(&shared),
            qr_texture: None,
            rendered_qr_uri: String::new(),
            copied_until: None,
            logs_copied_until: None,
            force_pair_hero: false,
            show_settings: false,
            settings_tab: SettingsTab::General,
            always_on_top: false,
            log_errors_only: false,
            titlebar_applied: false,
            last_clipboard_seq: 0,
            mac_perms: if cfg!(target_os = "macos") {
                crate::input::check_mac_permissions(true)
            } else {
                crate::input::MacPermissionReport::default()
            },
            last_mac_perm_check: Instant::now(),
            selected_btn: None,
            firewall_status: win_sys::check_firewall(),
            fg_elevated: win_sys::is_foreground_elevated(),
            last_elev_check: Instant::now(),
            last_pkt_count: 0,
            last_pps_sample: Instant::now(),
            packets_per_sec: 0,
            tray,
            allow_quit: false,
            dismissed_peer_ver: None,
            update_state,
            fixing_firewall,
            firewall_result,
            checking_perms: false,
            perms_result: Arc::new(Mutex::new(None)),
            qr_copied_until: None,
            license_state,
            license_input: String::new(),
            activating_license: false,
            license_result: Arc::new(Mutex::new(None)),
        }
    }

    fn ensure_qr_texture(&mut self, ctx: &egui::Context, uri: &str) {
        if self.rendered_qr_uri == uri && self.qr_texture.is_some() {
            return;
        }
        if let Some(img) = qr_art::build_logo_qr_image(uri) {
            self.qr_texture = Some(ctx.load_texture("pairing_qr", img, egui::TextureOptions::LINEAR));
            self.rendered_qr_uri = uri.to_string();
        }
    }

    fn handle_tray_actions(&mut self, ctx: &egui::Context) {
        let Some(tray) = self.tray.as_ref() else {
            return;
        };
        for action in tray.poll_actions() {
            match action {
                TrayAction::Open => {
                    ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                    ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
                }
                TrayAction::TogglePause => {
                    let mut st = lock_shared(&self.shared);
                    st.injection_enabled = !st.injection_enabled;
                    tray.set_paused_label(!st.injection_enabled);
                    save_host_config(&mut st);
                }
                TrayAction::Quit => {
                    self.allow_quit = true;
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                }
            }
        }
        if cfg!(target_os = "windows")
            && !self.allow_quit
            && ctx.input(|i| i.viewport().close_requested())
        {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(false));
        }
    }

    fn handle_key_remap(&mut self, ctx: &egui::Context) {
        let Some(bit) = self.selected_btn else {
            return;
        };
        if ctx.input(|i| i.key_pressed(egui::Key::Escape)) {
            self.selected_btn = None;
            return;
        }
        let pressed = ctx.input(|i| {
            i.events.iter().find_map(|ev| match ev {
                egui::Event::Key {
                    key,
                    pressed: true,
                    repeat: false,
                    ..
                } => key_name_from_egui(*key),
                _ => None,
            })
        });
        if let Some(key_name) = pressed {
            let mut st = lock_shared(&self.shared);
            st.custom_keys.insert(bit, key_name.to_string());
            st.custom_keys_dirty = true;
            save_host_config(&mut st);
            st.push_log(format!(
                "Remapped {} → {key_name}",
                button_display_name(bit)
            ));
            self.selected_btn = None;
        }
    }
}

impl eframe::App for GamePadHostApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        if !self.titlebar_applied {
            self.titlebar_applied = apply_win_dark_titlebar();
        }
        if let Ok(mut res) = self.firewall_result.try_lock() {
            if let Some(outcome) = res.take() {
                self.fixing_firewall = false;
                match outcome {
                    Ok(status) => {
                        self.firewall_status = status;
                        lock_shared(&self.shared).push_log("Added Windows Firewall rule".to_string());
                    }
                    Err(err) => {
                        lock_shared(&self.shared).push_log(format!("Firewall fix failed: {err}"));
                    }
                }
            }
        }
        if let Ok(mut res) = self.perms_result.try_lock() {
            if let Some(next) = res.take() {
                self.checking_perms = false;
                let mut st = lock_shared(&self.shared);
                st.reinit_injector = true;
                st.wake_udp();
                st.push_log(format!("Hard check: {} ({})", next.summary(), next.detail));
                self.mac_perms = next;
                self.last_mac_perm_check = Instant::now();
            }
        }
        if let Ok(mut res) = self.license_result.try_lock() {
            if let Some(next) = res.take() {
                self.activating_license = false;
                if next.is_activated {
                    self.license_input.clear();
                }
                if let Ok(mut g) = self.license_state.lock() {
                    *g = next;
                }
            }
        }
        self.handle_tray_actions(ctx);
        self.handle_key_remap(ctx);

        let mut snap = {
            let st = lock_shared(&self.shared);
            let recently_active = st
                .last_seen
                .is_some_and(|t| t.elapsed() < Duration::from_secs(3))
                || st.last_buttons != 0;
            let uptime_secs = st
                .paired_at
                .filter(|_| !st.sessions.is_empty())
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
                peer_version: st.peer_version.clone(),
                peer_port: st.connected_port,
                conn_status: st.connection_status(),
                inj_enabled: st.injection_enabled,
                keymap: st.keymap_profile,
                custom_keys: st.custom_keys.clone(),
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
                keep_awake: st.keep_awake,
                mute_key_sound: st.mute_key_sound,
                clipboard_sync: st.clipboard_sync,
                trusted_devices: st.trusted_devices.clone(),
                devices: st.device_snapshots(),
                vigem_enabled: st.vigem_enabled,
                vigem_status: st
                    .virtual_pads
                    .as_ref()
                    .and_then(|pads| pads.lock().ok().map(|g| g.status().to_string()))
                    .unwrap_or_else(|| "Virtual controllers off".to_string()),
                last_error: st.last_error.clone(),
                latest_clipboard: st.latest_clipboard.clone(),
                clipboard_seq: st.clipboard_seq,
                logs: st.logs.clone(),
                usb_status_message: st.usb_status_message.clone(),
                usb_ready: st.usb_status.is_ready(),
                tether_adapter: st.tether_adapter.clone(),
                peer_pro: st.any_peer_pro() || crate::license::is_runtime_licensed(),
                accent_pro: st.any_peer_accent_themes()
                    || crate::license::runtime_has_accent_themes(),
                local_pro: crate::license::is_runtime_licensed(),
            }
        };
        if set_peer_pro_active(snap.accent_pro) {
            apply_theme_visuals(ctx);
            let _ = apply_win_dark_titlebar();
        }

        let pps_elapsed = self.last_pps_sample.elapsed().as_secs_f64();
        if pps_elapsed >= 1.0 {
            let delta = snap.pkt_count.saturating_sub(self.last_pkt_count);
            self.packets_per_sec = ((delta as f64) / pps_elapsed).round() as u64;
            self.last_pkt_count = snap.pkt_count;
            self.last_pps_sample = Instant::now();
        }

        if cfg!(target_os = "windows") && self.last_elev_check.elapsed() >= Duration::from_secs(1) {
            self.fg_elevated = win_sys::is_foreground_elevated();
            if let Some(title) = win_sys::foreground_window_title() {
                if let Some(detected) = KeymapProfile::from_app_name(&title) {
                    let mut st = lock_shared(&self.shared);
                    if st.auto_switch_keymap && st.keymap_profile != detected {
                        st.switch_keymap(detected);
                        st.push_log(format!("Auto-switched keymap → {}", detected.label()));
                    }
                }
            }
            self.last_elev_check = Instant::now();
        }

        if snap.clipboard_seq != self.last_clipboard_seq {
            self.last_clipboard_seq = snap.clipboard_seq;
            if let Some(ref txt) = snap.latest_clipboard {
                ctx.copy_text(txt.clone());
            }
        }

        if cfg!(target_os = "macos") {
            let poll_interval = if self.mac_perms.all_passed() {
                Duration::from_secs(5)
            } else {
                Duration::from_millis(1200)
            };
            if self.last_mac_perm_check.elapsed() >= poll_interval {
                self.last_mac_perm_check = Instant::now();
                let next = crate::input::check_mac_permissions(!self.mac_perms.all_passed());
                if !self.mac_perms.all_passed() && next.all_passed() {
                    let mut st = lock_shared(&self.shared);
                    st.reinit_injector = true;
                    st.wake_udp();
                    st.push_log(format!("Permissions verified: {}", next.summary()));
                }
                self.mac_perms = next;
            }
            if !self.mac_perms.all_passed() {
                ctx.request_repaint_after(Duration::from_millis(900));
            }
        }

        if snap.recently_active {
            ctx.request_repaint_after(Duration::from_millis(200));
        } else if snap.conn_status != ConnectionStatus::Waiting {
            ctx.request_repaint_after(Duration::from_millis(1200));
        }

        self.ensure_qr_texture(ctx, &snap.uri);

        let pal = active_palette();
        let mut toggled_inj = false;
        egui::TopBottomPanel::top("top_header")
            .frame(
                egui::Frame::NONE
                    .fill(pal.bg_deep)
                    .inner_margin(egui::Margin::symmetric(16, 10)),
            )
            .show(ctx, |ui| {
                render_header(
                    ui,
                    &mut snap.inj_enabled,
                    &mut self.show_settings,
                    snap.device_name.as_deref(),
                    snap.peer.as_deref(),
                    snap.conn_status,
                    snap.peer_pro,
                    &mut toggled_inj,
                );
            });
        if toggled_inj {
            if let Some(tray) = self.tray.as_ref() {
                tray.set_paused_label(!snap.inj_enabled);
            }
            let mut st = lock_shared(&self.shared);
            st.injection_enabled = snap.inj_enabled;
            save_host_config(&mut st);
        }

        egui::CentralPanel::default()
            .frame(
                egui::Frame::central_panel(&ctx.style())
                    .fill(pal.bg_deep)
                    .inner_margin(egui::Margin::symmetric(16, 10)),
            )
            .show(ctx, |ui| {
                egui::ScrollArea::vertical()
                    .auto_shrink([false, false])
                    .show(ui, |ui| {
                    let outer_w = ui.available_width();
                    let content_w = outer_w.min(920.0);
                    let side_pad = ((outer_w - content_w) * 0.5).max(0.0);
                    ui.horizontal(|ui| {
                        ui.spacing_mut().item_spacing.x = 0.0;
                        if side_pad > 0.0 {
                            ui.add_space(side_pad);
                        }
                        ui.allocate_ui_with_layout(
                            egui::vec2(content_w, 0.0),
                            egui::Layout::top_down(egui::Align::Min),
                            |ui| {
                                ui.set_width(content_w);
                                if let Some(ref err) = snap.last_error {
                                    card_frame().show(ui, |ui| {
                                        ui.set_width(ui.available_width());
                                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                            if ui.add(outlined_button("Dismiss")).clicked() {
                                                lock_shared(&self.shared).last_error = None;
                                            }
                                            ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                                                status_dot_label(ui, err, pal.accent);
                                            });
                                        });
                                    });
                                    ui.add_space(10.0);
                                }
                                self.show_update_banner(ui);
                                if let Some(ref peer_ver) = snap.peer_version {
                                    self.show_peer_version_banner(ui, peer_ver);
                                }
                                if cfg!(target_os = "windows") && self.firewall_status == FirewallStatus::Blocked {
                                    self.show_firewall_banner(ui, snap.port);
                                }
                                if cfg!(target_os = "windows") && self.fg_elevated {
                                    self.show_elevated_banner(ui);
                                }
                                if cfg!(target_os = "macos") && !self.mac_perms.all_passed() {
                                    self.show_accessibility_banner(ui);
                                }

                                let avail_w = ui.available_width();
                                let gutter = 12.0;

                                self.show_hero_card(ui, &snap);

                                ui.add_space(12.0);
                                self.show_multiplayer_card(ui, &snap);
                                ui.add_space(12.0);

                                if avail_w >= 760.0 {
                                    let col_w = ((avail_w - gutter * 2.0) / 3.0).floor();
                                    ui.horizontal_top(|ui| {
                                        ui.spacing_mut().item_spacing.x = 0.0;
                                        ui.allocate_ui_with_layout(
                                            egui::vec2(col_w, 0.0),
                                            egui::Layout::top_down(egui::Align::Min),
                                            |ui| {
                                                ui.set_width(col_w);
                                                self.show_phone_card(ui, &snap, 162.0);
                                            },
                                        );
                                        ui.add_space(gutter);
                                        ui.allocate_ui_with_layout(
                                            egui::vec2(col_w, 0.0),
                                            egui::Layout::top_down(egui::Align::Min),
                                            |ui| {
                                                ui.set_width(col_w);
                                                self.show_this_pc_card(ui, &snap, 162.0);
                                            },
                                        );
                                        ui.add_space(gutter);
                                        ui.allocate_ui_with_layout(
                                            egui::vec2(col_w, 0.0),
                                            egui::Layout::top_down(egui::Align::Min),
                                            |ui| {
                                                ui.set_width(col_w);
                                                self.show_controls_card(ui, &snap, 162.0);
                                            },
                                        );
                                    });
                                } else if avail_w >= 500.0 {
                                    self.show_phone_card(ui, &snap, 0.0);
                                    ui.add_space(12.0);
                                    let half_w = ((avail_w - gutter) / 2.0).floor();
                                    ui.horizontal_top(|ui| {
                                        ui.spacing_mut().item_spacing.x = 0.0;
                                        ui.allocate_ui_with_layout(
                                            egui::vec2(half_w, 0.0),
                                            egui::Layout::top_down(egui::Align::Min),
                                            |ui| {
                                                ui.set_width(half_w);
                                                self.show_this_pc_card(ui, &snap, 150.0);
                                            },
                                        );
                                        ui.add_space(gutter);
                                        ui.allocate_ui_with_layout(
                                            egui::vec2(half_w, 0.0),
                                            egui::Layout::top_down(egui::Align::Min),
                                            |ui| {
                                                ui.set_width(half_w);
                                                self.show_controls_card(ui, &snap, 150.0);
                                            },
                                        );
                                    });
                                } else {
                                    self.show_phone_card(ui, &snap, 0.0);
                                    ui.add_space(10.0);
                                    self.show_this_pc_card(ui, &snap, 0.0);
                                    ui.add_space(10.0);
                                    self.show_controls_card(ui, &snap, 0.0);
                                }
                            },
                        );
                    });
                });
            });

        if self.show_settings {
            self.show_settings_window(ctx, &snap);
        }
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        win_sys::set_keep_awake(false);
        win_sys::set_mute_key_sound(false);
        crate::network::send_disconnect_notice(&self.shared);
        let st = lock_shared(&self.shared);
        if let Some(ref inj_arc) = st.injector {
            if let Ok(mut inj) = inj_arc.lock() {
                inj.release_all();
            }
        }
    }
}

impl GamePadHostApp {
    fn show_update_banner(&self, ui: &mut egui::Ui) {
        let st = self.update_state.lock().unwrap_or_else(|e| e.into_inner()).clone();
        let (msg, install_urls) = match st {
            updater::UpdateState::Available { label, url, sig_url } => {
                (format!("Update available: {label}"), Some((url, sig_url)))
            }
            updater::UpdateState::Installing => ("Downloading & verifying update...".to_string(), None),
            _ => return,
        };
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                if let Some((url, sig_url)) = install_urls {
                    let btn = egui::Button::new(
                        egui::RichText::new("Install update").size(12.0).color(egui::Color32::WHITE),
                    )
                    .fill(ACCENT_RED)
                    .corner_radius(8.0);
                    if ui.add(btn).clicked() {
                        updater::install_update(
                            url,
                            sig_url,
                            Arc::clone(&self.update_state),
                            Arc::clone(&self.shared),
                        );
                    }
                }
                ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                    status_dot_label(ui, &msg, AMBER);
                });
            });
        });
        ui.add_space(10.0);
    }

    fn show_peer_version_banner(&mut self, ui: &mut egui::Ui, peer_ver: &str) {
        if self.dismissed_peer_ver.as_deref() == Some(peer_ver) {
            return;
        }
        let host_ver = updater::current_app_version();
        let Some(ord) = updater::compare_versions(host_ver, peer_ver) else {
            return;
        };
        if ord == std::cmp::Ordering::Equal {
            return;
        }
        let host_is_older = ord == std::cmp::Ordering::Less;
        let msg = if host_is_older {
            format!("Host v{host_ver} is older than Remote v{peer_ver} — update GamePad Host")
        } else {
            format!("Remote v{peer_ver} is older than Host v{host_ver} — update phone/tablet app")
        };
        card_frame().show(ui, |ui| {
            ui.horizontal_wrapped(|ui| {
                status_dot_label(ui, &msg, AMBER);
                if host_is_older
                    && ui
                        .add(
                            egui::Button::new(egui::RichText::new("Check update").color(egui::Color32::WHITE))
                                .fill(ACCENT_RED)
                                .corner_radius(8.0),
                        )
                        .clicked()
                {
                    updater::check_for_updates(Arc::clone(&self.update_state), Arc::clone(&self.shared));
                }
                if ui.add(outlined_button("Dismiss")).clicked() {
                    self.dismissed_peer_ver = Some(peer_ver.to_string());
                }
            });
        });
        ui.add_space(12.0);
    }

    fn show_firewall_banner(&mut self, ui: &mut egui::Ui, port: u16) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                let fix_label = if self.fixing_firewall { "Fixing..." } else { "Fix" };
                let fix_btn = egui::Button::new(egui::RichText::new(fix_label).size(12.0).color(egui::Color32::WHITE))
                    .fill(ACCENT_RED)
                    .corner_radius(8.0)
                    .min_size(egui::vec2(52.0, 26.0));
                if ui.add_enabled(!self.fixing_firewall, fix_btn).clicked() {
                    self.fixing_firewall = true;
                    let slot = Arc::clone(&self.firewall_result);
                    let ctx_clone = ui.ctx().clone();
                    std::thread::spawn(move || {
                        let out = win_sys::fix_firewall(port).map(|()| win_sys::check_firewall());
                        if let Ok(mut guard) = slot.lock() {
                            *guard = Some(out);
                        }
                        ctx_clone.request_repaint();
                    });
                }
                ui.with_layout(egui::Layout::left_to_right(egui::Align::Center), |ui| {
                    status_dot_label(
                        ui,
                        &format!("Windows Firewall may block port {port} — allow GamePad Host on Private networks (incl. USB tethering)"),
                        ACCENT_RED,
                    );
                });
            });
        });
        ui.add_space(10.0);
    }

    fn show_elevated_banner(&self, ui: &mut egui::Ui) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            status_dot_label(
                ui,
                "Foreground app runs as Administrator — input may not reach it",
                AMBER,
            );
        });
        ui.add_space(12.0);
    }

    fn show_accessibility_banner(&mut self, ui: &mut egui::Ui) {
        let perms = self.mac_perms.clone();
        card_frame().show(ui, |ui| {
            ui.horizontal_wrapped(|ui| {
                status_dot_label(ui, &perms.summary(), ACCENT_RED);
                ui.add_space(8.0);
                let fix_label = if !perms.accessibility || !perms.post_event {
                    "Grant Access"
                } else if !perms.listen_event {
                    "Grant Input Mon"
                } else {
                    "Run Check"
                };
                if ui
                    .add(
                        egui::Button::new(egui::RichText::new(fix_label).color(egui::Color32::WHITE))
                            .fill(ACCENT_RED)
                            .corner_radius(8.0),
                    )
                    .clicked()
                {
                    if !perms.accessibility || !perms.post_event {
                        crate::input::request_accessibility_prompt();
                    } else if !perms.listen_event {
                        crate::input::request_input_monitoring_prompt();
                    } else {
                        self.mac_perms = crate::input::check_mac_permissions(true);
                        self.last_mac_perm_check = Instant::now();
                    }
                }
                let check_lbl = if self.checking_perms { "Checking..." } else { "Check" };
                if ui.add_enabled(!self.checking_perms, outlined_button(check_lbl)).clicked() {
                    self.checking_perms = true;
                    let slot = Arc::clone(&self.perms_result);
                    let ctx_clone = ui.ctx().clone();
                    std::thread::spawn(move || {
                        let next = crate::input::check_mac_permissions(true);
                        if let Ok(mut guard) = slot.lock() {
                            *guard = Some(next);
                        }
                        ctx_clone.request_repaint();
                    });
                }
                if ui.add(outlined_button("Settings")).clicked() {
                    self.settings_tab = SettingsTab::Permissions;
                    self.show_settings = true;
                }
            });
        });
        ui.add_space(12.0);
    }

    fn show_hero_card(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot) {
        if snap.peer.is_none() || self.force_pair_hero {
            self.show_qr_hero(ui, snap);
        } else {
            self.show_controller_hero(ui, snap);
        }
    }

    fn show_qr_hero(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot) {
        card_frame().inner_margin(16.0).show(ui, |ui| {
            ui.set_width(ui.available_width());
            let stacked = ui.available_width() < 500.0;
            let qr_box = |ui: &mut egui::Ui, tex: &egui::TextureHandle, sz: f32| {
                egui::Frame::NONE
                    .fill(egui::Color32::WHITE)
                    .corner_radius(10.0)
                    .inner_margin(6.0)
                    .show(ui, |ui| {
                        ui.image((tex.id(), egui::vec2(sz, sz)));
                    });
            };
            if stacked {
                ui.vertical_centered(|ui| {
                    ui.spacing_mut().item_spacing.y = 8.0;
                    if let Some(tex) = &self.qr_texture {
                        qr_box(ui, tex, 136.0);
                    }
                    ui.label(
                        egui::RichText::new("Pair your phone")
                            .size(17.5)
                            .strong()
                            .color(TEXT_PRIMARY),
                    );
                    ui.add(
                        egui::Label::new(
                            egui::RichText::new("Scan in GamePad on iPhone, iPad, or Android, or enter PIN:")
                                .size(12.0)
                                .color(TEXT_SECONDARY),
                        )
                        .wrap(),
                    );
                    render_pin_tiles(ui, &snap.pin);
                    ui.label(
                        egui::RichText::new(format!("{}:{} · Same Wi-Fi", snap.lan_ip, snap.port))
                            .monospace()
                            .size(11.5)
                            .color(TEXT_SECONDARY),
                    );
                    ui.horizontal_wrapped(|ui| {
                        if ui.add(outlined_button("New PIN")).clicked() {
                            lock_shared(&self.shared).rotate_pairing_secrets(
                                true,
                                Some("Opened pairing & rotated PIN/QR"),
                            );
                        }
                        if !self.rendered_qr_uri.is_empty() {
                            let copied = self.qr_copied_until.is_some_and(|t| t > Instant::now());
                            let copy_lbl = if copied { "Copied URI" } else { "Copy Pairing URI" };
                            if ui.add(outlined_button(copy_lbl)).clicked() {
                                ui.ctx().copy_text(self.rendered_qr_uri.clone());
                                self.qr_copied_until = Some(Instant::now() + Duration::from_secs(2));
                            }
                        }
                        if snap.peer.is_some() && ui.add(outlined_button("Show controller")).clicked() {
                            self.force_pair_hero = false;
                            lock_shared(&self.shared).pairing_open = false;
                        }
                    });
                });
            } else {
                ui.horizontal(|ui| {
                    ui.spacing_mut().item_spacing.x = 20.0;
                    if let Some(tex) = &self.qr_texture {
                        qr_box(ui, tex, 148.0);
                    }
                    ui.vertical(|ui| {
                        ui.set_width(ui.available_width());
                        ui.spacing_mut().item_spacing.y = 8.0;
                        ui.label(
                            egui::RichText::new("Pair your phone")
                                .size(17.5)
                                .strong()
                                .color(TEXT_PRIMARY),
                        );
                        ui.add(
                            egui::Label::new(
                                egui::RichText::new(
                                    "Open GamePad on iPhone, iPad, or Android and scan this code, or enter the PIN:",
                                )
                                .size(12.0)
                                .color(TEXT_SECONDARY),
                            )
                            .wrap(),
                        );
                        render_pin_tiles(ui, &snap.pin);
                        ui.label(
                            egui::RichText::new(format!(
                                "{}:{} · Same Wi-Fi required",
                                snap.lan_ip, snap.port
                            ))
                            .monospace()
                            .size(11.5)
                            .color(TEXT_SECONDARY),
                        );
                        ui.horizontal_wrapped(|ui| {
                            ui.spacing_mut().item_spacing.x = 8.0;
                            if ui.add(outlined_button("New PIN")).clicked() {
                                lock_shared(&self.shared).rotate_pairing_secrets(
                                    true,
                                    Some("Opened pairing & rotated PIN/QR"),
                                );
                            }
                            if !self.rendered_qr_uri.is_empty() {
                                let copied = self.qr_copied_until.is_some_and(|t| t > Instant::now());
                                let copy_lbl = if copied { "Copied URI" } else { "Copy Pairing URI" };
                                if ui.add(outlined_button(copy_lbl)).clicked() {
                                    ui.ctx().copy_text(self.rendered_qr_uri.clone());
                                    self.qr_copied_until = Some(Instant::now() + Duration::from_secs(2));
                                }
                            }
                            if snap.peer.is_some() && ui.add(outlined_button("Show controller")).clicked() {
                                self.force_pair_hero = false;
                                lock_shared(&self.shared).pairing_open = false;
                            }
                        });
                    });
                });
            }
        });
    }

    fn show_controller_hero(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            ui.vertical_centered(|ui| {
                ui.add_space(4.0);
                if let Some(clicked_bit) = draw_visual_controller(
                    ui,
                    snap.last_buttons,
                    snap.last_gamepad,
                    self.selected_btn,
                    snap.keymap,
                    &snap.custom_keys,
                ) {
                    self.selected_btn = if self.selected_btn == Some(clicked_bit) {
                        None
                    } else {
                        Some(clicked_bit)
                    };
                }
                ui.add_space(6.0);
                hairline_separator(ui);
                ui.add_space(6.0);

                let up_str = format!("{:02}:{:02}", snap.uptime_secs / 60, snap.uptime_secs % 60);
                let live_lbl = if snap.mouse_active {
                    format!(
                        "{}/s · Touch {:+},{:+} · {up_str}",
                        self.packets_per_sec, snap.mouse_dx, snap.mouse_dy
                    )
                } else {
                    format!("{}/s · {up_str}", self.packets_per_sec)
                };
                let hint = if let Some(bit) = self.selected_btn {
                    let b_name = button_display_name(bit);
                    let cur = display_key_for_bit(bit, snap.keymap, &snap.custom_keys);
                    (format!("Press key for {b_name} ({cur}) · Esc"), true)
                } else {
                    ("Click any button to remap".to_string(), false)
                };
                if ui.available_width() < 420.0 {
                    ui.vertical(|ui| {
                        ui.label(egui::RichText::new(live_lbl).monospace().size(11.5).color(TEXT_SECONDARY));
                        ui.label(
                            egui::RichText::new(&hint.0)
                                .size(11.5)
                                .color(if hint.1 { ACCENT_RED } else { TEXT_SECONDARY }),
                        );
                    });
                } else {
                    ui.horizontal(|ui| {
                        ui.label(egui::RichText::new(live_lbl).monospace().size(11.5).color(TEXT_SECONDARY));
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            let rt = egui::RichText::new(&hint.0)
                                .size(11.5)
                                .color(if hint.1 { ACCENT_RED } else { TEXT_SECONDARY });
                            ui.label(if hint.1 { rt.strong() } else { rt });
                        });
                    });
                }
            });
        });
    }

    /// Phase 4 pairing screen: connected devices with player slot,
    /// transport, RTT estimate, per-player keymap and kick.
    fn show_multiplayer_card(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            let max_allowed = crate::sessions::max_players_for(snap.peer_pro);
            ui.horizontal(|ui| {
                section_heading(
                    ui,
                    &format!("Players ({}/{})", snap.devices.len(), max_allowed),
                );
                if !snap.peer_pro {
                    let pal = active_palette();
                    egui::Frame::NONE
                        .fill(pal.shell)
                        .stroke(egui::Stroke::new(1.0_f32, pal.shell_accent))
                        .corner_radius(5.0)
                        .inner_margin(egui::Margin::symmetric(6, 1))
                        .show(ui, |ui| {
                            ui.label(
                                egui::RichText::new("P1–P4 PRO")
                                    .size(10.0)
                                    .strong()
                                    .color(pal.shell_accent),
                            );
                        });
                }
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let full = snap.devices.len() >= usize::from(max_allowed);
                    let can_add = snap.peer_pro && !full;
                    let label = if snap.peer_pro { "Add player" } else { "Add player · Pro" };
                    if ui
                        .add_enabled(can_add, outlined_button(label))
                        .on_hover_text(if !snap.peer_pro {
                            "Activate GamePad Pro on your phone to unlock P1–P4 multiplayer"
                        } else if full {
                            "Host full — disconnect a player first"
                        } else {
                            "Open pairing for the next phone (P1–P4)"
                        })
                        .clicked()
                    {
                        lock_shared(&self.shared).rotate_pairing_secrets(
                            true,
                            Some("Opened pairing for next player"),
                        );
                        self.force_pair_hero = true;
                    }
                });
            });
            ui.add_space(8.0);
            if !snap.peer_pro {
                ui.label(
                    egui::RichText::new(if snap.devices.is_empty() {
                        "Free mode supports P1 (1 controller). Activate GamePad Pro on your phone to unlock P1–P4 multiplayer."
                    } else {
                        "Single-player active (P1). Activate GamePad Pro on your phone to connect P2–P4."
                    })
                    .size(12.5)
                    .color(TEXT_SECONDARY),
                );
            } else if snap.devices.is_empty() {
                ui.label(
                    egui::RichText::new(
                        "No phones connected. Pair up to 4 phones (P1–P4) — each gets its own player slot.",
                    )
                    .size(12.5)
                    .color(TEXT_SECONDARY),
                );
            }
            for dev in &snap.devices {
                ui.horizontal_wrapped(|ui| {
                    let rtt = dev
                        .rtt_estimate_ms
                        .map(|ms| format!("\u{2248}{ms:.0} ms"))
                        .unwrap_or_else(|| "RTT \u{2014}".to_string());
                    let pad = if dev.virtual_pad_active { " · Xbox pad" } else { "" };
                    let idle = if dev.last_seen_secs_ago > 5.0 {
                        format!(" · idle {:.0}s", dev.last_seen_secs_ago)
                    } else {
                        String::new()
                    };
                    ui.label(
                        egui::RichText::new(format!(
                            "P{} {} · {} · {} · {}{}{}",
                            dev.slot,
                            dev.device_name,
                            dev.peer_ip,
                            dev.transport.label(),
                            rtt,
                            pad,
                            idle
                        ))
                        .size(12.5)
                        .color(TEXT_PRIMARY),
                    );
                    if ui
                        .add(outlined_button(dev.keymap_label))
                        .on_hover_text("Keymap for this player (click to change)")
                        .clicked()
                    {
                        lock_shared(&self.shared).cycle_device_keymap(&dev.device_id);
                    }
                    if ui.add(outlined_button("Kick")).clicked() {
                        crate::network::send_disconnect_notice_to(&self.shared, &dev.device_id);
                        lock_shared(&self.shared)
                            .disconnect_device(&dev.device_id, "Kicked from host");
                    }
                });
                ui.add_space(4.0);
            }
            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(8.0);
            ui.horizontal_wrapped(|ui| {
                ui.label(
                    egui::RichText::new("Virtual Xbox controllers (ViGEm)")
                        .size(12.5)
                        .color(TEXT_PRIMARY),
                );
                let lbl = if snap.vigem_enabled { "On" } else { "Off" };
                if ui.add(outlined_button(lbl).min_size(egui::vec2(52.0, 28.0))).clicked() {
                    let next = !snap.vigem_enabled;
                    let mut st = lock_shared(&self.shared);
                    st.vigem_enabled = next;
                    if let Some(pads) = st.virtual_pads.clone() {
                        if let Ok(mut pads) = pads.lock() {
                            pads.set_enabled(next);
                            let status = pads.status().to_string();
                            st.push_log(status);
                        }
                    }
                    save_host_config(&mut st);
                }
            });
            ui.label(
                egui::RichText::new(if cfg!(target_os = "windows") {
                    snap.vigem_status.clone()
                } else {
                    // Honest platform limit: no user-space virtual
                    // gamepad exists on macOS; players use keymaps.
                    "macOS has no virtual gamepad API — each player uses their own keymap above. Virtual Xbox pads are Windows + ViGEmBus only.".to_string()
                })
                .size(11.5)
                .color(TEXT_SECONDARY),
            );
        });
    }

    fn show_phone_card(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot, min_h: f32) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            if min_h > 0.0 {
                ui.set_min_height(min_h);
            }
            ui.horizontal(|ui| {
                section_heading(ui, "Phone");
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if let Some(peer) = &snap.peer {
                        ui.label(
                            egui::RichText::new(peer)
                                .monospace()
                                .size(11.0)
                                .color(TEXT_SECONDARY),
                        );
                    }
                });
            });
            ui.add_space(8.0);
            render_pin_tiles(ui, &snap.pin);
            ui.add_space(8.0);
            ui.horizontal_wrapped(|ui| {
                ui.spacing_mut().item_spacing = egui::vec2(6.0, 6.0);
                if ui.add(outlined_button("New PIN")).clicked() {
                    lock_shared(&self.shared).rotate_pairing_secrets(
                        true,
                        Some("Opened pairing & rotated PIN/QR"),
                    );
                    if snap.peer.is_some() {
                        self.force_pair_hero = true;
                    }
                }
                if snap.peer.is_some() {
                    let qr_lbl = if self.force_pair_hero { "Hide QR" } else { "Show QR" };
                    if ui.add(outlined_button(qr_lbl)).clicked() {
                        self.force_pair_hero = !self.force_pair_hero;
                        let mut st = lock_shared(&self.shared);
                        if self.force_pair_hero {
                            st.rotate_pairing_secrets(true, Some("Opened pairing QR"));
                        } else {
                            st.pairing_open = false;
                        }
                    }
                }
                if ui.add(outlined_button("USB")).clicked() {
                    let shared_bg = Arc::clone(&self.shared);
                    let port = snap.port;
                    std::thread::spawn(move || {
                        let report = crate::network::probe_adb_usb_bridge(port);
                        lock_shared(&shared_bg).apply_usb_report(report);
                    });
                }
                let disc_btn = outlined_button("Disconnect");
                if ui.add_enabled(snap.peer.is_some(), disc_btn).clicked() {
                    crate::network::send_disconnect_notice(&self.shared);
                    lock_shared(&self.shared).disconnect_session("Session disconnected");
                    self.force_pair_hero = false;
                }
            });
            ui.add_space(8.0);
            let usb_col = if snap.usb_ready { STATUS_GREEN } else { AMBER };
            status_dot_label(ui, &snap.usb_status_message, usb_col);
        });
    }

    fn show_this_pc_card(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot, min_h: f32) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            if min_h > 0.0 {
                ui.set_min_height(min_h);
            }
            section_heading(ui, "This PC");
            ui.add_space(8.0);

            // Row 1: Firewall
            ui.horizontal(|ui| {
                let (fw_short, fw_tip) = match self.firewall_status {
                    FirewallStatus::Allowed => ("Firewall: Allowed", "Allowed on private network"),
                    FirewallStatus::Blocked => ("Firewall: Blocked", "Blocked on UDP port"),
                    FirewallStatus::Unknown => ("Firewall: Unknown", "Check private network rule"),
                };
                ui.label(egui::RichText::new(fw_short).size(12.0).color(TEXT_PRIMARY))
                    .on_hover_text(fw_tip);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if self.firewall_status == FirewallStatus::Blocked {
                        let fix_lbl = if self.fixing_firewall { "Fixing..." } else { "Fix" };
                        let fix_btn = egui::Button::new(egui::RichText::new(fix_lbl).size(12.0).color(egui::Color32::WHITE))
                            .fill(ACCENT_RED)
                            .corner_radius(8.0)
                            .min_size(egui::vec2(52.0, 26.0));
                        if ui.add_enabled(!self.fixing_firewall, fix_btn).clicked() {
                            self.fixing_firewall = true;
                            let slot = Arc::clone(&self.firewall_result);
                            let port = snap.port;
                            let ctx_clone = ui.ctx().clone();
                            std::thread::spawn(move || {
                                let out = win_sys::fix_firewall(port).map(|()| win_sys::check_firewall());
                                if let Ok(mut guard) = slot.lock() {
                                    *guard = Some(out);
                                }
                                ctx_clone.request_repaint();
                            });
                        }
                    } else if ui.add(outlined_button("Check")).clicked() {
                        self.firewall_status = win_sys::check_firewall();
                        lock_shared(&self.shared).push_log(format!(
                            "Firewall status: {}",
                            self.firewall_status.label()
                        ));
                    }
                });
            });

            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);

            // Row 2: Input status + Hard Check / Test key
            ui.horizontal(|ui| {
                let input_text = if !snap.inj_enabled {
                    "Input: Paused".to_string()
                } else if cfg!(target_os = "macos") && !self.mac_perms.all_passed() {
                    format!("Input: {}", self.mac_perms.summary())
                } else if cfg!(target_os = "windows") && self.fg_elevated {
                    "Input: Admin window".to_string()
                } else if cfg!(target_os = "macos") {
                    format!("Input: {}", self.mac_perms.summary())
                } else {
                    "Input: Ready".to_string()
                };
                ui.label(egui::RichText::new(input_text).size(12.0).color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui.add(outlined_button("Test key")).clicked() {
                        let s = Arc::clone(&self.shared);
                        std::thread::spawn(move || {
                            std::thread::sleep(Duration::from_secs(2));
                            let mut st = lock_shared(&s);
                            st.test_key_requested = true;
                            st.wake_udp();
                        });
                        lock_shared(&self.shared)
                            .push_log("Test key in 2s (focus game window)".to_string());
                    }
                    if cfg!(target_os = "macos") {
                        let hc_lbl = if self.checking_perms { "Checking..." } else { "Hard Check" };
                        if ui.add_enabled(!self.checking_perms, outlined_button(hc_lbl)).clicked() {
                            self.checking_perms = true;
                            let slot = Arc::clone(&self.perms_result);
                            let ctx_clone = ui.ctx().clone();
                            std::thread::spawn(move || {
                                let next = crate::input::check_mac_permissions(true);
                                if let Ok(mut guard) = slot.lock() {
                                    *guard = Some(next);
                                }
                                ctx_clone.request_repaint();
                            });
                        }
                    }
                });
            });

            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);

            // Row 3: Keep PC awake
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("Keep PC awake").size(12.0).color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let lbl = if snap.keep_awake { "On" } else { "Off" };
                    if ui.add(outlined_button(lbl).min_size(egui::vec2(46.0, 26.0))).clicked() {
                        let next = !snap.keep_awake;
                        win_sys::set_keep_awake(next);
                        let mut st = lock_shared(&self.shared);
                        st.keep_awake = next;
                        save_host_config(&mut st);
                    }
                });
            });
        });
    }

    fn show_controls_card(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot, min_h: f32) {
        card_frame().show(ui, |ui| {
            ui.set_width(ui.available_width());
            if min_h > 0.0 {
                ui.set_min_height(min_h);
            }
            section_heading(ui, "Controls");
            ui.add_space(8.0);

            // Row 1: Keymap dropdown
            let combo_w = (ui.available_width() - 62.0).clamp(96.0, 148.0);
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("Keymap").size(12.0).color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    egui::ComboBox::from_id_salt("keymap_profile")
                        .width(combo_w)
                        .selected_text(snap.keymap.label())
                        .show_ui(ui, |ui| {
                            for &p in KeymapProfile::ALL {
                                if ui.selectable_label(snap.keymap == p, p.label()).clicked() {
                                    let mut st = lock_shared(&self.shared);
                                    st.switch_keymap(p);
                                    save_host_config(&mut st);
                                    st.push_log(format!("Keymap: {}", p.label()));
                                }
                            }
                        });
                });
            });

            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);

            // Row 2: Start with Windows
            ui.horizontal(|ui| {
                let (label, tip) = if cfg!(target_os = "windows") {
                    ("Auto-start", "Start with Windows")
                } else {
                    ("Launch at login", "Start at macOS login")
                };
                ui.label(egui::RichText::new(label).size(12.0).color(TEXT_PRIMARY))
                    .on_hover_text(tip);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let lbl = if snap.launch_at_login { "On" } else { "Off" };
                    if ui.add(outlined_button(lbl).min_size(egui::vec2(46.0, 26.0))).clicked() {
                        let next = !snap.launch_at_login;
                        match HostConfig::set_windows_autostart(next) {
                            Ok(()) => {
                                let mut st = lock_shared(&self.shared);
                                st.launch_at_login = next;
                                save_host_config(&mut st);
                            }
                            Err(err) => {
                                lock_shared(&self.shared)
                                    .push_log(format!("Startup toggle error: {err}"));
                            }
                        }
                    }
                });
            });

            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);

            // Row 3: All buttons Reset defaults
            ui.horizontal(|ui| {
                let label = if snap.custom_keys.is_empty() {
                    "Buttons".to_string()
                } else {
                    format!("Buttons ({})", snap.custom_keys.len())
                };
                ui.label(egui::RichText::new(label).size(12.0).color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if ui
                        .add(outlined_button("Reset").min_size(egui::vec2(64.0, 26.0)))
                        .on_hover_text("Reset button keymap overrides")
                        .clicked()
                    {
                        self.selected_btn = None;
                        let mut st = lock_shared(&self.shared);
                        st.custom_keys.clear();
                        st.custom_keys_dirty = true;
                        save_host_config(&mut st);
                        st.push_log("Reset button keymap overrides".to_string());
                    }
                });
            });
        });
    }

    fn show_settings_window(&mut self, ctx: &egui::Context, snap: &FrameSnapshot) {
        let mut open = self.show_settings;
        let mut close_clicked = false;
        let update_snap = self.update_state.lock().unwrap_or_else(|e| e.into_inner()).clone();
        let has_update = matches!(update_snap, updater::UpdateState::Available { .. });

        let screen = ctx.screen_rect().size();
        let win_w = (screen.x - 24.0).clamp(340.0, 620.0);
        let win_h = (screen.y - 24.0).clamp(280.0, 480.0);
        let pal = active_palette();
        let tabs: &[SettingsTab] = if cfg!(target_os = "macos") {
            &[
                SettingsTab::General,
                SettingsTab::Permissions,
                SettingsTab::Connection,
                SettingsTab::Devices,
                SettingsTab::UpdatesLogs,
            ]
        } else {
            &[
                SettingsTab::General,
                SettingsTab::Connection,
                SettingsTab::Devices,
                SettingsTab::UpdatesLogs,
            ]
        };

        egui::Window::new("Settings")
            .open(&mut open)
            .title_bar(false)
            .collapsible(false)
            .resizable(true)
            .constrain(true)
            .default_size([win_w, win_h])
            .max_size([win_w, win_h])
            .min_width(340.0_f32.min(win_w))
            .min_height(280.0_f32.min(win_h))
            .frame(
                egui::Frame::window(&ctx.style())
                    .fill(pal.bg_deep)
                    .stroke(egui::Stroke::new(1.0_f32, pal.card_border))
                    .corner_radius(14.0)
                    .inner_margin(0.0),
            )
            .show(ctx, |ui| {
                // Header bar
                egui::Frame::NONE
                    .fill(pal.card_surface)
                    .inner_margin(egui::Margin::symmetric(16, 10))
                    .show(ui, |ui| {
                        ui.horizontal(|ui| {
                            ui.label(
                                egui::RichText::new("Settings")
                                    .size(15.0)
                                    .strong()
                                    .color(pal.text_primary),
                            );
                            ui.label(
                                egui::RichText::new(format!(
                                    "v{} ({})",
                                    updater::current_app_version(),
                                    updater::current_short_sha()
                                ))
                                .monospace()
                                .size(11.0)
                                .color(pal.text_secondary),
                            );
                            ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                                if ui.add(outlined_button("Done")).clicked() {
                                    close_clicked = true;
                                }
                            });
                        });
                    });
                hairline_separator(ui);

                let compact_nav = win_w < 500.0;
                if compact_nav {
                    egui::Frame::NONE
                        .fill(pal.card_surface)
                        .inner_margin(egui::Margin::symmetric(12, 8))
                        .show(ui, |ui| {
                            ui.set_width(ui.available_width());
                            ui.horizontal_wrapped(|ui| {
                                ui.spacing_mut().item_spacing = egui::vec2(6.0, 6.0);
                                for &tab in tabs {
                                    let active = self.settings_tab == tab;
                                    let fill = if active { pal.shell } else { pal.card_inset };
                                    let txt_col = if active { egui::Color32::WHITE } else { pal.text_primary };
                                    let btn = egui::Button::new(
                                        egui::RichText::new(tab.label()).size(11.5).strong().color(txt_col),
                                    )
                                    .fill(fill)
                                    .stroke(egui::Stroke::NONE)
                                    .corner_radius(7.0)
                                    .min_size(egui::vec2(0.0, 26.0));
                                    if ui.add(btn).clicked() {
                                        self.settings_tab = tab;
                                    }
                                }
                            });
                        });
                    hairline_separator(ui);

                    egui::Frame::NONE
                        .fill(pal.bg_deep)
                        .inner_margin(egui::Margin::same(14))
                        .show(ui, |ui| {
                            ui.set_width(ui.available_width());
                            egui::ScrollArea::vertical()
                                .max_height((win_h - 110.0).max(160.0))
                                .show(ui, |ui| {
                                    match self.settings_tab {
                                        SettingsTab::General => self.show_settings_general_tab(ui, ctx, snap),
                                        SettingsTab::Permissions => self.show_settings_permissions_tab(ui),
                                        SettingsTab::Connection => self.show_settings_connection_tab(ui, ctx, snap),
                                        SettingsTab::Devices => self.show_settings_devices_tab(ui, snap),
                                        SettingsTab::UpdatesLogs => {
                                            self.show_settings_updates_logs_tab(ui, ctx, snap, &update_snap);
                                        }
                                    }
                                });
                        });
                } else {
                    let body_h = (win_h - 54.0).max(200.0);
                    ui.horizontal_top(|ui| {
                        ui.spacing_mut().item_spacing.x = 0.0;

                        // Sidebar rail
                        egui::Frame::NONE
                            .fill(pal.card_surface)
                            .inner_margin(egui::Margin::symmetric(8, 10))
                            .show(ui, |ui| {
                                ui.set_width(152.0);
                                ui.set_min_height((body_h - 20.0).max(180.0));
                                ui.vertical(|ui| {
                                    ui.spacing_mut().item_spacing.y = 4.0;
                                    for &tab in tabs {
                                        let active = self.settings_tab == tab;
                                        let fill = if active { pal.shell } else { egui::Color32::TRANSPARENT };
                                        let txt_col = if active { egui::Color32::WHITE } else { pal.text_primary };
                                        let btn = egui::Button::new(
                                            egui::RichText::new(tab.label()).size(12.0).strong().color(txt_col),
                                        )
                                        .fill(fill)
                                        .stroke(egui::Stroke::NONE)
                                        .corner_radius(8.0)
                                        .min_size(egui::vec2(130.0, 30.0));

                                        let resp = ui.add(btn);
                                        if resp.clicked() {
                                            self.settings_tab = tab;
                                        }
                                        let show_dot = (tab == SettingsTab::UpdatesLogs && has_update)
                                            || (tab == SettingsTab::Devices && snap.decrypt_errs > 0)
                                            || (tab == SettingsTab::Permissions && !self.mac_perms.all_passed());
                                        if show_dot {
                                            ui.painter().circle_filled(
                                                egui::pos2(resp.rect.max.x - 12.0, resp.rect.center().y),
                                                3.5,
                                                pal.accent,
                                            );
                                        }
                                    }
                                });
                            });

                        // Detail content
                        egui::Frame::NONE
                            .fill(pal.bg_deep)
                            .inner_margin(egui::Margin::same(14))
                            .show(ui, |ui| {
                                ui.set_width(ui.available_width());
                                egui::ScrollArea::vertical()
                                    .max_height((body_h - 28.0).max(180.0))
                                    .show(ui, |ui| {
                                        match self.settings_tab {
                                            SettingsTab::General => self.show_settings_general_tab(ui, ctx, snap),
                                            SettingsTab::Permissions => self.show_settings_permissions_tab(ui),
                                            SettingsTab::Connection => self.show_settings_connection_tab(ui, ctx, snap),
                                            SettingsTab::Devices => self.show_settings_devices_tab(ui, snap),
                                            SettingsTab::UpdatesLogs => {
                                                self.show_settings_updates_logs_tab(ui, ctx, snap, &update_snap);
                                            }
                                        }
                                    });
                            });
                    });
                }
            });
        self.show_settings = open && !close_clicked;
    }

    fn show_settings_general_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, snap: &FrameSnapshot) {
        section_heading(ui, "Behavior & Security");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            if ui.checkbox(&mut self.always_on_top, "Keep host window always on top").changed() {
                let lvl = if self.always_on_top {
                    egui::WindowLevel::AlwaysOnTop
                } else {
                    egui::WindowLevel::Normal
                };
                ctx.send_viewport_cmd(egui::ViewportCommand::WindowLevel(lvl));
            }
            ui.label(
                egui::RichText::new("Pin GamePad Host above emulators and full-screen windows.")
                    .size(11.5)
                    .color(TEXT_SECONDARY),
            );
            ui.add_space(8.0);
            hairline_separator(ui);
            ui.add_space(8.0);

            let mut mute_snd = snap.mute_key_sound;
            if ui.checkbox(&mut mute_snd, "Mute key press sound").changed() {
                win_sys::set_mute_key_sound(mute_snd);
                let mut st = lock_shared(&self.shared);
                st.mute_key_sound = mute_snd;
                save_host_config(&mut st);
            }
            ui.label(
                egui::RichText::new("Silence OS system beep while playing (keeps game audio).")
                    .size(11.5)
                    .color(TEXT_SECONDARY),
            );
            ui.add_space(8.0);
            hairline_separator(ui);
            ui.add_space(8.0);

            let mut clip = snap.clipboard_sync;
            if ui.checkbox(&mut clip, "Allow phone clipboard sync (4 KB max)").changed() {
                let mut st = lock_shared(&self.shared);
                st.clipboard_sync = clip;
                save_host_config(&mut st);
            }
            ui.label(
                egui::RichText::new("Opt-in clipboard text transfer from authenticated devices only.")
                    .size(11.5)
                    .color(TEXT_SECONDARY),
            );
        });

        ui.add_space(14.0);
        section_heading(
            ui,
            if snap.accent_pro {
                "Theme & Accent Editions"
            } else {
                "Theme"
            },
        );
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            let current = active_theme();
            ui.horizontal_wrapped(|ui| {
                for &t in HostThemeId::ALL {
                    if t.is_accent() && !snap.accent_pro {
                        continue;
                    }
                    let p = palette_for(t);
                    let selected = current == t;
                    let btn = egui::Button::new(
                        egui::RichText::new(t.label())
                            .size(12.0)
                            .strong()
                            .color(if selected {
                                egui::Color32::WHITE
                            } else {
                                p.text_primary
                            }),
                    )
                    .fill(if selected { p.shell_accent } else { p.card_inset })
                    .stroke(egui::Stroke::new(
                        if selected { 1.5_f32 } else { 1.0_f32 },
                        if selected { p.amber } else { p.card_border },
                    ))
                    .corner_radius(10.0)
                    .min_size(egui::vec2(88.0, 30.0));
                    if ui.add(btn).clicked() {
                        set_active_theme(t);
                        apply_theme_visuals(ctx);
                        let _ = apply_win_dark_titlebar();
                        let mut st = lock_shared(&self.shared);
                        save_host_config(&mut st);
                    }
                }
            });
        });

        ui.add_space(14.0);
        section_heading(ui, "GamePad Pro");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            let lic_snap = self
                .license_state
                .lock()
                .map(|g| g.clone())
                .unwrap_or_default();
            if snap.local_pro {
                let title = match lic_snap.payload.as_ref() {
                    Some(p) if p.is_lifetime() => "Lifetime Pro Active",
                    _ => "Pro Active",
                };
                render_kv_row(ui, "Status", title);
                if let Some(ref p) = lic_snap.payload {
                    ui.add_space(4.0);
                    render_kv_row(ui, "License ID", &p.license_id_hex());
                }
                if let Some(ref plan) = lic_snap.plan {
                    ui.add_space(4.0);
                    render_kv_row(ui, "Plan", plan);
                }
                if let (Some(used), Some(max)) = (lic_snap.copies_used, lic_snap.max_copies) {
                    ui.add_space(4.0);
                    render_kv_row(ui, "Devices", &format!("{used}/{max}"));
                }
                ui.add_space(8.0);
                if ui.add(outlined_button("Deactivate")).clicked() {
                    self.activating_license = true;
                    let slot = Arc::clone(&self.license_result);
                    let ctx_clone = ctx.clone();
                    std::thread::spawn(move || {
                        let next = license::deactivate_key();
                        if let Ok(mut g) = slot.lock() {
                            *g = Some(next);
                        }
                        ctx_clone.request_repaint();
                    });
                }
            } else {
                if snap.peer_pro {
                    render_kv_row(ui, "Status", "Pro active via connected device");
                    ui.add_space(8.0);
                } else {
                    let features = [
                        ("P1–P4 Local Multiplayer", "Connect up to 4 phones or tablets to one host"),
                        ("10 Custom Accent Themes", "Animated skins & artwork across phone and host"),
                        ("One Key, Every Device", "Unlocks iOS, iPadOS, Android, Windows & macOS"),
                        ("Seamless Updates", "Update without losing license or saved pairings"),
                    ];
                    for (i, (title, sub)) in features.iter().enumerate() {
                        if i > 0 {
                            ui.add_space(6.0);
                        }
                        ui.label(
                            egui::RichText::new(format!("• {title}"))
                                .size(12.5)
                                .strong()
                                .color(active_palette().text_primary),
                        );
                        ui.label(
                            egui::RichText::new(format!("  {sub}"))
                                .size(11.5)
                                .color(TEXT_SECONDARY),
                        );
                    }
                    ui.add_space(8.0);
                }
                let te = egui::TextEdit::singleline(&mut self.license_input)
                    .hint_text("GPP1-XXXX-XXXX-…")
                    .font(egui::TextStyle::Monospace)
                    .desired_width(f32::INFINITY);
                ui.add(te);
                if let Some(ref err) = lic_snap.error {
                    ui.add_space(4.0);
                    ui.label(egui::RichText::new(err).size(11.5).color(ACCENT_RED));
                }
                ui.add_space(6.0);
                ui.horizontal(|ui| {
                    if ui
                        .add_enabled(!self.activating_license, outlined_button("Paste"))
                        .clicked()
                    {
                        if let Ok(mut cb) = arboard::Clipboard::new() {
                            if let Ok(txt) = cb.get_text() {
                                self.license_input = txt.trim().to_string();
                            }
                        }
                    }
                    let trimmed = self.license_input.trim().to_string();
                    let btn_lbl = if self.activating_license {
                        "Verifying..."
                    } else {
                        "Activate License"
                    };
                    let pal = active_palette();
                    let act_btn = egui::Button::new(
                        egui::RichText::new(btn_lbl).size(12.0).strong().color(fg_for_bg(pal.shell_accent)),
                    )
                    .fill(pal.shell_accent)
                    .corner_radius(8.0);
                    if ui
                        .add_enabled(!self.activating_license && !trimmed.is_empty(), act_btn)
                        .clicked()
                    {
                        self.activating_license = true;
                        let slot = Arc::clone(&self.license_result);
                        let ctx_clone = ctx.clone();
                        std::thread::spawn(move || {
                            let next = license::activate_key(&trimmed);
                            if let Ok(mut g) = slot.lock() {
                                *g = Some(next);
                            }
                            ctx_clone.request_repaint();
                        });
                    }
                });
            }
        });

        ui.add_space(14.0);
        section_heading(ui, "Protocol Summary");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            render_kv_row(ui, "Encryption", "SPAKE2-P256 + ChaCha20-Poly1305");
            ui.add_space(4.0);
            render_kv_row(ui, "Port", &format!("UDP {}", snap.port));
            ui.add_space(4.0);
            render_kv_row(ui, "Mode", "Input-only (no video or audio capture)");
        });
    }

    fn show_settings_permissions_tab(&mut self, ui: &mut egui::Ui) {
        let p = self.mac_perms.clone();
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                let col = if p.all_passed() { STATUS_GREEN } else { ACCENT_RED };
                status_dot_label(ui, &p.summary(), col);
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    let rc_lbl = if self.checking_perms { "Checking..." } else { "Run Check" };
                    if ui.add_enabled(!self.checking_perms, outlined_button(rc_lbl)).clicked() {
                        self.checking_perms = true;
                        let slot = Arc::clone(&self.perms_result);
                        let ctx_clone = ui.ctx().clone();
                        std::thread::spawn(move || {
                            let next = crate::input::check_mac_permissions(true);
                            if let Ok(mut guard) = slot.lock() {
                                *guard = Some(next);
                            }
                            ctx_clone.request_repaint();
                        });
                    }
                });
            });
            ui.add_space(4.0);
            ui.label(egui::RichText::new(&p.detail).size(11.5).color(TEXT_SECONDARY));
        });

        ui.add_space(12.0);
        section_heading(ui, "macOS System Checks");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("Accessibility").size(13.0).strong().color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if p.accessibility {
                        ui.label(egui::RichText::new("Active").size(12.0).color(STATUS_GREEN));
                    } else if ui
                        .add(
                            egui::Button::new(egui::RichText::new("Grant").color(egui::Color32::WHITE))
                                .fill(ACCENT_RED)
                                .corner_radius(8.0),
                        )
                        .clicked()
                    {
                        crate::input::request_accessibility_prompt();
                    }
                });
            });
            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);
            render_kv_row(
                ui,
                "HID Event Injection",
                if p.post_event {
                    "Active"
                } else if p.accessibility {
                    "Relaunch app to apply"
                } else {
                    "Waiting for Accessibility"
                },
            );
            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);
            ui.horizontal(|ui| {
                ui.label(egui::RichText::new("Input Monitoring").size(13.0).strong().color(TEXT_PRIMARY));
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if p.listen_event {
                        ui.label(egui::RichText::new("Active").size(12.0).color(STATUS_GREEN));
                    } else if ui
                        .add(
                            egui::Button::new(egui::RichText::new("Grant").color(egui::Color32::WHITE))
                                .fill(ACCENT_RED)
                                .corner_radius(8.0),
                        )
                        .clicked()
                    {
                        crate::input::request_input_monitoring_prompt();
                    }
                });
            });
            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);
            render_kv_row(
                ui,
                "Secure Keyboard Entry",
                if p.secure_input_active { "Blocked" } else { "Clear" },
            );
            ui.add_space(6.0);
            hairline_separator(ui);
            ui.add_space(6.0);
            render_kv_row(ui, "HID Loopback (Hard Check)", if p.loopback_ok { "Active" } else { "Pending" });
        });

        ui.add_space(10.0);
        ui.horizontal(|ui| {
            if ui.add(outlined_button("Local Network Settings")).clicked() {
                crate::input::open_local_network_pane();
            }
            if ui.add(outlined_button("Reset TCC")).clicked() {
                let _ = crate::input::reset_old_accessibility_entries();
            }
        });
    }

    fn show_settings_connection_tab(&mut self, ui: &mut egui::Ui, ctx: &egui::Context, snap: &FrameSnapshot) {
        section_heading(ui, "Network & Telemetry");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            let kb = snap.bytes_rx as f64 / 1024.0;
            render_kv_row(ui, "Host endpoint", &format!("{}:{}", snap.lan_ip, snap.port));
            ui.add_space(4.0);
            if let Some(peer) = snap.peer.as_deref() {
                let peer_txt = match snap.peer_port {
                    Some(p) => format!("{peer}:{p}"),
                    None => peer.to_string(),
                };
                render_kv_row(ui, "Connected phone", &peer_txt);
                ui.add_space(4.0);
            }
            render_kv_row(ui, "Packets received", &format!("{} ({kb:.0} KB)", snap.pkt_count));
            ui.add_space(4.0);
            render_kv_row(ui, "USB", &snap.usb_status_message);
            ui.add_space(4.0);
            render_kv_row(
                ui,
                "Tether adapter",
                snap.tether_adapter.as_deref().unwrap_or("none detected"),
            );
            if snap.last_buttons != 0 {
                ui.add_space(8.0);
                render_button_pills(ui, snap.last_buttons);
            }
        });

        ui.add_space(14.0);
        section_heading(ui, "Pairing Controls");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            ui.horizontal_wrapped(|ui| {
                let copied_active = self.copied_until.is_some_and(|t| t > Instant::now());
                if ui
                    .add(outlined_button(if copied_active {
                        "Copied pairing URI"
                    } else {
                        "Copy pairing URI"
                    }))
                    .clicked()
                {
                    ctx.copy_text(snap.uri.clone());
                    self.copied_until = Some(Instant::now() + Duration::from_secs(3));
                }
                if ui.add(outlined_button("Refresh LAN IP")).clicked() {
                    lock_shared(&self.shared).refresh_lan_ip();
                }
                if snap.peer.is_some()
                    && ui
                        .add(outlined_button(if self.force_pair_hero {
                            "Show controller"
                        } else {
                            "Open pairing QR"
                        }))
                        .clicked()
                {
                    self.force_pair_hero = !self.force_pair_hero;
                    let mut st = lock_shared(&self.shared);
                    if self.force_pair_hero {
                        st.rotate_pairing_secrets(true, Some("Opened pairing QR window"));
                    } else {
                        st.pairing_open = false;
                    }
                }
            });
            if self.copied_until.is_some_and(|t| t > Instant::now()) {
                ui.add_space(6.0);
                ui.label(
                    egui::RichText::new("Warning: pairing URI grants access to this PC.")
                        .size(11.5)
                        .color(AMBER),
                );
            }
        });
    }

    fn show_settings_devices_tab(&mut self, ui: &mut egui::Ui, snap: &FrameSnapshot) {
        section_heading(ui, &format!("Trusted Devices ({})", snap.trusted_devices.len()));
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            if snap.trusted_devices.is_empty() {
                ui.label(
                    egui::RichText::new("No paired devices saved. Scan the QR code or enter PIN on Android.")
                        .size(12.0)
                        .color(TEXT_SECONDARY),
                );
            } else {
                for (i, dev) in snap.trusted_devices.iter().enumerate() {
                    if i > 0 {
                        ui.add_space(6.0);
                        hairline_separator(ui);
                        ui.add_space(6.0);
                    }
                    let short_id: String = dev.device_id.chars().take(8).collect();
                    ui.horizontal(|ui| {
                        ui.vertical(|ui| {
                            let slot_suffix = snap
                                .devices
                                .iter()
                                .find(|d| d.device_id == dev.device_id)
                                .map(|d| format!(" · Player {}", d.slot))
                                .unwrap_or_default();
                            ui.label(
                                egui::RichText::new(format!("{}{}", dev.name, slot_suffix))
                                    .size(13.0)
                                    .strong()
                                    .color(TEXT_PRIMARY),
                            );
                            ui.label(
                                egui::RichText::new(format!("ID {short_id} · {}", dev.last_ip))
                                    .monospace()
                                    .size(11.5)
                                    .color(TEXT_SECONDARY),
                            );
                        });
                        ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                            if ui.add(outlined_button("Revoke")).clicked() {
                                let is_active = lock_shared(&self.shared)
                                    .sessions
                                    .contains_key(&dev.device_id);
                                if is_active {
                                    crate::network::send_disconnect_notice_to(
                                        &self.shared,
                                        &dev.device_id,
                                    );
                                }
                                lock_shared(&self.shared).revoke_device(&dev.device_id);
                            }
                        });
                    });
                }
            }
        });

        if snap.decrypt_errs > 0 {
            ui.add_space(12.0);
            card_frame().show(ui, |ui| {
                ui.horizontal(|ui| {
                    ui.label(
                        egui::RichText::new(format!("{} rejected packet(s)", snap.decrypt_errs))
                            .size(12.5)
                            .color(ACCENT_RED),
                    );
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui.add(outlined_button("Dismiss")).clicked() {
                            let mut st = lock_shared(&self.shared);
                            st.decrypt_errors = 0;
                            st.unpaired_warned = false;
                        }
                    });
                });
            });
        }
    }

    fn show_settings_updates_logs_tab(
        &mut self,
        ui: &mut egui::Ui,
        ctx: &egui::Context,
        snap: &FrameSnapshot,
        update_snap: &updater::UpdateState,
    ) {
        section_heading(ui, "Updates");
        ui.add_space(6.0);
        card_frame().show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.vertical(|ui| {
                    match update_snap {
                        updater::UpdateState::Idle => {
                            ui.label(egui::RichText::new("Ready to check GitHub releases").size(12.0).color(TEXT_SECONDARY));
                        }
                        updater::UpdateState::Checking => status_dot_label(ui, "Checking updates...", AMBER),
                        updater::UpdateState::UpToDate(msg) => status_dot_label(ui, msg, STATUS_GREEN),
                        updater::UpdateState::Available { label, .. } => {
                            status_dot_label(ui, &format!("Available: {label}"), AMBER);
                        }
                        updater::UpdateState::Installing => status_dot_label(ui, "Installing...", AMBER),
                        updater::UpdateState::Done(msg) => status_dot_label(ui, msg, STATUS_GREEN),
                        updater::UpdateState::Error(msg) => {
                            ui.label(egui::RichText::new(msg).size(12.0).color(ACCENT_RED));
                        }
                    }
                });
                ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                    if let updater::UpdateState::Available { url, sig_url, .. } = update_snap {
                        let install_btn = egui::Button::new(
                            egui::RichText::new("Install").color(egui::Color32::WHITE),
                        )
                        .fill(ACCENT_RED)
                        .corner_radius(8.0);
                        if ui.add(install_btn).clicked() {
                            updater::install_update(
                                url.clone(),
                                sig_url.clone(),
                                Arc::clone(&self.update_state),
                                Arc::clone(&self.shared),
                            );
                        }
                    }
                    let busy = matches!(
                        update_snap,
                        updater::UpdateState::Checking | updater::UpdateState::Installing
                    );
                    if ui.add_enabled(!busy, outlined_button("Check updates")).clicked() {
                        updater::check_for_updates(
                            Arc::clone(&self.update_state),
                            Arc::clone(&self.shared),
                        );
                    }
                });
            });
        });

        ui.add_space(14.0);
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
        ui.horizontal_wrapped(|ui| {
            section_heading(ui, &format!("Logs ({})", filtered.len()));
            ui.add_space(6.0);
            let flt_lbl = if self.log_errors_only { "Errors" } else { "All" };
            if ui.selectable_label(self.log_errors_only, flt_lbl).clicked() {
                self.log_errors_only = !self.log_errors_only;
            }
            let copied_logs = self.logs_copied_until.is_some_and(|t| t > Instant::now());
            if ui.add(outlined_button(if copied_logs { "Copied" } else { "Copy" })).clicked() {
                ctx.copy_text(snap.logs.join("\n"));
                self.logs_copied_until = Some(Instant::now() + Duration::from_secs(2));
            }
            if ui.add(outlined_button("Clear")).clicked() {
                lock_shared(&self.shared).logs.clear();
            }
            if ui.add(outlined_button("Export diagnostics")).clicked() {
                let shared_bg = Arc::clone(&self.shared);
                std::thread::spawn(move || {
                    let msg = match crate::network::export_diagnostics(&shared_bg) {
                        Ok(path) => format!("Diagnostics written to {}", path.display()),
                        Err(err) => format!("Diagnostics export failed: {err}"),
                    };
                    lock_shared(&shared_bg).push_log(msg);
                });
            }
        });
        ui.add_space(6.0);
        egui::Frame::NONE
            .fill(CARD_INSET)
            .corner_radius(10.0)
            .inner_margin(10.0)
            .show(ui, |ui| {
                egui::ScrollArea::vertical().max_height(180.0).show(ui, |ui| {
                    if filtered.is_empty() {
                        ui.label(egui::RichText::new("Empty").monospace().size(11.5).color(TEXT_SECONDARY));
                    } else {
                        for line in filtered {
                            let col = log_line_color(line);
                            ui.label(egui::RichText::new(line).monospace().size(11.5).color(col));
                        }
                    }
                });
            });
    }
}

fn main() -> eframe::Result<()> {
    let Some(_instance_guard) = win_sys::acquire_single_instance_or_focus() else {
        return Ok(());
    };
    updater::cleanup_old_exe();
    let shared = Arc::new(Mutex::new(SharedHostState::new(47890)));
    let keep_awake_init;
    {
        let cfg = HostConfig::load();
        set_active_theme(HostThemeId::from_id(&cfg.theme_id));
        keep_awake_init = cfg.keep_awake;
        let mut st = lock_shared(&shared);
        st.injection_enabled = cfg.injection_enabled;
        st.auto_switch_keymap = cfg.auto_switch_keymap;
        st.launch_at_login = cfg.launch_at_login;
        st.keep_awake = cfg.keep_awake;
        st.mute_key_sound = cfg.mute_key_sound;
        st.clipboard_sync = cfg.clipboard_sync;
        st.vigem_enabled = cfg.vigem_enabled;
        if let Some(prof) = KeymapProfile::from_saved_label(&cfg.keymap_label) {
            st.keymap_profile = prof;
        }
        st.profile_overrides =
            crate::config::parse_profile_overrides(&cfg.custom_keys, st.keymap_profile.id());
        st.custom_keys = st
            .profile_overrides
            .get(st.keymap_profile.id())
            .cloned()
            .unwrap_or_default();
        st.custom_keys_dirty = !st.custom_keys.is_empty();
        if let Some(hid) = decode_hex::<16>(&cfg.host_id_hex) {
            st.host_id = hid;
        } else {
            let new_hex = encode_hex(&st.host_id);
            let mut next_cfg = cfg.clone();
            next_cfg.host_id_hex = new_hex;
            if let Err(err) = next_cfg.save() {
                st.last_error = Some(err.clone());
                st.push_log(err);
            }
        }
        match load_trusted_devices() {
            Ok(devs) => st.trusted_devices = devs,
            Err(err) => {
                st.last_error = Some(err.clone());
                st.push_log(err);
            }
        }
    }
    win_sys::set_keep_awake(keep_awake_init);
    if lock_shared(&shared).mute_key_sound {
        win_sys::set_mute_key_sound(true);
    }
    start_servers(Arc::clone(&shared));

    let mut viewport = egui::ViewportBuilder::default()
        .with_inner_size([860.0, 620.0])
        .with_min_inner_size([400.0, 480.0])
        .with_resizable(true);
    if let Some(icon) = load_app_icon() {
        viewport = viewport.with_icon(Arc::new(icon));
    }

    let options = eframe::NativeOptions {
        viewport,
        ..Default::default()
    };
    eframe::run_native(
        "GamePad Host",
        options,
        Box::new(move |cc| {
            configure_native_style(&cc.egui_ctx);
            lock_shared(&shared).ui_ctx = Some(cc.egui_ctx.clone());
            Ok(Box::new(GamePadHostApp::new(shared)))
        }),
    )
}
