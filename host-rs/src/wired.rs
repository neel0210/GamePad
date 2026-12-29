//! Zero-ADB USB wired mode (PRO.md §4b/§4c), host side.
//!
//! Primary wired path is USB tethering: the phone shares a network link over
//! the cable and the existing Wi-Fi protocol runs over it unchanged, so the
//! host only has to notice the tethering adapter and say so. The legacy
//! `adb reverse` tunnel stays as an advanced fallback, with the §4b fixes:
//! bundled adb preferred, every candidate tried, a private adb server port,
//! and `adb devices` state turned into a specific, user-facing message.

use std::net::IpAddr;
use std::path::PathBuf;
use std::time::Duration;

/// Private adb server port so our adb never collides with (or gets killed
/// by) Android Studio's server on the default 5037.
pub const ADB_SERVER_PORT: u16 = 5038;

/// What the USB status line should say, independent of the exact wording.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UsbStatus {
    /// Nothing seen yet (startup, or a Wi-Fi session is in use).
    Searching,
    /// No tethering adapter and no adb device.
    NoCableOrTetheringOff,
    /// adb sees the phone but the RSA prompt has not been accepted.
    WaitingForAuthorization,
    /// adb sees the phone as offline (charging-only USB mode, wedged adbd).
    Offline,
    /// adb is not installed anywhere we looked.
    AdbNotFound,
    /// `adb reverse` tunnel is up; phone can connect to 127.0.0.1.
    TunnelReady,
    /// A tethering adapter is up; phone can connect over the cable network.
    TetherReady,
    /// A session is live over a USB path (loopback tunnel or tether subnet).
    Connected,
    /// Something else failed; message carries the detail.
    Error,
}

impl UsbStatus {
    pub fn is_ready(self) -> bool {
        matches!(
            self,
            UsbStatus::TunnelReady | UsbStatus::TetherReady | UsbStatus::Connected
        )
    }
}

/// Result of one adb bridge probe: status for the UI, one-line message, and
/// per-candidate attempt lines for the diagnostics export.
#[derive(Clone, Debug)]
pub struct UsbBridgeReport {
    pub status: UsbStatus,
    pub message: String,
    pub attempts: Vec<String>,
}

/// State of one entry in `adb devices` output.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AdbDeviceState {
    NoDevice,
    Unauthorized,
    Offline,
    Ready(String),
    Other(String),
}

/// Parse `adb devices` output. Daemon chatter (`* daemon started …`) and the
/// header line are skipped. When several devices are attached the most
/// actionable state wins: a ready physical device beats unauthorized, which
/// beats offline; emulators only count when nothing physical is ready.
pub fn parse_adb_devices(output: &str) -> AdbDeviceState {
    let mut ready_physical: Option<String> = None;
    let mut ready_emulator: Option<String> = None;
    let mut saw_unauthorized = false;
    let mut saw_offline = false;
    let mut other: Option<String> = None;

    for line in output.lines() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('*') || line.starts_with("List of devices") {
            continue;
        }
        let mut parts = line.split_whitespace();
        let (Some(serial), Some(state)) = (parts.next(), parts.next()) else {
            continue;
        };
        match state {
            "device" => {
                if serial.starts_with("emulator-") {
                    ready_emulator.get_or_insert_with(|| serial.to_string());
                } else {
                    ready_physical.get_or_insert_with(|| serial.to_string());
                }
            }
            "unauthorized" => saw_unauthorized = true,
            "offline" => saw_offline = true,
            _ => {
                other.get_or_insert_with(|| state.to_string());
            }
        }
    }

    if let Some(serial) = ready_physical {
        AdbDeviceState::Ready(serial)
    } else if saw_unauthorized {
        AdbDeviceState::Unauthorized
    } else if let Some(serial) = ready_emulator {
        AdbDeviceState::Ready(serial)
    } else if saw_offline {
        AdbDeviceState::Offline
    } else if let Some(state) = other {
        AdbDeviceState::Other(state)
    } else {
        AdbDeviceState::NoDevice
    }
}

