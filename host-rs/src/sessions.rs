//! Phase 4 multi-controller foundation: pure player-slot allocation,
//! transport labelling, clock-sync RTT estimation and GamepadState ->
//! XUSB (Xbox 360) report mapping. No I/O here so every rule is unit
//! tested on any platform; `network.rs` owns the live session map and
//! `vigem.rs` owns the Windows virtual-pad FFI.

use crate::protocol::GamepadState;

/// Single-player cap on the Free tier (P1 only).
pub const FREE_MAX_PLAYERS: u8 = 1;

/// Hard cap on simultaneous phones with GamePad Pro (players 1..=4).
pub const MAX_PLAYERS: u8 = 4;

/// Effective player cap for the current license tier (Free: P1, Pro: P1-P4).
pub fn max_players_for(is_pro: bool) -> u8 {
    if is_pro { MAX_PLAYERS } else { FREE_MAX_PLAYERS }
}

/// PAIR_RESULT status sent to a 5th phone (0 ok, 1 bad code, 2 unknown
/// device, 3 pairing closed, 4 rate limited, 5 host full). Older phone
/// builds show a generic pairing failure for unknown statuses.
pub const PAIR_STATUS_HOST_FULL: u8 = 5;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Transport {
    /// Encrypted UDP input (Wi-Fi or USB tethering network).
    Udp,
    /// Encrypted TCP tunnel (ADB reverse over USB).
    TcpUsb,
}

impl Transport {
    pub fn label(self) -> &'static str {
        match self {
            Transport::Udp => "Wi-Fi/UDP",
            Transport::TcpUsb => "USB/TCP",
        }
    }
}

/// Lowest free player slot in 1..=cap, or None when full.
/// `occupied` may contain duplicates / out-of-range values; both ignored.
pub fn lowest_free_slot_with_cap(occupied: &[u8], max_players: u8) -> Option<u8> {
    let cap = max_players.clamp(FREE_MAX_PLAYERS, MAX_PLAYERS);
    (1..=cap).find(|slot| !occupied.contains(slot))
}

/// Lowest free player slot in 1..=MAX_PLAYERS, or None when full.
#[cfg(test)]
pub fn lowest_free_slot(occupied: &[u8]) -> Option<u8> {
    lowest_free_slot_with_cap(occupied, MAX_PLAYERS)
}

/// Slot a (re)connecting device should get within `max_players` cap: its
/// existing slot when it already has a session (re-auth must never move or
/// evict anyone), otherwise the lowest free slot, otherwise None (host full).
pub fn slot_for_connect_with_cap(
    existing_slot: Option<u8>,
    occupied: &[u8],
    max_players: u8,
) -> Option<u8> {
    let cap = max_players.clamp(FREE_MAX_PLAYERS, MAX_PLAYERS);
    match existing_slot {
        Some(slot) if (1..=cap).contains(&slot) => Some(slot),
        _ => lowest_free_slot_with_cap(occupied, cap),
    }
}

/// Slot a (re)connecting device should get within MAX_PLAYERS.
#[cfg(test)]
pub fn slot_for_connect(existing_slot: Option<u8>, occupied: &[u8]) -> Option<u8> {
    slot_for_connect_with_cap(existing_slot, occupied, MAX_PLAYERS)
}

/// Per-session clock-sync tracker.
///
/// The phone sends CLOCK_SYNC_PING(t1) and computes true RTT itself from
/// our pong; the host never sees t4, so an exact host-side RTT is
/// impossible with the current protocol. What the host *can* measure is
/// one-way delay variation: offset = host_recv - t1 = clock_offset +
/// one_way_delay. The minimum offset seen approximates clock_offset +
/// base one-way delay, so excess = offset - min_offset is queueing above
/// the base path. We report 2 * smoothed excess as an *estimate* (UI
/// labels it "≈"), which on a LAN tracks real RTT closely because the
/// base one-way delay is sub-millisecond. Documented in MULTIPLAYER.md.
#[derive(Clone, Copy, Debug, Default)]
pub struct ClockTracker {
    min_offset_us: Option<i64>,
    smoothed_excess_us: f64,
    pub ping_count: u64,
}

impl ClockTracker {
    /// Record a ping: `client_t1_us` from the payload, `host_recv_us`
    /// host monotonic microseconds. Returns the RTT estimate in ms.
    pub fn record_ping(&mut self, client_t1_us: u64, host_recv_us: u64) -> Option<f32> {
        self.ping_count += 1;
        let offset = (host_recv_us as i64).saturating_sub(client_t1_us as i64);
        let min = match self.min_offset_us {
            Some(m) if m <= offset => m,
            _ => {
                self.min_offset_us = Some(offset);
                offset
            }
        };
        let excess = offset.saturating_sub(min).max(0) as f64;
        if self.ping_count == 1 {
            self.smoothed_excess_us = excess;
        } else {
            // EMA, alpha 0.25: responsive but not jittery.
            self.smoothed_excess_us += 0.25 * (excess - self.smoothed_excess_us);
        }
        self.rtt_estimate_ms()
    }

