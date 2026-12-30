#!/usr/bin/env python3
"""Shared fetch library for plain (urllib) and Helium (CDP) page fetches.

Strips boilerplate navigation, headers, footers, forms, ad/feedback overlays,
and hidden modals while properly unwinding non-void HTML tags. Also renders
HTML as clean text with lynx.
"""
import base64
import html
from html.parser import HTMLParser
import json
import os
import re
import socket
import struct
import subprocess
import urllib.parse
import urllib.request

from helium_session_lib import DEFAULT_PORT, HeliumSession

VOID_ELEMENTS = {
    "area", "base", "br", "col", "embed", "hr", "img", "input",
    "link", "meta", "param", "source", "track", "wbr"
}

BOILERPLATE_TAGS = {
    "header", "nav", "footer", "form", "script", "style", "noscript",
    "svg", "aside", "dialog"
}

JUNK_KEYWORDS = (
    "ad-feedback", "modal", "cookie", "consent", "privacy-banner",
    "ad-slot", "advertisement", "nav-flyout", "header__nav", "footer__nav"
)

CHALLENGE_MARKERS = (
    "challenge-form",
    "anomaly.js",
    "cf-challenge",
    "captcha-form",
    "anomaly-modal",
)


def find_challenge_marker(raw_html: str) -> str:
    lower_html = (raw_html or "")[:50000].lower()
    for marker in CHALLENGE_MARKERS:
        if marker in lower_html:
            return marker
    return ""


class BoilerplateStripper(HTMLParser):
    def __init__(self):
        super().__init__()
        self.drop_depth = 0
        self.stack = []
        self.result = []

    def handle_starttag(self, tag, attrs):
        t = tag.lower()
        if t in VOID_ELEMENTS:
            return

        attr_dict = dict(attrs)
        cls = (attr_dict.get("class") or "").lower()
        el_id = (attr_dict.get("id") or "").lower()
        style = (attr_dict.get("style") or "").replace(" ", "").lower()
        combined_id_class = f"{cls} {el_id}"

        is_junk = (
            t in BOILERPLATE_TAGS
            or "display:none" in style
            or "visibility:hidden" in style
            or "hidden" in attr_dict
            or any(kw in combined_id_class for kw in JUNK_KEYWORDS)
        )

        if is_junk:
            self.drop_depth += 1
            self.stack.append((t, True))
        else:
            self.stack.append((t, False))
            if self.drop_depth == 0:
                attr_str = "".join(f' {k}="{html.escape(v)}"' for k, v in attrs if v is not None)
                self.result.append(f"<{tag}{attr_str}>")

    def handle_endtag(self, tag):
        t = tag.lower()
        if t in VOID_ELEMENTS:
            return

        # Unwind hierarchy back to matching starttag
        for i in range(len(self.stack) - 1, -1, -1):
            st, was_drop = self.stack[i]
            if st == t:
                for _ in range(len(self.stack) - 1, i - 1, -1):
                    _, d_flag = self.stack.pop()
                    if d_flag:
                        self.drop_depth -= 1
                if self.drop_depth == 0:
                    self.result.append(f"</{tag}>")
                break

    def handle_data(self, data):
        if self.drop_depth == 0:
            self.result.append(data)


def clean_html(raw_html: str) -> str:
    stripper = BoilerplateStripper()
    stripper.feed(raw_html)
    return "".join(stripper.result)


def fetch_and_clean_html(url: str, timeout: int = 25, clean: bool = True) -> str:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": (
                "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
                "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
            ),
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        charset = resp.headers.get_content_charset() or "utf-8"
        raw_html = resp.read().decode(charset, errors="replace")

    marker = find_challenge_marker(raw_html)
    if marker:
        raise RuntimeError(f"Fetch returned an anti-bot challenge page ({marker})")

    if not clean:
        return raw_html

    return clean_html(raw_html)


HELIUM_TIMEOUT = 30