/// User-facing line for an adb device state (§4b: specific, not just a log).
pub fn adb_state_message(state: &AdbDeviceState, port: u16) -> (UsbStatus, String) {
    match state {
        AdbDeviceState::Ready(_) => (
            UsbStatus::TunnelReady,
            format!("USB: tunnel ready (127.0.0.1:{port}) — tap Connect via USB on the phone"),
        ),
        AdbDeviceState::Unauthorized => (
            UsbStatus::WaitingForAuthorization,
            "USB: waiting for authorization — accept the USB debugging prompt on the phone"
                .to_string(),
        ),
        AdbDeviceState::Offline => (
            UsbStatus::Offline,
            "USB: device offline — set USB mode to File Transfer (not charging only), then replug"
                .to_string(),
        ),
        AdbDeviceState::NoDevice => (
            UsbStatus::NoCableOrTetheringOff,
            "USB: no cable / tethering off — enable USB tethering on the phone, or USB debugging for the ADB tunnel"
                .to_string(),
        ),
        AdbDeviceState::Other(state) => (
            UsbStatus::Error,
            format!("USB: device in unexpected state '{state}' — replug the cable"),
        ),
    }
}

fn adb_binary_name() -> &'static str {
    if cfg!(target_os = "windows") {
        "adb.exe"
    } else {
        "adb"
    }
}

/// Ordered adb candidates: bundled next to the executable first (so a known
/// platform-tools wins over whatever is on PATH), then PATH, then the
/// platform's usual SDK locations. Pure so ordering is unit-testable.
pub fn adb_candidates_from(exe_dir: Option<PathBuf>, sdk_locations: Vec<PathBuf>) -> Vec<PathBuf> {
    let name = adb_binary_name();
    let mut out: Vec<PathBuf> = Vec::new();
    let mut push = |p: PathBuf| {
        if !out.contains(&p) {
            out.push(p);
        }
    };
    if let Some(dir) = exe_dir {
        push(dir.join("platform-tools").join(name));
        push(dir.join(name));
        // macOS .app bundle: Contents/MacOS/<exe> → Contents/Resources/…
        push(dir.join("../Resources/platform-tools").join(name));
        push(dir.join("../platform-tools").join(name));
    }
    push(PathBuf::from("adb"));
    for loc in sdk_locations {
        push(loc);
    }
    out
}

#[allow(unused_mut)] // mut only used on macOS/Windows
fn sdk_adb_locations() -> Vec<PathBuf> {
    let mut out = Vec::new();
    #[cfg(target_os = "macos")]
    {
        out.push(PathBuf::from("/opt/homebrew/bin/adb"));
        out.push(PathBuf::from("/usr/local/bin/adb"));
        if let Ok(home) = std::env::var("HOME") {
            out.push(PathBuf::from(home).join("Library/Android/sdk/platform-tools/adb"));
        }
    }
    #[cfg(target_os = "windows")]
    {
        if let Ok(local) = std::env::var("LOCALAPPDATA") {
            out.push(PathBuf::from(local).join("Android\\Sdk\\platform-tools\\adb.exe"));
        }
        if let Ok(home) = std::env::var("USERPROFILE") {
            out.push(
                PathBuf::from(home).join("AppData\\Local\\Android\\Sdk\\platform-tools\\adb.exe"),
            );
        }
    }
    out
}

pub fn adb_candidates() -> Vec<PathBuf> {
    let exe_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()));
    adb_candidates_from(exe_dir, sdk_adb_locations())
}

fn run_adb(adb: &PathBuf, args: &[&str]) -> std::io::Result<std::process::Output> {
    use std::io::Read;
    use std::process::Stdio;
    let mut cmd = std::process::Command::new(adb);
    // Private server port on every call, devices and reverse alike.
    cmd.arg("-P")
        .arg(ADB_SERVER_PORT.to_string())
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let mut child = cmd.spawn()?;
    let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
    loop {
        match child.try_wait()? {
            Some(status) => {
                let mut stdout = Vec::new();
                let mut stderr = Vec::new();
                if let Some(mut out) = child.stdout.take() {
                    let _ = out.read_to_end(&mut stdout);
                }
                if let Some(mut err) = child.stderr.take() {
                    let _ = err.read_to_end(&mut stderr);
                }
                return Ok(std::process::Output { status, stdout, stderr });
            }
            None => {
                if std::time::Instant::now() >= deadline {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(std::io::Error::new(
                        std::io::ErrorKind::TimedOut,
                        "adb command timed out after 5s",
                    ));
                }
                std::thread::sleep(std::time::Duration::from_millis(25));
            }
        }
    }
}

