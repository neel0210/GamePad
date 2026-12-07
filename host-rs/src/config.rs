use std::fs;
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostConfig {
    pub keymap_label: String,
    pub injection_enabled: bool,
    pub launch_at_login: bool,
    pub trusted_devices: Vec<String>,
}

impl Default for HostConfig {
    fn default() -> Self {
        Self {
            keymap_label: String::new(),
            injection_enabled: true,
            launch_at_login: false,
            trusted_devices: Vec::new(),
        }
    }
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
                    "trusted_devices" => {
                        cfg.trusted_devices = v
                            .split(';')
                            .map(|s| s.trim().to_string())
                            .filter(|s| !s.is_empty())
                            .collect();
                    }
                    _ => {}
                }
            }
        }
        cfg
    }

    pub fn serialize(&self) -> String {
        format!(
            "keymap_label={}\ninjection_enabled={}\nlaunch_at_login={}\ntrusted_devices={}\n",
            self.keymap_label,
            self.injection_enabled,
            self.launch_at_login,
            self.trusted_devices.join(";")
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
        let cfg = HostConfig {
            keymap_label: "Switch / NX".to_string(),
            injection_enabled: false,
            launch_at_login: true,
            trusted_devices: vec!["Pixel (192.168.1.12)".to_string()],
        };
        let parsed = HostConfig::parse(&cfg.serialize());
        assert_eq!(parsed, cfg);
    }
}
