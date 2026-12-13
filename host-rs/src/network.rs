use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use rand::Rng;

use crate::config::{encode_hex_32, format_custom_keys, HostConfig};
use crate::crypto::{build_nonce, decrypt, derive_session_key, encrypt, generate_keypair, pairing_proof};
use crate::input::{compose_effective_buttons_for_profile, InputInjector, KeymapProfile, MouseInput};
use crate::protocol::{
    GamepadState, PacketHeader, CH_CONTROL, CH_INPUT, FLAG_ENCRYPTED, HEADER_SIZE,
    INPUT_GAMEPAD_STATE, INPUT_MOUSE_EVENT, MSG_CLIPBOARD_SYNC, MSG_CLOCK_SYNC_PING,
    MSG_CLOCK_SYNC_PONG, MSG_DISCONNECT, MSG_PAIR_CHALLENGE, MSG_PAIR_REQUEST, MSG_PAIR_RESULT,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnectionStatus {
    Waiting,
    Connected,
    Stale,
    Disconnected,
}

pub struct SharedHostState {
    pub pin: String,
    pub port: u16,
    pub lan_ip: String,
    pub host_name: String,
    pub injection_enabled: bool,
    pub reinit_injector: bool,
    pub keymap_profile: KeymapProfile,
    pub custom_keys: HashMap<u32, String>,
    pub custom_keys_dirty: bool,
    pub keep_awake: bool,
    pub test_key_requested: bool,
    pub unpaired_warned: bool,
    pub session_key: Option<[u8; 32]>,
    pub connected_peer: Option<String>,
    pub connected_device_name: Option<String>,
    pub connected_port: Option<u16>,
    pub last_peer_addr: Option<SocketAddr>,
    pub peer_names: HashMap<String, String>,
    pub ui_ctx: Option<eframe::egui::Context>,
    pub paired_at: Option<Instant>,
    pub last_seen: Option<Instant>,
    pub last_input_at: Option<Instant>,
    pub last_input_seq: u64,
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
    pub trusted_devices: Vec<String>,
    pub saved_peer_ip: String,
    pub saved_device_name: String,
    pub pin_failures: HashMap<String, (u32, Instant)>,
    pub latest_clipboard: Option<String>,
    pub clipboard_seq: u64,
    pub logs: Vec<String>,
}

impl SharedHostState {
    pub fn new(port: u16) -> Self {
        let lan_ip = local_ip_address::local_ip()
            .map(|ip| ip.to_string())
            .unwrap_or_else(|_| "127.0.0.1".to_string());
        let host_name = hostname::get()
            .ok()
            .and_then(|s| s.into_string().ok())
            .unwrap_or_else(|| "PokePadHost".to_string());
        let pin = format!("{:06}", rand::thread_rng().gen_range(0..1_000_000));
        let init_log = format!("Listening on {lan_ip}:{port}");
        Self {
            pin,
            port,
            lan_ip,
            host_name,
            injection_enabled: true,
            reinit_injector: false,
            keymap_profile: KeymapProfile::default_for_os(),
            custom_keys: HashMap::new(),
            custom_keys_dirty: false,
            keep_awake: true,
            test_key_requested: false,
            unpaired_warned: false,
            session_key: None,
            connected_peer: None,
            connected_device_name: None,
            connected_port: None,
            last_peer_addr: None,
            peer_names: HashMap::new(),
            ui_ctx: None,
            paired_at: None,
            last_seen: None,
            last_input_at: None,
            last_input_seq: 0,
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
            saved_peer_ip: String::new(),
            saved_device_name: String::new(),
            pin_failures: HashMap::new(),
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
        if self.connected_peer.is_none() && self.session_key.is_none() {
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

    pub fn save_to_config(&self) {
        HostConfig {
            keymap_label: self.keymap_profile.label().to_string(),
            injection_enabled: self.injection_enabled,
            launch_at_login: self.launch_at_login,
            keep_awake: self.keep_awake,
            custom_keys: format_custom_keys(&self.custom_keys),
            trusted_devices: self.trusted_devices.clone(),
            session_key_hex: self.session_key.map(|k| encode_hex_32(&k)).unwrap_or_default(),
            last_peer_ip: self.connected_peer.clone().unwrap_or_else(|| self.saved_peer_ip.clone()),
            last_device_name: self.connected_device_name.clone().unwrap_or_else(|| self.saved_device_name.clone()),
        }
        .save();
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
        if self.connected_device_name.is_none() {
            if let Some(mapped) = self.peer_names.get(&peer_ip).cloned() {
                self.connected_device_name = Some(mapped);
            }
        }
        if self.connected_peer.is_none() {
            self.connected_peer = Some(peer_ip.clone());
            let label = self.connected_device_name.clone().unwrap_or_else(|| peer_ip.clone());
            self.push_log(format!("Active stream from {label} ({peer_ip})"));
        } else if self.timed_out_logged {
            self.timed_out_logged = false;
            self.push_log(format!("Connection resumed from {peer_ip}"));
        }
        self.notify_ui();
    }

    pub fn disconnect_session(&mut self, reason: &str) {
        self.session_key = None;
        self.connected_peer = None;
        self.connected_device_name = None;
        self.connected_port = None;
        self.last_peer_addr = None;
        self.paired_at = None;
        self.last_seen = None;
        self.last_input_at = None;
        self.last_buttons = 0;
        self.last_gamepad = GamepadState::default();
        self.push_log(reason.to_string());
    }

    pub fn qr_uri(&self) -> String {
        let encoded_name: String = self
            .host_name
            .chars()
            .map(|c| if c.is_ascii_alphanumeric() || c == '-' || c == '_' { c } else { '_' })
            .collect();
        format!(
            "pokepad://pair?name={}&host={}&port={}&pin={}",
            encoded_name, self.lan_ip, self.port, self.pin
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

fn parse_pair_device_name(req: &[u8]) -> Option<String> {
    if req.len() < HEADER_SIZE + 34 {
        return None;
    }
    let name_len = u16::from_be_bytes([req[HEADER_SIZE + 32], req[HEADER_SIZE + 33]]) as usize;
    if name_len == 0 || req.len() < HEADER_SIZE + 34 + name_len {
        return None;
    }
    let raw = std::str::from_utf8(&req[HEADER_SIZE + 34..HEADER_SIZE + 34 + name_len]).ok()?;
    let clean: String = raw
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

pub fn start_servers(shared: Arc<Mutex<SharedHostState>>) {
    let tcp_shared = Arc::clone(&shared);
    thread::spawn(move || tcp_loop(tcp_shared));

    let udp_shared = Arc::clone(&shared);
    thread::spawn(move || udp_loop(udp_shared));
}

fn tcp_loop(shared: Arc<Mutex<SharedHostState>>) {
    let port = shared.lock().unwrap().port;
    let listener = match TcpListener::bind(("0.0.0.0", port)) {
        Ok(l) => l,
        Err(e) => {
            shared.lock().unwrap().push_log(format!("TCP bind error: {e}"));
            return;
        }
    };
    for stream in listener.incoming().flatten() {
        let s = Arc::clone(&shared);
        thread::spawn(move || handle_tcp_client(stream, s));
    }
}

fn handle_tcp_client(mut stream: TcpStream, shared: Arc<Mutex<SharedHostState>>) {
    let peer = stream.peer_addr().map(|a| a.ip().to_string()).unwrap_or_default();
    let Ok(req) = read_tcp_frame(&mut stream) else { return };
    let Ok(hdr) = PacketHeader::decode(&req) else { return };
    if hdr.msg_type != MSG_PAIR_REQUEST || req.len() < HEADER_SIZE + 32 {
        return;
    }
    {
        let mut st = shared.lock().unwrap();
        if !allow_pin_attempt(&mut st.pin_failures, &peer) {
            st.push_log(format!("Pairing rate-limited for {peer}"));
            return;
        }
    }
    let client_pub: [u8; 32] = req[HEADER_SIZE..HEADER_SIZE + 32].try_into().unwrap();
    let device_name = parse_pair_device_name(&req);
    let (host_secret, host_pub) = generate_keypair();
    let salt: [u8; 16] = rand::random();
    let pin = shared.lock().unwrap().pin.clone();
    let derived = derive_session_key(&host_secret, &client_pub, &salt, &pin);
    let host_proof = pairing_proof(&derived, "host", &client_pub, &host_pub);

    let mut ch_payload = Vec::with_capacity(80);
    ch_payload.extend_from_slice(&host_pub);
    ch_payload.extend_from_slice(&salt);
    ch_payload.extend_from_slice(&host_proof);
    let ch_hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_PAIR_CHALLENGE,
        flags: 0,
        sequence: 1,
        timestamp_us: 0,
        payload_len: 80,
    };
    if write_tcp_frame(&mut stream, &ch_hdr.encode(), &ch_payload).is_err() {
        return;
    }

    let Ok(ver) = read_tcp_frame(&mut stream) else { return };
    if ver.len() < HEADER_SIZE + 32 {
        return;
    }
    let client_proof = &ver[HEADER_SIZE..HEADER_SIZE + 32];
    let expected = pairing_proof(&derived, "client", &client_pub, &host_pub);
    let ok = client_proof == expected;

    let res_hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_PAIR_RESULT,
        flags: 0,
        sequence: 2,
        timestamp_us: 0,
        payload_len: 1,
    };
    let _ = write_tcp_frame(&mut stream, &res_hdr.encode(), &[if ok { 0 } else { 1 }]);

    let mut st = shared.lock().unwrap();
    if ok {
        let now = Instant::now();
        let resolved_name = device_name.unwrap_or_else(|| format!("Android ({peer})"));
        let entry = format!("{resolved_name} ({peer})");
        st.pin_failures.remove(&peer);
        st.session_key = Some(derived);
        st.connected_peer = Some(peer.clone());
        st.connected_device_name = Some(resolved_name.clone());
        st.saved_peer_ip = peer.clone();
        st.saved_device_name = resolved_name.clone();
        st.connected_port = None;
        st.last_peer_addr = None;
        st.peer_names.insert(peer.clone(), resolved_name.clone());
        if !st.trusted_devices.contains(&entry) {
            st.trusted_devices.push(entry.clone());
        }
        st.paired_at = Some(now);
        st.last_seen = Some(now);
        st.last_input_at = None;
        st.last_input_seq = 0;
        st.last_buttons = 0;
        st.last_gamepad = GamepadState::default();
        st.last_mouse_dx = 0;
        st.last_mouse_dy = 0;
        st.last_mouse_at = None;
        st.decrypt_errors = 0;
        st.timed_out_logged = false;
        st.unpaired_warned = false;
        st.save_to_config();
        st.push_log(format!("Paired with {resolved_name} ({peer})"));
    } else {
        record_pin_failure(&mut st.pin_failures, &peer);
        st.push_log(format!("Pairing rejected (bad PIN) from {peer}"));
    }
}

pub fn allow_pin_attempt(failures: &mut HashMap<String, (u32, Instant)>, peer: &str) -> bool {
    if let Some(&(count, until)) = failures.get(peer) {
        if Instant::now() >= until {
            failures.remove(peer);
            return true;
        }
        return count < 5;
    }
    true
}

pub fn record_pin_failure(failures: &mut HashMap<String, (u32, Instant)>, peer: &str) {
    let prev = failures.get(peer).map(|x| x.0).unwrap_or(0);
    let next = prev + 1;
    let window_secs = if next >= 5 { 30 } else { 60 };
    failures.insert(peer.to_string(), (next, Instant::now() + Duration::from_secs(window_secs)));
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
    let port = shared.lock().unwrap().port;
    let sock = match UdpSocket::bind(("0.0.0.0", port)) {
        Ok(s) => s,
        Err(e) => {
            shared.lock().unwrap().push_log(format!("UDP bind error: {e}"));
            return;
        }
    };
    sock.set_read_timeout(Some(Duration::from_millis(1200))).ok();
    let mut injector = InputInjector::new();
    let start_instant = Instant::now();
    let mut buf = [0u8; 2048];
    let mut pong_seq = 0u64;
    let mut active_timeout = false;

    loop {
        let (session_key, inj_enabled, reinit, profile, test_key, want_fast_timeout, new_overrides) = {
            let mut st = shared.lock().unwrap();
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
            (st.session_key, st.injection_enabled, r, st.keymap_profile, tk, recently_active, ov)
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
            let mut st = shared.lock().unwrap();
            st.push_log(if ok {
                format!("Sent test key for {}", profile.label())
            } else {
                "Test key blocked (grant Accessibility in System Settings)".to_string()
            });
        }

        let Ok((len, addr)) = sock.recv_from(&mut buf) else {
            let mut st = shared.lock().unwrap();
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
            continue;
        };
        if len < HEADER_SIZE {
            continue;
        }
        let Ok(hdr) = PacketHeader::decode(&buf[..len]) else { continue };
        let peer_ip = addr.ip().to_string();

        let payload = if (hdr.flags & FLAG_ENCRYPTED) != 0 {
            let Some(key) = session_key else {
                let mut st = shared.lock().unwrap();
                st.decrypt_errors += 1;
                if !st.unpaired_warned {
                    st.unpaired_warned = true;
                    st.push_log(format!("Rejected encrypted packet from {peer_ip} — scan QR again"));
                } else {
                    st.notify_ui();
                }
                continue;
            };
            let nonce = build_nonce(hdr.channel, 0x01, hdr.sequence);
            match decrypt(&key, &nonce, &buf[HEADER_SIZE..len], &buf[..HEADER_SIZE]) {
                Ok(pt) => pt,
                Err(_) => {
                    let mut st = shared.lock().unwrap();
                    st.decrypt_errors += 1;
                    st.notify_ui();
                    continue;
                }
            }
        } else {
            let mut st = shared.lock().unwrap();
            st.decrypt_errors += 1;
            st.notify_ui();
            continue;
        };

        if hdr.channel == CH_INPUT {
            if hdr.msg_type == INPUT_GAMEPAD_STATE {
                if let Ok(gp) = GamepadState::decode(&payload) {
                    let mut st = shared.lock().unwrap();
                    if hdr.sequence == 0 || hdr.sequence == 1 || hdr.sequence > st.last_input_seq {
                        if hdr.sequence > 0 {
                            st.last_input_seq = hdr.sequence;
                        }
                        injector.apply_gamepad_state(gp, inj_enabled, profile);
                        st.last_buttons = compose_effective_buttons_for_profile(gp, profile);
                        st.last_gamepad = gp;
                        st.last_input_at = Some(Instant::now());
                    }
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
                let mut st = shared.lock().unwrap();
                st.mouse_packets += 1;
                st.input_packets += 1;
                st.last_mouse_dx = dx;
                st.last_mouse_dy = dy;
                st.last_mouse_at = Some(Instant::now());
                st.record_packet(addr, len);
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_DISCONNECT {
            injector.apply_gamepad_state(GamepadState::default(), inj_enabled, profile);
            let mut st = shared.lock().unwrap();
            st.disconnect_session("Remote device disconnected");
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLIPBOARD_SYNC && !payload.is_empty() {
            if let Ok(text) = std::str::from_utf8(&payload) {
                let mut st = shared.lock().unwrap();
                st.clipboard_seq += 1;
                st.latest_clipboard = Some(text.to_string());
                st.push_log(format!("Synced {} chars to clipboard", text.len()));
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLOCK_SYNC_PING && payload.len() >= 8 {
            {
                let mut st = shared.lock().unwrap();
                st.ping_packets += 1;
                st.record_packet(addr, len);
            }
            let t1 = u64::from_be_bytes(payload[0..8].try_into().unwrap());
            let t2 = start_instant.elapsed().as_micros() as u64;
            let t3 = start_instant.elapsed().as_micros() as u64;
            pong_seq += 1;
            let mut pong_pt = [0u8; 24];
            pong_pt[0..8].copy_from_slice(&t1.to_be_bytes());
            pong_pt[8..16].copy_from_slice(&t2.to_be_bytes());
            pong_pt[16..24].copy_from_slice(&t3.to_be_bytes());

            let flags = if session_key.is_some() { FLAG_ENCRYPTED } else { 0 };
            let pong_hdr = PacketHeader {
                channel: CH_CONTROL,
                msg_type: MSG_CLOCK_SYNC_PONG,
                flags,
                sequence: pong_seq,
                timestamp_us: t3,
                payload_len: 24,
            }.encode();

            let mut wire = Vec::with_capacity(64);
            wire.extend_from_slice(&pong_hdr);
            if let Some(key) = session_key {
                let nonce = build_nonce(CH_CONTROL, 0x02, pong_seq);
                if let Ok(ct) = encrypt(&key, &nonce, &pong_pt, &pong_hdr) {
                    wire.extend_from_slice(&ct);
                }
            } else {
                wire.extend_from_slice(&pong_pt);
            }
            let _ = sock.send_to(&wire, addr);
        }
    }
}

pub fn send_disconnect_notice(shared: &Arc<Mutex<SharedHostState>>) {
    let (peer, session_key) = {
        let st = shared.lock().unwrap();
        (st.last_peer_addr, st.session_key)
    };
    let Some(addr) = peer else { return };
    let Ok(sock) = UdpSocket::bind("0.0.0.0:0") else { return };

    let flags = if session_key.is_some() { FLAG_ENCRYPTED } else { 0 };
    let seq = 900_000u64;
    let hdr = PacketHeader {
        channel: CH_CONTROL,
        msg_type: MSG_DISCONNECT,
        flags,
        sequence: seq,
        timestamp_us: 0,
        payload_len: 0,
    }
    .encode();

    let mut wire = Vec::with_capacity(48);
    wire.extend_from_slice(&hdr);
    if let Some(key) = session_key {
        let nonce = build_nonce(CH_CONTROL, 0x02, seq);
        if let Ok(ct) = encrypt(&key, &nonce, &[], &hdr) {
            wire.extend_from_slice(&ct);
        }
    }
    for _ in 0..3 {
        let _ = sock.send_to(&wire, addr);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pin_rate_limiter_locks_after_five_failures() {
        let mut map = HashMap::new();
        let peer = "192.168.1.99";
        for _ in 0..5 {
            assert!(allow_pin_attempt(&mut map, peer));
            record_pin_failure(&mut map, peer);
        }
        assert!(!allow_pin_attempt(&mut map, peer));
        assert!(allow_pin_attempt(&mut map, "192.168.1.100"));
    }

    #[test]
    fn disconnect_session_clears_key_and_peer() {
        let mut st = SharedHostState::new(47890);
        st.session_key = Some([9u8; 32]);
        st.connected_peer = Some("10.0.0.5".into());
        st.connected_device_name = Some("Pixel".into());
        st.last_buttons = 0b11;

        st.disconnect_session("bye");

        assert!(st.session_key.is_none());
        assert!(st.connected_peer.is_none());
        assert!(st.connected_device_name.is_none());
        assert_eq!(st.last_buttons, 0);
        assert_eq!(st.logs.last().map(String::as_str), Some("bye"));
    }
}
