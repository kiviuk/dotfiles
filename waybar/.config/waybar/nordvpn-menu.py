#!/usr/bin/python3
"""NordVPN status and country picker for the Waybar module."""

import json
import os
import signal
import subprocess
import sys

ICON = "󰦝"
APP_NAME = "NordVPN"
PICKER_PID_FILE = os.path.join(
    os.environ.get("XDG_RUNTIME_DIR") or "/tmp",
    "waybar-nordvpn-picker.pid",
)
PICKER_BIN = "/home/mobe/.config/picker/picker"


def run_command(command, *, input_text=None, timeout=10):
    return subprocess.run(
        command,
        input=input_text,
        text=True,
        capture_output=True,
        timeout=timeout,
    )


def get_status():
    try:
        result = run_command(["nordvpn", "status"])
    except (OSError, subprocess.SubprocessError):
        return {}
    if result.returncode != 0:
        return {}
    status = {}
    for line in result.stdout.splitlines():
        key, separator, value = line.partition(":")
        if separator:
            status[key.strip()] = value.strip()
    return status


def get_countries():
    try:
        result = run_command(["nordvpn", "countries"])
    except (OSError, subprocess.SubprocessError):
        return []
    if result.returncode != 0:
        return []
    countries = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    return sorted(dict.fromkeys(countries), key=str.casefold)


def notify(body):
    try:
        run_command(
            ["notify-send", "-a", APP_NAME, APP_NAME, body],
            timeout=3,
        )
    except (OSError, subprocess.SubprocessError):
        pass


def remove_picker_pid():
    try:
        os.unlink(PICKER_PID_FILE)
    except OSError:
        pass


def terminate_picker_pid(pid):
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as handle:
            command_line = handle.read()
    except OSError:
        return False
    if b"wofi" not in command_line and b"picker/picker" not in command_line:
        return False
    try:
        os.kill(pid, signal.SIGTERM)
    except OSError:
        return False
    return True


def stop_open_picker():
    try:
        with open(PICKER_PID_FILE, encoding="utf-8") as handle:
            pid = int(handle.read().strip())
    except (OSError, ValueError):
        return False
    killed = terminate_picker_pid(pid)
    remove_picker_pid()
    return killed


def choose_country(countries):
    try:
        process = subprocess.Popen(
            [PICKER_BIN, "--provider", "vpn-countries"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
    except OSError:
        return None
    try:
        with open(PICKER_PID_FILE, "w", encoding="utf-8") as handle:
            handle.write(str(process.pid))
    except OSError:
        pass
    try:
        stdout, _stderr = process.communicate()
    except (OSError, subprocess.SubprocessError):
        try:
            process.kill()
            process.wait()
        except (OSError, subprocess.SubprocessError):
            pass
        return None
    finally:
        remove_picker_pid()
    if process.returncode != 0:
        return None
    choice = stdout.strip()
    return choice if choice in countries else None


def status_command():
    status = get_status()
    state = status.get("Status", "").lower()
    if state == "connected":
        location = ", ".join(
            value for value in (status.get("Country"), status.get("City")) if value
        )
        lines = [
            "NordVPN: Connected to " + location if location else "NordVPN: Connected"
        ]
        server = status.get("Server")
        if server:
            lines.append("Server: " + server)
        lines.append("Click: change country")
        css_class = "connected"
    elif state == "disconnected":
        lines = ["NordVPN: Disconnected", "Click: choose a country"]
        css_class = "disconnected"
    else:
        lines = ["NordVPN: Status unavailable", "Click: choose a country"]
        css_class = "error"
    print(
        json.dumps(
            {"text": ICON, "tooltip": "\n".join(lines), "class": css_class},
            ensure_ascii=False,
        )
    )


def pick_command():
    if stop_open_picker():
        return 0
    countries = get_countries()
    if not countries:
        notify("Could not read the country list.")
        return 1
    country = choose_country(countries)
    if not country:
        return 0
    notify(f"Connecting to {country}...")
    try:
        result = run_command(["nordvpn", "connect", country], timeout=60)
    except (OSError, subprocess.SubprocessError):
        notify(f"Could not connect to {country}.")
        return 1
    if result.returncode == 0:
        notify(f"Connected to {country}.")
        return 0
    output = (result.stderr or result.stdout).strip()
    detail = output.splitlines()[-1] if output else "Connection failed."
    notify(f"{country}: {detail}")
    return 1


def main(argv):
    action = argv[1] if len(argv) > 1 else "status"
    if action == "status":
        status_command()
        return 0
    if action == "pick":
        return pick_command()
    print("usage: nordvpn-menu.py [status|pick]", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
