#!/usr/bin/python3
"""Today's OpenRouter usage for Waybar, polled through Helium's CDP WebSocket.

OpenRouter does not expose a usage WebSocket. This module keeps a small
background tab at https://openrouter.ai/logs#waybar-usage in Helium and asks
the same private analytics endpoint that the Activity page uses.
"""

from __future__ import annotations

import base64
import json
import os
import re
import socket
import struct
import sys
import time
import urllib.parse
import urllib.request
from datetime import date, datetime, time as datetime_time, timedelta, timezone
from decimal import Decimal, ROUND_HALF_UP
from zoneinfo import ZoneInfo

CDP_HOST = os.environ.get("OPENROUTER_CDP_HOST", "localhost")
CDP_PORT = int(os.environ.get("OPENROUTER_CDP_PORT", "9222"))
DEDICATED_URL = "https://openrouter.ai/logs#waybar-usage"
DEDICATED_MARKER = "#waybar-usage"
CACHE_DIR = os.path.join(
    os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"),
    "waybar-openrouter",
)
STATE_FILE = os.path.join(CACHE_DIR, "state.json")
FX_FILE = os.path.join(CACHE_DIR, "fx.json")
CREDITS_FILE = os.path.join(CACHE_DIR, "credits.json")
POLL_SECONDS = 5
PICKER_MAX_DAYS = 8
CREDITS_TTL = 60
ANALYTICS_PATH = "/api/frontend/v1/private/activity/analytics-query"
METRICS = [
    "total_usage",
    "request_count",
    "tokens_prompt",
    "tokens_completion",
    "cached_tokens",
    "reasoning_tokens",
    "cache_hit_rate",
    "usage_cache",
    "avg_generation_time",
]
BAR_ICON = "\uec20"


def detect_timezone():
    override = os.environ.get("OPENROUTER_TZ")
    if override:
        return override
    try:
        target = os.path.realpath("/etc/localtime")
    except OSError:
        target = ""
    marker = "zoneinfo/"
    if marker in target:
        return target.split(marker, 1)[1]
    return "Europe/Berlin"


TIMEZONE = detect_timezone()


class OpenRouterError(Exception):
    pass


class WebSocketError(Exception):
    pass


class SimpleWebSocket:
    """Small RFC 6455 client for local Chrome DevTools connections."""

    def __init__(self, url, timeout=6.0):
        parts = urllib.parse.urlsplit(url)
        if parts.scheme != "ws":
            raise WebSocketError("Unsupported WebSocket scheme: {}".format(parts.scheme))
        host = parts.hostname
        port = parts.port or 80
        path = parts.path or "/"
        if parts.query:
            path += "?" + parts.query
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        request = (
            "GET {} HTTP/1.1\r\n"
            "Host: {}:{}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            "Sec-WebSocket-Key: {}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        ).format(path, host, port, key)
        self.sock.sendall(request.encode("ascii"))
        response = b""
        while b"\r\n\r\n" not in response:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise WebSocketError("WebSocket handshake failed")
            response += chunk
        header, _, rest = response.partition(b"\r\n\r\n")
        first_line = header.split(b"\r\n", 1)[0].decode("ascii", "replace")
        if " 101 " not in first_line:
            self.sock.close()
            raise WebSocketError("WebSocket handshake rejected: {}".format(first_line))
        self._buffer = bytearray(rest)
        self._closed = False

    def _read_exact(self, count):
        while len(self._buffer) < count:
            chunk = self.sock.recv(max(4096, count - len(self._buffer)))
            if not chunk:
                raise WebSocketError("WebSocket closed")
            self._buffer.extend(chunk)
        data = bytes(self._buffer[:count])
        del self._buffer[:count]
        return data

    def _send_frame(self, opcode, payload=b""):
        mask = os.urandom(4)
        length = len(payload)
        header = bytearray([0x80 | opcode])
        if length < 126:
            header.append(0x80 | length)
        elif length < 65536:
            header.append(0x80 | 126)
            header.extend(struct.pack("!H", length))
        else:
            header.append(0x80 | 127)
            header.extend(struct.pack("!Q", length))
        header.extend(mask)
        masked = bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload))
        self.sock.sendall(bytes(header) + masked)

    def send(self, text):
        self._send_frame(0x1, text.encode("utf-8"))

    def recv(self):
        fragments = []
        while True:
            first, second = self._read_exact(2)
            fin = bool(first & 0x80)
            opcode = first & 0x0F
            masked = bool(second & 0x80)
            length = second & 0x7F
            if length == 126:
                length = struct.unpack("!H", self._read_exact(2))[0]
            elif length == 127:
                length = struct.unpack("!Q", self._read_exact(8))[0]
            mask = self._read_exact(4) if masked else None
            payload = self._read_exact(length)
            if mask:
                payload = bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload))
            if opcode == 0x9:
                self._send_frame(0xA, payload)
                continue
            if opcode == 0xA:
                continue
            if opcode == 0x8:
                raise WebSocketError("WebSocket closed by peer")
            if opcode in (0x0, 0x1, 0x2):
                fragments.append(payload)
                if fin:
                    return b"".join(fragments).decode("utf-8", "replace")

    def close(self):
        if self._closed:
            return
        try:
            self._send_frame(0x8, b"")
        except Exception:
            pass
        try:
            self.sock.close()
        except Exception:
            pass
        self._closed = True