    pub fn rtt_estimate_ms(&self) -> Option<f32> {
        if self.ping_count == 0 {
            None
        } else {
            Some((2.0 * self.smoothed_excess_us / 1000.0) as f32)
        }
    }
}

/// Xbox 360 XUSB report, layout-compatible with ViGEmClient's
/// XUSB_REPORT (wButtons, bLeftTrigger, bRightTrigger, sThumbLX/LY/RX/RY).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
#[repr(C)]
pub struct XusbReport {
    pub buttons: u16,
    pub left_trigger: u8,
    pub right_trigger: u8,
    pub thumb_lx: i16,
    pub thumb_ly: i16,
    pub thumb_rx: i16,
    pub thumb_ry: i16,
}

pub mod xusb_button {
    pub const DPAD_UP: u16 = 0x0001;
    pub const DPAD_DOWN: u16 = 0x0002;
    pub const DPAD_LEFT: u16 = 0x0004;
    pub const DPAD_RIGHT: u16 = 0x0008;
    pub const START: u16 = 0x0010;
    pub const BACK: u16 = 0x0020;
    pub const LEFT_THUMB: u16 = 0x0040;
    pub const RIGHT_THUMB: u16 = 0x0080;
    pub const LEFT_SHOULDER: u16 = 0x0100;
    pub const RIGHT_SHOULDER: u16 = 0x0200;
    pub const GUIDE: u16 = 0x0400;
    pub const A: u16 = 0x1000;
    pub const B: u16 = 0x2000;
    pub const X: u16 = 0x4000;
    pub const Y: u16 = 0x8000;
}

