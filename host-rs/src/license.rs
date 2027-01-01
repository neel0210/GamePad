#[cfg(not(target_os = "windows"))]
use std::fs;
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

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
pub const FLAG_ACCENT_THEMES: u8 = 0x08;
#[allow(dead_code)]
pub const FLAG_IOS: u8 = 0x10;

pub const DEFAULT_SERVER_URL: &str = match option_env!("GAMEPAD_LICENSE_URL") {
    Some(url) => url,
    _ => "",
};

const K2_MASK: [u8; 8] = [0x6d, 0x5a, 0x9e, 0x3b, 0xc1, 0xf4, 0x28, 0x71];

const PUB_SHARD: [u8; 32] = [
    0x38, 0x7e, 0x6f, 0xd9, 0xa3, 0xa4, 0x3e, 0xe5,
    0x41, 0xb2, 0x49, 0xc5, 0xf1, 0x76, 0xdb, 0x6c,
    0x41, 0xfa, 0x44, 0xf8, 0x03, 0x95, 0x11, 0x08,
    0xd4, 0x83, 0xba, 0x2c, 0xc5, 0xc8, 0x9e, 0x0b,
];

const LIC_SHARD: [u8; 19] = [
    0xed, 0xe9, 0x7e, 0x26, 0x82, 0x7b, 0x95, 0xe8,
    0x52, 0x12, 0x04, 0x96, 0x36, 0xcb, 0x4a, 0x80,
    0xac, 0x29, 0xe3,
];

const LSE_SHARD: [u8; 21] = [
    0x41, 0x4b, 0xce, 0xa4, 0x16, 0xf9, 0x65, 0xaa,
    0x8e, 0x70, 0xf4, 0xf4, 0x22, 0x25, 0x38, 0x3c,
    0xf3, 0xf7, 0x85, 0x00, 0x36,
];

#[inline(never)]
fn reconstruct_pubkey() -> Zeroizing<[u8; 32]> {
    let mut out = Zeroizing::new([0u8; 32]);
    for i in 0..32 {
        let m = (((i * 37) ^ 0xA5) & 0xFF) as u8;
        out[i] = std::hint::black_box(PUB_SHARD[i]) ^ m ^ K2_MASK[i & 7];
    }
    out
}

#[inline(never)]
fn reconstruct_lic_domain() -> Zeroizing<[u8; 19]> {
    let mut out = Zeroizing::new([0u8; 19]);
    for i in 0..19 {
        let m = (((i * 53) ^ 0xC7) & 0xFF) as u8;
        out[i] = std::hint::black_box(LIC_SHARD[i]) ^ m ^ K2_MASK[i & 7];
    }
    out
}

#[inline(never)]
fn reconstruct_lease_domain() -> Zeroizing<[u8; 21]> {
    let mut out = Zeroizing::new([0u8; 21]);
    for i in 0..21 {
        let m = (((i * 59) ^ 0x6B) & 0xFF) as u8;
        out[i] = std::hint::black_box(LSE_SHARD[i]) ^ m ^ K2_MASK[i & 7];
    }
    out
}

/// Compiled-in revocation list (6-byte license IDs).
const REVOKED_LICENSE_IDS: &[[u8; 6]] = &[];

/// Monotonic + persisted high-water unix timestamp to block host clock rollback.
static HIGH_WATER_UNIX: AtomicU64 = AtomicU64::new(0);

fn monotonic_floor_unix() -> u64 {
    static BOOT: OnceLock<(Instant, u64)> = OnceLock::new();
    let wall = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    let (t0, u0) = BOOT.get_or_init(|| (Instant::now(), wall));
    let mono = u0.saturating_add(t0.elapsed().as_secs());
    wall.max(mono)
}

pub fn current_epoch_secs() -> u64 {
    let now = monotonic_floor_unix();
    let prev = HIGH_WATER_UNIX.fetch_max(now, Ordering::Relaxed);
    now.max(prev)
}

pub fn effective_now_unix() -> i64 {
    current_epoch_secs().min(i64::MAX as u64) as i64
}

fn note_persisted_high_water_unix(ts: u64) {
    if ts > 0 {
        HIGH_WATER_UNIX.fetch_max(ts, Ordering::Relaxed);
    }
}

/// Authenticated per-process runtime entitlement state (prevents single-byte boolean patching).
struct SignedRuntimeClaim {
    leased_until_unix: i64,
    flags: u32,
    tag: [u8; 32],
}

