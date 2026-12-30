#!/usr/bin/python3
"""Focused tests for the shared picker and its providers."""

import datetime
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import picker
from providers import applications, tmux_sessions


class FakeDesktopAppInfo:
    def __init__(self, filename="/tmp/fake.desktop"):
        self.filename = filename
        self.launches = []
        self.actions = []
        self.is_hidden = False
        self.show = True

    def get_filename(self):
        return self.filename

    def get_display_name(self):
        return "Helium Browser"

    def get_name(self):
        return "Helium Browser"

    def get_generic_name(self):
        return "Web Browser"

    def get_description(self):
        return "Access the Internet"

    def get_commandline(self):
        return "/usr/bin/helium %U"

    def get_keywords(self):
        return ["browser", "internet"]

    def get_categories(self):
        return "Network;WebBrowser;"

    def get_id(self):
        return "helium.desktop"

    def get_is_hidden(self):
        return self.is_hidden

    def should_show(self):
        return self.show

    def list_actions(self):
        return ["new-window", "new-private-window"]

    def get_action_name(self, action_id):
        return {
            "new-window": "New Window",
            "new-private-window": "New Incognito Window",
        }[action_id]

    def launch(self, files, context):
        self.launches.append(("default", files, context))
        return True

    def launch_action(self, action_id, context):
        self.actions.append((action_id, context))
        return True


class PickerCoreTest(unittest.TestCase):
    def test_query_matches_all_tokens_across_fields(self):
        item = picker.normalize_item(
            {
                "id": "88",
                "title": "88",
                "meta": "12-28 23:58   2w   attached   pi-bolt ~/Projects/empty",
                "search_text": "Renamed the daemon",
                "details": [{"label": "Summary", "text": "Hyprland reload passed"}],
                "actions": [{"label": "Open window", "callback": lambda: None}],
                "icon": "/tmp/icon.png",
            }
        )
        self.assertTrue(picker.matches_query(item, ""))
        self.assertTrue(picker.matches_query(item, "88 attached"))
        self.assertTrue(picker.matches_query(item, "hyprland reload"))
        self.assertTrue(picker.matches_query(item, "open window"))
        self.assertFalse(picker.matches_query(item, "88 detached"))
        self.assertEqual(item.icon, "/tmp/icon.png")

    def test_preload_env_is_removed_before_child_processes_start(self):
        with mock.patch.dict(
            picker.os.environ,
            {"LD_PRELOAD": f"{picker.LAYER_SHELL_LIB}:/tmp/other.so"},
            clear=True,
        ):
            picker._strip_layer_shell_preload()
            self.assertEqual(picker.os.environ["LD_PRELOAD"], "/tmp/other.so")
        with mock.patch.dict(
            picker.os.environ,
            {"LD_PRELOAD": picker.LAYER_SHELL_LIB},
            clear=True,
        ):
            picker._strip_layer_shell_preload()
            self.assertNotIn("LD_PRELOAD", picker.os.environ)

    def test_reexec_restores_environment_after_loading_layer_shell(self):
        env = {
            "LD_PRELOAD": f"{picker.LAYER_SHELL_LIB}:/tmp/other.so",
            "PICKER_PRELOAD_ACTIVE": "1",
            "PICKER_ORIGINAL_LD_PRELOAD": "/tmp/other.so",
        }
        with mock.patch.dict(picker.os.environ, env, clear=True), mock.patch.object(
            picker.os.path, "exists", return_value=True
        ), mock.patch.object(picker.os, "execvpe") as execvpe:
            picker._ensure_layer_shell_preload()
            execvpe.assert_not_called()
            self.assertEqual(picker.os.environ.get("LD_PRELOAD"), "/tmp/other.so")
            self.assertNotIn("PICKER_PRELOAD_ACTIVE", picker.os.environ)
            self.assertNotIn("PICKER_ORIGINAL_LD_PRELOAD", picker.os.environ)


