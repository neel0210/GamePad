pub const MAGIC: u16 = 0x504B;
pub const VERSION: u8 = 0x02;
pub const HEADER_SIZE: usize = 24;

pub const CH_CONTROL: u8 = 0x01;
pub const CH_INPUT: u8 = 0x02;

pub const FLAG_ENCRYPTED: u8 = 0x01;

pub const MSG_PAIR_REQUEST: u8 = 0x02;
pub const MSG_PAIR_CHALLENGE: u8 = 0x03;
pub const MSG_PAIR_VERIFY: u8 = 0x04;
pub const MSG_PAIR_RESULT: u8 = 0x05;
pub const MSG_CLOCK_SYNC_PING: u8 = 0x06;
pub const MSG_CLOCK_SYNC_PONG: u8 = 0x07;
pub const MSG_SESSION_HELLO: u8 = 0x08;
pub const MSG_SESSION_CHALLENGE: u8 = 0x09;
pub const MSG_SESSION_FINISH: u8 = 0x0A;
pub const MSG_DISCONNECT: u8 = 0x0C;
pub const MSG_CLIPBOARD_SYNC: u8 = 0x0E;
pub const MSG_VERSION_INFO: u8 = 0x0F;
/// Signed entitlement lease proof (encrypted control channel only).
/// Payload: lease body + "\n" + signature hex, at most 512 bytes.
pub const MSG_ENTITLEMENT: u8 = 0x10;

pub const INPUT_GAMEPAD_STATE: u8 = 0x01;
pub const INPUT_MOUSE_EVENT: u8 = 0x03;

/// 128-packet sliding replay window (seq >= 1).
#[derive(Debug, Clone, Default)]
pub struct ReplayWindow {
    highest: u64,
    bitmap: u128,
}

