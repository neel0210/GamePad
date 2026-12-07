import argparse
import ctypes
from ctypes import wintypes
import hashlib
import hmac
import os
import random
import socket
import struct
import threading
import time
import urllib.parse
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

MAGIC = 0x504B
VERSION = 1
HEADER_FMT = ">HBBBBQQH"
HEADER_SIZE = 24

# --- Windows SendInput ctypes ---
INPUT_MOUSE = 0
INPUT_KEYBOARD = 1
KEYEVENTF_KEYUP = 0x0002
MOUSEEVENTF_MOVE = 0x0001
MOUSEEVENTF_LEFTDOWN = 0x0002
MOUSEEVENTF_LEFTUP = 0x0004
MOUSEEVENTF_RIGHTDOWN = 0x0008
MOUSEEVENTF_RIGHTUP = 0x0010

class MOUSEINPUT(ctypes.Structure):
    _fields_ = [
        ("dx", wintypes.LONG),
        ("dy", wintypes.LONG),
        ("mouseData", wintypes.DWORD),
        ("dwFlags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("dwExtraInfo", ctypes.POINTER(ctypes.c_ulong)),
    ]

class KEYBDINPUT(ctypes.Structure):
    _fields_ = [
        ("wVk", wintypes.WORD),
        ("wScan", wintypes.WORD),
        ("dwFlags", wintypes.DWORD),
        ("time", wintypes.DWORD),
        ("dwExtraInfo", ctypes.POINTER(ctypes.c_ulong)),
    ]

class INPUT_UNION(ctypes.Union):
    _fields_ = [("mi", MOUSEINPUT), ("ki", KEYBDINPUT)]

class INPUT(ctypes.Structure):
    _fields_ = [("type", wintypes.DWORD), ("union", INPUT_UNION)]

user32 = ctypes.windll.user32

# Default Ryujinx / Citra / Azahar Windows Virtual Key (VK) bindings
BUTTON_TO_VK = {
    0: 0x58,   # A -> X
    1: 0x5A,   # B -> Z
    2: 0x53,   # X -> S
    3: 0x41,   # Y -> A
    4: 0x51,   # L -> Q
    5: 0x57,   # R -> W
    6: 0x31,   # ZL -> 1
    7: 0x32,   # ZR -> 2
    8: 0x0D,   # Start -> Enter
    9: 0x10,   # Select -> Shift
    11: 0x26,  # DPad Up -> Up Arrow
    12: 0x28,  # DPad Down -> Down Arrow
    13: 0x25,  # DPad Left -> Left Arrow
    14: 0x27,  # DPad Right -> Right Arrow
    17: 0x70,  # Save State -> F1
    18: 0x71,  # Load State -> F2
    19: 0x7B,  # Screenshot -> F12
}

def get_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"

def send_vk(vk: int, is_down: bool):
    flags = 0 if is_down else KEYEVENTF_KEYUP
    scan = user32.MapVirtualKeyW(vk, 0)
    inp = INPUT(type=INPUT_KEYBOARD, union=INPUT_UNION(ki=KEYBDINPUT(wVk=vk, wScan=scan, dwFlags=flags, time=0, dwExtraInfo=None)))
    user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))

def send_mouse_move(dx: int, dy: int):
    inp = INPUT(type=INPUT_MOUSE, union=INPUT_UNION(mi=MOUSEINPUT(dx=dx, dy=dy, mouseData=0, dwFlags=MOUSEEVENTF_MOVE, time=0, dwExtraInfo=None)))
    user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))

def send_mouse_btn(btn: int, is_down: bool):
    flag = (MOUSEEVENTF_RIGHTDOWN if is_down else MOUSEEVENTF_RIGHTUP) if btn == 2 else (MOUSEEVENTF_LEFTDOWN if is_down else MOUSEEVENTF_LEFTUP)
    inp = INPUT(type=INPUT_MOUSE, union=INPUT_UNION(mi=MOUSEINPUT(dx=0, dy=0, mouseData=0, dwFlags=flag, time=0, dwExtraInfo=None)))
    user32.SendInput(1, ctypes.byref(inp), ctypes.sizeof(INPUT))

