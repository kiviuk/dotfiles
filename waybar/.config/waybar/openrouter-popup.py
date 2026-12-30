#!/usr/bin/python3
"""Live OpenRouter daily usage popup for the Waybar module."""

import fcntl
import os
import sys
import threading
import time
from datetime import datetime

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("GtkLayerShell", "0.1")

from gi.repository import Gdk, GLib, Gtk, GtkLayerShell  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import openrouter_usage as oru  # noqa: E402

CACHE_DIR = oru.CACHE_DIR
LOCK_FILE = os.path.join(CACHE_DIR, "popup.lock")
STALE_AFTER = 30.0
MIN_FETCH_INTERVAL = 10.0
PROVIDER_LIMIT = 10
TABLE_FORMAT = "{:<17} {:>4} {:>8} {:>9} {:>9} {:>9} {:>7} {:>6}"

CSS = """
window { background-color: transparent; }
box.card {
    background-color: #1e1e2e;
    border: 1px solid #89b4fa;
    border-radius: 6px;
    padding: 12px 14px;
}
label {
    color: #cdd6f4;
    font-family: 'JetBrainsMono Nerd Font', monospace;
    font-size: 12px;
}
label.title { color: #89b4fa; font-size: 14px; }
label.dim { color: #a6adc8; font-size: 11px; }
label.section { color: #89b4fa; font-size: 11px; }
label.kpi-label { color: #a6adc8; font-size: 9px; }
label.kpi-value { color: #f9e2af; font-size: 18px; }
label.kpi-sub { color: #a6adc8; font-size: 11px; }
label.key { color: #a6adc8; }
label.value { color: #cdd6f4; }
label.table-head { color: #89b4fa; font-size: 11px; }
label.table { color: #cdd6f4; font-size: 11px; }
box.kpi {
    background-color: #313244;
    border-radius: 5px;
    padding: 6px 9px;
}
label.live { color: #a6e3a1; font-size: 11px; }
label.history { color: #89b4fa; font-size: 11px; }
label.stale { color: #f9e2af; font-size: 11px; }
label.offline { color: #f38ba8; font-size: 11px; }
label.error { color: #f38ba8; font-size: 11px; }
label.warn { color: #f9e2af; font-size: 11px; }
button.refresh {
    background-color: #313244;
    color: #89b4fa;
    border: none;
    border-radius: 4px;
    padding: 0 5px;
    min-height: 18px;
    min-width: 18px;
}
button.refresh:hover { background-color: #45475a; }
button.refresh label { color: #89b4fa; }
button.date-picker {
    background-color: transparent;
    background-image: none;
    border: none;
    box-shadow: none;
    padding: 0;
    margin: 0;
    min-height: 0;
    min-width: 0;
}
button.date-picker label.picker { color: #a6adc8; font-size: 14px; }
button.date-picker:hover label.picker { color: #cdd6f4; }
menu.openrouter-menu {
    background-color: #252638;
    background-image: none;
    border: 1px solid #45475a;
    border-radius: 9px;
    padding: 5px;
    min-width: 268px;
    box-shadow:
        0 4px 12px rgba(0, 0, 0, 0.55),
        0 16px 36px rgba(0, 0, 0, 0.72);
}
menu.openrouter-menu menuitem {
    background-color: transparent;
    background-image: none;
    border: 1px solid transparent;
    border-radius: 6px;
    padding: 6px 10px;
    margin-bottom: 2px;
}
menu.openrouter-menu menuitem:hover { background-color: #313244; }
menu.openrouter-menu menuitem.menu-current {
    background-color: rgba(137, 180, 250, 0.14);
    border-color: rgba(137, 180, 250, 0.30);
}
label.menu-relative { color: #cdd6f4; font-size: 11.5px; }
label.menu-date { color: #7f849c; font-size: 11px; }
menu.openrouter-menu menuitem:hover label.menu-relative { color: #89b4fa; }
menu.openrouter-menu menuitem:hover label.menu-date { color: #a6adc8; }
menu.openrouter-menu menuitem.menu-current label.menu-relative {
    color: #89b4fa;
    font-weight: 600;
}
menu.openrouter-menu menuitem.menu-current label.menu-date { color: #bac2de; }
"""


def escape(text):
    return GLib.markup_escape_text(str(text))


