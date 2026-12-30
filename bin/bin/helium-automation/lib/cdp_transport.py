"""Minimal Chrome DevTools Protocol transport for Helium Browser."""

import base64
import json
import os
import signal
import socket
import struct
import subprocess
import time
import urllib.parse
import urllib.request

HELIUM_BIN = "/opt/helium-browser-bin/helium"
PROFILE_DIR = "/home/mobe/.config/helium-automation"
PORT = 9223
LOG_FILE = os.path.join(PROFILE_DIR, "helium-auto.log")
TIMEOUT = 30


class WebSocket:
    def __init__(self, url, timeout=TIMEOUT):
        parsed = urllib.parse.urlparse(url)
        if parsed.scheme != "ws":
            raise ValueError(f"Only ws:// URLs are supported: {url}")
        self.sock = socket.create_connection(
            (parsed.hostname, parsed.port or 80), timeout=timeout
        )
        self.sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        path = parsed.path or "/"
        if parsed.query:
            path += "?" + parsed.query
        request = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {parsed.hostname}:{parsed.port or 80}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        self.sock.sendall(request.encode())
        data = b""
        while b"\r\n\r\n" not in data:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("WebSocket handshake failed")
            data += chunk
        head, _, self.buffer = data.partition(b"\r\n\r\n")
        status = head.split(b"\r\n", 1)[0]
        if b" 101 " not in status:
            raise RuntimeError(
                f"WebSocket handshake rejected: {status.decode(errors='replace')}"
            )

    def _recv_exact(self, size):
        while len(self.buffer) < size:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("WebSocket closed")
            self.buffer += chunk
        out, self.buffer = self.buffer[:size], self.buffer[size:]
        return out

    def _send_frame(self, opcode, payload):
        header = bytearray([0x80 | opcode])
        length = len(payload)
        mask = os.urandom(4)
        if length < 126:
            header.append(0x80 | length)
        elif length < 65536:
            header.append(0x80 | 126)
            header += struct.pack(">H", length)
        else:
            header.append(0x80 | 127)
            header += struct.pack(">Q", length)
        header += mask
        masked = bytes(byte ^ mask[i % 4] for i, byte in enumerate(payload))
        self.sock.sendall(bytes(header) + masked)

    def send(self, text):
        self._send_frame(0x1, text.encode("utf-8"))

    def recv(self):
        fragments = []
        while True:
            first, second = self._recv_exact(2)
            fin = bool(first & 0x80)
            opcode = first & 0x0F
            length = second & 0x7F
            if length == 126:
                length = struct.unpack(">H", self._recv_exact(2))[0]
            elif length == 127:
                length = struct.unpack(">Q", self._recv_exact(8))[0]
            mask = self._recv_exact(4) if second & 0x80 else None
            payload = self._recv_exact(length)
            if mask:
                payload = bytes(
                    byte ^ mask[i % 4] for i, byte in enumerate(payload)
                )
            if opcode == 0x9:
                self._send_frame(0xA, payload)
                continue
            if opcode == 0xA:
                continue
            if opcode == 0x8:
                raise ConnectionError("WebSocket closed by peer")
            if opcode in (0x0, 0x1, 0x2):
                fragments.append(payload)
                if fin:
                    return b"".join(fragments).decode(
                        "utf-8", errors="replace"
                    )

    def close(self):
        try:
            self._send_frame(0x8, b"")
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass


class CDP:
    def __init__(self, ws_url, timeout=TIMEOUT):
        self.ws = WebSocket(ws_url, timeout=timeout)
        self.next_id = 0
        self.events = []

    def call(self, method, params=None, session_id=None):
        self.next_id += 1
        message = {"id": self.next_id, "method": method, "params": params or {}}
        if session_id:
            message["sessionId"] = session_id
        self.ws.send(json.dumps(message))
        while True:
            obj = json.loads(self.ws.recv())
            if obj.get("id") == self.next_id:
                if "error" in obj:
                    raise RuntimeError(f"CDP {method} failed: {obj['error']}")
                return obj.get("result", {})
            if "method" in obj:
                self.events.append(obj)

    def wait_event(self, method, session_id=None):
        for index, event in enumerate(self.events):
            if event.get("method") == method and event.get("sessionId") == session_id:
                del self.events[index]
                return event
        while True:
            obj = json.loads(self.ws.recv())
            if obj.get("method") == method and obj.get("sessionId") == session_id:
                return obj
            if "method" in obj:
                self.events.append(obj)


def wait_for_endpoint(port, proc):
    deadline = time.time() + 20
    while time.time() < deadline:
        try:
            url = f"http://127.0.0.1:{port}/json/version"
            with urllib.request.urlopen(url, timeout=1) as resp:
                info = json.loads(resp.read().decode("utf-8"))
            ws_url = info.get("webSocketDebuggerUrl")
            if ws_url:
                return ws_url
        except Exception:
            pass
        if proc.poll() is not None:
            raise RuntimeError("Helium exited before the DevTools endpoint opened.")
        time.sleep(0.15)
    raise RuntimeError(f"Helium did not open DevTools port {port}.")


def evaluate(cdp, session_id, expression):
    result = cdp.call(
        "Runtime.evaluate",
        {"expression": expression, "returnByValue": True, "awaitPromise": True},
        session_id,
    )
    if result.get("exceptionDetails"):
        details = result["exceptionDetails"]
        description = details.get("exception", {}).get("description") or details.get(
            "text"
        )
        raise RuntimeError(f"Page script failed: {description}")
    return result.get("result", {}).get("value")


def stop_process(proc):
    if proc is None or proc.poll() is not None:
        return
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        try:
            proc.wait(timeout=2)
        except Exception:
            pass


def handle_signal(signum, frame):
    raise SystemExit(128 + signum)
