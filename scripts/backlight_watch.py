#!/usr/bin/env python3
"""Print the backlight brightness in percent, then once more on every change.

Runs as one long-lived process for SystemActionService.qml. It blocks on
inotifywait (or udevadm monitor when inotifywait is not installed), so it
uses no CPU between changes.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import time
from pathlib import Path

BACKLIGHT_ROOT = Path("/sys/class/backlight")


def brightness_files(root: Path = BACKLIGHT_ROOT) -> list[Path]:
    return sorted(root.glob("*/brightness"))


def read_percent(root: Path = BACKLIGHT_ROOT) -> int | None:
    """Brightness of the first readable backlight device, 0-100."""
    for brightness in brightness_files(root):
        try:
            current = float(brightness.read_text().strip())
            maximum = float((brightness.parent / "max_brightness").read_text().strip())
        except (OSError, ValueError):
            continue
        if maximum > 0:
            return int(round(current * 100.0 / maximum))
    return None


def watch_command(files: list[Path]) -> list[str]:
    if files and shutil.which("inotifywait"):
        return ["inotifywait", "-m", "-q", "-e", "modify,close_write", *map(str, files)]
    return ["udevadm", "monitor", "--udev", "--subsystem-match=backlight"]


def emit(value: int | None) -> None:
    if value is not None:
        print(value, flush=True)


def main() -> int:
    emit(read_percent())
    while True:
        try:
            proc = subprocess.Popen(
                watch_command(brightness_files()), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True
            )
            assert proc.stdout is not None
            for _ in proc.stdout:
                emit(read_percent())
        except (OSError, ValueError):
            pass
        time.sleep(1)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
