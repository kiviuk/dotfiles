#!/usr/bin/env python3
"""Run Helium Browser with the automation profile for search automation."""

import base64
import json
import os
import re
import signal
import socket
import struct
import subprocess
import sys
import time
import urllib.parse
import urllib.request

GOOGLE_SEARCH_BASE_URL = "https://www.google.com/search"
DUCK_SEARCH_BASE_URL = "https://lite.duckduckgo.com/lite/"
DEFAULT_SEARCH_ENGINE = "google"
DEFAULT_SEARCH_NUM = "8"
DEFAULT_SEARCH_REGION = "de"
DEFAULT_SEARCH_QUERY = "HP OmniBook X 16 amazon"
HELIUM_BIN = "/opt/helium-browser-bin/helium"
PROFILE_DIR = "/home/mobe/.config/helium-automation"
PORT = 9223
LOG_FILE = os.path.join(PROFILE_DIR, "helium-auto.log")
TIMEOUT = 30
REGION_OPTIONS = {
    "de": {
        "google": "gl=de&hl=de&safe=active",
        "duck": "kl=de-de&kp=1",
    },
    "int": {
        "google": "gl=us&hl=en&safe=active",
        "duck": "kl=wt-wt&kp=1",
    },
}


def usage(stream=None):
    stream = stream or sys.stdout
    lines = [
        (
            f"Usage: {sys.argv[0]} [--engine <google|duck>] [--search <query>] "
            "[--region <de|int>] [--num <count>] [--site <domain>] [--headless]"
        ),
        (
            f"  --engine <engine>  Search engine: google or duck "
            f"(default: {DEFAULT_SEARCH_ENGINE})"
        ),
        f"  --search <query>   Search query (default: {DEFAULT_SEARCH_QUERY})",
        (
            f"  --region <region>  Search region: de (Germany) or int (international) "
            f"(default: {DEFAULT_SEARCH_REGION})"
        ),
        f"  --num <count>      Number of search results (default: {DEFAULT_SEARCH_NUM})",
        "  --site <domain>    Limit search to one site, for example reddit.com or x.com",
        "  --headless         Print search result context as JSON Lines with headless Helium",
    ]
    print("\n".join(lines), file=stream)


def fail(message):
    print(f"Error: {message}", file=sys.stderr)
    usage(sys.stderr)
    raise SystemExit(1)


def parse_args(argv):
    search_query = DEFAULT_SEARCH_QUERY
    search_region = DEFAULT_SEARCH_REGION
    search_num = DEFAULT_SEARCH_NUM
    search_engine = DEFAULT_SEARCH_ENGINE
    search_site = ""
    headless = False
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg == "--search":
            if index + 1 >= len(argv) or not argv[index + 1]:
                fail("--search requires a non-empty query")
            search_query = argv[index + 1]
            index += 2
        elif arg.startswith("--search="):
            search_query = arg.split("=", 1)[1]
            if not search_query:
                fail("--search requires a non-empty query")
            index += 1
        elif arg == "--region":
            if index + 1 >= len(argv):
                fail("--region requires a value (de or int)")
            search_region = argv[index + 1]
            index += 2
        elif arg.startswith("--region="):
            search_region = arg.split("=", 1)[1]
            index += 1
        elif arg == "--engine":
            if index + 1 >= len(argv):
                fail("--engine requires a value (google or duck)")
            search_engine = argv[index + 1]
            index += 2
        elif arg.startswith("--engine="):
            search_engine = arg.split("=", 1)[1]
            index += 1
        elif arg == "--num":
            if index + 1 >= len(argv):
                fail("--num requires a positive integer")
            search_num = argv[index + 1]
            index += 2
        elif arg.startswith("--num="):
            search_num = arg.split("=", 1)[1]
            index += 1
        elif arg == "--site":
            if index + 1 >= len(argv) or not argv[index + 1]:
                fail("--site requires a non-empty domain")
            search_site = argv[index + 1]
            index += 2
        elif arg.startswith("--site="):
            search_site = arg.split("=", 1)[1]
            if not search_site:
                fail("--site requires a non-empty domain")
            index += 1
        elif arg == "--headless":
            headless = True
            index += 1
        elif arg in ("-h", "--help"):
            usage()
            raise SystemExit(0)
        else:
            fail(f"unknown argument: {arg}")
    if not re.fullmatch(r"[1-9][0-9]*", search_num):
        fail("--num must be a positive integer")
    if search_engine not in ("google", "duck"):
        fail("--engine must be google or duck")
    if search_region not in ("de", "int"):
        fail("--region must be de or int")
    return {
        "query": search_query,
        "region": search_region,
        "num": int(search_num),
        "engine": search_engine,
        "site": search_site,
        "headless": headless,
    }