class WindowsHostState:
    def __init__(self, pin: str, port: int, dry_run: bool, on_status=None):
        self.pin = pin
        self.port = port
        self.dry_run = dry_run
        self.on_status = on_status
        self.lan_ip = get_lan_ip()
        self.host_name = socket.gethostname()
        self.session_key: bytes | None = None
        self.prev_buttons = 0
        self.udp_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.udp_sock.bind(("0.0.0.0", port))

    def qr_uri(self) -> str:
        encoded = urllib.parse.quote(self.host_name)
        return f"pokepad://pair?name={encoded}&host={self.lan_ip}&port={self.port}&pin={self.pin}"

    def notify(self, text: str):
        if self.on_status:
            self.on_status(text)

def build_nonce(channel_id: int, direction: int, seq: int) -> bytes:
    return struct.pack(">BBHQ", channel_id, direction, 0, seq)

def recv_exact(conn: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise EOFError("socket closed")
        buf.extend(chunk)
    return bytes(buf)

def tcp_pairing_loop(state: WindowsHostState):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("0.0.0.0", state.port))
    srv.listen(5)
    while True:
        conn, addr = srv.accept()
        try:
            frame_len = struct.unpack(">I", recv_exact(conn, 4))[0]
            frame = recv_exact(conn, frame_len)
            magic, _, _, msg_type, _, _, _, _ = struct.unpack(HEADER_FMT, frame[:HEADER_SIZE])
            client_pub = frame[HEADER_SIZE:]
            if magic != MAGIC or msg_type != 0x02 or len(client_pub) != 32:
                continue

            host_priv = X25519PrivateKey.generate()
            host_pub = host_priv.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)
            salt = os.urandom(16)
            shared = host_priv.exchange(X25519PublicKey.from_public_bytes(client_pub))
            derived = HKDF(
                algorithm=SHA256(),
                length=32,
                salt=salt,
                info=f"pokepad-v1-session:{state.pin}".encode("utf-8"),
            ).derive(shared)

            host_proof = hmac.new(derived, b"host" + client_pub + host_pub, hashlib.sha256).digest()
            ch_payload = host_pub + salt + host_proof
            ch_hdr = struct.pack(HEADER_FMT, MAGIC, VERSION, 0x01, 0x03, 0, 1, int(time.monotonic() * 1e6), len(ch_payload))
            ch_frame = ch_hdr + ch_payload
            conn.sendall(struct.pack(">I", len(ch_frame)) + ch_frame)

            v_len = struct.unpack(">I", recv_exact(conn, 4))[0]
            v_frame = recv_exact(conn, v_len)
            client_proof = v_frame[HEADER_SIZE:]
            expected = hmac.new(derived, b"client" + client_pub + host_pub, hashlib.sha256).digest()
            ok = hmac.compare_digest(client_proof, expected)
            if ok:
                state.session_key = derived
                state.notify(f"Connected: {addr[0]}")
            res_payload = bytes([0 if ok else 1])
            res_hdr = struct.pack(HEADER_FMT, MAGIC, VERSION, 0x01, 0x05, 0, 2, int(time.monotonic() * 1e6), len(res_payload))
            res_frame = res_hdr + res_payload
            conn.sendall(struct.pack(">I", len(res_frame)) + res_frame)
        except Exception:
            pass
        finally:
            conn.close()

def apply_gamepad(state: WindowsHostState, buttons: int):
    changed = state.prev_buttons ^ buttons
    if not changed:
        return
    state.prev_buttons = buttons
    for bit, vk in BUTTON_TO_VK.items():
        mask = 1 << bit
        if changed & mask:
            is_down = bool(buttons & mask)
            if not state.dry_run:
                send_vk(vk, is_down)
    state.notify(f"Active input: 0x{buttons:08X}")

