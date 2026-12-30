#!/usr/bin/python3
"""Focused tests for openrouter-popup.py."""

import importlib.util
import os
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).with_name("openrouter-popup.py")
SPEC = importlib.util.spec_from_file_location("openrouter_popup", SCRIPT)
OPENROUTER_POPUP = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(OPENROUTER_POPUP)


def make_state(day, date_label, cost_usd):
    return {
        "day": day,
        "date_label": date_label,
        "timezone": OPENROUTER_POPUP.oru.TIMEZONE,
        "cost_usd": cost_usd,
        "requests": 10,
        "tokens_prompt": 800,
        "tokens_completion": 200,
        "tokens_total": 1000,
        "cached_tokens": 600,
        "uncached_tokens": 200,
        "reasoning_tokens": 0,
        "cache_hit_rate": 0.75,
        "cache_saved_usd": 0.1,
        "avg_usd_per_m": 0.1,
        "tokens_per_second": 100.0,
        "avg_generation_time_ms": 2000.0,
        "fx_rate": 0.9,
        "fx_date": "2026-12-28",
        "providers": [],
    }


@unittest.skipUnless(
    os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"),
    "requires a GTK display",
)
class OpenRouterPopupTest(unittest.TestCase):
    def test_day_switch_keeps_current_frame_until_new_state_arrives(self):
        view = OPENROUTER_POPUP.PopupView(620, "2026-12-29")
        selected = []
        view.set_day_callback(selected.append)
        view.apply(make_state("2026-12-29", "Tue 29 Dec 2026", 1.5), None)

        with mock.patch.object(
            OPENROUTER_POPUP.oru, "load_day_state", return_value=None
        ):
            view._on_day_selected(None, "2026-12-27")

        self.assertEqual(selected, ["2026-12-27"])
        self.assertEqual(view.date_button_label.get_text(), "Today ▾")
        self.assertEqual(
            view.date_label.get_text(), "Tue 29 Dec 2026 · Europe/Berlin"
        )
        self.assertEqual(view.cost_usd_label.get_text(), "$1.50")
        self.assertEqual(view.status_label.get_text(), "● LOADING")
        self.assertEqual(view.error_label.get_text(), "Loading 2 days ago data...")

        view.apply(make_state("2026-12-27", "Sun 27 Dec 2026", 2.0), None)

        self.assertEqual(view.date_button_label.get_text(), "2 days ago ▾")
        self.assertEqual(
            view.date_label.get_text(), "Sun 27 Dec 2026 · Europe/Berlin"
        )
        self.assertEqual(view.cost_usd_label.get_text(), "$2.00")
        self.assertEqual(view.status_label.get_text(), "● HISTORY")

    def test_menu_marks_only_selected_day_as_current(self):
        view = OPENROUTER_POPUP.PopupView(620, "2026-12-29")
        self.assertTrue(
            view.date_menu.get_style_context().has_class("openrouter-menu")
        )
        self.assertFalse(view.date_menu.get_reserve_toggle_size())
        self.assertTrue(
            view.date_menu_items["2026-12-29"][0]
            .get_style_context()
            .has_class("menu-current")
        )
        self.assertFalse(
            view.date_menu_items["2026-12-28"][0]
            .get_style_context()
            .has_class("menu-current")
        )

        with mock.patch.object(
            OPENROUTER_POPUP.oru, "load_day_state", return_value=None
        ):
            view._on_day_selected(None, "2026-12-28")

        self.assertFalse(
            view.date_menu_items["2026-12-29"][0]
            .get_style_context()
            .has_class("menu-current")
        )
        self.assertTrue(
            view.date_menu_items["2026-12-28"][0]
            .get_style_context()
            .has_class("menu-current")
        )

    def test_day_switch_applies_cached_state_immediately(self):
        view = OPENROUTER_POPUP.PopupView(620, "2026-12-29")
        view.apply(make_state("2026-12-29", "Tue 29 Dec 2026", 1.5), None)
        cached = make_state("2026-12-28", "Mon 28 Dec 2026", 3.0)

        with mock.patch.object(
            OPENROUTER_POPUP.oru, "load_day_state", return_value=cached
        ):
            view._on_day_selected(None, "2026-12-28")

        self.assertEqual(view.date_button_label.get_text(), "1 day ago ▾")
        self.assertEqual(
            view.date_label.get_text(), "Mon 28 Dec 2026 · Europe/Berlin"
        )
        self.assertEqual(view.cost_usd_label.get_text(), "$3.00")
        self.assertEqual(view.status_label.get_text(), "● HISTORY")


if __name__ == "__main__":
    unittest.main()
