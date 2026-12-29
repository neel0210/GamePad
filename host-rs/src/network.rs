use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use rand::Rng;
use zeroize::Zeroizing;

use crate::config::{
    app_data_dir, decode_hex, encode_hex, save_trusted_devices, HostConfig, TrustedDeviceRecord,
};
use crate::crypto::{
    build_nonce, ct_eq, decrypt, derive_directional_keys, derive_root_psk, derive_spake2_w,
    encrypt, hmac_sha256_3, spake2_host_respond, DIR_CLIENT_TO_HOST, DIR_HOST_TO_CLIENT,
};
use crate::input::{compose_effective_buttons_for_profile, InputInjector, KeymapProfile, MouseInput};
use crate::sessions::{
    map_gamepad_to_xusb, ClockTracker, Transport, PAIR_STATUS_HOST_FULL,
};
use crate::vigem::VirtualPads;
use crate::protocol::{
    GamepadState, PacketHeader, ReplayWindow, CH_CONTROL, CH_INPUT, FLAG_ENCRYPTED, HEADER_SIZE,
    INPUT_GAMEPAD_STATE, INPUT_MOUSE_EVENT, MSG_CLIPBOARD_SYNC, MSG_CLOCK_SYNC_PING,
    MSG_CLOCK_SYNC_PONG, MSG_DISCONNECT, MSG_ENTITLEMENT, MSG_PAIR_CHALLENGE, MSG_PAIR_REQUEST,
    MSG_PAIR_RESULT, MSG_PAIR_VERIFY, MSG_SESSION_CHALLENGE, MSG_SESSION_FINISH,
    MSG_SESSION_HELLO, MSG_VERSION_INFO,
};

const PAIRING_TTL_SECS: u64 = 300;
const MAX_PAIR_ATTEMPTS: usize = 5;
const PAIR_WINDOW_SECS: u64 = 120;
const PAIR_LOCKOUT_SECS: u64 = 30;
// 4 player tunnels + pairing/reauth handshakes in flight.
const MAX_CONCURRENT_TCP: usize = 8;
const MAX_CLIPBOARD_BYTES: usize = 4096;
const MAX_ENTITLEMENT_BYTES: usize = 512;
const MAX_DIAGNOSTICS_BYTES: usize = 64 * 1024;

pub use crate::wired::{probe_adb_usb_bridge, UsbBridgeReport, UsbStatus};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionStatus {
    Waiting,
    Connected,
    Stale,
    Disconnected,
}

/// One phone's session. Phase 4: sessions live in a map keyed by
/// device_id, each with its own player slot, keys, replay window,
/// keymap profile, transport and clock-sync tracker, so one phone
/// connecting/disconnecting never disturbs the others.
pub struct ActiveSession {
    pub device_id: String,
    pub device_name: String,
    pub peer_ip: String,
    pub slot: u8,
    pub transport: Transport,
    pub keymap_profile: KeymapProfile,
    pub peer_version: Option<String>,
    /// Set only from a verified signed entitlement lease
    /// (MSG_ENTITLEMENT); counts only while `peer_pro_expires`
    /// is in the future.
    pub peer_is_pro: bool,
    pub peer_pro_expires: Option<i64>,
    pub peer_pro_flags: u32,
    pub tunnel_gen: u64,
    pub k_c2h: Zeroizing<[u8; 32]>,
    pub k_h2c: Zeroizing<[u8; 32]>,
    pub h2c_tx_seq: u64,
    pub replay: ReplayWindow,
    pub paired_at: Instant,
    pub last_seen: Instant,
    pub last_input_at: Option<Instant>,
    pub last_peer_addr: Option<SocketAddr>,
    pub last_buttons: u32,
    pub last_gamepad: GamepadState,
    pub clock: ClockTracker,
    pub last_ping_at: Option<Instant>,
}

impl ActiveSession {
    /// Entitlement counts only until the verified lease expires.
    pub fn peer_pro_active_at(&self, now_unix: i64) -> bool {
        self.peer_is_pro && self.peer_pro_expires.is_some_and(|exp| exp > now_unix)
    }

    pub fn peer_accent_active_at(&self, now_unix: i64) -> bool {
        self.peer_pro_active_at(now_unix)
            && (self.peer_pro_flags & u32::from(crate::license::FLAG_ACCENT_THEMES)) != 0
    }
}

/// UI/diagnostics view of one connected device.
#[derive(Clone, Debug)]
pub struct DeviceSnapshot {
    pub device_id: String,
    pub device_name: String,
    pub slot: u8,
    pub peer_ip: String,
    pub transport: Transport,
    pub keymap_label: &'static str,
    pub rtt_estimate_ms: Option<f32>,
    pub last_seen_secs_ago: f32,
    pub virtual_pad_active: bool,
}

#[derive(Debug, Default)]
pub struct GlobalPairLimiter {
    attempts: Vec<Instant>,
    locked_until: Option<Instant>,
}

impl GlobalPairLimiter {
    pub fn check_and_count(&mut self, now: Instant) -> Result<(), bool> {
        if let Some(until) = self.locked_until {
            if now < until {
                return Err(false);
            }
            self.locked_until = None;
            self.attempts.clear();
        }
        let cutoff = Duration::from_secs(PAIR_WINDOW_SECS);
        self.attempts.retain(|&t| now.saturating_duration_since(t) < cutoff);
        self.attempts.push(now);
        if self.attempts.len() > MAX_PAIR_ATTEMPTS {
            self.locked_until = Some(now + Duration::from_secs(PAIR_LOCKOUT_SECS));
            self.attempts.clear();
            return Err(true);
        }
        Ok(())
    }

    pub fn note_failure(&mut self, now: Instant) -> bool {
        if self.attempts.len() >= MAX_PAIR_ATTEMPTS {
            self.locked_until = Some(now + Duration::from_secs(PAIR_LOCKOUT_SECS));
            self.attempts.clear();
            return true;
        }
        false
    }

    pub fn reset(&mut self) {
        self.attempts.clear();
        self.locked_until = None;
    }
}

pub struct SharedHostState {
    pub pin: String,
    pub qr_secret: [u8; 16],
    pub pairing_open: bool,
    pub pairing_issued_at: Instant,
    pub port: u16,
    pub lan_ip: String,
    pub host_name: String,
    pub host_id: [u8; 16],
    pub injection_enabled: bool,
    pub reinit_injector: bool,
    pub keymap_profile: KeymapProfile,
    pub auto_switch_keymap: bool,
    pub custom_keys: HashMap<u32, String>,
    pub profile_overrides: HashMap<String, HashMap<u32, String>>,
    pub custom_keys_dirty: bool,
    pub last_ui_repaint: Instant,
    pub keep_awake: bool,
    pub mute_key_sound: bool,
    pub clipboard_sync: bool,
    pub test_key_requested: bool,
    pub unpaired_warned: bool,
    /// Live sessions keyed by device_id (Phase 4 multi-controller).
    pub sessions: HashMap<String, ActiveSession>,
    /// Shared input injector (per-player key state inside). Set by
    /// start_servers; UI kick/disconnect releases keys through it.
    pub injector: Option<Arc<Mutex<InputInjector>>>,
    /// Windows virtual pads (ViGEm), shared like the injector.
    pub virtual_pads: Option<Arc<Mutex<VirtualPads>>>,
    pub vigem_enabled: bool,
    // Primary (lowest-slot) session mirrors for the existing hero UI.
    pub connected_peer: Option<String>,
    pub connected_device_id: Option<String>,
    pub connected_device_name: Option<String>,
    pub peer_version: Option<String>,
    pub connected_port: Option<u16>,
    pub last_peer_addr: Option<SocketAddr>,
    pub ui_ctx: Option<eframe::egui::Context>,
    pub paired_at: Option<Instant>,
    pub last_seen: Option<Instant>,
    pub last_input_at: Option<Instant>,
    pub timed_out_logged: bool,
    pub last_buttons: u32,
    pub last_gamepad: GamepadState,
    pub last_mouse_dx: i16,
    pub last_mouse_dy: i16,
    pub last_mouse_at: Option<Instant>,
    pub packet_count: u64,
    pub input_packets: u64,
    pub mouse_packets: u64,
    pub ping_packets: u64,
    pub bytes_received: u64,
    pub decrypt_errors: u64,
    pub launch_at_login: bool,
    pub trusted_devices: Vec<TrustedDeviceRecord>,
    pub last_error: Option<String>,
    pub global_limiter: GlobalPairLimiter,
    pub latest_clipboard: Option<String>,
    pub clipboard_seq: u64,
    pub logs: Vec<String>,
    /// Actual bound ports (None until the listener wins its bind).
    pub bound_tcp_port: Option<u16>,
    pub bound_udp_port: Option<u16>,
    /// USB wired status line shown in the UI (§4c reliability rules).
    pub usb_status: UsbStatus,
    pub usb_status_message: String,
    /// "Adapter name (192.168.42.x)" when a tethering adapter is present.
    pub tether_adapter: Option<String>,
    /// Per-candidate adb attempt lines from the last probe, for diagnostics.
    pub usb_attempts: Vec<String>,
}

pub fn lock_shared(shared: &Mutex<SharedHostState>) -> MutexGuard<'_, SharedHostState> {
    shared.lock().unwrap_or_else(|e| e.into_inner())
}

