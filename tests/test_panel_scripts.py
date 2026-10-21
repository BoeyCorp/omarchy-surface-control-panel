#!/usr/bin/env python3
"""Unit tests for scripts/agent_hub_status.py and scripts/backlight_watch.py."""

from __future__ import annotations

import datetime as dt
import tempfile
import unittest
from pathlib import Path

from scripts.agent_hub_status import build_status, classify_process, format_reset_time, running_agents
from scripts.accessory_models import device_ids, parse_modalias
from scripts.backlight_watch import read_percent

NOW = dt.datetime(2026, 10, 20, 4, 0, tzinfo=dt.timezone.utc)


class TestAgentHubStatus(unittest.TestCase):
    def test_classify_process(self) -> None:
        self.assertEqual(classify_process(["/usr/bin/claude"]), "Claude")
        self.assertEqual(classify_process(["node", "cli.js", "claude --resume", "abc"]), "Claude")
        self.assertEqual(classify_process(["/opt/antigravity/antigravity"]), "Antigravity")
        self.assertEqual(classify_process(["codex", "exec"]), "Codex")
        # A Python helper that mentions codex is not the Codex agent.
        self.assertEqual(classify_process(["/usr/bin/python3", "codex_scanner.py"]), "")
        self.assertEqual(classify_process([""]), "")
        self.assertEqual(classify_process([]), "")

    def test_running_agents_reads_proc_and_skips_own_pid(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            proc = Path(tmp)
            for pid, argv in (("10", b"claude\x00--print"), ("11", b"bash\x00-l"), ("12", b"codex\x00")):
                (proc / pid).mkdir()
                (proc / pid / "cmdline").write_bytes(argv)
            (proc / "self").mkdir()  # not a PID, ignored
            self.assertEqual(running_agents(proc), {"Claude", "Codex"})
            self.assertEqual(running_agents(proc, skip_pid=12), {"Claude"})

    def test_format_reset_time(self) -> None:
        self.assertEqual(format_reset_time(""), "")
        self.assertEqual(format_reset_time("not a date", NOW), "")
        self.assertTrue(format_reset_time("2026-10-20T03:00:00Z", NOW).startswith("Resets now - "))
        self.assertTrue(format_reset_time("2026-10-20T04:30:00Z", NOW).startswith("Resets in 30m - "))
        self.assertTrue(format_reset_time("2026-10-20T07:20:00Z", NOW).startswith("Resets in 3h 20m - "))
        self.assertTrue(format_reset_time("2026-10-22T06:00:00Z", NOW).startswith("Resets in 2d 2h - "))

    def test_build_status(self) -> None:
        cache = {
            "activeAgentCounts": {"claude": 2, "antigravity": 0, "codex": 0},
            "agentStates": {"codex": {"active": True}},
            "quotaGroups": [
                {"name": "Claude Usage", "color": "#f80", "buckets": [
                    {"window": "5h", "remainingPercent": 42, "resetTime": "2026-10-20T05:00:00Z"},
                ]},
                {"name": "Gemini Models", "buckets": [{"id": "gemini-5h", "remainingFraction": 0.9}]},
            ],
            "providers": {"claude": {"currentModel": "<unknown>"}},
            "toolUsage": {"Read": 5, "Bash": 9, "Edit": 1},
            "todayPrompts": "3",
        }
        status = build_status(cache, {"Claude"}, NOW)
        self.assertEqual(status["activeAgentCount"], 2)
        self.assertEqual(status["activeSummary"], "Claude + Codex Active")
        self.assertEqual(status["claudeQuotaLeft"], 42)
        # The Gemini bucket gives only remainingFraction; both the session
        # quota and the overview read it.
        self.assertEqual(status["antigravityQuotaLeft"], 90)
        self.assertEqual(status["claudeOverview"]["model"], "Claude")
        bucket = status["claudeOverview"]["quotaGroups"][0]["buckets"][0]
        self.assertEqual((bucket["remainingPercent"], bucket["usedPercent"], bucket["color"]), (42, 58, "#f80"))
        self.assertTrue(bucket["resetText"].startswith("Resets in 1h 0m"))
        self.assertEqual(status["antigravityOverview"]["quotaGroups"][0]["buckets"][0]["remainingPercent"], 90)
        self.assertEqual(status["codexOverview"]["quotaGroups"], [])
        self.assertEqual([t["name"] for t in status["topTools"]], ["Bash", "Read", "Edit"])
        self.assertEqual(status["todayPrompts"], 3)

    def test_build_status_empty_cache(self) -> None:
        status = build_status({}, set(), NOW)
        self.assertEqual(status["activeAgentCount"], 0)
        self.assertEqual(status["activeSummary"], "Idle")
        self.assertEqual(status["claudeQuotaLeft"], 100)
        self.assertEqual(status["topTools"], [])


class TestBacklightWatch(unittest.TestCase):
    def test_read_percent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.assertIsNone(read_percent(root))
            dev = root / "intel_backlight"
            dev.mkdir()
            (dev / "brightness").write_text("300\n")
            (dev / "max_brightness").write_text("500\n")
            self.assertEqual(read_percent(root), 60)
            (dev / "max_brightness").write_text("0\n")
            self.assertIsNone(read_percent(root))



class TestAccessoryModels(unittest.TestCase):
    def test_parse_modalias(self) -> None:
        info = "Device C0:2C (random)\n\tName: Surface Pen\n\tModalias: usb:v045Ep0921d0030\n"
        self.assertEqual(parse_modalias(info), {"vendor": "045E", "product": "0921"})
        self.assertEqual(parse_modalias("\tModalias: bluetooth:v00e0p2407d0300"), {"vendor": "00E0", "product": "2407"})
        self.assertIsNone(parse_modalias("Device has no modalias"))

    def test_device_ids_rejects_bad_address(self) -> None:
        self.assertIsNone(device_ids("not-an-address; rm -rf"))


class TestAgentHubRobustness(unittest.TestCase):
    def test_null_values_in_the_cache_do_not_crash(self) -> None:
        cache = {"todayPrompts": None, "todayCacheHitRate": None, "activeAgentCounts": {"claude": None, "codex": "2"},
                 "providers": {}, "quotaGroups": None and []}
        status = build_status(cache, {"Claude"})
        self.assertEqual(status["todayPrompts"], 0)
        self.assertEqual(status["todayCacheHitRate"], 0.0)
        self.assertEqual(status["activeAgentCount"], 2)

    def test_codex_match_needs_the_codex_program(self) -> None:
        self.assertEqual(classify_process(["nano", "codex.txt"]), "")
        self.assertEqual(classify_process(["git", "commit", "-m", "fix codex"]), "")
        self.assertEqual(classify_process(["node", "/usr/bin/codex", "exec"]), "Codex")


if __name__ == "__main__":
    unittest.main()
