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
import concurrent.futures
import ipaddress
import json
import math
import os
import shutil
import subprocess
from pathlib import Path
from typing import Any

OMARCHY_BIN = "/usr/share/omarchy/bin"
TAILSCALE_NET = ipaddress.IPv4Network("100.64.0.0/10")
RECORDER_NAME = "gpu-screen-recorder"
RECORDER_COMM_TRUNC = RECORDER_NAME[:15]  # Linux /proc/*/comm is truncated to 15 bytes


def run(cmd: list[str], timeout: float = 1.5) -> str:
    try:
        return subprocess.run(
            cmd, capture_output=True, text=True, timeout=timeout, check=False
        ).stdout.strip()
    except Exception:
        return ""


def nightlight_command() -> list[str]:
    preferred = f"{OMARCHY_BIN}/omarchy-toggle-nightlight"
    if os.path.isfile(preferred) and os.access(preferred, os.X_OK):
        return [preferred, "--status"]
    found = shutil.which("omarchy-toggle-nightlight")
    return [found or preferred, "--status"]


def parse_nightlight(status_json: str) -> bool:
    try:
        data = json.loads(status_json)
        return isinstance(data, dict) and data.get("enabled") is True
    except Exception:
        return False


def parse_tailscale(ip_output: str) -> bool:
    # Tailscale IPv4 addresses are in 100.64.0.0/10.
    for line in ip_output.splitlines():
        raw = line.strip()
        if not raw:
            continue
        try:
            addr = ipaddress.IPv4Address(raw)
        except ValueError:
            continue
        if addr in TAILSCALE_NET:
            return True
    return False


def parse_wpctl_volume(output: str) -> tuple[int, bool]:
    """'Volume: 0.45 [MUTED]' -> (45, True). Unknown output -> (0, False)."""
    text = (output or "").strip()
    if not text.startswith("Volume:"):
        return 0, False
    rest = text[len("Volume:"):].strip()
    tokens = rest.split()
    muted = "[MUTED]" in tokens or "MUTED" in tokens
    if not tokens:
        return 0, muted
    try:
        val = float(tokens[0])
    except ValueError:
        return 0, muted
    if not math.isfinite(val) or val < 0.0 or val > 2.0:
        return 0, muted
    return int(round(val * 100)), muted


def is_recorder_running(proc_root: Path = Path("/proc")) -> bool:
    """Detect gpu-screen-recorder via /proc/*/comm (matching both full and
    15-char kernel-truncated comm), falling back to pgrep -x."""
    if proc_root.is_dir():
        try:
            entries = list(proc_root.glob("[0-9]*"))
        except OSError:
            entries = []
        if entries:
            for entry in entries:
                try:
                    comm = (entry / "comm").read_text(encoding="utf-8", errors="ignore").strip()
                except OSError:
                    continue
                if comm == RECORDER_NAME:
                    return True
                if comm == RECORDER_COMM_TRUNC:
                    try:
                        raw = (entry / "cmdline").read_bytes().split(b"\x00", 1)[0]
                        if raw:
                            if os.path.basename(raw.decode("utf-8", "ignore")) == RECORDER_NAME:
                                return True
                            continue
                    except OSError:
                        pass
                    return True
            return False
    return bool(run(["pgrep", "-x", RECORDER_NAME]))


def collect(audio: bool = False) -> dict[str, Any]:
    with concurrent.futures.ThreadPoolExecutor(max_workers=5 if audio else 3) as pool:
        f_night = pool.submit(run, nightlight_command())
        f_ts = pool.submit(run, ["tailscale", "ip", "-4"])
        f_rec = pool.submit(is_recorder_running)
        if audio:
            f_sink = pool.submit(run, ["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
            f_src = pool.submit(run, ["wpctl", "get-volume", "@DEFAULT_AUDIO_SOURCE@"])
        status: dict[str, Any] = {
            "nightlight": parse_nightlight(f_night.result()),
            "tailscale": parse_tailscale(f_ts.result()),
            "rec": bool(f_rec.result()),
        }
        if audio:
            status["vol"], status["muted"] = parse_wpctl_volume(f_sink.result())
            status["micMuted"] = parse_wpctl_volume(f_src.result())[1]
    return status


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--audio", action="store_true", help="also read volume and mute state with wpctl")
    args = parser.parse_args(argv)
    print(json.dumps(collect(audio=args.audio)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
