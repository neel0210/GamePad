use std::fs;
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::{Deserialize, Serialize};

pub const LICENSE_DOMAIN: &[u8] = b"GAMEPAD-PRO-LIC-V1\x00";
pub const LEASE_DOMAIN: &[u8] = b"GAMEPAD-PRO-LEASE-V1\x00";
pub const LICENSE_VERSION: u8 = 0x01;
const PAYLOAD_LEN: usize = 12;
const SIG_LEN: usize = 64;
const BLOB_LEN: usize = 78;

pub const EPOCH_2025_SECS: u64 = 1_735_689_600;
pub const SECS_PER_DAY: u64 = 86_400;

pub const FLAG_WINDOWS: u8 = 0x01;
pub const FLAG_MACOS: u8 = 0x02;
#[allow(dead_code)]
pub const FLAG_ANDROID: u8 = 0x04;
#[allow(dead_code)]
pub const FLAG_ACCENT_THEMES: u8 = 0x08;

pub const DEFAULT_SERVER_URL: &str = match option_env!("GAMEPAD_LICENSE_URL") {
    Some(url) => url,
    _ => "",
};

/// Dedicated GamePad Pro Ed25519 license verifying key (raw 32 bytes).
pub const LICENSE_PUBKEY: [u8; 32] = [
    0x17, 0x92, 0x36, 0x73, 0x29, 0x84, 0xb3, 0x9e,
    0xa4, 0x78, 0x8f, 0xaf, 0x08, 0x22, 0xb2, 0xf2,
    0x4f, 0x38, 0x9b, 0x2f, 0xd4, 0x2b, 0x19, 0x74,
    0xdd, 0x39, 0x92, 0x06, 0x2c, 0x63, 0xad, 0xde,
];

/// Compiled-in revocation list (6-byte license IDs).
const REVOKED_LICENSE_IDS: &[[u8; 6]] = &[];

/// Global runtime gate checked by network/input loop.
static LICENSE_ACTIVE: AtomicBool = AtomicBool::new(false);

pub fn is_runtime_licensed() -> bool {
    LICENSE_ACTIVE.load(Ordering::Relaxed)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LicensePayload {
    pub version: u8,
    pub flags: u8,
    pub license_id: [u8; 6],
    pub issued_day: u16,
    pub expires_day: u16,
}

impl LicensePayload {
    pub fn is_lifetime(&self) -> bool {
        self.expires_day == 0
    }

    pub fn license_id_hex(&self) -> String {
        crate::config::encode_hex(&self.license_id)
    }
}

#[derive(Debug, Clone, Default)]
pub struct LicenseState {
    pub is_activated: bool,
    pub payload: Option<LicensePayload>,
    pub error: Option<String>,
    #[allow(dead_code)]
    pub server_url: String,
    pub plan: Option<String>,
    pub copies_used: Option<u32>,
    pub max_copies: Option<u32>,
}

#[derive(Serialize, Deserialize, Default)]
struct StoredLicenseRecord {
    key: Option<String>,
    lease: Option<String>,
    lease_sig: Option<String>,
    device_id: Option<String>,
    server_url: Option<String>,
    plan: Option<String>,
    high_water_day: u16,
}

#[derive(Deserialize)]
struct ServerActivateResp {
    ok: bool,
    #[serde(default)]
    error: Option<String>,
    #[serde(default)]
    plan: Option<String>,
    #[serde(default)]
    lease: Option<String>,
    #[serde(default)]
    lease_sig: Option<String>,
    #[serde(default)]
    copies_used: Option<u32>,
    #[serde(default)]
    max_copies: Option<u32>,
}

pub fn current_epoch_secs() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}

pub fn current_day() -> u16 {
    let now = current_epoch_secs();
    if now <= EPOCH_2025_SECS {
        return 0;
    }
    ((now - EPOCH_2025_SECS) / SECS_PER_DAY).min(u16::MAX as u64) as u16
}

fn required_platform_flag() -> u8 {
    if cfg!(target_os = "macos") {
        FLAG_MACOS
    } else {
        FLAG_WINDOWS
    }
}

fn platform_name() -> &'static str {
    if cfg!(target_os = "macos") {
        "macos"
    } else {
        "windows"
    }
}

