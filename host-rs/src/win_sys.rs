#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FirewallStatus {
    Allowed,
    Blocked,
    Unknown,
}

impl FirewallStatus {
    pub fn label(self) -> &'static str {
        match self {
            FirewallStatus::Allowed => "Firewall: allowed on private network",
            FirewallStatus::Blocked => "Firewall: may block inbound connections — set the network (incl. USB tethering) to Private",
            FirewallStatus::Unknown => "Firewall: not checked",
        }
    }
}

#[cfg_attr(not(target_os = "windows"), allow(dead_code))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TrayAction {
    Open,
    TogglePause,
    Quit,
}

#[cfg(target_os = "windows")]
mod platform {
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    use tray_icon::menu::{Menu, MenuEvent, MenuId, MenuItem, PredefinedMenuItem};
    use tray_icon::{Icon, MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};

    use super::{FirewallStatus, TrayAction};

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    #[link(name = "kernel32")]
    extern "system" {
        fn SetThreadExecutionState(es_flags: u32) -> u32;
        fn GetCurrentProcessId() -> u32;
        fn OpenProcess(desired_access: u32, inherit_handle: i32, process_id: u32) -> isize;
        fn CloseHandle(object: isize) -> i32;
        fn GetLastError() -> u32;
        fn CreateMutexW(
            attrs: *const core::ffi::c_void,
            initial_owner: i32,
            name: *const u16,
        ) -> isize;
    }

    #[link(name = "user32")]
    extern "system" {
        fn GetForegroundWindow() -> isize;
        fn GetWindowThreadProcessId(hwnd: isize, process_id: *mut u32) -> u32;
        fn GetWindowTextW(hwnd: isize, lp_string: *mut u16, n_max_count: i32) -> i32;
        fn SystemParametersInfoW(ui_action: u32, ui_param: u32, pv_param: *mut core::ffi::c_void, f_win_ini: u32) -> i32;
        fn FindWindowW(class_name: *const u16, window_name: *const u16) -> isize;
        fn ShowWindow(hwnd: isize, cmd_show: i32) -> i32;
        fn SetForegroundWindow(hwnd: isize) -> i32;
    }

    pub struct SingleInstanceGuard(isize);
    impl Drop for SingleInstanceGuard {
        fn drop(&mut self) {
            if self.0 != 0 {
                unsafe {
                    let _ = CloseHandle(self.0);
                }
            }
        }
    }

    /// Ensures only one GamePad Host owns UDP/TCP port 47890; if an existing
    /// instance is running (even hidden in the tray), restores & focuses it.
    pub fn acquire_single_instance_or_focus() -> Option<SingleInstanceGuard> {
        const ERROR_ALREADY_EXISTS: u32 = 183;
        const SW_SHOW: i32 = 5;
        const SW_RESTORE: i32 = 9;
        let name: Vec<u16> = "Local\\GamePadHostSingleInstance\0".encode_utf16().collect();
        unsafe {
            let handle = CreateMutexW(core::ptr::null(), 0, name.as_ptr());
            if handle != 0 && GetLastError() == ERROR_ALREADY_EXISTS {
                let _ = CloseHandle(handle);
                let title: Vec<u16> = "GamePad Host\0".encode_utf16().collect();
                let hwnd = FindWindowW(core::ptr::null(), title.as_ptr());
                if hwnd != 0 {
                    let _ = ShowWindow(hwnd, SW_SHOW);
                    let _ = ShowWindow(hwnd, SW_RESTORE);
                    let _ = SetForegroundWindow(hwnd);
                }
                return None;
            }
            Some(SingleInstanceGuard(handle))
        }
    }

    pub fn set_mute_key_sound(mute: bool) {
        const SPI_SETBEEP: u32 = 0x0002;
        unsafe {
            let _ = SystemParametersInfoW(SPI_SETBEEP, u32::from(!mute), core::ptr::null_mut(), 0);
        }
    }

    pub fn foreground_window_title() -> Option<String> {
        unsafe {
            let hwnd = GetForegroundWindow();
            if hwnd == 0 {
                return None;
            }
            let mut buf = [0u16; 256];
            let len = GetWindowTextW(hwnd, buf.as_mut_ptr(), buf.len() as i32);
            if len <= 0 {
                return None;
            }
            Some(String::from_utf16_lossy(&buf[..len as usize]))
        }
    }