def make_label(text="", xalign=0.0, classes=(), wrap=False, width_chars=None):
    widget = Gtk.Label()
    if text:
        widget.set_markup(text)
    widget.set_xalign(xalign)
    if wrap:
        widget.set_line_wrap(True)
        if width_chars:
            widget.set_max_width_chars(width_chars)
    for name in classes:
        widget.get_style_context().add_class(name)
    return widget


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


def provider_rows(providers):
    providers = list(providers or [])
    if len(providers) <= PROVIDER_LIMIT:
        return providers
    head = providers[: PROVIDER_LIMIT - 1]
    rest = providers[PROVIDER_LIMIT - 1 :]
    other = {
        "provider": "Other ({})".format(len(rest)),
        "total_usage": sum(float(item.get("total_usage") or 0) for item in rest),
        "request_count": sum(int(item.get("request_count") or 0) for item in rest),
        "tokens_prompt": sum(int(item.get("tokens_prompt") or 0) for item in rest),
        "tokens_completion": sum(
            int(item.get("tokens_completion") or 0) for item in rest
        ),
        "cached_tokens": sum(int(item.get("cached_tokens") or 0) for item in rest),
        "reasoning_tokens": sum(int(item.get("reasoning_tokens") or 0) for item in rest),
    }
    other["tokens_total"] = other["tokens_prompt"] + other["tokens_completion"]
    other["cache_hit_rate"] = (
        other["cached_tokens"] / other["tokens_prompt"]
        if other["tokens_prompt"]
        else 0.0
    )
    other["avg_usd_per_m"] = (
        other["total_usage"] / other["tokens_total"] * 1e6
        if other["tokens_total"]
        else 0.0
    )
    return head + [other]


class UpdaterControl:
    def __init__(self, selected_day=None):
        self._lock = threading.Lock()
        self._selected_day = selected_day or oru.local_now().date().isoformat()
        self.refresh_event = threading.Event()
        self.day_event = threading.Event()

    def get_day(self):
        with self._lock:
            return self._selected_day

    def select_day(self, day):
        with self._lock:
            if day == self._selected_day:
                return
            self._selected_day = day
            self.day_event.set()
            self.refresh_event.set()

    def take_events(self):
        with self._lock:
            day = self._selected_day
            day_changed = self.day_event.is_set()
            forced = self.refresh_event.is_set()
            if day_changed:
                self.day_event.clear()
            if forced:
                self.refresh_event.clear()
            return day, day_changed, forced

    def refresh(self):
        with self._lock:
            self.refresh_event.set()


