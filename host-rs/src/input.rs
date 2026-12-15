use std::collections::HashMap;

#[cfg(not(target_os = "macos"))]
use enigo::{Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings};

#[cfg(target_os = "macos")]
pub use crate::keymap::resolve_mac_keycode;
#[cfg(not(target_os = "macos"))]
pub use crate::keymap::resolve_enigo_key;
pub use crate::keymap::{compose_effective_buttons_for_profile, KeymapProfile};
use crate::protocol::GamepadState;

#[cfg(target_os = "macos")]
mod mac_native {
    use std::ffi::c_void;
    use std::ptr;

    #[link(name = "ApplicationServices", kind = "framework")]
    extern "C" {
        fn AXIsProcessTrusted() -> bool;
        fn AXIsProcessTrustedWithOptions(options: *const c_void) -> bool;
        static kAXTrustedCheckOptionPrompt: *const c_void;

        fn CGPreflightPostEventAccess() -> bool;
        fn CGRequestPostEventAccess() -> bool;
        fn CGPreflightListenEventAccess() -> bool;
        fn CGRequestListenEventAccess() -> bool;

        fn CGEventSourceCreate(state_id: u32) -> *const c_void;
        fn CGEventCreateKeyboardEvent(
            source: *const c_void,
            virtual_key: u16,
            key_down: bool,
        ) -> *mut c_void;
        fn CGEventCreateMouseEvent(
            source: *const c_void,
            mouse_type: u32,
            mouse_cursor_position: CGPoint,
            mouse_button: u32,
        ) -> *mut c_void;
        fn CGEventCreateScrollWheelEvent(
            source: *const c_void,
            units: u32,
            wheel_count: u32,
            wheel1: i32,
            wheel2: i32,
            wheel3: i32,
        ) -> *mut c_void;
        fn CGEventCreate(source: *const c_void) -> *mut c_void;
        fn CGEventGetLocation(event: *const c_void) -> CGPoint;
        fn CGEventSetFlags(event: *mut c_void, flags: u64);
        fn CGEventSetIntegerValueField(event: *mut c_void, field: u32, value: i64);
        fn CGEventGetIntegerValueField(event: *const c_void, field: u32) -> i64;
        fn CGEventPost(tap: u32, event: *mut c_void);
        fn CGEventTapCreate(
            tap: u32,
            place: u32,
            options: u32,
            events_of_interest: u64,
            callback: extern "C" fn(*mut c_void, u32, *mut c_void, *mut c_void) -> *mut c_void,
            user_info: *mut c_void,
        ) -> *mut c_void;
        fn CGEventTapEnable(tap: *mut c_void, enable: bool);
    }

    #[link(name = "Carbon", kind = "framework")]
    extern "C" {
        fn IsSecureEventInputEnabled() -> bool;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        static kCFBooleanTrue: *const c_void;
        static kCFBooleanFalse: *const c_void;
        static kCFRunLoopDefaultMode: *const c_void;
        static kCFRunLoopCommonModes: *const c_void;
        fn CFDictionaryCreate(
            allocator: *const c_void,
            keys: *const *const c_void,
            values: *const *const c_void,
            num_values: isize,
            key_callbacks: *const c_void,
            value_callbacks: *const c_void,
        ) -> *const c_void;
        fn CFMachPortCreateRunLoopSource(
            allocator: *const c_void,
            port: *mut c_void,
            order: isize,
        ) -> *mut c_void;
        fn CFMachPortInvalidate(port: *mut c_void);
        fn CFRunLoopGetCurrent() -> *mut c_void;
        fn CFRunLoopAddSource(rl: *mut c_void, source: *mut c_void, mode: *const c_void);
        fn CFRunLoopRunInMode(mode: *const c_void, seconds: f64, return_after_source_handled: bool) -> i32;
        fn CFRunLoopStop(rl: *mut c_void);
        fn CFRelease(cf: *const c_void);
    }

    #[repr(C)]
    #[derive(Clone, Copy)]
    pub struct CGPoint {
        pub x: f64,
        pub y: f64,
    }