    pub fn check_firewall() -> FirewallStatus {
        let out = Command::new("netsh")
            .args(["advfirewall", "firewall", "show", "rule", "name=GamePad Host"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        if let Ok(o) = out {
            let txt = String::from_utf8_lossy(&o.stdout);
            // netsh exits 0 and prints "No rules match…" when absent, so
            // success alone does not prove the rule exists.
            if o.status.success()
                && txt.contains("GamePad Host")
                && !txt.contains("No rules match")
            {
                return FirewallStatus::Allowed;
            }
        }
        let prof = Command::new("netsh")
            .args(["advfirewall", "show", "currentprofile"])
            .creation_flags(CREATE_NO_WINDOW)
            .output();
        if let Ok(o) = prof {
            let txt = String::from_utf8_lossy(&o.stdout);
            if txt.contains("State") && txt.contains("OFF") {
                return FirewallStatus::Allowed;
            }
            if txt.contains("State") && txt.contains("ON") {
                return FirewallStatus::Blocked;
            }
        }
        FirewallStatus::Unknown
    }

    pub fn fix_firewall(port: u16) -> Result<(), String> {
        // Inbound allow for this app on private/domain networks only (the
        // USB tethering adapter must also be set to Private in Windows).
        // Program-scoped when the exe path is safe to embed in the nested
        // PowerShell command; port-scoped otherwise.
        let program = std::env::current_exe()
            .ok()
            .map(|p| p.display().to_string())
            .filter(|p| {
                !p.is_empty()
                    && p.chars().all(|c| {
                        c.is_ascii_alphanumeric() || matches!(c, ' ' | '\\' | ':' | '.' | '_' | '-')
                    })
            })
            .map(|p| format!(" program=\\\"{p}\\\""))
            .unwrap_or_default();
        // Use double-quoted rule names with escaped quotes inside PowerShell -Command "..."
        let script = format!(
            "netsh advfirewall firewall delete rule name=\\\"GamePad Host\\\" | Out-Null; \
             netsh advfirewall firewall add rule name=\\\"GamePad Host\\\" dir=in action=allow{program} protocol=UDP localport={port} profile=private,domain | Out-Null; \
             netsh advfirewall firewall add rule name=\\\"GamePad Host\\\" dir=in action=allow{program} protocol=TCP localport={port} profile=private,domain | Out-Null"
        );
        let status = Command::new("powershell")
            .args([
                "-NoProfile",
                "-Command",
                &format!("Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile -Command \"{script}\"'"),
            ])
            .creation_flags(CREATE_NO_WINDOW)
            .status()
            .map_err(|e| e.to_string())?;
        if !status.success() {
            return Err(
                "Firewall elevation cancelled or failed — approve the admin prompt, or add an inbound rule for GamePad Host on Private networks"
                    .to_string(),
            );
        }
        // Start-Process reports the outer shell, not netsh; verify the rule.
        if check_firewall() == FirewallStatus::Allowed {
            Ok(())
        } else {
            Err(
                "Firewall rule not present after elevation — approve the admin prompt and set the network (incl. USB tethering) to Private, then use Fix"
                    .to_string(),
            )
        }
    }

    pub fn set_keep_awake(enabled: bool) {
        const ES_CONTINUOUS: u32 = 0x8000_0000;
        const ES_SYSTEM_REQUIRED: u32 = 0x0000_0001;
        const ES_DISPLAY_REQUIRED: u32 = 0x0000_0002;
        let flags = if enabled {
            ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
        } else {
            ES_CONTINUOUS
        };
        unsafe {
            let _ = SetThreadExecutionState(flags);
        }
    }

    pub fn is_foreground_elevated() -> bool {
        const PROCESS_QUERY_LIMITED_INFORMATION: u32 = 0x1000;
        const ERROR_ACCESS_DENIED: u32 = 5;
        unsafe {
            let hwnd = GetForegroundWindow();
            if hwnd == 0 {
                return false;
            }
            let mut pid: u32 = 0;
            GetWindowThreadProcessId(hwnd, &mut pid);
            if pid == 0 || pid == GetCurrentProcessId() {
                return false;
            }
            let proc_handle = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
            if proc_handle == 0 {
                return GetLastError() == ERROR_ACCESS_DENIED;
            }
            let _ = CloseHandle(proc_handle);
            false
        }
    }

    pub struct TrayController {
        _tray: TrayIcon,
        open_id: MenuId,
        pause_id: MenuId,
        quit_id: MenuId,
        pause_item: MenuItem,
    }

    impl TrayController {
        pub fn new() -> Option<Self> {
            let bytes = include_bytes!("../assets/icon.png");
            let img = image::load_from_memory(bytes).ok()?.into_rgba8();
            let (w, h) = img.dimensions();
            let icon = Icon::from_rgba(img.into_raw(), w, h).ok()?;

            let menu = Menu::new();
            let open_item = MenuItem::new("Open GamePad", true, None);
            let pause_item = MenuItem::new("Pause input", true, None);
            let quit_item = MenuItem::new("Quit", true, None);
            let _ = menu.append(&open_item);
            let _ = menu.append(&pause_item);
            let _ = menu.append(&PredefinedMenuItem::separator());
            let _ = menu.append(&quit_item);

            let tray = TrayIconBuilder::new()
                .with_menu(Box::new(menu))
                .with_tooltip("GamePad Host")
                .with_icon(icon)
                .build()
                .ok()?;

            Some(Self {
                _tray: tray,
                open_id: open_item.id().clone(),
                pause_id: pause_item.id().clone(),
                quit_id: quit_item.id().clone(),
                pause_item,
            })
        }

        pub fn set_paused_label(&self, paused: bool) {
            self.pause_item
                .set_text(if paused { "Resume input" } else { "Pause input" });
        }

        pub fn poll_actions(&self) -> Vec<TrayAction> {
            let mut out = Vec::new();
            while let Ok(ev) = MenuEvent::receiver().try_recv() {
                if ev.id == self.open_id {
                    out.push(TrayAction::Open);
                } else if ev.id == self.pause_id {
                    out.push(TrayAction::TogglePause);
                } else if ev.id == self.quit_id {
                    out.push(TrayAction::Quit);
                }
            }
            while let Ok(ev) = TrayIconEvent::receiver().try_recv() {
                match ev {
                    TrayIconEvent::DoubleClick { .. } => out.push(TrayAction::Open),
                    TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    } => out.push(TrayAction::Open),
                    _ => {}
                }
            }
            out
        }
    }
}

#[cfg(not(target_os = "windows"))]
mod platform {
    use super::{FirewallStatus, TrayAction};

