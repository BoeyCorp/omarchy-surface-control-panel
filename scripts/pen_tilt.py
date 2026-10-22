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
grab the device, so the compositor gets every pen event as before. When the
node goes away (iptsd restarts), the script looks for it again.
"""

from __future__ import annotations

import ctypes
import fcntl
import json
import math
import select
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


def read_tilt(path: Path, emit_tilt) -> None:
    """Read the stylus at `path` until the node goes away (OSError). Sends the
    tilt at most 60 times each second; the last sample before the pen stops
    is sent too, after MIN_INTERVAL."""
    with open(path, "rb", buffering=0) as dev:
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
        pending = None
        while True:
            # Wait for an event. With a sample held back by the rate limit,
            # wait only until it may go out.
            timeout = None if pending is None else max(0.0, MIN_INTERVAL - (time.monotonic() - last_time))
            ready, _, _ = select.select([dev], [], [], timeout)
            if not ready:
                if pending is not None and pending != last:
                    emit_tilt(pending)
                    last, last_time = pending, time.monotonic()
                pending = None
                continue
            data = dev.read(EVENT.size)
            if not data or len(data) < EVENT.size:
                raise OSError("the stylus node closed")
            _, _, etype, code, value = EVENT.unpack(data)
            if etype == EV_ABS and code in axes:
                axes[code][0] = value
            elif etype == EV_SYN and code == SYN_REPORT:
                tilt = (degrees(ABS_TILT_X), degrees(ABS_TILT_Y))
                if tilt == last:
                    pending = None
                elif time.monotonic() - last_time >= MIN_INTERVAL:
                    emit_tilt(tilt)
                    last, last_time, pending = tilt, time.monotonic(), None
                else:
                    pending = tilt


def main() -> int:
    # Stop when the shell that started this script stops.
    try:
        ctypes.CDLL("libc.so.6", use_errno=True).prctl(1, signal.SIGTERM)  # 1 = PR_SET_PDEATHSIG
    except OSError:
        pass
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    # iptsd makes the virtual stylus again when it restarts (after a touch
    # setting change or a resume). Look for the node again, with a back-off,
    # and say each change of state once.
    state = None
    delay = 1.0
    while True:
        path = find_stylus()
        if path is None:
            new_state = "no-device"
        else:
            try:
                state = None
                delay = 1.0
                read_tilt(path, lambda t: emit({"x": t[0], "y": t[1]}))
            except PermissionError:
                new_state = "no-access"
            except OSError:
                new_state = None  # the node went away: look for it again
            else:
                new_state = None
        if new_state and new_state != state:
            emit({"error": new_state})
        state = new_state or state
        time.sleep(delay)
        delay = min(delay * 2, 10.0)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (BrokenPipeError, KeyboardInterrupt):
        sys.exit(0)