class ApplicationsProviderTest(unittest.TestCase):
    def test_build_item_exposes_details_actions_and_callbacks(self):
        info = FakeDesktopAppInfo()
        with mock.patch.object(applications, "record_launch") as record:
            item = applications.build_item(info, count=7)
            item["default_action"]()
            for action in item["actions"]:
                action["callback"]()

        self.assertEqual(item["title"], "Helium Browser")
        self.assertEqual(item["meta"], "")
        self.assertEqual(item["details"], [])
        self.assertEqual(
            [action["label"] for action in item["actions"]],
            ["New Window", "New Incognito Window"],
        )
        self.assertIn("browser", item["search_text"])
        self.assertIn("New Incognito Window", item["search_text"])
        self.assertEqual(info.launches, [("default", [], None)])
        self.assertEqual(
            info.actions,
            [("new-window", None), ("new-private-window", None)],
        )
        self.assertEqual(record.call_count, 3)

    def test_load_items_uses_launch_counts_for_order(self):
        first = FakeDesktopAppInfo("/tmp/first.desktop")
        first.get_display_name = lambda: "Zed"
        second = FakeDesktopAppInfo("/tmp/second.desktop")
        second.get_display_name = lambda: "Alpha"
        with mock.patch.object(
            applications, "visible_applications", return_value=[first, second]
        ), mock.patch.object(
            applications,
            "read_counts",
            return_value={"/tmp/first.desktop": 9, "/tmp/second.desktop": 1},
        ):
            items = applications.load_items()
        self.assertEqual([item["title"] for item in items], ["Zed", "Alpha"])

    def test_cache_seeds_from_wofi_and_records_launches(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache = Path(tmp) / "picker-applications"
            wofi = Path(tmp) / "wofi-drun"
            wofi.write_text("4 /tmp/fake.desktop\n", encoding="utf-8")
            info = FakeDesktopAppInfo("/tmp/fake.desktop")
            with mock.patch.object(applications, "CACHE_PATH", cache), mock.patch.object(
                applications, "WOFI_CACHE_PATH", wofi
            ):
                self.assertEqual(applications.read_counts(), {"/tmp/fake.desktop": 4})
                applications.record_launch(info)
                self.assertEqual(cache.read_text(encoding="utf-8"), "5 /tmp/fake.desktop\n")
                self.assertEqual(applications.read_counts(), {"/tmp/fake.desktop": 5})


def tmux_pane(
    command,
    path,
    title,
    pi_file="",
    window_index=1,
    window_active=True,
    window_name="Window",
):
    return {
        "window_index": window_index,
        "window_name": window_name,
        "window_active": window_active,
        "pane_index": 1,
        "pane_active": True,
        "command": command,
        "path": path,
        "title": title,
        "pi_session_file": pi_file,
    }


class TmuxSessionsProviderTest(unittest.TestCase):
    def test_items_sort_newest_and_include_expandable_details(self):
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
                "windows": 2,
            },
        ]
        panes = {
            "old": [tmux_pane("zsh", "/home/mobe", "arch")],
            "88": [
                tmux_pane(
                    "pi-bolt",
                    "/home/mobe/Projects/empty",
                    "Pi-Bolt - empty",
                    "/tmp/pi-session.jsonl",
                )
            ],
            "quick-terminal": [
                tmux_pane(
                    "zsh",
                    "/home/mobe/.config/lazygit",
                    "arch",
                    window_index=2,
                    window_active=True,
                    window_name="zsh",
                ),
                tmux_pane(
                    "./ctv",
                    "/home/mobe/Projects/circumflex-tv",
                    "ctv — Stremio terminal",
                    window_index=1,
                    window_active=False,
                    window_name="ctv",
                ),
            ],
        }
        now = datetime.datetime(2026, 12, 28, 23, 30)

        items = tmux_sessions.build_items(
            sessions,
            panes,
            sort_key="recent",
            pi_loader=lambda _path: "fix the tmux picker",
            capture_loader=lambda _session: "last command output",
            now=now,
        )

        self.assertEqual(
            [item["title"] for item in items], ["88", "quick-terminal", "old"]
        )
        self.assertIn("attached", items[0]["meta"])
        self.assertIn("1w", items[0]["meta"])
        self.assertIn("pi-bolt ~/Projects/empty", items[0]["meta"])
        self.assertEqual(
            [detail["label"] for detail in items[0]["details"]],
            ["Summary", "Windows", "Timing"],
        )
        self.assertEqual(items[0]["details"][0]["text"], "fix the tmux picker")
        windows_text = items[1]["details"][1]["text"]
        self.assertIn("1  ./ctv ~/Projects/circumflex-tv", windows_text)
        self.assertIn("2  zsh ~/.config/lazygit  (active)", windows_text)
        self.assertIn("Last output", [detail["label"] for detail in items[2]["details"]])
        self.assertIn("last command output", items[2]["search_text"])

        created = tmux_sessions.build_items(
            sessions,
            panes,
            sort_key="created",
            pi_loader=lambda _path: "",
            capture_loader=lambda _session: "",
            now=now,
        )
        self.assertEqual(
            [item["title"] for item in created], ["quick-terminal", "88", "old"]
        )
        self.assertTrue(callable(items[0]["default_action"]))

    def test_summary_uses_last_assistant_response_with_user_fallback(self):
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
            session_file.write_text(
                "\n".join(json.dumps(record) for record in records) + "\n"
            )
            self.assertEqual(
                tmux_sessions.last_session_summary(str(session_file)),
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
                tmux_sessions.last_session_summary(str(session_file)),
                "rrefresh waybar now",
            )

            session_file.write_text(
                "\n".join(
                    json.dumps(record)
                    for record in (
                        {
                            "type": "message",
                            "message": {
                                "role": "assistant",
                                "content": "Fix the picker layout.",
                            },
                        },
                        {
                            "type": "message",
                            "message": {
                                "role": "user",
                                "content": [
                                    {
                                        "type": "text",
                                        "text": "[Image: pi-clipboard-test.png]",
                                    }
                                ],
                            },
                        },
                    )
                )
                + "\n"
            )
            self.assertEqual(
                tmux_sessions.last_session_summary(str(session_file)),
                "Fix the picker layout.",
            )

    def test_finds_and_focuses_existing_ghostty_window(self):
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

        window = tmux_sessions.find_ghostty_window(
            "88",
            tmux_clients,
            hypr_clients,
            ppid_lookup=lambda pid: parents.get(pid, 1),
            active_workspace_id=1,
        )
        self.assertIsNotNone(window)
        self.assertEqual(window["address"], "0xabc")

        calls = []
        tmux_sessions.focus_existing_window(window, "1", dispatch=calls.append)
        self.assertEqual(
            calls,
            [
                'hl.dsp.window.move({ workspace = "1", follow = false, window = "address:0xabc" })',
                'hl.dsp.focus({ window = "address:0xabc" })',
            ],
        )
        self.assertIsNone(
            tmux_sessions.find_ghostty_window(
                "86",
                tmux_clients,
                hypr_clients,
                ppid_lookup=lambda pid: parents.get(pid, 1),
                active_workspace_id=1,
            )
        )

    def test_launches_new_ghostty_attached_without_tmux_env(self):
        captured = {}

        def fake_popen(command, **kwargs):
            captured["command"] = command
            captured["kwargs"] = kwargs
            return object()

        with mock.patch.dict(
            tmux_sessions.os.environ,
            {"PATH": "/usr/bin", "TMUX": "/tmp/tmux", "TMUX_PANE": "%1"},
            clear=True,
        ):
            command = tmux_sessions.launch_ghostty("88", popen=fake_popen)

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
