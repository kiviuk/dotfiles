#!/usr/bin/env python3
"""Clipboard history picker with image thumbnails."""
import os
import re
import socket
import subprocess
import sys

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("GdkPixbuf", "2.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, GdkPixbuf, Gio, GLib, Gtk, Gtk4LayerShell, Pango


CSS = b"""
* {
    font-family: "Noto Sans", "Adwaita Sans", sans-serif;
    font-size: 14px;
}

window {
    background-color: transparent;
}

.backdrop {
    background-color: transparent;
}

.picker {
    background-color: rgba(13, 23, 36, 0.985);
    color: #cbd5e1;
    border: 1px solid rgba(255, 255, 255, 0.11);
    border-radius: 14px;
    box-shadow: 0 2px 6px rgba(0, 0, 0, 0.85),
                0 8px 20px rgba(0, 0, 0, 0.70),
                0 16px 36px rgba(0, 0, 0, 0.72),
                inset 0 1px 0 rgba(255, 255, 255, 0.06);
    padding: 0;
}

.prewarm {
    opacity: 0;
}

.search-header {
    background-color: transparent;
    border-bottom-width: 1px;
    border-bottom-style: solid;
    border-bottom-color: rgba(148, 163, 184, 0.12);
    padding: 16px 20px;
}

.search-header:focus-within {
    border-bottom-color: rgba(56, 189, 248, 0.55);
}

entry {
    background-color: transparent;
    background-image: none;
    border: none;
    border-radius: 0;
    box-shadow: none;
    outline: none;
    color: #e2eef9;
    font-size: 15px;
    padding: 6px 4px;
    min-height: 24px;
}

entry:focus,
entry:focus-within {
    background-color: transparent;
    border: none;
    box-shadow: none;
    outline: none;
    outline-width: 0;
}

entry > image {
    color: #38bdf8;
}

entry > image:last-child {
    color: transparent;
    opacity: 0;
    min-width: 0;
    min-height: 0;
    margin: 0;
    padding: 0;
}

entry placeholder {
    color: #64748b;
}

.mode-badge {
    color: #7dd3fc;
    background-color: rgba(56, 189, 248, 0.10);
    border-width: 1px;
    border-style: solid;
    border-color: rgba(56, 189, 248, 0.18);
    border-radius: 6px;
    padding: 3px 8px;
    font-size: 11px;
    font-weight: 500;
}

list, .picker-list {
    background-color: transparent;
    padding: 10px 12px;
}

row {
    background-color: transparent;
    border-width: 1px;
    border-style: solid;
    border-color: transparent;
    border-radius: 8px;
    padding: 0;
}

row:hover {
    background-color: rgba(148, 163, 184, 0.07);
}

row:selected {
    background-color: rgba(56, 189, 248, 0.13);
    border-color: rgba(56, 189, 248, 0.26);
}

row label {
    color: #cbd5e1;
    font-size: 14px;
    font-weight: 500;
}

row:selected label {
    color: #e2eef9;
}

.thumb-frame {
    border: none;
    border-radius: 8px;
    padding: 0;
    background-color: transparent;
}

.image-meta {
    color: #94a3b8;
    font-size: 12px;
}

row:selected .image-meta {
    color: #a8b8cb;
}

.footer {
    background-color: rgba(4, 9, 17, 0.62);
    border-top-width: 1px;
    border-top-style: solid;
    border-top-color: rgba(148, 163, 184, 0.09);
    border-bottom-left-radius: 13px;
    border-bottom-right-radius: 13px;
    padding: 9px 18px;
}

.footer-hints {
    background-color: transparent;
}

.footer-hint {
    background-color: transparent;
}

.kbd {
    color: #94a3b8;
    background-color: rgba(148, 163, 184, 0.10);
    border-width: 1px;
    border-style: solid;
    border-color: rgba(148, 163, 184, 0.14);
    border-radius: 4px;
    padding: 1px 5px;
    font-size: 10.5px;
}

.footer-text {
    color: #64748b;
    font-size: 11.5px;
}

scrollbar {
    background-color: transparent;
    border: none;
}

scrollbar slider {
    background-color: rgba(148, 163, 184, 0.28);
    border-radius: 6px;
    min-width: 6px;
    min-height: 32px;
}

scrollbar slider:hover {
    background-color: rgba(148, 163, 184, 0.45);
}
"""

THUMB_WIDTH = 240
THUMB_HEIGHT = 135
IMAGE_PREVIEW = re.compile(r"\[\[ binary data .*? (\d+)x(\d+) \]\]")
SOCKET_NAME = "hypr-clipboard-picker.sock"
THUMB_CACHE = {}


def socket_path():
    return os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), SOCKET_NAME)


