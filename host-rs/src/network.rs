use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream, UdpSocket};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Instant;

use rand::Rng;

use crate::crypto::{build_nonce, decrypt, derive_session_key, encrypt, generate_keypair, pairing_proof};
use crate::input::InputInjector;
use crate::protocol::{
    GamepadState, PacketHeader, CH_CONTROL, CH_INPUT, FLAG_ENCRYPTED, HEADER_SIZE,
    INPUT_GAMEPAD_STATE, INPUT_MOUSE_EVENT, MSG_CLOCK_SYNC_PING, MSG_CLOCK_SYNC_PONG,
    MSG_PAIR_CHALLENGE, MSG_PAIR_REQUEST, MSG_PAIR_RESULT,
};

pub struct SharedHostState {
    pub pin: String,
    pub port: u16,
    pub lan_ip: String,
    pub host_name: String,
    pub injection_enabled: bool,
    pub session_key: Option<[u8; 32]>,
    pub connected_peer: Option<String>,
    pub last_buttons: u32,
    pub packet_count: u64,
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
            session_key: None,
            connected_peer: None,
            last_buttons: 0,
            packet_count: 0,
            logs: vec![init_log],
        }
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
    let client_pub: [u8; 32] = req[HEADER_SIZE..HEADER_SIZE + 32].try_into().unwrap();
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
        st.session_key = Some(derived);
        st.connected_peer = Some(peer.clone());
        st.push_log(format!("Paired with {peer}"));
    } else {
        st.push_log(format!("Pairing rejected (bad PIN) from {peer}"));
    }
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
    let mut injector = InputInjector::new();
    let start_instant = Instant::now();
    let mut buf = [0u8; 2048];
    let mut pong_seq = 0u64;

    loop {
        let Ok((len, addr)) = sock.recv_from(&mut buf) else { continue };
        if len < HEADER_SIZE {
            continue;
        }
        let Ok(hdr) = PacketHeader::decode(&buf[..len]) else { continue };
        let (session_key, inj_enabled) = {
            let st = shared.lock().unwrap();
            (st.session_key, st.injection_enabled)
        };

        let payload = if (hdr.flags & FLAG_ENCRYPTED) != 0 {
            let Some(key) = session_key else { continue };
            let nonce = build_nonce(hdr.channel, 0x01, hdr.sequence);
            match decrypt(&key, &nonce, &buf[HEADER_SIZE..len], &buf[..HEADER_SIZE]) {
                Ok(pt) => pt,
                Err(_) => continue,
            }
        } else if session_key.is_some() {
            continue;
        } else {
            buf[HEADER_SIZE..len].to_vec()
        };

        if hdr.channel == CH_INPUT {
            if hdr.msg_type == INPUT_GAMEPAD_STATE {
                if let Ok(gp) = GamepadState::decode(&payload) {
                    injector.apply_gamepad(gp.buttons, inj_enabled);
                    let mut st = shared.lock().unwrap();
                    st.last_buttons = gp.buttons;
                    st.packet_count += 1;
                    st.connected_peer.get_or_insert_with(|| addr.ip().to_string());
                }
            } else if hdr.msg_type == INPUT_MOUSE_EVENT && payload.len() >= 10 {
                let dx = i16::from_be_bytes([payload[2], payload[3]]);
                let dy = i16::from_be_bytes([payload[4], payload[5]]);
                injector.apply_mouse(payload[0], payload[1], dx, dy, inj_enabled);
            }
        } else if hdr.channel == CH_CONTROL && hdr.msg_type == MSG_CLOCK_SYNC_PING && payload.len() >= 8 {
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