class PopupView:
    def __init__(self, width, selected_day=None):
        self.selected_day = selected_day or oru.local_now().date().isoformat()
        self.displayed_day = self.selected_day
        self.date_options = oru.date_picker_options()
        self.date_option_map = {
            option["day"]: option for option in self.date_options
        }
        self.day_callback = None
        self.date_menu_items = {}
        self.card = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        self.card.get_style_context().add_class("card")
        self.card.set_size_request(width, -1)
        self.card.set_margin_start(12)
        self.card.set_margin_end(12)
        self.card.set_margin_top(10)
        self.card.set_margin_bottom(10)
        self.refresh_callback = None
        self._build_header()
        self._build_kpis()
        self._build_stats()
        self.card.pack_start(
            Gtk.Separator(orientation=Gtk.Orientation.HORIZONTAL), False, False, 0
        )
        self._build_breakdowns()
        self._build_providers()
        self._build_footer()

    def _build_header(self):
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        left = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        title_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=5)
        title_row.pack_start(
            make_label("<b>OpenRouter</b>", classes=("title",)), False, False, 0
        )
        title_row.pack_start(make_label("·", classes=("title",)), False, False, 0)

        self.date_button = Gtk.MenuButton()
        self.date_button.set_relief(Gtk.ReliefStyle.NONE)
        self.date_button.set_can_focus(False)
        self.date_button.set_tooltip_text("Select day (today and last 7 days)")
        self.date_button.get_style_context().add_class("date-picker")
        self.date_button_label = make_label("Today ▾", classes=("picker",))
        self.date_button.add(self.date_button_label)

        self.date_menu = Gtk.Menu()
        self.date_menu.get_style_context().add_class("openrouter-menu")
        self.date_menu.set_reserve_toggle_size(False)
        self.date_menu.set_size_request(268, -1)
        for option in self.date_options:
            item = Gtk.MenuItem()
            item_box = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=14)
            relative = make_label(option["relative_label"], classes=("menu-relative",))
            date_text = make_label(
                option["date_label"], xalign=1.0, classes=("menu-date",)
            )
            item_box.pack_start(relative, False, False, 0)
            item_box.pack_end(date_text, False, False, 0)
            item.add(item_box)
            item.connect("activate", self._on_day_selected, option["day"])
            self.date_menu.append(item)
            self.date_menu_items[option["day"]] = (item, relative)
        self.date_menu.show_all()
        self.date_button.set_popup(self.date_menu)
        title_row.pack_start(self.date_button, False, False, 0)

        left.pack_start(title_row, False, False, 0)
        self.date_label = make_label("", classes=("dim",))
        left.pack_start(self.date_label, False, False, 0)
        row.pack_start(left, True, True, 0)

        right = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        status_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=6)
        self.status_label = make_label("● WAITING", xalign=1.0, classes=("stale",))
        self.refresh_button = Gtk.Button(label="⟳")
        self.refresh_button.set_relief(Gtk.ReliefStyle.NONE)
        self.refresh_button.set_tooltip_text("Refresh now")
        self.refresh_button.set_can_focus(False)
        self.refresh_button.get_style_context().add_class("refresh")
        self.refresh_button.connect("clicked", self._on_refresh_clicked)
        status_row.pack_start(self.status_label, False, False, 0)
        status_row.pack_end(self.refresh_button, False, False, 0)
        self.updated_label = make_label("updated --:--:--", xalign=1.0, classes=("dim",))
        right.pack_start(status_row, False, False, 0)
        right.pack_start(self.updated_label, False, False, 0)
        row.pack_end(right, False, False, 0)
        self.card.pack_start(row, False, False, 0)
        self._update_date_header()
        self._update_menu_selection()

    def _update_date_header(self):
        option = self.date_option_map.get(self.displayed_day)
        label = option["relative_label"] if option else self.displayed_day
        self.date_button_label.set_text("{} ▾".format(label))
        if option:
            self.date_label.set_text(
                "{} · {}".format(option["date_label"], oru.TIMEZONE)
            )

    def _update_menu_selection(self):
        for day, (item, _relative) in self.date_menu_items.items():
            context = item.get_style_context()
            if day == self.selected_day:
                context.add_class("menu-current")
            else:
                context.remove_class("menu-current")

    def _on_day_selected(self, _item, day):
        if day == self.selected_day:
            return
        self.selected_day = day
        self._update_menu_selection()
        option = self.date_option_map.get(day) or {}
        day_label = option.get("relative_label", day)
        cached = oru.load_day_state(day)
        if cached:
            self.apply(cached, None)
        else:
            self._set_status("● LOADING", "stale")
            self._set_message("Loading {} data...".format(day_label), "dim")
        if self.day_callback:
            self.day_callback(day)

    def _kpi_box(self, title):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        box.get_style_context().add_class("kpi")
        box.pack_start(make_label(title, classes=("kpi-label",)), False, False, 0)
        return box

    def _build_kpis(self):
        row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        row.set_homogeneous(True)

        cost_box = self._kpi_box("COST")
        self.cost_usd_label = make_label("--", classes=("kpi-value",))
        self.cost_eur_label = make_label("", classes=("kpi-sub",))
        cost_box.pack_start(self.cost_usd_label, False, False, 0)
        cost_box.pack_start(self.cost_eur_label, False, False, 0)
        row.pack_start(cost_box, True, True, 0)

        tokens_box = self._kpi_box("TOKENS")
        self.tokens_value_label = make_label("--", classes=("kpi-value",))
        self.tokens_sub_label = make_label("", classes=("kpi-sub",))
        tokens_box.pack_start(self.tokens_value_label, False, False, 0)
        tokens_box.pack_start(self.tokens_sub_label, False, False, 0)
        row.pack_start(tokens_box, True, True, 0)

        avg_box = self._kpi_box("AVG / 1M TOKENS")
        self.avg_usd_label = make_label("--", classes=("kpi-value",))
        self.avg_eur_label = make_label("", classes=("kpi-sub",))
        avg_box.pack_start(self.avg_usd_label, False, False, 0)
        avg_box.pack_start(self.avg_eur_label, False, False, 0)
        row.pack_start(avg_box, True, True, 0)

        speed_box = self._kpi_box("OUTPUT SPEED")
        self.speed_value_label = make_label("--", classes=("kpi-value",))
        self.speed_sub_label = make_label("", classes=("kpi-sub",))
        speed_box.pack_start(self.speed_value_label, False, False, 0)
        speed_box.pack_start(self.speed_sub_label, False, False, 0)
        row.pack_start(speed_box, True, True, 0)

        self.card.pack_start(row, False, False, 0)

    def _build_stats(self):
        self.stats_label = make_label("", classes=("dim",), wrap=True, width_chars=86)
        self.card.pack_start(self.stats_label, False, False, 0)

    def _grid_pair(self, title, keys):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
        box.pack_start(
            make_label("<b>{}</b>".format(escape(title)), classes=("section",)),
            False,
            False,
            0,
        )
        grid = Gtk.Grid(column_spacing=10, row_spacing=1)
        values = []
        for index, key in enumerate(keys):
            key_label = make_label(key, classes=("key",))
            value_label = make_label("--", classes=("value",))
            grid.attach(key_label, 0, index, 1, 1)
            grid.attach(value_label, 1, index, 1, 1)
            values.append(value_label)
        box.pack_start(grid, False, False, 0)
        return box, values

    def _build_breakdowns(self):
        columns = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=18)
        columns.set_homogeneous(True)

        token_box, token_values = self._grid_pair(
            "Token breakdown",
            ["Prompt total", "Prompt cached", "Prompt uncached", "Completion", "Total tokens"],
        )
        (
            self.token_prompt_label,
            self.token_cached_label,
            self.token_uncached_label,
            self.token_completion_label,
            self.token_total_label,
        ) = token_values
        columns.pack_start(token_box, True, True, 0)

        cost_box, cost_values = self._grid_pair(
            "Spend & cache",
            [
                "Spend (USD)",
                "Spend (EUR)",
                "Credits left",
                "Avg / 1M tokens",
                "Cache saved",
                "Requests",
            ],
        )
        (
            self.cost_spend_label,
            self.cost_eur_value_label,
            self.credits_left_label,
            self.cost_avg_label,
            self.cost_saved_label,
            self.cost_requests_label,
        ) = cost_values
        columns.pack_start(cost_box, True, True, 0)

        self.card.pack_start(columns, False, False, 0)

    def _build_providers(self):
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=3)
        head_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL)
        head_row.pack_start(
            make_label("<b>By provider</b>", classes=("section",)), False, False, 0
        )
        head_row.pack_end(make_label("USD", classes=("dim",)), False, False, 0)
        box.pack_start(head_row, False, False, 0)
        self.provider_header = make_label(
            TABLE_FORMAT.format(
                "Provider", "Req", "Tokens", "Cost", "$/1M", "$/req", "tok/s", "Cache"
            ),
            classes=("table-head",),
        )
        self.provider_body = make_label("", classes=("table",))
        box.pack_start(self.provider_header, False, False, 0)
        box.pack_start(self.provider_body, False, False, 0)
        self.card.pack_start(box, False, False, 0)

    def _build_footer(self):
        self.error_label = make_label("", classes=("error",), wrap=True, width_chars=86)
        self.card.pack_start(self.error_label, False, False, 0)
        self.footer_label = make_label("", classes=("dim",), wrap=True, width_chars=86)
        self.card.pack_start(self.footer_label, False, False, 0)

    def _set_status(self, text, css_class):
        self.status_label.set_text(text)
        context = self.status_label.get_style_context()
        for name in ("live", "history", "stale", "offline"):
            context.remove_class(name)
        context.add_class(css_class)

    def _set_message(self, text, css_class):
        self.error_label.set_text(text)
        context = self.error_label.get_style_context()
        for name in ("error", "warn", "dim"):
            context.remove_class(name)
        context.add_class(css_class)

    def set_refresh_callback(self, callback):
        self.refresh_callback = callback

    def set_day_callback(self, callback):
        self.day_callback = callback

    def _on_refresh_clicked(self, _button):
        if not self.refresh_callback:
            return
        self._set_status("● REFRESHING", "stale")
        self._set_message("Refreshing OpenRouter data...", "dim")
        self.refresh_callback()

    def _clear_values(self):
        for label in (
            self.cost_usd_label,
            self.tokens_value_label,
            self.avg_usd_label,
            self.speed_value_label,
            self.token_prompt_label,
            self.token_cached_label,
            self.token_uncached_label,
            self.token_completion_label,
            self.token_total_label,
            self.cost_spend_label,
            self.cost_eur_value_label,
            self.credits_left_label,
            self.cost_avg_label,
            self.cost_saved_label,
            self.cost_requests_label,
        ):
            label.set_text("--")
        for label in (
            self.cost_eur_label,
            self.tokens_sub_label,
            self.avg_eur_label,
            self.speed_sub_label,
            self.stats_label,
            self.provider_body,
            self.footer_label,
        ):
            label.set_text("")

    def show_waiting(self, message=None):
        self._set_status("● WAITING", "stale")
        self.updated_label.set_text("updated --:--:--")
        self._set_message(message or "Waiting for OpenRouter data...", "warn")
        self._clear_values()

    def apply(self, state, error=None):
        today = oru.local_now().date().isoformat()
        selected_day = self.selected_day
        if not state or state.get("day") != selected_day:
            option = self.date_option_map.get(selected_day) or {}
            day_label = option.get("relative_label", selected_day)
            if self.displayed_day != selected_day:
                if error:
                    self._set_status("● STALE", "stale")
                    self._set_message(error, "error")
                else:
                    self._set_status("● LOADING", "stale")
                    self._set_message(
                        "Loading {} data...".format(day_label), "dim"
                    )
                return
            if error:
                message = error
            elif selected_day == today:
                message = "Waiting for today's data..."
            else:
                message = "Loading {} data...".format(day_label)
            self.show_waiting(message)
            return

        self.displayed_day = state.get("day")
        self._update_date_header()
        updated_at = float(state.get("updated_at") or 0)
        age = max(0.0, time.time() - updated_at)
        live_error = error
        if (
            not live_error
            and state.get("last_error")
            and float(state.get("last_attempt") or 0) > updated_at
        ):
            live_error = state.get("last_error")

        is_today = state.get("day") == today
        if live_error:
            offline = age > STALE_AFTER
            self._set_status(
                "● OFFLINE" if offline else "● STALE",
                "offline" if offline else "stale",
            )
        elif not is_today:
            self._set_status("● HISTORY", "history")
        elif age > STALE_AFTER:
            self._set_status("● STALE", "stale")
        else:
            self._set_status("● LIVE", "live")

        updated_text = datetime.fromtimestamp(updated_at).strftime("%H:%M:%S")
        self.updated_label.set_text(
            "{} {}".format("updated" if is_today else "fetched", updated_text)
        )
        self.date_label.set_text(
            "{} · {}".format(state.get("date_label", ""), state.get("timezone", ""))
        )

        rate = float(state.get("fx_rate") or 0) or None
        cost_usd = float(state.get("cost_usd") or 0)
        avg_usd = float(state.get("avg_usd_per_m") or 0)
        tokens_total = int(state.get("tokens_total") or 0)
        prompt = int(state.get("tokens_prompt") or 0)
        completion = int(state.get("tokens_completion") or 0)
        cached = int(state.get("cached_tokens") or 0)
        uncached = int(state.get("uncached_tokens") or 0)
        reasoning = int(state.get("reasoning_tokens") or 0)
        hit = float(state.get("cache_hit_rate") or 0)
        requests = int(state.get("requests") or 0)
        saved = float(state.get("cache_saved_usd") or 0)
        speed = float(state.get("tokens_per_second") or 0)
        avg_generation_s = float(state.get("avg_generation_time_ms") or 0) / 1000.0

        self.cost_usd_label.set_text(oru.fmt_money(cost_usd, "$"))
        self.cost_eur_label.set_text(
            "≈ €{:.4f}".format(cost_usd * rate) if rate else "EUR rate unavailable"
        )
        self.tokens_value_label.set_text(oru.fmt_tokens(tokens_total, 2))
        self.tokens_sub_label.set_text(
            "{} in + {} out".format(
                oru.fmt_tokens(prompt, 2), oru.fmt_tokens(completion, 2)
            )
        )
        self.avg_usd_label.set_text(oru.fmt_avg(avg_usd, "$"))
        self.avg_eur_label.set_text(
            "≈ {}".format(oru.fmt_avg(avg_usd * rate, "€"))
            if rate
            else "EUR rate unavailable"
        )
        self.speed_value_label.set_text(
            "{} tok/s".format(oru.fmt_speed(speed)) if speed > 0 else "—"
        )
        self.speed_sub_label.set_text(
            "{:.2f} s/req".format(avg_generation_s)
            if avg_generation_s > 0
            else "no timing data"
        )

        self.stats_label.set_markup(
            "{} requests · cache hit {:.1f}% · cache saved "
            "<span foreground=\"#a6e3a1\">{}</span>".format(
                requests, hit * 100, escape(oru.fmt_money(saved, "$"))
            )
        )

        self.token_prompt_label.set_text(oru.fmt_tokens(prompt, 2))
        self.token_cached_label.set_text(
            "{} ({:.1f}%)".format(oru.fmt_tokens(cached, 2), hit * 100)
        )
        self.token_uncached_label.set_text(
            "{} ({:.1f}%)".format(oru.fmt_tokens(uncached, 2), max(0.0, 1 - hit) * 100)
        )
        self.token_completion_label.set_text(
            "{} ({} reasoning)".format(
                oru.fmt_tokens(completion, 2), oru.fmt_tokens(reasoning, 1)
            )
        )
        self.token_total_label.set_text(oru.fmt_tokens(tokens_total, 2))

        self.cost_spend_label.set_text(oru.fmt_money(cost_usd, "$"))
        self.cost_eur_value_label.set_text(
            "€{:.4f}".format(cost_usd * rate) if rate else "—"
        )
        credits_remaining = state.get("credits_remaining_usd")
        credits_topup = state.get("credits_topup_usd")
        if credits_remaining is None:
            self.credits_left_label.set_text("—")
        elif credits_topup is None:
            self.credits_left_label.set_text(oru.fmt_money(credits_remaining, "$"))
        else:
            self.credits_left_label.set_text(
                "{}/{}".format(
                    oru.fmt_money(credits_remaining, "$"),
                    oru.fmt_money(credits_topup, "$"),
                )
            )
        if rate:
            self.cost_avg_label.set_text(
                "{} ({})".format(
                    oru.fmt_avg(avg_usd, "$"), oru.fmt_avg(avg_usd * rate, "€")
                )
            )
        else:
            self.cost_avg_label.set_text(oru.fmt_avg(avg_usd, "$"))
        self.cost_saved_label.set_text(
            oru.fmt_money(saved, "$")
            + (" (≈ €{:.2f})".format(saved * rate) if rate else "")
        )
        self.cost_requests_label.set_text(str(requests))

        rows = provider_rows(state.get("providers") or [])
        if rows:
            lines = []
            for item in rows:
                name = str(item.get("provider") or "Unknown")
                if len(name) > 17:
                    name = name[:16] + "…"
                request_count = int(item.get("request_count") or 0)
                total_usage = float(item.get("total_usage") or 0)
                cost_per_request = total_usage / request_count if request_count else 0.0
                lines.append(
                    TABLE_FORMAT.format(
                        name,
                        str(request_count),
                        oru.fmt_tokens(item.get("tokens_total"), 2),
                        oru.fmt_money(total_usage, "$"),
                        oru.fmt_avg(item.get("avg_usd_per_m"), "$"),
                        oru.fmt_money(cost_per_request, "$"),
                        oru.fmt_speed(item.get("tokens_per_second")),
                        "{:.1f}%".format(float(item.get("cache_hit_rate") or 0) * 100),
                    )
                )
            self.provider_body.set_text("\n".join(lines))
        else:
            if is_today:
                self.provider_body.set_text("No requests yet today")
            else:
                self.provider_body.set_text(
                    "No requests on {}".format(state.get("date_label", "this day"))
                )

        footer_lines = [
            "Source: OpenRouter Activity API · Helium CDP {}:{} · poll 5 s".format(
                oru.CDP_HOST, oru.CDP_PORT
            ),
            "tok/s = completion tokens (incl. reasoning) ÷ avg generation time.",
            "Cache saved = OpenRouter usage_cache credit vs uncached input.",
        ]
        if rate:
            footer_lines.append(
                "FX: 1 USD = {:.4f} EUR ({})".format(
                    rate, state.get("fx_date") or "ECB"
                )
            )
        else:
            footer_lines.append("FX: USD to EUR rate unavailable")
        self.footer_label.set_text("\n".join(footer_lines))

        if live_error:
            message = live_error
            if age > 1:
                message += " · showing data from {}".format(updated_text)
            self._set_message(message, "error")
        elif is_today and age > STALE_AFTER:
            self._set_message(
                "No fresh data for {}s · check Helium and openrouter.ai login".format(
                    int(age)
                ),
                "warn",
            )
        else:
            self._set_message("", "dim")