fn runtime_hmac_secret() -> &'static [u8; 32] {
    static SECRET: OnceLock<[u8; 32]> = OnceLock::new();
    SECRET.get_or_init(|| {
        let mut s = [0u8; 32];
        if getrandom::fill(&mut s).is_err() {
            let t = monotonic_floor_unix().to_le_bytes();
            for (i, b) in s.iter_mut().enumerate() {
                *b = t[i & 7] ^ ((i as u8).wrapping_mul(0x5B));
            }
        }
        s
    })
}

fn compute_runtime_tag(leased_until_unix: i64, flags: u32) -> [u8; 32] {
    crate::crypto::hmac_sha256_3(
        runtime_hmac_secret(),
        b"gp-rt-claim-v2",
        &leased_until_unix.to_be_bytes(),
        &flags.to_be_bytes(),
        &[],
    )
}

fn runtime_claim_slot() -> &'static Mutex<Option<SignedRuntimeClaim>> {
    static SLOT: OnceLock<Mutex<Option<SignedRuntimeClaim>>> = OnceLock::new();
    SLOT.get_or_init(|| Mutex::new(None))
}

fn set_runtime_claim(active: Option<(i64, u32)>) {
    let next = active.map(|(leased_until_unix, flags)| SignedRuntimeClaim {
        leased_until_unix,
        flags,
        tag: compute_runtime_tag(leased_until_unix, flags),
    });
    if let Ok(mut guard) = runtime_claim_slot().lock() {
        *guard = next;
    }
}

#[inline(always)]
fn verified_runtime_flags() -> Option<u32> {
    let (leased_until, flags, tag) = {
        let Ok(guard) = runtime_claim_slot().lock() else {
            return None;
        };
        let claim = guard.as_ref()?;
        (claim.leased_until_unix, claim.flags, claim.tag)
    };
    let now = effective_now_unix();
    if now >= leased_until {
        return None;
    }
    if (flags & u32::from(required_platform_flag())) == 0 {
        return None;
    }
    let expected = compute_runtime_tag(leased_until, flags);
    if !crate::crypto::ct_eq(&tag, &expected) {
        return None;
    }
    Some(flags)
}

#[inline(always)]
pub fn is_runtime_licensed() -> bool {
    verified_runtime_flags().is_some()
}