fn ensure_device_id(rec: &mut StoredLicenseRecord) -> String {
    if let Some(ref id) = rec.device_id {
        if !id.is_empty() {
            return id.clone();
        }
    }
    let mut rnd = [0u8; 12];
    let _ = getrandom::fill(&mut rnd);
    let id = format!("{}-{}", platform_name(), crate::config::encode_hex(&rnd));
    rec.device_id = Some(id.clone());
    id
}

fn resolve_server_url(rec: &StoredLicenseRecord) -> String {
    if let Ok(env_url) = std::env::var("GAMEPAD_LICENSE_URL") {
        if !env_url.trim().is_empty() {
            return env_url.trim().trim_end_matches('/').to_string();
        }
    }
    rec.server_url
        .as_deref()
        .map(|s| s.trim().trim_end_matches('/'))
        .filter(|s| !s.is_empty())
        .unwrap_or(DEFAULT_SERVER_URL)
        .to_string()
}

fn crc16_ccitt(data: &[u8]) -> u16 {
    let mut crc: u16 = 0xFFFF;
    for &byte in data {
        crc ^= (byte as u16) << 8;
        for _ in 0..8 {
            if (crc & 0x8000) != 0 {
                crc = (crc << 1) ^ 0x1021;
            } else {
                crc <<= 1;
            }
        }
    }
    crc
}

fn base32_decode(input: &str) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(input.len() * 5 / 8);
    let mut acc: u32 = 0;
    let mut bits: u32 = 0;
    for ch in input.chars() {
        let c = ch.to_ascii_uppercase();
        if c == '-' || c.is_ascii_whitespace() {
            continue;
        }
        let val: u32 = match c {
            '0' | 'O' => 0,
            '1' | 'I' | 'L' => 1,
            '2' => 2,
            '3' => 3,
            '4' => 4,
            '5' => 5,
            '6' => 6,
            '7' => 7,
            '8' => 8,
            '9' => 9,
            'A' => 10,
            'B' => 11,
            'C' => 12,
            'D' => 13,
            'E' => 14,
            'F' => 15,
            'G' => 16,
            'H' => 17,
            'J' => 18,
            'K' => 19,
            'M' => 20,
            'N' => 21,
            'P' => 22,
            'Q' => 23,
            'R' => 24,
            'S' => 25,
            'T' => 26,
            'V' => 27,
            'W' => 28,
            'X' => 29,
            'Y' => 30,
            'Z' => 31,
            _ => return Err("Invalid character in license key".into()),
        };
        acc = (acc << 5) | val;
        bits += 5;
        while bits >= 8 {
            bits -= 8;
            out.push(((acc >> bits) & 0xFF) as u8);
        }
    }
    if bits > 0 && (acc & ((1 << bits) - 1)) != 0 {
        return Err("Invalid base32 padding".into());
    }
    Ok(out)
}

pub fn verify_license_with(
    key_str: &str,
    now_day: u16,
    high_water_day: u16,
    pubkey: &[u8; 32],
    revoked_ids: &[[u8; 6]],
    required_flag: u8,
) -> Result<LicensePayload, String> {
    let upper = key_str.trim().to_ascii_uppercase();
    let body = upper
        .strip_prefix("GPP1-")
        .or_else(|| upper.strip_prefix("GPP1"))
        .ok_or_else(|| "License key must start with GPP1-".to_string())?;
    let raw = base32_decode(body)?;
    if raw.len() != BLOB_LEN {
        return Err("Invalid license key length".into());
    }
    let expected_crc = u16::from_be_bytes([raw[76], raw[77]]);
    if crc16_ccitt(&raw[0..76]) != expected_crc {
        return Err("Typo detected in license key (checksum mismatch)".into());
    }
    let version = raw[0];
    if version != LICENSE_VERSION {
        return Err(format!("Unsupported license version ({version})"));
    }
    let flags = raw[1];
    if (flags & required_flag) == 0 {
        return Err("License key is not valid for this platform".into());
    }
    let mut license_id = [0u8; 6];
    license_id.copy_from_slice(&raw[2..8]);
    if revoked_ids.iter().any(|id| id == &license_id) {
        return Err("This license key has been revoked".into());
    }
    let issued_day = u16::from_be_bytes([raw[8], raw[9]]);
    let expires_day = u16::from_be_bytes([raw[10], raw[11]]);
    let effective_day = now_day.max(high_water_day);
    if expires_day != 0 && effective_day > expires_day {
        return Err("License key has expired".into());
    }
    if now_day.saturating_add(2) < issued_day {
        return Err("System clock is behind license issue date".into());
    }

    let vk = VerifyingKey::from_bytes(pubkey).map_err(|_| "Internal public key error")?;
    let sig_bytes: [u8; 64] = raw[PAYLOAD_LEN..PAYLOAD_LEN + SIG_LEN]
        .try_into()
        .map_err(|_| "Invalid signature size")?;
    let sig = Signature::from_bytes(&sig_bytes);
    let mut msg = Vec::with_capacity(LICENSE_DOMAIN.len() + PAYLOAD_LEN);
    msg.extend_from_slice(LICENSE_DOMAIN);
    msg.extend_from_slice(&raw[0..PAYLOAD_LEN]);
    vk.verify(&msg, &sig)
        .map_err(|_| "Invalid license signature".to_string())?;

    Ok(LicensePayload {
        version,
        flags,
        license_id,
        issued_day,
        expires_day,
    })
}