impl SharedHostState {
    pub fn new(port: u16) -> Self {
        let lan_ip = local_ip_address::local_ip()
            .map(|ip| ip.to_string())
            .unwrap_or_else(|_| "127.0.0.1".to_string());
        let host_name = hostname::get()
            .ok()
            .and_then(|s| s.into_string().ok())
            .unwrap_or_else(|| "GamePadHost".to_string());
        let pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
        let qr_secret: [u8; 16] = rand::random();
        let host_id: [u8; 16] = rand::random();
        let init_log = format!("Listening on {lan_ip}:{port} (Protocol v2)");
        Self {
            pin,
            qr_secret,
            pairing_open: true,
            pairing_issued_at: Instant::now(),
            port,
            lan_ip,
            host_name,
            host_id,
            injection_enabled: true,
            reinit_injector: false,
            keymap_profile: KeymapProfile::default_for_os(),
            auto_switch_keymap: true,
            custom_keys: HashMap::new(),
            profile_overrides: HashMap::new(),
            custom_keys_dirty: false,
            last_ui_repaint: Instant::now() - Duration::from_secs(1),
            keep_awake: true,
            mute_key_sound: false,
            clipboard_sync: false,
            test_key_requested: false,
            unpaired_warned: false,
            sessions: HashMap::new(),
            injector: None,
            virtual_pads: None,
            vigem_enabled: false,
            connected_peer: None,
            connected_device_id: None,
            connected_port: None,
            connected_device_name: None,
            peer_version: None,
            last_peer_addr: None,
            ui_ctx: None,
            paired_at: None,
            last_seen: None,
            last_input_at: None,
            timed_out_logged: false,
            last_buttons: 0,
            last_gamepad: GamepadState::default(),
            last_mouse_dx: 0,
            last_mouse_dy: 0,
            last_mouse_at: None,
            packet_count: 0,
            input_packets: 0,
            mouse_packets: 0,
            ping_packets: 0,
            bytes_received: 0,
            decrypt_errors: 0,
            launch_at_login: false,
            trusted_devices: Vec::new(),
            last_error: None,
            global_limiter: GlobalPairLimiter::default(),
            latest_clipboard: None,
            clipboard_seq: 0,
            logs: vec![init_log],
            bound_tcp_port: None,
            bound_udp_port: None,
            usb_status: UsbStatus::Searching,
            usb_status_message: "USB: searching…".to_string(),
            tether_adapter: None,
            usb_attempts: Vec::new(),
        }
    }

    pub fn notify_ui(&self) {
        if let Some(ctx) = &self.ui_ctx {
            ctx.request_repaint();
        }
    }

    pub fn rotate_pairing_secrets(&mut self, open: bool, log_msg: Option<&str>) {
        self.pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
        self.qr_secret = rand::random();
        self.pairing_issued_at = Instant::now();
        self.pairing_open = open;
        if let Some(msg) = log_msg {
            self.push_log(msg.to_string());
        } else {
            self.notify_ui();
        }
    }

    pub fn refresh_lan_ip(&mut self) {
        if let Ok(ip) = local_ip_address::local_ip() {
            let ip_str = ip.to_string();
            if ip_str != self.lan_ip {
                self.lan_ip = ip_str.clone();
                self.push_log(format!("Updated LAN IP: {ip_str}"));
            }
        }
    }

    pub fn connection_status(&self) -> ConnectionStatus {
        if self.sessions.is_empty() {
            return ConnectionStatus::Waiting;
        }
        match self.sessions.values().map(|s| s.last_seen).max() {
            Some(t) => {
                let age = t.elapsed().as_secs_f32();
                if age <= 5.0 {
                    ConnectionStatus::Connected
                } else if age <= 20.0 {
                    ConnectionStatus::Stale
                } else {
                    ConnectionStatus::Disconnected
                }
            }
            None => ConnectionStatus::Stale,
        }
    }

    pub fn switch_keymap(&mut self, next: KeymapProfile) {
        if self.keymap_profile == next {
            return;
        }
        let prev_id = self.keymap_profile.id().to_string();
        if self.custom_keys.is_empty() {
            self.profile_overrides.remove(&prev_id);
        } else {
            self.profile_overrides.insert(prev_id, self.custom_keys.clone());
        }
        self.keymap_profile = next;
        for sess in self.sessions.values_mut() {
            if sess.slot == 1 {
                sess.keymap_profile = next;
            }
        }
        self.custom_keys = self
            .profile_overrides
            .get(next.id())
            .cloned()
            .unwrap_or_default();
        self.custom_keys_dirty = true;
    }

    pub fn notify_ui_throttled(&mut self) {
        let now = Instant::now();
        if now.duration_since(self.last_ui_repaint) >= Duration::from_millis(33) {
            self.last_ui_repaint = now;
            if let Some(ctx) = &self.ui_ctx {
                ctx.request_repaint();
            }
        }
    }

    pub fn save_to_config(&mut self) {
        let cur_id = self.keymap_profile.id().to_string();
        if self.custom_keys.is_empty() {
            self.profile_overrides.remove(&cur_id);
        } else {
            self.profile_overrides.insert(cur_id, self.custom_keys.clone());
        }
        let cfg = HostConfig {
            keymap_label: self.keymap_profile.label().to_string(),
            auto_switch_keymap: self.auto_switch_keymap,
            injection_enabled: self.injection_enabled,
            launch_at_login: self.launch_at_login,
            keep_awake: self.keep_awake,
            mute_key_sound: self.mute_key_sound,
            clipboard_sync: self.clipboard_sync,
            vigem_enabled: self.vigem_enabled,
            custom_keys: crate::config::format_profile_overrides(&self.profile_overrides),
            host_id_hex: encode_hex(&self.host_id),
            last_peer_ip: self.connected_peer.clone().unwrap_or_default(),
            last_device_name: self.connected_device_name.clone().unwrap_or_default(),
            theme_id: crate::theme::active_theme().id().to_string(),
        };
        if let Err(err) = cfg.save() {
            self.last_error = Some(err.clone());
            self.push_log(err);
        }
    }

    pub fn save_trusted_store(&mut self) {
        if let Err(err) = save_trusted_devices(&self.trusted_devices) {
            self.last_error = Some(err.clone());
            self.push_log(err);
        }
    }

    /// Aggregate counters + the sending session's liveness. Aggregate
    /// last_* fields mirror the primary session for the hero UI.
    pub fn record_packet(&mut self, device_id: &str, addr: SocketAddr, len: usize) {
        let now = Instant::now();
        self.packet_count += 1;
        self.bytes_received += len as u64;
        if let Some(sess) = self.sessions.get_mut(device_id) {
            sess.last_seen = now;
            sess.peer_ip = addr.ip().to_string();
            sess.last_peer_addr = Some(addr);
        }
        if self.timed_out_logged {
            self.timed_out_logged = false;
            self.push_log(format!("Connection resumed from {}", addr.ip()));
        }
        self.sync_primary_mirror();
        self.notify_ui_throttled();
    }

    pub fn primary_session(&self) -> Option<&ActiveSession> {
        self.sessions.values().min_by_key(|s| s.slot)
    }

    pub fn occupied_slots(&self) -> Vec<u8> {
        self.sessions.values().map(|s| s.slot).collect()
    }

    pub fn any_peer_pro(&self) -> bool {
        let now_unix = crate::license::effective_now_unix();
        self.sessions
            .values()
            .any(|s| s.peer_pro_active_at(now_unix))
    }

    pub fn any_peer_accent_themes(&self) -> bool {
        let now_unix = crate::license::effective_now_unix();
        self.sessions
            .values()
            .any(|s| s.peer_accent_active_at(now_unix))
    }

    /// Effective player limit (Free: P1 only, Pro: P1-P4).
    pub fn effective_max_players(&self) -> u8 {
        let pro = self.any_peer_pro() || crate::license::is_runtime_licensed();
        crate::sessions::max_players_for(pro)
    }

    /// Refresh the single-device mirror fields from the lowest-slot
    /// session (or clear them when nobody is connected).
    pub fn sync_primary_mirror(&mut self) {
        let accent_ok =
            self.any_peer_accent_themes() || crate::license::runtime_has_accent_themes();
        crate::theme::set_peer_pro_active(accent_ok);
        match self.primary_session().map(|s| {
            (
                s.peer_ip.clone(),
                s.device_id.clone(),
                s.device_name.clone(),
                s.peer_version.clone(),
                s.last_peer_addr,
                s.paired_at,
                s.last_seen,
                s.last_input_at,
                s.last_buttons,
                s.last_gamepad,
            )
        }) {
            Some((peer, id, name, ver, addr, paired, seen, input, buttons, gp)) => {
                self.connected_peer = Some(peer);
                self.connected_device_id = Some(id);
                self.connected_device_name = Some(name);
                self.peer_version = ver;
                self.connected_port = addr.map(|a| a.port()).filter(|&p| p > 0);
                self.last_peer_addr = addr;
                self.paired_at = Some(paired);
                self.last_seen = Some(seen);
                self.last_input_at = input;
                self.last_buttons = buttons;
                self.last_gamepad = gp;
            }
            None => {
                self.connected_peer = None;
                self.connected_device_id = None;
                self.connected_device_name = None;
                self.peer_version = None;
                self.connected_port = None;
                self.last_peer_addr = None;
                self.paired_at = None;
                self.last_seen = None;
                self.last_input_at = None;
                self.last_buttons = 0;
                self.last_gamepad = GamepadState::default();
                self.last_mouse_dx = 0;
                self.last_mouse_dy = 0;
                self.last_mouse_at = None;
            }
        }
    }

    pub fn device_snapshots(&self) -> Vec<DeviceSnapshot> {
        let pad_slots: Vec<u8> = self
            .virtual_pads
            .as_ref()
            .and_then(|pads| pads.lock().ok().map(|g| g.active_slots().to_vec()))
            .unwrap_or_default();
        let mut out: Vec<DeviceSnapshot> = self
            .sessions
            .values()
            .map(|s| DeviceSnapshot {
                device_id: s.device_id.clone(),
                device_name: s.device_name.clone(),
                slot: s.slot,
                peer_ip: s.peer_ip.clone(),
                transport: s.transport,
                keymap_label: s.keymap_profile.label(),
                rtt_estimate_ms: s.clock.rtt_estimate_ms(),
                last_seen_secs_ago: s.last_seen.elapsed().as_secs_f32(),
                virtual_pad_active: pad_slots.contains(&s.slot),
            })
            .collect();
        out.sort_by_key(|d| d.slot);
        out
    }

    /// Release one player's physical keys + virtual pad. Called with
    /// the shared lock held; injector/pads have their own mutexes and
    /// never call back into shared state, so lock order is safe.
    fn release_player_output(&self, slot: u8) {
        if let Some(injector) = &self.injector {
            if let Ok(mut inj) = injector.lock() {
                inj.release_player(slot);
            }
        }
        if let Some(pads) = &self.virtual_pads {
            if let Ok(mut pads) = pads.lock() {
                pads.remove(slot);
            }
        }
    }

    /// Disconnect one device, freeing its slot. Other players are
    /// untouched. Returns the freed slot, if it was connected.
    pub fn disconnect_device(&mut self, device_id: &str, reason: &str) -> Option<u8> {
        let sess = self.sessions.remove(device_id)?;
        let slot = sess.slot;
        self.release_player_output(slot);
        if self.sessions.is_empty() {
            self.pairing_open = true;
        }
        self.sync_primary_mirror();
        self.push_log(format!("{reason} ({} was player {slot})", sess.device_name));
        Some(slot)
    }