def start_updater(apply_callback, control):
    stop_event = threading.Event()

    def worker():
        last_signature = None
        last_fetch = 0.0
        while not stop_event.is_set():
            selected_day, day_changed, forced = control.take_events()
            state = oru.load_day_state(selected_day)
            today = oru.local_now().date().isoformat()
            error = None
            now = time.time()
            if selected_day == today:
                if state and state.get("day") == today:
                    age = now - float(state.get("updated_at") or 0)
                else:
                    age = 10 ** 9
                should_fetch = forced or (
                    age > 12.0 and now - last_fetch >= MIN_FETCH_INTERVAL
                )
            else:
                age = 0.0
                should_fetch = (
                    forced
                    or day_changed
                    or (state is None and now - last_fetch >= MIN_FETCH_INTERVAL)
                )
            if should_fetch:
                last_fetch = now
                try:
                    fresh = oru.fetch_state(selected_day)
                    oru.save_day_state(fresh)
                    state = fresh
                    age = 0.0
                except Exception as exc:
                    error = oru.friendly_error(exc)
            if selected_day != control.get_day():
                continue
            signature = None
            if state:
                signature = (
                    state.get("day"),
                    state.get("updated_at"),
                    state.get("last_error"),
                    state.get("last_attempt"),
                    state.get("cost_usd"),
                    state.get("tokens_total"),
                    state.get("requests"),
                    state.get("fx_rate"),
                    state.get("credits_remaining_usd"),
                    state.get("credits_topup_usd"),
                    len(state.get("providers") or []),
                )
            if forced or day_changed:
                last_signature = None
            combined = (selected_day, signature, error)
            if combined != last_signature:
                last_signature = combined
                GLib.idle_add(apply_callback, state, error)
            stop_event.wait(1.0)

    thread = threading.Thread(target=worker, daemon=True)
    thread.start()
    return stop_event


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
    popup_width = min(620, max(500, int(screen_width * 0.46)))
    control = UpdaterControl()
    view = PopupView(popup_width, control.get_day())
    view.set_refresh_callback(control.refresh)
    view.set_day_callback(control.select_day)
    view.apply(oru.load_day_state(view.selected_day), None)

    css = Gtk.CssProvider()
    css.load_from_data(CSS.encode("utf-8"))
    # Win over the global menu rule in ~/.config/gtk-3.0/gtk.css for this popup.
    Gtk.StyleContext.add_provider_for_screen(
        Gdk.Screen.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1
    )

    def quit_on_click(*_args):
        Gtk.main_quit()
        return True

    view.card.connect("button-press-event", quit_on_click)

    windows = []
    for monitor in monitors:
        window = Gtk.Window()
        window.set_title("OpenRouter Usage")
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
        GtkLayerShell.set_namespace(window, "openrouter-popup")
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
            view.card.set_halign(Gtk.Align.END)
            view.card.set_valign(Gtk.Align.START)
            view.card.set_margin_top(27)
            view.card.set_margin_end(4)
            overlay.add(view.card)
            overlay.connect("button-press-event", quit_on_click)
            window.add(overlay)
        else:
            window.add(Gtk.Box())

        window.add_events(Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.KEY_PRESS_MASK)
        window.connect("button-press-event", quit_on_click)
        window.connect(
            "key-press-event",
            lambda _widget, event: Gtk.main_quit()
            if event.keyval == Gdk.KEY_Escape
            else False,
        )
        window.connect("destroy", Gtk.main_quit)
        windows.append(window)

    for window in windows:
        window.show_all()
    if windows:
        windows[0].present()

    stop_event = start_updater(view.apply, control)
    try:
        Gtk.main()
    finally:
        stop_event.set()
    return 0


if __name__ == "__main__":
    sys.exit(main())
