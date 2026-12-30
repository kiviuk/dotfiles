#!/usr/bin/env python3
"""Show the weather text with a small WetterOnline WetterRadar snapshot."""

import fcntl
import json
import os
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
gi.require_version("GdkPixbuf", "2.0")

from gi.repository import Gdk, GdkPixbuf, GLib, Gtk, GtkLayerShell  # noqa: E402

CACHE_DIR = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "waybar-weather")
IMAGE = os.environ.get("WEATHER_SNAPSHOT_OUTPUT") or os.path.join(CACHE_DIR, "radar.png")
LOCK_FILE = os.path.join(CACHE_DIR, "weather-popup.lock")
WEATHER_SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "weather-snapshot.py")
MINI_WIDTH = 360
MINI_HEIGHT = 400


def pointer_monitor(display):
    try:
        seat = display.get_default_seat()
        pointer = seat.get_pointer() if seat else None
        if not pointer:
            return None
        _, x, y = pointer.get_position()
        return display.get_monitor_at_point(x, y)
    except Exception:
        return None


def monitor_key(monitor):
    geometry = monitor.get_geometry()
    return (geometry.x, geometry.y, geometry.width, geometry.height)


def weather_text():
    try:
        result = subprocess.run(
            ["/usr/bin/python3", WEATHER_SCRIPT, "--json"],
            capture_output=True,
            encoding="utf-8",
            errors="replace",
            timeout=30,
        )
        data = json.loads(result.stdout)
        return (data.get("details") or data.get("tooltip") or "").replace("\r", "\n")
    except Exception:
        return "Weather text unavailable"


def weather_widget(text):
    """Turn the plain WetterOnline tooltip text into a readable layout."""
    lines = [line.strip() for line in text.replace("\r", "\n").split("\n") if line.strip()]
    if len(lines) < 3:
        label = Gtk.Label(label=text)
        label.set_xalign(0.0)
        label.set_yalign(0.0)
        return label

    box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)

    title = Gtk.Label()
    title.set_markup("<b>{}</b>".format(GLib.markup_escape_text(lines[0].strip("─ "))))
    title.set_xalign(0.0)
    title.get_style_context().add_class("title")
    box.add(title)

    station = Gtk.Label(label=lines[1])
    station.set_xalign(0.0)
    station.set_line_wrap(True)
    station.set_max_width_chars(46)
    station.get_style_context().add_class("dim")
    box.add(station)

    cond = lines[2].split(" · ", 1)
    hero = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=10)
    cond_label = Gtk.Label(label=cond[0])
    cond_label.set_xalign(0.0)
    cond_label.get_style_context().add_class("condition")
    hero.add(cond_label)
    if len(cond) > 1:
        temp_label = Gtk.Label(label=cond[1])
        temp_label.get_style_context().add_class("temp")
        hero.add(temp_label)
    box.add(hero)
    box.add(Gtk.Separator())

    grid = Gtk.Grid(column_spacing=14, row_spacing=3)
    row = 0
    for line in lines[3:]:
        for segment in line.split(" · "):
            parts = segment.split(" ", 1)
            key = parts[0]
            value = parts[1] if len(parts) > 1 else ""
            if key == "Radar" and value.startswith("image "):
                value = value[len("image "):]
            elif key.lower() == "gusts":
                key = "Gusts"
            elif key.lower() == "loaded":
                key = "Loaded"

            key_label = Gtk.Label()
            key_label.set_markup("<b>{}</b>".format(GLib.markup_escape_text(key)))
            key_label.set_xalign(0.0)
            key_label.get_style_context().add_class("key")
            grid.attach(key_label, 0, row, 1, 1)

            value_label = Gtk.Label()
            value_label.set_markup(GLib.markup_escape_text(value))
            value_label.set_xalign(0.0)
            value_label.set_line_wrap(True)
            value_label.set_max_width_chars(42)
            grid.attach(value_label, 1, row, 1, 1)
            row += 1
    box.add(grid)
    return box


