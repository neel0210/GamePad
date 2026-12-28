fn main() {
    println!("cargo:rerun-if-env-changed=GAMEPAD_LICENSE_URL");
    #[cfg(windows)]
    {
        let version = std::env::var("CARGO_PKG_VERSION").unwrap_or_else(|_| "0.91.0".to_string());
        let file_version = format!("{version}.0");
        let mut res = winresource::WindowsResource::new();
        res.set_icon("assets/icon.ico");
        res.set("FileVersion", &file_version);
        res.set("ProductVersion", &file_version);
        res.set("ProductName", "GamePad Host");
        res.set("FileDescription", "GamePad Host");
        let _ = res.compile();
    }
}
