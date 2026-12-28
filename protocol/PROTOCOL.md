# GamePad Protocol v2

Input-only low-latency controller protocol over LAN (TCP handshake + ChaCha20-Poly1305 encrypted UDP), plus wired USB transports (§6). Protocol v1 (`0x01`) is rejected everywhere.

## 1. Packet Header (24 bytes, big-endian)

| Offset | Size | Field | Notes |
|---|---|---|---|
| 0 | 2 | `magic` | `0x504B` (`"PK"`) |
| 2 | 1 | `version` | `0x02` (reject anything else) |
| 3 | 1 | `channel` | `0x01` Control, `0x02` Input |
| 4 | 1 | `msg_type` | Message identifier |
| 5 | 1 | `flags` | `0x01` = Encrypted (mandatory on UDP) |
| 6 | 8 | `sequence` | Monotonic per-direction `u64` (`>= 1`) |
| 14 | 8 | `timestamp_us` | Monotonic microseconds |
| 22 | 2 | `payload_len` | Payload length in bytes (before 16-byte AEAD tag on UDP) |

The entire 24-byte header is passed as AEAD Additional Authenticated Data (AAD).

## 2. Pairing URI & Secrets

- Pairing QR carries a fresh random 128-bit secret (`secret=<32hex>`), **never** the 6-digit PIN:
  `gamepad://pair?v=2&name=<name>&host=<ip>&port=<port>&secret=<32hex>`
- Manual 6-digit PIN is used only for manual PIN entry.
- Pairing secrets expire after 300s, rotate on success and after 5 failures, and are accepted **only while pairing mode is open** (`pairing_open = true`).
- Global pairing rate limit counts every challenge (`MSG_PAIR_CHALLENGE`) sent, enforcing a 30s lockout after 5 attempts across all peers.

## 3. TCP Initial Pairing (`SPAKE2-P256-SHA256-HKDF-HMAC`, RFC 9382)

Frames are length-prefixed (`u32` BE frame length <= 65536), carrying a v2 header + payload. TCP read/write timeout = 5s; concurrent sockets capped at 4.

- Identities: `A = "gamepad-client-v2"`, `B = "gamepad-host-v2"`, `AAD = "gamepad-v2"`.
- Shared password scalar:
  `w = wide_reduce_mod_n(HKDF-SHA256(ikm=secret_bytes, salt="gamepad-v2-spake2-w", info=[auth_mode], len=64))`
  where `auth_mode = 0x00` (UTF-8 6-digit PIN) or `0x01` (raw 16-byte QR secret).
- Steps:
  1. `Client -> Host` **`MSG_PAIR_REQUEST` (`0x02`)**: `auth_mode(1) || client_nonce(16) || pA(65 uncompressed SEC1) || name_len(2) || name(<=48)`.
  2. `Host -> Client` **`MSG_PAIR_CHALLENGE` (`0x03`)**: `host_nonce(16) || pB(65 uncompressed SEC1)`. Host derives `(Ke, cA_expected, cB)` internally without revealing any proof before verifying the client.
  3. `Client -> Host` **`MSG_PAIR_VERIFY` (`0x04`)**: `device_id(16) || cA(32)`.
  4. `Host -> Client` **`MSG_PAIR_RESULT` (`0x05`)**:
     - On constant-time `cA` mismatch (or locked/closed): `[0x01]`.
     - On match: `[0x00] || host_id(16) || cB(32)`.

Both sides verify peer confirmation MAC (`cA` / `cB`) in constant time before deriving session keys:
- `root_psk = HKDF-SHA256(ikm=Ke, salt="gamepad-v2-root", info=client_nonce || host_nonce || device_id, len=32)`
- Stored trusted device identity is `device_id` (`16` bytes), never IP address.

## 4. TCP Reconnect Handshake (`MSG_SESSION_HELLO`)

Every reconnect requires a fresh TCP handshake (no key/injection enabled at boot without handshake):
1. `Client -> Host` **`MSG_SESSION_HELLO` (`0x08`)**: `device_id(16) || client_nonce(16) || name_len(2) || name(<=48)`.
2. Host looks up `root_psk` by `device_id`; if unknown/revoked, replies `MSG_PAIR_RESULT [0x02]` and closes.
3. `Host -> Client` **`MSG_SESSION_CHALLENGE` (`0x09`)**: `host_nonce(16) || HMAC(root_psk, "gamepad-v2-reauth-host" || device_id || client_nonce || host_nonce)(32)`.
4. `Client -> Host` **`MSG_SESSION_FINISH` (`0x0A`)**: `HMAC(root_psk, "gamepad-v2-reauth-client" || device_id || client_nonce || host_nonce)(32)`.
5. `Host -> Client` **`MSG_PAIR_RESULT` (`0x05`)**: `[0x00] || host_id(16) || HMAC(root_psk, "gamepad-v2-reauth-ack" || client_nonce || host_nonce)(32)`.