    pub fn disconnect_all(&mut self, reason: &str) {
        let ids: Vec<String> = self.sessions.keys().cloned().collect();
        if ids.is_empty() {
            self.sync_primary_mirror();
            return;
        }
        for id in &ids {
            if let Some(sess) = self.sessions.remove(id) {
                self.release_player_output(sess.slot);
            }
        }
        self.pairing_open = true;
        self.sync_primary_mirror();
        self.push_log(reason.to_string());
    }

    /// Legacy name kept for the UI Disconnect button: disconnects all.
    pub fn disconnect_session(&mut self, reason: &str) {
        self.disconnect_all(reason);
    }

    /// Cycle one connected device's keymap profile (per-player keymaps
    /// for the keyboard path; player 1 also drives the host profile).
    pub fn cycle_device_keymap(&mut self, device_id: &str) {
        let Some(sess) = self.sessions.get_mut(device_id) else { return };
        let all = KeymapProfile::ALL;
        let idx = all.iter().position(|&p| p == sess.keymap_profile).unwrap_or(0);
        let next = all[(idx + 1) % all.len()];
        sess.keymap_profile = next;
        let (slot, name) = (sess.slot, sess.device_name.clone());
        if slot == 1 {
            self.switch_keymap(next);
        }
        self.push_log(format!("{name} (player {slot}) keymap \u{2192} {}", next.label()));
    }

    pub fn revoke_device(&mut self, device_id: &str) {
        self.trusted_devices.retain(|d| d.device_id != device_id);
        self.save_trusted_store();
        if self.sessions.contains_key(device_id) {
            self.disconnect_device(device_id, "Revoked paired device");
        } else {
            self.push_log(format!("Revoked trusted device {device_id}"));
        }
    }

    pub fn qr_uri(&self) -> String {
        let encoded_name: String = self
            .host_name
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
            .collect();
        format!(
            "gamepad://pair?v=2&name={}&host={}&port={}&secret={}",
            encoded_name,
            self.lan_ip,
            self.port,
            encode_hex(&self.qr_secret)
        )
    }

    pub fn push_log(&mut self, msg: String) {
        self.logs.push(msg);
        if self.logs.len() > 80 {
            self.logs.remove(0);
        }
        self.notify_ui();
    }

    /// Update the USB status line; log only on change so the 5s probe loop
    /// does not spam the log with the same state.
    pub fn set_usb_status(&mut self, status: UsbStatus, message: String) {
        if self.usb_status_message != message {
            self.usb_status = status;
            self.usb_status_message = message.clone();
            self.push_log(message);
        } else {
            self.usb_status = status;
            self.notify_ui();
        }
    }

    pub fn apply_usb_report(&mut self, report: UsbBridgeReport) {
        self.usb_attempts = report.attempts;
        self.set_usb_status(report.status, report.message);
    }

    pub fn wake_udp(&self) {
        if let Ok(sock) = UdpSocket::bind("127.0.0.1:0") {
            let _ = sock.send_to(&[], ("127.0.0.1", self.port));
        }
    }
}

fn parse_device_name(raw: &[u8]) -> Option<String> {
    if raw.len() < 2 {
        return None;
    }
    let name_len = u16::from_be_bytes([raw[0], raw[1]]) as usize;
    if name_len == 0 || raw.len() < 2 + name_len {
        return None;
    }
    let text = std::str::from_utf8(&raw[2..2 + name_len]).ok()?;
    let clean: String = text
        .chars()
        .filter(|c| c.is_ascii_graphic() || *c == ' ')
        .take(48)
        .collect();
    let trimmed = clean.trim();
    if trimmed.is_empty() {
        None
    } else {
        Some(trimmed.to_string())
    }
}

struct ActiveConnGuard(Arc<AtomicUsize>);
impl Drop for ActiveConnGuard {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::Relaxed);
    }
}

pub fn start_servers(shared: Arc<Mutex<SharedHostState>>) {
    {
        let mut st = lock_shared(&shared);
        if st.injector.is_none() {
            st.injector = Some(Arc::new(Mutex::new(InputInjector::new())));
        }
        if st.virtual_pads.is_none() {
            let mut pads = VirtualPads::new();
            if st.vigem_enabled {
                pads.set_enabled(true);
                let status = pads.status().to_string();
                st.push_log(status);
            }
            st.virtual_pads = Some(Arc::new(Mutex::new(pads)));
        }
    }
    let usb_shared = Arc::clone(&shared);
    thread::spawn(move || loop {
        // Tethering first (§4c): if the cable carries a network, the phone
        // connects over it with the normal protocol. The adb tunnel probe
        // still runs while idle so the legacy path stays ready too.
        let interfaces = crate::wired::list_interfaces();
        let tether = crate::wired::detect_tether_adapter(&interfaces);
        let (session_peer, port) = {
            let st = lock_shared(&usb_shared);
            // Any player's peer counts; prefer a loopback (ADB tunnel)
            // peer so the USB line stays truthful in multiplayer.
            let peer = st
                .sessions
                .values()
                .map(|s| s.peer_ip.clone())
                .find(|ip| ip == "127.0.0.1" || ip == "::1" || ip == "::ffff:127.0.0.1")
                .or_else(|| st.primary_session().map(|s| s.peer_ip.clone()));
            (peer, st.bound_tcp_port.unwrap_or(st.port))
        };
        {
            let mut st = lock_shared(&usb_shared);
            st.tether_adapter = tether
                .as_ref()
                .map(|(name, ip)| format!("{name} ({ip})"));
        }
        match session_peer {
            Some(peer) => {
                let (status, message) =
                    if peer == "127.0.0.1" || peer == "::1" || peer == "::ffff:127.0.0.1" {
                        (UsbStatus::Connected, "USB: connected (ADB tunnel)".to_string())
                    } else if let Some((name, ip)) = &tether {
                        if crate::wired::peer_on_tether_subnet(&peer, *ip) {
                            (
                                UsbStatus::Connected,
                                format!("USB: connected (tethering via {name} {ip})"),
                            )
                        } else {
                            (
                                UsbStatus::TetherReady,
                                format!("USB: tethering ready ({name} {ip})"),
                            )
                        }
                    } else {
                        (
                            UsbStatus::Searching,
                            "USB: not in use (Wi-Fi connected)".to_string(),
                        )
                    };
                lock_shared(&usb_shared).set_usb_status(status, message);
            }
            None => {
                let report = probe_adb_usb_bridge(port);
                let mut st = lock_shared(&usb_shared);
                st.usb_attempts = report.attempts;
                if let Some((name, ip)) = &tether {
                    st.set_usb_status(
                        UsbStatus::TetherReady,
                        format!(
                            "USB: tethering ready ({name} {ip}) — tap Connect via USB on the phone"
                        ),
                    );
                } else {
                    st.set_usb_status(report.status, report.message);
                }
            }
        }
        thread::sleep(Duration::from_secs(5));
    });

    let tcp_shared = Arc::clone(&shared);
    thread::spawn(move || tcp_loop(tcp_shared));

    let udp_shared = Arc::clone(&shared);
    thread::spawn(move || udp_loop(udp_shared));
}

/// Diagnostics export (§4c): interfaces, addresses, transport/USB state,
/// adb probe attempts, firewall state and recent logs. Bounded, and never
/// contains the PIN, QR secret or trusted-device keys.
pub fn build_diagnostics_text(
    st: &SharedHostState,
    interfaces: &[(String, std::net::IpAddr)],
) -> String {
    let mut out = String::new();
    out.push_str("GamePad Host diagnostics\n");
    out.push_str(&format!(
        "version: {} ({})\n",
        crate::updater::current_app_version(),
        crate::updater::current_short_sha()
    ));
    out.push_str(&format!(
        "os: {} {}\n",
        std::env::consts::OS,
        std::env::consts::ARCH
    ));
    out.push_str(&format!("host: {} ({})\n", st.host_name, st.lan_ip));
    out.push_str(&format!(
        "port: configured {} tcp {:?} udp {:?}\n",
        st.port, st.bound_tcp_port, st.bound_udp_port
    ));
    out.push_str(&format!("usb status: {:?}\n", st.usb_status));
    out.push_str(&format!("usb: {}\n", st.usb_status_message));
    out.push_str(&format!(
        "tether adapter: {}\n",
        st.tether_adapter.as_deref().unwrap_or("none detected")
    ));
    out.push_str(&format!(
        "firewall: {}\n",
        crate::win_sys::check_firewall().label()
    ));
    out.push_str(&format!(
        "sessions: {} connected, packets {} decrypt_errors {}\n",
        st.sessions.len(),
        st.packet_count,
        st.decrypt_errors
    ));
    for dev in st.device_snapshots() {
        out.push_str(&format!(
            "  player {} {} ({}) via {} keymap {} rtt_est {:?} virtual_pad {}\n",
            dev.slot,
            dev.device_name,
            dev.peer_ip,
            dev.transport.label(),
            dev.keymap_label,
            dev.rtt_estimate_ms,
            dev.virtual_pad_active
        ));
    }
    out.push_str(&format!("vigem enabled: {}\n", st.vigem_enabled));
    out.push_str("interfaces:\n");
    if interfaces.is_empty() {
        out.push_str("  (enumeration returned none)\n");
    }
    for (name, ip) in interfaces {
        out.push_str(&format!("  {name}: {ip}\n"));
    }
    out.push_str("adb probe attempts:\n");
    if st.usb_attempts.is_empty() {
        out.push_str("  (no probe yet)\n");
    }
    for line in &st.usb_attempts {
        out.push_str(&format!("  {line}\n"));
    }
    if let Some(err) = &st.last_error {
        out.push_str(&format!("last error: {err}\n"));
    }
    out.push_str("logs:\n");
    for line in &st.logs {
        out.push_str(&format!("  {line}\n"));
    }
    if out.len() > MAX_DIAGNOSTICS_BYTES {
        let mut cut = MAX_DIAGNOSTICS_BYTES;
        while !out.is_char_boundary(cut) {
            cut -= 1;
        }
        out.truncate(cut);
        out.push_str("\n[truncated]\n");
    }
    out
}