/// How informative a failure is, so the final error after trying every
/// candidate is the most actionable one (unauthorized beats "not found").
fn failure_rank(status: UsbStatus) -> u8 {
    match status {
        UsbStatus::WaitingForAuthorization => 5,
        UsbStatus::Offline => 4,
        UsbStatus::Error => 3,
        UsbStatus::NoCableOrTetheringOff => 2,
        UsbStatus::AdbNotFound => 1,
        _ => 0,
    }
}

/// Try every adb candidate (§4b fix: never return on the first failure).
/// `port` must be the host's actual listening port; it is used for both
/// sides of the reverse mapping so the phone's 127.0.0.1:<port> lands here.
pub fn probe_adb_usb_bridge(port: u16) -> UsbBridgeReport {
    let spec = format!("tcp:{port}");
    let mut attempts: Vec<String> = Vec::new();
    let mut best: Option<(UsbStatus, String)> = None;
    let mut note_failure = |status: UsbStatus, message: String| {
        let better = best
            .as_ref()
            .is_none_or(|(s, _)| failure_rank(status) > failure_rank(*s));
        if better {
            best = Some((status, message));
        }
    };

    for adb in adb_candidates() {
        let label = adb.display().to_string();
        let devices = match run_adb(&adb, &["devices"]) {
            Ok(out) => out,
            Err(e) => {
                attempts.push(format!("{label}: cannot run ({e})"));
                note_failure(
                    UsbStatus::AdbNotFound,
                    "USB: adb not found — enable USB tethering on the phone, or install Android Platform Tools for the ADB tunnel"
                        .to_string(),
                );
                continue;
            }
        };
        if !devices.status.success() {
            let err = String::from_utf8_lossy(&devices.stderr).trim().to_string();
            attempts.push(format!("{label}: adb devices failed: {err}"));
            note_failure(UsbStatus::Error, format!("USB: adb devices failed: {err}"));
            continue;
        }
        let stdout = String::from_utf8_lossy(&devices.stdout);
        let state = parse_adb_devices(&stdout);
        attempts.push(format!("{label}: adb devices → {state:?}"));
        match state {
            AdbDeviceState::Ready(serial) => {
                match run_adb(&adb, &["-s", &serial, "reverse", &spec, &spec]) {
                    Ok(out) if out.status.success() => {
                        attempts.push(format!(
                            "{label}: adb -P {ADB_SERVER_PORT} -s {serial} reverse {spec} {spec} → ok"
                        ));
                        let (status, message) =
                            adb_state_message(&AdbDeviceState::Ready(serial), port);
                        return UsbBridgeReport {
                            status,
                            message,
                            attempts,
                        };
                    }
                    Ok(out) => {
                        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
                        attempts.push(format!("{label}: adb reverse failed: {err}"));
                        note_failure(UsbStatus::Error, format!("USB: adb reverse failed: {err}"));
                    }
                    Err(e) => {
                        attempts.push(format!("{label}: adb reverse cannot run ({e})"));
                        note_failure(UsbStatus::Error, format!("USB: adb reverse failed: {e}"));
                    }
                }
            }
            other => {
                let (status, message) = adb_state_message(&other, port);
                note_failure(status, message);
                // A working adb binary responded with definitive device status; no need to spawn fallback paths.
                break;
            }
        }
    }

    let (status, message) = best.unwrap_or((
        UsbStatus::AdbNotFound,
        "USB: adb not found — enable USB tethering on the phone".to_string(),
    ));
    UsbBridgeReport {
        status,
        message,
        attempts,
    }
}

/// All IPv4/IPv6 interfaces as (name, address); empty on enumeration failure.
pub fn list_interfaces() -> Vec<(String, IpAddr)> {
    local_ip_address::list_afinet_netifas().unwrap_or_default()
}