#[inline(always)]
pub fn runtime_has_accent_themes() -> bool {
    verified_runtime_flags()
        .is_some_and(|flags| (flags & u32::from(FLAG_ACCENT_THEMES)) != 0)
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
    plan: Option<String>,
    high_water_day: u16,
    #[serde(default)]
    high_water_unix: u64,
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

fn is_allowed_server_url(url: &str) -> bool {
    let trimmed = url.trim();
    if trimmed.starts_with("https://") {
        return trimmed.len() > "https://".len();
    }
    #[cfg(debug_assertions)]
    {
        trimmed.starts_with("http://127.0.0.1") || trimmed.starts_with("http://localhost")
    }
    #[cfg(not(debug_assertions))]
    {
        false
    }
}

/// Strictly pinned to build-time `DEFAULT_SERVER_URL` in release builds (debug allows env override).
fn resolve_server_url() -> Option<String> {
    #[cfg(debug_assertions)]
    if let Ok(env_url) = std::env::var("GAMEPAD_LICENSE_URL") {
        let clean = env_url.trim().trim_end_matches('/').to_string();
        if is_allowed_server_url(&clean) {
            return Some(clean);
        }
    }
    let compiled = DEFAULT_SERVER_URL.trim().trim_end_matches('/').to_string();
    if is_allowed_server_url(&compiled) {
        Some(compiled)
    } else {
        None
    }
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
        if c == '-' || c.is_ascii_whitespace() || c == '=' {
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
    let lic_dom = reconstruct_lic_domain();
    let mut msg = Vec::with_capacity(lic_dom.len() + PAYLOAD_LEN);
    msg.extend_from_slice(&*lic_dom);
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
) -> Option<(i64, u32)> {
    let now_unix = now_secs.min(i64::MAX as u64) as i64;
    let (leased_until, flags) = verify_lease_bearer_with(lease_body, lease_sig_hex, now_unix, pubkey)?;
    let parts: Vec<&str> = lease_body.split('|').collect();
    if !parts[1].eq_ignore_ascii_case(expected_license_id) || parts[2] != expected_device_id {
        return None;
    }
    Some((leased_until, flags))
}

/// Verify a server-issued lease presented by a peer as entitlement proof,
/// returning `(leased_until_unix, flags)` when valid and unexpired.
pub fn verify_lease_bearer(lease_body: &str, lease_sig_hex: &str, now_unix: i64) -> Option<(i64, u32)> {
    let pubkey = reconstruct_pubkey();
    verify_lease_bearer_with(lease_body, lease_sig_hex, now_unix, &pubkey)
}

fn verify_lease_bearer_with(
    lease_body: &str,
    lease_sig_hex: &str,
    now_unix: i64,
    pubkey: &[u8; 32],
) -> Option<(i64, u32)> {
    if lease_body.is_empty() || lease_body.len() > 512 {
        return None;
    }
    let parts: Vec<&str> = lease_body.split('|').collect();
    if parts.len() != 6 || parts[0] != "LEASE1" {
        return None;
    }
    if parts[1].len() != 12 {
        return None;
    }
    let license_id = crate::config::decode_hex::<6>(parts[1])?;
    if REVOKED_LICENSE_IDS.iter().any(|id| id == &license_id) {
        return None;
    }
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
    if now_unix >= leased_until {
        return None;
    }
    let flags_raw = parts[5].trim();
    let flags_hex = flags_raw
        .strip_prefix("0x")
        .or_else(|| flags_raw.strip_prefix("0X"))
        .unwrap_or(flags_raw);
    if flags_hex.is_empty() || flags_hex.len() > 8 {
        return None;
    }
    let flags = u32::from_str_radix(flags_hex, 16).ok()?;

    let sig_arr = crate::config::decode_hex::<64>(lease_sig_hex)?;
    let vk = VerifyingKey::from_bytes(pubkey).ok()?;
    let sig = Signature::from_bytes(&sig_arr);
    let lease_dom = reconstruct_lease_domain();
    let mut msg = Vec::with_capacity(lease_dom.len() + lease_body.len());
    msg.extend_from_slice(&*lease_dom);
    msg.extend_from_slice(lease_body.as_bytes());
    vk.verify(&msg, &sig).ok()?;
    Some((leased_until, flags))
}

fn detect_device_metadata() -> (String, String, &'static str) {
    static META: OnceLock<(String, String)> = OnceLock::new();
    let (model, os_ver) = META.get_or_init(|| {
        #[cfg(target_os = "macos")]
        {
            let run = |prog: &str, args: &[&str]| -> String {
                Command::new(prog)
                    .args(args)
                    .output()
                    .ok()
                    .filter(|o| o.status.success())
                    .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
                    .unwrap_or_default()
            };
            let m = run("sysctl", &["-n", "hw.model"]);
            let v = run("sw_vers", &["-productVersion"]);
            let os = if v.is_empty() {
                "macOS".to_string()
            } else {
                format!("macOS {v}")
            };
            (m, os)
        }
        #[cfg(target_os = "windows")]
        {
            use std::os::windows::process::CommandExt;
            let run_ps = |script: &str| -> String {
                Command::new("powershell")
                    .args(["-NoProfile", "-Command", script])
                    .creation_flags(0x0800_0000)
                    .output()
                    .ok()
                    .filter(|o| o.status.success())
                    .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
                    .unwrap_or_default()
            };
            let m = run_ps("(Get-CimInstance Win32_ComputerSystem).Model");
            let v = run_ps("[System.Environment]::OSVersion.VersionString");
            let model = if m.is_empty() {
                std::env::var("PROCESSOR_IDENTIFIER").unwrap_or_default()
            } else {
                m
            };
            (model, v)
        }
        #[cfg(not(any(target_os = "macos", target_os = "windows")))]
        {
            (String::new(), std::env::consts::OS.to_string())
        }
    });
    (model.clone(), os_ver.clone(), std::env::consts::ARCH)
}

fn post_server(server_url: &str, path: &str, key: &str, device_id: &str) -> Option<ServerActivateResp> {
    if !is_allowed_server_url(server_url) {
        return None;
    }
    let host_name = hostname::get()
        .ok()
        .and_then(|h| h.into_string().ok())
        .unwrap_or_else(|| "Desktop".to_string());
    let (device_model, os_version, arch) = detect_device_metadata();
    let app_ver = crate::updater::current_app_version();
    let body = serde_json::json!({
        "key": key,
        "device_id": device_id,
        "platform": platform_name(),
        "device_name": host_name,
        "device_model": device_model,
        "os_version": os_version,
        "arch": arch,
        "app_version": app_ver,
    })
    .to_string();

    let mut cmd = Command::new("curl");
    let full_url = format!("{server_url}{path}");
    if server_url.starts_with("https://") {
        cmd.args(["--proto", "=https", "--tlsv1.2"]);
    }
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
        "--",
        &full_url,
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
    note_persisted_high_water_unix(rec.high_water_unix);
    let now_secs = current_epoch_secs();
    let now_day = current_day();
    let mut dirty = false;
    if now_day > rec.high_water_day {
        rec.high_water_day = now_day;
        dirty = true;
    }
    if now_secs > rec.high_water_unix {
        rec.high_water_unix = now_secs;
        dirty = true;
    }
    let device_id = ensure_device_id(&mut rec);
    let Some(raw_key) = rec.key.clone() else {
        if dirty {
            let _ = save_stored_record(&rec);
        }
        set_runtime_claim(None);
        return LicenseState::default();
    };

    let pubkey = reconstruct_pubkey();
    let payload = match verify_license_with(
        &raw_key,
        now_day,
        rec.high_water_day,
        &pubkey,
        REVOKED_LICENSE_IDS,
        required_platform_flag(),
    ) {
        Ok(p) => p,
        Err(reason) => {
            if dirty {
                let _ = save_stored_record(&rec);
            }
            set_runtime_claim(None);
            return LicenseState {
                is_activated: false,
                payload: None,
                error: Some(reason),
                ..Default::default()
            };
        }
    };

    if let Some(server_url) = resolve_server_url() {
        if let Some(resp) = post_server(&server_url, "/api/v1/heartbeat", &raw_key, &device_id) {
            if !resp.ok {
                rec.lease = None;
                rec.lease_sig = None;
                let _ = save_stored_record(&rec);
                set_runtime_claim(None);
                return LicenseState {
                    is_activated: false,
                    payload: None,
                    error: Some(resp.error.unwrap_or_else(|| "License revoked or suspended".into())),
                    ..Default::default()
                };
            }
            if let (Some(l), Some(s)) = (resp.lease, resp.lease_sig) {
                if let Some((until, lease_flags)) = verify_lease(
                    &l,
                    &s,
                    &payload.license_id_hex(),
                    &device_id,
                    current_epoch_secs(),
                    &pubkey,
                ) {
                    rec.lease = Some(l);
                    rec.lease_sig = Some(s);
                    rec.plan = resp.plan.clone().or(rec.plan);
                    let _ = save_stored_record(&rec);
                    let eff_flags = u32::from(payload.flags) & lease_flags;
                    set_runtime_claim(Some((until, eff_flags)));
                    return LicenseState {
                        is_activated: true,
                        payload: Some(payload),
                        error: None,
                        plan: rec.plan,
                        copies_used: resp.copies_used,
                        max_copies: resp.max_copies,
                    };
                }
            }
        }
    }

    if dirty {
        let _ = save_stored_record(&rec);
    }

    // Offline fallback: valid only while stored server-signed lease is unexpired
    let lease_claim = match (&rec.lease, &rec.lease_sig) {
        (Some(l), Some(s)) => verify_lease(
            l,
            s,
            &payload.license_id_hex(),
            &device_id,
            current_epoch_secs(),
            &pubkey,
        ),
        _ => None,
    };
    if let Some((until, lease_flags)) = lease_claim {
        let eff_flags = u32::from(payload.flags) & lease_flags;
        set_runtime_claim(Some((until, eff_flags)));
        LicenseState {
            is_activated: true,
            payload: Some(payload),
            error: None,
            plan: rec.plan,
            ..Default::default()
        }
    } else {
        set_runtime_claim(None);
        LicenseState {
            is_activated: false,
            payload: None,
            error: Some("License lease expired — connect online to verify activation.".into()),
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

/// Extracts only the `key` parameter from `gpp://activate?key=...`, ignoring any `server=` parameter.
pub fn extract_activation_key(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.to_ascii_lowercase().starts_with("gpp://activate") {
        if let Some((_, query)) = trimmed.split_once('?') {
            for pair in query.split('&') {
                if let Some((k, v)) = pair.split_once('=') {
                    if k == "key" {
                        let decoded = percent_decode(v).trim().to_string();
                        if !decoded.is_empty() {
                            return decoded;
                        }
                    }
                }
            }
        }
    }
    trimmed.to_string()
}

pub fn activate_key(raw_key: &str) -> LicenseState {
    let mut rec = load_stored_record().unwrap_or_default();
    note_persisted_high_water_unix(rec.high_water_unix);
    let parsed_key = extract_activation_key(raw_key);
    let device_id = ensure_device_id(&mut rec);
    let now_secs = current_epoch_secs();
    let now_day = current_day();
    let high_water = rec.high_water_day.max(now_day);
    let pubkey = reconstruct_pubkey();

    let payload = match verify_license_with(
        &parsed_key,
        now_day,
        high_water,
        &pubkey,
        REVOKED_LICENSE_IDS,
        required_platform_flag(),
    ) {
        Ok(p) => p,
        Err(reason) => {
            set_runtime_claim(None);
            return LicenseState {
                is_activated: false,
                payload: None,
                error: Some(reason),
                ..Default::default()
            };
        }
    };

    let Some(effective_url) = resolve_server_url() else {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("License server is not configured in this build".into()),
            ..Default::default()
        };
    };

    let normalized = parsed_key.trim().to_ascii_uppercase();
    let Some(resp) = post_server(&effective_url, "/api/v1/activate", &normalized, &device_id) else {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Cannot reach license server".into()),
            ..Default::default()
        };
    };
    if !resp.ok {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some(resp.error.unwrap_or_else(|| "License rejected by server".into())),
            ..Default::default()
        };
    }

    let (Some(lease), Some(lease_sig)) = (resp.lease, resp.lease_sig) else {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Server response missing signed lease".into()),
            ..Default::default()
        };
    };
    let Some((until, lease_flags)) = verify_lease(
        &lease,
        &lease_sig,
        &payload.license_id_hex(),
        &device_id,
        current_epoch_secs(),
        &pubkey,
    ) else {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some("Invalid server lease signature".into()),
            ..Default::default()
        };
    };

    rec.key = Some(normalized);
    rec.lease = Some(lease);
    rec.lease_sig = Some(lease_sig);
    rec.plan = resp.plan.clone();
    rec.high_water_day = high_water;
    rec.high_water_unix = rec.high_water_unix.max(now_secs);
    if let Err(e) = save_stored_record(&rec) {
        set_runtime_claim(None);
        return LicenseState {
            is_activated: false,
            payload: None,
            error: Some(format!("Failed to save license securely: {e}")),
            ..Default::default()
        };
    }
    let eff_flags = u32::from(payload.flags) & lease_flags;
    set_runtime_claim(Some((until, eff_flags)));
    LicenseState {
        is_activated: true,
        payload: Some(payload),
        error: None,
        plan: rec.plan,
        copies_used: resp.copies_used,
        max_copies: resp.max_copies,
    }
}

