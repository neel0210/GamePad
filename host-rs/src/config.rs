use std::collections::HashMap;
use std::fs;
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostConfig {
    pub keymap_label: String,
    pub injection_enabled: bool,
    pub launch_at_login: bool,
    pub keep_awake: bool,
    pub custom_keys: String,
    pub trusted_devices: Vec<String>,
    pub session_key_hex: String,
    pub last_peer_ip: String,
    pub last_device_name: String,
}

impl Default for HostConfig {
    fn default() -> Self {
        Self {
            keymap_label: String::new(),
            injection_enabled: true,
            launch_at_login: false,
            keep_awake: true,
            custom_keys: String::new(),
            trusted_devices: Vec::new(),
            session_key_hex: String::new(),
            last_peer_ip: String::new(),
            last_device_name: String::new(),
        }
    }
}

pub fn parse_custom_keys(raw: &str) -> HashMap<u32, String> {
    let mut map = HashMap::new();
    for entry in raw.split(',') {
        let entry = entry.trim();
        if let Some((b, k)) = entry.split_once(':') {
            if let Ok(bit) = b.trim().parse::<u32>() {
                let key = k.trim();
                if !key.is_empty() {
                    map.insert(bit, key.to_string());
                }
            }
        }
    }
    map
}

pub fn format_custom_keys(map: &HashMap<u32, String>) -> String {
    let mut pairs: Vec<(u32, &str)> = map.iter().map(|(&b, k)| (b, k.as_str())).collect();
    pairs.sort_by_key(|&(b, _)| b);
    pairs
        .into_iter()
        .map(|(b, k)| format!("{b}:{k}"))
        .collect::<Vec<_>>()
        .join(",")
}

pub fn encode_hex_32(bytes: &[u8; 32]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(64);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0F) as usize] as char);
    }
    out
}

pub fn decode_hex_32(hex: &str) -> Option<[u8; 32]> {
    let s = hex.trim();
    if s.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for (i, chunk) in s.as_bytes().chunks_exact(2).enumerate() {
        let hi = (chunk[0] as char).to_digit(16)? as u8;
        let lo = (chunk[1] as char).to_digit(16)? as u8;
        out[i] = (hi << 4) | lo;
    }
    Some(out)
}

impl HostConfig {
    pub fn config_path() -> Option<PathBuf> {
        #[cfg(target_os = "windows")]
        let base = std::env::var_os("APPDATA").map(PathBuf::from);
        #[cfg(target_os = "macos")]
        let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join("Library/Application Support"));
        #[cfg(not(any(target_os = "windows", target_os = "macos")))]
        let base = std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config"));

        base.map(|b| b.join("PokePad").join("config.txt"))
    }

    pub fn load() -> Self {
        let Some(path) = Self::config_path() else {
            return Self::default();
        };
        let Ok(raw) = fs::read_to_string(path) else {
            return Self::default();
        };
        Self::parse(&raw)
    }

    pub fn save(&self) {
        let Some(path) = Self::config_path() else { return };
        if let Some(parent) = path.parent() {
            let _ = fs::create_dir_all(parent);
        }
        let _ = fs::write(path, self.serialize());
    }

    pub fn parse(raw: &str) -> Self {
        let mut cfg = Self::default();
        for line in raw.lines() {
            if let Some((k, v)) = line.split_once('=') {
                match k.trim() {
                    "keymap_label" => cfg.keymap_label = v.trim().to_string(),
                    "injection_enabled" => cfg.injection_enabled = v.trim() != "false",
                    "launch_at_login" => cfg.launch_at_login = v.trim() == "true",
                    "keep_awake" => cfg.keep_awake = v.trim() != "false",
                    "custom_keys" => cfg.custom_keys = v.trim().to_string(),
                    "trusted_devices" => {
                        cfg.trusted_devices = v
                            .split(';')
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty())
                            .collect();
                    }
                    "session_key_hex" => cfg.session_key_hex = v.trim().to_string(),
                    "last_peer_ip" => cfg.last_peer_ip = v.trim().to_string(),
                    "last_device_name" => cfg.last_device_name = v.trim().to_string(),
                    _ => {}
                }
            }
        }
        cfg
    }

    pub fn serialize(&self) -> String {
        format!(
            "keymap_label={}\ninjection_enabled={}\nlaunch_at_login={}\nkeep_awake={}\ncustom_keys={}\ntrusted_devices={}\nsession_key_hex={}\nlast_peer_ip={}\nlast_device_name={}\n",
            self.keymap_label,
            self.injection_enabled,
            self.launch_at_login,
            self.keep_awake,
            self.custom_keys,
            self.trusted_devices.join(";"),
            self.session_key_hex,
            self.last_peer_ip,
            self.last_device_name
        )
    }

    pub fn set_windows_autostart(enable: bool) -> Result<(), String> {
        #[cfg(target_os = "windows")]
        {
            let key = r"HKCU\Software\Microsoft\Windows\CurrentVersion\Run";
            let status = if enable {
                let exe = std::env::current_exe().map_err(|e| e.to_string())?;
                std::process::Command::new("reg")
                    .args(["add", key, "/v", "PokePadHost", "/t", "REG_SZ", "/d", &format!("\"{}\"", exe.display()), "/f"])
                    .status()
                    .map_err(|e| e.to_string())?
            } else {
                std::process::Command::new("reg")
                    .args(["delete", key, "/v", "PokePadHost", "/f"])
                    .status()
                    .map_err(|e| e.to_string())?
            };
            if !status.success() && enable {
                return Err(format!("reg exited with {status}"));
            }
            Ok(())
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = enable;
            Ok(())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn config_roundtrip() {
        let key = [0xA5u8; 32];
        let hex = encode_hex_32(&key);
        assert_eq!(decode_hex_32(&hex), Some(key));
        let cfg = HostConfig {
            keymap_label: "Switch / NX".to_string(),
            injection_enabled: false,
            launch_at_login: true,
            keep_awake: false,
            custom_keys: "0:Space,1:B".to_string(),
            trusted_devices: vec!["Pixel (192.168.1.12)".to_string()],
            session_key_hex: hex,
            last_peer_ip: "192.168.1.12".to_string(),
            last_device_name: "Pixel".to_string(),
        };
        let parsed = HostConfig::parse(&cfg.serialize());
        assert_eq!(parsed, cfg);
        let map = parse_custom_keys(&parsed.custom_keys);
        assert_eq!(map.get(&0).map(String::as_str), Some("Space"));
        assert_eq!(format_custom_keys(&map), "0:Space,1:B");
    }
}
