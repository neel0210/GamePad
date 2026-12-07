use enigo::{
    Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings,
};

pub struct InputInjector {
    enigo: Option<Enigo>,
    prev_buttons: u32,
}

#[cfg(target_os = "macos")]
mod mac_ax {
    use std::ffi::c_void;
    use std::ptr;

    #[link(name = "ApplicationServices", kind = "framework")]
    extern "C" {
        fn AXIsProcessTrusted() -> bool;
        fn AXIsProcessTrustedWithOptions(options: *const c_void) -> bool;
        static kAXTrustedCheckOptionPrompt: *const c_void;
    }

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        static kCFBooleanTrue: *const c_void;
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

    pub fn is_trusted() -> bool {
        unsafe { AXIsProcessTrusted() }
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
}

pub fn is_accessibility_trusted() -> bool {
    #[cfg(target_os = "macos")]
    {
        mac_ax::is_trusted()
    }
    #[cfg(not(target_os = "macos"))]
    {
        true
    }
}

pub fn request_accessibility_prompt() {
    #[cfg(target_os = "macos")]
    {
        let _ = mac_ax::prompt_if_needed();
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

impl InputInjector {
    pub fn new() -> Self {
        let enigo = if is_accessibility_trusted() {
            Enigo::new(&Settings::default()).ok()
        } else {
            None
        };
        Self {
            enigo,
            prev_buttons: 0,
        }
    }

    fn ensure_enigo(&mut self) -> Option<&mut Enigo> {
        if !is_accessibility_trusted() {
            return None;
        }
        if self.enigo.is_none() {
            self.enigo = Enigo::new(&Settings::default()).ok();
        }
        self.enigo.as_mut()
    }

    pub fn reset_injector(&mut self) {
        self.enigo = None;
    }

    pub fn apply_gamepad(&mut self, buttons: u32, enabled: bool) {
        if !enabled {
            self.release_all();
            return;
        }
        let changed = self.prev_buttons ^ buttons;
        if changed == 0 {
            return;
        }
        if self.ensure_enigo().is_none() {
            return;
        }
        self.prev_buttons = buttons;
        let Some(enigo) = self.enigo.as_mut() else { return };

        let mut failed = false;
        for bit in 0..=20 {
            let mask = 1u32 << bit;
            if (changed & mask) != 0 {
                if let Some(key) = map_button_to_key(bit) {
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

    pub fn apply_mouse(
        &mut self,
        action: u8,
        button: u8,
        dx: i16,
        dy: i16,
        scroll_x: i16,
        scroll_y: i16,
        enabled: bool,
    ) {
        if !enabled {
            return;
        }
        let Some(enigo) = self.ensure_enigo() else { return };
        let mut failed = false;
        if dx != 0 || dy != 0 {
            if enigo.move_mouse(dx as i32, dy as i32, Coordinate::Rel).is_err() {
                failed = true;
            }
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

    pub fn release_all(&mut self) {
        if self.prev_buttons == 0 {
            return;
        }
        let active = self.prev_buttons;
        self.prev_buttons = 0;
        if let Some(enigo) = self.enigo.as_mut() {
            for bit in 0..=20 {
                if (active & (1u32 << bit)) != 0 {
                    if let Some(key) = map_button_to_key(bit) {
                        let _ = enigo.key(key, Direction::Release);
                    }
                }
            }
        }
    }
}

#[cfg(target_os = "macos")]
fn ansi_key(ch: char) -> Key {
    // macOS virtual keycodes (kVK_ANSI_*) so games/emulators receive physical key events
    let code: u32 = match ch {
        'a' => 0x00,
        's' => 0x01,
        'z' => 0x06,
        'x' => 0x07,
        'q' => 0x0C,
        'w' => 0x0D,
        '1' => 0x12,
        '2' => 0x13,
        _ => return Key::Unicode(ch),
    };
    Key::Other(code)
}

#[cfg(not(target_os = "macos"))]
fn ansi_key(ch: char) -> Key {
    Key::Unicode(ch)
}

fn map_button_to_key(bit: u32) -> Option<Key> {
    match bit {
        0 => Some(ansi_key('x')), // A
        1 => Some(ansi_key('z')), // B
        2 => Some(ansi_key('s')), // X
        3 => Some(ansi_key('a')), // Y
        4 => Some(ansi_key('q')), // L
        5 => Some(ansi_key('w')), // R
        6 => Some(ansi_key('1')), // ZL
        7 => Some(ansi_key('2')), // ZR
        8 => Some(Key::Return),       // Start
        9 => Some(Key::Shift),        // Select
        11 => Some(Key::UpArrow),     // DPad Up
        12 => Some(Key::DownArrow),   // DPad Down
        13 => Some(Key::LeftArrow),   // DPad Left
        14 => Some(Key::RightArrow),  // DPad Right
        17 => Some(Key::F1),          // Save State
        18 => Some(Key::F2),          // Load State
        19 => Some(Key::F12),         // Screenshot
        _ => None,
    }
}
