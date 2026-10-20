#!/usr/bin/env python3
"""Spike: does the touchscreen report the Surface Dial when it sits on the screen?

Reads the iptsd virtual touchscreen and prints each touch contact (slot,
position, size). No third-party modules. The node is root:input, so run it
with sudo:

    sudo python3 -I spike/touch-capture.py [seconds]
"""
import glob, os, select, struct, sys, time

EV_SYN, EV_ABS = 0x00, 0x03
ABS = {
    0x2F: "slot", 0x30: "major", 0x31: "minor", 0x34: "orient",
    0x35: "x", 0x36: "y", 0x39: "id",
}
EVENT = struct.Struct("llHHi")


def find_node():
    for path in glob.glob("/sys/class/input/event*/device/name"):
        if open(path).read().startswith("IPTSD Virtual Touchscreen"):
            return "/dev/input/" + path.split("/")[4]
    return None


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 20
    node = find_node()
    if not node:
        sys.exit("IPTSD Virtual Touchscreen not found. Is iptsd running?")
    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
    print(f"{node}: put the Dial on the screen, leave it, then turn it. {seconds:.0f} s.")
    slots, slot, frames, end = {}, 0, 0, time.time() + seconds
    while time.time() < end:
        if not select.select([fd], [], [], 0.2)[0]:
            continue
        data = os.read(fd, EVENT.size * 64)
        for i in range(0, len(data), EVENT.size):
            _, _, etype, code, value = EVENT.unpack_from(data, i)
            if etype == EV_ABS and code in ABS:
                name = ABS[code]
                if name == "slot":
                    slot = value
                elif name == "id" and value == -1:
                    slots.pop(slot, None)
                else:
                    slots.setdefault(slot, {})[name] = value
            elif etype == EV_SYN and code == 0:
                frames += 1
                if frames % 5 == 0 and slots:
                    parts = [f"s{s}:({c.get('x')},{c.get('y')}) {c.get('major')}x{c.get('minor')}"
                             for s, c in sorted(slots.items())]
                    print(f"{time.strftime('%H:%M:%S')} {len(slots)} contacts  " + "  ".join(parts))
    print(f"RESULT frames={frames}")


if __name__ == "__main__":
    main()
