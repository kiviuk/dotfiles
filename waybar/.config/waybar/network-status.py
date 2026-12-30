#!/usr/bin/python3
"""Waybar network status with the public IP in the tooltip."""

import ipaddress
import json
import os
import subprocess
import time
from pathlib import Path

ICON_WIFI = ""
ICON_ETHERNET = "󰌘"
ICON_OFFLINE = "󰤭"
PUBLIC_IP_URL = "https://api.ipify.org"
PUBLIC_IP_TTL = 30
CACHE_PATH = (
    Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    / "waybar-network-public-ip.json"
)


def run_command(command, timeout=5):
    try:
        return subprocess.run(
            command,
            text=True,
            capture_output=True,
            timeout=timeout,
        )
    except (OSError, subprocess.SubprocessError):
        return None


def valid_ipv4(value):
    if not isinstance(value, str):
        return False
    try:
        ipaddress.IPv4Address(value)
    except ipaddress.AddressValueError:
        return False
    return True


def fetch_public_ip():
    result = run_command(
        ["curl", "-4", "-fsS", "--max-time", "3", PUBLIC_IP_URL],
        timeout=5,
    )
    if result is None or result.returncode != 0:
        return None
    candidate = result.stdout.strip()
    return candidate if valid_ipv4(candidate) else None


def read_public_ip_cache():
    try:
        data = json.loads(CACHE_PATH.read_text(encoding="utf-8"))
        cached_ip = data.get("ip")
        cached_at = float(data.get("timestamp", 0))
    except (OSError, ValueError, TypeError, AttributeError):
        return None, 0.0
    if not valid_ipv4(cached_ip):
        return None, 0.0
    return cached_ip, cached_at


def get_public_ip(now=None):
    now = time.time() if now is None else now
    cached_ip, cached_at = read_public_ip_cache()
    if cached_ip and now - cached_at < PUBLIC_IP_TTL:
        return cached_ip

    fresh_ip = fetch_public_ip()
    if fresh_ip:
        try:
            CACHE_PATH.parent.mkdir(parents=True, exist_ok=True)
            CACHE_PATH.write_text(
                json.dumps({"ip": fresh_ip, "timestamp": now}),
                encoding="utf-8",
            )
        except OSError:
            pass
        return fresh_ip
    return cached_ip


def command_json(command):
    result = run_command(command, timeout=3)
    if result is None or result.returncode != 0:
        return None
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError:
        return None


def get_default_route():
    routes = command_json(["ip", "-j", "route", "show", "default"])
    if not isinstance(routes, list):
        return None
    routes = [
        route
        for route in routes
        if isinstance(route, dict) and route.get("dev")
    ]
    if not routes:
        return None
    return min(
        routes,
        key=lambda route: int(route.get("metric") or (1 << 31)),
    )


def get_ipv4_address(ifname):
    data = command_json(["ip", "-j", "addr", "show", "dev", ifname])
    if not isinstance(data, list):
        return None
    for link in data:
        if not isinstance(link, dict):
            continue
        for address in link.get("addr_info", []):
            if address.get("family") != "inet" or not address.get("local"):
                continue
            local = address["local"]
            prefix = address.get("prefixlen")
            return f"{local}/{prefix}" if prefix is not None else local
    return None


def is_wifi_interface(ifname):
    return os.path.isdir(f"/sys/class/net/{ifname}/wireless")


def split_nmcli_line(line):
    parts = []
    current = []
    escaped = False
    for char in line:
        if escaped:
            current.append(char)
            escaped = False
        elif char == "\\":
            escaped = True
        elif char == ":":
            parts.append("".join(current))
            current = []
        else:
            current.append(char)
    if escaped:
        current.append("\\")
    parts.append("".join(current))
    return parts


def get_wifi_details():
    result = run_command(
        ["nmcli", "-t", "-f", "IN-USE,SSID,SIGNAL", "dev", "wifi"],
        timeout=4,
    )
    if result is None or result.returncode != 0:
        return None, None
    for line in result.stdout.splitlines():
        parts = split_nmcli_line(line)
        if len(parts) >= 3 and parts[0].strip() == "*":
            return parts[1].strip() or None, parts[2].strip() or None
    return None, None


def build_connected_payload(ifname, address, gateway, wifi_details, public_ip):
    is_wifi = wifi_details is not None
    lines = []
    if is_wifi:
        ssid, signal = wifi_details
        if ssid and signal:
            lines.append(f"{ssid} ({signal}%)")
        elif ssid:
            lines.append(ssid)
    lines.append(f"{ifname}: {address}")
    if gateway:
        lines.append(f"Gateway: {gateway}")
    lines.append("Public IP: " + (public_ip or "unavailable"))
    return {
        "text": ICON_WIFI if is_wifi else ICON_ETHERNET,
        "tooltip": "\n".join(lines),
        "class": "wifi" if is_wifi else "ethernet",
    }


def disconnected_payload():
    return {
        "text": ICON_OFFLINE,
        "tooltip": "Offline " + ICON_OFFLINE,
        "class": "disconnected",
    }


def build_payload():
    route = get_default_route()
    if route is None:
        return disconnected_payload()

    ifname = route.get("dev")
    address = get_ipv4_address(ifname) if ifname else None
    if not address and ifname:
        address = route.get("prefsrc")
    if not ifname or not address:
        return disconnected_payload()

    if is_wifi_interface(ifname):
        wifi_details = get_wifi_details()
    else:
        wifi_details = None
    return build_connected_payload(
        ifname,
        address,
        route.get("gateway"),
        wifi_details,
        get_public_ip(),
    )


def main():
    print(json.dumps(build_payload(), ensure_ascii=False))


if __name__ == "__main__":
    main()