def build_search_url(query, region, num, engine, site):
    if site:
        query = f"site:{site} {query}"
    encoded = urllib.parse.quote_plus(query)
    options = REGION_OPTIONS[region]
    if engine == "duck":
        return f"{DUCK_SEARCH_BASE_URL}?q={encoded}&{options['duck']}"
    return (
        f"{GOOGLE_SEARCH_BASE_URL}?q={encoded}&{options['google']}&num={num}"
    )


def run_visible(url):
    env = os.environ.copy()
    env["WAYLAND_DISPLAY"] = "wayland-1"
    env["XDG_RUNTIME_DIR"] = "/run/user/1000"
    args = [
        HELIUM_BIN,
        "--ozone-platform=x11",
        f"--user-data-dir={PROFILE_DIR}",
        f"--remote-debugging-port={PORT}",
        "--no-first-run",
        "--no-default-browser-check",
        url,
    ]
    return subprocess.call(args, env=env)


class WebSocket:
    def __init__(self, url):
        parsed = urllib.parse.urlparse(url)
        if parsed.scheme != "ws":
            raise ValueError(f"Only ws:// URLs are supported: {url}")
        self.sock = socket.create_connection(
            (parsed.hostname, parsed.port or 80), timeout=TIMEOUT
        )
        self.sock.settimeout(TIMEOUT)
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
        except OSError:
            pass
        try:
            self.sock.close()
        except OSError:
            pass


class CDP:
    def __init__(self, ws_url):
        self.ws = WebSocket(ws_url)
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


GOOGLE_SCRIPT = r"""(async () => {
  const limit = __LIMIT__;
  const seen = new Set();
  const results = [];
  const clean = (value) => (value || '').replace(/\s+/g, ' ').trim();
  const sourceOf = (link) => {
    try {
      return new URL(link).hostname.replace(/^www\./i, '');
    } catch (error) {
      return '';
    }
  };
  const collect = () => {
    for (const h3 of document.querySelectorAll('a h3')) {
      if (results.length >= limit) break;
      const anchor = h3.closest('a');
      if (!anchor || !anchor.href || !/^https?:/i.test(anchor.href)) continue;
      if (anchor.closest('[data-text-ad]')) continue;
      const title = clean(h3.innerText);
      if (!title) continue;
      let link = anchor.href;
      try {
        const parsed = new URL(link);
        if (parsed.pathname === '/url' && /(^|\.)google\.[a-z.]+$/i.test(parsed.hostname)) {
          const target = parsed.searchParams.get('q') || parsed.searchParams.get('url');
          if (target) link = target;
        }
      } catch (error) {}
      if (!/^https?:/i.test(link) || seen.has(link)) continue;
      const block =
        h3.closest('div.MjjYud, div.g, div[data-hveid]') || anchor.parentElement;
      let snippet = '';
      if (block) {
        const snippetEl = block.querySelector(
          'div.VwiC3b, div[data-sncf], div.IsZvec, div.lEBKkf, span.aCOpRe'
        );
        snippet = clean(snippetEl ? snippetEl.innerText : block.innerText);
        if (snippet.startsWith(title)) {
          snippet = clean(snippet.slice(title.length));
        }
      }
      seen.add(link);
      results.push({ title, url: link, source: sourceOf(link), snippet });
    }
  };
  let stable = 0;
  let lastCount = 0;
  for (let i = 0; i < 60; i++) {
    collect();
    if (results.length >= limit) break;
    if (
      document.readyState === 'complete' &&
      results.length > 0 &&
      results.length === lastCount
    ) {
      stable += 1;
      if (stable >= 8) break;
    } else {
      stable = 0;
    }
    lastCount = results.length;
    await new Promise((resolve) => setTimeout(resolve, 150));
  }
  return results.slice(0, limit);
})()"""