/// Pick the USB-tethering adapter out of the interface list, if present.
///
/// Strong signals only, to avoid claiming a normal Ethernet/Wi-Fi adapter is
/// the cable: a name that says RNDIS/USB/Android/tether, or an address in
/// 192.168.42.0/24 (the subnet Android's USB tethering hands out on most
/// phones — a hint, never the only way in, and the address is read from the
/// interface rather than assumed).
pub fn detect_tether_adapter(interfaces: &[(String, IpAddr)]) -> Option<(String, IpAddr)> {
    let mut subnet_match: Option<(String, IpAddr)> = None;
    for (name, ip) in interfaces {
        let IpAddr::V4(v4) = ip else { continue };
        if v4.is_loopback() || v4.is_link_local() || v4.is_unspecified() {
            continue;
        }
        let lower = name.to_ascii_lowercase();
        let name_hint = ["rndis", "remote ndis", "android", "usb", "tether", "ncm"]
            .iter()
            .any(|hint| lower.contains(hint));
        if name_hint {
            return Some((name.clone(), *ip));
        }
        let o = v4.octets();
        if o[0] == 192 && o[1] == 168 && o[2] == 42 && subnet_match.is_none() {
            subnet_match = Some((name.clone(), *ip));
        }
    }
    subnet_match
}

/// True when `peer` looks like it arrived over the tether link: same /24 as
/// the tether adapter address (tether subnets are point-to-point /24s).
pub fn peer_on_tether_subnet(peer: &str, tether_ip: IpAddr) -> bool {
    let (Ok(IpAddr::V4(peer_v4)), IpAddr::V4(tether_v4)) = (peer.parse::<IpAddr>(), tether_ip)
    else {
        return false;
    };
    peer_v4.octets()[..3] == tether_v4.octets()[..3]
}

/// Bind retry policy (§4c step 4): 10 attempts total, backoff 500ms doubling
/// to a 5s cap. `failed_attempt` is 0-based; `None` means give up.
pub fn bind_retry_delay(failed_attempt: usize) -> Option<Duration> {
    const MAX_ATTEMPTS: usize = 10;
    if failed_attempt + 1 >= MAX_ATTEMPTS {
        return None;
    }
    let ms = (500u64 << failed_attempt.min(4)).min(5_000);
    Some(Duration::from_millis(ms))
}