def local_now():
    return datetime.now(ZoneInfo(TIMEZONE))


def relative_day_label(offset):
    if offset == 0:
        return "Today"
    if offset == 1:
        return "1 day ago"
    return "{} days ago".format(offset)


def date_picker_options(today=None):
    if today is None:
        today = local_now().date()
    elif isinstance(today, str):
        today = date.fromisoformat(today)
    options = []
    for offset in range(PICKER_MAX_DAYS):
        day = today - timedelta(days=offset)
        options.append(
            {
                "day": day.isoformat(),
                "date_label": day.strftime("%a %d %b %Y"),
                "relative_label": relative_day_label(offset),
                "offset": offset,
            }
        )
    return options


def day_window(day=None):
    zone = ZoneInfo(TIMEZONE)
    now = datetime.now(zone)
    if day is None:
        day = now.date()
    elif isinstance(day, str):
        day = date.fromisoformat(day)
    start = datetime.combine(day, datetime_time.min, tzinfo=zone)
    next_start = datetime.combine(
        day + timedelta(days=1), datetime_time.min, tzinfo=zone
    )
    end = next_start - timedelta(milliseconds=1)
    return {
        "start": start.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.000Z"),
        "end": end.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.999Z"),
        "day": day.isoformat(),
        "date_label": day.strftime("%a %d %b %Y"),
        "timezone": TIMEZONE,
        "is_today": day == now.date(),
    }


def local_day_window():
    return day_window(local_now().date())


def read_json_file(path):
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        return None


def write_json_atomic(path, data):
    directory = os.path.dirname(path)
    os.makedirs(directory, exist_ok=True)
    temporary = "{}.tmp.{}".format(path, os.getpid())
    with open(temporary, "w", encoding="utf-8") as handle:
        json.dump(data, handle, separators=(",", ":"))
    os.replace(temporary, path)


def load_state():
    data = read_json_file(STATE_FILE)
    return data if isinstance(data, dict) else None


def save_state(state):
    write_json_atomic(STATE_FILE, state)


def day_state_path(day):
    today = local_now().date().isoformat()
    if day == today:
        return STATE_FILE
    return os.path.join(CACHE_DIR, "day-{}.json".format(day))


def load_day_state(day):
    data = read_json_file(day_state_path(day))
    if isinstance(data, dict) and data.get("day") == day:
        return data
    return None


def save_day_state(state):
    day = state.get("day") if isinstance(state, dict) else None
    if not day:
        return
    write_json_atomic(day_state_path(day), state)


