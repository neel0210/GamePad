#[cfg(not(target_os = "macos"))]
use enigo::{Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings};

use crate::protocol::GamepadState;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeymapProfile {
    NxPlay,
    Mgba,
    OpenEmu,
    MelonDs,
    Wasd,
}

impl KeymapProfile {
    pub const ALL: &'static [KeymapProfile] = &[
        KeymapProfile::NxPlay,
        KeymapProfile::Mgba,
        KeymapProfile::OpenEmu,
        KeymapProfile::MelonDs,
        KeymapProfile::Wasd,
    ];

    pub fn default_for_os() -> Self {
        #[cfg(target_os = "macos")]
        {
            KeymapProfile::NxPlay
        }
        #[cfg(not(target_os = "macos"))]
        {
            KeymapProfile::Mgba
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "Switch / NX Play",
            KeymapProfile::Mgba => "mGBA / RetroArch",
            KeymapProfile::OpenEmu => "OpenEmu",
            KeymapProfile::MelonDs => "melonDS",
            KeymapProfile::Wasd => "WASD / PC",
        }
    }

    pub fn hint(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "WASD(L-Stick) Arrows(D-Pad) Shift+Arrows(R-Stick) + J(A) K(B) U(X) I(Y) F(L3) G(R3) Q(L) E(R) Z(ZL) C(ZR) Enter(+) Tab(-)",
            KeymapProfile::Mgba => "Arrows + X(A) Z(B) S(X) A(Y) Q(L) W(R) Enter Shift",
            KeymapProfile::OpenEmu => "Arrows + K(A) J(B) I(X) U(Y) Q(L) E(R) Enter Space",
            KeymapProfile::MelonDs => "Arrows + L(A) K(B) I(X) J(Y) Q(L) W(R) Enter Shift",
            KeymapProfile::Wasd => "WASD + Space(A) Esc(B) E(X) Q(Y) 1(L) 2(R) Enter Tab",
        }
    }
}

#[cfg(target_os = "macos")]
mod mac_native {
    use std::ffi::c_void;
    use std::ptr;