    const K_CG_EVENT_SOURCE_HID_SYSTEM_STATE: u32 = 1;
    const K_CG_HID_EVENT_TAP: u32 = 0;

    const K_CG_EVENT_FLAG_SHIFT: u64 = 0x0002_0000;
    const K_CG_EVENT_FLAG_NUMERIC_PAD: u64 = 0x0020_0000;
    const K_CG_EVENT_FLAG_SECONDARY_FN: u64 = 0x0080_0000;

    const K_CG_EVENT_LEFT_MOUSE_DOWN: u32 = 1;
    const K_CG_EVENT_LEFT_MOUSE_UP: u32 = 2;
    const K_CG_EVENT_RIGHT_MOUSE_DOWN: u32 = 3;
    const K_CG_EVENT_RIGHT_MOUSE_UP: u32 = 4;
    const K_CG_EVENT_MOUSE_MOVED: u32 = 5;
    const K_CG_EVENT_OTHER_MOUSE_DOWN: u32 = 25;
    const K_CG_EVENT_OTHER_MOUSE_UP: u32 = 26;

    const K_CG_MOUSE_EVENT_DELTA_X: u32 = 4;
    const K_CG_MOUSE_EVENT_DELTA_Y: u32 = 5;
    const K_CG_EVENT_SOURCE_USER_DATA: u32 = 42;
    const K_CG_SCROLL_EVENT_UNIT_LINE: u32 = 1;
    const K_CG_SESSION_EVENT_TAP: u32 = 1;
    const K_CG_HEAD_INSERT_EVENT_TAP: u32 = 0;
    const K_CG_EVENT_TAP_OPTION_LISTEN_ONLY: u32 = 1;

    pub fn is_ax_only() -> bool {
        unsafe {
            let keys = [kAXTrustedCheckOptionPrompt];
            let values = [kCFBooleanFalse];
            let dict = CFDictionaryCreate(
                ptr::null(),
                keys.as_ptr(),
                values.as_ptr(),
                1,
                ptr::null(),
                ptr::null(),
            );
            let live = AXIsProcessTrustedWithOptions(dict);
            if !dict.is_null() {
                CFRelease(dict);
            }
            live && AXIsProcessTrusted()
        }
    }

    pub fn is_post_event_ok() -> bool {
        unsafe { CGPreflightPostEventAccess() }
    }

    pub fn is_listen_event_ok() -> bool {
        unsafe { CGPreflightListenEventAccess() }
    }

    pub fn is_secure_input_active() -> bool {
        unsafe { IsSecureEventInputEnabled() }
    }

    pub fn is_trusted() -> bool {
        is_ax_only() && is_post_event_ok()
    }

    pub fn prompt_if_needed() -> bool {
        unsafe {
            let keys = [kAXTrustedCheckOptionPrompt];
            let values = [kCFBooleanTrue];
            let dict = CFDictionaryCreate(
                ptr::null(),
                keys.as_ptr(),
                values.as_ptr(),
                1,
                ptr::null(),
                ptr::null(),
            );
            let trusted = AXIsProcessTrustedWithOptions(dict);
            if !dict.is_null() {
                CFRelease(dict);
            }
            let post = CGRequestPostEventAccess();
            trusted && post
        }
    }

    pub fn prompt_listen_event() -> bool {
        unsafe { CGRequestListenEventAccess() }
    }

    struct ProbeCtx {
        magic: i64,
        received: std::sync::atomic::AtomicBool,
        rl: std::sync::Mutex<Option<usize>>,
    }

    extern "C" fn probe_tap_cb(
        _proxy: *mut c_void,
        ev_type: u32,
        event: *mut c_void,
        user_info: *mut c_void,
    ) -> *mut c_void {
        if ev_type == K_CG_EVENT_MOUSE_MOVED && !event.is_null() && !user_info.is_null() {
            unsafe {
                let ctx = &*(user_info as *const ProbeCtx);
                if CGEventGetIntegerValueField(event, K_CG_EVENT_SOURCE_USER_DATA) == ctx.magic {
                    ctx.received.store(true, std::sync::atomic::Ordering::SeqCst);
                    if let Ok(guard) = ctx.rl.lock() {
                        if let Some(rl_addr) = *guard {
                            CFRunLoopStop(rl_addr as *mut c_void);
                        }
                    }
                }
            }
        }
        event
    }

