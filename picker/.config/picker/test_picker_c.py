#!/usr/bin/python3
"""Focused CLI tests for the native picker."""

import fcntl
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

PICKER = Path(__file__).with_name("picker")


class NativePickerTest(unittest.TestCase):
    def run_picker(self, *args):
        return subprocess.run(
            [str(PICKER), *args],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )

    def test_bad_provider_arguments_report_errors(self):
        missing = self.run_picker("--list")
        self.assertEqual(missing.returncode, 2)
        self.assertIn("--provider", missing.stderr)

        unknown = self.run_picker("--provider", "nope", "--list")
        self.assertEqual(unknown.returncode, 2)
        self.assertIn("Unknown picker provider", unknown.stderr)

    def test_locked_provider_blocks_second_instance(self):
        with tempfile.TemporaryDirectory() as runtime_dir:
            lock_path = Path(runtime_dir) / "picker-applications.lock"
            with open(lock_path, "w", encoding="utf-8") as lock_file:
                fcntl.flock(lock_file.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                env = os.environ.copy()
                env["XDG_RUNTIME_DIR"] = runtime_dir
                result = subprocess.run(
                    [str(PICKER), "--provider", "applications"],
                    capture_output=True,
                    text=True,
                    timeout=5,
                    check=False,
                    env=env,
                )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "")
        self.assertEqual(result.stderr, "")

    def test_application_rows_and_actions_are_listed(self):
        result = self.run_picker("--provider", "applications", "--list")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        self.assertGreater(len(lines), 4)
        self.assertTrue(any(not line.startswith("  ") for line in lines))
        self.assertTrue(any(line.startswith("  Action: ") for line in lines))

    def test_vpn_countries_are_listed_with_connect_action(self):
        countries = subprocess.run(
            ["/usr/bin/nordvpn", "countries"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if countries.returncode != 0 or not countries.stdout.strip():
            self.skipTest("nordvpn country list unavailable")
        result = self.run_picker("--provider", "vpn-countries", "--list")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        rows = [line for line in lines if line and not line.startswith("  ")]
        self.assertGreater(len(rows), 20)
        self.assertTrue(set(rows) & set(countries.stdout.splitlines()))
        self.assertIn("  Action: Connect", lines)

    def test_tmux_rows_have_details_when_sessions_exist(self):
        sessions = subprocess.run(
            ["/usr/bin/tmux", "list-sessions"],
            capture_output=True,
            timeout=3,
            check=False,
        )
        if sessions.returncode != 0:
            self.skipTest("no tmux server")
        result = self.run_picker("--provider", "tmux-sessions", "--list")
        self.assertEqual(result.returncode, 0, result.stderr)
        lines = result.stdout.splitlines()
        rows = [
            line for line in lines if not line.startswith("  ") and " | " in line
        ]
        self.assertTrue(rows)
        self.assertTrue(any("  Timing: " in line for line in lines))
        for row in rows:
            meta = row.split(" | ", 1)[1]
            self.assertEqual(len(meta.split("\t")), 4, row)


if __name__ == "__main__":
    unittest.main()