class _WebSocket:
    """Minimal RFC 6455 client for local CDP connections (text frames only)."""

    def __init__(self, url: str, timeout: float = HELIUM_TIMEOUT):
        u = urllib.parse.urlparse(url)
        if u.scheme != "ws":
            raise ValueError(f"Only ws:// URLs are supported: {url}")
        self.sock = socket.create_connection((u.hostname, u.port or 80), timeout=timeout)
        self.sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        path = u.path or "/"
        if u.query:
            path += "?" + u.query
        self.sock.sendall(
            (
                f"GET {path} HTTP/1.1\r\n"
                f"Host: {u.hostname}:{u.port or 80}\r\n"
                "Upgrade: websocket\r\n"
                "Connection: Upgrade\r\n"
                f"Sec-WebSocket-Key: {key}\r\n"
                "Sec-WebSocket-Version: 13\r\n\r\n"
            ).encode()
        )
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise ConnectionError("WebSocket handshake failed")
            buf += chunk
        head, _, buf = buf.partition(b"\r\n\r\n")
        status_line = head.split(b"\r\n", 1)[0]
        if b" 101 " not in status_line:
            raise RuntimeError(f"WebSocket handshake rejected: {status_line.decode(errors='replace')}")
        self.buf = buf

    def _recv_exact(self, n: int) -> bytes:
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("WebSocket closed")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _send_frame(self, opcode: int, payload: bytes) -> None:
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
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(bytes(header) + masked)

    def send(self, text: str) -> None:
        self._send_frame(0x1, text.encode("utf-8"))

    def recv(self) -> str:
        fragments = []
        while True:
            b1, b2 = self._recv_exact(2)
            fin = bool(b1 & 0x80)
            opcode = b1 & 0x0F
            length = b2 & 0x7F
            if length == 126:
                length = struct.unpack(">H", self._recv_exact(2))[0]
            elif length == 127:
                length = struct.unpack(">Q", self._recv_exact(8))[0]
            mask = self._recv_exact(4) if b2 & 0x80 else None
            payload = self._recv_exact(length)
            if mask:
                payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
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
                    return b"".join(fragments).decode("utf-8", errors="replace")

    def close(self) -> None:
        try:
            self._send_frame(0x8, b"")
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass


class _CDP:
    def __init__(self, ws_url: str, timeout: float = HELIUM_TIMEOUT):
        self.ws = _WebSocket(ws_url, timeout)
        self.next_id = 0
        self.events = []

    def call(self, method: str, params=None, session_id=None):
        self.next_id += 1
        msg = {"id": self.next_id, "method": method, "params": params or {}}
        if session_id:
            msg["sessionId"] = session_id
        self.ws.send(json.dumps(msg))
        while True:
            obj = json.loads(self.ws.recv())
            if obj.get("id") == self.next_id:
                if "error" in obj:
                    raise RuntimeError(f"CDP {method} failed: {obj['error']}")
                return obj.get("result", {})
            if "method" in obj:
                self.events.append(obj)

    def wait_event(self, method: str, session_id=None):
        for i, ev in enumerate(self.events):
            if ev.get("method") == method and ev.get("sessionId") == session_id:
                del self.events[i]
                return ev
        while True:
            obj = json.loads(self.ws.recv())
            if obj.get("method") == method and obj.get("sessionId") == session_id:
                return obj
            if "method" in obj:
                self.events.append(obj)


def _helium_ws_url(port: int = DEFAULT_PORT) -> str:
    if port != DEFAULT_PORT:
        raise ValueError(f"Only the automation profile port {DEFAULT_PORT} is supported.")
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/json/version", timeout=3) as resp:
            ws_url = json.loads(resp.read().decode("utf-8")).get("webSocketDebuggerUrl")
            if ws_url:
                return ws_url
    except Exception:
        pass
    raise RuntimeError(
        f"Cannot find the Helium automation profile DevTools endpoint on port {DEFAULT_PORT}."
    )


