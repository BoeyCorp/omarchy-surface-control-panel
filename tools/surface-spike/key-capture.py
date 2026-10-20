#!/usr/bin/env python3
"""Phase 0 spike: print raw key events from the Surface Pen Keyboard.

No third-party modules. Needs packaging/70-surface-dial.rules installed.
Usage: key-capture.py [seconds]
"""
import glob, os, select, struct, sys, time

EV_KEY = 0x01
EVENT = struct.Struct("llHHi")
NAMES = {125: "KEY_LEFTMETA", 126: "KEY_RIGHTMETA", 188: "KEY_F18", 189: "KEY_F19", 190: "KEY_F20"}


def find_node(name="Surface Pen Keyboard"):
    for path in glob.glob("/sys/class/input/event*"):
        if open(f"{path}/device/name").read().strip() == name:
            return "/dev/input/" + os.path.basename(path)


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 60
    node = find_node()
    print(f"event node: {node}")
    if not node:
        sys.exit("Surface Pen Keyboard not found. Press the top button to wake the Pen.")
    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
    start = time.time()
    while time.time() - start < seconds:
        if not select.select([fd], [], [], 0.2)[0]:
            continue
        data = os.read(fd, EVENT.size * 64)
        for i in range(0, len(data), EVENT.size):
            _, _, etype, code, value = EVENT.unpack_from(data, i)
            if etype == EV_KEY:
                state = {0: "up", 1: "down", 2: "repeat"}.get(value, value)
                print(f"{time.time() - start:6.2f}s  code={code} ({NAMES.get(code, '?')})  {state}")


if __name__ == "__main__":
    main()
