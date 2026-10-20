#!/usr/bin/env python3
"""Spike: listen to the IPTS touchscreen reports (read only).

Prints every report that is not heat map or pen data, in full, and counts the
others. It reads a copy of the reports that iptsd also gets, and it never
writes to the device. The hidraw node is root-only, so run it with sudo:

    sudo python3 -I spike/ipts-listen.py [seconds]

Report IDs come from the report descriptor of 045E:0C1B (Surface Laptop
Studio 1). Heat map and stylus data: 7, 8, 10-13, 26, 28 and 46-55. Pen: 1.
"""
import glob, os, select, sys, time
from collections import Counter

BULK = {1, 7, 8, 10, 11, 12, 13, 26, 28} | set(range(46, 56))
NAMES = {33: "0xff0f:0x50", 34: "0xff0f:0x50", 64: "touch 0x0D:0x04", 84: "0xfff4 in",
         88: "0xffa1:0x60", 98: "0xff0b:0x101", 101: "0xff0b:0x101", 110: "0xfff4 in"}


def find_node():
    for path in glob.glob("/sys/class/hidraw/hidraw*"):
        if ":045E:0C1B." in os.path.realpath(path + "/device").upper():
            return "/dev/" + os.path.basename(path)
    return None


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 40
    node = find_node()
    if not node:
        sys.exit("IPTS touchscreen (045E:0C1B) not found")
    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
    start = time.time()
    counts = Counter()
    print(f"{node}: listening for {seconds:.0f} s (read only)")
    while time.time() - start < seconds:
        if not select.select([fd], [], [], 0.2)[0]:
            continue
        try:
            data = os.read(fd, 16384)
        except BlockingIOError:
            continue
        if not data:
            continue
        rid = data[0]
        counts[rid] += 1
        if rid not in BULK:
            t = time.time() - start
            print(f"{t:6.2f}s id {rid:3d} {NAMES.get(rid, '')} ({len(data)} B): {data[:96].hex(' ')}")
    print("counts:", dict(sorted(counts.items())))


if __name__ == "__main__":
    main()
