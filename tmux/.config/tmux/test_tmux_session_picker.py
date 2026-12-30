#!/usr/bin/python3
"""Focused tests for tmux-session-picker.py."""

import datetime
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).with_name("tmux-session-picker.py")
SPEC = importlib.util.spec_from_file_location("tmux_session_picker", SCRIPT)
PICKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(PICKER)


def pane(command, path, title, pi_file="", window_index=1, active=True):
    return {
        "window_index": window_index,
        "window_name": "Window",
        "window_active": active,
        "pane_index": 1,
        "pane_active": True,
        "command": command,
        "path": path,
        "title": title,
        "pi_session_file": pi_file,
    }


class TmuxSessionPickerTest(unittest.TestCase):
    def test_rows_sort_newest_first_and_include_summaries(self):
        base = int(datetime.datetime(2026, 12, 28, 22, 0).timestamp())
        sessions = [
            {
                "name": "old",
                "created": base,
                "activity": base,
                "last_attached": base,
                "attached": 0,
                "windows": 1,
            },
            {
                "name": "88",
                "created": base + 60,
                "activity": base + 3600,
                "last_attached": base + 3000,
                "attached": 1,
                "windows": 1,
            },
            {
                "name": "quick-terminal",
                "created": base + 120,
                "activity": base + 1800,
                "last_attached": base + 1700,
                "attached": 1,
                "windows": 1,
            },
        ]
        panes = {
            "old": [pane("zsh", "/home/mobe", "arch")],
            "88": [
                pane(
                    "pi-bolt",
                    "/home/mobe/Projects/empty",
                    "Pi-Bolt - empty",
                    "/tmp/pi-session.jsonl",
                )
            ],
            "quick-terminal": [
                pane(
                    "./ctv",
                    "/home/mobe/Projects/circumflex-tv",
                    "ctv — Stremio terminal",
                )
            ],
        }
        now = datetime.datetime(2026, 12, 28, 23, 30)

        rows = PICKER.build_rows(
            sessions,
            panes,
            sort_key="recent",
            pi_loader=lambda _path: "fix the tmux picker",
            capture_loader=lambda _session: "",
            now=now,
        )

        self.assertEqual([row["name"] for row in rows], ["88", "quick-terminal", "old"])
        self.assertIn("fix the tmux picker", rows[0]["summary"])
        self.assertNotIn("↳", rows[0]["summary"])
        self.assertIn("attached", rows[0]["line"])
        self.assertIn("ctv — Stremio terminal", rows[1]["summary"])
        self.assertIn("zsh ~", rows[2]["summary"])

        created_rows = PICKER.build_rows(
            sessions,
            panes,
            sort_key="created",
            pi_loader=lambda _path: "fix the tmux picker",
            capture_loader=lambda _session: "",
            now=now,
        )
        self.assertEqual(
            [row["name"] for row in created_rows],
            ["quick-terminal", "88", "old"],
        )

    def test_session_summary_uses_last_assistant_response(self):
        with tempfile.TemporaryDirectory() as tmp:
            session_file = Path(tmp) / "session.jsonl"
            records = [
                {
                    "type": "message",
                    "message": {"role": "assistant", "content": "Old response"},
                },
                {
                    "type": "message",
                    "message": {
                        "role": "assistant",
                        "content": [
                            {
                                "type": "text",
                                "text": "Renamed. The daemon is now at `/home/mobe/.local/bin/hypr-double-tap.py`.",
                            }
                        ],
                    },
                },
                {
                    "type": "message",
                    "message": {"role": "user", "content": "We name."},
                },
            ]
            session_file.write_text("\n".join(json.dumps(record) for record in records) + "\n")

            self.assertEqual(
                PICKER.last_session_summary(str(session_file)),
                "Renamed. The daemon is now at /home/mobe/.local/bin/hypr-double-tap.py.",
            )

            session_file.write_text(
                json.dumps(
                    {
                        "type": "message",
                        "message": {"role": "user", "content": "rrefresh waybar now"},
                    }
                )
                + "\n"
            )
            self.assertEqual(
                PICKER.last_session_summary(str(session_file)),
                "rrefresh waybar now",
            )

    def test_finds_existing_ghostty_window_and_moves_and_focuses_it(self):
        hypr_clients = [
            {
                "address": "0xabc",
                "pid": 50,
                "class": "com.mitchellh.ghostty",
                "workspace": {"id": 2},
                "focusHistoryID": 1,
            },
            {
                "address": "0xdef",
                "pid": 70,
                "class": "com.mitchellh.ghostty",
                "workspace": {"id": 1},
                "focusHistoryID": 4,
            },
        ]
        tmux_clients = [
            {"session": "88", "pid": 101, "tty": "/dev/pts/1"},
            {"session": "86", "pid": 201, "tty": "/dev/pts/2"},
        ]
        parents = {101: 50, 50: 1, 201: 1}

        window = PICKER.find_ghostty_window(
            "88",
            tmux_clients,
            hypr_clients,
            ppid_lookup=lambda pid: parents.get(pid, 1),
            active_workspace_id=1,
        )

        self.assertIsNotNone(window)
        self.assertEqual(window["address"], "0xabc")

        calls = []
        PICKER.focus_existing_window(window, "1", dispatch=calls.append)
        self.assertEqual(
            calls,
            [
                'hl.dsp.window.move({ workspace = "1", follow = false, window = "address:0xabc" })',
                'hl.dsp.focus({ window = "address:0xabc" })',
            ],
        )
        self.assertIsNone(
            PICKER.find_ghostty_window(
                "86",
                tmux_clients,
                hypr_clients,
                ppid_lookup=lambda pid: parents.get(pid, 1),
                active_workspace_id=1,
            )
        )

    def test_target_workspace_avoids_closed_laptop_and_off_monitors(self):
        monitors = [
            {
                "name": "HDMI-A-1",
                "dpmsStatus": True,
                "activeWorkspace": {"id": 1, "name": "1"},
            },
            {
                "name": "eDP-1",
                "dpmsStatus": False,
                "activeWorkspace": {"id": 2, "name": "2"},
            },
        ]
        laptop_workspace = {"id": 2, "name": "2", "monitor": "eDP-1"}
        hdmi_workspace = {"id": 1, "name": "1", "monitor": "HDMI-A-1"}

        self.assertEqual(
            PICKER.target_workspace(laptop_workspace, monitors),
            {"id": 1, "name": "1"},
        )
        self.assertEqual(
            PICKER.target_workspace(hdmi_workspace, monitors),
            hdmi_workspace,
        )

        off_monitor_workspace = {"id": 3, "name": "3", "monitor": "DISPLAY-OFF"}
        monitors.append(
            {
                "name": "DISPLAY-OFF",
                "dpmsStatus": False,
                "activeWorkspace": {"id": 3, "name": "3"},
            }
        )
        self.assertEqual(
            PICKER.target_workspace(off_monitor_workspace, monitors),
            {"id": 1, "name": "1"},
        )

    def test_launches_new_ghostty_attached_to_session_without_tmux_env(self):
        captured = {}

        def fake_popen(command, **kwargs):
            captured["command"] = command
            captured["kwargs"] = kwargs
            return object()

        with mock.patch.dict(
            PICKER.os.environ,
            {"PATH": "/usr/bin", "TMUX": "/tmp/tmux", "TMUX_PANE": "%1"},
            clear=True,
        ):
            command = PICKER.launch_ghostty("88", popen=fake_popen)

        self.assertEqual(
            command,
            [
                "/usr/bin/ghostty",
                "-e",
                "/usr/bin/tmux",
                "attach-session",
                "-t",
                "=88",
            ],
        )
        self.assertEqual(captured["command"], command)
        self.assertTrue(captured["kwargs"]["start_new_session"])
        self.assertNotIn("TMUX", captured["kwargs"]["env"])
        self.assertNotIn("TMUX_PANE", captured["kwargs"]["env"])


if __name__ == "__main__":
    unittest.main()
