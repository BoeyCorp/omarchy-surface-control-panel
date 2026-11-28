#!/usr/bin/env python3
"""Print the backlight brightness in percent, then once more on every change.

Runs as one long-lived process for SystemActionService.qml. It blocks on
inotifywait (or udevadm monitor when inotifywait is not installed), so it
uses no CPU between changes.
"""

from __future__ import annotations

import ctypes
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

BACKLIGHT_ROOT = Path("/sys/class/backlight")
INITIAL_BACKOFF = 1.0
MAX_BACKOFF = 30.0
STABLE_RUN_SECONDS = 10.0


def _load_prctl() -> Any | None:
    """Load libc and configure prctl(2) argtypes once, before any fork()."""
    try:
        libc = ctypes.CDLL("libc.so.6", use_errno=True)
        prctl = libc.prctl
        prctl.argtypes = [
            ctypes.c_int,
            ctypes.c_ulong,
            ctypes.c_ulong,
            ctypes.c_ulong,
            ctypes.c_ulong,
        ]
        prctl.restype = ctypes.c_int
        return prctl
    except (OSError, AttributeError):
        return None


_PRCTL = _load_prctl()


def brightness_files(root: Path = BACKLIGHT_ROOT) -> list[Path]:
    return sorted(root.glob("*/brightness"))


def read_percent(root: Path = BACKLIGHT_ROOT) -> int | None:
    """Brightness of the first readable backlight device, clamped to 0-100."""
    for brightness in brightness_files(root):
        try:
            current = float(brightness.read_text().strip())
            maximum = float((brightness.parent / "max_brightness").read_text().strip())
        except (OSError, ValueError):
            continue
        if maximum > 0:
            pct = int(round(current * 100.0 / maximum))
            return max(0, min(100, pct))
    return None


def watch_command(files: list[Path]) -> list[str]:
    if files and shutil.which("inotifywait"):
        return ["inotifywait", "-m", "-q", "-e", "close_write", *map(str, files)]
    return ["udevadm", "monitor", "--udev", "--subsystem-match=backlight"]


def emit(value: int | None) -> None:
    if value is not None:
        print(value, flush=True)


def die_with_parent() -> None:
    """Run in the child before exec: the kernel sends it SIGTERM when this
    script dies, also after a SIGKILL that skips every finally block."""
    if _PRCTL is not None:
        try:
            _PRCTL(1, signal.SIGTERM, 0, 0, 0)  # 1 = PR_SET_PDEATHSIG
        except OSError:
            pass


def main() -> int:
    stop = False
    active_pid: int | None = None

    def _handle_sigterm(_signum: int, _frame: Any) -> None:
        nonlocal stop
        stop = True
        pid = active_pid
        if pid is not None:
            try:
                os.kill(pid, signal.SIGTERM)
            except OSError:
                pass

    signal.signal(signal.SIGTERM, _handle_sigterm)

    last_emitted: int | None = None

    def maybe_emit(value: int | None) -> None:
        nonlocal last_emitted
        if value is not None and value != last_emitted:
            emit(value)
            last_emitted = value

    try:
        maybe_emit(read_percent())
    except BrokenPipeError:
        return 0

    backoff = INITIAL_BACKOFF
    while not stop:
        proc: subprocess.Popen[str] | None = None
        started_at = time.monotonic()
        try:
            proc = subprocess.Popen(
                watch_command(brightness_files()),
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                preexec_fn=die_with_parent,
            )
            active_pid = proc.pid
            if stop:
                proc.terminate()
                break
            assert proc.stdout is not None
            for _ in proc.stdout:
                if stop:
                    break
                maybe_emit(read_percent())
        except BrokenPipeError:
            return 0
        except (OSError, ValueError):
            pass
        finally:
            active_pid = None
            if proc is not None:
                # Reap the child: a child that ended and is not waited for
                # stays as a zombie process.
                if proc.poll() is None:
                    proc.terminate()
                try:
                    proc.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()

        if stop:
            break

        ran_for = time.monotonic() - started_at
        if ran_for >= STABLE_RUN_SECONDS:
            backoff = INITIAL_BACKOFF

        deadline = time.monotonic() + backoff
        while not stop and time.monotonic() < deadline:
            time.sleep(min(0.2, max(0.0, deadline - time.monotonic())))

        if ran_for < STABLE_RUN_SECONDS:
            backoff = min(MAX_BACKOFF, backoff * 2.0)

    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
