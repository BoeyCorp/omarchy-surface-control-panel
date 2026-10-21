#!/usr/bin/env python3
"""Read or change the refresh rate of one monitor (Studio tab, Device page).

    display_mode.py list eDP-1        -> JSON: size, refresh, availableModes
    display_mode.py set eDP-1 60.00   -> keep size, position, scale; set Hz

The change uses `hyprctl eval hl.monitor({...})` and lasts until Hyprland
loads monitors.lua again (a config reload or a new session).
"""

from __future__ import annotations

import json
import subprocess
import sys
from typing import Any


def hyprctl(*args: str) -> str:
    return subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=5, check=False).stdout


def find_monitor(monitors: list[dict[str, Any]], name: str) -> dict[str, Any] | None:
    return next((m for m in monitors if m.get("name") == name), None)


def describe(monitor: dict[str, Any]) -> dict[str, Any]:
    return {
        "name": monitor.get("name", ""),
        "width": monitor.get("width", 0),
        "height": monitor.get("height", 0),
        "refresh": round(float(monitor.get("refreshRate", 0)), 2),
        "availableModes": monitor.get("availableModes", []),
    }


def lua_string(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def monitor_rule(monitor: dict[str, Any], hz: str) -> str:
    """The hl.monitor() call that keeps everything but the refresh rate."""
    rate = f"{float(hz):.2f}"
    parts = [
        f"output = {lua_string(str(monitor['name']))}",
        f"mode = {lua_string(f'{monitor['width']}x{monitor['height']}@{rate}')}",
        f"position = {lua_string(f'{monitor.get('x', 0)}x{monitor.get('y', 0)}')}",
        f"scale = {float(monitor.get('scale', 1)):g}",
        f"vrr = {1 if monitor.get('vrr') else 0}",
    ]
    if int(monitor.get("transform", 0) or 0):
        parts.append(f"transform = {int(monitor['transform'])}")
    return "hl.monitor({ " + ", ".join(parts) + " })"


def main(argv: list[str]) -> int:
    if len(argv) < 2 or argv[0] not in ("list", "set") or (argv[0] == "set" and len(argv) < 3):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        monitors = json.loads(hyprctl("monitors", "-j") or "[]")
        hz = float(argv[2]) if argv[0] == "set" else 0.0
    except (OSError, subprocess.SubprocessError, ValueError) as exc:
        print(json.dumps({"error": str(exc)}))
        return 1
    if argv[0] == "set" and not 1 <= hz <= 1000:
        print(json.dumps({"error": f"{argv[2]} Hz is not a refresh rate"}))
        return 1
    monitor = find_monitor(monitors if isinstance(monitors, list) else [], argv[1])
    if monitor is None:
        print(json.dumps({"error": f"monitor {argv[1]} not found"}))
        return 1
    if argv[0] == "list":
        print(json.dumps(describe(monitor)))
        return 0
    wanted = f"{monitor['width']}x{monitor['height']}@{float(argv[2]):.2f}Hz"
    if wanted not in monitor.get("availableModes", []):
        print(json.dumps({"error": f"{wanted} is not an available mode"}))
        return 1
    result = hyprctl("eval", monitor_rule(monitor, argv[2])).strip()
    print(json.dumps({"ok": result == "ok", "result": result}))
    return 0 if result == "ok" else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