pub fn export_diagnostics(
    shared: &Arc<Mutex<SharedHostState>>,
) -> Result<std::path::PathBuf, String> {
    let interfaces = crate::wired::list_interfaces();
    let text = {
        let st = lock_shared(shared);
        build_diagnostics_text(&st, &interfaces)
    };
    let dir = app_data_dir().ok_or_else(|| "Config directory unavailable".to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| format!("Create config dir failed: {e}"))?;
    let path = dir.join("diagnostics.txt");
    std::fs::write(&path, text).map_err(|e| format!("Diagnostics write failed: {e}"))?;
    Ok(path)
}

fn note_bind_failure(shared: &Arc<Mutex<SharedHostState>>, proto: &str, port: u16, e: &std::io::Error) {
    let msg = format!(
        "{proto} listener could not bind port {port} after 10 attempts: {e}. Close other GamePad Host instances, then restart."
    );
    {
        let mut st = lock_shared(shared);
        st.last_error = Some(msg.clone());
        st.push_log(msg);
    }
    if let Ok(path) = export_diagnostics(shared) {
        lock_shared(shared).push_log(format!("Diagnostics written to {}", path.display()));
    }
}

fn tcp_loop(shared: Arc<Mutex<SharedHostState>>) {
    let port = lock_shared(&shared).port;
    let retry_shared = Arc::clone(&shared);
    let listener = match crate::wired::bind_with_retry(
        || TcpListener::bind(("0.0.0.0", port)),
        |attempt, e, delay| {
            lock_shared(&retry_shared).push_log(format!(
                "TCP bind attempt {attempt} failed ({e}); retrying in {}ms",
                delay.as_millis()
            ));
        },
    ) {
        Ok(l) => l,
        Err(e) => {
            note_bind_failure(&shared, "TCP", port, &e);
            return;
        }
    };
    {
        let bound = listener.local_addr().map(|a| a.port()).unwrap_or(port);
        let mut st = lock_shared(&shared);
        st.bound_tcp_port = Some(bound);
        st.push_log(format!("TCP listening on 0.0.0.0:{bound}"));
    }
    let active_conns = Arc::new(AtomicUsize::new(0));
    for res in listener.incoming() {
        let stream = match res {
            Ok(s) => s,
            Err(_) => {
                thread::sleep(Duration::from_millis(50));
                continue;
            }
        };
        let acquired = loop {
            let cur = active_conns.load(Ordering::Acquire);
            if cur >= MAX_CONCURRENT_TCP {
                break false;
            }
            if active_conns
                .compare_exchange_weak(cur, cur + 1, Ordering::AcqRel, Ordering::Acquire)
                .is_ok()
            {
                break true;
            }
        };
        if !acquired {
            drop(stream);
            continue;
        }
        let guard = ActiveConnGuard(Arc::clone(&active_conns));
        let s = Arc::clone(&shared);
        thread::spawn(move || {
            let _guard = guard;
            handle_tcp_client(stream, s);
        });
    }
}

fn send_pair_result(stream: &mut TcpStream, status: u8, extra: &[u8]) {
    let mut payload = Vec::with_capacity(1 + extra.len());
    payload.push(status);
    payload.extend_from_slice(extra);
    let hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_PAIR_RESULT,
        flags: 0,
        sequence: 2,
        timestamp_us: 0,
        payload_len: payload.len() as u16,
    };
    let _ = write_tcp_frame(stream, &hdr.encode(), &payload);
}

fn handle_tcp_client(mut stream: TcpStream, shared: Arc<Mutex<SharedHostState>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(5)));
    let peer_addr = stream
        .peer_addr()
        .unwrap_or_else(|_| SocketAddr::from(([127, 0, 0, 1], 0)));
    let peer = peer_addr.ip().to_string();

    let Ok(req) = read_tcp_frame(&mut stream) else { return };
    let Ok(hdr) = PacketHeader::decode(&req) else { return };

    if (hdr.flags & FLAG_ENCRYPTED) != 0 {
        handle_tcp_usb_tunnel(stream, req, peer_addr, &shared);
        return;
    }

    if hdr.channel != CH_CONTROL {
        return;
    }

    match hdr.msg_type {
        MSG_PAIR_REQUEST => handle_pake_pairing(&mut stream, &req, &peer, &shared),
        MSG_SESSION_HELLO => handle_reauth(&mut stream, &req, &peer, &shared),
        _ => {}
    }
}

/// TCP framing is a 4-byte big-endian length prefix everywhere — handshake
/// and USB session frames alike. (Session replies once used a 2-byte prefix,
/// which desynced the Android reader and broke wired mode.)
fn encode_tcp_frame(wire: &[u8]) -> std::io::Result<Vec<u8>> {
    if wire.len() > 65536 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "frame too large",
        ));
    }
    let mut out = Vec::with_capacity(4 + wire.len());
    out.extend_from_slice(&(wire.len() as u32).to_be_bytes());
    out.extend_from_slice(wire);
    Ok(out)
}

fn decode_tcp_frame_len(len_buf: [u8; 4]) -> std::io::Result<usize> {
    let len = u32::from_be_bytes(len_buf) as usize;
    if !(HEADER_SIZE..=65536).contains(&len) {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidData,
            "bad frame len",
        ));
    }
    Ok(len)
}

fn write_tcp_raw(stream: &mut TcpStream, wire: &[u8]) -> std::io::Result<()> {
    if wire.len() > 4096 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "frame too large",
        ));
    }
    stream.write_all(&encode_tcp_frame(wire)?)?;
    stream.flush()
}

/// Process-wide monotonic microseconds for clock-sync timestamps, so
/// UDP and TCP threads share one clock (per-session RTT tracking
/// breaks if each thread has its own epoch).
fn host_now_us() -> u64 {
    use std::sync::OnceLock;
    static BASE: OnceLock<Instant> = OnceLock::new();
    BASE.get_or_init(Instant::now).elapsed().as_micros() as u64
}

fn handle_tcp_usb_tunnel(
    mut stream: TcpStream,
    first_frame: Vec<u8>,
    peer_addr: SocketAddr,
    shared: &Arc<Mutex<SharedHostState>>,
) {
    let _ = stream.set_nodelay(true);
    let _ = stream.set_read_timeout(Some(Duration::from_secs(10)));
    let _ = stream.set_write_timeout(Some(Duration::from_secs(3)));

    let mut cur_frame = first_frame;
    // Pinned after the first authenticated frame: one tunnel = one phone.
    let mut pinned_device: Option<(String, u64)> = None;
    loop {
        if let Some((ref device_id, _)) = pinned_device {
            // Kicked/revoked from the UI: drop the tunnel.
            if !lock_shared(shared).sessions.contains_key(device_id) {
                break;
            }
        }
        let (keep_going, device_id) = process_encrypted_packet(
            &cur_frame,
            peer_addr,
            Transport::TcpUsb,
            shared,
            |reply| {
                let _ = write_tcp_raw(&mut stream, reply);
            },
        );
        match (&pinned_device, &device_id) {
            (None, Some(id)) => {
                let mut st = lock_shared(shared);
                let gen = if let Some(sess) = st.sessions.get_mut(id) {
                    sess.tunnel_gen = sess.tunnel_gen.wrapping_add(1);
                    sess.tunnel_gen
                } else {
                    0
                };
                pinned_device = Some((id.clone(), gen));
            }
            (Some((pinned, _)), Some(id)) if pinned != id => break,
            _ => {}
        }
        if !keep_going {
            break;
        }
        match read_tcp_frame(&mut stream) {
            Ok(next) => cur_frame = next,
            Err(_) => break,
        }
    }
    // Tunnel closed: release this player's keys only if no newer tunnel took over.
    if let Some((ref device_id, my_gen)) = pinned_device {
        let (slot, injector) = {
            let st = lock_shared(shared);
            let same_gen = st
                .sessions
                .get(device_id)
                .filter(|s| s.tunnel_gen == my_gen)
                .map(|s| s.slot);
            (same_gen, st.injector.clone())
        };
        if let (Some(slot), Some(injector)) = (slot, injector) {
            if let Ok(mut inj) = injector.lock() {
                inj.release_player(slot);
            }
        }
    }
}

/// Parse an MSG_ENTITLEMENT payload (`lease body + "\n" + sig hex`,
/// at most [`MAX_ENTITLEMENT_BYTES`] bytes) and verify the lease.
/// Returns the lease expiry when the proof is valid and unexpired.
fn parse_entitlement_payload(payload: &[u8], now_unix: i64) -> Option<(i64, u32)> {
    if payload.is_empty() || payload.len() > MAX_ENTITLEMENT_BYTES {
        return None;
    }
    let text = std::str::from_utf8(payload).ok()?;
    let (lease_body, sig_hex) = text.split_once('\n')?;
    crate::license::verify_lease_bearer(lease_body, sig_hex, now_unix)
}

