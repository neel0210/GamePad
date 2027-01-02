fn load_dotenv_value(key: &str) -> Option<String> {
    let prefix = format!("{key}=");
    for path in ["../.env.local", "../.env", ".env.local", ".env"] {
        println!("cargo:rerun-if-changed={path}");
        if let Ok(content) = std::fs::read_to_string(path) {
            for line in content.lines().rev() {
                let trimmed = line.trim();
                if trimmed.is_empty() || trimmed.starts_with('#') {
                    continue;
                }
                let stripped = trimmed.strip_prefix("export ").map(str::trim_start).unwrap_or(trimmed);
                if let Some(rest) = stripped.strip_prefix(&prefix) {
                    let val = rest.trim().trim_matches(|c| c == '"' || c == '\'').trim();
                    if !val.is_empty() {
                        return Some(val.to_string());
                    }
                }
            }
        }
    }
    None
}

fn main() {
    println!("cargo:rerun-if-env-changed=GAMEPAD_LICENSE_URL");
    println!("cargo:rerun-if-env-changed=GAMEPAD_APP_VERSION");
    let env_license = std::env::var("GAMEPAD_LICENSE_URL")
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty());
    if env_license.is_none() {
        if let Some(url) = load_dotenv_value("GAMEPAD_LICENSE_URL") {
            println!("cargo:rustc-env=GAMEPAD_LICENSE_URL={url}");
        }
    }
    #[cfg(windows)]
    {
        let raw = std::env::var("GAMEPAD_APP_VERSION")
            .ok()
            .map(|s| s.trim().trim_start_matches('v').to_string())
            .filter(|s| !s.is_empty())
            .or_else(|| std::env::var("CARGO_PKG_VERSION").ok())
            .unwrap_or_else(|| "0.97.4".to_string());
        let mut parts = raw.split('.').map(|p| p.parse::<u16>().unwrap_or(0));
        let major = parts.next().unwrap_or(0);
        let minor = parts.next().unwrap_or(97);
        let patch = parts.next().unwrap_or(4);
        let build = parts.next().unwrap_or(0);
        let file_version = format!("{major}.{minor}.{patch}.{build}");
        let mut res = winresource::WindowsResource::new();
        res.set_icon("assets/icon.ico");
        res.set("FileVersion", &file_version);
        res.set("ProductVersion", &file_version);
        res.set("ProductName", "GamePad Host");
        res.set("FileDescription", "GamePad Host");
        let _ = res.compile();
    }
}