    pub fn run_hid_loopback_probe() -> (bool, Option<u64>, String) {
        use std::sync::{
            atomic::{AtomicBool, Ordering},
            Arc, Mutex,
        };
        let Some(poster) = MacEventPoster::new() else {
            return (false, None, "Failed to create CGEventSource(hidSystemState)".to_string());
        };
        let test_ev = unsafe { CGEventCreateKeyboardEvent(poster.source, 0, true) };
        if test_ev.is_null() {
            return (false, None, "CGEventCreateKeyboardEvent failed".to_string());
        }
        unsafe { CFRelease(test_ev) };

        let magic = 0x0047_5052_5300_0177_i64;
        let ctx = Arc::new(ProbeCtx {
            magic,
            received: AtomicBool::new(false),
            rl: Mutex::new(None),
        });
        let tap_ready = Arc::new(AtomicBool::new(false));
        let tap_ok = Arc::new(AtomicBool::new(true));

        let ctx_thread = Arc::clone(&ctx);
        let ready_thread = Arc::clone(&tap_ready);
        let ok_thread = Arc::clone(&tap_ok);
        let handle = std::thread::spawn(move || unsafe {
            let mask = 1u64 << K_CG_EVENT_MOUSE_MOVED;
            let raw_ctx = Arc::into_raw(ctx_thread) as *mut c_void;
            let tap = CGEventTapCreate(
                K_CG_SESSION_EVENT_TAP,
                K_CG_HEAD_INSERT_EVENT_TAP,
                K_CG_EVENT_TAP_OPTION_LISTEN_ONLY,
                mask,
                probe_tap_cb,
                raw_ctx,
            );
            if tap.is_null() {
                ok_thread.store(false, Ordering::SeqCst);
                ready_thread.store(true, Ordering::SeqCst);
                let _ = Arc::from_raw(raw_ctx as *const ProbeCtx);
                return;
            }
            let src = CFMachPortCreateRunLoopSource(ptr::null(), tap, 0);
            if src.is_null() {
                CFMachPortInvalidate(tap);
                CFRelease(tap);
                ok_thread.store(false, Ordering::SeqCst);
                ready_thread.store(true, Ordering::SeqCst);
                let _ = Arc::from_raw(raw_ctx as *const ProbeCtx);
                return;
            }
            let rl = CFRunLoopGetCurrent();
            CFRunLoopAddSource(rl, src, kCFRunLoopCommonModes);
            CGEventTapEnable(tap, true);
            {
                let c = &*(raw_ctx as *const ProbeCtx);
                if let Ok(mut g) = c.rl.lock() {
                    *g = Some(rl as usize);
                }
            }
            ready_thread.store(true, Ordering::SeqCst);
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.30, false);
            CGEventTapEnable(tap, false);
            CFMachPortInvalidate(tap);
            CFRelease(src);
            CFRelease(tap);
            let _ = Arc::from_raw(raw_ctx as *const ProbeCtx);
        });

        let wait_start = std::time::Instant::now();
        while !tap_ready.load(Ordering::SeqCst) && wait_start.elapsed().as_millis() < 120 {
            std::thread::sleep(std::time::Duration::from_millis(5));
        }

        if tap_ok.load(Ordering::SeqCst) {
            let cur = poster.current_cursor_pos();
            unsafe {
                let marker = CGEventCreateMouseEvent(poster.source, K_CG_EVENT_MOUSE_MOVED, cur, 0);
                if !marker.is_null() {
                    CGEventSetIntegerValueField(marker, K_CG_EVENT_SOURCE_USER_DATA, magic);
                    CGEventPost(K_CG_HID_EVENT_TAP, marker);
                    CFRelease(marker);
                }
            }
        }
        let post_time = std::time::Instant::now();
        let _ = handle.join();
        let elapsed_ms = post_time.elapsed().as_millis() as u64;

