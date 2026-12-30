#!/usr/bin/env python3
"""Central double-tap keyboard gesture daemon.

Add a new double-tap gesture in DOUBLE_TAP_BINDINGS. Each entry defines raw
evdev keycodes and the command to run after two presses within the timeout.

The RT80 gets altwin:swap_lalt_lwin from Hyprland, so its physical Alt key is
the Command key. Its raw evdev keycode is KEY_LEFTALT (56). On other keyboards
the Command key sends KEY_LEFTMETA (125). The daemon reads /dev/input directly
and rescans devices so hot-plugged keyboards work without a restart.
"""

import fcntl
import os
import re
import select
import struct
import subprocess
import time

KEY_RIGHTSHIFT = 54
KEY_LEFTALT = 56
KEY_LEFTMETA = 125
EV_KEY = 1
DOUBLE_TAP_SECONDS = 0.4
RESCAN_SECONDS = 1.0
EVENT = struct.Struct("qqHHi")
LOCK_PATH = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "hypr-double-tap.lock")

# Central double-tap configuration.
# keycodes: raw evdev keycodes for keyboards without an override.
# keycodes_by_device: raw evdev keycodes for named keyboards.
# command: command to run when the double tap completes.
DOUBLE_TAP_BINDINGS = [
    {
        "name": "screenshot",
        "keycodes": (KEY_RIGHTSHIFT,),
        "command": [
            "flock",
            "-n",
            "-o",
            "/tmp/hypr-screenshot.lock",
            "/home/mobe/.local/bin/hypr-screenshot-preserve",
        ],
    },
    {
        "name": "ctrl_s",
        "keycodes": (KEY_LEFTMETA,),
        "keycodes_by_device": {
            "RT80 5.0 Keyboard": (KEY_LEFTALT,),
        },
        # Release Ctrl explicitly so the modifier state does not remain stuck.
        "command": ["wtype", "-M", "ctrl", "-k", "s", "-m", "ctrl"],
    },
]


def keyboard_devices():
    """Return {event path: device name} for devices with a kbd handler."""
    devices = {}
    try:
        with open("/proc/bus/input/devices") as f:
            text = f.read()
    except OSError:
        return devices
    for block in text.split("\n\n"):
        name_match = re.search(r'^N: Name="(.*)"', block, re.M)
        handlers = re.search(r"^H: Handlers=(.*)", block, re.M)
        if not name_match or not handlers:
            continue
        if "kbd" not in handlers.group(1).split():
            continue
        for node in re.findall(r"(event\d+)", handlers.group(1)):
            devices["/dev/input/" + node] = name_match.group(1)
    return devices


class DoubleTapTracker:
    def __init__(self, binding):
        self.name = binding["name"]
        self.default_keycodes = tuple(binding.get("keycodes", ()))
        self.keycodes_by_device = {
            name: tuple(keycodes)
            for name, keycodes in binding.get("keycodes_by_device", {}).items()
        }
        self.command = binding["command"]
        self.double_tap_seconds = binding.get("seconds", DOUBLE_TAP_SECONDS)
        self.last_press = 0.0
        self.armed = False

    def keycodes_for(self, device_name):
        return self.keycodes_by_device.get(device_name, self.default_keycodes)

    def reset(self):
        self.last_press = 0.0
        self.armed = False

    def feed(self, ev_type, code, value, device_name, now):
        if ev_type != EV_KEY:
            return False
        if code not in self.keycodes_for(device_name):
            if value == 1:
                self.reset()
            return False
        if value == 1:
            if self.last_press and now - self.last_press <= self.double_tap_seconds:
                self.armed = True
                self.last_press = 0.0
            else:
                self.last_press = now
        elif value == 0 and self.armed:
            self.armed = False
            self.last_press = 0.0
            return True
        return False


def acquire_single_instance_lock():
    fd = os.open(LOCK_PATH, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        return None
    return fd


def run_command(command, children):
    children.append(
        subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
    )


def main():
    lock_fd = acquire_single_instance_lock()
    if lock_fd is None:
        return

    trackers = [DoubleTapTracker(binding) for binding in DOUBLE_TAP_BINDINGS]
    open_devices = {}  # fd -> (path, name)
    children = []
    next_scan = 0.0

    while True:
        now = time.monotonic()
        if now >= next_scan:
            next_scan = now + RESCAN_SECONDS
            current = keyboard_devices()
            for fd, (path, name) in list(open_devices.items()):
                if current.get(path) != name:
                    try:
                        os.close(fd)
                    except OSError:
                        pass
                    del open_devices[fd]
                    for tracker in trackers:
                        tracker.reset()
            open_paths = {path for path, _name in open_devices.values()}
            for path, name in current.items():
                if path in open_paths:
                    continue
                try:
                    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
                except OSError:
                    continue
                open_devices[fd] = (path, name)

        fds = list(open_devices)
        if not fds:
            time.sleep(RESCAN_SECONDS)
            continue

        ready, _, _ = select.select(fds, [], [], RESCAN_SECONDS)
        for fd in ready:
            entry = open_devices.get(fd)
            if not entry:
                continue
            _path, name = entry
            try:
                data = os.read(fd, EVENT.size * 64)
            except BlockingIOError:
                continue
            except OSError:
                os.close(fd)
                del open_devices[fd]
                for tracker in trackers:
                    tracker.reset()
                continue
            for offset in range(0, len(data) - EVENT.size + 1, EVENT.size):
                _, _, ev_type, code, value = EVENT.unpack_from(data, offset)
                event_now = time.monotonic()
                for tracker in trackers:
                    if tracker.feed(ev_type, code, value, name, event_now):
                        run_command(tracker.command, children)

        children[:] = [child for child in children if child.poll() is None]


if __name__ == "__main__":
    main()
