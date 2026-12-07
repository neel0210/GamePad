use enigo::{
    Button, Coordinate, Direction, Enigo, Key, Keyboard, Mouse, Settings,
};

pub struct InputInjector {
    enigo: Option<Enigo>,
    prev_buttons: u32,
}

impl InputInjector {
    pub fn new() -> Self {
        let enigo = Enigo::new(&Settings::default()).ok();
        Self {
            enigo,
            prev_buttons: 0,
        }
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
        self.prev_buttons = buttons;
        let Some(enigo) = self.enigo.as_mut() else { return };

        for bit in 0..=20 {
            let mask = 1u32 << bit;
            if (changed & mask) != 0 {
                if let Some(key) = map_button_to_key(bit) {
                    let dir = if (buttons & mask) != 0 {
                        Direction::Press
                    } else {
                        Direction::Release
                    };
                    let _ = enigo.key(key, dir);
                }
            }
        }
    }

    pub fn apply_mouse(&mut self, action: u8, button: u8, dx: i16, dy: i16, enabled: bool) {
        if !enabled {
            return;
        }
        let Some(enigo) = self.enigo.as_mut() else { return };
        match action {
            0 => {
                let _ = enigo.move_mouse(dx as i32, dy as i32, Coordinate::Rel);
            }
            1 | 2 => {
                let btn = match button {
                    2 => Button::Right,
                    3 => Button::Middle,
                    _ => Button::Left,
                };
                let dir = if action == 1 { Direction::Press } else { Direction::Release };
                let _ = enigo.button(btn, dir);
            }
            _ => {}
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

fn map_button_to_key(bit: u32) -> Option<Key> {
    match bit {
        0 => Some(Key::Unicode('x')), // A
        1 => Some(Key::Unicode('z')), // B
        2 => Some(Key::Unicode('s')), // X
        3 => Some(Key::Unicode('a')), // Y
        4 => Some(Key::Unicode('q')), // L
        5 => Some(Key::Unicode('w')), // R
        6 => Some(Key::Unicode('1')), // ZL
        7 => Some(Key::Unicode('2')), // ZR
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
