use std::collections::HashMap;

use eframe::egui;
#[cfg(not(target_os = "macos"))]
use enigo::Key;

use crate::protocol::GamepadState;

pub const BUTTON_LABELS: &[(u32, &str)] = &[
    (0, "A"),
    (1, "B"),
    (2, "X"),
    (3, "Y"),
    (4, "L"),
    (5, "R"),
    (6, "ZL"),
    (7, "ZR"),
    (8, "START"),
    (9, "SELECT"),
    (10, "HOME"),
    (11, "UP"),
    (12, "DOWN"),
    (13, "LEFT"),
    (14, "RIGHT"),
    (15, "L3"),
    (16, "R3"),
    (17, "SAVE"),
    (18, "LOAD"),
    (19, "SHOT"),
    (21, "LS-UP"),
    (22, "LS-DN"),
    (23, "LS-LT"),
    (24, "LS-RT"),
    (25, "RS-UP"),
    (26, "RS-DN"),
    (27, "RS-LT"),
    (28, "RS-RT"),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeymapProfile {
    NxPlay,
    Ryujinx,
    Citra,
    Mgba,
    OpenEmu,
    MelonDs,
    Wasd,
}

impl KeymapProfile {
    pub const ALL: &'static [KeymapProfile] = &[
        KeymapProfile::NxPlay,
        KeymapProfile::Ryujinx,
        KeymapProfile::Citra,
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

    pub fn supports_analog_sticks(self) -> bool {
        matches!(self, KeymapProfile::NxPlay | KeymapProfile::Ryujinx | KeymapProfile::Citra)
    }

    #[cfg_attr(not(test), allow(dead_code))]
    pub fn id(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "nxplay",
            KeymapProfile::Ryujinx => "ryujinx",
            KeymapProfile::Citra => "citra",
            KeymapProfile::Mgba => "mgba",
            KeymapProfile::OpenEmu => "openemu",
            KeymapProfile::MelonDs => "melonds",
            KeymapProfile::Wasd => "wasd",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "Switch / NX Play",
            KeymapProfile::Ryujinx => "Ryujinx",
            KeymapProfile::Citra => "Citra / Azahar",
            KeymapProfile::Mgba => "mGBA / RetroArch",
            KeymapProfile::OpenEmu => "OpenEmu",
            KeymapProfile::MelonDs => "melonDS",
            KeymapProfile::Wasd => "WASD / PC",
        }
    }
}

