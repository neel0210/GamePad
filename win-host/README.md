# PokePad Remote — Windows Host

Lightweight Windows companion for PokePad Remote implementing Protocol v1:
- **TCP/UDP `:47890`**: X25519 + 6-digit PIN pairing, ChaCha20-Poly1305 AEAD, Clock-Sync RTT.
- **Windows Input Injection (`user32.SendInput`)**: Translates `GAMEPAD_STATE`, `MOUSE_EVENT`, and `KEY_EVENT` into Windows keyboard/mouse events (Ryujinx / Citra / Azahar defaults).
- **Optional H.264 Video Stream**: Uses `ffmpeg` (`gdigrab` + `libx264 -tune zerolatency`) if `ffmpeg` is installed in PATH.

## Run
```pwsh
cd win-host
pip install -r requirements.txt
python pokepad_win_host.py --pin 123456 --video
```