## 5. Directional Session Keys, Nonces & Replay Window

From `root_psk` and `(client_nonce, host_nonce)` on **every** pairing or reconnect:
- `k_c2h = HKDF-SHA256(ikm=root_psk, salt=client_nonce || host_nonce, info="gamepad-v2-c2h", len=32)`
- `k_h2c = HKDF-SHA256(ikm=root_psk, salt=client_nonce || host_nonce, info="gamepad-v2-h2c", len=32)`

UDP rules:
- All UDP packets MUST carry `flags = FLAG_ENCRYPTED (0x01)` and a valid 16-byte ChaCha20-Poly1305 tag. Unencrypted UDP packets are dropped.
- Nonce (12 bytes): `direction(1) || 0x000000(3) || sequence(8 BE)`, encrypted with `k_c2h` (`direction = 0x01`) or `k_h2c` (`direction = 0x02`).
- Each direction maintains **one** strict monotonic `sequence` counter starting at `1` across **all** message types (`INPUT_GAMEPAD_STATE`, `INPUT_MOUSE_EVENT`, `INPUT_TOUCH_EVENT`, `MSG_CLOCK_SYNC_PING`, `MSG_CLOCK_SYNC_PONG`, `MSG_CLIPBOARD_SYNC`, `MSG_VERSION_INFO`, `MSG_ENTITLEMENT`, `MSG_DISCONNECT`).
- Receivers validate sender IP matches the paired endpoint, authenticate AEAD first, then enforce a 128-packet sliding replay window (`sequence >= 1`). The replay window resets only when new `(k_c2h, k_h2c)` keys are established.
- Clipboard sync is opt-in and capped at 4096 bytes.

## 6. Wired USB Transports

Two wired paths carry the same v2 session; neither changes the header, keys, nonces, sequence, or replay rules above.

- **USB tethering**: the cable is just a network link. The host is reached at its tether-subnet address and the session is the normal one — TCP handshake (§3/§4) + encrypted UDP data plane (§5), no framing change.
- **ADB loopback** (`adb reverse`): the phone connects to `127.0.0.1:<port>` and the session data plane runs over TCP instead of UDP, because loopback UDP through the tunnel is not reliable. After the TCP handshake (§3/§4), the client opens a second TCP connection to the same port for the session. Every session packet — input, clock-sync ping/pong, clipboard, disconnect — is sent as one frame: `u32` BE frame length (`24..65536`, same bound as handshake frames) followed by exactly that many bytes, i.e. the identical v2 header + AEAD-sealed payload (16-byte tag included) that would have been one UDP datagram. There is no 2-byte length variant on any path. A length prefix outside `24..65536` is unrecoverable desync: the receiver rejects it and closes the connection rather than attempting to resync.
- **Pairing on loopback**: a peer connecting from loopback (`127.0.0.1`, `::1`, `::ffff:127.0.0.1`) bypasses the pairing-window (`pairing_open`) and 300s secret-TTL checks — physical cable + ADB access is the gate. The PIN/QR secret and the full SPAKE2 exchange (§3) are still required; loopback is never unauthenticated. The sender-IP check (§5) likewise accepts loopback for the paired endpoint.
- **Liveness**: USB sessions (tether and ADB) send `MSG_CLOCK_SYNC_PING` every 2s as usual; if no `MSG_CLOCK_SYNC_PONG` arrives for >7s (3 missed pongs), the client declares the link dead, tears the session down, and reports the USB connection closed. Wi-Fi sessions do not apply this cutoff.

## 7. Entitlement (`MSG_ENTITLEMENT`, `0x10`)

- Client -> Host on the Control channel, sent on the existing encrypted session channel (§5) exactly like `MSG_VERSION_INFO` (`0x0F`): same header, AEAD sealing, sequence counter, and replay rules. It is also carried unchanged inside ADB-loopback frames (§6).
- Payload: `leaseBody` as UTF-8, then a single `\n` (`0x0A`), then `leaseSigHex` (the lease signature as hex text). The whole payload is capped at **512 bytes**; clients must not send a larger payload, and hosts must drop oversized or malformed payloads (missing separator, empty body or signature).
- The client presents its current server-issued signed lease at session start, again when its license state changes, and again after a heartbeat refresh. Repeat presentations are normal; the most recent valid lease replaces any earlier one for the session.
- The host verifies the lease itself — signature, status, and expiry — before treating the client as entitled. An absent, expired, or invalid lease means not entitled; there is no fallback.
- The `|pro` / `|free` suffix in the `MSG_VERSION_INFO` payload is **not** proof of entitlement. Hosts must ignore that tag when deciding entitlement and rely only on a verified `MSG_ENTITLEMENT` lease. Clients keep sending `MSG_VERSION_INFO` unchanged for compatibility with older hosts.