def load_lines(limit=200):
    result = subprocess.run(["cliphist", "list"], check=True, capture_output=True)
    return result.stdout.decode("utf-8", "replace").splitlines()[:limit]


def load_thumbnail(entry_id):
    if entry_id in THUMB_CACHE:
        return THUMB_CACHE[entry_id]
    try:
        data = subprocess.check_output(
            ["cliphist", "decode", str(entry_id)], stderr=subprocess.DEVNULL, timeout=3
        )
        loader = GdkPixbuf.PixbufLoader.new()
        loader.write(data)
        loader.close()
        pixbuf = loader.get_pixbuf()
        original_width = pixbuf.get_width()
        original_height = pixbuf.get_height()
        scale = min(
            THUMB_WIDTH / original_width, THUMB_HEIGHT / original_height, 1.0
        )
        if scale < 1.0:
            width = max(1, round(original_width * scale))
            height = max(1, round(original_height * scale))
            pixbuf = pixbuf.scale_simple(
                width, height, GdkPixbuf.InterpType.BILINEAR
            )
        thumb = (
            Gdk.Texture.new_for_pixbuf(pixbuf),
            original_width,
            original_height,
            pixbuf.get_width(),
            pixbuf.get_height(),
        )
        THUMB_CACHE[entry_id] = thumb
        return thumb
    except Exception:
        THUMB_CACHE[entry_id] = None
        return None


def make_footer_hint(key, text):
    hint = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
    hint.add_css_class("footer-hint")
    kbd = Gtk.Label(label=key)
    kbd.add_css_class("kbd")
    label = Gtk.Label(label=text)
    label.add_css_class("footer-text")
    label.set_margin_start(5)
    hint.append(kbd)
    hint.append(label)
    return hint


