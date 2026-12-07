# Bluetooth Mode & macOS Limitations

## Architecture Choice: Custom BLE GATT + RFCOMM vs. BLE HID Peripheral
- **Why not macOS BLE HID Peripheral (`0x1812`)?**
  macOS `CBPeripheralManager` restricts publishing reserved Bluetooth SIG HID-over-GATT (`0x1812`) services from user-space apps, and in PokePad Remote the **Android phone** is the controller sending inputs **to** the Mac (not vice-versa).
- **Working Implementation:**
  1. **BLE GATT (`CBPeripheralManager` on Mac, `BluetoothGatt` Central on Android):**
     - Service UUID: `706F6B65-7061-6401-0000-000000000001`
     - `INPUT` Characteristic (`...0002`): `Write Without Response` for sub-40–60 ms encrypted `GAMEPAD_STATE` packets.
     - `CONTROL` Characteristic (`...0003`): `Write + Notify` for pairing, clock-sync RTT, and profile switches.
     - `PREVIEW` Characteristic (`...0004`): Optional low-fps JPEG preview stream.
  2. **Bluetooth Classic RFCOMM Fallback:** Used when BLE GATT connection intervals are constrained on older Android devices.
  3. **Input-Only Mode:** Full 60 fps H.264 video + 48 kHz Opus audio require WiFi. Bluetooth mode displays an **Input-Only** banner and offers a one-tap **Switch to WiFi** button whenever the Mac is also reachable on the local LAN.
