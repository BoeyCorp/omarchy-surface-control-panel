#!/usr/bin/env python3
"""Unit tests for scripts/device_info.py and scripts/display_mode.py."""

from __future__ import annotations

import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

from scripts import display_mode
from scripts.device_info import au_date, dmi_info, laptop_battery, parse_tlp_profile


def write(root: Path, name: str, value: str) -> None:
    (root / name).parent.mkdir(parents=True, exist_ok=True)
    (root / name).write_text(value + "\n")


class TestDeviceInfo(unittest.TestCase):
    def test_dmi_info(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name, value in (("sys_vendor", "Microsoft Corporation"), ("product_name", "Surface Laptop Studio"),
                                ("bios_version", "33.104.143"), ("bios_date", "06/30/2026")):
                write(root, name, value)
            self.assertEqual(dmi_info(root), {"vendor": "Microsoft Corporation", "product": "Surface Laptop Studio",
                                              "firmware": "33.104.143", "firmwareDate": "30 Jun 2026"})

    def test_au_date(self) -> None:
        self.assertEqual(au_date("06/30/2026"), "30 Jun 2026")
        self.assertEqual(au_date("01/05/2025"), "5 Jan 2025")
        self.assertEqual(au_date(""), "")
        self.assertEqual(au_date("2026-06-30"), "2026-06-30")

    def test_laptop_battery_energy_and_charge(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            write(root, "AC/type", "Mains")
            write(root, "hidpp_battery_0/type", "Battery")
            write(root, "hidpp_battery_0/scope", "Device")  # a mouse: skipped
            write(root, "BAT1/type", "Battery")
            write(root, "BAT1/energy_full", "45310000")
            write(root, "BAT1/energy_full_design", "56310000")
            write(root, "BAT1/cycle_count", "62")
            bat = laptop_battery(root)
            assert bat is not None
            self.assertEqual((bat["name"], bat["healthPercent"], bat["cycles"]), ("BAT1", 80, 62))
            # Only charge_* values (µAh): the same ratio.
            (root / "BAT1/energy_full").unlink()
            (root / "BAT1/energy_full_design").unlink()
            write(root, "BAT1/charge_full", "4000000")
            write(root, "BAT1/charge_full_design", "5000000")
            self.assertEqual(laptop_battery(root)["healthPercent"], 80)

    def test_no_battery(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            self.assertIsNone(laptop_battery(Path(tmp)))

    def test_parse_tlp_profile(self) -> None:
        self.assertEqual(parse_tlp_profile("TLP status    = enabled\nTLP profile    = performance/AC\n"), "performance")
        self.assertEqual(parse_tlp_profile("nothing here"), "")


MONITOR = {"name": "eDP-1", "width": 2400, "height": 1600, "refreshRate": 120.0, "x": 0, "y": 0,
           "scale": 1.6, "vrr": False, "transform": 0, "availableModes": ["2400x1600@120.00Hz", "2400x1600@60.00Hz"]}


class TestDisplayMode(unittest.TestCase):
    def run_main(self, argv: list[str], monitors: str) -> tuple[int, dict]:
        out = io.StringIO()
        with mock.patch.object(display_mode, "hyprctl", side_effect=lambda *a: monitors if a[0] == "monitors" else "ok"), \
                redirect_stdout(out):
            code = display_mode.main(argv)
        return code, json.loads(out.getvalue())

    def test_monitor_rule_keeps_the_layout(self) -> None:
        self.assertEqual(display_mode.monitor_rule(MONITOR, "60"),
                         'hl.monitor({ output = "eDP-1", mode = "2400x1600@60.00", position = "0x0", scale = 1.6, vrr = 0, transform = 0 })')
        rotated = dict(MONITOR, transform=1, name='a"b')
        self.assertIn('output = "a\\"b"', display_mode.monitor_rule(rotated, "120"))
        self.assertTrue(display_mode.monitor_rule(rotated, "120").endswith("transform = 1 })"))

    def test_list_and_set(self) -> None:
        monitors = json.dumps([MONITOR])
        self.assertEqual(self.run_main(["list", "eDP-1"], monitors)[1]["refresh"], 120.0)
        code, set_res = self.run_main(["set", "eDP-1", "60"], monitors)
        self.assertEqual(code, 0)
        self.assertTrue(set_res["ok"])
        self.assertEqual(set_res["result"], "ok")
        self.assertEqual(set_res["refresh"], 60.0)
        self.assertEqual(set_res["name"], "eDP-1")
        code, result = self.run_main(["set", "eDP-1", "75"], monitors)
        self.assertEqual(code, 1)
        self.assertIn("not an available mode", result["error"])

    def test_bad_input_gives_a_json_error(self) -> None:
        self.assertEqual(self.run_main(["set", "eDP-1", "fast"], "[]")[0], 1)
        self.assertEqual(self.run_main(["list", "eDP-1"], "not json")[0], 1)
        self.assertIn("not found", self.run_main(["list", "HDMI-A-9"], json.dumps([MONITOR]))[1]["error"])

    def test_lua_string_and_rotate_rollback(self) -> None:
        self.assertEqual(display_mode.lua_string('a\nb\rc"d\\e\x00'), '"a\\nb\\rc\\"d\\\\e"')
        # Non-internal display should not rewrite global tablet/touchdevice transform.
        ext_mon = dict(MONITOR, name="DP-1")
        calls = []

        def fake_ext(*args):
            calls.append(args)
            return json.dumps([ext_mon]) if args[0] == "monitors" else "ok"

        out = io.StringIO()
        with mock.patch.object(display_mode, "hyprctl", side_effect=fake_ext), redirect_stdout(out):
            code = display_mode.main(["rotate", "DP-1", "1"])
        self.assertEqual(code, 0)
        self.assertEqual(len([a for a in calls if a[0] == "eval"]), 1)

        # Partial rotate failure rolls back monitor transform.
        rb_calls = []

        def fake_fail_second(*args):
            rb_calls.append(args)
            if args[0] == "monitors":
                return json.dumps([MONITOR])
            if len([a for a in rb_calls if a[0] == "eval"]) == 2:
                raise RuntimeError("input config failed")
            return "ok"

        out = io.StringIO()
        with mock.patch.object(display_mode, "hyprctl", side_effect=fake_fail_second), redirect_stdout(out):
            code = display_mode.main(["rotate", "eDP-1", "1"])
        self.assertEqual(code, 1)
        self.assertIn("input config failed", json.loads(out.getvalue())["error"])
        evals = [a[1] for a in rb_calls if a[0] == "eval"]
        self.assertEqual(len(evals), 3)
        self.assertTrue(evals[2].endswith("transform = 0 })"))


    def test_rotate_turns_the_screen_pen_and_touch(self) -> None:
        calls = []

        def fake(*args):
            calls.append(args)
            return json.dumps([MONITOR]) if args[0] == "monitors" else "ok"

        out = io.StringIO()
        with mock.patch.object(display_mode, "hyprctl", side_effect=fake), redirect_stdout(out):
            code = display_mode.main(["rotate", "eDP-1", "1"])
        self.assertEqual((code, json.loads(out.getvalue())["transform"]), (0, 1))
        evals = [a[1] for a in calls if a[0] == "eval"]
        self.assertTrue(evals[0].startswith('hl.monitor({ output = "eDP-1", mode = "2400x1600@120.00"'))
        self.assertTrue(evals[0].endswith("transform = 1 })"))
        self.assertEqual(evals[1], "hl.config({ input = { tablet = { transform = 1 }, touchdevice = { transform = 1 } } })")
        # Back to normal: the rule must say transform = 0, or Hyprland keeps
        # the old rotation.
        self.assertTrue(display_mode.monitor_rule(dict(MONITOR, transform=1), 120, 0).endswith("transform = 0 })"))
        self.assertEqual(self.run_main(["rotate", "eDP-1", "5"], json.dumps([MONITOR]))[0], 1)

if __name__ == "__main__":
    unittest.main()
