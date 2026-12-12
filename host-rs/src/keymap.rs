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

    pub fn id(self) -> &'static str {
        match self {
            KeymapProfile::NxPlay => "nxplay",
            KeymapProfile::Mgba => "mgba",
            KeymapProfile::OpenEmu => "openemu",
            KeymapProfile::MelonDs => "melonds",
            KeymapProfile::Wasd => "wasd",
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
}