/// Map the wire GamepadState onto an XUSB report.
///
/// Wire button bits (keymap::BUTTON_LABELS): 0 A, 1 B, 2 X, 3 Y, 4 L,
/// 5 R, 6 ZL, 7 ZR, 8 START, 9 SELECT, 10 HOME, 11..14 D-pad, 15 L3,
/// 16 R3. Bits 17..28 (SAVE/LOAD/SHOT/MENU, stick-direction pseudo
/// buttons) have no XUSB equivalent and are dropped — they still work
/// through the keyboard path when ViGEm is off.
/// ZL/ZR are digital on the wire buttons but analog triggers exist too:
/// trigger = max(analog value, 255 when the digital bit is held).
/// Wire stick Y is negative-up; XInput thumb Y is positive-up, so Y is
/// negated (saturating, -32768 -> 32767).
pub fn map_gamepad_to_xusb(gp: GamepadState) -> XusbReport {
    use xusb_button as xb;
    let bit = |b: u32| gp.buttons & (1u32 << b) != 0;
    let mut buttons: u16 = 0;
    if bit(0) { buttons |= xb::A; }
    if bit(1) { buttons |= xb::B; }
    if bit(2) { buttons |= xb::X; }
    if bit(3) { buttons |= xb::Y; }
    if bit(4) { buttons |= xb::LEFT_SHOULDER; }
    if bit(5) { buttons |= xb::RIGHT_SHOULDER; }
    if bit(8) { buttons |= xb::START; }
    if bit(9) { buttons |= xb::BACK; }
    if bit(10) { buttons |= xb::GUIDE; }
    if bit(11) { buttons |= xb::DPAD_UP; }
    if bit(12) { buttons |= xb::DPAD_DOWN; }
    if bit(13) { buttons |= xb::DPAD_LEFT; }
    if bit(14) { buttons |= xb::DPAD_RIGHT; }
    if bit(15) { buttons |= xb::LEFT_THUMB; }
    if bit(16) { buttons |= xb::RIGHT_THUMB; }
    XusbReport {
        buttons,
        left_trigger: gp.left_trigger.max(if bit(6) { 255 } else { 0 }),
        right_trigger: gp.right_trigger.max(if bit(7) { 255 } else { 0 }),
        thumb_lx: gp.left_stick_x,
        thumb_ly: gp.left_stick_y.saturating_neg(),
        thumb_rx: gp.right_stick_x,
        thumb_ry: gp.right_stick_y.saturating_neg(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn slots_allocate_lowest_first_and_cap_at_four() {
        assert_eq!(lowest_free_slot(&[]), Some(1));
        assert_eq!(lowest_free_slot(&[1]), Some(2));
        assert_eq!(lowest_free_slot(&[1, 3]), Some(2)); // gap refilled
        assert_eq!(lowest_free_slot(&[2, 3, 4]), Some(1));
        assert_eq!(lowest_free_slot(&[1, 2, 3, 4]), None); // 5th rejected
        assert_eq!(lowest_free_slot(&[1, 1, 9, 0]), Some(2)); // junk ignored
    }

    #[test]
    fn reconnect_keeps_slot_even_when_full() {
        // Existing session re-authenticating: same slot, nobody evicted,
        // even though the host is full for *new* devices.
        assert_eq!(slot_for_connect(Some(3), &[1, 2, 3, 4]), Some(3));
        assert_eq!(slot_for_connect(None, &[1, 2, 3, 4]), None);
        assert_eq!(slot_for_connect(None, &[1, 3, 4]), Some(2));
        // Corrupt existing slot falls back to allocation.
        assert_eq!(slot_for_connect(Some(9), &[1]), Some(2));
    }

    #[test]
    fn clock_tracker_estimates_rtt_from_excess_delay() {
        let mut t = ClockTracker::default();
        assert_eq!(t.rtt_estimate_ms(), None);
        // Phone clock 5s behind host; base one-way 1ms.
        // t1=1_000_000, host recv = t1 + 5_000_000 + 1_000.
        let first = t.record_ping(1_000_000, 6_001_000).unwrap();
        assert!(first.abs() < 0.01, "first ping is the baseline: {first}");
        // Next ping queued an extra 4ms one-way -> excess 4ms -> est 8ms,
        // EMA alpha .25 from 0 -> 2ms reported after one sample.
        let second = t.record_ping(2_000_000, 7_005_000).unwrap();
        assert!((second - 2.0).abs() < 0.01, "{second}");
        // Sustained 4ms excess converges toward 8ms RTT estimate.
        let mut est = second;
        for i in 0..40 {
            let t1 = 3_000_000 + i * 1_000_000;
            est = t.record_ping(t1, t1 + 5_005_000).unwrap();
        }
        assert!((est - 8.0).abs() < 0.1, "{est}");
        assert_eq!(t.ping_count, 42);
    }

    #[test]
    fn xusb_mapping_buttons_triggers_and_stick_y_inversion() {
        let gp = GamepadState {
            buttons: (1 << 0) | (1 << 3) | (1 << 4) | (1 << 6) | (1 << 8)
                | (1 << 9) | (1 << 11) | (1 << 14) | (1 << 15) | (1 << 17),
            left_stick_x: -20_000,
            left_stick_y: -32_768, // full up on the wire
            right_stick_x: 12_345,
            right_stick_y: 6_000, // down on the wire
            left_trigger: 40,     // analog below digital ZL -> 255 wins
            right_trigger: 200,   // analog only, ZR bit clear
            special_flags: 0,
        };
        let r = map_gamepad_to_xusb(gp);
        assert_eq!(
            r.buttons,
            xusb_button::A | xusb_button::Y | xusb_button::LEFT_SHOULDER
                | xusb_button::START | xusb_button::BACK | xusb_button::DPAD_UP
                | xusb_button::DPAD_RIGHT | xusb_button::LEFT_THUMB
        );
        assert_eq!(r.left_trigger, 255);
        assert_eq!(r.right_trigger, 200);
        assert_eq!(r.thumb_lx, -20_000);
        assert_eq!(r.thumb_ly, 32_767); // negated, saturated
        assert_eq!(r.thumb_rx, 12_345);
        assert_eq!(r.thumb_ry, -6_000);
        assert_eq!(std::mem::size_of::<XusbReport>(), 12);
    }

    #[test]
    fn xusb_neutral_state_is_all_zero() {
        assert_eq!(map_gamepad_to_xusb(GamepadState::default()), XusbReport::default());
    }

    #[test]
    fn free_tier_caps_at_p1_and_pro_unlocks_p1_to_p4() {
        assert_eq!(max_players_for(false), 1);
        assert_eq!(max_players_for(true), 4);
        assert_eq!(lowest_free_slot_with_cap(&[], 1), Some(1));
        assert_eq!(lowest_free_slot_with_cap(&[1], 1), None);
        assert_eq!(slot_for_connect_with_cap(None, &[1], 1), None);
        assert_eq!(slot_for_connect_with_cap(Some(1), &[1], 1), Some(1));
        assert_eq!(slot_for_connect_with_cap(None, &[1], 4), Some(2));
        assert_eq!(slot_for_connect_with_cap(None, &[1, 2, 3], 4), Some(4));
        assert_eq!(slot_for_connect_with_cap(None, &[1, 2, 3, 4], 4), None);
    }
}