class PickerWindow(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Paste history")
        self.app = app
        self.rows = []
        self._image_queue = []
        self.selection = None
        self.set_decorated(False)
        self.connect("close-request", self._on_close_request)

        self._build_ui()

    def _on_close_request(self, *_args):
        if self.app.window is self:
            self.app.finish("")
        return False

    def _build_ui(self):
        overlay = Gtk.Overlay()
        overlay.set_hexpand(True)
        overlay.set_vexpand(True)

        backdrop = Gtk.Box()
        backdrop.set_hexpand(True)
        backdrop.set_vexpand(True)
        backdrop.add_css_class("backdrop")
        click = Gtk.GestureClick()
        click.connect("pressed", lambda *_args: self.app.finish(""))
        backdrop.add_controller(click)
        overlay.set_child(backdrop)

        picker = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        picker.add_css_class("picker")
        self.picker = picker
        picker.set_size_request(780, 560)
        picker.set_halign(Gtk.Align.CENTER)
        picker.set_valign(Gtk.Align.CENTER)
        overlay.add_overlay(picker)
        self.set_child(overlay)

        search_header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
        search_header.add_css_class("search-header")
        self.search = Gtk.SearchEntry()
        self.search.set_hexpand(True)
        self.search.set_placeholder_text("Paste history")
        self.search.connect("search-changed", self._on_search_changed)
        search_header.append(self.search)
        badge = Gtk.Label(label="Clipboard")
        badge.add_css_class("mode-badge")
        badge.set_valign(Gtk.Align.CENTER)
        search_header.append(badge)
        picker.append(search_header)

        self.scroll = Gtk.ScrolledWindow()
        self.scroll.set_vexpand(True)
        self.scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.listbox = Gtk.ListBox()
        self.listbox.add_css_class("picker-list")
        self.listbox.set_selection_mode(Gtk.SelectionMode.SINGLE)
        self.listbox.set_activate_on_single_click(True)
        self.listbox.connect("row-activated", self._on_row_activated)
        self.listbox.connect("row-selected", self._on_row_selected)
        self.scroll.set_child(self.listbox)
        picker.append(self.scroll)

        footer = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=0)
        footer.add_css_class("footer")
        hints = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
        hints.add_css_class("footer-hints")
        hints.set_hexpand(True)
        hints.append(make_footer_hint("↑↓", "Navigate"))
        hints.append(make_footer_hint("↵", "Open"))
        footer.append(hints)
        footer.append(make_footer_hint("Esc", "Close"))
        picker.append(footer)

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._on_key_pressed)
        self.add_controller(keys)

    def load_entries(self, lines):
        self._fill_rows(lines)
        self._select_first()
        if self._image_queue:
            GLib.idle_add(self._load_next_thumbnail)

    def _load_next_thumbnail(self):
        if not self._image_queue:
            return GLib.SOURCE_REMOVE
        entry_id, picture = self._image_queue.pop(0)
        thumb = load_thumbnail(entry_id)
        if thumb is not None:
            texture, _original_width, _original_height, width, height = thumb
            picture.set_paintable(texture)
            picture.set_size_request(width, height)
        return GLib.SOURCE_CONTINUE

    def _fill_rows(self, lines):
        for line in lines:
            if "\t" not in line:
                continue
            entry_id, preview = line.split("\t", 1)
            if not entry_id.isdigit():
                continue

            row = Gtk.ListBoxRow()
            row._line = line

            box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
            box.set_margin_top(9)
            box.set_margin_bottom(9)
            box.set_margin_start(12)
            box.set_margin_end(12)

            image_match = (
                IMAGE_PREVIEW.search(preview)
                if preview.startswith("[[ binary data")
                else None
            )

            if image_match is not None:
                original_width = int(image_match.group(1))
                original_height = int(image_match.group(2))
                scale = min(
                    THUMB_WIDTH / original_width,
                    THUMB_HEIGHT / original_height,
                    1.0,
                )
                width = max(1, round(original_width * scale))
                height = max(1, round(original_height * scale))

                picture = Gtk.Picture()
                picture.set_content_fit(Gtk.ContentFit.CONTAIN)
                picture.set_size_request(width, height)

                frame = Gtk.Box()
                frame.add_css_class("thumb-frame")
                frame.set_halign(Gtk.Align.START)
                frame.set_valign(Gtk.Align.CENTER)
                frame.append(picture)
                box.append(frame)
                self._image_queue.append((entry_id, picture))

                label = Gtk.Label(
                    label=f"Image {original_width}×{original_height}"
                )
                label.set_xalign(0)
                label.add_css_class("image-meta")
                box.append(label)

                row._search_text = (
                    f"image png {original_width}x{original_height}"
                )
            else:
                label = Gtk.Label(label=preview.replace("▎", "▏"))
                label.set_xalign(0)
                label.set_hexpand(True)
                label.set_wrap(True)
                label.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
                label.set_ellipsize(Pango.EllipsizeMode.END)
                label.set_lines(2)
                box.append(label)
                row._search_text = preview

            row.set_child(box)
            self.listbox.append(row)
            self.rows.append(row)

    def _select_first(self):
        row = next((r for r in self.rows if r.get_visible()), None)
        if row is not None:
            self.listbox.select_row(row)

    def _on_search_changed(self, entry):
        query = entry.get_text().strip().lower()
        for row in self.rows:
            row.set_visible(not query or query in row._search_text.lower())
        selected = self.listbox.get_selected_row()
        if selected is None or not selected.get_visible():
            self._select_first()

    def _on_row_selected(self, _listbox, row):
        if row is None:
            return
        self._ensure_visible(row)
        GLib.idle_add(self._ensure_visible_idle, row)

    def _ensure_visible_idle(self, row):
        if row is self.listbox.get_selected_row():
            self._ensure_visible(row)
        return GLib.SOURCE_REMOVE

    def _ensure_visible(self, row):
        ok, rect = row.compute_bounds(self.listbox)
        if not ok:
            return
        y = rect.get_y()
        height = rect.get_height()
        adjustment = self.scroll.get_vadjustment()
        top = adjustment.get_value()
        page = adjustment.get_page_size()
        padding = 14
        if y < top:
            value = y - padding
        elif y + height > top + page - padding:
            value = y + height + padding - page
        else:
            return
        lower = adjustment.get_lower()
        upper = max(lower, adjustment.get_upper() - page)
        adjustment.set_value(max(lower, min(upper, value)))

    def _move_selection(self, delta):
        visible = [row for row in self.rows if row.get_visible()]
        if not visible:
            return
        selected = self.listbox.get_selected_row()
        try:
            index = visible.index(selected)
        except ValueError:
            index = -1
        index = max(0, min(len(visible) - 1, index + delta))
        row = visible[index]
        self.listbox.select_row(row)
        self._ensure_visible(row)

    def _choose(self, row):
        if row is None:
            return
        self.app.finish(row._line)

    def _on_row_activated(self, _listbox, row):
        self._choose(row)

    def _on_key_pressed(self, _controller, keyval, _keycode, _state):
        if keyval == Gdk.KEY_Escape:
            self.app.finish("")
            return True
        if keyval in (Gdk.KEY_Down, Gdk.KEY_Up):
            self._move_selection(1 if keyval == Gdk.KEY_Down else -1)
            return True
        if keyval in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            self._choose(self.listbox.get_selected_row())
            return True
        return False


