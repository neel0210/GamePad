use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{IpAddr, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::thread;
use std::time::{Duration, Instant};

use rand::Rng;
use zeroize::Zeroizing;

use crate::config::{
    decode_hex, encode_hex, save_trusted_devices, HostConfig, TrustedDeviceRecord,
};
use crate::crypto::{
    build_nonce, ct_eq, decrypt, derive_directional_keys, derive_root_psk, derive_spake2_w,
    encrypt, hmac_sha256_3, spake2_host_respond, DIR_CLIENT_TO_HOST, DIR_HOST_TO_CLIENT,
};
use crate::input::{compose_effective_buttons_for_profile, InputInjector, KeymapProfile, MouseInput};
use crate::protocol::{
    GamepadState, PacketHeader, ReplayWindow, CH_CONTROL, CH_INPUT, FLAG_ENCRYPTED, HEADER_SIZE,
    INPUT_GAMEPAD_STATE, INPUT_MOUSE_EVENT, MSG_CLIPBOARD_SYNC, MSG_CLOCK_SYNC_PING,
    MSG_CLOCK_SYNC_PONG, MSG_DISCONNECT, MSG_PAIR_CHALLENGE, MSG_PAIR_REQUEST, MSG_PAIR_RESULT,
    MSG_PAIR_VERIFY, MSG_SESSION_CHALLENGE, MSG_SESSION_FINISH, MSG_SESSION_HELLO,
    MSG_VERSION_INFO,
};

const PAIRING_TTL_SECS: u64 = 300;
/// Failed verifications allowed in one pairing opening before pairing
/// closes (and the global pairing limiter locks out) until reopened.
const MAX_PAIR_FAILURES_PER_OPENING: usize = 5;
const MAX_PAIR_FAILURES_PER_IP: usize = 5;
const MAX_REAUTH_FAILURES_PER_IP: usize = 5;
/// Generous: reauth failures must not let an unauthenticated sender block
/// known devices; the per-IP budget is the tight one.
const MAX_REAUTH_FAILURES_GLOBAL: usize = 50;
const AUTH_FAILURE_WINDOW_SECS: u64 = 120;
/// Escalating lockout ladder: 30s -> 5m -> 1h (level resets on success).
const LOCKOUT_LADDER_SECS: [u64; 3] = [30, 300, 3600];
const MAX_CONCURRENT_TCP: usize = 4;
const MAX_CLIPBOARD_BYTES: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionStatus {
    Waiting,
    Connected,
    Stale,
    Disconnected,
}

pub struct ActiveSession {
    pub device_id: String,
    pub device_name: String,
    pub peer_ip: String,
    pub k_c2h: Zeroizing<[u8; 32]>,
    pub k_h2c: Zeroizing<[u8; 32]>,
    pub h2c_tx_seq: u64,
    pub replay: ReplayWindow,
}

/// Failure-only rate limiter. Requests are never counted at arrival —
/// only failed verifications — so unauthenticated request volume alone
/// cannot rotate secrets or lock out legitimate devices. Pairing and
/// reauth use separate instances, each with a global and a per-IP budget.
#[derive(Debug, Default)]
pub struct FailureLimiter {
    failures: Vec<Instant>,
    locked_until: Option<Instant>,
    lockout_level: usize,
}

impl FailureLimiter {
    pub fn is_locked(&mut self, now: Instant) -> bool {
        match self.locked_until {
            Some(until) if now < until => true,
            Some(_) => {
                self.locked_until = None;
                false
            }
            None => false,
        }
    }

    /// Record one failed verification. Returns true when this failure
    /// exhausts `budget` and starts an escalating lockout.
    pub fn note_failure(&mut self, now: Instant, budget: usize) -> bool {
        let cutoff = Duration::from_secs(AUTH_FAILURE_WINDOW_SECS);
        self.failures
            .retain(|&t| now.saturating_duration_since(t) < cutoff);
        self.failures.push(now);
        if self.failures.len() >= budget {
            let secs = LOCKOUT_LADDER_SECS[self.lockout_level.min(LOCKOUT_LADDER_SECS.len() - 1)];
            self.lockout_level = self.lockout_level.saturating_add(1);
            self.locked_until = Some(now + Duration::from_secs(secs));
            self.failures.clear();
            return true;
        }
        false
    }

    pub fn reset(&mut self) {
        self.failures.clear();
        self.locked_until = None;
        self.lockout_level = 0;
    }
}

fn ip_limiter_locked(map: &mut HashMap<String, FailureLimiter>, ip: &str, now: Instant) -> bool {
    map.get_mut(ip).is_some_and(|l| l.is_locked(now))
}

fn note_ip_failure(
    map: &mut HashMap<String, FailureLimiter>,
    ip: &str,
    now: Instant,
    budget: usize,
) {
    if map.len() > 512 {
        map.retain(|_, l| l.is_locked(now));
    }
    map.entry(ip.to_string())
        .or_default()
        .note_failure(now, budget);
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
    pub session: Option<ActiveSession>,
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
    pub pairing_limiter: FailureLimiter,
    pub pairing_failures_by_ip: HashMap<String, FailureLimiter>,
    pub pairing_opening_failures: usize,
    pub reauth_limiter: FailureLimiter,
    pub reauth_failures_by_ip: HashMap<String, FailureLimiter>,
    pub latest_clipboard: Option<String>,
    pub clipboard_seq: u64,
    pub logs: Vec<String>,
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
            pairing_open: false,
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
            session: None,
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
            pairing_limiter: FailureLimiter::default(),
            pairing_failures_by_ip: HashMap::new(),
            pairing_opening_failures: 0,
            reauth_limiter: FailureLimiter::default(),
            reauth_failures_by_ip: HashMap::new(),
            latest_clipboard: None,
            clipboard_seq: 0,
            logs: vec![init_log],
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
        if open {
            self.pairing_opening_failures = 0;
        }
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
        if self.session.is_none() || self.connected_peer.is_none() {
            return ConnectionStatus::Waiting;
        }
        match self.last_seen {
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
            custom_keys: crate::config::format_profile_overrides(&self.profile_overrides),
            host_id_hex: encode_hex(&self.host_id),
            last_peer_ip: self.connected_peer.clone().unwrap_or_default(),
            last_device_name: self.connected_device_name.clone().unwrap_or_default(),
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

    pub fn record_packet(&mut self, addr: SocketAddr, len: usize) {
        let now = Instant::now();
        let peer_ip = addr.ip().to_string();
        let peer_port = addr.port();
        self.packet_count += 1;
        self.bytes_received += len as u64;
        self.last_seen = Some(now);
        self.last_peer_addr = Some(addr);
        if peer_port > 0 {
            self.connected_port = Some(peer_port);
        }
        if self.paired_at.is_none() {
            self.paired_at = Some(now);
        }
        if self.timed_out_logged {
            self.timed_out_logged = false;
            self.push_log(format!("Connection resumed from {peer_ip}"));
        }
        self.notify_ui_throttled();
    }

    pub fn disconnect_session(&mut self, reason: &str) {
        self.session = None;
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
        // Rotate pairing secrets and stay closed: pairing reopens only
        // from an explicit UI action, never on disconnect/revoke.
        self.rotate_pairing_secrets(false, None);
        self.push_log(reason.to_string());
    }

    pub fn revoke_device(&mut self, device_id: &str) {
        self.trusted_devices.retain(|d| d.device_id != device_id);
        self.save_trusted_store();
        let active_matches = self
            .session
            .as_ref()
            .is_some_and(|s| s.device_id == device_id);
        if active_matches || self.connected_device_id.as_deref() == Some(device_id) {
            self.disconnect_session("Revoked paired device");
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

    pub fn wake_udp(&self) {
        if let Ok(sock) = UdpSocket::bind("127.0.0.1:0") {
            let _ = sock.send_to(&[], ("127.0.0.1", self.port));
        }
    }
}

/// The host only ever serves the local network: reject TCP/UDP sources
/// that are not private, link-local, or loopback before any parsing,
/// decryption, or rate-limit accounting.
pub fn is_private_or_loopback_source(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => {
            let o = v4.octets();
            v4.is_loopback()
                || o[0] == 10
                || (o[0] == 172 && (16..=31).contains(&o[1]))
                || (o[0] == 192 && o[1] == 168)
                || (o[0] == 169 && o[1] == 254)
        }
        IpAddr::V6(v6) => {
            if let Some(v4) = v6.to_ipv4_mapped() {
                return is_private_or_loopback_source(IpAddr::V4(v4));
            }
            let seg = v6.segments();
            v6.is_loopback()
                || (seg[0] & 0xfe00) == 0xfc00 // unique-local fc00::/7
                || (seg[0] & 0xffc0) == 0xfe80 // link-local fe80::/10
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
    let port = lock_shared(&shared).port;
    let usb_shared = Arc::clone(&shared);
    thread::spawn(move || {
        let mut bridged_logged = false;
        loop {
            let connected = lock_shared(&usb_shared).session.is_some();
            if !connected {
                match setup_adb_usb_bridge(port) {
                    Ok(msg) => {
                        if !bridged_logged {
                            bridged_logged = true;
                            lock_shared(&usb_shared).push_log(msg);
                        }
                    }
                    Err(_) => {
                        bridged_logged = false;
                    }
                }
            }
            thread::sleep(Duration::from_secs(5));
        }
    });

    let tcp_shared = Arc::clone(&shared);
    thread::spawn(move || tcp_loop(tcp_shared));

    let udp_shared = Arc::clone(&shared);
    thread::spawn(move || udp_loop(udp_shared));
}

pub fn setup_adb_usb_bridge(port: u16) -> Result<String, String> {
    let mut candidates: Vec<std::path::PathBuf> = vec![std::path::PathBuf::from("adb")];
    #[cfg(target_os = "macos")]
    {
        candidates.push(std::path::PathBuf::from("/opt/homebrew/bin/adb"));
        candidates.push(std::path::PathBuf::from("/usr/local/bin/adb"));
        if let Ok(home) = std::env::var("HOME") {
            candidates.push(std::path::PathBuf::from(home).join("Library/Android/sdk/platform-tools/adb"));
        }
    }
    #[cfg(target_os = "windows")]
    {
        if let Ok(local) = std::env::var("LOCALAPPDATA") {
            candidates.push(std::path::PathBuf::from(local).join("Android\\Sdk\\platform-tools\\adb.exe"));
        }
    }
    let spec = format!("tcp:{port}");
    for adb in candidates {
        let mut cmd = std::process::Command::new(&adb);
        cmd.args(["reverse", &spec, &spec]);
        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            cmd.creation_flags(0x0800_0000);
        }
        if let Ok(out) = cmd.output() {
            if out.status.success() {
                return Ok(format!("USB ADB tunnel ready (127.0.0.1:{port})"));
            }
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            return Err(if err.is_empty() {
                "No USB Android device detected (enable USB debugging)".to_string()
            } else {
                format!("ADB reverse failed: {err}")
            });
        }
    }
    Err("adb not found (install Android Platform Tools for USB mode)".to_string())
}

fn tcp_loop(shared: Arc<Mutex<SharedHostState>>) {
    let port = lock_shared(&shared).port;
    let listener = match TcpListener::bind(("0.0.0.0", port)) {
        Ok(l) => l,
        Err(e) => {
            lock_shared(&shared).push_log(format!("TCP bind error: {e}"));
            return;
        }
    };
    let active_conns = Arc::new(AtomicUsize::new(0));
    for res in listener.incoming() {
        let stream = match res {
            Ok(s) => s,
            Err(_) => {
                thread::sleep(Duration::from_millis(50));
                continue;
            }
        };
        match stream.peer_addr() {
            Ok(addr) if is_private_or_loopback_source(addr.ip()) => {}
            _ => {
                drop(stream);
                continue;
            }
        }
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

fn write_tcp_raw(stream: &mut TcpStream, wire: &[u8]) -> std::io::Result<()> {
    let len = wire.len();
    if len > 4096 {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "frame too large",
        ));
    }
    stream.write_all(&(len as u16).to_be_bytes())?;
    stream.write_all(wire)?;
    stream.flush()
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

    let start_instant = Instant::now();
    let mut injector = InputInjector::new();
    let mut cur_frame = first_frame;

    loop {
        let (has_session, inj_enabled, profile, clip_enabled, overrides) = {
            let st = lock_shared(shared);
            (
                st.session.is_some(),
                st.injection_enabled,
                st.keymap_profile,
                st.clipboard_sync,
                st.custom_keys.clone(),
            )
        };
        if !has_session {
            break;
        }
        injector.set_overrides(&overrides);

        let keep_going = process_encrypted_packet(
            &cur_frame,
            peer_addr,
            shared,
            &mut injector,
            inj_enabled,
            profile,
            clip_enabled,
            &start_instant,
            |reply| {
                let _ = write_tcp_raw(&mut stream, reply);
            },
        );
        if !keep_going {
            break;
        }
        match read_tcp_frame(&mut stream) {
            Ok(next) => cur_frame = next,
            Err(_) => break,
        }
    }
    injector.release_all();
}

#[allow(clippy::too_many_arguments)]
fn process_encrypted_packet<F: FnMut(&[u8])>(
    buf: &[u8],
    addr: SocketAddr,
    shared: &Arc<Mutex<SharedHostState>>,
    injector: &mut InputInjector,
    inj_enabled: bool,
    profile: KeymapProfile,
    clip_enabled: bool,
    start_instant: &Instant,
    mut send_reply: F,
) -> bool {
    let len = buf.len();
    if len < HEADER_SIZE + 16 {
        return true;
    }
    let Ok(hdr) = PacketHeader::decode(buf) else { return true };
    if (hdr.flags & FLAG_ENCRYPTED) == 0 || usize::from(hdr.payload_len) != len - HEADER_SIZE - 16 {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        st.notify_ui();
        return true;
    }
    let peer_ip = addr.ip().to_string();
    let (k_c2h, expected_ip) = {
        let mut st = lock_shared(shared);
        if let Some(sess) = st.session.as_ref() {
            (Zeroizing::new(*sess.k_c2h), sess.peer_ip.clone())
        } else {
            st.decrypt_errors += 1;
            return false;
        }
    };
    if peer_ip != expected_ip && !addr.ip().is_loopback() {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        st.notify_ui();
        return true;
    }
    let nonce = build_nonce(DIR_CLIENT_TO_HOST, hdr.sequence);
    let Ok(payload) = decrypt(&k_c2h, &nonce, &buf[HEADER_SIZE..len], &buf[..HEADER_SIZE]) else {
        let mut st = lock_shared(shared);
        st.decrypt_errors += 1;
        st.notify_ui();
        return true;
    };
    {
        let mut st = lock_shared(shared);
        let accepted = st
            .session
            .as_mut()
            .is_some_and(|sess| sess.replay.check_and_accept(hdr.sequence));
        if !accepted {
            st.decrypt_errors += 1;
            st.notify_ui();
            return true;
        }
    }

    if hdr.channel == CH_INPUT {
        if hdr.msg_type == INPUT_GAMEPAD_STATE {
            if let Ok(gp) = GamepadState::decode(&payload) {
                injector.apply_gamepad_state(gp, inj_enabled, profile);
                let mut st = lock_shared(shared);
                st.last_buttons = compose_effective_buttons_for_profile(gp, profile);
                st.last_gamepad = gp;
                st.last_input_at = Some(Instant::now());
                st.input_packets += 1;
                st.record_packet(addr, len);
            }
        } else if hdr.msg_type == INPUT_MOUSE_EVENT && payload.len() >= 10 {
            let dx = i16::from_be_bytes([payload[2], payload[3]]);
            let dy = i16::from_be_bytes([payload[4], payload[5]]);
            let scroll_x = i16::from_be_bytes([payload[6], payload[7]]);
            let scroll_y = i16::from_be_bytes([payload[8], payload[9]]);
            injector.apply_mouse(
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
            let mut st = lock_shared(shared);
            st.mouse_packets += 1;
            st.input_packets += 1;
            st.last_mouse_dx = dx;
            st.last_mouse_dy = dy;
            st.last_mouse_at = Some(Instant::now());
            st.record_packet(addr, len);
        }
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_DISCONNECT {
        injector.apply_gamepad_state(GamepadState::default(), false, profile);
        injector.release_all();
        lock_shared(shared).disconnect_session("Remote device disconnected");
        return false;
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLIPBOARD_SYNC && !payload.is_empty() {
        if clip_enabled && payload.len() <= MAX_CLIPBOARD_BYTES {
            if let Ok(text) = std::str::from_utf8(&payload) {
                let mut st = lock_shared(shared);
                st.clipboard_seq += 1;
                st.latest_clipboard = Some(text.to_string());
                st.record_packet(addr, len);
                st.push_log(format!("Synced {} chars to clipboard", text.len()));
            }
        }
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_VERSION_INFO && !payload.is_empty() && payload.len() <= 32 {
        if let Ok(ver_str) = std::str::from_utf8(&payload) {
            let clean = ver_str.trim().to_string();
            if !clean.is_empty() {
                let (k_h2c_opt, seq_opt) = {
                    let mut st = lock_shared(shared);
                    st.peer_version = Some(clean);
                    let res = if let Some(sess) = st.session.as_mut() {
                        sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
                        (Some(*sess.k_h2c), Some(sess.h2c_tx_seq))
                    } else {
                        (None, None)
                    };
                    st.notify_ui();
                    res
                };
                if let (Some(k_h2c), Some(seq)) = (k_h2c_opt, seq_opt) {
                    let host_ver = crate::updater::current_app_version().as_bytes();
                    let ts = start_instant.elapsed().as_micros() as u64;
                    let reply_hdr = PacketHeader {
                        channel: CH_CONTROL,
                        msg_type: MSG_VERSION_INFO,
                        flags: FLAG_ENCRYPTED,
                        sequence: seq,
                        timestamp_us: ts,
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
    } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLOCK_SYNC_PING && payload.len() >= 8 {
        let t1 = u64::from_be_bytes([
            payload[0], payload[1], payload[2], payload[3], payload[4], payload[5], payload[6],
            payload[7],
        ]);
        let t2 = start_instant.elapsed().as_micros() as u64;
        let t3 = start_instant.elapsed().as_micros() as u64;
        let (seq, key) = {
            let mut st = lock_shared(shared);
            st.ping_packets += 1;
            st.record_packet(addr, len);
            let Some(sess) = st.session.as_mut() else { return false };
            sess.h2c_tx_seq += 1;
            (sess.h2c_tx_seq, *sess.k_h2c)
        };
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
    true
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
        if !st.pairing_open && !is_loopback_usb {
            send_pair_result(stream, 3, &[]);
            st.push_log(format!("Rejected pairing from {peer} (pairing window closed)"));
            return;
        }
        if !is_loopback_usb && st.pairing_issued_at.elapsed() > Duration::from_secs(PAIRING_TTL_SECS) {
            st.rotate_pairing_secrets(false, Some("Pairing code expired — pairing closed, rotated PIN/QR"));
            send_pair_result(stream, 1, &[]);
            return;
        }
        let now = Instant::now();
        if !is_loopback_usb
            && (st.pairing_limiter.is_locked(now)
                || ip_limiter_locked(&mut st.pairing_failures_by_ip, peer, now))
        {
            st.push_log(format!("Pairing rate-limited for {peer}"));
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
        let now = Instant::now();
        st.pairing_opening_failures += 1;
        let opening_exhausted =
            st.pairing_opening_failures >= MAX_PAIR_FAILURES_PER_OPENING;
        st.pairing_limiter
            .note_failure(now, MAX_PAIR_FAILURES_PER_OPENING);
        note_ip_failure(
            &mut st.pairing_failures_by_ip,
            peer,
            now,
            MAX_PAIR_FAILURES_PER_IP,
        );
        if opening_exhausted {
            st.rotate_pairing_secrets(false, Some("Too many wrong pairing codes — pairing closed, rotated PIN/QR"));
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
        let now = Instant::now();
        let resolved_name = device_name.unwrap_or_else(|| format!("Android ({peer})"));
        st.pairing_limiter.reset();
        st.pairing_failures_by_ip.remove(peer);
        st.pairing_opening_failures = 0;
        st.trusted_devices.retain(|d| d.device_id != dev_id_hex);
        st.trusted_devices.push(TrustedDeviceRecord {
            device_id: dev_id_hex.clone(),
            name: resolved_name.clone(),
            root_psk_hex: encode_hex(&*root_psk),
            last_ip: peer.to_string(),
        });
        st.save_trusted_store();
        st.rotate_pairing_secrets(false, None);
        activate_session_Locked(
            &mut st,
            ActiveSession {
                device_id: dev_id_hex.clone(),
                device_name: resolved_name.clone(),
                peer_ip: peer.to_string(),
                k_c2h,
                k_h2c,
                h2c_tx_seq: 0,
                replay: ReplayWindow::default(),
            },
            now,
        );
        st.save_to_config();
        st.push_log(format!("Paired with {resolved_name} ({peer})"));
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
    {
        let mut st = lock_shared(shared);
        let now = Instant::now();
        if st.reauth_limiter.is_locked(now)
            || ip_limiter_locked(&mut st.reauth_failures_by_ip, peer, now)
        {
            st.push_log(format!("Re-auth rate-limited for {peer}"));
            send_pair_result(stream, 4, &[]);
            return;
        }
    }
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
        let st = lock_shared(shared);
        let Some(rec) = st.trusted_devices.iter().find(|d| d.device_id == dev_id_hex) else {
            drop(st);
            let mut st = lock_shared(shared);
            note_ip_failure(
                &mut st.reauth_failures_by_ip,
                peer,
                Instant::now(),
                MAX_REAUTH_FAILURES_PER_IP,
            );
            send_pair_result(stream, 2, &[]);
            return;
        };
        let Some(psk) = decode_hex::<32>(&rec.root_psk_hex) else {
            send_pair_result(stream, 2, &[]);
            return;
        };
        (Zeroizing::new(psk), rec.name.clone(), st.host_id)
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
        let now = Instant::now();
        st.reauth_limiter
            .note_failure(now, MAX_REAUTH_FAILURES_GLOBAL);
        note_ip_failure(
            &mut st.reauth_failures_by_ip,
            peer,
            now,
            MAX_REAUTH_FAILURES_PER_IP,
        );
        drop(st);
        send_pair_result(stream, 2, &[]);
        return;
    }

    let (k_c2h, k_h2c) = derive_directional_keys(&root_psk, &client_nonce, &host_nonce);
    {
        let mut st = lock_shared(shared);
        let now = Instant::now();
        let resolved_name = device_name.unwrap_or(saved_name);
        if let Some(rec) = st.trusted_devices.iter_mut().find(|d| d.device_id == dev_id_hex) {
            rec.last_ip = peer.to_string();
            rec.name = resolved_name.clone();
        }
        st.save_trusted_store();
        st.reauth_failures_by_ip.remove(peer);
        st.pairing_open = false;
        activate_session_Locked(
            &mut st,
            ActiveSession {
                device_id: dev_id_hex,
                device_name: resolved_name.clone(),
                peer_ip: peer.to_string(),
                k_c2h,
                k_h2c,
                h2c_tx_seq: 0,
                replay: ReplayWindow::default(),
            },
            now,
        );
        st.save_to_config();
        st.push_log(format!("Reconnected session with {resolved_name} ({peer})"));
    }

    let ack = hmac_sha256_3(&root_psk, b"gamepad-v2-reauth-ack", &client_nonce, &host_nonce, &[]);
    let mut extra = Vec::with_capacity(48);
    extra.extend_from_slice(&host_id);
    extra.extend_from_slice(&ack);
    send_pair_result(stream, 0, &extra);
}

#[allow(non_snake_case)]
fn activate_session_Locked(st: &mut SharedHostState, session: ActiveSession, now: Instant) {
    st.connected_peer = Some(session.peer_ip.clone());
    st.connected_device_id = Some(session.device_id.clone());
    st.connected_device_name = Some(session.device_name.clone());
    st.session = Some(session);
    st.connected_port = None;
    st.last_peer_addr = None;
    st.paired_at = Some(now);
    st.last_seen = Some(now);
    st.last_input_at = None;
    st.last_buttons = 0;
    st.last_gamepad = GamepadState::default();
    st.last_mouse_dx = 0;
    st.last_mouse_dy = 0;
    st.last_mouse_at = None;
    st.decrypt_errors = 0;
    st.timed_out_logged = false;
    st.unpaired_warned = false;
}

fn read_tcp_frame(stream: &mut TcpStream) -> std::io::Result<Vec<u8>> {
    let mut len_buf = [0u8; 4];
    stream.read_exact(&mut len_buf)?;
    let len = u32::from_be_bytes(len_buf) as usize;
    if !(HEADER_SIZE..=65536).contains(&len) {
        return Err(std::io::Error::new(std::io::ErrorKind::InvalidData, "bad frame len"));
    }
    let mut buf = vec![0u8; len];
    stream.read_exact(&mut buf)?;
    Ok(buf)
}

fn write_tcp_frame(stream: &mut TcpStream, hdr: &[u8], payload: &[u8]) -> std::io::Result<()> {
    let total = (hdr.len() + payload.len()) as u32;
    stream.write_all(&total.to_be_bytes())?;
    stream.write_all(hdr)?;
    stream.write_all(payload)?;
    stream.flush()
}

fn udp_loop(shared: Arc<Mutex<SharedHostState>>) {
    let port = lock_shared(&shared).port;
    let sock = match UdpSocket::bind(("0.0.0.0", port)) {
        Ok(s) => s,
        Err(e) => {
            lock_shared(&shared).push_log(format!("UDP bind error: {e}"));
            return;
        }
    };
    sock.set_read_timeout(Some(Duration::from_millis(1200))).ok();
    let mut injector = InputInjector::new();
    let start_instant = Instant::now();
    let mut buf = [0u8; 2048];
    let mut active_timeout = false;

    loop {
        let (has_session, inj_enabled, reinit, profile, test_key, want_fast_timeout, new_overrides, clip_enabled) = {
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
                .last_seen
                .is_some_and(|t| t.elapsed() < Duration::from_secs(5));
            (
                st.session.is_some(),
                st.injection_enabled,
                r,
                st.keymap_profile,
                tk,
                recently_active,
                ov,
                st.clipboard_sync,
            )
        };
        if let Some(ov) = new_overrides {
            injector.set_overrides(&ov);
        }
        if want_fast_timeout != active_timeout {
            active_timeout = want_fast_timeout;
            let ms = if active_timeout { 250 } else { 1500 };
            let _ = sock.set_read_timeout(Some(Duration::from_millis(ms)));
        }
        if reinit {
            injector.reset_injector();
        }
        if test_key {
            let ok = injector.tap_test_key(profile);
            let mut st = lock_shared(&shared);
            st.push_log(if ok {
                format!("Sent test key for {}", profile.label())
            } else {
                "Test key blocked (grant Accessibility in System Settings)".to_string()
            });
        }
        if !has_session {
            injector.apply_gamepad_state(GamepadState::default(), false, profile);
        } else {
            let mut st = lock_shared(&shared);
            if st.last_buttons != 0
                && st
                    .last_input_at
                    .is_some_and(|t| t.elapsed() > Duration::from_secs(2))
            {
                injector.apply_gamepad_state(GamepadState::default(), inj_enabled, profile);
                st.last_buttons = 0;
                st.last_gamepad = GamepadState::default();
                st.notify_ui();
            }
        }

        let Ok((len, addr)) = sock.recv_from(&mut buf) else {
            continue;
        };
        if !is_private_or_loopback_source(addr.ip()) {
            continue;
        }
        if len < HEADER_SIZE + 16 {
            continue;
        }
        let Ok(hdr) = PacketHeader::decode(&buf[..len]) else { continue };
        if (hdr.flags & FLAG_ENCRYPTED) == 0 || usize::from(hdr.payload_len) != len - HEADER_SIZE - 16 {
            let mut st = lock_shared(&shared);
            st.decrypt_errors += 1;
            st.notify_ui();
            continue;
        }
        let peer_ip = addr.ip().to_string();

        let (k_c2h, expected_ip) = {
            let mut st = lock_shared(&shared);
            if let Some(sess) = st.session.as_ref() {
                (Zeroizing::new(*sess.k_c2h), sess.peer_ip.clone())
            } else {
                st.decrypt_errors += 1;
                if !st.unpaired_warned {
                    st.unpaired_warned = true;
                    st.push_log(format!("Rejected UDP packet from {peer_ip} — pair first"));
                } else {
                    st.notify_ui();
                }
                continue;
            }
        };

        if peer_ip != expected_ip {
            let mut st = lock_shared(&shared);
            st.decrypt_errors += 1;
            st.notify_ui();
            continue;
        }

        let nonce = build_nonce(DIR_CLIENT_TO_HOST, hdr.sequence);
        let Ok(payload) = decrypt(&k_c2h, &nonce, &buf[HEADER_SIZE..len], &buf[..HEADER_SIZE]) else {
            let mut st = lock_shared(&shared);
            st.decrypt_errors += 1;
            st.notify_ui();
            continue;
        };

        // Check replay window ONLY after AEAD authentication succeeded.
        {
            let mut st = lock_shared(&shared);
            let accepted = st
                .session
                .as_mut()
                .is_some_and(|sess| sess.replay.check_and_accept(hdr.sequence));
            if !accepted {
                st.decrypt_errors += 1;
                st.notify_ui();
                continue;
            }
        }

        if hdr.channel == CH_INPUT {
            if hdr.msg_type == INPUT_GAMEPAD_STATE {
                if let Ok(gp) = GamepadState::decode(&payload) {
                    injector.apply_gamepad_state(gp, inj_enabled, profile);
                    let mut st = lock_shared(&shared);
                    st.last_buttons = compose_effective_buttons_for_profile(gp, profile);
                    st.last_gamepad = gp;
                    st.last_input_at = Some(Instant::now());
                    st.input_packets += 1;
                    st.record_packet(addr, len);
                }
            } else if hdr.msg_type == INPUT_MOUSE_EVENT && payload.len() >= 10 {
                let dx = i16::from_be_bytes([payload[2], payload[3]]);
                let dy = i16::from_be_bytes([payload[4], payload[5]]);
                let scroll_x = i16::from_be_bytes([payload[6], payload[7]]);
                let scroll_y = i16::from_be_bytes([payload[8], payload[9]]);
                injector.apply_mouse(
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
                let mut st = lock_shared(&shared);
                st.mouse_packets += 1;
                st.input_packets += 1;
                st.last_mouse_dx = dx;
                st.last_mouse_dy = dy;
                st.last_mouse_at = Some(Instant::now());
                st.record_packet(addr, len);
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_DISCONNECT {
            injector.apply_gamepad_state(GamepadState::default(), false, profile);
            injector.release_all();
            lock_shared(&shared).disconnect_session("Remote device disconnected");
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLIPBOARD_SYNC && !payload.is_empty() {
            if clip_enabled && payload.len() <= MAX_CLIPBOARD_BYTES {
                if let Ok(text) = std::str::from_utf8(&payload) {
                    let mut st = lock_shared(&shared);
                    st.clipboard_seq += 1;
                    st.latest_clipboard = Some(text.to_string());
                    st.record_packet(addr, len);
                    st.push_log(format!("Synced {} chars to clipboard", text.len()));
                }
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_VERSION_INFO && !payload.is_empty() && payload.len() <= 32 {
            if let Ok(ver_str) = std::str::from_utf8(&payload) {
                let clean = ver_str.trim().to_string();
                if !clean.is_empty() {
                    let (k_h2c_opt, seq_opt) = {
                        let mut st = lock_shared(&shared);
                        st.peer_version = Some(clean);
                        let res = if let Some(sess) = st.session.as_mut() {
                            sess.h2c_tx_seq = sess.h2c_tx_seq.wrapping_add(1);
                            (Some(*sess.k_h2c), Some(sess.h2c_tx_seq))
                        } else {
                            (None, None)
                        };
                        st.notify_ui();
                        res
                    };
                    if let (Some(k_h2c), Some(seq)) = (k_h2c_opt, seq_opt) {
                        let host_ver = crate::updater::current_app_version().as_bytes();
                        let ts = start_instant.elapsed().as_micros() as u64;
                        let reply_hdr = PacketHeader {
                            channel: CH_CONTROL,
                            msg_type: MSG_VERSION_INFO,
                            flags: FLAG_ENCRYPTED,
                            sequence: seq,
                            timestamp_us: ts,
                            payload_len: host_ver.len() as u16,
                        }
                        .encode();
                        let tx_nonce = build_nonce(DIR_HOST_TO_CLIENT, seq);
                        if let Ok(ct) = encrypt(&k_h2c, &tx_nonce, host_ver, &reply_hdr) {
                            let mut wire = Vec::with_capacity(HEADER_SIZE + ct.len());
                            wire.extend_from_slice(&reply_hdr);
                            wire.extend_from_slice(&ct);
                            let _ = sock.send_to(&wire, addr);
                        }
                    }
                }
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLOCK_SYNC_PING && payload.len() >= 8 {
            let t1 = u64::from_be_bytes([
                payload[0], payload[1], payload[2], payload[3], payload[4], payload[5], payload[6],
                payload[7],
            ]);
            let t2 = start_instant.elapsed().as_micros() as u64;
            let t3 = start_instant.elapsed().as_micros() as u64;
            let (seq, key) = {
                let mut st = lock_shared(&shared);
                st.ping_packets += 1;
                st.record_packet(addr, len);
                let Some(sess) = st.session.as_mut() else { continue };
                sess.h2c_tx_seq += 1;
                (sess.h2c_tx_seq, *sess.k_h2c)
            };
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
                let _ = sock.send_to(&wire, addr);
            }
        }
    }
}

pub fn send_disconnect_notice(shared: &Arc<Mutex<SharedHostState>>) {
    let (peer, tx_params) = {
        let mut st = lock_shared(shared);
        let addr = st.last_peer_addr;
        let params = st.session.as_mut().map(|sess| {
            sess.h2c_tx_seq += 1;
            (sess.h2c_tx_seq, *sess.k_h2c)
        });
        (addr, params)
    };
    let (Some(addr), Some((seq, key))) = (peer, tx_params) else {
        return;
    };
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
    if let Ok(ct) = encrypt(&key, &nonce, &[], &hdr) {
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
    fn failure_limiter_counts_only_failures_and_escalates() {
        let mut lim = FailureLimiter::default();
        let now = Instant::now();
        // Checking lockout (request arrival) never counts or locks.
        for _ in 0..100 {
            assert!(!lim.is_locked(now));
        }
        for _ in 0..4 {
            assert!(!lim.note_failure(now, 5));
            assert!(!lim.is_locked(now));
        }
        assert!(lim.note_failure(now, 5), "5th failure starts lockout");
        assert!(lim.is_locked(now + Duration::from_secs(29)));
        assert!(!lim.is_locked(now + Duration::from_secs(31)));
        // Next lockout escalates to 5 minutes.
        let t2 = now + Duration::from_secs(31);
        for _ in 0..5 {
            lim.note_failure(t2, 5);
        }
        assert!(lim.is_locked(t2 + Duration::from_secs(299)));
        assert!(!lim.is_locked(t2 + Duration::from_secs(301)));
        // Success resets the ladder.
        lim.reset();
        for _ in 0..5 {
            lim.note_failure(t2, 5);
        }
        assert!(!lim.is_locked(t2 + Duration::from_secs(31)));
    }

    #[test]
    fn per_ip_limiter_is_independent_of_other_ips() {
        let mut map: HashMap<String, FailureLimiter> = HashMap::new();
        let now = Instant::now();
        for _ in 0..5 {
            note_ip_failure(&mut map, "10.0.0.9", now, 5);
        }
        assert!(ip_limiter_locked(&mut map, "10.0.0.9", now));
        assert!(!ip_limiter_locked(&mut map, "10.0.0.5", now));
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
        st.session = Some(ActiveSession {
            device_id: "dev1".into(),
            device_name: "Pixel".into(),
            peer_ip: "10.0.0.5".into(),
            k_c2h: Zeroizing::new([9u8; 32]),
            k_h2c: Zeroizing::new([8u8; 32]),
            h2c_tx_seq: 1,
            replay: ReplayWindow::default(),
        });
        st.connected_peer = Some("10.0.0.5".into());
        st.connected_device_id = Some("dev1".into());
        st.connected_device_name = Some("Pixel".into());
        st.last_buttons = 0b11;

        st.revoke_device("dev1");

        assert!(st.session.is_none());
        assert!(st.trusted_devices.is_empty());
        assert!(st.connected_peer.is_none());
        assert!(st.connected_device_id.is_none());
        assert_eq!(st.last_buttons, 0);
        assert!(!st.pairing_open, "revoke/disconnect must not reopen pairing");
    }

    #[test]
    fn source_filter_allows_only_private_link_local_loopback() {
        for ok in ["192.168.1.5", "10.0.0.5", "172.16.0.5", "172.31.255.1", "169.254.1.5", "127.0.0.1", "::1", "fe80::1", "fd00::1", "::ffff:192.168.1.5"] {
            assert!(is_private_or_loopback_source(ok.parse().unwrap()), "{ok}");
        }
        for bad in ["8.8.8.8", "1.1.1.1", "172.32.0.5", "100.64.0.5", "0.0.0.0", "2606:4700:4700::1111", "::ffff:8.8.8.8"] {
            assert!(!is_private_or_loopback_source(bad.parse().unwrap()), "{bad}");
        }
    }

    #[test]
    fn pairing_is_closed_by_default() {
        let st = SharedHostState::new(47890);
        assert!(!st.pairing_open);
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