pub fn verify_lease(
    lease_body: &str,
    lease_sig_hex: &str,
    expected_license_id: &str,
    expected_device_id: &str,
    now_secs: u64,
    pubkey: &[u8; 32],
) -> bool {
    let parts: Vec<&str> = lease_body.split('|').collect();
    if parts.len() != 6 || parts[0] != "LEASE1" {
        return false;
    }
    if parts[1] != expected_license_id || parts[2] != expected_device_id || parts[3] != "active" {
        return false;
    }
    let Ok(leased_until) = parts[4].parse::<u64>() else {
        return false;
    };
    if now_secs > leased_until {
        return false;
    }
    let Some(sig_arr) = crate::config::decode_hex::<64>(lease_sig_hex) else {
        return false;
    };
    let Ok(vk) = VerifyingKey::from_bytes(pubkey) else {
        return false;
    };
    let sig = Signature::from_bytes(&sig_arr);
    let mut msg = Vec::with_capacity(LEASE_DOMAIN.len() + lease_body.len());
    msg.extend_from_slice(LEASE_DOMAIN);
    msg.extend_from_slice(lease_body.as_bytes());
    vk.verify(&msg, &sig).is_ok()
}

/// Verify a server-issued lease presented by a peer as entitlement
/// proof, returning its `leased_until` unix time when valid.
///
/// This is a bearer check: the license/device ids are read from the
/// signed body itself rather than matched against local state. The
/// lease's device id is the license device id, not the pairing
/// session id, so the host has nothing local to match it against;
/// possession of an unexpired, server-signed, active lease is the
/// proof, and the lease's short TTL bounds how long a copied lease
/// stays usable. Signature is Ed25519 over
/// `LEASE_DOMAIN || lease_body` under [`LICENSE_PUBKEY`].
pub fn verify_lease_bearer(lease_body: &str, lease_sig_hex: &str, now_unix: i64) -> Option<i64> {
    verify_lease_bearer_with(lease_body, lease_sig_hex, now_unix, &LICENSE_PUBKEY)
}

fn verify_lease_bearer_with(
    lease_body: &str,
    lease_sig_hex: &str,
    now_unix: i64,
    pubkey: &[u8; 32],
) -> Option<i64> {
    if lease_body.is_empty() || lease_body.len() > 512 {
        return None;
    }
    let parts: Vec<&str> = lease_body.split('|').collect();
    if parts.len() != 6 || parts[0] != "LEASE1" {
        return None;
    }
    // License id: 6 bytes as hex.
    if parts[1].len() != 12 {
        return None;
    }
    let license_id = crate::config::decode_hex::<6>(parts[1])?;
    if REVOKED_LICENSE_IDS.iter().any(|id| id == &license_id) {
        return None;
    }
    // Device id: bounded printable ASCII, no separators/whitespace.
    let device_id = parts[2];
    if device_id.is_empty()
        || device_id.len() > 128
        || !device_id.bytes().all(|b| b.is_ascii_graphic())
    {
        return None;
    }
    if parts[3] != "active" {
        return None;
    }
    let leased_until: i64 = parts[4].parse().ok()?;
    if leased_until <= now_unix {
        return None;
    }
    // Flags: bounded hex value.
    if parts[5].is_empty() || parts[5].len() > 8 {
        return None;
    }
    u32::from_str_radix(parts[5], 16).ok()?;

    let sig_arr = crate::config::decode_hex::<64>(lease_sig_hex)?;
    let vk = VerifyingKey::from_bytes(pubkey).ok()?;
    let sig = Signature::from_bytes(&sig_arr);
    let mut msg = Vec::with_capacity(LEASE_DOMAIN.len() + lease_body.len());
    msg.extend_from_slice(LEASE_DOMAIN);
    msg.extend_from_slice(lease_body.as_bytes());
    vk.verify(&msg, &sig).ok()?;
    Some(leased_until)
}