impl ReplayWindow {
    pub fn check_and_accept(&mut self, seq: u64) -> bool {
        if seq == 0 {
            return false;
        }
        if self.highest == 0 {
            self.highest = seq;
            self.bitmap = 1;
            return true;
        }
        if seq > self.highest {
            let shift = seq - self.highest;
            self.bitmap = if shift >= 128 {
                1
            } else {
                (self.bitmap << shift) | 1
            };
            self.highest = seq;
            return true;
        }
        let delta = self.highest - seq;
        if delta >= 128 {
            return false;
        }
        let bit = 1u128 << delta;
        if (self.bitmap & bit) != 0 {
            return false;
        }
        self.bitmap |= bit;
        true
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PacketHeader {
    pub channel: u8,
    pub msg_type: u8,
    pub flags: u8,
    pub sequence: u64,
    pub timestamp_us: u64,
    pub payload_len: u16,
}

impl PacketHeader {
    pub fn encode(&self) -> [u8; HEADER_SIZE] {
        let mut out = [0u8; HEADER_SIZE];
        out[0..2].copy_from_slice(&MAGIC.to_be_bytes());
        out[2] = VERSION;
        out[3] = self.channel;
        out[4] = self.msg_type;
        out[5] = self.flags;
        out[6..14].copy_from_slice(&self.sequence.to_be_bytes());
        out[14..22].copy_from_slice(&self.timestamp_us.to_be_bytes());
        out[22..24].copy_from_slice(&self.payload_len.to_be_bytes());
        out
    }

    pub fn decode(buf: &[u8]) -> Result<Self, &'static str> {
        if buf.len() < HEADER_SIZE {
            return Err("buffer too short");
        }
        let magic = u16::from_be_bytes([buf[0], buf[1]]);
        if magic != MAGIC {
            return Err("invalid magic");
        }
        if buf[2] != VERSION {
            return Err("unsupported version");
        }
        Ok(Self {
            channel: buf[3],
            msg_type: buf[4],
            flags: buf[5],
            sequence: u64::from_be_bytes(buf[6..14].try_into().unwrap()),
            timestamp_us: u64::from_be_bytes(buf[14..22].try_into().unwrap()),
            payload_len: u16::from_be_bytes(buf[22..24].try_into().unwrap()),
        })
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct GamepadState {
    pub buttons: u32,
    pub left_stick_x: i16,
    pub left_stick_y: i16,
    pub right_stick_x: i16,
    pub right_stick_y: i16,
    pub left_trigger: u8,
    pub right_trigger: u8,
    pub special_flags: u16,
}

impl GamepadState {
    pub const SIZE: usize = 16;

    #[cfg_attr(not(test), allow(dead_code))]
    pub fn encode(&self) -> [u8; Self::SIZE] {
        let mut out = [0u8; Self::SIZE];
        out[0..4].copy_from_slice(&self.buttons.to_be_bytes());
        out[4..6].copy_from_slice(&self.left_stick_x.to_be_bytes());
        out[6..8].copy_from_slice(&self.left_stick_y.to_be_bytes());
        out[8..10].copy_from_slice(&self.right_stick_x.to_be_bytes());
        out[10..12].copy_from_slice(&self.right_stick_y.to_be_bytes());
        out[12] = self.left_trigger;
        out[13] = self.right_trigger;
        out[14..16].copy_from_slice(&self.special_flags.to_be_bytes());
        out
    }

    pub fn decode(buf: &[u8]) -> Result<Self, &'static str> {
        if buf.len() < Self::SIZE {
            return Err("gamepad buffer too short");
        }
        Ok(Self {
            buttons: u32::from_be_bytes(buf[0..4].try_into().unwrap()),
            left_stick_x: i16::from_be_bytes(buf[4..6].try_into().unwrap()),
            left_stick_y: i16::from_be_bytes(buf[6..8].try_into().unwrap()),
            right_stick_x: i16::from_be_bytes(buf[8..10].try_into().unwrap()),
            right_stick_y: i16::from_be_bytes(buf[10..12].try_into().unwrap()),
            left_trigger: buf[12],
            right_trigger: buf[13],
            special_flags: u16::from_be_bytes(buf[14..16].try_into().unwrap()),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn spec_example1_roundtrip() {
        let hdr = PacketHeader {
            channel: CH_INPUT,
            msg_type: INPUT_GAMEPAD_STATE,
            flags: 0,
            sequence: 42,
            timestamp_us: 100_000_000,
            payload_len: 16,
        };
        let state = GamepadState {
            buttons: (1 << 0) | (1 << 14),
            ..Default::default()
        };
        let mut wire = Vec::new();
        wire.extend_from_slice(&hdr.encode());
        wire.extend_from_slice(&state.encode());
        let expected: [u8; 40] = [
            0x50, 0x4B, 0x02, 0x02, 0x01, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2A,
            0x00, 0x00, 0x00, 0x00, 0x05, 0xF5, 0xE1, 0x00,
            0x00, 0x10,
            0x00, 0x00, 0x40, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00,
        ];
        assert_eq!(wire.as_slice(), &expected);
        assert_eq!(PacketHeader::decode(&wire).unwrap(), hdr);
        assert_eq!(GamepadState::decode(&wire[HEADER_SIZE..]).unwrap(), state);

        // Version 1 must be rejected.
        let mut v1 = expected;
        v1[2] = 0x01;
        assert!(PacketHeader::decode(&v1).is_err());
    }

    #[test]
    fn replay_window_rejects_zero_duplicates_and_stale_packets() {
        let mut win = ReplayWindow::default();
        assert!(!win.check_and_accept(0));
        assert!(win.check_and_accept(1));
        assert!(!win.check_and_accept(1));
        assert!(win.check_and_accept(5));
        assert!(win.check_and_accept(3));
        assert!(!win.check_and_accept(3));
        assert!(win.check_and_accept(200));
        assert!(!win.check_and_accept(5)); // fallen out of 128-packet window
        assert!(win.check_and_accept(100));
        assert!(!win.check_and_accept(100));
    }
}