def fetch_with_helium(
    url: str,
    clean: bool = True,
    port: int = DEFAULT_PORT,
    keep_open: bool = False,
) -> str:
    if port != DEFAULT_PORT:
        raise ValueError(f"Only the automation profile port {DEFAULT_PORT} is supported.")
    cdp = _CDP(_helium_ws_url(port))
    target_id = None
    try:
        target_id = cdp.call("Target.createTarget", {"url": "about:blank"})["targetId"]
        session_id = cdp.call(
            "Target.attachToTarget", {"targetId": target_id, "flatten": True}
        )["sessionId"]
        cdp.call("Page.enable", {}, session_id)
        nav = cdp.call("Page.navigate", {"url": url}, session_id)
        if nav.get("errorText"):
            raise RuntimeError(f"Navigation failed: {nav['errorText']}")
        try:
            cdp.wait_event("Page.loadEventFired", session_id)
        except (socket.timeout, TimeoutError):
            pass
        result = cdp.call(
            "Runtime.evaluate",
            {"expression": "document.documentElement.outerHTML", "returnByValue": True},
            session_id,
        )
        raw_html = result.get("result", {}).get("value")
        if not raw_html:
            raise RuntimeError("Page returned no HTML")
        marker = find_challenge_marker(raw_html)
        if marker:
            raise RuntimeError(f"Page returned an anti-bot challenge page ({marker})")
        return clean_html(raw_html) if clean else raw_html
    finally:
        if target_id and not keep_open:
            try:
                cdp.call("Target.closeTarget", {"targetId": target_id})
            except Exception:
                pass
        cdp.ws.close()


def run_script_with_helium(
    page_url: str,
    script: str,
    timeout: int = 30,
    port: int = DEFAULT_PORT,
    keep_open: bool = False,
):
    """Open a page in the automation profile and return a JavaScript value."""
    if port != DEFAULT_PORT:
        raise ValueError(f"Only the automation profile port {DEFAULT_PORT} is supported.")
    with HeliumSession(keep_open=keep_open):
        cdp = _CDP(_helium_ws_url(port), timeout=timeout)
        target_id = None
        try:
            target_id = cdp.call("Target.createTarget", {"url": "about:blank"})["targetId"]
            session_id = cdp.call(
                "Target.attachToTarget", {"targetId": target_id, "flatten": True}
            )["sessionId"]
            cdp.call("Page.enable", {}, session_id)
            nav = cdp.call("Page.navigate", {"url": page_url}, session_id)
            if nav.get("errorText"):
                raise RuntimeError(f"Navigation failed: {nav['errorText']}")
            try:
                cdp.wait_event("Page.loadEventFired", session_id)
            except (socket.timeout, TimeoutError):
                pass
            result = cdp.call(
                "Runtime.evaluate",
                {
                    "expression": script,
                    "returnByValue": True,
                    "awaitPromise": True,
                },
                session_id,
            )
            if result.get("exceptionDetails"):
                details = result["exceptionDetails"]
                desc = details.get("exception", {}).get("description") or details.get("text")
                raise RuntimeError(f"Page script failed: {desc}")
            return result.get("result", {}).get("value")
        finally:
            if target_id and not keep_open:
                try:
                    cdp.call("Target.closeTarget", {"targetId": target_id})
                except Exception:
                    pass
            cdp.ws.close()