fn post_server(server_url: &str, path: &str, key: &str, device_id: &str) -> Option<ServerActivateResp> {
    let host_name = hostname::get()
        .ok()
        .and_then(|h| h.into_string().ok())
        .unwrap_or_else(|| "Desktop".to_string());
    let body = serde_json::json!({
        "key": key,
        "device_id": device_id,
        "platform": platform_name(),
        "device_name": host_name,
        "app_version": env!("CARGO_PKG_VERSION"),
    })
    .to_string();

    let mut cmd = Command::new("curl");
    cmd.args([
        "-sS",
        "--max-time",
        "8",
        "-X",
        "POST",
        "-H",
        "Content-Type: application/json",
        "-d",
        &body,
        &format!("{server_url}{path}"),
    ]);
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    let out = cmd.output().ok()?;
    if out.stdout.is_empty() {
        return None;
    }
    serde_json::from_slice(&out.stdout).ok()
}

pub fn load_and_verify() -> LicenseState {
    let mut rec = load_stored_record().unwrap_or_default();
    let server_url = resolve_server_url(&rec);
    let device_id = ensure_device_id(&mut rec);
    let now_day = current_day();
    if now_day > rec.high_water_day {
        rec.high_water_day = now_day;
        let _ = save_stored_record(&rec);
    }
    let Some(ref raw_key) = rec.key else {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            server_url,
            ..Default::default()
        };
    };
    let payload = match verify_license_with(
        raw_key,
        now_day,
        rec.high_water_day,
        &LICENSE_PUBKEY,
        REVOKED_LICENSE_IDS,
        required_platform_flag(),
    ) {
        Ok(p) => p,
        Err(reason) => {
            LICENSE_ACTIVE.store(false, Ordering::Relaxed);
            return LicenseState {
                is_activated: false,
                payload: None,
                error: Some(reason),
                server_url,
                ..Default::default()
            };
        }
    };

    // Attempt live server heartbeat first to enforce instant remote revoke/suspend/kick
    if let Some(resp) = post_server(&server_url, "/api/v1/heartbeat", raw_key, &device_id) {
        if !resp.ok {
            rec.lease = None;
            rec.lease_sig = None;
            let _ = save_stored_record(&rec);
            LICENSE_ACTIVE.store(false, Ordering::Relaxed);
            return LicenseState {
                is_activated: false,
                payload: None,
                error: Some(resp.error.unwrap_or_else(|| "License revoked or suspended".into())),
                server_url,
                ..Default::default()
            };
        }
        if let (Some(l), Some(s)) = (resp.lease, resp.lease_sig) {
            if verify_lease(&l, &s, &payload.license_id_hex(), &device_id, current_epoch_secs(), &LICENSE_PUBKEY) {
                rec.lease = Some(l);
                rec.lease_sig = Some(s);
                rec.plan = resp.plan.clone().or(rec.plan);
                let _ = save_stored_record(&rec);
                LICENSE_ACTIVE.store(true, Ordering::Relaxed);
                return LicenseState {
                    is_activated: true,
                    payload: Some(payload),
                    error: None,
                    server_url,
                    plan: rec.plan,
                    copies_used: resp.copies_used,
                    max_copies: resp.max_copies,
                };
            }
        }
    }

    // Offline fallback: accept if valid Ed25519-signed lease is within 72h grace window
    let lease_ok = match (&rec.lease, &rec.lease_sig) {
        (Some(l), Some(s)) => verify_lease(l, s, &payload.license_id_hex(), &device_id, current_epoch_secs(), &LICENSE_PUBKEY),
        _ => false,
    };
    LICENSE_ACTIVE.store(lease_ok, Ordering::Relaxed);
    if lease_ok {
        LicenseState {
            is_activated: true,
            payload: Some(payload),
            error: None,
            server_url,
            ..Default::default()
        }
    } else {
        LicenseState {
            is_activated: false,
            payload: None,
            error: Some("License lease expired — connect online to verify activation.".into()),
            server_url,
            ..Default::default()
        }
    }
}

