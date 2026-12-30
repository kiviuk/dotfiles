#!/usr/bin/python3
"""Focused tests for network-status.py."""

import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).with_name("network-status.py")
SPEC = importlib.util.spec_from_file_location("network_status", SCRIPT)
NETWORK_STATUS = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(NETWORK_STATUS)


class NetworkStatusTest(unittest.TestCase):
    def test_ethernet_tooltip_includes_public_ip(self):
        payload = NETWORK_STATUS.build_connected_payload(
            "enp49s0",
            "192.168.3.5/24",
            "192.168.3.1",
            None,
            "203.0.113.9",
        )
        self.assertEqual(payload["text"], NETWORK_STATUS.ICON_ETHERNET)
        self.assertEqual(payload["class"], "ethernet")
        self.assertEqual(
            payload["tooltip"],
            "enp49s0: 192.168.3.5/24\n"
            "Gateway: 192.168.3.1\n"
            "Public IP: 203.0.113.9",
        )

    def test_wifi_tooltip_includes_ssid_signal_and_public_ip(self):
        payload = NETWORK_STATUS.build_connected_payload(
            "wlp0s20f3",
            "192.168.3.25/24",
            "192.168.3.1",
            ("HomeNet", "75"),
            "203.0.113.9",
        )
        self.assertEqual(payload["text"], NETWORK_STATUS.ICON_WIFI)
        self.assertEqual(payload["class"], "wifi")
        self.assertEqual(
            payload["tooltip"],
            "HomeNet (75%)\n"
            "wlp0s20f3: 192.168.3.25/24\n"
            "Gateway: 192.168.3.1\n"
            "Public IP: 203.0.113.9",
        )

    def test_public_ip_cache_avoids_second_fetch(self):
        with tempfile.TemporaryDirectory() as tmp:
            cache_path = Path(tmp) / "public-ip.json"
            with (
                mock.patch.object(NETWORK_STATUS, "CACHE_PATH", cache_path),
                mock.patch.object(
                    NETWORK_STATUS,
                    "fetch_public_ip",
                    return_value="203.0.113.9",
                ) as fetch,
            ):
                self.assertEqual(
                    NETWORK_STATUS.get_public_ip(now=1000), "203.0.113.9"
                )
                self.assertEqual(
                    NETWORK_STATUS.get_public_ip(now=1010), "203.0.113.9"
                )
        fetch.assert_called_once_with()

    def test_nmcli_terse_parser_handles_escaped_colons(self):
        self.assertEqual(
            NETWORK_STATUS.split_nmcli_line(r"*:Home\:Net:75"),
            ["*", "Home:Net", "75"],
        )


if __name__ == "__main__":
    unittest.main()