def get_fx_rate():
    cache = read_json_file(FX_FILE)
    now = time.time()
    if isinstance(cache, dict) and cache.get("rate"):
        if now - float(cache.get("fetched_at") or 0) < 6 * 3600:
            return float(cache["rate"]), cache.get("date")
    url = "https://api.frankfurter.dev/v1/latest?base=USD&symbols=EUR"
    try:
        request = urllib.request.Request(url, headers={"User-Agent": "waybar-openrouter/1.0"})
        with urllib.request.urlopen(request, timeout=5) as response:
            payload = json.loads(response.read().decode("utf-8"))
        rate = float(payload["rates"]["EUR"])
        date = payload.get("date")
        write_json_atomic(
            FX_FILE,
            {"rate": rate, "date": date, "fetched_at": now},
        )
        return rate, date
    except Exception:
        if isinstance(cache, dict) and cache.get("rate"):
            return float(cache["rate"]), cache.get("date")
        return None, None


def cdp_json(path, timeout=3.0):
    request = urllib.request.Request(
        "http://{}:{}{}".format(CDP_HOST, CDP_PORT, path),
        headers={"Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            return json.loads(response.read().decode("utf-8"))
    except Exception as error:
        raise OpenRouterError(
            "Helium CDP not reachable on {}:{}".format(CDP_HOST, CDP_PORT)
        ) from error


def find_dedicated_tab():
    try:
        tabs = cdp_json("/json/list")
    except OpenRouterError:
        raise
    for tab in tabs:
        url = str(tab.get("url", ""))
        if (
            tab.get("type") == "page"
            and url.startswith("https://openrouter.ai/")
            and DEDICATED_MARKER in url
        ):
            return tab
    return None


def close_tab(tab_id):
    if not tab_id:
        return
    try:
        request = urllib.request.Request(
            "http://{}:{}/json/close/{}".format(CDP_HOST, CDP_PORT, tab_id)
        )
        with urllib.request.urlopen(request, timeout=3.0):
            pass
    except Exception:
        pass


def tab_responds(tab):
    ws_url = tab.get("webSocketDebuggerUrl")
    if not ws_url:
        return False
    try:
        href = cdp_evaluate(ws_url, "location.href", timeout=1.5)
    except OpenRouterError:
        return False
    return isinstance(href, str) and href.startswith("https://openrouter.ai/")


def acquire_dedicated_tab():
    # Helium High Efficiency Mode discards hidden tabs. A discarded tab
    # still appears in /json/list, but its renderer is gone and CDP
    # evaluation hangs. Close such tabs and open a fresh background tab.
    candidates = []
    for tab in cdp_json("/json/list"):
        url = str(tab.get("url", ""))
        if (
            tab.get("type") == "page"
            and url.startswith("https://openrouter.ai/")
            and DEDICATED_MARKER in url
        ):
            candidates.append(tab)
    for tab in candidates:
        if tab_responds(tab):
            for other in candidates:
                if other.get("id") != tab.get("id"):
                    close_tab(other.get("id"))
            return tab, False
    for tab in candidates:
        close_tab(tab.get("id"))
    tab = create_dedicated_tab()
    if not tab_responds(tab):
        raise OpenRouterError("OpenRouter tab did not respond")
    return tab, True


def create_dedicated_tab(timeout=6.0):
    version = cdp_json("/json/version")
    ws_url = version.get("webSocketDebuggerUrl")
    if not ws_url:
        raise OpenRouterError("Helium CDP did not report a browser WebSocket URL")
    ws = SimpleWebSocket(ws_url, timeout=timeout)
    target_id = None
    try:
        ws.send(
            json.dumps(
                {
                    "id": 1,
                    "method": "Target.createTarget",
                    "params": {"url": DEDICATED_URL, "background": True},
                }
            )
        )
        deadline = time.time() + timeout
        while time.time() < deadline:
            message = json.loads(ws.recv())
            if message.get("id") != 1:
                continue
            if "error" in message:
                raise OpenRouterError(
                    message["error"].get("message", "Failed to open OpenRouter tab")
                )
            target_id = message.get("result", {}).get("targetId")
            break
    except OpenRouterError:
        raise
    except Exception as error:
        raise OpenRouterError("Cannot open OpenRouter tab in Helium: {}".format(error)) from error
    finally:
        ws.close()
    if not target_id:
        raise OpenRouterError("Helium did not create the OpenRouter tab")
    deadline = time.time() + 10.0
    last_tab = None
    while time.time() < deadline:
        for tab in cdp_json("/json/list"):
            if tab.get("id") == target_id and tab.get("webSocketDebuggerUrl"):
                last_tab = tab
                if str(tab.get("url", "")).startswith("https://openrouter.ai/"):
                    return tab
        time.sleep(0.2)
    if last_tab:
        return last_tab
    raise OpenRouterError("OpenRouter tab did not appear in Helium")


def build_query_expression(window):
    # Vary the end bound on today's polls to bypass OpenRouter's 5-minute
    # server-side cache for identical analytics query bodies. Past days keep
    # their fixed bounds so the returned day stays complete.
    if window.get("day") == local_now().date().isoformat():
        end = (datetime.now(timezone.utc) + timedelta(seconds=1)).strftime(
            "%Y-%m-%dT%H:%M:%S.000Z"
        )
    else:
        end = window["end"]
    query = {
        "metrics": METRICS,
        "dimensions": ["provider"],
        "order_by": {"field": "total_usage", "direction": "desc"},
        "limit": 100,
        "time_range": {"start": window["start"], "end": end},
        "timezone": window["timezone"],
    }
    return (
        "(async () => {"
        "const r = await fetch(" + json.dumps(ANALYTICS_PATH) + ", {"
        "method: \"POST\","
        "headers: {\"Content-Type\": \"application/json\"},"
        "credentials: \"include\","
        "body: JSON.stringify(" + json.dumps(query) + ")"
        "});"
        "const text = await r.text();"
        "if (!r.ok) return JSON.stringify({ok: false, status: r.status, body: text.slice(0, 400)});"
        "let payload;"
        "try { payload = JSON.parse(text); } catch (e) {"
        "return JSON.stringify({ok: false, status: r.status, body: text.slice(0, 400)});"
        "}"
        "return JSON.stringify({ok: true, payload});"
        "})()"
    )


def cdp_evaluate(ws_url, expression, timeout=6.0):
    try:
        ws = SimpleWebSocket(ws_url, timeout=timeout)
    except Exception as error:
        raise OpenRouterError("Cannot connect to OpenRouter tab: {}".format(error)) from error
    try:
        # Helium freezes hidden tabs. Wake the tab before evaluating JS,
        # because Runtime.evaluate does not answer while it is frozen.
        ws.send(
            json.dumps(
                {
                    "id": 1,
                    "method": "Page.setWebLifecycleState",
                    "params": {"state": "active"},
                }
            )
        )
        ws.send(
            json.dumps(
                {
                    "id": 2,
                    "method": "Runtime.evaluate",
                    "params": {
                        "expression": expression,
                        "awaitPromise": True,
                        "returnByValue": True,
                    },
                }
            )
        )
        deadline = time.time() + timeout
        while time.time() < deadline:
            message = json.loads(ws.recv())
            if message.get("id") != 2:
                continue
            if "error" in message:
                raise OpenRouterError(
                    message["error"].get("message", "CDP evaluation failed")
                )
            result = message.get("result", {})
            if "exceptionDetails" in result:
                details = result["exceptionDetails"]
                description = (
                    (details.get("exception") or {}).get("description")
                    or details.get("text")
                    or "JavaScript exception"
                )
                raise OpenRouterError(description.split("\n", 1)[0])
            return result.get("result", {}).get("value")
        raise OpenRouterError("OpenRouter query timed out")
    except OpenRouterError:
        raise
    except (OSError, WebSocketError, ValueError) as error:
        raise OpenRouterError("OpenRouter query failed: {}".format(error)) from error
    finally:
        ws.close()


def as_number(value):
    try:
        return float(value or 0)
    except (TypeError, ValueError):
        return 0.0


def build_state(rows, window, cached_at=None, credits=None):
    providers = []
    totals = {
        "total_usage": 0.0,
        "request_count": 0.0,
        "tokens_prompt": 0.0,
        "tokens_completion": 0.0,
        "cached_tokens": 0.0,
        "reasoning_tokens": 0.0,
        "usage_cache": 0.0,
    }
    timed_completion = 0.0
    timed_generation_ms = 0.0
    timed_requests = 0
    for row in rows or []:
        provider = {
            "provider": str(row.get("provider") or "Unknown"),
            "total_usage": as_number(row.get("total_usage")),
            "request_count": int(round(as_number(row.get("request_count")))),
            "tokens_prompt": int(round(as_number(row.get("tokens_prompt")))),
            "tokens_completion": int(round(as_number(row.get("tokens_completion")))),
            "cached_tokens": int(round(as_number(row.get("cached_tokens")))),
            "reasoning_tokens": int(round(as_number(row.get("reasoning_tokens")))),
            "usage_cache": as_number(row.get("usage_cache")),
            "avg_generation_time_ms": as_number(row.get("avg_generation_time")),
        }
        provider["tokens_total"] = provider["tokens_prompt"] + provider["tokens_completion"]
        provider["cache_hit_rate"] = (
            provider["cached_tokens"] / provider["tokens_prompt"]
            if provider["tokens_prompt"]
            else 0.0
        )
        provider["avg_usd_per_m"] = (
            provider["total_usage"] / provider["tokens_total"] * 1e6
            if provider["tokens_total"]
            else 0.0
        )
        provider_time = provider["request_count"] * provider["avg_generation_time_ms"]
        if provider["request_count"] > 0 and provider["avg_generation_time_ms"] > 0:
            provider["tokens_per_second"] = (
                provider["tokens_completion"] * 1000.0 / provider_time
            )
            timed_completion += provider["tokens_completion"]
            timed_generation_ms += provider_time
            timed_requests += provider["request_count"]
        else:
            provider["tokens_per_second"] = 0.0
        providers.append(provider)
        for key in totals:
            totals[key] += provider[key]
    providers.sort(key=lambda item: item["total_usage"], reverse=True)
    tokens_total = totals["tokens_prompt"] + totals["tokens_completion"]
    tokens_per_second = (
        timed_completion * 1000.0 / timed_generation_ms if timed_generation_ms > 0 else 0.0
    )
    avg_generation_time_ms = (
        timed_generation_ms / timed_requests if timed_requests > 0 else 0.0
    )
    rate, fx_date = get_fx_rate()
    now = time.time()
    return {
        "ok": True,
        "updated_at": now,
        "fetched_at": now,
        "server_time": (float(cached_at) / 1000.0) if cached_at else None,
        "day": window["day"],
        "date_label": window["date_label"],
        "timezone": window["timezone"],
        "cost_usd": totals["total_usage"],
        "requests": int(round(totals["request_count"])),
        "tokens_prompt": int(round(totals["tokens_prompt"])),
        "tokens_completion": int(round(totals["tokens_completion"])),
        "tokens_total": int(round(tokens_total)),
        "cached_tokens": int(round(totals["cached_tokens"])),
        "uncached_tokens": max(
            int(round(totals["tokens_prompt"] - totals["cached_tokens"])), 0
        ),
        "reasoning_tokens": int(round(totals["reasoning_tokens"])),
        "cache_hit_rate": (
            totals["cached_tokens"] / totals["tokens_prompt"]
            if totals["tokens_prompt"]
            else 0.0
        ),
        "cache_saved_usd": -totals["usage_cache"],
        "avg_usd_per_m": (
            totals["total_usage"] / tokens_total * 1e6 if tokens_total else 0.0
        ),
        "tokens_per_second": tokens_per_second,
        "avg_generation_time_ms": avg_generation_time_ms,
        "fx_rate": rate,
        "fx_date": fx_date,
        "credits_remaining_usd": credits.get("remaining_usd") if credits else None,
        "credits_topup_usd": credits.get("topup_usd") if credits else None,
        "credits_updated_at": credits.get("updated_at") if credits else None,
        "providers": providers,
        "last_error": None,
        "last_attempt": now,
    }


def friendly_error(error):
    text = str(error) or error.__class__.__name__
    lowered = text.lower()
    if "login required" in lowered or "no cookie auth" in lowered or "401" in text:
        return "OpenRouter login required: sign in at openrouter.ai in Helium"
    if "cdp not reachable" in lowered or "connection refused" in lowered:
        return "Helium CDP not reachable on {}:{}".format(CDP_HOST, CDP_PORT)
    return text


def parse_credits_page(page):
    remaining = None
    topup = None
    index = page.find("purchasedBalance")
    if index >= 0:
        match = re.match(
            r'[\\"\s:]+(-?[0-9]+(?:\.[0-9]+)?)',
            page[index + len("purchasedBalance"):],
        )
        if match:
            remaining = float(match.group(1))
    match = re.search(
        r'credits\\*":\s*\[\{[^}]*?amount\\*":\s*(-?[0-9]+(?:\.[0-9]+)?)',
        page,
    )
    if match:
        topup = float(match.group(1))
    index = page.find("userAnalytics")
    total_credits = None
    total_usage = None
    if index >= 0:
        segment = page[index:index + 800]
        usage_match = re.search(r'total_usage\\*":\s*([0-9]+(?:\.[0-9]+)?)', segment)
        credits_match = re.search(r'total_credits\\*":\s*([0-9]+(?:\.[0-9]+)?)', segment)
        if usage_match:
            total_usage = float(usage_match.group(1))
        if credits_match:
            total_credits = float(credits_match.group(1))
    if remaining is None and total_credits is not None and total_usage is not None:
        remaining = total_credits - total_usage
    if remaining is None:
        return None
    return {
        "remaining_usd": remaining,
        "topup_usd": topup,
        "total_credits_usd": total_credits,
        "total_usage_usd": total_usage,
        "updated_at": time.time(),
    }


CREDITS_EXPRESSION = (
    "(async () => {"
    "const r = await fetch('/settings/credits', {credentials: 'include'});"
    "const text = await r.text();"
    "return JSON.stringify({ok: r.ok, status: r.status, text: text});"
    "})()"
)


def get_credits_state(ws_url):
    cached = read_json_file(CREDITS_FILE)
    now = time.time()
    if isinstance(cached, dict) and cached.get("remaining_usd") is not None:
        if now - float(cached.get("updated_at") or 0) < CREDITS_TTL:
            return cached
    try:
        raw = cdp_evaluate(ws_url, CREDITS_EXPRESSION, timeout=15.0)
        if not isinstance(raw, str):
            raise OpenRouterError("OpenRouter credits page returned no data")
        parsed = json.loads(raw)
        if not parsed.get("ok"):
            raise OpenRouterError(
                "OpenRouter credits page error {}".format(parsed.get("status"))
            )
        credits = parse_credits_page(parsed.get("text") or "")
        if not credits:
            raise OpenRouterError("OpenRouter credits page did not contain a balance")
        credits["last_error"] = None
        write_json_atomic(CREDITS_FILE, credits)
        return credits
    except Exception as error:
        if isinstance(cached, dict) and cached.get("remaining_usd") is not None:
            result = dict(cached)
            result["last_error"] = str(error)
            return result
        return {
            "remaining_usd": None,
            "topup_usd": None,
            "total_credits_usd": None,
            "total_usage_usd": None,
            "updated_at": None,
            "last_error": str(error),
        }


def fetch_state(day=None):
    window = day_window(day) if day is not None else local_day_window()
    tab, created = acquire_dedicated_tab()
    ws_url = tab.get("webSocketDebuggerUrl")
    if not ws_url:
        raise OpenRouterError("OpenRouter tab has no WebSocket URL")
    credits = get_credits_state(ws_url)
    expression = build_query_expression(window)
    attempts = 4 if created else 1
    last_error = None
    for attempt in range(attempts):
        try:
            raw = cdp_evaluate(ws_url, expression)
            if not isinstance(raw, str):
                raise OpenRouterError("OpenRouter returned no data")
            parsed = json.loads(raw)
            if not parsed.get("ok"):
                status = parsed.get("status")
                body = str(parsed.get("body") or "")
                if status == 401:
                    raise OpenRouterError("OpenRouter login required")
                if status == 403:
                    raise OpenRouterError("OpenRouter denied the analytics request")
                raise OpenRouterError(
                    "OpenRouter analytics error {}: {}".format(status, body[:160])
                )
            payload = parsed.get("payload") or {}
            body = payload.get("data") or {}
            rows = body.get("data")
            if not isinstance(rows, list):
                raise OpenRouterError("OpenRouter returned an unexpected response")
            return build_state(rows, window, body.get("cachedAt"), credits)
        except OpenRouterError as error:
            last_error = error
            if not created or attempt == attempts - 1:
                break
            time.sleep(0.5)
            tab = find_dedicated_tab()
            if tab and tab.get("webSocketDebuggerUrl"):
                ws_url = tab["webSocketDebuggerUrl"]
    raise last_error or OpenRouterError("OpenRouter query failed")


def fmt_tokens(value, decimals=2):
    value = float(value or 0)
    if value >= 1e9:
        return "{:.{d}f}B".format(value / 1e9, d=decimals)
    if value >= 1e6:
        return "{:.{d}f}M".format(value / 1e6, d=decimals)
    if value >= 1e3:
        return "{:.{d}f}k".format(value / 1e3, d=decimals)
    return "{:.0f}".format(value)


def _fmt_fixed(value, decimals, symbol):
    amount = Decimal(str(float(value or 0))).quantize(
        Decimal(1).scaleb(-decimals), rounding=ROUND_HALF_UP
    )
    return "{}{:.{d}f}".format(symbol, amount, d=decimals)


def fmt_money(value, symbol="$"):
    value = float(value or 0)
    if value == 0:
        return "{}0".format(symbol)
    if abs(value) < 0.001:
        return _fmt_fixed(value, 6, symbol)
    if abs(value) < 0.01:
        return _fmt_fixed(value, 5, symbol)
    if abs(value) < 1:
        return _fmt_fixed(value, 4, symbol)
    return _fmt_fixed(value, 2, symbol)


def fmt_avg(value, symbol="$"):
    value = float(value or 0)
    if value == 0:
        return "{}0".format(symbol)
    if abs(value) < 0.0001:
        return "{}{:.6f}".format(symbol, value)
    if abs(value) < 0.001:
        return "{}{:.5f}".format(symbol, value)
    if abs(value) < 0.01:
        return "{}{:.4f}".format(symbol, value)
    if abs(value) < 0.1:
        return "{}{:.3f}".format(symbol, value)
    return "{}{:.2f}".format(symbol, value)


def fmt_speed(value):
    value = float(value or 0)
    if value <= 0:
        return "—"
    if value >= 100:
        return "{:.0f}".format(value)
    if value >= 10:
        return "{:.1f}".format(value)
    return "{:.2f}".format(value)


def bar_payload(state, error=None):
    today = local_now().date().isoformat()
    if not state or state.get("day") != today:
        return {
            "text": "{} --".format(BAR_ICON),
            "tooltip": error or "OpenRouter usage unavailable",
            "class": "error",
        }
    rate = float(state.get("fx_rate") or 0) or None
    cost_usd = float(state.get("cost_usd") or 0)
    avg_usd = float(state.get("avg_usd_per_m") or 0)
    tokens_text = fmt_tokens(state.get("tokens_total"), 1)
    speed_value = float(state.get("tokens_per_second") or 0)
    speed_text = "{} tok/s".format(fmt_speed(speed_value))
    if rate:
        cost_text = "€{:.2f}".format(cost_usd * rate)
        avg_text = fmt_avg(avg_usd * rate, "€")
    else:
        cost_text = "${:.2f}".format(cost_usd)
        avg_text = fmt_avg(avg_usd, "$")
    text = "{} {} · {} · {}/M · {}".format(
        BAR_ICON, tokens_text, cost_text, avg_text, speed_text
    )
    lines = [
        "OpenRouter · Today · {}".format(state.get("date_label", "")),
        "Spend: {}".format(fmt_money(cost_usd, "$"))
        + (" (≈ €{:.4f})".format(cost_usd * rate) if rate else ""),
        "Tokens: {} (prompt {} + completion {})".format(
            tokens_text,
            fmt_tokens(state.get("tokens_prompt"), 2),
            fmt_tokens(state.get("tokens_completion"), 2),
        ),
        "Avg / 1M tokens: {}".format(fmt_avg(avg_usd, "$"))
        + (" (≈ {})".format(fmt_avg(avg_usd * rate, "€")) if rate else ""),
        "Speed: {} output (avg generation {:.2f} s)".format(
            speed_text, float(state.get("avg_generation_time_ms") or 0) / 1000.0
        ),
        "Requests: {} · cache hit {:.1f}% · cache saved {}".format(
            state.get("requests", 0),
            float(state.get("cache_hit_rate") or 0) * 100,
            fmt_money(state.get("cache_saved_usd"), "$"),
        ),
    ]
    providers = state.get("providers") or []
    if providers:
        top = max(providers, key=lambda item: float(item.get("total_usage") or 0))
        lines.append(
            "Top provider: {} — {}, {} req, {} tokens".format(
                top.get("provider"),
                fmt_money(top.get("total_usage"), "$"),
                top.get("request_count", 0),
                fmt_tokens(top.get("tokens_total"), 2),
            )
        )
    updated = datetime.fromtimestamp(float(state.get("updated_at") or 0)).strftime("%H:%M:%S")
    lines.append(
        "Updated {} {} · click for breakdown".format(
            updated, state.get("timezone", "")
        )
    )
    if error:
        lines.append("Live update failed: {}".format(error))
        lines.append("Showing cached data from {}".format(updated))
    age = time.time() - float(state.get("updated_at") or 0)
    css_class = ""
    if error:
        css_class = "error" if age > 120 else "stale"
    return {"text": text, "tooltip": "\n".join(lines), "class": css_class}


def bar_main():
    cached = load_state()
    today = local_now().date().isoformat()
    state = None
    error = None
    try:
        fresh = fetch_state()
        save_state(fresh)
        state = fresh
    except Exception as exc:
        error = friendly_error(exc)
        if cached and cached.get("day") == today:
            cached = dict(cached)
            cached["last_error"] = error
            cached["last_attempt"] = time.time()
            save_state(cached)
            state = cached
    payload = bar_payload(state, error)
    print(json.dumps(payload, ensure_ascii=False))
    return 0


def fetch_main():
    try:
        state = fetch_state()
        save_state(state)
        print(json.dumps(state, indent=2, ensure_ascii=False))
        return 0
    except Exception as exc:
        print(json.dumps({"ok": False, "error": friendly_error(exc)}, indent=2))
        return 1


def main(argv):
    command = argv[1] if len(argv) > 1 else "bar"
    if command == "bar":
        return bar_main()
    if command == "fetch":
        return fetch_main()
    print("usage: {} [bar|fetch]".format(argv[0]), file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
