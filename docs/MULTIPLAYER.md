# Multiplayer (Phase 4): up to 4 phones, one PC

Several phones connect to one host at the same time. Each phone gets a
**player slot (1–4)** — the lowest free slot on connect — and its own
session: its own encryption keys, replay window, keymap profile,
transport and clock-sync tracking. One phone connecting, disconnecting
or misbehaving never disturbs the others. With a single phone,
behaviour is identical to before Phase 4.

## How it works

- **Pairing screen**: the host window has a *Players (n/4)* card listing
  every connected phone with name, player slot, IP, transport
  (Wi-Fi/UDP or USB/TCP), an RTT estimate (Rust host), its keymap, and
  a **Kick** button. **Add player** opens pairing (new PIN/QR) for the
  next phone. Pairing closes after each successful pair, as before —
  reopen it per additional player. Already-trusted phones reconnect
  automatically (SESSION_HELLO re-auth) without pairing.
- **Slots**: lowest free slot wins. A phone that re-authenticates while
  it still holds a slot keeps that slot. Disconnect/kick/revoke frees
  only that phone's slot; the next phone refills the gap. A phone that
  goes silent keeps its slot (keys auto-release after 2 s) so a brief
  Wi-Fi drop doesn't lose the slot — kick it from the card to free it.
- **Host full**: a 5th phone is rejected with pair-result status `5`
  (host full) and a log line on the host. Older phone builds show a
  generic pairing failure for this status.
- **Identity**: encrypted packets are identified by trial decryption
  against the session map (at most 4 attempts, peer-IP match first).
  Possession of the session key is the identity, so a phone whose IP
  changes (Wi-Fi ↔ USB tethering) keeps its slot. The protocol stays
  stateless per message.
- **Transports mix freely**: player 1 on Wi-Fi, player 2 on USB
  tethering, player 3 on the ADB tunnel, etc. One shared mouse —
  last writer wins; any player may drive it. Clipboard sync is shared.
- **RTT estimate (Rust host)**: the phone measures true RTT itself
  from clock-sync pongs; the host never sees the return leg, so the
  card shows an estimate (`≈x ms`) from one-way delay variation above
  the best-observed path. On a LAN this tracks real RTT closely, but
  it is an estimate, not a measurement.

## Input routing per player

### Windows: virtual Xbox controllers (ViGEm) — optional, default OFF

With the **Virtual Xbox controllers (ViGEm)** toggle on and ViGEmBus
installed, each player appears to games/emulators as its own virtual
Xbox 360 controller (buttons, both sticks, analog triggers; ZL/ZR
digital bits drive the triggers fully). SAVE/LOAD/SHOT/MENU bits have
no Xbox equivalent and are dropped on this path.

Requirements and behaviour:

1. Install **ViGEmBus** (the Nefarius ViGEmBus driver) on the PC.
   The installer provides `ViGEmClient.dll`; the host loads it at
   runtime — there is no link-time dependency.
2. Turn the toggle on in the Players card. The status line under it
   says truthfully whether ViGEmBus connected.
3. If ViGEmBus/DLL is missing or a pad fails, that player
   automatically falls back to keyboard injection — input never stops.
4. The toggle is off by default until it has been verified on a real
   Windows machine with ViGEmBus installed (see checklist below).
   Rumble/feedback from the game to the phone is not wired up yet.

### Keyboard fallback (both OSes) and per-player keymaps

Without a virtual pad, each player injects through **their own keymap
profile** (click the keymap name in the Players card to change it;
player 1 follows the host's main keymap + custom remaps, other players
use profile defaults). Pick different profiles per player so keys
don't collide — e.g. player 1 on the emulator profile, player 2 on
another profile whose keys the emulator maps to player 2. The host
presses the union of all players' keys, so two phones holding the
same key never release each other's key, and disconnecting one player
releases only their keys.

### macOS limitation (honest)

There is **no user-space virtual gamepad API on macOS** — creating a
virtual controller needs a signed DriverKit system extension, which
this project does not ship. macOS multiplayer therefore works through
per-player keymaps to CGEvent keyboard injection, exactly as above.
Games that only accept real gamepads (no keyboard mapping) will only
see player 1-style keyboard input on macOS. The Players card states
this in the UI.

## Testing checklist (needs real hardware)

Windows host:

- [ ] Install ViGEmBus, restart if the installer asks.
- [ ] Host → Players card → ViGEm toggle **On** → status says
      "ViGEmBus connected". If it says unavailable, note the exact
      message (DLL missing vs connect error code).
- [ ] Pair phone 1, open `joy.cpl` (Set up USB game controllers):
      one Xbox 360 controller appears; buttons/sticks/triggers move.
- [ ] Add player → pair phone 2 → second Xbox pad appears; each phone
      moves only its own pad. Repeat to 4 if phones are available.
- [ ] 5th phone (or re-pair attempt while full): rejected, host log
      says "host full".
- [ ] Kick player 2 from the card: its pad disappears, others keep
      working; reconnecting phone refills slot 2.
- [ ] Toggle ViGEm off mid-game: input continues via keyboard.
- [ ] Uninstall/disable ViGEmBus (optional): toggle on → status shows
      unavailable, keyboard fallback works, no crash.
- [ ] Mixed transports: one phone Wi-Fi, one USB tethering/ADB —
      both play; unplug USB phone, Wi-Fi player unaffected.

macOS host (Swift app and/or Rust host):

- [ ] Pair 2 phones; Players card shows P1/P2 with transports.
- [ ] Set different keymaps per player; both control the emulator's
      P1/P2 keyboard mappings; shared-key hold/release doesn't stick.
- [ ] Kick P1: P2 keeps playing, no stuck keys.
- [ ] 5th connection rejected with host-full log line.

Both:

- [ ] Single phone regression: pair, play, disconnect, reconnect —
      same as pre-Phase-4.
- [ ] Phone Wi-Fi drop for ~10 s mid-hold: keys release, slot kept,
      input resumes on reconnect.
