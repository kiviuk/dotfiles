#!/usr/bin/env python3
"""Save each URL in a list as a full-page PNG with headless Helium."""

import argparse
import base64
import json
import math
import os
import signal
import socket
import subprocess
import sys
import time
import urllib.parse

from lib.cdp_transport import (
    CDP,
    HELIUM_BIN,
    LOG_FILE,
    PORT,
    PROFILE_DIR,
    evaluate,
    handle_signal,
    stop_process,
    wait_for_endpoint,
)

FONT_WAIT = (
    "Promise.race([document.fonts.ready, "
    "new Promise((resolve) => setTimeout(resolve, 1000))]).then(() => true)"
)


def positive_int(value):
    try:
        number = int(value)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not an integer: {value}")
    if number <= 0:
        raise argparse.ArgumentTypeError(f"must be a positive integer: {value}")
    return number


def positive_float(value):
    try:
        number = float(value)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not a number: {value}")
    if not math.isfinite(number) or number <= 0:
        raise argparse.ArgumentTypeError(f"must be a positive number: {value}")
    return number


def non_negative_float(value):
    try:
        number = float(value)
    except ValueError:
        raise argparse.ArgumentTypeError(f"not a number: {value}")
    if not math.isfinite(number) or number < 0:
        raise argparse.ArgumentTypeError(f"must be zero or positive: {value}")
    return number


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Save each URL as a full-page PNG with headless Helium."
    )
    parser.add_argument("urls", nargs="*", metavar="URL", help="URL to capture")
    parser.add_argument(
        "--url-file",
        action="append",
        default=None,
        metavar="PATH",
        help="Read URLs from a file, one per line. Use - for stdin.",
    )
    parser.add_argument(
        "--out",
        default="./screenshots",
        metavar="DIR",
        help="Output directory (default: ./screenshots)",
    )
    parser.add_argument(
        "--width",
        type=positive_int,
        default=1280,
        metavar="PX",
        help="Viewport width in pixels (default: 1280)",
    )
    parser.add_argument(
        "--height",
        type=positive_int,
        default=720,
        metavar="PX",
        help="Viewport height in pixels (default: 720)",
    )
    parser.add_argument(
        "--viewport-only",
        action="store_true",
        help="Capture only the viewport, not the full page",
    )
    parser.add_argument(
        "--settle",
        type=non_negative_float,
        default=1.5,
        metavar="SECONDS",
        help="Wait after page load in seconds (default: 1.5)",
    )
    parser.add_argument(
        "--max-height",
        type=positive_int,
        default=16384,
        metavar="PX",
        help="Maximum capture height in CSS pixels (default: 16384)",
    )
    parser.add_argument(
        "--timeout",
        type=positive_float,
        default=30.0,
        metavar="SECONDS",
        help="Page timeout in seconds (default: 30)",
    )
    parser.add_argument(
        "--scale",
        type=positive_float,
        default=1.0,
        metavar="FACTOR",
        help="Output scale factor (default: 1)",
    )
    args = parser.parse_args(argv)
    if not args.urls and not args.url_file:
        parser.error("give at least one URL or --url-file")
    return args


def read_urls(args):
    urls = []
    for raw in args.urls:
        url = raw.strip()
        if url:
            urls.append(url)
    for path in args.url_file or []:
        if path == "-":
            lines = sys.stdin.read().splitlines()
        else:
            with open(path, "r", encoding="utf-8") as handle:
                lines = handle.read().splitlines()
        for line in lines:
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            urls.append(line)
    return urls


def is_allowed_url(url):
    parsed = urllib.parse.urlparse(url)
    return parsed.scheme in ("http", "https") and bool(parsed.netloc)


def output_name(index, url):
    parsed = urllib.parse.urlparse(url)
    host = parsed.hostname or "site"
    if host.startswith("www."):
        host = host[4:]
    base = host + (parsed.path or "")
    chars = []
    for char in base:
        if char.isascii() and char.isalnum():
            chars.append(char.lower())
        else:
            chars.append("-")
    slug = "".join(chars)
    while "--" in slug:
        slug = slug.replace("--", "-")
    slug = slug.strip("-")[:80].rstrip("-") or "site"
    return f"{index:03d}-{slug}.png"


