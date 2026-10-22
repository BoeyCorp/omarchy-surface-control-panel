#!/usr/bin/env python3
"""Pen tilt for the Scratchpad.

Qt Quick gives QML the pen pressure, but not the tilt. This script reads the
tilt from the evdev node of the iptsd virtual stylus and prints one JSON line
for each change, at most 60 lines each second:

    {"x": -12.5, "y": 30.0}       tilt in degrees, 0 = the pen is upright
    {"error": "no-device"}       no stylus with tilt was found
    {"error": "no-access"}       the node is not readable (udev rule missing)

The udev rule 70-surface-dial.rules (package omarchy-surface) gives the
logged-in user read access to the node. The script only reads: it does not
grab the device, so the compositor gets every pen event as before.
"""

from __future__ import annotations

import ctypes
import fcntl
import json
import math
import os
import signal
import struct
import sys
import time
from pathlib import Path

INPUT = Path("/sys/class/input")
STYLUS_NAMES = ("IPTSD Virtual Stylus",)

EV_SYN, EV_ABS = 0x00, 0x03
SYN_REPORT = 0
ABS_TILT_X, ABS_TILT_Y = 0x1A, 0x1B
# struct input_event on 64-bit Linux: timeval (2 × long), type, code, value.
EVENT = struct.Struct("llHHi")
# struct input_absinfo: value, minimum, maximum, fuzz, flat, resolution.
ABSINFO = struct.Struct("6i")
MIN_INTERVAL = 1 / 60


def eviocgabs(axis: int) -> int:
    """_IOR('E', 0x40 + axis, struct input_absinfo)."""
    return (2 << 30) | (ABSINFO.size << 16) | (ord("E") << 8) | (0x40 + axis)


def has_tilt(abs_bits: str) -> bool:
    """The `capabilities/abs` bitmap (hex words, highest first) has both tilt axes."""
    try:
        value = int("".join(f"{int(w, 16):016x}" for w in abs_bits.split()), 16)
    except ValueError:
        return False
    return bool(value >> ABS_TILT_X & 1 and value >> ABS_TILT_Y & 1)


def find_stylus(root: Path = INPUT) -> Path | None:
    for node in sorted(root.glob("event*")):
        try:
            name = (node / "device/name").read_text().strip()
            abs_bits = (node / "device/capabilities/abs").read_text().strip()
        except OSError:
            continue
        if name.startswith(STYLUS_NAMES) and has_tilt(abs_bits):
            return Path("/dev/input") / node.name
    return None


def to_degrees(value: int, minimum: int, maximum: int, resolution: int) -> float:
    """Linux gives the tilt resolution in units per radian. Without one,
    take the axis range as -90..90 degrees."""
    if resolution > 0:
        return math.degrees(value / resolution)
    span = max(abs(minimum), abs(maximum))
    return value * 90 / span if span else 0.0


def emit(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def main() -> int:
    # Stop when the shell that started this script stops.
    try:
        ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # 1 = PR_SET_PDEATHSIG
    except OSError:
        pass
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    path = find_stylus()
    if path is None:
        emit({"error": "no-device"})
        return 0
    try:
        fd = os.open(path, os.O_RDONLY)
    except OSError:
        emit({"error": "no-access"})
        return 0

    with os.fdopen(fd, "rb", buffering=0) as dev:
        axes = {}
        for axis in (ABS_TILT_X, ABS_TILT_Y):
            buf = bytearray(ABSINFO.size)
            fcntl.ioctl(dev, eviocgabs(axis), buf)
            axes[axis] = list(ABSINFO.unpack(buf))  # value, min, max, fuzz, flat, res

        def degrees(axis: int) -> float:
            value, minimum, maximum, _, _, resolution = axes[axis]
            return round(to_degrees(value, minimum, maximum, resolution), 1)

        last = None
        last_time = 0.0
        while True:
            data = dev.read(EVENT.size)
            if not data or len(data) < EVENT.size:
                return 0
            _, _, etype, code, value = EVENT.unpack(data)
            if etype == EV_ABS and code in axes:
                axes[code][0] = value
            elif etype == EV_SYN and code == SYN_REPORT:
                now = time.monotonic()
                tilt = (degrees(ABS_TILT_X), degrees(ABS_TILT_Y))
                if tilt != last and now - last_time >= MIN_INTERVAL:
                    emit({"x": tilt[0], "y": tilt[1]})
                    last, last_time = tilt, now


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (BrokenPipeError, KeyboardInterrupt):
        sys.exit(0)
