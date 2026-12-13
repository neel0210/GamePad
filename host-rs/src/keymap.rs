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
    (20, "MENU"),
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
    Yuzu,
    Citra,
    MelonDs,
    Mgba,
    RetroArch,
    OpenEmu,
    Dolphin,
    Pcsx2,
    DuckStation,
    Ppsspp,
    Rpcs3,
    Wasd,
}

impl KeymapProfile {
    pub const ALL: &'static [KeymapProfile] = &[
        KeymapProfile::NxPlay,
        KeymapProfile::Ryujinx,
        KeymapProfile::Yuzu,
        KeymapProfile::Citra,
        KeymapProfile::MelonDs,
        KeymapProfile::Mgba,
        KeymapProfile::RetroArch,
        KeymapProfile::OpenEmu,
        KeymapProfile::Dolphin,
        KeymapProfile::Pcsx2,
        KeymapProfile::DuckStation,
        KeymapProfile::Ppsspp,
        KeymapProfile::Rpcs3,
        KeymapProfile::Wasd,
    ];

    pub fn default_for_os() -> Self {
        #[cfg(target_os = "macos")]
        {
            KeymapProfile::Ryujinx
        }
        #[cfg(not(target_os = "macos"))]
        {
            KeymapProfile::RetroArch
        }
    }

    pub fn supports_analog_sticks(self) -> bool {
        matches!(
            self,
            KeymapProfile::NxPlay
                | KeymapProfile::Ryujinx
                | KeymapProfile::Yuzu
                | KeymapProfile::Citra
                | KeymapProfile::Dolphin
                | KeymapProfile::Pcsx2
                | KeymapProfile::Ppsspp
                | KeymapProfile::Rpcs3
        )
    }

    pub fn uses_right_stick_shift(self) -> bool {
        matches!(self, KeymapProfile::NxPlay)
    }

    #[cfg_attr(not(test), allow(dead_code))]
    pub fn id(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "nxplay",
            KeymapProfile::Ryujinx => "ryujinx",
            KeymapProfile::Yuzu => "yuzu",
            KeymapProfile::Citra => "citra",
            KeymapProfile::MelonDs => "melonds",
            KeymapProfile::Mgba => "mgba",
            KeymapProfile::RetroArch => "retroarch",
            KeymapProfile::OpenEmu => "openemu",
            KeymapProfile::Dolphin => "dolphin",
            KeymapProfile::Pcsx2 => "pcsx2",
            KeymapProfile::DuckStation => "duckstation",
            KeymapProfile::Ppsspp => "ppsspp",
            KeymapProfile::Rpcs3 => "rpcs3",
            KeymapProfile::Wasd => "wasd",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "NX Play",
            KeymapProfile::Ryujinx => "Ryujinx",
            KeymapProfile::Yuzu => "Eden / Citron / Sudachi",
            KeymapProfile::Citra => "Azahar / Citra",
            KeymapProfile::MelonDs => "melonDS",
            KeymapProfile::Mgba => "mGBA",
            KeymapProfile::RetroArch => "RetroArch",
            KeymapProfile::OpenEmu => "OpenEmu",
            KeymapProfile::Dolphin => "Dolphin",
            KeymapProfile::Pcsx2 => "PCSX2",
            KeymapProfile::DuckStation => "DuckStation",
            KeymapProfile::Ppsspp => "PPSSPP",
            KeymapProfile::Rpcs3 => "RPCS3",
            KeymapProfile::Wasd => "PC Games",
        }
    }

    pub fn from_saved_label(raw: &str) -> Option<Self> {
        let trimmed = raw.trim();
        if let Some(&p) = Self::ALL
            .iter()
            .find(|p| p.label().eq_ignore_ascii_case(trimmed) || p.id().eq_ignore_ascii_case(trimmed))
        {
            return Some(p);
        }
        // Legacy v1 labels
        match trimmed {
            "Switch / NX Play" | "Switch / NX" => Some(KeymapProfile::NxPlay),
            "Citra / Azahar" => Some(KeymapProfile::Citra),
            "mGBA / RetroArch" => Some(KeymapProfile::Mgba),
            "WASD / PC" => Some(KeymapProfile::Wasd),
            _ => None,
        }
    }

    pub fn from_app_name(app_name: &str) -> Option<Self> {
        let low = app_name.to_ascii_lowercase();
        if low.contains("ryujinx") {
            Some(KeymapProfile::Ryujinx)
        } else if low.contains("eden") || low.contains("citron") || low.contains("sudachi") || low.contains("yuzu") {
            Some(KeymapProfile::Yuzu)
        } else if low.contains("nx play") || low == "nx" {
            Some(KeymapProfile::NxPlay)
        } else if low.contains("azahar") || low.contains("citra") || low.contains("lime3ds") {
            Some(KeymapProfile::Citra)
        } else if low.contains("melonds") {
            Some(KeymapProfile::MelonDs)
        } else if low.contains("mgba") {
            Some(KeymapProfile::Mgba)
        } else if low.contains("retroarch") {
            Some(KeymapProfile::RetroArch)
        } else if low.contains("openemu") {
            Some(KeymapProfile::OpenEmu)
        } else if low.contains("dolphin") {
            Some(KeymapProfile::Dolphin)
        } else if low.contains("pcsx2") {
            Some(KeymapProfile::Pcsx2)
        } else if low.contains("duckstation") {
            Some(KeymapProfile::DuckStation)
        } else if low.contains("ppsspp") {
            Some(KeymapProfile::Ppsspp)
        } else if low.contains("rpcs3") {
            Some(KeymapProfile::Rpcs3)
        } else {
            None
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

pub fn default_key_name(bit: u32, profile: KeymapProfile) -> &'static str {
    match profile {
        KeymapProfile::NxPlay => match bit {
            0 => "J", 1 => "K", 2 => "U", 3 => "I",
            4 => "Q", 5 => "E", 6 => "Z", 7 => "C",
            8 => "Return", 9 => "Tab", 10 => "H",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G", 17 => "F1", 18 => "F2", 19 => "F12", 20 => "Escape",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "Up", 26 => "Down", 27 => "Left", 28 => "Right",
            _ => "—",
        },
        KeymapProfile::Ryujinx => match bit {
            0 => "Z", 1 => "X", 2 => "C", 3 => "V",
            4 => "E", 5 => "U", 6 => "Q", 7 => "O",
            8 => "Equal", 9 => "Minus",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "H",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "I", 26 => "K", 27 => "J", 28 => "L",
            _ => "—",
        },
        KeymapProfile::Yuzu => match bit {
            0 => "C", 1 => "X", 2 => "V", 3 => "Z",
            4 => "Q", 5 => "E", 6 => "R", 7 => "T",
            8 => "M", 9 => "N",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "I", 26 => "K", 27 => "J", 28 => "L",
            _ => "—",
        },
        KeymapProfile::Citra => match bit {
            0 => "A", 1 => "S", 2 => "Z", 3 => "X",
            4 => "Q", 5 => "W", 6 => "1", 7 => "2",
            8 => "M", 9 => "N", 10 => "B",
            11 => "T", 12 => "G", 13 => "F", 14 => "H",
            21 => "Up", 22 => "Down", 23 => "Left", 24 => "Right",
            25 => "I", 26 => "K", 27 => "J", 28 => "L",
            _ => "—",
        },
        KeymapProfile::MelonDs => match bit {
            0 => "X", 1 => "Z", 2 => "S", 3 => "A",
            4 => "Q", 5 => "W",
            8 => "Return", 9 => "Backspace",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            _ => "—",
        },
        KeymapProfile::Mgba => match bit {
            0 => "X", 1 => "Z",
            4 => "A", 5 => "S",
            8 => "Return", 9 => "Backspace",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            _ => "—",
        },
        KeymapProfile::RetroArch => match bit {
            0 => "X", 1 => "Z", 2 => "S", 3 => "A",
            4 => "Q", 5 => "W",
            8 => "Return", 9 => "RShift",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            17 => "F2", 18 => "F4", 19 => "F8", 20 => "F1",
            _ => "—",
        },
        KeymapProfile::OpenEmu => match bit {
            0 => "K", 1 => "J", 2 => "I", 3 => "U",
            4 => "Q", 5 => "E", 6 => "1", 7 => "2",
            8 => "Return", 9 => "Space",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            _ => "—",
        },
        KeymapProfile::Dolphin => match bit {
            0 => "X", 1 => "Z", 2 => "C", 3 => "S",
            5 => "D", 6 => "Q", 7 => "W",
            8 => "Return",
            11 => "T", 12 => "G", 13 => "F", 14 => "H",
            21 => "Up", 22 => "Down", 23 => "Left", 24 => "Right",
            25 => "I", 26 => "K", 27 => "J", 28 => "L",
            _ => "—",
        },
        KeymapProfile::Pcsx2 => match bit {
            0 => "L", 1 => "K", 2 => "I", 3 => "J",
            4 => "Q", 5 => "E", 6 => "1", 7 => "3",
            8 => "Return", 9 => "Backspace",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "2", 16 => "4",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "T", 26 => "G", 27 => "F", 28 => "H",
            _ => "—",
        },
        KeymapProfile::DuckStation => match bit {
            0 => "L", 1 => "K", 2 => "I", 3 => "J",
            4 => "Q", 5 => "E", 6 => "1", 7 => "3",
            8 => "Return", 9 => "Backspace",
            11 => "W", 12 => "S", 13 => "A", 14 => "D",
            15 => "2", 16 => "4",
            _ => "—",
        },
        KeymapProfile::Ppsspp => match bit {
            0 => "X", 1 => "Z", 2 => "S", 3 => "A",
            4 => "Q", 5 => "W",
            8 => "Space", 9 => "V",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            21 => "I", 22 => "K", 23 => "J", 24 => "L",
            _ => "—",
        },
        KeymapProfile::Rpcs3 => match bit {
            0 => "C", 1 => "X", 2 => "V", 3 => "Z",
            4 => "Q", 5 => "E", 6 => "R", 7 => "T",
            8 => "Return", 9 => "Space", 10 => "Backspace",
            11 => "Up", 12 => "Down", 13 => "Left", 14 => "Right",
            15 => "F", 16 => "G",
            21 => "W", 22 => "S", 23 => "A", 24 => "D",
            25 => "PageUp", 26 => "PageDown", 27 => "Home", 28 => "End",
            _ => "—",
        },
        KeymapProfile::Wasd => match bit {
            0 => "Space", 1 => "Escape", 2 => "E", 3 => "Q",
            4 => "1", 5 => "2", 6 => "Z", 7 => "X",
            8 => "Return", 9 => "Tab",
            11 => "W", 12 => "S", 13 => "A", 14 => "D",
            15 => "Shift", 16 => "C", 20 => "Escape",
            _ => "—",
        },
    }
}

pub fn display_key_for_bit(
    bit: u32,
    profile: KeymapProfile,
    overrides: &HashMap<u32, String>,
) -> &str {
    overrides
        .get(&bit)
        .map(String::as_str)
        .unwrap_or_else(|| default_key_name(bit, profile))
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
        K::Backspace => "Backspace",
        K::Delete => "Delete",
        K::Home => "Home",
        K::End => "End",
        K::PageUp => "PageUp",
        K::PageDown => "PageDown",
        K::Minus => "Minus",
        K::Equals => "Equal",
        K::OpenBracket => "LeftBracket",
        K::CloseBracket => "RightBracket",
        K::Semicolon => "Semicolon",
        K::Quote => "Quote",
        K::Comma => "Comma",
        K::Period => "Period",
        K::Slash => "Slash",
        K::Backslash => "Backslash",
        K::Backtick => "Grave",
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

#[cfg(target_os = "macos")]
pub fn key_name_to_mac_keycode(name: &str) -> Option<u16> {
    Some(match name {
        "A" => 0x00, "S" => 0x01, "D" => 0x02, "F" => 0x03, "H" => 0x04,
        "G" => 0x05, "Z" => 0x06, "X" => 0x07, "C" => 0x08, "V" => 0x09,
        "B" => 0x0B, "Q" => 0x0C, "W" => 0x0D, "E" => 0x0E, "R" => 0x0F,
        "Y" => 0x10, "T" => 0x11, "1" => 0x12, "2" => 0x13, "3" => 0x14,
        "4" => 0x15, "6" => 0x16, "5" => 0x17, "Equal" => 0x18, "9" => 0x19,
        "7" => 0x1A, "Minus" => 0x1B, "8" => 0x1C, "0" => 0x1D,
        "RightBracket" => 0x1E, "O" => 0x1F, "U" => 0x20, "LeftBracket" => 0x21,
        "I" => 0x22, "P" => 0x23, "Return" => 0x24, "L" => 0x25, "J" => 0x26,
        "Quote" => 0x27, "K" => 0x28, "Semicolon" => 0x29, "Backslash" => 0x2A,
        "Comma" => 0x2B, "Slash" => 0x2C, "N" => 0x2D, "M" => 0x2E,
        "Period" => 0x2F, "Tab" => 0x30, "Space" => 0x31, "Grave" => 0x32,
        "Backspace" => 0x33, "Escape" => 0x35, "Shift" => 0x38, "Alt" => 0x3A,
        "Ctrl" => 0x3B, "RShift" => 0x3C,
        "Num0" => 0x52, "Num1" => 0x53, "Num2" => 0x54, "Num3" => 0x55,
        "Num4" => 0x56, "Num5" => 0x57, "Num6" => 0x58, "Num7" => 0x59,
        "Num8" => 0x5B, "Num9" => 0x5C,
        "F5" => 0x60, "F6" => 0x61, "F7" => 0x62, "F3" => 0x63,
        "F8" => 0x64, "F9" => 0x65, "F11" => 0x67, "F10" => 0x6D, "F12" => 0x6F,
        "Home" => 0x73, "PageUp" => 0x74, "Delete" => 0x75, "F4" => 0x76,
        "End" => 0x77, "F2" => 0x78, "PageDown" => 0x79, "F1" => 0x7A,
        "Left" => 0x7B, "Right" => 0x7C, "Down" => 0x7D, "Up" => 0x7E,
        _ => return None,
    })
}

#[cfg(target_os = "macos")]
pub fn map_button_to_mac_keycode(bit: u32, profile: KeymapProfile) -> Option<u16> {
    key_name_to_mac_keycode(default_key_name(bit, profile))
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

#[cfg(target_os = "windows")]
fn win_vk(vk: u16) -> Key {
    Key::Other(vk as u32)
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
        "Backspace" => Key::Backspace,
        "Delete" => Key::Delete,
        "Shift" => Key::Shift,
        "RShift" => Key::RShift,
        "Ctrl" => Key::Control,
        "Alt" => Key::Alt,
        "Home" => Key::Home,
        "End" => Key::End,
        "PageUp" => Key::PageUp,
        "PageDown" => Key::PageDown,
        "Up" => Key::UpArrow,
        "Down" => Key::DownArrow,
        "Left" => Key::LeftArrow,
        "Right" => Key::RightArrow,
        "F1" => Key::F1, "F2" => Key::F2, "F3" => Key::F3, "F4" => Key::F4,
        "F5" => Key::F5, "F6" => Key::F6, "F7" => Key::F7, "F8" => Key::F8,
        "F9" => Key::F9, "F10" => Key::F10, "F11" => Key::F11, "F12" => Key::F12,
        "Minus" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBD) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('-') }
        }
        "Equal" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBB) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('=') }
        }
        "LeftBracket" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xDB) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('[') }
        }
        "RightBracket" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xDD) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode(']') }
        }
        "Semicolon" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBA) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode(';') }
        }
        "Quote" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xDE) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('\'') }
        }
        "Comma" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBC) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode(',') }
        }
        "Period" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBE) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('.') }
        }
        "Slash" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xBF) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('/') }
        }
        "Backslash" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xDC) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('\\') }
        }
        "Grave" => {
            #[cfg(target_os = "windows")]
            { win_vk(0xC0) }
            #[cfg(not(target_os = "windows"))]
            { Key::Unicode('`') }
        }
        "Num0" => { #[cfg(target_os = "windows")] { win_vk(0x60) } #[cfg(not(target_os = "windows"))] { Key::Unicode('0') } }
        "Num1" => { #[cfg(target_os = "windows")] { win_vk(0x61) } #[cfg(not(target_os = "windows"))] { Key::Unicode('1') } }
        "Num2" => { #[cfg(target_os = "windows")] { win_vk(0x62) } #[cfg(not(target_os = "windows"))] { Key::Unicode('2') } }
        "Num3" => { #[cfg(target_os = "windows")] { win_vk(0x63) } #[cfg(not(target_os = "windows"))] { Key::Unicode('3') } }
        "Num4" => { #[cfg(target_os = "windows")] { win_vk(0x64) } #[cfg(not(target_os = "windows"))] { Key::Unicode('4') } }
        "Num5" => { #[cfg(target_os = "windows")] { win_vk(0x65) } #[cfg(not(target_os = "windows"))] { Key::Unicode('5') } }
        "Num6" => { #[cfg(target_os = "windows")] { win_vk(0x66) } #[cfg(not(target_os = "windows"))] { Key::Unicode('6') } }
        "Num7" => { #[cfg(target_os = "windows")] { win_vk(0x67) } #[cfg(not(target_os = "windows"))] { Key::Unicode('7') } }
        "Num8" => { #[cfg(target_os = "windows")] { win_vk(0x68) } #[cfg(not(target_os = "windows"))] { Key::Unicode('8') } }
        "Num9" => { #[cfg(target_os = "windows")] { win_vk(0x69) } #[cfg(not(target_os = "windows"))] { Key::Unicode('9') } }
        _ => return None,
    })
}

#[cfg(not(target_os = "macos"))]
pub fn map_button_to_enigo_key(bit: u32, profile: KeymapProfile) -> Option<Key> {
    key_name_to_enigo_key(default_key_name(bit, profile))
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
    fn ryujinx_yuzu_dolphin_pcsx2_rpcs3_separate_sticks() {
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
        for prof in [
            KeymapProfile::Ryujinx,
            KeymapProfile::Yuzu,
            KeymapProfile::Citra,
            KeymapProfile::Dolphin,
            KeymapProfile::Pcsx2,
            KeymapProfile::Rpcs3,
        ] {
            assert!(prof.supports_analog_sticks());
            assert!(!prof.uses_right_stick_shift());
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
        let bits = parsed["bits"].as_object().expect("bits map");
        let profiles = parsed["profiles"].as_array().expect("profiles array");
        assert_eq!(profiles.len(), KeymapProfile::ALL.len());
        for &prof in KeymapProfile::ALL {
            let entry = profiles
                .iter()
                .find(|p| p["id"].as_str() == Some(prof.id()))
                .expect("profile present in keymaps.json");
            assert_eq!(entry["label"].as_str(), Some(prof.label()));
            assert_eq!(
                entry["rightStickShift"].as_bool().unwrap_or(false),
                prof.uses_right_stick_shift()
            );
            let bindings = entry["bindings"].as_object().expect("bindings map");
            for (name, key_val) in bindings {
                let bit = bits[name].as_u64().expect("valid bit") as u32;
                let expected = key_val.as_str().expect("key string");
                assert_eq!(
                    default_key_name(bit, prof),
                    expected,
                    "mismatch for {} bit {}",
                    prof.id(),
                    name
                );
                #[cfg(target_os = "macos")]
                assert!(
                    key_name_to_mac_keycode(expected).is_some(),
                    "missing mac keycode for {expected}"
                );
                #[cfg(not(target_os = "macos"))]
                assert!(
                    key_name_to_enigo_key(expected).is_some(),
                    "missing enigo key for {expected}"
                );
            }
        }
    }

    #[test]
    fn custom_override_precedence_and_legacy_labels_work() {
        let mut overrides = HashMap::new();
        overrides.insert(0u32, "Space".to_string());
        assert_eq!(display_key_for_bit(0, KeymapProfile::NxPlay, &overrides), "Space");
        assert_eq!(display_key_for_bit(1, KeymapProfile::NxPlay, &overrides), "K");
        assert_eq!(KeymapProfile::from_saved_label("Switch / NX Play"), Some(KeymapProfile::NxPlay));
        assert_eq!(KeymapProfile::from_saved_label("mGBA / RetroArch"), Some(KeymapProfile::Mgba));
        assert_eq!(KeymapProfile::from_saved_label("PCSX2"), Some(KeymapProfile::Pcsx2));
        #[cfg(target_os = "macos")]
        {
            assert_eq!(resolve_mac_keycode(0, KeymapProfile::NxPlay, &overrides), Some(0x31));
            assert_eq!(resolve_mac_keycode(1, KeymapProfile::NxPlay, &overrides), Some(0x28));
        }
    }
}
