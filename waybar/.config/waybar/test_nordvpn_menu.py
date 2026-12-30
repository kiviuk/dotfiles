#!/usr/bin/python3
"""Focused tests for nordvpn-menu.py."""

import importlib.util
import io
import json
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).with_name("nordvpn-menu.py")
SPEC = importlib.util.spec_from_file_location("nordvpn_menu", SCRIPT)
NORDVPN_MENU = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(NORDVPN_MENU)


def completed(returncode=0, stdout="", stderr=""):
    return mock.Mock(returncode=returncode, stdout=stdout, stderr=stderr)


class FakeProcess:
    def __init__(self, stdout="", returncode=0, pid=4242):
        self.pid = pid
        self.stdout = stdout
        self.returncode = returncode
        self.input = None
        self.killed = False

    def communicate(self, input=None):
        self.input = input
        return self.stdout, ""

    def kill(self):
        self.killed = True
        self.returncode = -9

    def wait(self):
        return self.returncode


class NordvpnMenuTest(unittest.TestCase):
    def test_picker_lists_all_countries_and_connects_selected(self):
        calls = []

        def fake_run(command, *, input_text=None, timeout=10):
            calls.append(command)
            if command[:2] == ["nordvpn", "countries"]:
                return completed(stdout="Germany\nFrance\n")
            if command[:2] == ["nordvpn", "connect"]:
                return completed(stdout="Connected to Germany")
            raise AssertionError(command)

        process = FakeProcess(stdout="Germany\n")
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "picker.pid"
            with (
                mock.patch.object(NORDVPN_MENU, "PICKER_PID_FILE", str(pid_file)),
                mock.patch.object(NORDVPN_MENU, "run_command", side_effect=fake_run),
                mock.patch.object(NORDVPN_MENU, "notify") as notify,
                mock.patch.object(
                    NORDVPN_MENU.subprocess, "Popen", return_value=process
                ) as popen,
            ):
                code = NORDVPN_MENU.pick_command()
            self.assertFalse(pid_file.exists())

        self.assertEqual(code, 0)
        self.assertEqual(
            popen.call_args.args[0],
            [NORDVPN_MENU.PICKER_BIN, "--provider", "vpn-countries"],
        )
        self.assertIsNone(process.input)
        self.assertIn(["nordvpn", "connect", "Germany"], calls)
        notify.assert_any_call("Connected to Germany.")

    def test_picker_uses_native_country_provider(self):
        process = FakeProcess(stdout="")
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "picker.pid"
            with (
                mock.patch.object(NORDVPN_MENU, "PICKER_PID_FILE", str(pid_file)),
                mock.patch.object(
                    NORDVPN_MENU.subprocess, "Popen", return_value=process
                ) as popen,
            ):
                result = NORDVPN_MENU.choose_country(["Germany", "France"])
        self.assertIsNone(result)
        self.assertEqual(
            popen.call_args.args[0],
            [NORDVPN_MENU.PICKER_BIN, "--provider", "vpn-countries"],
        )

    def test_picker_cancel_does_not_connect(self):
        def fake_run(command, *, input_text=None, timeout=10):
            if command[:2] == ["nordvpn", "countries"]:
                return completed(stdout="Germany\nFrance\n")
            if command[:2] == ["nordvpn", "connect"]:
                self.fail("connect was called after cancel")
            raise AssertionError(command)

        process = FakeProcess(returncode=1)
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "picker.pid"
            with (
                mock.patch.object(NORDVPN_MENU, "PICKER_PID_FILE", str(pid_file)),
                mock.patch.object(NORDVPN_MENU, "run_command", side_effect=fake_run),
                mock.patch.object(NORDVPN_MENU, "notify"),
                mock.patch.object(
                    NORDVPN_MENU.subprocess, "Popen", return_value=process
                ),
            ):
                code = NORDVPN_MENU.pick_command()
        self.assertEqual(code, 0)

    def test_pick_closes_open_picker(self):
        with (
            mock.patch.object(NORDVPN_MENU, "stop_open_picker", return_value=True) as stop,
            mock.patch.object(NORDVPN_MENU, "get_countries") as get_countries,
            mock.patch.object(NORDVPN_MENU.subprocess, "Popen") as popen,
        ):
            code = NORDVPN_MENU.pick_command()
        self.assertEqual(code, 0)
        stop.assert_called_once_with()
        get_countries.assert_not_called()
        popen.assert_not_called()

    def test_stop_open_picker_terminates_picker(self):
        with tempfile.TemporaryDirectory() as tmp:
            pid_file = Path(tmp) / "picker.pid"
            process = subprocess.Popen(
                ["/usr/bin/bash", "-c", "exec -a picker/picker sleep 30"]
            )
            try:
                pid_file.write_text(str(process.pid), encoding="utf-8")
                with mock.patch.object(NORDVPN_MENU, "PICKER_PID_FILE", str(pid_file)):
                    self.assertTrue(NORDVPN_MENU.stop_open_picker())
                process.wait(timeout=2)
                self.assertFalse(pid_file.exists())
            finally:
                if process.poll() is None:
                    process.kill()
                    process.wait()

    def test_status_reports_connected_country(self):
        status = {
            "Status": "Connected",
            "Country": "Germany",
            "City": "Frankfurt",
            "Server": "Germany #1202",
        }
        with mock.patch.object(NORDVPN_MENU, "get_status", return_value=status):
            output = io.StringIO()
            with redirect_stdout(output):
                NORDVPN_MENU.status_command()
        payload = json.loads(output.getvalue())
        self.assertEqual(payload["class"], "connected")
        self.assertEqual(payload["text"], "\U000f099d")
        self.assertIn("Germany, Frankfurt", payload["tooltip"])


if __name__ == "__main__":
    unittest.main()
