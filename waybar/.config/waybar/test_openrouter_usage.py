#!/usr/bin/python3
"""Focused tests for openrouter_usage.py."""

import importlib.util
import json
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest import mock
from zoneinfo import ZoneInfo

SCRIPT = Path(__file__).with_name("openrouter_usage.py")
SPEC = importlib.util.spec_from_file_location("openrouter_usage", SCRIPT)
OPENROUTER_USAGE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(OPENROUTER_USAGE)


class FakeWebSocket:
    def __init__(self, url, timeout=6.0):
        self.sent = []
        self.messages = [
            json.dumps({"id": 1, "result": {}}),
            json.dumps({"id": 2, "result": {"result": {"value": 42}}}),
        ]
        self.closed = False

    def send(self, text):
        self.sent.append(json.loads(text))

    def recv(self):
        return self.messages.pop(0)

    def close(self):
        self.closed = True


class OpenRouterUsageTest(unittest.TestCase):
    def test_cdp_evaluate_wakes_frozen_tab_before_evaluating(self):
        socket = FakeWebSocket("ws://localhost:9222")
        with mock.patch.object(
            OPENROUTER_USAGE, "SimpleWebSocket", return_value=socket
        ):
            result = OPENROUTER_USAGE.cdp_evaluate("ws://localhost:9222", "1+1")

        self.assertEqual(result, 42)
        self.assertEqual(
            [message["method"] for message in socket.sent],
            ["Page.setWebLifecycleState", "Runtime.evaluate"],
        )
        self.assertEqual(socket.sent[0]["params"], {"state": "active"})
        self.assertEqual(socket.sent[1]["params"]["expression"], "1+1")
        self.assertTrue(socket.closed)

    def test_acquire_replaces_discarded_tab(self):
        dead = {
            "id": "dead",
            "type": "page",
            "url": "https://openrouter.ai/logs#waybar-usage",
            "webSocketDebuggerUrl": "ws://dead",
        }
        fresh = {
            "id": "fresh",
            "type": "page",
            "url": "https://openrouter.ai/logs#waybar-usage",
            "webSocketDebuggerUrl": "ws://fresh",
        }

        def fake_evaluate(ws_url, expression, timeout=6.0):
            if ws_url == "ws://dead":
                raise OPENROUTER_USAGE.OpenRouterError(
                    "OpenRouter query failed: timed out"
                )
            return "https://openrouter.ai/logs#waybar-usage"

        with mock.patch.object(
            OPENROUTER_USAGE, "cdp_json", return_value=[dead]
        ), mock.patch.object(
            OPENROUTER_USAGE, "cdp_evaluate", side_effect=fake_evaluate
        ), mock.patch.object(
            OPENROUTER_USAGE, "close_tab"
        ) as close_tab, mock.patch.object(
            OPENROUTER_USAGE, "create_dedicated_tab", return_value=fresh
        ) as create_tab:
            tab, created = OPENROUTER_USAGE.acquire_dedicated_tab()

        self.assertEqual(tab, fresh)
        self.assertTrue(created)
        close_tab.assert_called_once_with("dead")
        create_tab.assert_called_once_with()

    def test_date_picker_shows_today_and_seven_previous_days(self):
        options = OPENROUTER_USAGE.date_picker_options("2026-12-29")

        self.assertEqual(len(options), OPENROUTER_USAGE.PICKER_MAX_DAYS)
        self.assertEqual(
            [option["relative_label"] for option in options[:4]],
            ["Today", "1 day ago", "2 days ago", "3 days ago"],
        )
        self.assertEqual(options[-1]["relative_label"], "7 days ago")
        self.assertEqual(options[0]["day"], "2026-12-29")
        self.assertEqual(options[0]["date_label"], "Tue 29 Dec 2026")
        self.assertEqual(options[-1]["day"], "2026-12-22")

    def test_historical_query_uses_selected_day_end_bound(self):
        window = OPENROUTER_USAGE.day_window("2026-12-28")
        expression = OPENROUTER_USAGE.build_query_expression(window)

        self.assertEqual(window["day"], "2026-12-28")
        self.assertEqual(window["date_label"], "Mon 28 Dec 2026")
        self.assertIn("\"end\": {}".format(json.dumps(window["end"])), expression)
        self.assertNotIn("\"end\": {}".format(json.dumps(window["start"])), expression)

    def test_day_state_cache_does_not_overwrite_today_state(self):
        fixed_now = datetime(2026, 12, 29, 12, tzinfo=ZoneInfo(OPENROUTER_USAGE.TIMEZONE))
        with tempfile.TemporaryDirectory() as tmp:
            today_state = {"day": "2026-12-29", "cost_usd": 1.0}
            past_state = {"day": "2026-12-28", "cost_usd": 2.0}
            with mock.patch.object(OPENROUTER_USAGE, "CACHE_DIR", tmp), mock.patch.object(
                OPENROUTER_USAGE, "STATE_FILE", str(Path(tmp) / "state.json")
            ), mock.patch.object(
                OPENROUTER_USAGE, "local_now", return_value=fixed_now
            ):
                OPENROUTER_USAGE.save_day_state(today_state)
                OPENROUTER_USAGE.save_day_state(past_state)

                self.assertEqual(
                    OPENROUTER_USAGE.load_day_state("2026-12-29"), today_state
                )
                self.assertEqual(
                    OPENROUTER_USAGE.load_day_state("2026-12-28"), past_state
                )
                self.assertEqual(
                    OPENROUTER_USAGE.read_json_file(str(Path(tmp) / "state.json")),
                    today_state,
                )


if __name__ == "__main__":
    unittest.main()
