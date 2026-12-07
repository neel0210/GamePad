use std::fs;
use std::path::PathBuf;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HostConfig {
    pub keymap_label: String,
    pub injection_enabled: bool,
}

impl Default for HostConfig {
    fn default() -> Self {
        Self {
            keymap_label: String::new(),
            injection_enabled: true,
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
                    _ => {}
                }
            }
        }
        cfg
    }

    pub fn serialize(&self) -> String {
        format!(
            "keymap_label={}\ninjection_enabled={}\n",
            self.keymap_label, self.injection_enabled
        )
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
        };
        let parsed = HostConfig::parse(&cfg.serialize());
        assert_eq!(parsed, cfg);
    }
}