def build_content(mini_width, mini_height):
    content = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
    content.get_style_context().add_class("card")
    content.set_margin_start(12)
    content.set_margin_end(12)
    content.set_margin_top(10)
    content.set_margin_bottom(10)

    content.add(weather_widget(weather_text()))

    separator = Gtk.Separator(orientation=Gtk.Orientation.VERTICAL)
    content.add(separator)

    if os.path.isfile(IMAGE):
        try:
            pixbuf = GdkPixbuf.Pixbuf.new_from_file_at_scale(
                IMAGE, mini_width, mini_height, True
            )
            image = Gtk.Image.new_from_pixbuf(pixbuf)
            image.set_valign(Gtk.Align.START)
            content.add(image)
        except Exception as error:
            print("weather-popup: {}".format(error), file=sys.stderr)
            placeholder = Gtk.Label(label="Radar snapshot unavailable")
            placeholder.set_valign(Gtk.Align.START)
            content.add(placeholder)
    else:
        placeholder = Gtk.Label(label="No radar snapshot yet")
        placeholder.set_valign(Gtk.Align.START)
        content.add(placeholder)

    return content


def main():
    os.makedirs(CACHE_DIR, exist_ok=True)
    lock_handle = open(LOCK_FILE, "w")
    try:
        fcntl.flock(lock_handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0

    display = Gdk.Display.get_default()
    pointer_mon = pointer_monitor(display)
    pointer_key = monitor_key(pointer_mon) if pointer_mon else None

    monitors = []
    for index in range(display.get_n_monitors()):
        monitor = display.get_monitor(index)
        if monitor:
            monitors.append(monitor)
    if not monitors and pointer_mon:
        monitors.append(pointer_mon)

    pointer_geometry = pointer_mon.get_geometry() if pointer_mon else None
    screen_width = pointer_geometry.width if pointer_geometry else 1280
    screen_height = pointer_geometry.height if pointer_geometry else 720
    mini_width = min(MINI_WIDTH, max(200, int(screen_width * 0.45)))
    mini_height = min(MINI_HEIGHT, max(220, int((screen_height - 48) * 0.62)))
    content = build_content(mini_width, mini_height)

    css = Gtk.CssProvider()
    css.load_from_data(
        b"window { background-color: transparent; }\n"
        b"box.card { background-color: #1e1e2e; border: 1px solid #89b4fa; border-radius: 6px; padding: 10px 12px; }\n"
        b"label { color: #cdd6f4; font-family: 'JetBrainsMono Nerd Font', monospace; font-size: 13px; }\n"
        b"label.title { color: #89b4fa; font-size: 12px; }\n"
        b"label.dim { color: #a6adc8; font-size: 12px; }\n"
        b"label.condition { color: #cdd6f4; font-size: 18px; }\n"
        b"label.temp { color: #f9e2af; font-size: 18px; }\n"
        b"label.key { color: #89b4fa; }"
    )
    Gtk.StyleContext.add_provider_for_screen(
        Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )

    def quit_on_click(*_args):
        Gtk.main_quit()
        return True

    content.connect("button-press-event", quit_on_click)

    windows = []
    for monitor in monitors:
        window = Gtk.Window()
        window.set_title("Weather")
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
        GtkLayerShell.set_monitor(window, monitor)
        GtkLayerShell.set_namespace(window, "weather-popup")
        GtkLayerShell.set_layer(window, GtkLayerShell.Layer.OVERLAY)
        GtkLayerShell.set_exclusive_zone(window, -1)
        for edge in (
            GtkLayerShell.Edge.TOP,
            GtkLayerShell.Edge.BOTTOM,
            GtkLayerShell.Edge.LEFT,
            GtkLayerShell.Edge.RIGHT,
        ):
            GtkLayerShell.set_anchor(window, edge, True)
            GtkLayerShell.set_margin(window, edge, 0)
        GtkLayerShell.set_keyboard_mode(window, GtkLayerShell.KeyboardMode.ON_DEMAND)

        if pointer_key is None or monitor_key(monitor) == pointer_key:
            overlay = Gtk.Overlay()
            content.set_halign(Gtk.Align.END)
            content.set_valign(Gtk.Align.START)
            content.set_margin_top(27)
            content.set_margin_end(4)
            overlay.add(content)
            overlay.connect("button-press-event", quit_on_click)
            window.add(overlay)
        else:
            window.add(Gtk.Box())

        window.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.KEY_PRESS_MASK)
        window.connect("button-press-event", quit_on_click)
        window.connect(
            "key-press-event",
            lambda _widget, event: Gtk.main_quit() if event.keyval == Gdk.KEY_Escape else False,
        )
        window.connect("destroy", Gtk.main_quit)
        windows.append(window)

    for window in windows:
        window.show_all()
    if windows:
        windows[0].present()
    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