pub fn compose_effective_buttons_for_profile(gp: GamepadState, profile: KeymapProfile) -> u32 {
    let mut b = gp.buttons;
    const STICK_THRESH: i16 = 4_500;
    if profile.supports_analog_sticks() {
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

#[cfg(target_os = "macos")]
pub fn map_button_to_mac_keycode(bit: u32, profile: KeymapProfile) -> Option<u16> {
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
        KeymapProfile::NxPlay | KeymapProfile::Ryujinx | KeymapProfile::Citra => match bit {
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
pub fn map_button_to_enigo_key(bit: u32, profile: KeymapProfile) -> Option<Key> {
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
        KeymapProfile::NxPlay | KeymapProfile::Ryujinx | KeymapProfile::Citra => match bit {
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
            25 => Some(Key::UpArrow),
            26 => Some(Key::DownArrow),
            27 => Some(Key::LeftArrow),
            28 => Some(Key::RightArrow),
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

pub fn key_name_from_egui(key: egui::Key) -> Option<&'static str> {
    use egui::Key as K;
    Some(match key {
        K::A => "A", K::B => "B", K::C => "C", K::D => "D", K::E => "E",
        K::F => "F", K::G => "G", K::H => "H", K::I => "I", K::J => "J",
        K::K => "K", K::L => "L", K::M => "M", K::N => "N", K::O => "O",
        K::P => "P", K::Q => "Q", K::R => "R", K::S => "S", K::T => "T",
        K::U => "U", K::V => "V", K::W => "W", K::X => "X", K::Y => "Y",
        K::Z => "Z",
        K::Num0 => "0", K::Num1 => "1", K::Num2 => "2", K::Num3 => "3", K::Num4 => "4",
        K::Num5 => "5", K::Num6 => "6", K::Num7 => "7", K::Num8 => "8", K::Num9 => "9",
        K::Space => "Space",
        K::Enter => "Return",
        K::Tab => "Tab",
        K::ArrowUp => "Up",
        K::ArrowDown => "Down",
        K::ArrowLeft => "Left",
        K::ArrowRight => "Right",
        K::F1 => "F1", K::F2 => "F2", K::F3 => "F3", K::F4 => "F4",
        K::F5 => "F5", K::F6 => "F6", K::F7 => "F7", K::F8 => "F8",
        K::F9 => "F9", K::F10 => "F10", K::F11 => "F11", K::F12 => "F12",
        _ => return None,
    })
}

pub fn default_key_name(bit: u32, profile: KeymapProfile) -> &'static str {
    match profile {
        KeymapProfile::NxPlay | KeymapProfile::Ryujinx | KeymapProfile::Citra => match bit {
            0 => "J", 1 => "K", 2 => "U", 3 => "I",
            4 => "Q", 5 => "E", 6 => "Z", 7 => "C",
            8 => "Return", 9 => "Tab", 10 => "H",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "Up", 26 => "Down", 27 => "Left", 28 => "Right",
            _ => "—",
        },
        KeymapProfile::Mgba => match bit {
            0 => "X", 1 => "Z", 2 => "S", 3 => "A",
            4 => "Q", 5 => "W", 6 => "1", 7 => "2",
            8 => "Return", 9 => "Shift", 10 => "H",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            _ => "—",
        },
        KeymapProfile::OpenEmu => match bit {
            0 => "K", 1 => "J", 2 => "I", 3 => "U",
            4 => "Q", 5 => "E", 6 => "1", 7 => "2",
            8 => "Return", 9 => "Space", 10 => "H",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            _ => "—",
        },
        KeymapProfile::MelonDs => match bit {
            0 => "L", 1 => "K", 2 => "I", 3 => "J",
            4 => "Q", 5 => "W", 6 => "1", 7 => "2",
            8 => "Return", 9 => "Shift", 10 => "H",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            _ => "—",
        },
        KeymapProfile::Wasd => match bit {
            0 => "Space", 1 => "Escape", 2 => "E", 3 => "Q",
            4 => "1", 5 => "2", 6 => "Z", 7 => "X",
            8 => "Return", 9 => "Tab", 10 => "H",
            11 => "W", 12 => "S", 13 => "A", 14 => "D",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            _ => "—",
        },
    }
}

pub fn display_key_for_bit<'a>(
    bit: u32,
    profile: KeymapProfile,
    overrides: &'a HashMap<u32, String>,
) -> &'a str {
    overrides
        .get(&bit)
        .map(String::as_str)
        .unwrap_or_else(|| default_key_name(bit, profile))
}

#[cfg(target_os = "macos")]
pub fn key_name_to_mac_keycode(name: &str) -> Option<u16> {
    Some(match name {
        "A" => 0x00, "S" => 0x01, "D" => 0x02, "F" => 0x03, "H" => 0x04,
        "G" => 0x05, "Z" => 0x06, "X" => 0x07, "C" => 0x08, "V" => 0x09,
        "B" => 0x0B, "Q" => 0x0C, "W" => 0x0D, "E" => 0x0E, "R" => 0x0F,
        "Y" => 0x10, "T" => 0x11, "1" => 0x12, "2" => 0x13, "3" => 0x14,
        "4" => 0x15, "6" => 0x16, "5" => 0x17, "9" => 0x19, "7" => 0x1A,
        "8" => 0x1C, "0" => 0x1D, "O" => 0x1F, "U" => 0x20, "I" => 0x22,
        "P" => 0x23, "Return" => 0x24, "L" => 0x25, "J" => 0x26, "K" => 0x28,
        "N" => 0x2D, "M" => 0x2E, "Tab" => 0x30, "Space" => 0x31, "Escape" => 0x35,
        "Shift" => 0x38, "F5" => 0x60, "F6" => 0x61, "F7" => 0x62, "F3" => 0x63,
        "F8" => 0x64, "F9" => 0x65, "F11" => 0x67, "F10" => 0x6D, "F12" => 0x6F,
        "F4" => 0x76, "F2" => 0x78, "F1" => 0x7A, "Left" => 0x7B, "Right" => 0x7C,
        "Down" => 0x7D, "Up" => 0x7E,
        _ => return None,
    })
}

#[cfg(target_os = "macos")]
pub fn resolve_mac_keycode(
    bit: u32,
    profile: KeymapProfile,
    overrides: &HashMap<u32, String>,
) -> Option<u16> {
    if let Some(name) = overrides.get(&bit) {
        if let Some(kc) = key_name_to_mac_keycode(name) {
            return Some(kc);
        }
    }
    map_button_to_mac_keycode(bit, profile)
}

#[cfg(not(target_os = "macos"))]
pub fn key_name_to_enigo_key(name: &str) -> Option<Key> {
    if name.len() == 1 {
        let ch = name.chars().next()?;
        if ch.is_ascii_alphanumeric() {
            #[cfg(target_os = "windows")]
            return Some(win_vk(ch.to_ascii_uppercase() as u16));
            #[cfg(not(target_os = "windows"))]
            return Some(Key::Unicode(ch.to_ascii_lowercase()));
        }
    }
    Some(match name {
        "Space" => Key::Space,
        "Return" => Key::Return,
        "Tab" => Key::Tab,
        "Escape" => Key::Escape,
        "Shift" => Key::Shift,
        "Up" => Key::UpArrow,
        "Down" => Key::DownArrow,
        "Left" => Key::LeftArrow,
        "Right" => Key::RightArrow,
        "F1" => Key::F1, "F2" => Key::F2, "F3" => Key::F3, "F4" => Key::F4,
        "F5" => Key::F5, "F6" => Key::F6, "F7" => Key::F7, "F8" => Key::F8,
        "F9" => Key::F9, "F10" => Key::F10, "F11" => Key::F11, "F12" => Key::F12,
        _ => return None,
    })
}

#[cfg(not(target_os = "macos"))]
pub fn resolve_enigo_key(
    bit: u32,
    profile: KeymapProfile,
    overrides: &HashMap<u32, String>,
) -> Option<Key> {
    if let Some(name) = overrides.get(&bit) {
        if let Some(k) = key_name_to_enigo_key(name) {
            return Some(k);
        }
    }
    map_button_to_enigo_key(bit, profile)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn nxplay_separates_dpad_left_stick_and_right_stick_bits() {
        let gp = GamepadState {
            buttons: 1 << 11, // D-Pad UP
            left_stick_x: 20_000,
            left_stick_y: -20_000,
            right_stick_x: -20_000,
            right_stick_y: 20_000,
            left_trigger: 200,
            right_trigger: 0,
            special_flags: 0,
        };
        let eff = compose_effective_buttons_for_profile(gp, KeymapProfile::NxPlay);
        assert_ne!(eff & (1 << 11), 0); // D-Pad UP preserved
        assert_ne!(eff & (1 << 21), 0); // LS-UP
        assert_ne!(eff & (1 << 24), 0); // LS-RIGHT
        assert_ne!(eff & (1 << 27), 0); // RS-LEFT
        assert_ne!(eff & (1 << 26), 0); // RS-DOWN
        assert_ne!(eff & (1 << 6), 0);  // ZL
        assert_eq!(eff & (1 << 7), 0);  // ZR off
    }

    #[test]
    fn mgba_maps_left_stick_to_dpad() {
        let gp = GamepadState {
            buttons: 0,
            left_stick_x: -16_000,
            left_stick_y: 0,
            right_stick_x: 20_000,
            right_stick_y: -20_000,
            left_trigger: 0,
            right_trigger: 0,
            special_flags: 0,
        };
        let eff = compose_effective_buttons_for_profile(gp, KeymapProfile::Mgba);
        assert_ne!(eff & (1 << 13), 0); // D-Pad LEFT
        assert_eq!(eff & (1 << 23), 0);
        assert_eq!(eff & (1 << 25), 0);
    }

    #[test]
    fn ryujinx_and_citra_keep_left_stick_separate_from_dpad() {
        let gp = GamepadState {
            buttons: 1 << 12, // D-Pad DOWN
            left_stick_x: -6_000,
            left_stick_y: 6_000,
            right_stick_x: 0,
            right_stick_y: -6_000,
            left_trigger: 0,
            right_trigger: 0,
            special_flags: 0,
        };
        for prof in [KeymapProfile::Ryujinx, KeymapProfile::Citra] {
            assert!(prof.supports_analog_sticks());
            let eff = compose_effective_buttons_for_profile(gp, prof);
            assert_ne!(eff & (1 << 12), 0);
            assert_ne!(eff & (1 << 22), 0); // LS-DN
            assert_ne!(eff & (1 << 23), 0); // LS-LT
            assert_ne!(eff & (1 << 25), 0); // RS-UP
        }
    }

    #[test]
    fn shared_protocol_keymaps_json_matches_rust_profiles() {
        let raw = include_str!("../../protocol/keymaps.json");
        let parsed: serde_json::Value = serde_json::from_str(raw).expect("valid keymaps.json");
        let profiles = parsed["profiles"].as_object().expect("profiles map");
        for &prof in KeymapProfile::ALL {
            let entry = profiles.get(prof.id()).expect("profile present in keymaps.json");
            assert_eq!(entry["label"].as_str(), Some(prof.label()));
        }
        #[cfg(target_os = "macos")]
        {
            let nx = &profiles["nxplay"];
            assert_eq!(nx["buttons"]["a"].as_str(), Some("J"));
            assert_eq!(map_button_to_mac_keycode(0, KeymapProfile::NxPlay), Some(0x26));
            assert_eq!(nx["buttons"]["l3"].as_str(), Some("F"));
            assert_eq!(map_button_to_mac_keycode(15, KeymapProfile::NxPlay), Some(0x03));
            assert_eq!(nx["leftStick"]["up"].as_str(), Some("W"));
            assert_eq!(map_button_to_mac_keycode(21, KeymapProfile::NxPlay), Some(0x0D));
            assert_eq!(nx["rightStick"]["up"].as_str(), Some("Shift+Up"));
            assert_eq!(map_button_to_mac_keycode(25, KeymapProfile::NxPlay), Some(0x7E));
        }
    }

    #[test]
    fn custom_override_precedence_works() {
        let mut overrides = HashMap::new();
        overrides.insert(0u32, "Space".to_string());
        assert_eq!(display_key_for_bit(0, KeymapProfile::NxPlay, &overrides), "Space");
        assert_eq!(display_key_for_bit(1, KeymapProfile::NxPlay, &overrides), "K");
        #[cfg(target_os = "macos")]
        {
            assert_eq!(resolve_mac_keycode(0, KeymapProfile::NxPlay, &overrides), Some(0x31));
            assert_eq!(resolve_mac_keycode(1, KeymapProfile::NxPlay, &overrides), Some(0x28));
        }
    }
}