    #[link(name = "ApplicationServices", kind = "framework")]
    extern "C" {
        fn AXIsProcessTrusted() -> bool;
        fn AXIsProcessTrustedWithOptions(options: *const c_void) -> bool;
        static kAXTrustedCheckOptionPrompt: *const c_void;
        fn AXUIElementCreateSystemWide() -> *const c_void;
        fn AXUIElementCopyAttributeValue(
            element: *const c_void,
            attribute: *const c_void,
            value: *mut *const c_void,
        ) -> i32;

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
        fn CGEventPost(tap: u32, event: *mut c_void);
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        static kCFBooleanTrue: *const c_void;
        static kCFBooleanFalse: *const c_void;
        fn CFStringCreateWithCString(
            alloc: *const c_void,
            c_str: *const std::ffi::c_char,
            encoding: u32,
        ) -> *const c_void;
        fn CFDictionaryCreate(
            allocator: *const c_void,
            keys: *const *const c_void,
            values: *const *const c_void,
            num_values: isize,
            key_callbacks: *const c_void,
            value_callbacks: *const c_void,
        ) -> *const c_void;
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
    const K_CG_SCROLL_EVENT_UNIT_LINE: u32 = 1;

    const K_CF_STRING_ENCODING_UTF8: u32 = 0x0800_0100;

    pub fn is_trusted() -> bool {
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
            if live || AXIsProcessTrusted() {
                return true;
            }
            let sys = AXUIElementCreateSystemWide();
            if sys.is_null() {
                return false;
            }
            let attr = CFStringCreateWithCString(
                ptr::null(),
                c"AXFocusedApplication".as_ptr(),
                K_CF_STRING_ENCODING_UTF8,
            );
            let mut focused: *const c_void = ptr::null();
            let err = if !attr.is_null() {
                AXUIElementCopyAttributeValue(sys, attr, &mut focused)
            } else {
                -1
            };
            if !attr.is_null() {
                CFRelease(attr);
            }
            CFRelease(sys);
            if !focused.is_null() {
                CFRelease(focused);
            }
            err == 0 && !focused.is_null()
        }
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
            trusted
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
        let _ = std::process::Command::new("open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            .spawn();
    }
}

pub fn reset_old_accessibility_entries() -> bool {
    #[cfg(target_os = "macos")]
    {
        let mut ok = true;
        for bundle_id in ["com.pokepad.host.rs", "com.pokepad.host"] {
            let status = std::process::Command::new("tccutil")
                .args(["reset", "Accessibility", bundle_id])
                .status();
            if !status.map(|s| s.success()).unwrap_or(false) {
                ok = false;
            }
        }
        let _ = std::process::Command::new("open")
            .arg("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            .spawn();
        ok
    }
    #[cfg(not(target_os = "macos"))]
    {
        true
    }
}

pub fn compose_effective_buttons_for_profile(gp: GamepadState, profile: KeymapProfile) -> u32 {
    let mut b = gp.buttons;
    const STICK_THRESH: i16 = 8_000;
    if profile == KeymapProfile::NxPlay {
        if gp.left_stick_y < -STICK_THRESH {
            b |= 1u32 << 21; // LSTICK_UP
        } else if gp.left_stick_y > STICK_THRESH {
            b |= 1u32 << 22; // LSTICK_DOWN
        }
        if gp.left_stick_x < -STICK_THRESH {
            b |= 1u32 << 23; // LSTICK_LEFT
        } else if gp.left_stick_x > STICK_THRESH {
            b |= 1u32 << 24; // LSTICK_RIGHT
        }
        if gp.right_stick_y < -STICK_THRESH {
            b |= 1u32 << 25; // RSTICK_UP
        } else if gp.right_stick_y > STICK_THRESH {
            b |= 1u32 << 26; // RSTICK_DOWN
        }
        if gp.right_stick_x < -STICK_THRESH {
            b |= 1u32 << 27; // RSTICK_LEFT
        } else if gp.right_stick_x > STICK_THRESH {
            b |= 1u32 << 28; // RSTICK_RIGHT
        }
    } else {
        if gp.left_stick_y < -STICK_THRESH {
            b |= 1u32 << 11; // UP
        } else if gp.left_stick_y > STICK_THRESH {
            b |= 1u32 << 12; // DOWN
        }
        if gp.left_stick_x < -STICK_THRESH {
            b |= 1u32 << 13; // LEFT
        } else if gp.left_stick_x > STICK_THRESH {
            b |= 1u32 << 14; // RIGHT
        }
    }
    if gp.left_trigger > 64 {
        b |= 1u32 << 6; // ZL
    }
    if gp.right_trigger > 64 {
        b |= 1u32 << 7; // ZR
    }
    b
}

pub struct InputInjector {
    #[cfg(target_os = "macos")]
    mac_poster: Option<mac_native::MacEventPoster>,
    #[cfg(not(target_os = "macos"))]
    enigo: Option<Enigo>,
    prev_buttons: u32,
    active_profile: KeymapProfile,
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
            active_profile: KeymapProfile::default_for_os(),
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

    pub fn tap_test_key(&mut self, profile: KeymapProfile) -> bool {
        self.set_profile(profile);
        #[cfg(target_os = "macos")]
        {
            let Some(code) = map_button_to_mac_keycode(0, profile) else {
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
            let Some(key) = map_button_to_enigo_key(0, profile) else {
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
                    if let Some(code) = map_button_to_mac_keycode(bit, profile) {
                        let down = (buttons & mask) != 0;
                        let shift_held = (25..=28).contains(&bit);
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
            self.prev_buttons = buttons;
            let mut failed = false;
            for bit in 0..=28 {
                let mask = 1u32 << bit;
                if (changed & mask) != 0 {
                    if let Some(key) = map_button_to_enigo_key(bit, profile) {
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
            if failed {
                self.enigo = None;
            }
        }
    }

    pub fn apply_mouse(&mut self, ev: MouseInput, enabled: bool) {
        if !enabled {
            return;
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

    pub fn release_all(&mut self) {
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
                        if let Some(code) = map_button_to_mac_keycode(bit, profile) {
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
                        if let Some(key) = map_button_to_enigo_key(bit, profile) {
                            let _ = enigo.key(key, Direction::Release);
                        }
                    }
                }
            }
        }
    }
}

#[cfg(target_os = "macos")]
fn map_button_to_mac_keycode(bit: u32, profile: KeymapProfile) -> Option<u16> {
    // Carbon HIToolbox kVK_* virtual keycodes
    const KVK_A: u16 = 0x00;
    const KVK_S: u16 = 0x01;
    const KVK_D: u16 = 0x02;
    const KVK_F: u16 = 0x03;
    const KVK_H: u16 = 0x04;
    const KVK_G: u16 = 0x05;
    const KVK_Z: u16 = 0x06;
    const KVK_X: u16 = 0x07;
    const KVK_C: u16 = 0x08;
    const KVK_Q: u16 = 0x0C;
    const KVK_W: u16 = 0x0D;
    const KVK_E: u16 = 0x0E;
    const KVK_1: u16 = 0x12;
    const KVK_2: u16 = 0x13;
    const KVK_U: u16 = 0x20;
    const KVK_I: u16 = 0x22;
    const KVK_RETURN: u16 = 0x24;
    const KVK_L: u16 = 0x25;
    const KVK_J: u16 = 0x26;
    const KVK_K: u16 = 0x28;
    const KVK_TAB: u16 = 0x30;
    const KVK_SPACE: u16 = 0x31;
    const KVK_ESCAPE: u16 = 0x35;
    const KVK_SHIFT: u16 = 0x38;
    const KVK_F12: u16 = 0x6F;
    const KVK_F2: u16 = 0x78;
    const KVK_F1: u16 = 0x7A;
    const KVK_LEFT: u16 = 0x7B;
    const KVK_RIGHT: u16 = 0x7C;
    const KVK_DOWN: u16 = 0x7D;
    const KVK_UP: u16 = 0x7E;

    match profile {
        KeymapProfile::NxPlay => match bit {
            0 => Some(KVK_J),      // A
            1 => Some(KVK_K),      // B
            2 => Some(KVK_U),      // X
            3 => Some(KVK_I),      // Y
            4 => Some(KVK_Q),      // L
            5 => Some(KVK_E),      // R
            6 => Some(KVK_Z),      // ZL
            7 => Some(KVK_C),      // ZR
            8 => Some(KVK_RETURN), // Plus (+)
            9 => Some(KVK_TAB),    // Minus (-)
            10 => Some(KVK_H),
            11 => Some(KVK_UP),    // D-Pad Up
            12 => Some(KVK_DOWN),  // D-Pad Down
            13 => Some(KVK_LEFT),  // D-Pad Left
            14 => Some(KVK_RIGHT), // D-Pad Right
            15 => Some(KVK_F),     // L3 (Dash)
            16 => Some(KVK_G),     // R3
            17 => Some(KVK_F1),
            18 => Some(KVK_F2),
            19 => Some(KVK_F12),
            20 => Some(KVK_ESCAPE),
            21 => Some(KVK_W),     // Left Stick Up
            22 => Some(KVK_S),     // Left Stick Down
            23 => Some(KVK_A),     // Left Stick Left
            24 => Some(KVK_D),     // Left Stick Right
            25 => Some(KVK_UP),    // Right Stick Up (Shift+Up)
            26 => Some(KVK_DOWN),  // Right Stick Down (Shift+Down)
            27 => Some(KVK_LEFT),  // Right Stick Left (Shift+Left)
            28 => Some(KVK_RIGHT), // Right Stick Right (Shift+Right)
            _ => None,
        },
        KeymapProfile::Mgba => match bit {
            0 => Some(KVK_X),
            1 => Some(KVK_Z),
            2 => Some(KVK_S),
            3 => Some(KVK_A),
            4 => Some(KVK_Q),
            5 => Some(KVK_W),
            6 => Some(KVK_1),
            7 => Some(KVK_2),
            8 => Some(KVK_RETURN),
            9 => Some(KVK_SHIFT),
            10 => Some(KVK_H),
            11 => Some(KVK_UP),
            12 => Some(KVK_DOWN),
            13 => Some(KVK_LEFT),
            14 => Some(KVK_RIGHT),
            15 => Some(KVK_F),
            16 => Some(KVK_G),
            17 => Some(KVK_F1),
            18 => Some(KVK_F2),
            19 => Some(KVK_F12),
            20 => Some(KVK_ESCAPE),
            _ => None,
        },
        KeymapProfile::OpenEmu => match bit {
            0 => Some(KVK_K),
            1 => Some(KVK_J),
            2 => Some(KVK_I),
            3 => Some(KVK_U),
            4 => Some(KVK_Q),
            5 => Some(KVK_E),
            6 => Some(KVK_1),
            7 => Some(KVK_2),
            8 => Some(KVK_RETURN),
            9 => Some(KVK_SPACE),
            10 => Some(KVK_H),
            11 => Some(KVK_UP),
            12 => Some(KVK_DOWN),
            13 => Some(KVK_LEFT),
            14 => Some(KVK_RIGHT),
            15 => Some(KVK_F),
            16 => Some(KVK_G),
            17 => Some(KVK_F1),
            18 => Some(KVK_F2),
            19 => Some(KVK_F12),
            20 => Some(KVK_ESCAPE),
            _ => None,
        },
        KeymapProfile::MelonDs => match bit {
            0 => Some(KVK_L),
            1 => Some(KVK_K),
            2 => Some(KVK_I),
            3 => Some(KVK_J),
            4 => Some(KVK_Q),
            5 => Some(KVK_W),
            6 => Some(KVK_1),
            7 => Some(KVK_2),
            8 => Some(KVK_RETURN),
            9 => Some(KVK_SHIFT),
            10 => Some(KVK_H),
            11 => Some(KVK_UP),
            12 => Some(KVK_DOWN),
            13 => Some(KVK_LEFT),
            14 => Some(KVK_RIGHT),
            15 => Some(KVK_F),
            16 => Some(KVK_G),
            17 => Some(KVK_F1),
            18 => Some(KVK_F2),
            19 => Some(KVK_F12),
            20 => Some(KVK_ESCAPE),
            _ => None,
        },
        KeymapProfile::Wasd => match bit {
            0 => Some(KVK_SPACE),
            1 => Some(KVK_ESCAPE),
            2 => Some(KVK_E),
            3 => Some(KVK_Q),
            4 => Some(KVK_1),
            5 => Some(KVK_2),
            6 => Some(KVK_Z),
            7 => Some(KVK_X),
            8 => Some(KVK_RETURN),
            9 => Some(KVK_TAB),
            10 => Some(KVK_H),
            11 => Some(KVK_W),
            12 => Some(KVK_S),
            13 => Some(KVK_A),
            14 => Some(KVK_D),
            15 => Some(KVK_F),
            16 => Some(KVK_G),
            17 => Some(KVK_F1),
            18 => Some(KVK_F2),
            19 => Some(KVK_F12),
            20 => Some(KVK_ESCAPE),
            _ => None,
        },
    }
}

#[cfg(target_os = "windows")]
fn win_vk(vk: u16) -> Key {
    Key::Other(vk as u32)
}

#[cfg(not(target_os = "macos"))]
fn map_button_to_enigo_key(bit: u32, profile: KeymapProfile) -> Option<Key> {
    #[cfg(target_os = "windows")]
    let letter = |c: char| -> Key {
        match c {
            'a' => win_vk(0x41),
            'c' => win_vk(0x43),
            'd' => win_vk(0x44),
            'e' => win_vk(0x45),
            'f' => win_vk(0x46),
            'g' => win_vk(0x47),
            'h' => win_vk(0x48),
            'i' => win_vk(0x49),
            'j' => win_vk(0x4A),
            'k' => win_vk(0x4B),
            'l' => win_vk(0x4C),
            'q' => win_vk(0x51),
            's' => win_vk(0x53),
            'u' => win_vk(0x55),
            'w' => win_vk(0x57),
            'x' => win_vk(0x58),
            'z' => win_vk(0x5A),
            '1' => win_vk(0x31),
            '2' => win_vk(0x32),
            _ => Key::Unicode(c),
        }
    };
    #[cfg(not(target_os = "windows"))]
    let letter = |c: char| -> Key { Key::Unicode(c) };

    match profile {
        KeymapProfile::NxPlay => match bit {
            0 => Some(letter('j')),
            1 => Some(letter('k')),
            2 => Some(letter('u')),
            3 => Some(letter('i')),
            4 => Some(letter('q')),
            5 => Some(letter('e')),
            6 => Some(letter('z')),
            7 => Some(letter('c')),
            8 => Some(Key::Return),
            9 => Some(Key::Tab),
            10 => Some(letter('h')),
            11 => Some(Key::UpArrow),
            12 => Some(Key::DownArrow),
            13 => Some(Key::LeftArrow),
            14 => Some(Key::RightArrow),
            15 => Some(letter('f')),
            16 => Some(letter('g')),
            17 => Some(Key::F1),
            18 => Some(Key::F2),
            19 => Some(Key::F12),
            20 => Some(Key::Escape),
            21 => Some(letter('w')),
            22 => Some(letter('s')),
            23 => Some(letter('a')),
            24 => Some(letter('d')),
            _ => None,
        },
        KeymapProfile::Mgba => match bit {
            0 => Some(letter('x')),
            1 => Some(letter('z')),
            2 => Some(letter('s')),
            3 => Some(letter('a')),
            4 => Some(letter('q')),
            5 => Some(letter('w')),
            6 => Some(letter('1')),
            7 => Some(letter('2')),
            8 => Some(Key::Return),
            9 => Some(Key::Shift),
            10 => Some(letter('h')),
            11 => Some(Key::UpArrow),
            12 => Some(Key::DownArrow),
            13 => Some(Key::LeftArrow),
            14 => Some(Key::RightArrow),
            15 => Some(letter('f')),
            16 => Some(letter('g')),
            17 => Some(Key::F1),
            18 => Some(Key::F2),
            19 => Some(Key::F12),
            20 => Some(Key::Escape),
            _ => None,
        },
        KeymapProfile::OpenEmu => match bit {
            0 => Some(letter('k')),
            1 => Some(letter('j')),
            2 => Some(letter('i')),
            3 => Some(letter('u')),
            4 => Some(letter('q')),
            5 => Some(letter('e')),
            6 => Some(letter('1')),
            7 => Some(letter('2')),
            8 => Some(Key::Return),
            9 => Some(Key::Space),
            10 => Some(letter('h')),
            11 => Some(Key::UpArrow),
            12 => Some(Key::DownArrow),
            13 => Some(Key::LeftArrow),
            14 => Some(Key::RightArrow),
            15 => Some(letter('f')),
            16 => Some(letter('g')),
            17 => Some(Key::F1),
            18 => Some(Key::F2),
            19 => Some(Key::F12),
            20 => Some(Key::Escape),
            _ => None,
        },
        KeymapProfile::MelonDs => match bit {
            0 => Some(letter('l')),
            1 => Some(letter('k')),
            2 => Some(letter('i')),
            3 => Some(letter('j')),
            4 => Some(letter('q')),
            5 => Some(letter('w')),
            6 => Some(letter('1')),
            7 => Some(letter('2')),
            8 => Some(Key::Return),
            9 => Some(Key::Shift),
            10 => Some(letter('h')),
            11 => Some(Key::UpArrow),
            12 => Some(Key::DownArrow),
            13 => Some(Key::LeftArrow),
            14 => Some(Key::RightArrow),
            15 => Some(letter('f')),
            16 => Some(letter('g')),
            17 => Some(Key::F1),
            18 => Some(Key::F2),
            19 => Some(Key::F12),
            20 => Some(Key::Escape),
            _ => None,
        },
        KeymapProfile::Wasd => match bit {
            0 => Some(Key::Space),
            1 => Some(Key::Escape),
            2 => Some(letter('e')),
            3 => Some(letter('q')),
            4 => Some(letter('1')),
            5 => Some(letter('2')),
            6 => Some(letter('z')),
            7 => Some(letter('x')),
            8 => Some(Key::Return),
            9 => Some(Key::Tab),
            10 => Some(letter('h')),
            11 => Some(letter('w')),
            12 => Some(letter('s')),
            13 => Some(letter('a')),
            14 => Some(letter('d')),
            15 => Some(letter('f')),
            16 => Some(letter('g')),
            17 => Some(Key::F1),
            18 => Some(Key::F2),
            19 => Some(Key::F12),
            20 => Some(Key::Escape),
            _ => None,
        },
    }
}