def start_browser():
    os.makedirs(PROFILE_DIR, exist_ok=True)
    env = os.environ.copy()
    env.pop("WAYLAND_DISPLAY", None)
    env["XDG_RUNTIME_DIR"] = "/run/user/1000"
    with open(LOG_FILE, "ab") as log:
        return subprocess.Popen(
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


def capture_url(cdp, url, index, args):
    target_id = None
    try:
        target_id = cdp.call("Target.createTarget", {"url": "about:blank"})[
            "targetId"
        ]
        session_id = cdp.call(
            "Target.attachToTarget", {"targetId": target_id, "flatten": True}
        )["sessionId"]
        cdp.call("Page.enable", {}, session_id)
        cdp.call(
            "Emulation.setDeviceMetricsOverride",
            {
                "width": args.width,
                "height": args.height,
                "deviceScaleFactor": 1,
                "mobile": False,
            },
            session_id,
        )
        try:
            cdp.call("Emulation.setScrollbarsHidden", {"hidden": True}, session_id)
        except RuntimeError:
            pass
        nav = cdp.call("Page.navigate", {"url": url}, session_id)
        if nav.get("errorText"):
            raise RuntimeError(f"Navigation failed: {nav['errorText']}")
        try:
            cdp.wait_event("Page.loadEventFired", session_id)
        except (socket.timeout, TimeoutError):
            pass
        if args.settle > 0:
            time.sleep(args.settle)
        try:
            evaluate(cdp, session_id, FONT_WAIT)
        except Exception:
            pass
        if args.viewport_only:
            css_width = args.width
            css_height = args.height
        else:
            metrics = cdp.call("Page.getLayoutMetrics", {}, session_id)
            size = (
                metrics.get("cssContentSize")
                or metrics.get("contentSize")
                or {}
            )
            css_width = max(args.width, math.ceil(size.get("width") or 0))
            css_height = max(args.height, math.ceil(size.get("height") or 0))
            css_height = min(css_height, args.max_height)
        clip = {
            "x": 0,
            "y": 0,
            "width": css_width,
            "height": css_height,
            "scale": args.scale,
        }
        params = {"format": "png", "clip": clip}
        if not args.viewport_only:
            params["captureBeyondViewport"] = True
        shot = cdp.call("Page.captureScreenshot", params, session_id)
        data = shot.get("data")
        if not data:
            raise RuntimeError("Page.captureScreenshot returned no data")
        png = base64.b64decode(data)
        path = os.path.join(args.out, output_name(index, url))
        with open(path, "wb") as handle:
            handle.write(png)
        return {
            "index": index,
            "url": url,
            "file": path,
            "width": int(round(css_width * args.scale)),
            "height": int(round(css_height * args.scale)),
            "status": "ok",
            "error": None,
        }
    finally:
        if target_id:
            try:
                cdp.call("Target.closeTarget", {"targetId": target_id})
            except Exception:
                pass


def write_record(handle, record):
    line = json.dumps(record, ensure_ascii=False)
    handle.write(line + "\n")
    handle.flush()
    print(line, flush=True)


def main(argv=None):
    args = parse_args(sys.argv[1:] if argv is None else argv)
    try:
        urls = read_urls(args)
    except OSError as exc:
        print(f"Error: cannot read URL file: {exc}", file=sys.stderr)
        return 1
    if not urls:
        print("Error: no URLs to capture", file=sys.stderr)
        return 1
    try:
        os.makedirs(args.out, exist_ok=True)
    except OSError as exc:
        print(
            f"Error: cannot create output directory {args.out}: {exc}",
            file=sys.stderr,
        )
        return 1
    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)
    proc = None
    cdp = None
    errors = 0
    index_path = os.path.join(args.out, "index.jsonl")
    try:
        with open(index_path, "w", encoding="utf-8") as index_handle:
            for index, url in enumerate(urls, start=1):
                if not is_allowed_url(url):
                    record = {
                        "index": index,
                        "url": url,
                        "file": None,
                        "width": None,
                        "height": None,
                        "status": "error",
                        "error": "URL must use http or https",
                    }
                    write_record(index_handle, record)
                    errors += 1
                    continue
                if cdp is None:
                    try:
                        proc = start_browser()
                        ws_url = wait_for_endpoint(PORT, proc)
                        cdp = CDP(ws_url, timeout=args.timeout)
                    except Exception as exc:
                        print(
                            f"Error: cannot start Helium: {exc}",
                            file=sys.stderr,
                        )
                        return 1
                try:
                    record = capture_url(cdp, url, index, args)
                except Exception as exc:
                    record = {
                        "index": index,
                        "url": url,
                        "file": None,
                        "width": None,
                        "height": None,
                        "status": "error",
                        "error": str(exc),
                    }
                    errors += 1
                write_record(index_handle, record)
    finally:
        if cdp is not None:
            try:
                cdp.ws.close()
            except Exception:
                pass
        stop_process(proc)
    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())
