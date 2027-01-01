#!/usr/bin/env python3
"""Audio hub: one window for Bluetooth headsets, output/input devices, and profiles."""

import fcntl
import json
import os
import re
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GtkLayerShell", "0.1")

from gi.repository import Gdk, GLib, Gtk, GtkLayerShell  # noqa: E402

CACHE_DIR = os.path.join(
    os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"),
    "waybar-audio",
)
LOCK_FILE = os.path.join(CACHE_DIR, "audio-hub.lock")
PID_FILE = os.path.join(os.environ.get("XDG_RUNTIME_DIR") or "/tmp", "audio-hub.pid")
CARD_WIDTH = 420
REFRESH_MS = 2000
HIDDEN_OUTPUT_PATTERNS = (
    "ga106 high definition audio controller",
)


def run(cmd, timeout=6):
    try:
        done = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except Exception:
        return ""
    return done.stdout


def pactl_json(*args):
    try:
        return json.loads(run(["pactl", "-f", "json", *args]))
    except Exception:
        return []



def open_pavucontrol():
    try:
        clients = json.loads(run(["hyprctl", "-j", "clients"]))
    except Exception:
        clients = []
    for client in clients:
        if (client.get("class") or "").lower() == "pavucontrol":
            run(["hyprctl", "dispatch", "focuswindow", f"address:{client['address']}"])
            return
    try:
        done = subprocess.run(["pgrep", "-x", "pavucontrol"], capture_output=True, text=True)
        for pid in done.stdout.split():
            try:
                os.kill(int(pid), 15)
            except Exception:
                pass
    except Exception:
        pass
    subprocess.Popen(["pavucontrol"])

def volume_percent(item):
    for channel in (item.get("volume") or {}).values():
        raw = channel.get("value_percent") or ""
        if raw.endswith("%"):
            try:
                return int(round(float(raw[:-1])))
            except ValueError:
                pass
    return 0


def active_window_address():
    try:
        done = subprocess.run(
            ["hyprctl", "-j", "activewindow"], capture_output=True, text=True, timeout=2
        )
        return json.loads(done.stdout).get("address", "")
    except Exception:
        return ""


def busctl_get(path, iface, name):
    out = run(["busctl", "--system", "get-property", "org.bluez", path, iface, name]).strip()
    if not out:
        return None
    parts = out.split(" ", 1)
    value = parts[1] if len(parts) > 1 else ""
    if value.startswith('"') and value.endswith('"'):
        value = value[1:-1]
    return value


def bluetooth_audio_devices():
    tree = run(["busctl", "--system", "tree", "org.bluez"])
    devices = []
    for path in sorted(set(re.findall(r"/org/bluez/hci\d+/dev_[0-9A-Za-z_]+", tree))):
        mac = path.rsplit("dev_", 1)[1].replace("_", ":")
        name = busctl_get(path, "org.bluez.Device1", "Alias") or mac
        icon = (busctl_get(path, "org.bluez.Device1", "Icon") or "").lower()
        if not any(word in icon for word in ("audio", "headset", "headphone")):
            continue
        battery = busctl_get(path, "org.bluez.Battery1", "Percentage")
        devices.append(
            {
                "mac": mac,
                "name": name,
                "connected": busctl_get(path, "org.bluez.Device1", "Connected") == "true",
                "battery": int(battery) if battery and battery.isdigit() else None,
                "card": "bluez_card." + mac.replace(":", "_"),
            }
        )
    devices.sort(key=lambda d: (not d["connected"], d["name"].lower()))
    return devices