    pub fn check_firewall() -> FirewallStatus {
        FirewallStatus::Allowed
    }

    pub fn fix_firewall(_port: u16) -> Result<(), String> {
        Ok(())
    }

    pub fn set_keep_awake(_enabled: bool) {}

    pub fn is_foreground_elevated() -> bool {
        false
    }

    pub fn foreground_window_title() -> Option<String> {
        None
    }

    pub fn set_mute_key_sound(mute: bool) {
        #[cfg(target_os = "macos")]
        {
            use std::sync::atomic::{AtomicI32, Ordering};
            static SAVED_ALERT_VOL: AtomicI32 = AtomicI32::new(-1);
            std::thread::spawn(move || {
                if mute {
                    if SAVED_ALERT_VOL.load(Ordering::Relaxed) < 0 {
                        if let Ok(out) = std::process::Command::new("/usr/bin/osascript")
                            .args(["-e", "alert volume of (get volume settings)"])
                            .output()
                        {
                            if let Ok(v) = String::from_utf8_lossy(&out.stdout).trim().parse::<i32>() {
                                SAVED_ALERT_VOL.store(v.clamp(0, 100), Ordering::Relaxed);
                            } else {
                                SAVED_ALERT_VOL.store(100, Ordering::Relaxed);
                            }
                        }
                    }
                    let _ = std::process::Command::new("/usr/bin/osascript")
                        .args(["-e", "set volume alert volume 0"])
                        .status();
                } else {
                    let prev = SAVED_ALERT_VOL.swap(-1, Ordering::Relaxed);
                    if prev >= 0 {
                        let _ = std::process::Command::new("/usr/bin/osascript")
                            .args(["-e", &format!("set volume alert volume {prev}")])
                            .status();
                    }
                }
            });
        }
        #[cfg(not(target_os = "macos"))]
        {
            let _ = mute;
        }
    }

    pub struct SingleInstanceGuard;

    pub fn acquire_single_instance_or_focus() -> Option<SingleInstanceGuard> {
        Some(SingleInstanceGuard)
    }

    pub struct TrayController;
    impl TrayController {
        pub fn new() -> Option<Self> {
            None
        }
        pub fn set_paused_label(&self, _paused: bool) {}
        pub fn poll_actions(&self) -> Vec<TrayAction> {
            Vec::new()
        }
    }
}

pub use platform::{
    acquire_single_instance_or_focus, check_firewall, fix_firewall, foreground_window_title,
    is_foreground_elevated, set_keep_awake, set_mute_key_sound, TrayController,
};

fn firewall_marker_path() -> Option<std::path::PathBuf> {
    crate::config::app_data_dir().map(|d| d.join("firewall_rule_attempted.txt"))
}

/// True once, on Windows, when no allow rule exists yet and the one-time
/// first-run attempt has not been made (§4c step 4).
pub fn firewall_first_run_pending() -> bool {
    if !cfg!(target_os = "windows") {
        return false;
    }
    let marker_exists = firewall_marker_path().is_some_and(|p| p.exists());
    !marker_exists && check_firewall() == FirewallStatus::Blocked
}

/// One-time first-run inbound rule creation. Returns `None` when there is
/// nothing to do (rule already present, already attempted, or not Windows);
/// the manual Fix button remains available after a cancelled prompt.
pub fn ensure_firewall_first_run(port: u16) -> Option<Result<(), String>> {
    if !firewall_first_run_pending() {
        return None;
    }
    let result = fix_firewall(port);
    if let Some(marker) = firewall_marker_path() {
        if let Some(parent) = marker.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let _ = std::fs::write(
            &marker,
            match &result {
                Ok(()) => "rule created on first run\n".to_string(),
                Err(e) => format!("first-run attempt failed: {e}\n"),
            },
        );
    }
    Some(result)
}
