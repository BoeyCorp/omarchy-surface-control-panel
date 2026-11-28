#!/usr/bin/env python3
"""Unit tests for scripts/system_status.py."""

from __future__ import annotations

import unittest
from unittest.mock import patch

from scripts import system_status
from scripts.system_status import parse_nightlight, parse_tailscale, parse_wpctl_volume


class TestSystemStatus(unittest.TestCase):
    def test_parse_nightlight(self) -> None:
        self.assertTrue(parse_nightlight('{"enabled":true,"temperature":4000}'))
        self.assertFalse(parse_nightlight('{"enabled":false,"temperature":null}'))
        self.assertFalse(parse_nightlight(""))
        self.assertFalse(parse_nightlight("not json"))

    def test_parse_tailscale(self) -> None:
        self.assertTrue(parse_tailscale("100.121.70.40"))
        self.assertTrue(parse_tailscale("100.64.0.1\n"))
        # Outside 100.64.0.0/10 or invalid octets: not a Tailscale address.
        self.assertFalse(parse_tailscale("100.10.0.1"))
        self.assertFalse(parse_tailscale("100.64.foo.bar"))
        self.assertFalse(parse_tailscale("192.168.1.10"))
        self.assertFalse(parse_tailscale(""))

    def test_parse_wpctl_volume(self) -> None:
        self.assertEqual(parse_wpctl_volume("Volume: 0.45"), (45, False))
        self.assertEqual(parse_wpctl_volume("Volume: 1.00 [MUTED]"), (100, True))
        self.assertEqual(parse_wpctl_volume("Node 42 not found"), (0, False))
        self.assertEqual(parse_wpctl_volume(""), (0, False))

    def test_collect_reads_audio_only_when_asked(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd: list[str], timeout: float = 1.5) -> str:
            calls.append(cmd)
            if cmd[0].endswith("omarchy-toggle-nightlight"):
                return '{"enabled":true}'
            if cmd[0] == "tailscale":
                return "100.100.1.2"
            if cmd[0] == "wpctl":
                return "Volume: 0.30 [MUTED]"
            return ""

        with patch.object(system_status, "run", fake_run):
            plain = system_status.collect()
            self.assertEqual(plain, {"nightlight": True, "tailscale": True, "rec": False})
            self.assertFalse(any(c[0] == "wpctl" for c in calls))

            with_audio = system_status.collect(audio=True)
            self.assertEqual(with_audio["vol"], 30)
            self.assertTrue(with_audio["muted"])
            self.assertTrue(with_audio["micMuted"])


if __name__ == "__main__":
    unittest.main()