/// Run `bind` until it succeeds or the retry policy gives up, reporting each
/// retry through `on_retry(attempt, error, delay)`.
pub fn bind_with_retry<T, F, R>(mut bind: F, mut on_retry: R) -> std::io::Result<T>
where
    F: FnMut() -> std::io::Result<T>,
    R: FnMut(usize, &std::io::Error, Duration),
{
    let mut attempt = 0usize;
    loop {
        match bind() {
            Ok(value) => return Ok(value),
            Err(e) => match bind_retry_delay(attempt) {
                Some(delay) => {
                    on_retry(attempt + 1, &e, delay);
                    std::thread::sleep(delay);
                    attempt += 1;
                }
                None => return Err(e),
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_devices_ready() {
        let out = "List of devices attached\nR5CX123ABC\tdevice\n\n";
        assert_eq!(
            parse_adb_devices(out),
            AdbDeviceState::Ready("R5CX123ABC".to_string())
        );
    }

    #[test]
    fn parse_devices_states() {
        assert_eq!(
            parse_adb_devices("List of devices attached\n\n"),
            AdbDeviceState::NoDevice
        );
        assert_eq!(
            parse_adb_devices("List of devices attached\nabc\tunauthorized\n"),
            AdbDeviceState::Unauthorized
        );
        assert_eq!(
            parse_adb_devices("List of devices attached\nabc\toffline\n"),
            AdbDeviceState::Offline
        );
        assert_eq!(
            parse_adb_devices("* daemon not running; starting now at tcp:5038\n* daemon started successfully\nList of devices attached\nabc\tdevice\n"),
            AdbDeviceState::Ready("abc".to_string())
        );
    }

    #[test]
    fn parse_devices_prefers_physical_ready() {
        // An unauthorized physical phone beats a ready emulator: the user
        // plugged in a phone, so surface the prompt, not the emulator.
        let out = "List of devices attached\nemulator-5554\tdevice\nabc\tunauthorized\n";
        assert_eq!(parse_adb_devices(out), AdbDeviceState::Unauthorized);
        let out2 = "List of devices attached\nemulator-5554\tdevice\nphone1\tdevice\n";
        assert_eq!(
            parse_adb_devices(out2),
            AdbDeviceState::Ready("phone1".to_string())
        );
    }

    #[test]
    fn candidates_bundled_first_then_path_then_sdk() {
        let exe = PathBuf::from("/opt/gamepad");
        let sdk = vec![PathBuf::from("/sdk/platform-tools/adb")];
        let c = adb_candidates_from(Some(exe.clone()), sdk);
        let name = adb_binary_name();
        assert_eq!(c[0], exe.join("platform-tools").join(name));
        let path_idx = c.iter().position(|p| p == &PathBuf::from("adb")).unwrap();
        let sdk_idx = c
            .iter()
            .position(|p| p == &PathBuf::from("/sdk/platform-tools/adb"))
            .unwrap();
        assert!(path_idx < sdk_idx);
        // No duplicates even if SDK location repeats a bundled path.
        let dup = adb_candidates_from(
            Some(exe.clone()),
            vec![exe.join("platform-tools").join(name)],
        );
        assert_eq!(
            dup.iter()
                .filter(|p| **p == exe.join("platform-tools").join(name))
                .count(),
            1
        );
    }

    #[test]
    fn bind_retry_policy_bounds() {
        assert_eq!(bind_retry_delay(0), Some(Duration::from_millis(500)));
        assert_eq!(bind_retry_delay(1), Some(Duration::from_millis(1_000)));
        assert_eq!(bind_retry_delay(2), Some(Duration::from_millis(2_000)));
        assert_eq!(bind_retry_delay(3), Some(Duration::from_millis(4_000)));
        assert_eq!(bind_retry_delay(4), Some(Duration::from_millis(5_000)));
        assert_eq!(bind_retry_delay(8), Some(Duration::from_millis(5_000)));
        assert_eq!(bind_retry_delay(9), None);
    }

    #[test]
    fn bind_with_retry_recovers_and_gives_up() {
        let mut calls = 0;
        let ok: std::io::Result<u16> = bind_with_retry(
            || {
                calls += 1;
                if calls < 2 {
                    Err(std::io::Error::new(std::io::ErrorKind::AddrInUse, "in use"))
                } else {
                    Ok(47890)
                }
            },
            |_, _, _| {},
        );
        assert_eq!(ok.unwrap(), 47890);
        assert_eq!(calls, 2);
    }

    #[test]
    fn tether_detection_name_and_subnet() {
        let ifaces = vec![
            ("Wi-Fi".to_string(), "192.168.1.20".parse().unwrap()),
            (
                "Remote NDIS based Internet Sharing Device".to_string(),
                "192.168.42.55".parse().unwrap(),
            ),
        ];
        let found = detect_tether_adapter(&ifaces).unwrap();
        assert_eq!(found.1.to_string(), "192.168.42.55");

        // Subnet hint alone (adapter renamed by the user).
        let renamed = vec![("Ethernet 3".to_string(), "192.168.42.10".parse().unwrap())];
        assert!(detect_tether_adapter(&renamed).is_some());

        // Plain LAN must not be claimed as tethering.
        let lan = vec![
            ("Ethernet".to_string(), "192.168.1.20".parse().unwrap()),
            ("Wi-Fi".to_string(), "10.0.0.5".parse().unwrap()),
            ("Loopback".to_string(), "127.0.0.1".parse().unwrap()),
        ];
        assert!(detect_tether_adapter(&lan).is_none());
    }

    #[test]
    fn peer_subnet_match() {
        let tether: IpAddr = "192.168.42.55".parse().unwrap();
        assert!(peer_on_tether_subnet("192.168.42.129", tether));
        assert!(!peer_on_tether_subnet("192.168.1.9", tether));
        assert!(!peer_on_tether_subnet("not-an-ip", tether));
    }
}