class PickerApp(Gtk.Application):
    def __init__(self, daemon=False):
        super().__init__(
            application_id="io.github.mobe.ClipboardPicker",
            flags=Gio.ApplicationFlags.NON_UNIQUE,
        )
        self.daemon = daemon
        self.lines = []
        self.window = None
        self.client = None
        self.server = None
        self.css_ready = False
        self.prewarmed = False
        self.prewarm_window = None

    def do_activate(self):
        if self.daemon:
            self.hold()
            if self.server is None:
                self._start_server()
            if not self.prewarmed:
                self.prewarmed = True
                GLib.idle_add(self._prewarm)
            return
        self.show_picker()

    def _ensure_css(self):
        if self.css_ready:
            return
        display = Gdk.Display.get_default()
        if display is None:
            return
        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_display(
            display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
        self.css_ready = True

    def _prewarm(self):
        if self.window is not None or self.prewarm_window is not None:
            return GLib.SOURCE_REMOVE
        warm = PickerWindow(self)
        warm.picker.add_css_class("prewarm")
        warm.set_opacity(0.0)
        Gtk4LayerShell.init_for_window(warm)
        Gtk4LayerShell.set_namespace(warm, "cliphist-picker-prewarm")
        Gtk4LayerShell.set_layer(warm, Gtk4LayerShell.Layer.BACKGROUND)
        Gtk4LayerShell.set_keyboard_mode(warm, Gtk4LayerShell.KeyboardMode.NONE)
        Gtk4LayerShell.set_exclusive_zone(warm, 0)
        for edge in (
            Gtk4LayerShell.Edge.LEFT,
            Gtk4LayerShell.Edge.RIGHT,
            Gtk4LayerShell.Edge.TOP,
            Gtk4LayerShell.Edge.BOTTOM,
        ):
            Gtk4LayerShell.set_anchor(warm, edge, True)
        self._ensure_css()
        warm.present()
        self.prewarm_window = warm
        GLib.timeout_add(150, self._finish_prewarm)
        return GLib.SOURCE_REMOVE

    def _finish_prewarm(self):
        warm = self.prewarm_window
        self.prewarm_window = None
        if warm is not None:
            warm.destroy()
        return GLib.SOURCE_REMOVE

    def _start_server(self):
        path = socket_path()
        try:
            os.unlink(path)
        except FileNotFoundError:
            pass
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.server.bind(path)
        os.chmod(path, 0o600)
        self.server.listen(4)
        self.server.setblocking(False)
        GLib.io_add_watch(
            self.server.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN, self._on_accept
        )

    def _on_accept(self, *_args):
        try:
            conn, _addr = self.server.accept()
        except OSError:
            return True
        conn.setblocking(False)
        try:
            conn.recv(64)
        except OSError:
            pass
        # Use blocking sends so large entries are not dropped.
        conn.setblocking(True)
        if self.client is not None:
            self._reply("")
            self._close_client()
        self.client = conn
        self.show_picker()
        return True

    def _reply(self, text):
        if self.client is None:
            return
        try:
            self.client.sendall(text.encode("utf-8", "replace"))
        except OSError:
            pass

    def _close_client(self):
        if self.client is not None:
            try:
                self.client.close()
            except OSError:
                pass
            self.client = None

    def show_picker(self):
        if self.window is not None:
            self.window.present()
            self.window.search.grab_focus()
            return

        self.window = PickerWindow(self)

        Gtk4LayerShell.init_for_window(self.window)
        Gtk4LayerShell.set_namespace(self.window, "cliphist-picker")
        Gtk4LayerShell.set_layer(self.window, Gtk4LayerShell.Layer.OVERLAY)
        Gtk4LayerShell.set_keyboard_mode(
            self.window, Gtk4LayerShell.KeyboardMode.EXCLUSIVE
        )
        Gtk4LayerShell.set_exclusive_zone(self.window, 0)
        for edge in (
            Gtk4LayerShell.Edge.LEFT,
            Gtk4LayerShell.Edge.RIGHT,
            Gtk4LayerShell.Edge.TOP,
            Gtk4LayerShell.Edge.BOTTOM,
        ):
            Gtk4LayerShell.set_anchor(self.window, edge, True)

        self._ensure_css()
        self.window.present()
        self.window.search.grab_focus()
        GLib.idle_add(self._populate)

    def _populate(self):
        if self.window is not None:
            self.window.load_entries(load_lines())
        return GLib.SOURCE_REMOVE

    def finish(self, selection):
        win = self.window
        self.window = None
        if self.daemon:
            self._reply(selection)
            self._close_client()
            if win is not None:
                win.destroy()
            return
        if selection:
            print(selection, flush=True)
        if win is not None:
            win.destroy()
        self.quit()


def main():
    daemon = "--daemon" in sys.argv[1:]
    app = PickerApp(daemon=daemon)
    return app.run([])


if __name__ == "__main__":
    raise SystemExit(main())