        if !tap_ok.load(Ordering::SeqCst) {
            (false, None, "CGEventTapCreate denied (grant Input Monitoring / Reset TCC)".to_string())
        } else if ctx.received.load(Ordering::SeqCst) {
            (true, Some(elapsed_ms.max(1)), format!("HID loopback OK ({} ms)", elapsed_ms.max(1)))
        } else {
            (false, None, "Posted HID event dropped by macOS (Reset TCC & re-enable)".to_string())
        }
    }

    pub struct MacEventPoster {
        source: *const c_void,
    }

    unsafe impl Send for MacEventPoster {}

    impl MacEventPoster {
        pub fn new() -> Option<Self> {
            let source = unsafe { CGEventSourceCreate(K_CG_EVENT_SOURCE_HID_SYSTEM_STATE) };
            if source.is_null() {
                None
            } else {
                Some(Self { source })
            }
        }

        pub fn post_key(&self, keycode: u16, down: bool, shift_held: bool) -> bool {
            if !is_trusted() {
                return false;
            }
            unsafe {
                let ev = CGEventCreateKeyboardEvent(self.source, keycode, down);
                if ev.is_null() {
                    return false;
                }
                let mut flags: u64 = 0;
                if (0x7B..=0x7E).contains(&keycode) {
                    flags |= K_CG_EVENT_FLAG_NUMERIC_PAD | K_CG_EVENT_FLAG_SECONDARY_FN;
                }
                if shift_held || (keycode == 0x38 && down) {
                    flags |= K_CG_EVENT_FLAG_SHIFT;
                }
                CGEventSetFlags(ev, flags);
                CGEventPost(K_CG_HID_EVENT_TAP, ev);
                CFRelease(ev);
            }
            true
        }

        fn current_cursor_pos(&self) -> CGPoint {
            unsafe {
                let ev = CGEventCreate(self.source);
                if ev.is_null() {
                    return CGPoint { x: 0.0, y: 0.0 };
                }
                let pt = CGEventGetLocation(ev);
                CFRelease(ev);
                pt
            }
        }

        pub fn move_rel(&self, dx: i16, dy: i16) {
            if !is_trusted() {
                return;
            }
            let cur = self.current_cursor_pos();
            let dst = CGPoint {
                x: cur.x + dx as f64,
                y: cur.y + dy as f64,
            };
            unsafe {
                let ev = CGEventCreateMouseEvent(self.source, K_CG_EVENT_MOUSE_MOVED, dst, 0);
                if !ev.is_null() {
                    CGEventSetIntegerValueField(ev, K_CG_MOUSE_EVENT_DELTA_X, dx as i64);
                    CGEventSetIntegerValueField(ev, K_CG_MOUSE_EVENT_DELTA_Y, dy as i64);
                    CGEventPost(K_CG_HID_EVENT_TAP, ev);
                    CFRelease(ev);
                }
            }
        }

        pub fn mouse_button(&self, button: u8, down: bool) {
            if !is_trusted() {
                return;
            }
            let cur = self.current_cursor_pos();
            let (ev_type, btn_num) = match button {
                2 => (
                    if down { K_CG_EVENT_RIGHT_MOUSE_DOWN } else { K_CG_EVENT_RIGHT_MOUSE_UP },
                    1u32,
                ),
                3 => (
                    if down { K_CG_EVENT_OTHER_MOUSE_DOWN } else { K_CG_EVENT_OTHER_MOUSE_UP },
                    2u32,
                ),
                _ => (
                    if down { K_CG_EVENT_LEFT_MOUSE_DOWN } else { K_CG_EVENT_LEFT_MOUSE_UP },
                    0u32,
                ),
            };
            unsafe {
                let ev = CGEventCreateMouseEvent(self.source, ev_type, cur, btn_num);
                if !ev.is_null() {
                    CGEventPost(K_CG_HID_EVENT_TAP, ev);
                    CFRelease(ev);
                }
            }
        }

        pub fn scroll(&self, sx: i16, sy: i16) {
            if !is_trusted() || (sx == 0 && sy == 0) {
                return;
            }
            unsafe {
                let ev = CGEventCreateScrollWheelEvent(
                    self.source,
                    K_CG_SCROLL_EVENT_UNIT_LINE,
                    2,
                    sy as i32,
                    sx as i32,
                    0,
                );
                if !ev.is_null() {
                    CGEventPost(K_CG_HID_EVENT_TAP, ev);
                    CFRelease(ev);
                }
            }
        }
    }

    impl Drop for MacEventPoster {
        fn drop(&mut self) {
            if !self.source.is_null() {
                unsafe { CFRelease(self.source) };
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MacPermissionReport {
    pub accessibility: bool,
    pub post_event: bool,
    pub listen_event: bool,
    pub secure_input_active: bool,
    pub loopback_ok: bool,
    pub loopback_ms: Option<u64>,
    pub detail: String,
}

impl Default for MacPermissionReport {
    fn default() -> Self {
        Self {
            accessibility: true,
            post_event: true,
            listen_event: true,
            secure_input_active: false,
            loopback_ok: true,
            loopback_ms: None,
            detail: "OK".to_string(),
        }
    }
}

impl MacPermissionReport {
    pub fn all_passed(&self) -> bool {
        self.accessibility
            && self.post_event
            && self.listen_event
            && !self.secure_input_active
            && self.loopback_ok
    }

    pub fn missing_labels(&self) -> Vec<&'static str> {
        let mut out = Vec::new();
        if !self.accessibility {
            out.push("Accessibility");
        }
        if !self.post_event {
            out.push("Post Event");
        }
        if !self.listen_event {
            out.push("Input Monitoring");
        }
        if self.secure_input_active {
            out.push("Secure Input Blocker");
        }
        if !self.loopback_ok {
            out.push("HID Loopback");
        }
        out
    }

    pub fn summary(&self) -> String {
        if self.all_passed() {
            match self.loopback_ms {
                Some(ms) => format!("All perms + HID OK ({ms} ms)"),
                None => "All permissions OK".to_string(),
            }
        } else {
            format!("Missing: {}", self.missing_labels().join(", "))
        }
    }
}

pub fn check_mac_permissions(run_loopback: bool) -> MacPermissionReport {
    #[cfg(target_os = "macos")]
    {
        let ax = mac_native::is_ax_only();
        let post = mac_native::is_post_event_ok();
        let listen = mac_native::is_listen_event_ok();
        let secure = mac_native::is_secure_input_active();

        let (loopback_ok, loopback_ms, detail) = if !ax {
            (false, None, "Blocked: Accessibility off".to_string())
        } else if !post {
            (false, None, "Blocked: CGPreflightPostEventAccess is false".to_string())
        } else if secure {
            (false, None, "Blocked: Secure Event Input active in another app".to_string())
        } else if !listen {
            (false, None, "Grant Input Monitoring for event tap verification".to_string())
        } else if run_loopback {
            mac_native::run_hid_loopback_probe()
        } else {
            (true, None, "TCC granted (run Hard Check to probe HID tap)".to_string())
        };

        MacPermissionReport {
            accessibility: ax,
            post_event: post,
            listen_event: listen,
            secure_input_active: secure,
            loopback_ok,
            loopback_ms,
            detail,
        }
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = run_loopback;
        MacPermissionReport::default()
    }
}

#[cfg_attr(not(target_os = "macos"), allow(dead_code))]
pub fn is_accessibility_trusted() -> bool {
    #[cfg(target_os = "macos")]
    {
        mac_native::is_trusted()
    }
    #[cfg(not(target_os = "macos"))]
    {
        true
    }
}

pub fn request_accessibility_prompt() {
    #[cfg(target_os = "macos")]
    {
        let _ = mac_native::prompt_if_needed();
        let _ = std::process::Command::new("/usr/bin/open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            .spawn();
    }
}

pub fn request_input_monitoring_prompt() {
    #[cfg(target_os = "macos")]
    {
        let _ = mac_native::prompt_listen_event();
        let _ = std::process::Command::new("/usr/bin/open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
            .spawn();
    }
}

pub fn open_local_network_pane() {
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("/usr/bin/open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")
            .spawn();
    }
}

pub fn reset_old_accessibility_entries() -> bool {
    #[cfg(target_os = "macos")]
    {
        let mut ok = true;
        for service in ["Accessibility", "PostEvent", "ListenEvent"] {
            for bundle_id in ["com.gamepad.host.rs", "com.gamepad.host"] {
                let status = std::process::Command::new("/usr/bin/tccutil")
                    .args(["reset", service, bundle_id])
                    .status();
                if !status.map(|s| s.success()).unwrap_or(false) {
                    ok = false;
                }
            }
        }
        let _ = std::process::Command::new("/usr/bin/open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            .spawn();
        ok
    }
    #[cfg(not(target_os = "macos"))]
    {
        true
    }
}

pub struct InputInjector {
    #[cfg(target_os = "macos")]
    mac_poster: Option<mac_native::MacEventPoster>,
    #[cfg(not(target_os = "macos"))]
    enigo: Option<Enigo>,
    prev_buttons: u32,
    /// Bitmask of mouse buttons (1=left, 2=right, 3=middle) currently
    /// held down, so disconnect can release them instead of leaving a
    /// stuck button on the host.
    held_mouse_buttons: u8,
    active_profile: KeymapProfile,
    overrides: HashMap<u32, String>,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct MouseInput {
    pub action: u8,
    pub button: u8,
    pub dx: i16,
    pub dy: i16,
    pub scroll_x: i16,
    pub scroll_y: i16,
}

impl InputInjector {
    pub fn new() -> Self {
        Self {
            #[cfg(target_os = "macos")]
            mac_poster: mac_native::MacEventPoster::new(),
            #[cfg(not(target_os = "macos"))]
            enigo: Enigo::new(&Settings::default()).ok(),
            prev_buttons: 0,
            held_mouse_buttons: 0,
            active_profile: KeymapProfile::default_for_os(),
            overrides: HashMap::new(),
        }
    }

    pub fn reset_injector(&mut self) {
        #[cfg(target_os = "macos")]
        {
            self.mac_poster = mac_native::MacEventPoster::new();
        }
        #[cfg(not(target_os = "macos"))]
        {
            self.enigo = Enigo::new(&Settings::default()).ok();
        }
    }

    pub fn set_profile(&mut self, profile: KeymapProfile) {
        if self.active_profile != profile {
            self.release_all();
            self.active_profile = profile;
        }
    }

    pub fn set_overrides(&mut self, next: &HashMap<u32, String>) {
        if &self.overrides != next {
            self.release_all();
            self.overrides = next.clone();
        }
    }

    pub fn tap_test_key(&mut self, profile: KeymapProfile) -> bool {
        self.set_profile(profile);
        #[cfg(target_os = "macos")]
        {
            let Some(code) = resolve_mac_keycode(0, profile, &self.overrides) else {
                return false;
            };
            if self.mac_poster.is_none() {
                self.mac_poster = mac_native::MacEventPoster::new();
            }
            let Some(poster) = self.mac_poster.as_ref() else {
                return false;
            };
            let ok1 = poster.post_key(code, true, false);
            std::thread::sleep(std::time::Duration::from_millis(60));
            let ok2 = poster.post_key(code, false, false);
            ok1 && ok2
        }
        #[cfg(not(target_os = "macos"))]
        {
            let Some(key) = resolve_enigo_key(0, profile, &self.overrides) else {
                return false;
            };
            if self.enigo.is_none() {
                self.enigo = Enigo::new(&Settings::default()).ok();
            }
            let Some(enigo) = self.enigo.as_mut() else {
                return false;
            };
            let ok1 = enigo.key(key, Direction::Press).is_ok();
            std::thread::sleep(std::time::Duration::from_millis(60));
            let ok2 = enigo.key(key, Direction::Release).is_ok();
            ok1 && ok2
        }
    }

    pub fn apply_gamepad_state(&mut self, gp: GamepadState, enabled: bool, profile: KeymapProfile) {
        self.apply_gamepad(compose_effective_buttons_for_profile(gp, profile), enabled, profile);
    }

    pub fn apply_gamepad(&mut self, buttons: u32, enabled: bool, profile: KeymapProfile) {
        self.set_profile(profile);
        if !enabled {
            self.release_all();
            return;
        }
        let changed = self.prev_buttons ^ buttons;
        if changed == 0 {
            return;
        }

        #[cfg(target_os = "macos")]
        {
            if !is_accessibility_trusted() {
                return;
            }
            if self.mac_poster.is_none() {
                self.mac_poster = mac_native::MacEventPoster::new();
            }
            let Some(poster) = self.mac_poster.as_ref() else {
                return;
            };
            self.prev_buttons = buttons;
            for bit in 0..=28 {
                let mask = 1u32 << bit;
                if (changed & mask) != 0 {
                    if let Some(code) = resolve_mac_keycode(bit, profile, &self.overrides) {
                        let down = (buttons & mask) != 0;
                        let shift_held = profile.uses_right_stick_shift()
                            && (25..=28).contains(&bit)
                            && !self.overrides.contains_key(&bit);
                        poster.post_key(code, down, shift_held);
                    }
                }
            }
        }

        #[cfg(not(target_os = "macos"))]
        {
            if self.enigo.is_none() {
                self.enigo = Enigo::new(&Settings::default()).ok();
            }
            let Some(enigo) = self.enigo.as_mut() else {
                return;
            };
            let use_rs_shift = profile.uses_right_stick_shift();
            let prev_rs = use_rs_shift && (self.prev_buttons & (0b1111u32 << 25)) != 0;
            let next_rs = use_rs_shift && (buttons & (0b1111u32 << 25)) != 0;
            self.prev_buttons = buttons;
            let mut failed = false;
            if next_rs && !prev_rs && enigo.key(Key::Shift, Direction::Press).is_err() {
                failed = true;
            }
            for bit in 0..=28 {
                let mask = 1u32 << bit;
                if (changed & mask) != 0 {
                    if let Some(key) = resolve_enigo_key(bit, profile, &self.overrides) {
                        let dir = if (buttons & mask) != 0 {
                            Direction::Press
                        } else {
                            Direction::Release
                        };
                        if enigo.key(key, dir).is_err() {
                            failed = true;
                        }
                    }
                }
            }
            if prev_rs && !next_rs && enigo.key(Key::Shift, Direction::Release).is_err() {
                failed = true;
            }
            if failed {
                self.enigo = None;
            }
        }
    }

    pub fn apply_mouse(&mut self, ev: MouseInput, enabled: bool) {
        if !enabled {
            self.release_mouse_buttons();
            return;
        }
        match ev.action {
            1 => self.held_mouse_buttons |= 1u8 << (ev.button.min(3)),
            2 => self.held_mouse_buttons &= !(1u8 << (ev.button.min(3))),
            _ => {}
        }
        let MouseInput {
            action,
            button,
            dx,
            dy,
            scroll_x,
            scroll_y,
        } = ev;

        #[cfg(target_os = "macos")]
        {
            if !is_accessibility_trusted() {
                return;
            }
            if self.mac_poster.is_none() {
                self.mac_poster = mac_native::MacEventPoster::new();
            }
            let Some(poster) = self.mac_poster.as_ref() else {
                return;
            };
            if dx != 0 || dy != 0 {
                poster.move_rel(dx, dy);
            }
            match action {
                1 => poster.mouse_button(button, true),
                2 => poster.mouse_button(button, false),
                3 => {
                    poster.mouse_button(button, true);
                    std::thread::sleep(std::time::Duration::from_millis(12));
                    poster.mouse_button(button, false);
                }
                4 => poster.scroll(scroll_x, scroll_y),
                _ => {}
            }
        }

        #[cfg(not(target_os = "macos"))]
        {
            if self.enigo.is_none() {
                self.enigo = Enigo::new(&Settings::default()).ok();
            }
            let Some(enigo) = self.enigo.as_mut() else {
                return;
            };
            let mut failed = false;
            if (dx != 0 || dy != 0)
                && enigo.move_mouse(dx as i32, dy as i32, Coordinate::Rel).is_err()
            {
                failed = true;
            }
            let btn = match button {
                2 => Button::Right,
                3 => Button::Middle,
                _ => Button::Left,
            };
            match action {
                0 => {}
                1 => {
                    if enigo.button(btn, Direction::Press).is_err() {
                        failed = true;
                    }
                }
                2 => {
                    if enigo.button(btn, Direction::Release).is_err() {
                        failed = true;
                    }
                }
                3 => {
                    if enigo.button(btn, Direction::Click).is_err() {
                        failed = true;
                    }
                }
                4 => {
                    if scroll_y != 0 && enigo.scroll(scroll_y as i32, enigo::Axis::Vertical).is_err() {
                        failed = true;
                    }
                    if scroll_x != 0 && enigo.scroll(scroll_x as i32, enigo::Axis::Horizontal).is_err() {
                        failed = true;
                    }
                }
                _ => {}
            }
            if failed {
                self.enigo = None;
            }
        }
    }

    pub fn release_mouse_buttons(&mut self) {
        if self.held_mouse_buttons == 0 {
            return;
        }
        let held = self.held_mouse_buttons;
        self.held_mouse_buttons = 0;
        for button in 0..=3u8 {
            if (held & (1u8 << button)) == 0 {
                continue;
            }
            #[cfg(target_os = "macos")]
            if let Some(poster) = self.mac_poster.as_ref() {
                poster.mouse_button(button, false);
            }
            #[cfg(not(target_os = "macos"))]
            if let Some(enigo) = self.enigo.as_mut() {
                let btn = match button {
                    2 => Button::Right,
                    3 => Button::Middle,
                    _ => Button::Left,
                };
                let _ = enigo.button(btn, Direction::Release);
            }
        }
    }

    pub fn release_all(&mut self) {
        self.release_mouse_buttons();
        if self.prev_buttons == 0 {
            return;
        }
        let active = self.prev_buttons;
        let profile = self.active_profile;
        self.prev_buttons = 0;

        #[cfg(target_os = "macos")]
        {
            if let Some(poster) = self.mac_poster.as_ref() {
                for bit in 0..=28 {
                    if (active & (1u32 << bit)) != 0 {
                        if let Some(code) = resolve_mac_keycode(bit, profile, &self.overrides) {
                            poster.post_key(code, false, false);
                        }
                    }
                }
            }
        }

        #[cfg(not(target_os = "macos"))]
        {
            if let Some(enigo) = self.enigo.as_mut() {
                for bit in 0..=28 {
                    if (active & (1u32 << bit)) != 0 {
                        if let Some(key) = resolve_enigo_key(bit, profile, &self.overrides) {
                            let _ = enigo.key(key, Direction::Release);
                        }
                    }
                }
                if profile.uses_right_stick_shift() && (active & (0b1111u32 << 25)) != 0 {
                    let _ = enigo.key(Key::Shift, Direction::Release);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::MacPermissionReport;

    #[test]
    fn mac_permission_report_requires_all_gates_and_loopback() {
        let mut r = MacPermissionReport::default();
        assert!(r.all_passed());
        r.listen_event = false;
        assert!(!r.all_passed());
        assert_eq!(r.missing_labels(), vec!["Input Monitoring"]);

        r.post_event = false;
        r.secure_input_active = true;
        r.loopback_ok = false;
        assert_eq!(
            r.missing_labels(),
            vec![
                "Post Event",
                "Input Monitoring",
                "Secure Input Blocker",
                "HID Loopback"
            ]
        );
    }
}