def udp_loop(state: WindowsHostState):
    pong_seq = 0
    while True:
        data, addr = state.udp_sock.recvfrom(2048)
        if len(data) < HEADER_SIZE:
            continue
        hdr_bytes = data[:HEADER_SIZE]
        magic, _, ch, msg_type, flags, seq, _, _ = struct.unpack(HEADER_FMT, hdr_bytes)
        if magic != MAGIC:
            continue
        payload = data[HEADER_SIZE:]
        if flags & 0x01:
            if not state.session_key:
                continue
            try:
                payload = ChaCha20Poly1305(state.session_key).decrypt(build_nonce(ch, 0x01, seq), payload, hdr_bytes)
            except Exception:
                continue
        elif state.session_key is not None:
            continue

        if ch == 0x02:
            if msg_type == 0x01 and len(payload) >= 16:
                buttons = struct.unpack(">I", payload[:4])[0]
                apply_gamepad(state, buttons)
            elif msg_type == 0x03 and len(payload) >= 10 and not state.dry_run:
                action, btn, dx, dy, _, _ = struct.unpack(">BBhhhh", payload[:10])
                if action == 0:
                    send_mouse_move(dx, dy)
                elif action in (1, 2):
                    send_mouse_btn(btn, action == 1)
        elif ch == 0x01 and msg_type == 0x06 and len(payload) >= 8:
            t1 = struct.unpack(">Q", payload[:8])[0]
            t2 = int(time.monotonic() * 1e6)
            t3 = int(time.monotonic() * 1e6)
            pong_seq += 1
            pong_pt = struct.pack(">QQQ", t1, t2, t3)
            p_flags = 0x01 if state.session_key else 0x00
            p_hdr = struct.pack(HEADER_FMT, MAGIC, VERSION, 0x01, 0x07, p_flags, pong_seq, t3, len(pong_pt))
            if state.session_key:
                body = ChaCha20Poly1305(state.session_key).encrypt(build_nonce(0x01, 0x02, pong_seq), pong_pt, p_hdr)
            else:
                body = pong_pt
            state.udp_sock.sendto(p_hdr + body, addr)

def launch_gui(state: WindowsHostState):
    import tkinter as tk
    import qrcode
    from PIL import ImageTk

    root = tk.Tk()
    root.title("PokePad Host (Windows)")
    root.geometry("360x480")
    root.configure(bg="#101216")
    root.resizable(False, False)

    tk.Label(root, text="PokePad Remote Host", fg="#E6E8EC", bg="#101216", font=("Segoe UI", 15, "bold")).pack(pady=(16, 4))
    tk.Label(root, text=f"WiFi: {state.lan_ip}:{state.port}", fg="#B4BCC8", bg="#101216", font=("Segoe UI", 10)).pack()

    status_var = tk.StringVar(value="Waiting for QR scan on same WiFi...")
    tk.Label(root, textvariable=status_var, fg="#FFCA28", bg="#101216", font=("Segoe UI", 10)).pack(pady=(6, 10))
    state.on_status = lambda msg: root.after(0, lambda: status_var.set(msg))

    qr_label = tk.Label(root, bg="#101216")
    qr_label.pack(pady=6)

    pin_var = tk.StringVar(value=f"PIN: {state.pin}")
    tk.Label(root, textvariable=pin_var, fg="#EF5350", bg="#101216", font=("Consolas", 18, "bold")).pack(pady=(8, 12))

    def render_qr():
        img = qrcode.make(state.qr_uri()).resize((220, 220))
        tk_img = ImageTk.PhotoImage(img)
        qr_label.configure(image=tk_img)
        qr_label.image = tk_img

    def regen_pin():
        state.pin = f"{random.randint(0, 999999):06d}"
        pin_var.set(f"PIN: {state.pin}")
        render_qr()

    tk.Button(
        root, text="New PIN & QR", command=regen_pin,
        bg="#EF5350", fg="#1A0606", font=("Segoe UI", 10, "bold"),
        relief="flat", padx=16, pady=6
    ).pack()

    render_qr()
    root.mainloop()

def main():
    parser = argparse.ArgumentParser(description="PokePad Remote Windows Host")
    parser.add_argument("--pin", default=f"{random.randint(0, 999999):06d}")
    parser.add_argument("--port", type=int, default=47890)
    parser.add_argument("--headless", action="store_true", help="Run without GUI window")
    parser.add_argument("--dry-run", action="store_true", help="Log inputs without SendInput")
    args = parser.parse_args()

    state = WindowsHostState(args.pin, args.port, args.dry_run)
    threading.Thread(target=tcp_pairing_loop, args=(state,), daemon=True).start()
    threading.Thread(target=udp_loop, args=(state,), daemon=True).start()

    if args.headless:
        print(f"[WIN-HOST] {state.lan_ip}:{state.port} PIN={state.pin}", flush=True)
        while True:
            time.sleep(1)
    else:
        launch_gui(state)

if __name__ == "__main__":
    main()