DUCK_SCRIPT = r"""(async () => {
  const limit = __LIMIT__;
  const selector = 'a.result-link, a.result__a, a[href*="uddg="]';
  const seen = new Set();
  const results = [];
  const clean = (value) => (value || '').replace(/\s+/g, ' ').trim();
  const sourceOf = (link) => {
    try {
      return new URL(link).hostname.replace(/^www\./i, '');
    } catch (error) {
      return '';
    }
  };
  const snippetFor = (anchor) => {
    const row = anchor.closest('tr');
    if (!row) return '';
    let next = row.nextElementSibling;
    for (let i = 0; i < 2 && next; i++) {
      const snippetEl = next.querySelector('td.result-snippet');
      if (snippetEl) return clean(snippetEl.innerText);
      next = next.nextElementSibling;
    }
    return '';
  };
  const collect = () => {
    for (const anchor of document.querySelectorAll(selector)) {
      if (results.length >= limit) break;
      if (!anchor.href) continue;
      const title = clean(anchor.innerText);
      if (!title) continue;
      let link = anchor.href;
      try {
        const parsed = new URL(link);
        if (parsed.hostname.endsWith('duckduckgo.com') && parsed.pathname.startsWith('/l/')) {
          const target = parsed.searchParams.get('uddg');
          if (target) link = target;
        }
      } catch (error) {}
      if (!/^https?:/i.test(link) || seen.has(link)) continue;
      if (link.includes('duckduckgo.com')) continue;
      seen.add(link);
      results.push({
        title,
        url: link,
        source: sourceOf(link),
        snippet: snippetFor(anchor),
      });
    }
  };
  let stable = 0;
  let lastCount = 0;
  for (let i = 0; i < 60; i++) {
    collect();
    if (results.length >= limit) break;
    if (
      document.readyState === 'complete' &&
      results.length > 0 &&
      results.length === lastCount
    ) {
      stable += 1;
      if (stable >= 8) break;
    } else {
      stable = 0;
    }
    lastCount = results.length;
    await new Promise((resolve) => setTimeout(resolve, 150));
  }
  return results.slice(0, limit);
})()"""

GOOGLE_NEXT_SCRIPT = """(() => {
  const link = document.querySelector('a#pnnext');
  if (!link || !link.href) return false;
  setTimeout(() => window.location.assign(link.href), 0);
  return true;
})()"""

DUCK_NEXT_SCRIPT = """(() => {
  const form = document.querySelector('form.next_form');
  if (!form) return false;
  setTimeout(() => form.submit(), 0);
  return true;
})()"""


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
        except subprocess.TimeoutExpired:
            pass


def handle_signal(signum, frame):
    raise SystemExit(128 + signum)


def run_headless(url, limit, engine):
    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)
    env = os.environ.copy()
    env.pop("WAYLAND_DISPLAY", None)
    env["XDG_RUNTIME_DIR"] = "/run/user/1000"
    proc = None
    cdp = None
    target_id = None
    try:
        with open(LOG_FILE, "ab") as log:
            proc = subprocess.Popen(
                [
                    HELIUM_BIN,
                    "--headless",
                    f"--user-data-dir={PROFILE_DIR}",
                    f"--remote-debugging-port={PORT}",
                    "--no-first-run",
                    "--no-default-browser-check",
                    "about:blank",
                ],
                env=env,
                stdin=subprocess.DEVNULL,
                stdout=log,
                stderr=log,
                start_new_session=True,
            )
        ws_url = wait_for_endpoint(PORT, proc)
        cdp = CDP(ws_url)
        target_id = cdp.call("Target.createTarget", {"url": "about:blank"})[
            "targetId"
        ]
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
        template = GOOGLE_SCRIPT if engine == "google" else DUCK_SCRIPT
        script = template.replace("__LIMIT__", str(limit))
        results = []
        seen = set()
        next_script = (
            GOOGLE_NEXT_SCRIPT if engine == "google" else DUCK_NEXT_SCRIPT
        )
        max_pages = 10
        for _ in range(max_pages):
            page_results = evaluate(cdp, session_id, script)
            if not isinstance(page_results, list):
                page_results = []
            for item in page_results:
                if not isinstance(item, dict):
                    continue
                link = item.get("url")
                if not isinstance(link, str) or link in seen:
                    continue
                seen.add(link)
                snippet = item.get("snippet") or ""
                if isinstance(snippet, str):
                    snippet = " ".join(snippet.split())
                    if len(snippet) > 200:
                        snippet = snippet[:199].rstrip() + "…"
                results.append(
                    {
                        "rank": len(results) + 1,
                        "title": item.get("title") or "",
                        "url": link,
                        "source": item.get("source") or "",
                        "snippet": snippet,
                    }
                )
                if len(results) >= limit:
                    break
            if len(results) >= limit:
                break
            if not evaluate(cdp, session_id, next_script):
                break
            try:
                cdp.wait_event("Page.loadEventFired", session_id)
            except (socket.timeout, TimeoutError):
                pass
        for item in results[:limit]:
            print(json.dumps(item, ensure_ascii=False))
    finally:
        if cdp is not None and target_id:
            try:
                cdp.call("Target.closeTarget", {"targetId": target_id})
            except Exception:
                pass
        if cdp is not None:
            cdp.ws.close()
        stop_process(proc)


def main():
    args = parse_args(sys.argv[1:])
    url = build_search_url(
        args["query"], args["region"], args["num"], args["engine"], args["site"]
    )
    if args["headless"]:
        run_headless(url, args["num"], args["engine"])
        return 0
    return run_visible(url)


if __name__ == "__main__":
    raise SystemExit(main())
