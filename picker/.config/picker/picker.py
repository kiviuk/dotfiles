#!/usr/bin/env python3
"""Reusable GTK4 layer-shell picker core.

Providers live in providers/<name>.py and expose:
    PLACEHOLDER = "Search ..."
    WIDTH = 800
    HEIGHT = 560
    def load_items(options=None) -> list[dict]:

Each item is a dict with these keys:
    id: str
    title: str
    meta: str (optional)
    search_text: str (optional)
    details: list[{"label": str, "text": str}] (optional)
    actions: list[{"label": str, "callback": callable}] (optional)
    default_action: callable (optional)
    icon: str (optional, reserved for future icon support)
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

LAYER_SHELL_LIB = "/usr/lib/libgtk4-layer-shell.so"


def _preload_parts():
    value = os.environ.get("LD_PRELOAD", "")
    return [part for part in value.replace(":", " ").split() if part]


def _strip_layer_shell_preload():
    parts = [part for part in _preload_parts() if part != LAYER_SHELL_LIB]
    if parts:
        os.environ["LD_PRELOAD"] = " ".join(parts)
    else:
        os.environ.pop("LD_PRELOAD", None)


def _ensure_layer_shell_preload():
    active = os.environ.pop("PICKER_PRELOAD_ACTIVE", None) == "1"
    if active:
        original = os.environ.pop("PICKER_ORIGINAL_LD_PRELOAD", "")
        if original:
            os.environ["LD_PRELOAD"] = original
        else:
            os.environ.pop("LD_PRELOAD", None)
    if (
        not active
        and "--list" not in sys.argv[1:]
        and os.path.exists(LAYER_SHELL_LIB)
        and LAYER_SHELL_LIB not in _preload_parts()
    ):
        env = os.environ.copy()
        preload = env.get("LD_PRELOAD", "")
        env["LD_PRELOAD"] = (
            f"{LAYER_SHELL_LIB}:{preload}" if preload else LAYER_SHELL_LIB
        )
        env["PICKER_PRELOAD_ACTIVE"] = "1"
        env["PICKER_ORIGINAL_LD_PRELOAD"] = preload
        os.execvpe(
            sys.executable,
            [sys.executable, str(Path(__file__).resolve()), *sys.argv[1:]],
            env,
        )
    # The library stays loaded in this process, but child processes such as
    # tmux and hyprctl must not inherit it.
    _strip_layer_shell_preload()


if __name__ == "__main__":
    _ensure_layer_shell_preload()

import argparse
import importlib.util
import traceback
from dataclasses import dataclass, field
from typing import Any, Callable

import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Gtk4LayerShell, Pango

SCRIPT_DIR = Path(__file__).resolve().parent
PROVIDERS_DIR = SCRIPT_DIR / "providers"
CSS_PATH = SCRIPT_DIR / "style.css"
DEFAULT_WIDTH = 780
DEFAULT_HEIGHT = 560


@dataclass
class PickerItem:
    id: str
    title: str
    meta: str = ""
    search_text: str = ""
    details: list[tuple[str, str]] = field(default_factory=list)
    actions: list[tuple[str, Callable[[], None]]] = field(default_factory=list)
    default_action: Callable[[], None] | None = None
    icon: str | None = None


def _normalize_details(raw: Any) -> list[tuple[str, str]]:
    details: list[tuple[str, str]] = []
    for detail in raw or []:
        if isinstance(detail, dict):
            label = str(detail.get("label", "")).strip()
            text = str(detail.get("text", "")).strip()
        else:
            label, text = detail
            label = str(label).strip()
            text = str(text).strip()
        if label and text:
            details.append((label, text))
    return details


def _normalize_actions(raw: Any) -> list[tuple[str, Callable[[], None]]]:
    actions: list[tuple[str, Callable[[], None]]] = []
    for action in raw or []:
        if isinstance(action, dict):
            label = str(action.get("label", "")).strip()
            callback = action.get("callback")
        else:
            label, callback = action
            label = str(label).strip()
        if label and callable(callback):
            actions.append((label, callback))
    return actions


def normalize_item(raw: dict[str, Any]) -> PickerItem:
    return PickerItem(
        id=str(raw.get("id", raw.get("title", ""))),
        title=str(raw.get("title", raw.get("id", ""))),
        meta=str(raw.get("meta", "")),
        search_text=str(raw.get("search_text", "")),
        details=_normalize_details(raw.get("details")),
        actions=_normalize_actions(raw.get("actions")),
        default_action=raw.get("default_action"),
        icon=raw.get("icon"),
    )


def item_search_blob(item: PickerItem) -> str:
    parts = [item.title, item.meta, item.search_text]
    parts.extend(label for label, _text in item.details)
    parts.extend(text for _label, text in item.details)
    parts.extend(label for label, _callback in item.actions)
    return "\n".join(parts).casefold()


def matches_query(item: PickerItem, query: str) -> bool:
    tokens = query.casefold().split()
    if not tokens:
        return True
    blob = item_search_blob(item)
    return all(token in blob for token in tokens)


def load_provider(name: str):
    module_name = name.replace("-", "_")
    path = PROVIDERS_DIR / f"{module_name}.py"
    if not path.exists():
        raise FileNotFoundError(f"Unknown picker provider: {name}")
    spec = importlib.util.spec_from_file_location(f"picker_provider_{module_name}", path)
    if spec is None or spec.loader is None:
        raise ImportError(f"Could not load picker provider: {name}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class PickerWindow(Gtk.ApplicationWindow):
    def __init__(self, app: "PickerApp", provider, items: list[PickerItem]):
        super().__init__(application=app, title=getattr(provider, "TITLE", "Picker"))
        self.app = app
        self.provider = provider
        self.items = items
        self.rows: list[Gtk.ListBoxRow] = []
        self.targets: list[tuple[Gtk.ListBoxRow, Gtk.Button | None]] = []
        self.current_target: tuple[Gtk.ListBoxRow, Gtk.Button | None] | None = None
        has_meta = any(item.meta for item in items)
        self.title_width = (
            max(4, min(24, max((len(item.title) for item in items), default=4)))
            if has_meta
            else 0
        )
        self.detail_label_width = max(
            (len(label) for item in items for label, _text in item.details),
            default=0,
        )

        self.set_decorated(False)
        self.connect("close-request", self._on_close_request)
        self._build_ui()
        self._populate_rows()

    def _on_close_request(self, *_args):
        if self.app.window is self:
            self.app.finish(None)
        return False

    def _build_ui(self):
        overlay = Gtk.Overlay()
        overlay.set_hexpand(True)
        overlay.set_vexpand(True)

        backdrop = Gtk.Box()
        backdrop.set_hexpand(True)
        backdrop.set_vexpand(True)
        backdrop.add_css_class("backdrop")
        backdrop_click = Gtk.GestureClick()
        backdrop_click.connect("pressed", lambda *_args: self.app.finish(None))
        backdrop.add_controller(backdrop_click)
        overlay.set_child(backdrop)

        picker = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        picker.add_css_class("picker")
        self.picker = picker
        width = int(getattr(self.provider, "WIDTH", DEFAULT_WIDTH))
        height = int(getattr(self.provider, "HEIGHT", DEFAULT_HEIGHT))
        picker.set_size_request(width, height)
        picker.set_halign(Gtk.Align.CENTER)
        picker.set_valign(Gtk.Align.CENTER)
        overlay.add_overlay(picker)
        self.set_child(overlay)

        self.search_header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        self.search_header.add_css_class("search-header")
        picker.append(self.search_header)

        self.search = Gtk.SearchEntry()
        self.search.set_hexpand(True)
        self.search.set_placeholder_text(getattr(self.provider, "PLACEHOLDER", "Search"))
        self.search.connect("search-changed", self._on_search_changed)
        focus = Gtk.EventControllerFocus()
        focus.connect("enter", lambda *_args: self.search_header.add_css_class("focused"))
        focus.connect("leave", lambda *_args: self.search_header.remove_css_class("focused"))
        self.search.add_controller(focus)
        self.search_header.append(self.search)

        self.scroll = Gtk.ScrolledWindow()
        self.scroll.set_vexpand(True)
        self.scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        self.listbox = Gtk.ListBox()
        self.listbox.set_selection_mode(Gtk.SelectionMode.NONE)
        self.listbox.set_activate_on_single_click(False)
        placeholder = Gtk.Label(
            label=getattr(self.provider, "EMPTY_TEXT", "No matching items")
        )
        placeholder.add_css_class("empty-state")
        placeholder.set_justify(Gtk.Justification.CENTER)
        self.listbox.set_placeholder(placeholder)
        self.scroll.set_child(self.listbox)
        picker.append(self.scroll)

        keys = Gtk.EventControllerKey()
        keys.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        keys.connect("key-pressed", self._on_key_pressed)
        self.add_controller(keys)

    def _populate_rows(self):
        for item in self.items:
            row = self._build_row(item)
            self.listbox.append(row)
            self.rows.append(row)
        self._rebuild_targets()

    def _build_row(self, item: PickerItem) -> Gtk.ListBoxRow:
        row = Gtk.ListBoxRow()
        row.set_focusable(False)
        row._item = item
        row._expanded = False
        row._revealer = None
        row._action_buttons = []
        row._search_blob = item_search_blob(item)

        body = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        row.set_child(body)

        header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        header.add_css_class("row-header")
        body.append(header)
        row._header = header

        expandable = bool(item.details or item.actions)
        if expandable:
            chevron_box = Gtk.Box()
            chevron_box.add_css_class("chevron")
            chevron_box.set_valign(Gtk.Align.CENTER)
            chevron_box.set_halign(Gtk.Align.CENTER)
            chevron_image = Gtk.Image.new_from_icon_name("pan-end-symbolic")
            chevron_image.set_pixel_size(16)
            chevron_image.set_can_target(False)
            chevron_box.set_can_target(False)
            chevron_box.append(chevron_image)
            header.append(chevron_box)
            row._chevron_box = chevron_box
            row._chevron_image = chevron_image
        else:
            row._chevron_box = None
            row._chevron_image = None
            spacer = Gtk.Box()
            spacer.add_css_class("chevron-spacer")
            spacer.set_can_target(False)
            header.append(spacer)

        if item.icon:
            icon = Gtk.Image.new_from_file(item.icon)
            icon.set_pixel_size(22)
            icon.set_valign(Gtk.Align.CENTER)
            header.append(icon)

        content = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
        content.set_hexpand(True)
        content.set_valign(Gtk.Align.CENTER)
        content.set_can_target(False)
        header.append(content)

        title = Gtk.Label(label=item.title)
        title.add_css_class("row-title")
        title.set_xalign(0)
        title.set_can_target(False)
        if self.title_width:
            title.set_width_chars(self.title_width)
        title.set_ellipsize(Pango.EllipsizeMode.END)
        content.append(title)

        if item.meta:
            meta = Gtk.Label(label=item.meta)
            meta.add_css_class("row-meta")
            meta.set_xalign(0)
            meta.set_hexpand(True)
            meta.set_can_target(False)
            meta.set_ellipsize(Pango.EllipsizeMode.END)
            content.append(meta)

        click = Gtk.GestureClick()
        click.set_button(Gdk.BUTTON_PRIMARY)
        click.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        click.connect("pressed", self._on_header_pressed, row)
        header.add_controller(click)

        if expandable:
            revealer = Gtk.Revealer()
            revealer.set_transition_type(Gtk.RevealerTransitionType.SLIDE_DOWN)
            revealer.set_transition_duration(0)
            revealer.set_reveal_child(False)
            panel = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
            panel.add_css_class("detail-panel")
            for label, text in item.details:
                detail_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=12)
                detail_label = Gtk.Label(label=label)
                detail_label.add_css_class("detail-label")
                detail_label.set_xalign(0)
                detail_label.set_valign(Gtk.Align.START)
                if self.detail_label_width:
                    detail_label.set_width_chars(self.detail_label_width)
                detail_value = Gtk.Label(label=text)
                detail_value.add_css_class("detail-value")
                detail_value.set_xalign(0)
                detail_value.set_valign(Gtk.Align.START)
                detail_value.set_hexpand(True)
                detail_value.set_wrap(True)
                detail_value.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
                detail_row.append(detail_label)
                detail_row.append(detail_value)
                panel.append(detail_row)
            for action_label, callback in item.actions:
                button = Gtk.Button()
                button.add_css_class("action-row")
                button.set_focus_on_click(False)
                button.set_focusable(False)
                button_label = Gtk.Label(label=action_label)
                button_label.set_xalign(0)
                button_label.set_hexpand(True)
                button.set_child(button_label)
                button._callback = callback
                button.connect("clicked", self._on_action_clicked)
                panel.append(button)
                row._action_buttons.append(button)
            revealer.set_child(panel)
            body.append(revealer)
            row._revealer = revealer

        return row

    def _on_header_pressed(self, _gesture, n_press, _x, _y, row):
        self._set_current_target((row, None))
        if n_press == 1:
            if row._revealer is not None:
                self._toggle_expand(row)
        else:
            self._activate_target()

    def _on_action_clicked(self, button):
        callback = getattr(button, "_callback", None)
        if callback is not None:
            self.app.finish(callback)

    def _toggle_expand(self, row):
        if row._revealer is None:
            return
        row._expanded = not row._expanded
        row._revealer.set_reveal_child(row._expanded)
        row._chevron_image.set_from_icon_name(
            "pan-down-symbolic" if row._expanded else "pan-end-symbolic"
        )
        self._rebuild_targets()
        if self.current_target is not None and self.current_target[0] is row:
            self._ensure_visible(self.current_target[1] or row)

    def _on_search_changed(self, entry):
        query = entry.get_text()
        for row in self.rows:
            row.set_visible(matches_query(row._item, query))
        self._rebuild_targets()
        current_row = self.current_target[0] if self.current_target is not None else None
        if current_row is None or not current_row.get_visible():
            first = next((row for row in self.rows if row.get_visible()), None)
            self._set_current_target((first, None) if first is not None else None)
        else:
            self._update_highlight()
        self._ensure_visible_target()

    def _rebuild_targets(self):
        targets: list[tuple[Gtk.ListBoxRow, Gtk.Button | None]] = []
        for row in self.rows:
            if not row.get_visible():
                continue
            targets.append((row, None))
            if row._expanded:
                for button in row._action_buttons:
                    if button.get_visible():
                        targets.append((row, button))
        self.targets = targets
        if self.current_target not in targets:
            replacement = None
            if self.current_target is not None:
                previous_row = self.current_target[0]
                if previous_row.get_visible() and previous_row in self.rows:
                    replacement = (previous_row, None)
            if replacement is None and targets:
                replacement = targets[0]
            self.current_target = replacement
        self._update_highlight()

    def _update_highlight(self):
        for row in self.rows:
            is_header = (
                self.current_target is not None
                and self.current_target[0] is row
                and self.current_target[1] is None
            )
            if is_header:
                row._header.add_css_class("focused")
            else:
                row._header.remove_css_class("focused")
            for button in row._action_buttons:
                is_action = (
                    self.current_target is not None
                    and self.current_target[0] is row
                    and self.current_target[1] is button
                )
                if is_action:
                    button.add_css_class("focused")
                else:
                    button.remove_css_class("focused")

    def _set_current_target(self, target):
        if target is not None and (target[0] is None or not target[0].get_visible()):
            target = None
        self.current_target = target
        self._update_highlight()
        self._ensure_visible_target()

    def _move_target(self, delta):
        if not self.targets:
            return
        try:
            index = self.targets.index(self.current_target)
        except ValueError:
            index = -1
        if index == -1:
            index = 0 if delta > 0 else len(self.targets) - 1
        else:
            index = max(0, min(len(self.targets) - 1, index + delta))
        self._set_current_target(self.targets[index])

    def _activate_target(self):
        if self.current_target is None:
            return
        row, button = self.current_target
        if button is not None:
            callback = getattr(button, "_callback", None)
        else:
            callback = row._item.default_action
        if callback is not None:
            self.app.finish(callback)

    def _ensure_visible_target(self):
        if self.current_target is None:
            return
        _row, button = self.current_target
        widget = button if button is not None else self.current_target[0]._header
        self._ensure_visible(widget)
        target = self.current_target
        GLib.idle_add(lambda: self._ensure_visible_if_current(target))

    def _ensure_visible_if_current(self, target):
        if self.app.window is self and self.current_target == target:
            _row, button = target
            widget = button if button is not None else target[0]._header
            self._ensure_visible(widget)
        return GLib.SOURCE_REMOVE

    def _ensure_visible(self, widget):
        ok, rect = widget.compute_bounds(self.listbox)
        if not ok:
            return
        y = rect.get_y()
        height = rect.get_height()
        adjustment = self.scroll.get_vadjustment()
        top = adjustment.get_value()
        page = adjustment.get_page_size()
        margin = 8
        if y < top:
            adjustment.set_value(max(0, y - margin))
        elif y + height > top + page:
            adjustment.set_value(y + height - page + margin)

    def focus_search(self):
        self.search.grab_focus()

    def _on_key_pressed(self, _controller, keyval, _keycode, state):
        if keyval == Gdk.KEY_Escape:
            self.app.finish(None)
            return True
        if keyval == Gdk.KEY_Down:
            self._move_target(1)
            return True
        if keyval == Gdk.KEY_Up:
            self._move_target(-1)
            return True
        if keyval in (Gdk.KEY_Return, Gdk.KEY_KP_Enter):
            self._activate_target()
            return True
        if keyval == Gdk.KEY_Tab:
            if self.current_target is not None:
                row = self.current_target[0]
                if self.current_target[1] is None and row._revealer is not None:
                    self._toggle_expand(row)
                elif self.current_target[1] is not None:
                    self._set_current_target((row, None))
            return True
        if keyval in (Gdk.KEY_Right, Gdk.KEY_Left):
            if self.search.has_focus():
                return False
            if self.current_target is None or self.current_target[1] is not None:
                return False
            row = self.current_target[0]
            if row._revealer is None:
                return False
            want_expand = keyval == Gdk.KEY_Right
            if row._expanded != want_expand:
                self._toggle_expand(row)
            return True
        if keyval == Gdk.KEY_space and not self.search.has_focus():
            if self.current_target is not None and self.current_target[1] is None:
                row = self.current_target[0]
                if row._revealer is not None:
                    self._toggle_expand(row)
            return True
        return False


class PickerApp(Gtk.Application):
    def __init__(self, provider_name: str, provider, items: list[PickerItem]):
        super().__init__(
            application_id="io.github.mobe.Picker",
            flags=Gio.ApplicationFlags.NON_UNIQUE,
        )
        self.provider_name = provider_name
        self.provider = provider
        self.items = items
        self.window: PickerWindow | None = None
        self._css_ready = False

    def do_activate(self):
        if self.window is not None:
            self.window.present()
            self.window.focus_search()
            return
        self.window = PickerWindow(self, self.provider, self.items)

        Gtk4LayerShell.init_for_window(self.window)
        Gtk4LayerShell.set_namespace(self.window, f"picker-{self.provider_name}")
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
        self.window.focus_search()

    def _ensure_css(self):
        if self._css_ready:
            return
        display = Gdk.Display.get_default()
        if display is None:
            return
        provider = Gtk.CssProvider()
        provider.load_from_path(str(CSS_PATH))
        Gtk.StyleContext.add_provider_for_display(
            display, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
        self._css_ready = True

    def finish(self, callback: Callable[[], None] | None = None):
        win = self.window
        self.window = None
        if callback is not None:
            self.hold()
        if win is not None:
            win.destroy()
        if callback is None:
            self.quit()
            return

        def run_callback():
            try:
                callback()
            except Exception:
                traceback.print_exc()
            finally:
                self.release()
                self.quit()
            return GLib.SOURCE_REMOVE

        GLib.timeout_add(30, run_callback)


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Reusable GTK4 layer-shell picker")
    parser.add_argument("--provider", required=True, help="Provider module name")
    parser.add_argument(
        "--sort",
        choices=("recent", "created", "name"),
        default=None,
        help="Optional provider sort order",
    )
    parser.add_argument("--list", action="store_true", help="Print items and exit")
    return parser.parse_args(argv)


def print_items(items: list[PickerItem]) -> None:
    for item in items:
        line = item.title
        if item.meta:
            line += f" | {item.meta}"
        print(line)
        for label, text in item.details:
            one_line = " ".join(text.split())
            print(f"  {label}: {one_line}")
        for label, _callback in item.actions:
            print(f"  Action: {label}")


def main(argv: list[str] | None = None) -> int:
    raw_argv = sys.argv[1:] if argv is None else argv
    args = parse_args(raw_argv)
    try:
        provider = load_provider(args.provider)
        options = {"sort": args.sort} if args.sort else {}
        raw_items = provider.load_items(options)
        items = [normalize_item(raw) for raw in raw_items]
    except Exception as exc:
        print(f"picker: {exc}", file=sys.stderr)
        traceback.print_exc()
        return 2

    if args.list:
        print_items(items)
        return 0

    app = PickerApp(args.provider, provider, items)
    return app.run([])


if __name__ == "__main__":
    raise SystemExit(main())