pub fn deactivate_key() -> LicenseState {
    let mut rec = load_stored_record().unwrap_or_default();
    if let (Some(server_url), Some(ref k), Some(ref dev)) =
        (resolve_server_url(), &rec.key, &rec.device_id)
    {
        let _ = post_server(&server_url, "/api/v1/deactivate", k, dev);
    }
    rec.key = None;
    rec.lease = None;
    rec.lease_sig = None;
    rec.plan = None;
    let _ = save_stored_record(&rec);
    set_runtime_claim(None);
    LicenseState::default()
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

#[cfg(target_os = "macos")]
const MAC_LIC_SERVICE: &str = "com.gamepad.host.rs.license";
#[cfg(target_os = "macos")]
const MAC_LIC_ACCOUNT: &str = "pro-license-v1";

#[cfg(target_os = "macos")]
fn load_protected_blob() -> Result<Option<Vec<u8>>, String> {
    if let Ok(Some(blob)) = crate::config::mac_keychain_load(MAC_LIC_SERVICE, MAC_LIC_ACCOUNT) {
        if !blob.is_empty() {
            return Ok(Some(blob));
        }
    }
    // Migrate & purge legacy plaintext license.dat if present
    if let Some(legacy_path) = crate::config::app_data_dir().map(|d| d.join("license.dat")) {
        if legacy_path.exists() {
            if let Ok(bytes) = fs::read(&legacy_path) {
                let _ = crate::config::mac_keychain_save(MAC_LIC_SERVICE, MAC_LIC_ACCOUNT, &bytes);
                let _ = fs::remove_file(&legacy_path);
                return Ok(Some(bytes));
            }
        }
    }
    Ok(None)
}

#[cfg(target_os = "macos")]
fn save_protected_blob(data: &[u8]) -> Result<(), String> {
    if let Some(legacy_path) = crate::config::app_data_dir().map(|d| d.join("license.dat")) {
        let _ = fs::remove_file(legacy_path);
    }
    crate::config::mac_keychain_save(MAC_LIC_SERVICE, MAC_LIC_ACCOUNT, data)
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
fn load_protected_blob() -> Result<Option<Vec<u8>>, String> {
    let Some(path) = crate::config::app_data_dir().map(|d| d.join("license.dat")) else {
        return Ok(None);
    };
    if !path.exists() {
        return Ok(None);
    }
    Ok(Some(fs::read(path).map_err(|e| e.to_string())?))
}

#[cfg(not(any(target_os = "windows", target_os = "macos")))]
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
    use sha2::{Digest, Sha256};

    const TEST_PUBKEY: [u8; 32] = [
        0x21, 0x52, 0xf8, 0xd1, 0x9b, 0x79, 0x1d, 0x24,
        0x45, 0x32, 0x42, 0xe1, 0x5f, 0x2e, 0xab, 0x6c,
        0xb7, 0xcf, 0xfa, 0x7b, 0x6a, 0x5e, 0xd3, 0x00,
        0x97, 0x96, 0x0e, 0x06, 0x98, 0x81, 0xdb, 0x12,
    ];
    const LIFETIME_KEY: &str = "GPP1-047H2-8HK8H-APC03-40004-QDRKV-ZR5WS-CFKC2-Y9VGC-83E62-F38EN-N3AS0-MCTR0-HTRA6-GEW0V-KER0A-4BZGM-Y760B-C3JM6-HVTH2-J0RVC-WFETY-N6WJZ-FB3XW-P7YAA-0WWWG";
    const TIMED_KEY: &str = "GPP1-047TN-EYCVQ-QFY03-407TE-FTXPK-S13H9-TNY4A-E47HP-G2HMF-8K4JY-0R8QE-24MPB-ES07W-AMN1C-56ZS8-R49BJ-8KXYT-RGJW1-C1WV3-S5S4S-ECTEM-Y87MN-2BT0W-Z4SM4-1NMNA";

    #[test]
    fn sharded_pubkey_and_domains_reconstruct_bit_exact() {
        let pk = reconstruct_pubkey();
        let digest = crate::config::encode_hex(&Sha256::digest(*pk));
        assert_eq!(
            digest,
            "bab6188b8f082fbfdff28cc14ed53367eb23708887755c20829aacd496d4c889"
        );
        assert_eq!(reconstruct_lic_domain().len(), 19);
        assert_eq!(reconstruct_lease_domain().len(), 21);
    }

    #[test]
    fn extract_activation_key_strips_evil_server_override() {
        let k = extract_activation_key("gpp://activate?server=http://evil.example.com&key=GPP1-ABCD");
        assert_eq!(k, "GPP1-ABCD");
    }

    #[test]
    fn authenticated_runtime_claim_rejects_expired_and_forged_tags() {
        let future = effective_now_unix() + 600;
        let valid_flags = u32::from(required_platform_flag() | FLAG_ACCENT_THEMES);
        set_runtime_claim(Some((future, valid_flags)));
        assert!(is_runtime_licensed());
        assert!(runtime_has_accent_themes());

        // Tamper tag in memory -> rejected
        if let Ok(mut guard) = runtime_claim_slot().lock() {
            if let Some(ref mut c) = *guard {
                c.tag[0] ^= 0xFF;
            }
        }
        assert!(!is_runtime_licensed());
        assert!(!runtime_has_accent_themes());
        set_runtime_claim(None);
    }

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
        let lease_dom = reconstruct_lease_domain();
        let mut msg = Vec::new();
        msg.extend_from_slice(&*lease_dom);
        msg.extend_from_slice(body.as_bytes());
        let sig_hex = crate::config::encode_hex(&signing.sign(&msg).to_bytes());
        (body, sig_hex, signing.verifying_key().to_bytes())
    }

    #[test]
    fn lease_bearer_accepts_valid_signed_lease_and_flags() {
        let now = 1_700_000_000i64;
        let (body, sig, pubkey) = signed_lease("active", now + 3600);
        assert_eq!(
            verify_lease_bearer_with(&body, &sig, now, &pubkey),
            Some((now + 3600, 0x0F))
        );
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
        let tampered = body.replace(&(now + 3600).to_string(), &(now + 86_400).to_string());
        assert_eq!(verify_lease_bearer_with(&tampered, &sig, now, &pubkey), None);
        let tampered = body.replace("android-testdevice", "android-otherdevice");
        assert_eq!(verify_lease_bearer_with(&tampered, &sig, now, &pubkey), None);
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