/// Authenticate and route one encrypted packet from any transport.
/// The sending phone is identified by trial decryption against the
/// session map (peer-IP match tried first; at most MAX_PLAYERS
/// attempts) — AEAD key possession is the identity, so a phone whose
/// IP changed (Wi-Fi <-> tethering) keeps its slot. Returns
/// (keep_going, authenticated device_id).
fn process_encrypted_packet<F: FnMut(&[u8])>(
    buf: &[u8],
    addr: SocketAddr,
    transport: Transport,
    shared: &Arc<Mutex<SharedHostState>>,
    mut send_reply: F,
) -> (bool, Option<String>) {
    let len = buf.len();
    if len < HEADER_SIZE + 16 {
        return (true, None);
    }
    let Ok(hdr) = PacketHeader::decode(buf) else { return (true, None) };
    if (hdr.flags & FLAG_ENCRYPTED) == 0 || usize::from(hdr.payload_len) != len - HEADER_SIZE - 16 {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        st.notify_ui();
        return (true, None);
    }
    let peer_ip = addr.ip().to_string();
    let candidates: Vec<(String, Zeroizing<[u8; 32]>)> = {
        let st = lock_shared(shared);
        let mut list: Vec<(bool, String, Zeroizing<[u8; 32]>)> = st
            .sessions
            .values()
            .map(|sess| {
                (
                    sess.peer_ip == peer_ip || addr.ip().is_loopback(),
                    sess.device_id.clone(),
                    Zeroizing::new(*sess.k_c2h),
                )
            })
            .collect();
        list.sort_by_key(|(matches, _, _)| !*matches);
        list.into_iter().map(|(_, id, key)| (id, key)).collect()
    };
    if candidates.is_empty() {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        if !st.unpaired_warned {
            st.unpaired_warned = true;
            st.push_log(format!("Rejected packet from {peer_ip} \u{2014} pair first"));
        } else {
            st.notify_ui();
        }
        return (transport == Transport::Udp, None);
    }
    let nonce = build_nonce(DIR_CLIENT_TO_HOST, hdr.sequence);
    let mut identified: Option<(String, Vec<u8>)> = None;
    for (device_id, k_c2h) in &candidates {
        if let Ok(payload) = decrypt(k_c2h, &nonce, &buf[HEADER_SIZE..len], &buf[..HEADER_SIZE]) {
            identified = Some((device_id.clone(), payload));
            break;
        }
    }
    let Some((device_id, payload)) = identified else {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        st.notify_ui();
        return (true, None);
    };
    // Replay window + transport, per session, only after AEAD success.
    let (slot, profile, inj_enabled, clip_enabled, overrides, injector, pads) = {
        let mut st = lock_shared(shared);
        let Some(sess) = st.sessions.get_mut(&device_id) else {
            return (false, Some(device_id));
        };
        if !sess.replay.check_and_accept(hdr.sequence) {
            st.decrypt_errors += 1;
            st.notify_ui();
            return (true, Some(device_id));
        }
        sess.transport = transport;
        let slot = sess.slot;
        let profile = sess.keymap_profile;
        // Custom overrides belong to player 1's host profile only.
        let overrides = if slot == 1 {
            st.custom_keys.clone()
        } else {
            HashMap::new()
        };
        (
            slot,
            profile,
            st.injection_enabled,
            st.clipboard_sync,
            overrides,
            st.injector.clone(),
            st.virtual_pads.clone(),
        )
    };

    if hdr.channel == CH_INPUT {
        if hdr.msg_type == INPUT_GAMEPAD_STATE {
            if let Ok(gp) = GamepadState::decode(&payload) {
                // Windows + ViGEm enabled + pad present: virtual Xbox
                // pad consumes the state; otherwise keyboard fallback.
                let routed_to_pad = inj_enabled
                    && pads.as_ref().is_some_and(|pads| {
                        pads.lock()
                            .map(|mut g| g.apply(slot, map_gamepad_to_xusb(gp)))
                            .unwrap_or(false)
                    });
                if let Some(injector) = &injector {
                    if let Ok(mut inj) = injector.lock() {
                        if routed_to_pad {
                            inj.release_player(slot);
                        } else {
                            inj.apply_gamepad_state_for_player(
                                slot, gp, inj_enabled, profile, &overrides,
                            );
                        }
                    }
                }
                let mut st = lock_shared(shared);
                if let Some(sess) = st.sessions.get_mut(&device_id) {
                    sess.last_buttons = compose_effective_buttons_for_profile(gp, profile);
                    sess.last_gamepad = gp;
                    sess.last_input_at = Some(Instant::now());
                }
                st.input_packets += 1;
                st.record_packet(&device_id, addr, len);
            }
        } else if hdr.msg_type == INPUT_MOUSE_EVENT && payload.len() >= 10 {
            // One shared mouse: last writer wins, any player may drive.
            let dx = i16::from_be_bytes([payload[2], payload[3]]);
            let dy = i16::from_be_bytes([payload[4], payload[5]]);
            let scroll_x = i16::from_be_bytes([payload[6], payload[7]]);
            let scroll_y = i16::from_be_bytes([payload[8], payload[9]]);
            if let Some(injector) = &injector {
                if let Ok(mut inj) = injector.lock() {
                    inj.apply_mouse(
                        MouseInput {
                            action: payload[0],
                            button: payload[1],
                            dx,
                            dy,
                            scroll_x,
                            scroll_y,
                        },
                        inj_enabled,
                    );
                }
            }
            let mut st = lock_shared(shared);
            st.mouse_packets += 1;
            st.input_packets += 1;
            st.last_mouse_dx = dx;
            st.last_mouse_dy = dy;
            st.last_mouse_at = Some(Instant::now());
            st.record_packet(&device_id, addr, len);
        }
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_DISCONNECT {
        lock_shared(shared).disconnect_device(&device_id, "Remote device disconnected");
        return (false, Some(device_id));
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLIPBOARD_SYNC && !payload.is_empty() {
        if clip_enabled && payload.len() <= MAX_CLIPBOARD_BYTES {
            if let Ok(text) = std::str::from_utf8(&payload) {
                let mut st = lock_shared(shared);
                st.clipboard_seq += 1;
                st.latest_clipboard = Some(text.to_string());
                st.record_packet(&device_id, addr, len);
                st.push_log(format!("Synced {} chars to clipboard", text.len()));
            }
        }
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_VERSION_INFO && !payload.is_empty() && payload.len() <= 32 {
        if let Ok(ver_str) = std::str::from_utf8(&payload) {
            let clean = ver_str.trim().to_string();
            if !clean.is_empty() {
                // Version only. Any suffix after '|' is ignored:
                // entitlement is established separately by a verified
                // signed lease (MSG_ENTITLEMENT), never by a
                // client-sent tag, and this handler neither grants
                // nor clears it.
                let ver_clean = match clean.split_once('|') {
                    Some((v, _suffix)) => v.trim().to_string(),
                    None => clean,
                };
                let reply = {
                    let mut st = lock_shared(shared);
                    let res = st.sessions.get_mut(&device_id).map(|sess| {
                        sess.peer_version = Some(ver_clean);
                        sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
                        (sess.h2c_tx_seq, *sess.k_h2c)
                    });
                    st.sync_primary_mirror();
                    st.notify_ui();
                    res
                };
                if let Some((seq, k_h2c)) = reply {
                    let host_ver = crate::updater::current_app_version().as_bytes();
                    let reply_hdr = PacketHeader {
                        channel: CH_CONTROL,
                        msg_type: MSG_VERSION_INFO,
                        flags: FLAG_ENCRYPTED,
                        sequence: seq,
                        timestamp_us: host_now_us(),
                        payload_len: host_ver.len() as u16,
                    }
                    .encode();
                    let tx_nonce = build_nonce(DIR_HOST_TO_CLIENT, seq);
                    if let Ok(ct) = encrypt(&k_h2c, &tx_nonce, host_ver, &reply_hdr) {
                        let mut wire = Vec::with_capacity(HEADER_SIZE + ct.len());
                        wire.extend_from_slice(&reply_hdr);
                        wire.extend_from_slice(&ct);
                        send_reply(&wire);
                    }
                }
            }
        }
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_ENTITLEMENT {
        let now_unix = crate::license::effective_now_unix();
        let verified = parse_entitlement_payload(&payload, now_unix);
        let mut st = lock_shared(shared);
        if let Some(sess) = st.sessions.get_mut(&device_id) {
            match verified {
                Some((expires, flags)) => {
                    sess.peer_is_pro = true;
                    sess.peer_pro_expires = Some(expires);
                    sess.peer_pro_flags = flags;
                }
                None => {
                    sess.peer_is_pro = false;
                    sess.peer_pro_expires = None;
                    sess.peer_pro_flags = 0;
                }
            }
        }
        st.record_packet(&device_id, addr, len);
        st.notify_ui();
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLOCK_SYNC_PING && payload.len() >= 8 {
        let t1 = u64::from_be_bytes([
            payload[0], payload[1], payload[2], payload[3], payload[4], payload[5], payload[6],
            payload[7],
        ]);
        let t2 = host_now_us();
        let reply = {
            let mut st = lock_shared(shared);
            st.ping_packets += 1;
            let res = st.sessions.get_mut(&device_id).map(|sess| {
                sess.clock.record_ping(t1, t2);
                sess.last_ping_at = Some(Instant::now());
                sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
                (sess.h2c_tx_seq, *sess.k_h2c)
            });
            st.record_packet(&device_id, addr, len);
            res
        };
        if let Some((seq, key)) = reply {
            let t3 = host_now_us();
            let mut pong_pt = [0u8; 24];
            pong_pt[0..8].copy_from_slice(&t1.to_be_bytes());
            pong_pt[8..16].copy_from_slice(&t2.to_be_bytes());
            pong_pt[16..24].copy_from_slice(&t3.to_be_bytes());
            let pong_hdr = PacketHeader {
                channel: CH_CONTROL,
                msg_type: MSG_CLOCK_SYNC_PONG,
                flags: FLAG_ENCRYPTED,
                sequence: seq,
                timestamp_us: t3,
                payload_len: 24,
            }
            .encode();
            let nonce_tx = build_nonce(DIR_HOST_TO_CLIENT, seq);
            if let Ok(ct) = encrypt(&key, &nonce_tx, &pong_pt, &pong_hdr) {
                let mut wire = Vec::with_capacity(pong_hdr.len() + ct.len());
                wire.extend_from_slice(&pong_hdr);
                wire.extend_from_slice(&ct);
                send_reply(&wire);
            }
        }
    }
    (true, Some(device_id))
}

fn handle_pake_pairing(
    stream: &mut TcpStream,
    req: &[u8],
    peer: &str,
    shared: &Arc<Mutex<SharedHostState>>,
) {
    // Payload: auth_mode(1) || client_nonce(16) || pA(65) || name_len(2) || name
    if req.len() < HEADER_SIZE + 84 {
        return;
    }
    let auth_mode = req[HEADER_SIZE];
    if auth_mode != 0x00 && auth_mode != 0x01 {
        send_pair_result(stream, 1, &[]);
        return;
    }
    let mut client_nonce = [0u8; 16];
    client_nonce.copy_from_slice(&req[HEADER_SIZE + 1..HEADER_SIZE + 17]);
    let pa_bytes = &req[HEADER_SIZE + 17..HEADER_SIZE + 82];
    let device_name = parse_device_name(&req[HEADER_SIZE + 82..]);

    let is_loopback_usb = peer == "127.0.0.1" || peer == "::1" || peer == "::ffff:127.0.0.1";
    let (secret_bytes, host_id) = {
        let mut st = lock_shared(shared);
        let max_allowed = st.effective_max_players();
        if st.sessions.len() >= usize::from(max_allowed) {
            send_pair_result(stream, PAIR_STATUS_HOST_FULL, &[]);
            if max_allowed == crate::sessions::FREE_MAX_PLAYERS {
                st.push_log(format!(
                    "Rejected pairing from {peer} (P2–P4 multiplayer requires GamePad Pro)"
                ));
            } else {
                st.push_log(format!(
                    "Rejected pairing from {peer} (host full: {max_allowed} players connected)"
                ));
            }
            return;
        }
        if !st.pairing_open && !is_loopback_usb {
            send_pair_result(stream, 3, &[]);
            st.push_log(format!("Rejected pairing from {peer} (pairing window closed)"));
            return;
        }
        if !is_loopback_usb && st.pairing_issued_at.elapsed() > Duration::from_secs(PAIRING_TTL_SECS) {
            st.rotate_pairing_secrets(true, Some("Pairing code expired — rotated PIN/QR"));
            send_pair_result(stream, 1, &[]);
            return;
        }
        if let Err(should_rotate) = st.global_limiter.check_and_count(Instant::now()) {
            if should_rotate {
                st.rotate_pairing_secrets(true, Some("Global pairing limit reached — rotated PIN/QR"));
            } else {
                st.push_log("Pairing globally rate-limited".to_string());
            }
            send_pair_result(stream, 1, &[]);
            return;
        }
        let sec = if auth_mode == 0x01 {
            st.qr_secret.to_vec()
        } else {
            st.pin.as_bytes().to_vec()
        };
        (Zeroizing::new(sec), st.host_id)
    };

    let Ok(w) = derive_spake2_w(&secret_bytes, auth_mode) else {
        send_pair_result(stream, 1, &[]);
        return;
    };
    let Ok((pb_bytes, out_b)) = spake2_host_respond(&w, pa_bytes) else {
        send_pair_result(stream, 1, &[]);
        return;
    };
    let host_nonce: [u8; 16] = rand::random();

    let mut ch_payload = Vec::with_capacity(16 + pb_bytes.len());
    ch_payload.extend_from_slice(&host_nonce);
    ch_payload.extend_from_slice(&pb_bytes);
    let ch_hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_PAIR_CHALLENGE,
        flags: 0,
        sequence: 1,
        timestamp_us: 0,
        payload_len: ch_payload.len() as u16,
    };
    if write_tcp_frame(stream, &ch_hdr.encode(), &ch_payload).is_err() {
        return;
    }

    let Ok(ver) = read_tcp_frame(stream) else { return };
    let Ok(ver_hdr) = PacketHeader::decode(&ver) else { return };
    if ver_hdr.msg_type != MSG_PAIR_VERIFY || ver.len() < HEADER_SIZE + 48 {
        return;
    }
    let mut device_id_bytes = [0u8; 16];
    device_id_bytes.copy_from_slice(&ver[HEADER_SIZE..HEADER_SIZE + 16]);
    let client_mac = &ver[HEADER_SIZE + 16..HEADER_SIZE + 48];

    if out_b.verify_peer_confirmation(client_mac).is_err() {
        send_pair_result(stream, 1, &[]);
        let mut st = lock_shared(shared);
        if st.global_limiter.note_failure(Instant::now()) {
            st.rotate_pairing_secrets(true, Some("Too many wrong pairing codes — rotated PIN/QR"));
        } else {
            st.push_log(format!("Pairing rejected (bad code) from {peer}"));
        }
        return;
    }

    let cb_mac = out_b.confirmation_mac.clone();
    let ke = out_b.into_session_key();
    let root_psk = derive_root_psk(ke.as_bytes(), &client_nonce, &host_nonce, &device_id_bytes);
    let (k_c2h, k_h2c) = derive_directional_keys(&root_psk, &client_nonce, &host_nonce);
    let dev_id_hex = encode_hex(&device_id_bytes);

    {
        let mut st = lock_shared(shared);
        // Capacity re-check under the same lock as activation: two
        // phones pairing concurrently must not both take the last slot.
        let max_allowed = st.effective_max_players();
        if !st.sessions.contains_key(&dev_id_hex)
            && st.sessions.len() >= usize::from(max_allowed)
        {
            send_pair_result(stream, PAIR_STATUS_HOST_FULL, &[]);
            if max_allowed == crate::sessions::FREE_MAX_PLAYERS {
                st.push_log(format!(
                    "Rejected pairing from {peer} (P2–P4 multiplayer requires GamePad Pro)"
                ));
            } else {
                st.push_log(format!(
                    "Rejected pairing from {peer} (host full: {max_allowed} players connected)"
                ));
            }
            return;
        }
        let now = Instant::now();
        let resolved_name = device_name.unwrap_or_else(|| format!("Android ({peer})"));
        st.global_limiter.reset();
        st.trusted_devices.retain(|d| d.device_id != dev_id_hex);
        st.trusted_devices.push(TrustedDeviceRecord {
            device_id: dev_id_hex.clone(),
            name: resolved_name.clone(),
            root_psk_hex: encode_hex(&*root_psk),
            last_ip: peer.to_string(),
        });
        st.save_trusted_store();
        // Close pairing until the user reopens it for the next player
        // (New PIN / Show QR); existing sessions are untouched.
        st.rotate_pairing_secrets(false, None);
        let slot = activate_session_Locked(
            &mut st,
            dev_id_hex.clone(),
            resolved_name.clone(),
            peer.to_string(),
            k_c2h,
            k_h2c,
            now,
        );
        st.save_to_config();
        st.push_log(format!("Paired with {resolved_name} ({peer}) as player {slot}"));
    }

    let mut extra = Vec::with_capacity(16 + cb_mac.len());
    extra.extend_from_slice(&host_id);
    extra.extend_from_slice(&cb_mac);
    send_pair_result(stream, 0, &extra);
}

fn handle_reauth(
    stream: &mut TcpStream,
    req: &[u8],
    peer: &str,
    shared: &Arc<Mutex<SharedHostState>>,
) {
    // Payload: device_id(16) || client_nonce(16) || name_len(2) || name
    // Only count failed/untrusted re-auth attempts against global_limiter so
    // legitimate PSK reconnects (Wi-Fi <-> USB) never lock out the user.
    if req.len() < HEADER_SIZE + 34 {
        return;
    }
    let mut device_id_bytes = [0u8; 16];
    device_id_bytes.copy_from_slice(&req[HEADER_SIZE..HEADER_SIZE + 16]);
    let mut client_nonce = [0u8; 16];
    client_nonce.copy_from_slice(&req[HEADER_SIZE + 16..HEADER_SIZE + 32]);
    let device_name = parse_device_name(&req[HEADER_SIZE + 32..]);
    let dev_id_hex = encode_hex(&device_id_bytes);

    let (root_psk, saved_name, host_id) = {
        let mut st = lock_shared(shared);
        let Some(rec) = st.trusted_devices.iter().find(|d| d.device_id == dev_id_hex).cloned() else {
            if st.global_limiter.check_and_count(Instant::now()).is_err() {
                send_pair_result(stream, 4, &[]);
            } else {
                send_pair_result(stream, 2, &[]);
            }
            return;
        };
        let Some(psk) = decode_hex::<32>(&rec.root_psk_hex) else {
            send_pair_result(stream, 2, &[]);
            return;
        };
        (Zeroizing::new(psk), rec.name, st.host_id)
    };

    let host_nonce: [u8; 16] = rand::random();
    let host_auth = hmac_sha256_3(
        &root_psk,
        b"gamepad-v2-reauth-host",
        &device_id_bytes,
        &client_nonce,
        &host_nonce,
    );
    let mut ch_payload = Vec::with_capacity(48);
    ch_payload.extend_from_slice(&host_nonce);
    ch_payload.extend_from_slice(&host_auth);
    let ch_hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_SESSION_CHALLENGE,
        flags: 0,
        sequence: 1,
        timestamp_us: 0,
        payload_len: ch_payload.len() as u16,
    };
    if write_tcp_frame(stream, &ch_hdr.encode(), &ch_payload).is_err() {
        return;
    }

    let Ok(fin) = read_tcp_frame(stream) else { return };
    let Ok(fin_hdr) = PacketHeader::decode(&fin) else { return };
    if fin_hdr.msg_type != MSG_SESSION_FINISH || fin.len() < HEADER_SIZE + 32 {
        return;
    }
    let client_auth = &fin[HEADER_SIZE..HEADER_SIZE + 32];
    let expected_client = hmac_sha256_3(
        &root_psk,
        b"gamepad-v2-reauth-client",
        &device_id_bytes,
        &client_nonce,
        &host_nonce,
    );
    if !ct_eq(client_auth, &expected_client) {
        let mut st = lock_shared(shared);
        if st.global_limiter.check_and_count(Instant::now()).is_err() {
            send_pair_result(stream, 4, &[]);
        } else {
            send_pair_result(stream, 2, &[]);
        }
        return;
    }

    let (k_c2h, k_h2c) = derive_directional_keys(&root_psk, &client_nonce, &host_nonce);
    {
        let mut st = lock_shared(shared);
        // Full host: only a device that already holds a slot may
        // re-authenticate (it replaces its own session, evicting nobody).
        let max_allowed = st.effective_max_players();
        if !st.sessions.contains_key(&dev_id_hex)
            && st.sessions.len() >= usize::from(max_allowed)
        {
            send_pair_result(stream, PAIR_STATUS_HOST_FULL, &[]);
            if max_allowed == crate::sessions::FREE_MAX_PLAYERS {
                st.push_log(format!(
                    "Rejected reconnect from {peer} (P2–P4 multiplayer requires GamePad Pro)"
                ));
            } else {
                st.push_log(format!(
                    "Rejected reconnect from {peer} (host full: {max_allowed} players connected)"
                ));
            }
            return;
        }
        let now = Instant::now();
        let resolved_name = device_name.unwrap_or(saved_name);
        if let Some(rec) = st.trusted_devices.iter_mut().find(|d| d.device_id == dev_id_hex) {
            rec.last_ip = peer.to_string();
            rec.name = resolved_name.clone();
        }
        st.save_trusted_store();
        let slot = activate_session_Locked(
            &mut st,
            dev_id_hex,
            resolved_name.clone(),
            peer.to_string(),
            k_c2h,
            k_h2c,
            now,
        );
        st.save_to_config();
        st.push_log(format!(
            "Reconnected session with {resolved_name} ({peer}) as player {slot}"
        ));
    }

    let ack = hmac_sha256_3(&root_psk, b"gamepad-v2-reauth-ack", &client_nonce, &host_nonce, &[]);
    let mut extra = Vec::with_capacity(48);
    extra.extend_from_slice(&host_id);
    extra.extend_from_slice(&ack);
    send_pair_result(stream, 0, &extra);
}

/// Insert/replace a session, assigning the lowest free player slot
/// (or keeping the device's existing slot on re-auth). Callers check
/// capacity first; the unwrap_or is a defensive fallback to slot 1
/// that capacity checks make unreachable. Returns the slot.
#[allow(non_snake_case)]
fn activate_session_Locked(
    st: &mut SharedHostState,
    device_id: String,
    device_name: String,
    peer_ip: String,
    k_c2h: Zeroizing<[u8; 32]>,
    k_h2c: Zeroizing<[u8; 32]>,
    now: Instant,
) -> u8 {
    let max_allowed = st.effective_max_players();
    let existing = st.sessions.get(&device_id);
    let slot = crate::sessions::slot_for_connect_with_cap(
        existing.map(|s| s.slot),
        &st.occupied_slots(),
        max_allowed,
    )
    .unwrap_or(1);
    // Re-auth keeps the player's chosen keymap; a new player starts on
    // the host's selected profile.
    let keymap_profile = existing.map(|s| s.keymap_profile).unwrap_or(st.keymap_profile);
    // Re-auth carries entitlement over only while the verified lease
    // behind it is still unexpired; past expiry the peer must present
    // a fresh lease proof.
    let now_unix = crate::license::effective_now_unix();
    let (existing_pro, existing_pro_expires, existing_pro_flags, next_tunnel_gen) = match existing {
        Some(sess) if sess.peer_pro_active_at(now_unix) => (
            true,
            sess.peer_pro_expires,
            sess.peer_pro_flags,
            sess.tunnel_gen.wrapping_add(1),
        ),
        Some(sess) => (false, None, 0, sess.tunnel_gen.wrapping_add(1)),
        None => (false, None, 0, 0),
    };
    if existing.is_some() {
        st.release_player_output(slot);
    }
    st.sessions.insert(
        device_id.clone(),
        ActiveSession {
            device_id,
            device_name,
            peer_ip,
            slot,
            transport: Transport::Udp,
            keymap_profile,
            peer_version: None,
            peer_is_pro: existing_pro,
            peer_pro_expires: existing_pro_expires,
            peer_pro_flags: existing_pro_flags,
            tunnel_gen: next_tunnel_gen,
            k_c2h,
            k_h2c,
            h2c_tx_seq: 0,
            replay: ReplayWindow::default(),
            paired_at: now,
            last_seen: now,
            last_input_at: None,
            last_peer_addr: None,
            last_buttons: 0,
            last_gamepad: GamepadState::default(),
            clock: ClockTracker::default(),
            last_ping_at: None,
        },
    );
    st.decrypt_errors = 0;
    st.timed_out_logged = false;
    st.unpaired_warned = false;
    st.sync_primary_mirror();
    slot
}

fn read_tcp_frame(stream: &mut TcpStream) -> std::io::Result<Vec<u8>> {
    let mut len_buf = [0u8; 4];
    stream.read_exact(&mut len_buf)?;
    let len = decode_tcp_frame_len(len_buf)?;
    let mut buf = vec![0u8; len];
    stream.read_exact(&mut buf)?;
    Ok(buf)
}

fn write_tcp_frame(stream: &mut TcpStream, hdr: &[u8], payload: &[u8]) -> std::io::Result<()> {
    let mut wire = Vec::with_capacity(hdr.len() + payload.len());
    wire.extend_from_slice(hdr);
    wire.extend_from_slice(payload);
    stream.write_all(&encode_tcp_frame(&wire)?)?;
    stream.flush()
}

fn udp_loop(shared: Arc<Mutex<SharedHostState>>) {
    let port = lock_shared(&shared).port;
    let retry_shared = Arc::clone(&shared);
    let sock = match crate::wired::bind_with_retry(
        || UdpSocket::bind(("0.0.0.0", port)),
        |attempt, e, delay| {
            lock_shared(&retry_shared).push_log(format!(
                "UDP bind attempt {attempt} failed ({e}); retrying in {}ms",
                delay.as_millis()
            ));
        },
    ) {
        Ok(s) => s,
        Err(e) => {
            note_bind_failure(&shared, "UDP", port, &e);
            return;
        }
    };
    {
        let bound = sock.local_addr().map(|a| a.port()).unwrap_or(port);
        let mut st = lock_shared(&shared);
        st.bound_udp_port = Some(bound);
        st.push_log(format!("UDP listening on 0.0.0.0:{bound}"));
    }
    sock.set_read_timeout(Some(Duration::from_millis(1200))).ok();
    let mut buf = [0u8; 2048];
    let mut active_timeout = false;

    loop {
        let (has_session, reinit, profile, test_key, want_fast_timeout, new_overrides, injector) = {
            let mut st = lock_shared(&shared);
            let r = st.reinit_injector;
            if r {
                st.reinit_injector = false;
            }
            let tk = st.test_key_requested;
            if tk {
                st.test_key_requested = false;
            }
            let ov = if st.custom_keys_dirty {
                st.custom_keys_dirty = false;
                Some(st.custom_keys.clone())
            } else {
                None
            };
            let recently_active = st
                .sessions
                .values()
                .any(|sess| sess.last_seen.elapsed() < Duration::from_secs(5));
            (
                !st.sessions.is_empty(),
                r,
                st.keymap_profile,
                tk,
                recently_active,
                ov,
                st.injector.clone(),
            )
        };
        if let Some(injector) = &injector {
            if let Ok(mut inj) = injector.lock() {
                if let Some(ov) = &new_overrides {
                    inj.set_overrides(ov);
                }
                if reinit {
                    inj.reset_injector();
                }
                if test_key {
                    let ok = inj.tap_test_key(profile);
                    drop(inj);
                    let mut st = lock_shared(&shared);
                    st.push_log(if ok {
                        format!("Sent test key for {}", profile.label())
                    } else {
                        "Test key blocked (grant Accessibility in System Settings)".to_string()
                    });
                } else if !has_session {
                    inj.release_all();
                }
            }
        }
        if want_fast_timeout != active_timeout {
            active_timeout = want_fast_timeout;
            let ms = if active_timeout { 250 } else { 1500 };
            let _ = sock.set_read_timeout(Some(Duration::from_millis(ms)));
        }
        // Per-player stuck-key guard: a phone silent >2s with buttons
        // held releases only its own keys; its slot is kept (kick from
        // the UI frees it) so a brief Wi-Fi drop doesn't lose the slot.
        {
            let mut st = lock_shared(&shared);
            let stale_slots: Vec<u8> = st
                .sessions
                .values_mut()
                .filter(|sess| {
                    sess.last_buttons != 0
                        && sess
                            .last_input_at
                            .is_some_and(|t| t.elapsed() > Duration::from_secs(2))
                })
                .map(|sess| {
                    sess.last_buttons = 0;
                    sess.last_gamepad = GamepadState::default();
                    sess.slot
                })
                .collect();
            if !stale_slots.is_empty() {
                for slot in stale_slots {
                    st.release_player_output(slot);
                }
                st.sync_primary_mirror();
                st.notify_ui();
            }
        }

        let Ok((len, addr)) = sock.recv_from(&mut buf) else {
            continue;
        };
        if len < HEADER_SIZE + 16 {
            continue;
        }
        process_encrypted_packet(&buf[..len], addr, Transport::Udp, &shared, |reply| {
            let _ = sock.send_to(reply, addr);
        });
    }
}

/// Tell every connected phone the host is going away (app exit /
/// Disconnect all). Each session gets its own encrypted notice.
pub fn send_disconnect_notice(shared: &Arc<Mutex<SharedHostState>>) {
    let targets: Vec<(SocketAddr, u64, [u8; 32])> = {
        let mut st = lock_shared(shared);
        st.sessions
            .values_mut()
            .filter_map(|sess| {
                let addr = sess.last_peer_addr?;
                sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
                Some((addr, sess.h2c_tx_seq, *sess.k_h2c))
            })
            .collect()
    };
    for (addr, seq, key) in targets {
        send_disconnect_wire(addr, seq, &key);
    }
}

/// Tell one phone it was kicked (UI per-device disconnect).
pub fn send_disconnect_notice_to(shared: &Arc<Mutex<SharedHostState>>, device_id: &str) {
    let target = {
        let mut st = lock_shared(shared);
        st.sessions.get_mut(device_id).and_then(|sess| {
            let addr = sess.last_peer_addr?;
            sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
            Some((addr, sess.h2c_tx_seq, *sess.k_h2c))
        })
    };
    if let Some((addr, seq, key)) = target {
        send_disconnect_wire(addr, seq, &key);
    }
}

fn send_disconnect_wire(addr: SocketAddr, seq: u64, key: &[u8; 32]) {
    let Ok(sock) = UdpSocket::bind("0.0.0.0:0") else { return };
    let hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_DISCONNECT,
        flags: FLAG_ENCRYPTED,
        sequence: seq,
        timestamp_us: 0,
        payload_len: 0,
    }
    .encode();
    let nonce = build_nonce(DIR_HOST_TO_CLIENT, seq);
    if let Ok(ct) = encrypt(key, &nonce, &[], &hdr) {
        let mut wire = Vec::with_capacity(hdr.len() + ct.len());
        wire.extend_from_slice(&hdr);
        wire.extend_from_slice(&ct);
        for _ in 0..3 {
            let _ = sock.send_to(&wire, addr);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn global_rate_limiter_locks_across_all_ips() {
        let mut lim = GlobalPairLimiter::default();
        let now = Instant::now();
        for _ in 0..5 {
            assert!(lim.check_and_count(now).is_ok());
        }
        assert!(lim.check_and_count(now).is_err());
        assert!(lim.check_and_count(now).is_err());
    }

    fn test_session(st: &mut SharedHostState, device_id: &str, name: &str) -> u8 {
        activate_session_Locked(
            st,
            device_id.to_string(),
            name.to_string(),
            "10.0.0.5".to_string(),
            Zeroizing::new([9u8; 32]),
            Zeroizing::new([8u8; 32]),
            Instant::now(),
        )
    }

    fn grant_pro(st: &mut SharedHostState, device_id: &str, expires_unix: i64) {
        let sess = st.sessions.get_mut(device_id).unwrap();
        sess.peer_is_pro = true;
        sess.peer_pro_expires = Some(expires_unix);
        sess.peer_pro_flags = 0x0F;
    }

    fn future_unix() -> i64 {
        crate::license::current_epoch_secs() as i64 + 3600
    }

    /// Send one encrypted control packet as the test session
    /// (k_c2h = [9; 32], see test_session) through the real router.
    fn send_control(
        shared: &Arc<Mutex<SharedHostState>>,
        seq: u64,
        msg_type: u8,
        payload: &[u8],
    ) {
        let hdr = PacketHeader {
            channel: CH_CONTROL,
            msg_type,
            flags: FLAG_ENCRYPTED,
            sequence: seq,
            timestamp_us: 0,
            payload_len: payload.len() as u16,
        }
        .encode();
        let nonce = build_nonce(DIR_CLIENT_TO_HOST, seq);
        let ct = encrypt(&[9u8; 32], &nonce, payload, &hdr).unwrap();
        let mut wire = Vec::with_capacity(hdr.len() + ct.len());
        wire.extend_from_slice(&hdr);
        wire.extend_from_slice(&ct);
        let addr: SocketAddr = "10.0.0.5:47890".parse().unwrap();
        let (keep_going, device_id) =
            process_encrypted_packet(&wire, addr, Transport::Udp, shared, |_| {});
        assert!(keep_going);
        assert_eq!(device_id.as_deref(), Some("a"));
    }

    #[test]
    fn disconnect_and_revoke_clear_session_keys() {
        let mut st = SharedHostState::new(47890);
        st.trusted_devices.push(TrustedDeviceRecord {
            device_id: "dev1".into(),
            name: "Pixel".into(),
            root_psk_hex: "00".repeat(32),
            last_ip: "10.0.0.5".into(),
        });
        assert_eq!(test_session(&mut st, "dev1", "Pixel"), 1);
        st.sessions.get_mut("dev1").unwrap().last_buttons = 0b11;
        st.sync_primary_mirror();
        assert_eq!(st.last_buttons, 0b11);

        st.revoke_device("dev1");

        assert!(st.sessions.is_empty());
        assert!(st.trusted_devices.is_empty());
        assert!(st.connected_peer.is_none());
        assert!(st.connected_device_id.is_none());
        assert_eq!(st.last_buttons, 0);
    }

    #[test]
    fn free_tier_caps_multiplayer_to_p1_only() {
        let mut st = SharedHostState::new(47890);
        assert_eq!(st.effective_max_players(), crate::sessions::FREE_MAX_PLAYERS);
        assert_eq!(test_session(&mut st, "a", "A"), 1);
        assert_eq!(st.effective_max_players(), 1);
        // A verified, unexpired lease on P1 unlocks P1-P4 multiplayer
        grant_pro(&mut st, "a", future_unix());
        assert_eq!(st.effective_max_players(), crate::sessions::MAX_PLAYERS);
        // Re-auth of P1 preserves entitlement while the lease is valid
        assert_eq!(test_session(&mut st, "a", "A"), 1);
        assert_eq!(st.effective_max_players(), crate::sessions::MAX_PLAYERS);
        // Once the lease expiry passes it no longer counts, and
        // re-auth does not carry it over.
        grant_pro(&mut st, "a", 1);
        assert!(!st.any_peer_pro());
        assert_eq!(st.effective_max_players(), 1);
        assert_eq!(test_session(&mut st, "a", "A"), 1);
        assert!(!st.sessions["a"].peer_is_pro);
        assert_eq!(st.sessions["a"].peer_pro_expires, None);
        assert_eq!(st.effective_max_players(), 1);
    }

    #[test]
    fn version_info_tag_alone_does_not_grant_entitlement() {
        let shared = Arc::new(Mutex::new(SharedHostState::new(47890)));
        {
            let mut st = lock_shared(&shared);
            assert_eq!(test_session(&mut st, "a", "A"), 1);
        }
        send_control(&shared, 1, MSG_VERSION_INFO, b"0.91|pro");
        {
            let st = lock_shared(&shared);
            assert_eq!(st.sessions["a"].peer_version.as_deref(), Some("0.91"));
            assert!(!st.sessions["a"].peer_is_pro);
            assert_eq!(st.sessions["a"].peer_pro_expires, None);
            assert!(!st.any_peer_pro());
            assert_eq!(st.effective_max_players(), 1);
        }
        // Version info also does not clear a verified entitlement.
        {
            let mut st = lock_shared(&shared);
            grant_pro(&mut st, "a", future_unix());
        }
        send_control(&shared, 2, MSG_VERSION_INFO, b"0.91");
        let st = lock_shared(&shared);
        assert!(st.any_peer_pro());
        assert_eq!(st.effective_max_players(), crate::sessions::MAX_PLAYERS);
    }

    #[test]
    fn invalid_entitlement_payload_does_not_grant_and_clears() {
        let shared = Arc::new(Mutex::new(SharedHostState::new(47890)));
        {
            let mut st = lock_shared(&shared);
            assert_eq!(test_session(&mut st, "a", "A"), 1);
            grant_pro(&mut st, "a", future_unix());
            assert!(st.any_peer_pro());
        }
        // Well-formed shape, but the signature does not verify
        // against the compiled-in key (here: an expired lease with a
        // zero signature; validly signed expired leases are covered
        // in license::tests).
        let expired = format!(
            "LEASE1|112233445566|android-testdevice|active|1|0f\n{}",
            "00".repeat(64)
        );
        send_control(&shared, 1, MSG_ENTITLEMENT, expired.as_bytes());
        {
            let st = lock_shared(&shared);
            assert!(!st.sessions["a"].peer_is_pro);
            assert_eq!(st.sessions["a"].peer_pro_expires, None);
            assert_eq!(st.effective_max_players(), 1);
        }
        // Empty and oversized payloads likewise grant nothing.
        send_control(&shared, 2, MSG_ENTITLEMENT, b"");
        send_control(&shared, 3, MSG_ENTITLEMENT, &vec![b'x'; MAX_ENTITLEMENT_BYTES + 1]);
        send_control(&shared, 4, MSG_ENTITLEMENT, b"pro");
        let st = lock_shared(&shared);
        assert!(!st.any_peer_pro());
        assert_eq!(st.effective_max_players(), 1);
    }

    #[test]
    fn sessions_get_slots_and_disconnect_frees_only_that_slot() {
        let mut st = SharedHostState::new(47890);
        assert_eq!(test_session(&mut st, "a", "A"), 1);
        // Enable Pro on P1 so P2-P4 multiplayer slots are unlocked
        grant_pro(&mut st, "a", future_unix());
        assert_eq!(test_session(&mut st, "b", "B"), 2);
        assert_eq!(test_session(&mut st, "c", "C"), 3);
        assert_eq!(test_session(&mut st, "d", "D"), 4);
        assert_eq!(st.sessions.len(), 4);
        // Primary mirror is player 1.
        assert_eq!(st.connected_device_id.as_deref(), Some("a"));

        // Player 2 leaves: others keep slots, gap is refilled next.
        assert_eq!(st.disconnect_device("b", "bye"), Some(2));
        assert_eq!(st.sessions["a"].slot, 1);
        assert_eq!(st.sessions["c"].slot, 3);
        assert_eq!(test_session(&mut st, "e", "E"), 2);

        // Re-auth of an existing device keeps its slot, evicts nobody.
        assert_eq!(test_session(&mut st, "c", "C"), 3);
        assert_eq!(st.sessions.len(), 4);

        // Revoking one device leaves the rest connected.
        st.trusted_devices.push(TrustedDeviceRecord {
            device_id: "a".into(),
            name: "A".into(),
            root_psk_hex: "00".repeat(32),
            last_ip: "10.0.0.5".into(),
        });
        st.revoke_device("a");
        assert_eq!(st.sessions.len(), 3);
        assert_eq!(st.connected_device_id.as_deref(), Some("e")); // slot 2 now primary

        let snaps = st.device_snapshots();
        assert_eq!(
            snaps.iter().map(|d| d.slot).collect::<Vec<_>>(),
            vec![2, 3, 4]
        );
    }

    #[test]
    fn diagnostics_has_usb_state_and_no_secrets() {
        let mut st = SharedHostState::new(47890);
        st.set_usb_status(
            UsbStatus::TetherReady,
            "USB: tethering ready (RNDIS 192.168.42.55)".to_string(),
        );
        let text = build_diagnostics_text(
            &st,
            &[("RNDIS".to_string(), "192.168.42.55".parse().unwrap())],
        );
        assert!(text.contains("USB: tethering ready"));
        assert!(text.contains("RNDIS: 192.168.42.55"));
        assert!(!text.contains("secret="));
        assert!(!text.contains(&encode_hex(&st.qr_secret)));
    }

    #[test]
    fn tcp_framing_round_trip_and_rejects_oversize() {
        // 4-byte BE length prefix, handshake and USB session frames alike.
        let wire = vec![0xABu8; HEADER_SIZE + 16];
        let framed = encode_tcp_frame(&wire).unwrap();
        assert_eq!(&framed[..4], &(wire.len() as u32).to_be_bytes());
        let len = decode_tcp_frame_len(framed[..4].try_into().unwrap()).unwrap();
        assert_eq!(len, wire.len());
        assert_eq!(&framed[4..], &wire[..]);

        assert!(encode_tcp_frame(&vec![0u8; 65537]).is_err());
        assert!(decode_tcp_frame_len(65537u32.to_be_bytes()).is_err());
        assert!(decode_tcp_frame_len(0u32.to_be_bytes()).is_err());
        assert!(decode_tcp_frame_len(((HEADER_SIZE - 1) as u32).to_be_bytes()).is_err());
    }

    #[test]
    fn qr_uri_carries_v2_secret_and_never_pin() {
        let st = SharedHostState::new(47890);
        let uri = st.qr_uri();
        assert!(uri.contains("v=2"));
        assert!(uri.contains("secret="));
        assert!(!uri.contains("pin="));
        assert!(!uri.contains(&st.pin));
    }
}