fn percent_decode(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(hex_str) = std::str::from_utf8(&bytes[i + 1..i + 3]) {
                if let Ok(val) = u8::from_str_radix(hex_str, 16) {
                    out.push(val);
                    i += 3;
                    continue;
                }
            }
        } else if bytes[i] == b'+' {
            out.push(b' ');
            i += 1;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn parse_activation_input(raw: &str) -> (String, Option<String>) {
    let trimmed = raw.trim();
    if trimmed.to_ascii_lowercase().starts_with("gpp://activate") {
        if let Some((_, query)) = trimmed.split_once('?') {
            let mut key = None;
            let mut server = None;
            for pair in query.split('&') {
                if let Some((k, v)) = pair.split_once('=') {
                    let decoded = percent_decode(v).trim().to_string();
                    match k {
                        "key" if !decoded.is_empty() => key = Some(decoded),
                        "server" if !decoded.is_empty() => {
                            server = Some(decoded.trim_end_matches('/').to_string());
                        }
                        _ => {}
                    }
                }
            }
            if let Some(k) = key {
                return (k, server);
            }
        }
    }
    (trimmed.to_string(), None)
}

pub fn activate_key(raw_key: &str, server_url_input: &str) -> LicenseState {
    let mut rec = load_stored_record().unwrap_or_default();
    let (parsed_key, parsed_server) = parse_activation_input(raw_key);
    let server_url = server_url_input.trim().trim_end_matches('/').to_string();
    let effective_url = if !server_url.is_empty() {
        rec.server_url = Some(server_url.clone());
        server_url
    } else if let Some(uri_server) = parsed_server {
        rec.server_url = Some(uri_server.clone());
        uri_server
    } else {
        resolve_server_url(&rec)
    };
    let device_id = ensure_device_id(&mut rec);
    let now_day = current_day();
    let high_water = rec.high_water_day.max(now_day);

    let payload = match verify_license_with(
        &parsed_key,
        now_day,
        high_water,
        &LICENSE_PUBKEY,
        REVOKED_LICENSE_IDS,
        required_platform_flag(),
    ) {
        Ok(p) => p,
        Err(reason) => {
            LICENSE_ACTIVE.store(false, Ordering::Relaxed);
            return LicenseState {
                is_activated: false,
                payload: None,
                error: Some(reason),
                server_url: effective_url,
                ..Default::default()
            };
        }
    };

    let normalized = parsed_key.trim().to_ascii_uppercase();
    let Some(resp) = post_server(&effective_url, "/api/v1/activate", &normalized, &device_id) else {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Cannot reach license server".into()),
            server_url: effective_url,
            ..Default::default()
        };
    };
    if !resp.ok {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some(resp.error.unwrap_or_else(|| "License rejected by server".into())),
            server_url: effective_url,
            ..Default::default()
        };
    }

    let (Some(lease), Some(lease_sig)) = (resp.lease, resp.lease_sig) else {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Server response missing signed lease".into()),
            server_url: effective_url,
            ..Default::default()
        };
    };
    if !verify_lease(&lease, &lease_sig, &payload.license_id_hex(), &device_id, current_epoch_secs(), &LICENSE_PUBKEY) {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Invalid server lease signature".into()),
            server_url: effective_url,
            ..Default::default()
        };
    }

    rec.key = Some(normalized);
    rec.lease = Some(lease);
    rec.lease_sig = Some(lease_sig);
    rec.plan = resp.plan.clone();
    rec.high_water_day = high_water;
    if let Err(e) = save_stored_record(&rec) {
        LICENSE_ACTIVE.store(false, Ordering::Relaxed);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some(format!("Failed to save license securely: {e}")),
            server_url: effective_url,
            ..Default::default()
        };
    }
    LICENSE_ACTIVE.store(true, Ordering::Relaxed);
    LicenseState {
        is_activated: true,
        payload: Some(payload),
        error: None,
        server_url: effective_url,
        plan: rec.plan,
        copies_used: resp.copies_used,
        max_copies: resp.max_copies,
    }
}

