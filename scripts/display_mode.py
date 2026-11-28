#!/usr/bin/env python3
"""Read or change the refresh rate or the rotation of one monitor (Studio
tab, Device page).

    display_mode.py list eDP-1        -> JSON: size, refresh, transform, availableModes
    display_mode.py set eDP-1 60.00   -> keep size, position, scale; set Hz
    display_mode.py rotate eDP-1 1    -> rotate: 0 = normal, 1 = 90°, 2 = 180°,
                                         3 = 270°; the pen and touch input turn too

The change uses `hyprctl eval hl.monitor({...})` and lasts until Hyprland
loads monitors.lua again (a config reload or a new session).
"""

from __future__ import annotations

import json
import subprocess
import sys
from typing import Any


def hyprctl(*args: str) -> str:
    proc = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=5, check=False)
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout or f"hyprctl exited with code {proc.returncode}").strip()
        raise RuntimeError(detail)
    return proc.stdout


def find_monitor(monitors: list[dict[str, Any]], name: str) -> dict[str, Any] | None:
    return next((m for m in monitors if isinstance(m, dict) and m.get("name") == name), None)


def is_internal_display(name: str) -> bool:
    return str(name or "").startswith("eDP-")


def describe(monitor: dict[str, Any]) -> dict[str, Any]:
    return {
        "name": str(monitor.get("name", "")),
        "width": int(monitor.get("width", 0) or 0),
        "height": int(monitor.get("height", 0) or 0),
        "refresh": round(float(monitor.get("refreshRate", 0) or 0), 2),
        "transform": int(monitor.get("transform", 0) or 0),
        "availableModes": list(monitor.get("availableModes") or []),
    }


def lua_string(value: str) -> str:
    cleaned = "".join(
        ch for ch in str(value)
        if ch in ("\n", "\r") or (ord(ch) >= 0x20 and ord(ch) != 0x7F)
    )
    escaped = (
        cleaned.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
    )
    return '"' + escaped + '"'


def monitor_rule(monitor: dict[str, Any], hz: str | float, transform: int | None = None) -> str:
    """The hl.monitor() call that keeps everything but the refresh rate (and
    the transform, if one is given)."""
    rate = f"{float(hz):.2f}"
    width = int(monitor["width"])
    height = int(monitor["height"])
    pos_x = int(monitor.get("x", 0) or 0)
    pos_y = int(monitor.get("y", 0) or 0)
    turn = int(monitor.get("transform", 0) or 0) if transform is None else int(transform)
    parts = [
        f"output = {lua_string(str(monitor['name']))}",
        f"mode = {lua_string(f'{width}x{height}@{rate}')}",
        f"position = {lua_string(f'{pos_x}x{pos_y}')}",
        f"scale = {float(monitor.get('scale', 1) or 1):g}",
        f"vrr = {1 if monitor.get('vrr') else 0}",
    ]
    # Always set the transform: without it, hl.monitor() keeps the old one,
    # so a rotated screen would not turn back to normal.
    parts.append(f"transform = {turn}")
    return "hl.monitor({ " + ", ".join(parts) + " })"


def input_rule(transform: int) -> str:
    """The pen (tablet) and touch input turn with the screen. Hyprland turns
    their input with these settings, not with the monitor's transform."""
    return (
        "hl.config({ input = { tablet = { transform = %d }, touchdevice = { transform = %d } } })"
        % (int(transform), int(transform))
    )


def rotate(monitor: dict[str, Any], transform: int) -> dict[str, Any]:
    hz = monitor.get("refreshRate", 60)
    old_transform = int(monitor.get("transform", 0) or 0)
    mon_res = hyprctl("eval", monitor_rule(monitor, hz, transform)).strip()
    if mon_res != "ok":
        return {"ok": False, "transform": transform, "result": mon_res, "error": mon_res or "monitor eval failed"}

    if not is_internal_display(str(monitor.get("name", ""))):
        updated = {**monitor, "transform": transform}
        return {"ok": True, "result": mon_res, **describe(updated)}

    try:
        in_res = hyprctl("eval", input_rule(transform)).strip()
    except Exception as exc:
        in_res = str(exc)

    if in_res != "ok":
        # Roll back the monitor rotation so screen and pen/touch stay aligned.
        try:
            hyprctl("eval", monitor_rule(monitor, hz, old_transform))
        except Exception:
            pass
        return {"ok": False, "transform": transform, "result": f"{mon_res}; {in_res}", "error": in_res or "input eval failed"}

    updated = {**monitor, "transform": transform}
    return {"ok": True, "result": f"{mon_res}; {in_res}", **describe(updated)}


def main(argv: list[str]) -> int:
    if len(argv) < 2 or argv[0] not in ("list", "set", "rotate") or (argv[0] in ("set", "rotate") and len(argv) < 3):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        monitors = json.loads(hyprctl("monitors", "-j") or "[]")
        hz = float(argv[2]) if argv[0] == "set" else 0.0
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
        if argv[0] == "rotate":
            if argv[2] not in ("0", "1", "2", "3"):
                print(json.dumps({"error": f"{argv[2]} is not a rotation (0-3)"}))
                return 1
            out = rotate(monitor, int(argv[2]))
            print(json.dumps(out))
            return 0 if out["ok"] else 1
        wanted = f"{int(monitor['width'])}x{int(monitor['height'])}@{hz:.2f}Hz"
        available = monitor.get("availableModes") or []
        if not isinstance(available, list) or wanted not in available:
            print(json.dumps({"error": f"{wanted} is not an available mode"}))
            return 1
        result = hyprctl("eval", monitor_rule(monitor, hz)).strip()
        if result == "ok":
            updated = {**monitor, "refreshRate": hz}
            print(json.dumps({"ok": True, "result": result, **describe(updated)}))
            return 0
        print(json.dumps({"ok": False, "result": result}))
        return 1
    except (OSError, subprocess.SubprocessError, ValueError, KeyError, TypeError, RuntimeError) as exc:
        print(json.dumps({"error": str(exc)}))
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
