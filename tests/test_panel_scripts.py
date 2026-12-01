#!/usr/bin/env python3
"""Unit tests for scripts/agent_hub_status.py and scripts/backlight_watch.py."""

from __future__ import annotations

import datetime as dt
import os
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from scripts.agent_hub_status import (build_status, classify_process, format_reset_time, provider_overview,
                                      read_cache, running_agents)
from scripts.accessory_models import device_ids, parse_modalias
from scripts.backlight_watch import read_percent

NOW = dt.datetime(2026, 10, 20, 4, 0, tzinfo=dt.timezone.utc)


class TestAgentHubStatus(unittest.TestCase):
    def test_classify_process(self) -> None:
        self.assertEqual(classify_process(["/usr/bin/claude"]), "Claude")
        self.assertEqual(classify_process(["node", "cli.js", "claude --resume", "abc"]), "Claude")
        self.assertEqual(classify_process(["/opt/antigravity/antigravity"]), "Antigravity")
        self.assertEqual(classify_process(["/home/user/.local/bin/agy"]), "Antigravity")
        self.assertEqual(classify_process(["/home/user/.local/bin/agy", "acp", "--gemini-dir", "/tmp"]), "")
        self.assertEqual(classify_process(["codex", "exec"]), "Codex")
        self.assertEqual(classify_process(["codex", "-s", "read-only", "app-server"]), "")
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
        self.assertEqual(format_reset_time("1970-01-01T00:00:00Z", NOW), "")
        self.assertTrue(format_reset_time("2026-10-20T03:00:00Z", NOW).startswith("Resets now - "))
        self.assertTrue(format_reset_time("2026-10-20T04:30:00Z", NOW).startswith("Resets in 30m - "))
        self.assertTrue(format_reset_time("2026-10-20T07:20:00Z", NOW).startswith("Resets in 3h 20m - "))
        self.assertTrue(format_reset_time("2026-10-22T06:00:00Z", NOW).startswith("Resets in 2d 2h - "))

    def test_format_reset_time_au_order(self) -> None:
        # No leading zero on the hour; a reset days away shows "Thu 22 Oct".
        try:
            with mock.patch.dict(os.environ, {"TZ": "Australia/Perth"}):
                time.tzset()
                self.assertEqual(format_reset_time("2026-10-20T05:00:00Z", NOW), "Resets in 1h 0m - 1:00 PM")
                self.assertEqual(format_reset_time("2026-10-22T06:00:00Z", NOW),
                                 "Resets in 2d 2h - Thu 22 Oct, 2:00 PM")
        finally:
            time.tzset()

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
        cache = {
            "todayPrompts": None,
            "todayCacheHitRate": None,
            "activeAgentCounts": {"claude": None, "codex": "2"},
            "agentStates": {"claude": None, "codex": "invalid"},
            "providers": {"claude": None},
            "quotaStatus": {"claude": None},
            "quotaGroups": [{"name": None, "buckets": [{"id": "5h", "remainingFraction": "0.5"}, None]}, None],
            "toolUsage": {"Bash": 5, "Read": None},
        }
        status = build_status(cache, {"Claude"})
        self.assertEqual(status["todayPrompts"], 0)
        self.assertEqual(status["todayCacheHitRate"], 0.0)
        self.assertEqual(status["activeAgentCount"], 2)
        self.assertEqual([t["name"] for t in status["topTools"]], ["Bash", "Read"])

    def test_claude_quota_does_not_match_weekly_bucket_containing_5(self) -> None:
        cache = {
            "quotaGroups": [
                {
                    "name": "Claude Usage",
                    "buckets": [
                        {"id": "weekly-sonnet-4-5", "window": "7d", "remainingPercent": 15},
                        {"id": "session-5h", "window": "5h", "remainingPercent": 82},
                    ],
                }
            ]
        }
        status = build_status(cache, set(), NOW)
        self.assertEqual(status["claudeQuotaLeft"], 82)

    def test_codex_match_needs_the_codex_program(self) -> None:
        self.assertEqual(classify_process(["nano", "codex.txt"]), "")
        self.assertEqual(classify_process(["git", "commit", "-m", "fix codex"]), "")
        self.assertEqual(classify_process(["grep", "claude --resume", "log.txt"]), "")
        self.assertEqual(classify_process(["node", "--max-old-space-size=4096", "/usr/bin/codex", "exec"]), "Codex")

    def test_device_ids_rejects_trailing_newline(self) -> None:
        self.assertIsNone(device_ids("AA:BB:CC:DD:EE:FF\n"))

    def test_backlight_watch_exits_on_broken_pipe(self) -> None:
        from scripts import backlight_watch

        with mock.patch.object(backlight_watch, "read_percent", return_value=50), \
                mock.patch("sys.stdout.write", side_effect=BrokenPipeError):
            self.assertEqual(backlight_watch.main(), 0)

class TestAgentHubProviders(unittest.TestCase):
    def test_reads_the_one_provider(self) -> None:
        # Review bug 2: `x or {}.get(p)` returned the whole providers map.
        cache = {
            "providers": {"claude": {"currentModel": "Claude Opus 5.5"}, "codex": {"currentModel": "GPT-6 Luna"}},
            "quotaStatus": {"claude": {"state": "error", "message": "Quota read failed"}},
        }
        claude = provider_overview(cache, "claude", "Claude", {}, NOW)
        self.assertEqual(claude["model"], "Claude Opus 5.5")
        self.assertEqual((claude["state"], claude["message"]), ("error", "Quota read failed"))
        codex = provider_overview(cache, "codex", "Codex", {}, NOW)
        self.assertEqual((codex["model"], codex["state"]), ("GPT-6 Luna", "ok"))
        self.assertEqual(provider_overview({"providers": None}, "claude", "Claude", {}, NOW)["model"], "Claude")

    def test_read_cache_discovers_newest_masked_cache_and_xdg_home(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cache_dir = Path(tmp) / "agent-hub"
            cache_dir.mkdir()
            legacy = cache_dir / "hub_scanner_cache.json"
            legacy.write_text('{"todayPrompts": 1}', encoding="utf-8")
            os.utime(legacy, (1000, 1000))

            masked_old = cache_dir / "hub_scanner_cache_c1a0x1.json"
            masked_old.write_text('{"todayPrompts": 2}', encoding="utf-8")
            os.utime(masked_old, (2000, 2000))

            masked_new = cache_dir / "hub_scanner_cache_c1a1x1.json"
            masked_new.write_text('{"todayPrompts": 3}', encoding="utf-8")
            os.utime(masked_new, (3000, 3000))

            with mock.patch.dict(os.environ, {"XDG_CACHE_HOME": tmp}):
                self.assertEqual(read_cache()["todayPrompts"], 3)

            # Corrupt newest cache falls back to the next valid cache file.
            masked_new.write_text("{corrupt", encoding="utf-8")
            os.utime(masked_new, (4000, 4000))
            self.assertEqual(read_cache(cache_dir)["todayPrompts"], 2)

            # Explicit file path is read directly.
            self.assertEqual(read_cache(legacy)["todayPrompts"], 1)

if __name__ == "__main__":
    unittest.main()
