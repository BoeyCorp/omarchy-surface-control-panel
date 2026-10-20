#!/usr/bin/env python3
"""System state for the Surface Control Panel that Quickshell cannot read natively.

Battery (UPower), Bluetooth, workspaces (Hyprland), media (MPRIS) and audio
(PipeWire) come from Quickshell services. This script covers the rest and
prints one JSON object:

    nightlight  Omarchy nightlight is on (omarchy-toggle-nightlight --status)
    tailscale   this machine has a Tailscale IPv4 address
    rec         gpu-screen-recorder is running
    vol, muted, micMuted
                only with --audio, a fallback when PipeWire is not available
"""

from __future__ import annotations

import argparse
import json
import subprocess
from typing import Any

OMARCHY_BIN = "/usr/share/omarchy/bin"


def run(cmd: list[str], timeout: float = 1.5) -> str:
    try:
        return subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout, check=False
        ).stdout.strip()
    except Exception:
        return ""


def parse_nightlight(status_json: str) -> bool:
    try:
        return json.loads(status_json).get("enabled") is True
    except Exception:
        return False


def parse_tailscale(ip_output: str) -> bool:
    # Tailscale IPv4 addresses are in 100.64.0.0/10.
    for line in ip_output.splitlines():
        parts = line.strip().split(".")
        if len(parts) == 4 and parts[0] == "100" and parts[1].isdigit() and 64 <= int(parts[1]) <= 127:
            return True
    return False


def parse_wpctl_volume(output: str) -> tuple[int, bool]:
    """'Volume: 0.45 [MUTED]' -> (45, True). Unknown output -> (0, False)."""
    muted = "MUTED" in output
    for token in output.split():
        try:
            return int(round(float(token) * 100)), muted
        except ValueError:
            continue
    return 0, muted


def collect(audio: bool = False) -> dict[str, Any]:
    status: dict[str, Any] = {
        "nightlight": parse_nightlight(run([f"{OMARCHY_BIN}/omarchy-toggle-nightlight", "--status"])),
        "tailscale": parse_tailscale(run(["tailscale", "ip", "-4"])),
        "rec": bool(run(["pgrep", "-f", "^gpu-screen-recorder"])),
    }
    if audio:
        status["vol"], status["muted"] = parse_wpctl_volume(run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"]))
        status["micMuted"] = parse_wpctl_volume(run(["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"]))[1]
    return status


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--audio", action="store_true", help="also read volume and mute state with wpctl")
    args = parser.parse_args(argv)
    print(json.dumps(collect(audio=args.audio)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