def submit_form_with_helium(
    page_url: str,
    field_name: str,
    field_value: str,
    clean: bool = True,
    timeout: int = 30,
    port: int = DEFAULT_PORT,
    extra_fields: dict | None = None,
    keep_open: bool = False,
) -> str:
    """Open a page in the automation profile, submit its form, and return HTML."""
    if port != DEFAULT_PORT:
        raise ValueError(f"Only the automation profile port {DEFAULT_PORT} is supported.")
    with HeliumSession(keep_open=keep_open):
        cdp = _CDP(_helium_ws_url(port), timeout=timeout)
        target_id = None
        try:
            target_id = cdp.call("Target.createTarget", {"url": "about:blank"})["targetId"]
            session_id = cdp.call(
                "Target.attachToTarget", {"targetId": target_id, "flatten": True}
            )["sessionId"]
            cdp.call("Page.enable", {}, session_id)
            nav = cdp.call("Page.navigate", {"url": page_url}, session_id)
            if nav.get("errorText"):
                raise RuntimeError(f"Navigation failed: {nav['errorText']}")
            try:
                cdp.wait_event("Page.loadEventFired", session_id)
            except (socket.timeout, TimeoutError):
                pass
            page_html = cdp.call(
                "Runtime.evaluate",
                {"expression": "document.documentElement.outerHTML", "returnByValue": True},
                session_id,
            ).get("result", {}).get("value", "")
            marker = find_challenge_marker(page_html)
            if marker:
                raise RuntimeError(f"Page returned an anti-bot challenge page ({marker})")
            extra_fields_json = json.dumps(extra_fields or {})
            submit_expr = f"""(() => {{
                const field = [...document.querySelectorAll('input')].find(
                    (el) => el.name === {json.dumps(field_name)}
                );
                const form = field && field.form;
                if (!form) return false;
                const extra = {extra_fields_json};
                for (const [name, value] of Object.entries(extra)) {{
                    let input = [...form.elements].find((el) => el.name === name);
                    if (!input) {{
                        input = document.createElement('input');
                        input.type = 'hidden';
                        input.name = name;
                        form.appendChild(input);
                    }}
                    input.value = value;
                }}
                field.value = {json.dumps(field_value)};
                form.submit();
                return true;
            }})()"""
            submitted = cdp.call(
                "Runtime.evaluate",
                {"expression": submit_expr, "returnByValue": True},
                session_id,
            ).get("result", {}).get("value")
            if not submitted:
                raise RuntimeError(f"Page has no form field named {field_name}.")
            try:
                cdp.wait_event("Page.loadEventFired", session_id)
            except (socket.timeout, TimeoutError):
                pass
            result = cdp.call(
                "Runtime.evaluate",
                {"expression": "document.documentElement.outerHTML", "returnByValue": True},
                session_id,
            )
            raw_html = result.get("result", {}).get("value")
            if not raw_html:
                raise RuntimeError("Page returned no HTML")
            marker = find_challenge_marker(raw_html)
            if marker:
                raise RuntimeError(f"Page returned an anti-bot challenge page ({marker})")
            return clean_html(raw_html) if clean else raw_html
        finally:
            if target_id and not keep_open:
                try:
                    cdp.call("Target.closeTarget", {"targetId": target_id})
                except Exception:
                    pass
            cdp.ws.close()


def dump_with_lynx(html_content: str, show_links: bool = False, max_lines: int = 0) -> str:
    cmd = ["lynx", "-dump", "-assume_charset=utf-8", "-display_charset=utf-8"]
    if not show_links:
        cmd.extend(["-hiddenlinks=ignore", "-nolist"])
    cmd.append("-stdin")

    proc = subprocess.run(cmd, input=html_content.encode("utf-8"), capture_output=True)
    text = proc.stdout.decode("utf-8", errors="replace")

    # Clean excessive whitespace and top-level terminal banner artifacts
    text = re.sub(r"\n{3,}", "\n\n", text)
    text = re.sub(r"^\s*#(alternate|RSS).*\n", "", text)
    text = text.strip()

    if max_lines > 0:
        lines = text.splitlines()[:max_lines]
        return "\n".join(lines)
    return text


def fetch_page_html(
    url: str,
    backend: str = "plain",
    clean: bool = True,
    timeout: int = 25,
    port: int = DEFAULT_PORT,
    keep_open: bool = False,
) -> str:
    """Fetch one URL and return HTML. Helium calls own the session lifecycle."""
    if backend == "helium":
        if port != DEFAULT_PORT:
            raise ValueError(f"Only the automation profile port {DEFAULT_PORT} is supported.")
        with HeliumSession(keep_open=keep_open):
            return fetch_with_helium(
                url, clean=clean, port=port, keep_open=keep_open
            )
    if backend == "plain":
        return fetch_and_clean_html(url, timeout=timeout, clean=clean)
    raise ValueError(f"Unknown fetch backend: {backend}")


def fetch_page_text(
    url: str,
    backend: str = "plain",
    clean: bool = True,
    show_links: bool = False,
    max_lines: int = 0,
    timeout: int = 25,
    port: int = DEFAULT_PORT,
    keep_open: bool = False,
) -> str:
    """Fetch one URL and return rendered text."""
    if backend == "helium":
        html_content = fetch_page_html(
            url, backend="helium", clean=clean, port=port, keep_open=keep_open
        )
        return dump_with_lynx(html_content, show_links=show_links, max_lines=max_lines)
    if backend == "plain":
        html_content = fetch_page_html(url, backend="plain", clean=clean, timeout=timeout)
        return dump_with_lynx(html_content, show_links=show_links, max_lines=max_lines)
    raise ValueError(f"Unknown fetch backend: {backend}")