pub fn deactivate_key() -> LicenseState {
    let mut rec = load_stored_record().unwrap_or_default();
    let server_url = resolve_server_url(&rec);
    if let (Some(ref k), Some(ref dev)) = (&rec.key, &rec.device_id) {
        let _ = post_server(&server_url, "/api/v1/deactivate", k, dev);
    }
    rec.key = None;
    rec.lease = None;
    rec.lease_sig = None;
    let _ = save_stored_record(&rec);
    LICENSE_ACTIVE.store(false, Ordering::Relaxed);
    LicenseState {
        server_url,
        ..Default::default()
    }
}

fn load_stored_record() -> Result<StoredLicenseRecord, String> {
    let raw_opt = load_protected_blob()?;
    let Some(bytes) = raw_opt else {
        return Ok(StoredLicenseRecord::default());
    };
    serde_json::from_slice(&bytes).map_err(|e| format!("Invalid license store: {e}"))
}

fn save_stored_record(rec: &StoredLicenseRecord) -> Result<(), String> {
    let data = serde_json::to_vec(rec).map_err(|e| format!("Serialize license failed: {e}"))?;
    save_protected_blob(&data)
}

#[cfg(target_os = "windows")]
fn load_protected_blob() -> Result<Option<Vec<u8>>, String> {
    win_license_dpapi::load_blob()
}

#[cfg(target_os = "windows")]
fn save_protected_blob(data: &[u8]) -> Result<(), String> {
    win_license_dpapi::save_blob(data)
}

#[cfg(not(target_os = "windows"))]
fn load_protected_blob() -> Result<Option<Vec<u8>>, String> {
    let Some(path) = crate::config::app_data_dir().map(|d| d.join("license.dat")) else {
        return Ok(None);
    };
    if !path.exists() {
        return Ok(None);
    }
    Ok(Some(fs::read(path).map_err(|e| e.to_string())?))
}