class AudioHub(Gtk.Box):
    def __init__(self):
        super().__init__(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.get_style_context().add_class("card")
        self._popup_open = False
        self._volume_timer = None
        self._pending_volume = None

        header = Gtk.Box(spacing=6)
        title = Gtk.Label(label="Audio", xalign=0)
        title.get_style_context().add_class("title")
        header.pack_start(title, True, True, 0)

        self.body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        self.pack_start(header, False, False, 0)
        self.pack_start(self.body, True, True, 0)

        self.refresh()
        GLib.timeout_add(REFRESH_MS, self._tick)

    # ---------- data refresh ----------

    def _tick(self):
        if self._popup_open or self._pointer_down():
            return True
        self.refresh()
        return True

    def _pointer_down(self):
        window = self.get_window()
        if window is None:
            return False
        seat = Gdk.Display.get_default().get_default_seat()
        pointer = seat.get_pointer() if seat else None
        if pointer is None:
            return False
        try:
            mask, _, _ = pointer.get_state(window)
        except Exception:
            return False
        return bool(mask & Gdk.ModifierType.BUTTON1_MASK)

    def refresh(self):
        sinks = pactl_json("list", "sinks")
        sources = pactl_json("list", "sources")
        cards = pactl_json("list", "cards")
        default_sink = run(["pactl", "get-default-sink"]).strip()
        default_source = run(["pactl", "get-default-source"]).strip()
        devices = bluetooth_audio_devices()
        cards_by_name = {c.get("name"): c for c in cards}
        self._build(devices, sinks, sources, cards_by_name, default_sink, default_source)

    def _build(self, devices, sinks, sources, cards, default_sink, default_source):
        for child in self.body.get_children():
            child.destroy()

        if devices:
            self._section("HEADSET")
            for dev in devices:
                self.body.pack_start(self._bt_block(dev, cards.get(dev["card"])), False, False, 0)
            self._divider()

        self._section("OUTPUT")
        for sink in sinks:
            haystack = f"{sink.get('name', '')} {sink.get('description', '')}".lower()
            if any(pattern in haystack for pattern in HIDDEN_OUTPUT_PATTERNS):
                continue
            self.body.pack_start(
                self._device_block("sink", sink, sink["name"] == default_sink), False, False, 0
            )

        self._section("INPUT")
        for source in sources:
            if source["name"].endswith(".monitor"):
                continue
            self.body.pack_start(
                self._device_block("source", source, source["name"] == default_source),
                False,
                False,
                0,
            )

        tools = Gtk.Box(spacing=6, homogeneous=True)
        for label, action in (
            ("Open pavucontrol", open_pavucontrol),
            (
                "Bluetooth manager",
                lambda: subprocess.Popen(
                    ["env", "GTK_THEME=BluemanThunar", "/usr/bin/blueman-manager"]
                ),
            ),
        ):
            button = Gtk.Button(label=label)
            button.get_style_context().add_class("mini")
            button.connect("clicked", lambda _b, action=action: action())
            tools.pack_start(button, True, True, 0)
        self.body.pack_start(tools, False, False, 4)
        self.body.show_all()

    def _section(self, text):
        label = Gtk.Label(label=text, xalign=0)
        label.get_style_context().add_class("section")
        self.body.pack_start(label, False, False, 2)

    def _divider(self):
        divider = Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL)
        divider.get_style_context().add_class("section-divider")
        divider.set_margin_top(10)
        divider.set_margin_bottom(10)
        self.body.pack_start(divider, False, False, 0)

    # ---------- widgets ----------

    def _bt_block(self, dev, card):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
        box.get_style_context().add_class("block")
        box.set_margin_top(2)
        box.set_margin_bottom(8)

        top = Gtk.Box(spacing=6)
        icon = Gtk.Label(label="󰋋")
        icon.get_style_context().add_class("icon")
        if not dev["connected"]:
            icon.get_style_context().add_class("disconnected")
        top.pack_start(icon, False, False, 0)

        text = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        name_label = Gtk.Label(label=dev["name"], xalign=0)
        if not dev["connected"]:
            name_label.get_style_context().add_class("disconnected")
        text.pack_start(name_label, False, False, 0)

        if dev["connected"]:
            status = "connected"
            if dev["battery"] is not None:
                status += f" · {dev['battery']}%"
        else:
            status = "not connected"
        status_label = Gtk.Label(label=status, xalign=0)
        status_label.get_style_context().add_class("connected" if dev["connected"] else "dim")
        if not dev["connected"]:
            status_label.get_style_context().add_class("disconnected")
        text.pack_start(status_label, False, False, 0)
        top.pack_start(text, True, True, 0)

        button = Gtk.Button(label="Disconnect" if dev["connected"] else "Connect")
        button.get_style_context().add_class("mini")
        button.set_size_request(92, -1)
        button.connect("clicked", self._on_bt_toggle, dev)
        top.pack_end(button, False, False, 0)
        box.pack_start(top, False, False, 0)

        if dev["connected"] and card:
            profiles = card.get("profiles") or {}
            combo = Gtk.ComboBoxText()
            for pid, info in sorted(
                profiles.items(), key=lambda kv: (-int(kv[1].get("priority") or 0), kv[0])
            ):
                if info.get("available") is False:
                    continue
                combo.append(pid, info.get("description", pid))
            active = card.get("active_profile")
            if active:
                combo.set_active_id(active)
            combo.connect("changed", self._on_profile_changed, dev["card"])
            combo.connect("notify::popup-shown", self._on_popup_shown)

            profile_row = Gtk.Box(spacing=6)
            profile_row.set_margin_start(28)
            profile_row.set_margin_top(4)
            profile_label = Gtk.Label(label="Profile")
            profile_label.get_style_context().add_class("dim")
            profile_row.pack_start(profile_label, False, False, 0)
            profile_row.pack_start(combo, True, True, 0)
            box.pack_start(profile_row, False, False, 0)

        return box

    def _device_block(self, kind, item, is_default):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        box.get_style_context().add_class("block")

        top = Gtk.Box(spacing=6)
        name = item.get("description") or item["name"]
        use = Gtk.Button()
        use.set_relief(Gtk.ReliefStyle.NONE)
        use.set_label(("● " if is_default else "○ ") + name)
        use.get_child().set_xalign(0.0)
        if is_default:
            use.get_style_context().add_class("default")
        use.set_tooltip_text("Use as default")
        use.connect("clicked", self._set_default_device, kind, item["name"])
        top.pack_start(use, True, True, 0)

        pct = volume_percent(item)
        pct_label = Gtk.Label(label=f"{pct}%", xalign=1)
        pct_label.set_size_request(44, -1)
        top.pack_end(pct_label, False, False, 0)

        mute = Gtk.Button(label="muted" if item.get("mute") else "mute")
        mute.get_style_context().add_class("mini")
        mute.set_size_request(56, -1)
        if item.get("mute"):
            mute.get_style_context().add_class("active")
        mute.connect("clicked", self._toggle_mute, kind, item["name"])
        top.pack_end(mute, False, False, 0)

        box.pack_start(top, False, False, 0)

        top_pct = 150 if kind == "source" else 100
        scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, top_pct, 5)
        scale.set_value(pct)
        scale.set_draw_value(False)
        scale.connect("value-changed", self._on_volume_changed, kind, item["name"], pct_label)
        box.pack_start(scale, False, False, 0)
        return box

    # ---------- actions ----------

    def _on_bt_toggle(self, _button, dev):
        action = "disconnect" if dev["connected"] else "connect"
        subprocess.Popen(
            ["bluetoothctl", action, dev["mac"]],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        GLib.timeout_add(1800, self._delayed_refresh)

    def _on_profile_changed(self, combo, card_name):
        profile = combo.get_active_id()
        if not profile:
            return
        run(["pactl", "set-card-profile", card_name, profile])
        GLib.timeout_add(900, self._delayed_refresh)

    def _on_popup_shown(self, combo, _param):
        self._popup_open = bool(combo.get_property("popup-shown"))

    def _set_default_device(self, _button, kind, name):
        verb = "set-default-sink" if kind == "sink" else "set-default-source"
        run(["pactl", verb, name])
        self.refresh()

    def _toggle_mute(self, _button, kind, name):
        verb = "set-sink-mute" if kind == "sink" else "set-source-mute"
        run(["pactl", verb, name, "toggle"])
        self.refresh()

    def _on_volume_changed(self, scale, kind, name, label):
        pct = int(round(scale.get_value()))
        label.set_text(f"{pct}%")
        self._pending_volume = (kind, name, pct)
        if self._volume_timer is None:
            self._volume_timer = GLib.timeout_add(90, self._flush_volume)

    def _flush_volume(self):
        self._volume_timer = None
        pending = self._pending_volume
        self._pending_volume = None
        if pending:
            kind, name, pct = pending
            verb = "set-sink-volume" if kind == "sink" else "set-source-volume"
            run(["pactl", verb, name, f"{pct}%"])
        return False

    def _delayed_refresh(self):
        self.refresh()
        return False


def main():
    os.makedirs(CACHE_DIR, exist_ok=True)
    lock_handle = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock_handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    try:
        with open(PID_FILE, "w") as handle:
            handle.write(str(os.getpid()))
    except OSError:
        pass

    display = Gdk.Display.get_default()
    pointer_monitor = None
    try:
        seat = display.get_default_seat()
        pointer = seat.get_pointer() if seat else None
        if pointer:
            _, x, y = pointer.get_position()
            pointer_monitor = display.get_monitor_at_point(x, y)
    except Exception:
        pointer_monitor = None

    def quit_window(*_args):
        Gtk.main_quit()
        return True

    hub = AudioHub()

    css = Gtk.CssProvider()
    css.load_from_data(
        b"window { background-color: transparent; }\n"
        b"box.card { background-color: #1e1e2e; border: 1px solid #89b4fa; border-radius: 6px; padding: 10px 12px; }\n"
        b"label { color: #cdd6f4; font-family: 'JetBrainsMono Nerd Font', monospace; font-size: 13px; }\n"
        b"label.title { color: #89b4fa; font-size: 15px; }\n"
        b"label.section { color: #89b4fa; font-size: 11px; }\n"
        b"separator.section-divider { background-color: #313244; min-height: 1px; border: none; }\n"
        b"label.dim { color: #a6adc8; font-size: 11px; }\n"
        b"label.connected { color: #a6e3a1; font-size: 11px; }\n"
        b"label.disconnected { color: #6c7086; }\n"
        b"label.icon { color: #89b4fa; font-size: 16px; }\n"
        b"label.icon.disconnected { color: #6c7086; }\n"
        b"button { background: #313244; color: #cdd6f4; border: 1px solid #45475a; border-radius: 4px; padding: 2px 8px; }\n"
        b"button.mini { font-size: 11px; padding: 1px 6px; }\n"
        b"button.mini.active { background: #f38ba8; color: #1e1e2e; }\n"
        b"button.default { color: #a6e3a1; font-weight: bold; }\n"
        b"scale trough { min-height: 6px; background: #45475a; }\n"
        b"scale highlight { background: #89b4fa; }\n"
        b"combobox button { font-size: 11px; }\n"
    )
    Gtk.StyleContext.add_provider_for_screen(
        Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )

    window = Gtk.Window()
    window.set_title("Audio")
    window.set_decorated(False)
    window.set_resizable(False)
    window.set_skip_taskbar_hint(True)
    window.set_skip_pager_hint(True)

    screen = window.get_screen()
    rgba = screen.get_rgba_visual()
    if rgba:
        window.set_visual(rgba)
    window.set_app_paintable(True)

    GtkLayerShell.init_for_window(window)
    if pointer_monitor:
        GtkLayerShell.set_monitor(window, pointer_monitor)
    GtkLayerShell.set_namespace(window, "audio-hub")
    GtkLayerShell.set_layer(window, GtkLayerShell.Layer.OVERLAY)
    # Full-screen transparent overlay like the weather popup. It catches a
    # click outside the card and closes. Keyboard mode is NONE, so typing still
    # goes to the focused application while the popup is open.
    GtkLayerShell.set_exclusive_zone(window, -1)
    for edge in (
        GtkLayerShell.Edge.TOP,
        GtkLayerShell.Edge.BOTTOM,
        GtkLayerShell.Edge.LEFT,
        GtkLayerShell.Edge.RIGHT,
    ):
        GtkLayerShell.set_anchor(window, edge, True)
        GtkLayerShell.set_margin(window, edge, 0)
    GtkLayerShell.set_keyboard_mode(window, GtkLayerShell.KeyboardMode.NONE)

    overlay = Gtk.Overlay()
    hub.set_halign(Gtk.Align.END)
    hub.set_valign(Gtk.Align.START)
    hub.set_size_request(CARD_WIDTH, -1)
    hub.set_margin_top(27)
    hub.set_margin_end(4)
    hub.connect("button-press-event", lambda *_: True)
    overlay.add(hub)
    overlay.connect("button-press-event", quit_window)
    window.add(overlay)

    window.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.KEY_PRESS_MASK)
    # A click on the empty area of the overlay goes to the toplevel window, not
    # to the overlay widget, so both must close the popup.
    window.connect("button-press-event", quit_window)
    window.connect(
        "key-press-event",
        lambda _widget, event: Gtk.main_quit() if event.keyval == Gdk.KEY_Escape else False,
    )
    window.connect("destroy", Gtk.main_quit)

    window.show_all()
    window.present()

    # Close when the user clicks another window: Hyprland changes the active
    # window and this panel is not one, so the address no longer matches.
    initial_focus = active_window_address()

    def watch_focus():
        if active_window_address() != initial_focus:
            Gtk.main_quit()
            return False
        return True

    GLib.timeout_add(400, watch_focus)
    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