#[cfg(not(target_os = "windows"))]
fn save_protected_blob(data: &[u8]) -> Result<(), String> {
    let path = crate::config::app_data_dir()
        .map(|d| d.join("license.dat"))
        .ok_or_else(|| "Config directory unavailable".to_string())?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    #[cfg(unix)]
    {
        use std::io::Write;
        use std::os::unix::fs::OpenOptionsExt;
        let mut f = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&path)
            .map_err(|e| e.to_string())?;
        f.write_all(data).map_err(|e| e.to_string())?;
    }
    #[cfg(not(unix))]
    {
        fs::write(&path, data).map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[cfg(target_os = "windows")]
mod win_license_dpapi {
    use std::fs;
    use std::ptr;

    #[repr(C)]
    struct CryptoApiBlob {
        cb_data: u32,
        pb_data: *mut u8,
    }

    #[link(name = "crypt32")]
    extern "system" {
        fn CryptProtectData(
            data_in: *const CryptoApiBlob,
            sz_data_descr: *const u16,
            optional_entropy: *const CryptoApiBlob,
            pv_reserved: *mut core::ffi::c_void,
            prompt_struct: *mut core::ffi::c_void,
            dw_flags: u32,
            data_out: *mut CryptoApiBlob,
        ) -> i32;

        fn CryptUnprotectData(
            data_in: *const CryptoApiBlob,
            ppsz_data_descr: *mut *mut u16,
            optional_entropy: *const CryptoApiBlob,
            pv_reserved: *mut core::ffi::c_void,
            prompt_struct: *mut core::ffi::c_void,
            dw_flags: u32,
            data_out: *mut CryptoApiBlob,
        ) -> i32;
    }

    #[link(name = "kernel32")]
    extern "system" {
        fn LocalFree(hmem: *mut core::ffi::c_void) -> *mut core::ffi::c_void;
    }

    const CRYPTPROTECT_UI_FORBIDDEN: u32 = 0x01;
    const ENTROPY: &[u8] = b"gamepad-pro-license-dpapi-v1";

    fn blob_path() -> Option<std::path::PathBuf> {
        crate::config::app_data_dir().map(|d| d.join("license.dpapi"))
    }

    pub fn load_blob() -> Result<Option<Vec<u8>>, String> {
        let Some(path) = blob_path() else {
            return Ok(None);
        };
        if !path.exists() {
            return Ok(None);
        }
        let mut enc = fs::read(&path).map_err(|e| format!("Read license DPAPI failed: {e}"))?;
        if enc.is_empty() {
            return Ok(None);
        }
        let mut entropy = ENTROPY.to_vec();
        unsafe {
            let in_blob = CryptoApiBlob {
                cb_data: enc.len() as u32,
                pb_data: enc.as_mut_ptr(),
            };
            let ent_blob = CryptoApiBlob {
                cb_data: entropy.len() as u32,
                pb_data: entropy.as_mut_ptr(),
            };
            let mut out_blob = CryptoApiBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptUnprotectData(
                &in_blob,
                ptr::null_mut(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            );
            if ok == 0 {
                return Err("DPAPI decrypt failed".into());
            }
            let slice = std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize);
            let result = slice.to_vec();
            LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
            Ok(Some(result))
        }
    }

    pub fn save_blob(data: &[u8]) -> Result<(), String> {
        let path = blob_path().ok_or_else(|| "Config directory unavailable".to_string())?;
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut plain = data.to_vec();
        let mut entropy = ENTROPY.to_vec();
        unsafe {
            let in_blob = CryptoApiBlob {
                cb_data: plain.len() as u32,
                pb_data: plain.as_mut_ptr(),
            };
            let ent_blob = CryptoApiBlob {
                cb_data: entropy.len() as u32,
                pb_data: entropy.as_mut_ptr(),
            };
            let mut out_blob = CryptoApiBlob {
                cb_data: 0,
                pb_data: ptr::null_mut(),
            };
            let ok = CryptProtectData(
                &in_blob,
                ptr::null(),
                &ent_blob,
                ptr::null_mut(),
                ptr::null_mut(),
                CRYPTPROTECT_UI_FORBIDDEN,
                &mut out_blob,
            );
            if ok == 0 {
                return Err("DPAPI encrypt failed".into());
            }
            let slice = std::slice::from_raw_parts(out_blob.pb_data, out_blob.cb_data as usize);
            let res = fs::write(&path, slice).map_err(|e| format!("Write license DPAPI failed: {e}"));
            LocalFree(out_blob.pb_data as *mut core::ffi::c_void);
            res
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TEST_PUBKEY: [u8; 32] = [
        0x21, 0x52, 0xf8, 0xd1, 0x9b, 0x79, 0x1d, 0x24,
        0x45, 0x32, 0x42, 0xe1, 0x5f, 0x2e, 0xab, 0x6c,
        0xb7, 0xcf, 0xfa, 0x7b, 0x6a, 0x5e, 0xd3, 0x00,
        0x97, 0x96, 0x0e, 0x06, 0x98, 0x81, 0xdb, 0x12,
    ];
    const LIFETIME_KEY: &str = "GPP1-047H2-8HK8H-APC03-40004-QDRKV-ZR5WS-CFKC2-Y9VGC-83E62-F38EN-N3AS0-MCTR0-HTRA6-GEW0V-KER0A-4BZGM-Y760B-C3JM6-HVTH2-J0RVC-WFETY-N6WJZ-FB3XW-P7YAA-0WWWG";
    const TIMED_KEY: &str = "GPP1-047TN-EYCVQ-QFY03-407TE-FTXPK-S13H9-TNY4A-E47HP-G2HMF-8K4JY-0R8QE-24MPB-ES07W-AMN1C-56ZS8-R49BJ-8KXYT-RGJW1-C1WV3-S5S4S-ECTEM-Y87MN-2BT0W-Z4SM4-1NMNA";

    #[test]
    fn verifies_cross_platform_lifetime_vector() {
        let p = verify_license_with(LIFETIME_KEY, 200, 0, &TEST_PUBKEY, &[], FLAG_WINDOWS)
            .expect("lifetime vector must verify");
        assert_eq!(p.license_id_hex(), "112233445566");
        assert!(p.is_lifetime());
        assert_eq!(p.flags, 0x0F);
    }

    fn signed_lease(status: &str, leased_until: i64) -> (String, String, [u8; 32]) {
        use ed25519_dalek::{Signer, SigningKey};
        let signing = SigningKey::from_bytes(&[7u8; 32]);
        let body = format!("LEASE1|112233445566|android-testdevice|{status}|{leased_until}|0f");
        let mut msg = Vec::new();
        msg.extend_from_slice(LEASE_DOMAIN);
        msg.extend_from_slice(body.as_bytes());
        let sig_hex = crate::config::encode_hex(&signing.sign(&msg).to_bytes());
        (body, sig_hex, signing.verifying_key().to_bytes())
    }

    #[test]
    fn lease_bearer_accepts_valid_signed_lease() {
        let now = 1_700_000_000i64;
        let (body, sig, pubkey) = signed_lease("active", now + 3600);
        assert_eq!(
            verify_lease_bearer_with(&body, &sig, now, &pubkey),
            Some(now + 3600)
        );
        // The production entry point pins LICENSE_PUBKEY, so a lease
        // signed by any other key is rejected there.
        assert_eq!(verify_lease_bearer(&body, &sig, now), None);
    }

    #[test]
    fn lease_bearer_rejects_expired_and_inactive() {
        let now = 1_700_000_000i64;
        for leased_until in [now - 1, now] {
            let (body, sig, pubkey) = signed_lease("active", leased_until);
            assert_eq!(verify_lease_bearer_with(&body, &sig, now, &pubkey), None);
        }
        let (body, sig, pubkey) = signed_lease("suspended", now + 3600);
        assert_eq!(verify_lease_bearer_with(&body, &sig, now, &pubkey), None);
    }

    #[test]
    fn lease_bearer_rejects_tampered_body_and_signature() {
        let now = 1_700_000_000i64;
        let (body, sig, pubkey) = signed_lease("active", now + 3600);
        // Extending the expiry or swapping the device after signing
        // breaks the signature.
        let tampered = body.replace(&(now + 3600).to_string(), &(now + 86_400).to_string());
        assert_eq!(verify_lease_bearer_with(&tampered, &sig, now, &pubkey), None);
        let tampered = body.replace("android-testdevice", "android-otherdevice");
        assert_eq!(verify_lease_bearer_with(&tampered, &sig, now, &pubkey), None);
        // Flipping one signature hex digit.
        let mut bad_sig = sig.clone();
        let first = if bad_sig.starts_with('0') { "1" } else { "0" };
        bad_sig.replace_range(0..1, first);
        assert_eq!(verify_lease_bearer_with(&body, &bad_sig, now, &pubkey), None);
        assert_eq!(
            verify_lease_bearer_with(&body, &"00".repeat(64), now, &pubkey),
            None
        );
    }

    #[test]
    fn lease_bearer_rejects_missing_and_garbage() {
        let now = 1_700_000_000i64;
        let (body, sig, pubkey) = signed_lease("active", now + 3600);
        for (b, s) in [
            ("", ""),
            ("garbage", sig.as_str()),
            (body.as_str(), ""),
            (body.as_str(), "not-hex"),
            ("LEASE1|112233445566|android-testdevice|active", sig.as_str()),
            (
                "LEASE1|112233445566|android-testdevice|active|9999999999|0f|extra",
                sig.as_str(),
            ),
            ("LEASE2|112233445566|android-testdevice|active|9999999999|0f", sig.as_str()),
            ("LEASE1|xyz|android-testdevice|active|9999999999|0f", sig.as_str()),
            ("LEASE1|112233445566||active|9999999999|0f", sig.as_str()),
            ("LEASE1|112233445566|android-testdevice|active|soon|0f", sig.as_str()),
            ("LEASE1|112233445566|android-testdevice|active|9999999999|zz", sig.as_str()),
        ] {
            assert_eq!(
                verify_lease_bearer_with(b, s, now, &pubkey),
                None,
                "body={b:?} sig={s:?}"
            );
        }
    }

    #[test]
    fn rejects_expired_and_rollback_and_revoked() {
        assert!(verify_license_with(TIMED_KEY, 400, 0, &TEST_PUBKEY, &[], FLAG_WINDOWS).is_ok());
        assert!(verify_license_with(TIMED_KEY, 501, 0, &TEST_PUBKEY, &[], FLAG_WINDOWS).is_err());
        assert!(verify_license_with(TIMED_KEY, 300, 505, &TEST_PUBKEY, &[], FLAG_WINDOWS).is_err());
        assert!(verify_license_with(
            LIFETIME_KEY,
            200,
            0,
            &TEST_PUBKEY,
            &[[0x11, 0x22, 0x33, 0x44, 0x55, 0x66]],
            FLAG_WINDOWS
        )
        .is_err());
    }
}
