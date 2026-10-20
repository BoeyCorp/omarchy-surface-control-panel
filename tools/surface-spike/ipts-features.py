#!/usr/bin/env python3
"""Spike: read the feature reports of the IPTS touchscreen (read only).

Looks for the firmware mode that Windows uses for the on-screen Surface Dial.
It only reads (HIDIOCGFEATURE). It never writes to the device. The hidraw
node is root-only, so run it with sudo:

    sudo python3 -I spike/ipts-features.py [/dev/hidrawN]

The report IDs and sizes come from the report descriptor of 045E:0C1B
(Surface Laptop Studio 1).
"""
import fcntl, glob, os, sys

# Report ID -> payload size in bytes, from the descriptor.
FEATURES = {
    5: 1, 6: 119, 9: 63, 17: 63,          # heat map digitizer (0x0D:0x0F)
    72: 2, 41: 15, 42: 31, 43: 62,        # vendor 0xff0b:0x0b
    34: 16, 35: 16,                       # vendor 0xff0f:0x50
    86: 7, 112: 1, 115: 2,                # vendor 0xfff4:0x01
    95: 60, 96: 60,                       # vendor 0xff0b:0x101
    102: 58,                              # vendor 0xff0f:0x51
}


def hidiocgfeature(length):
    # _IOC(_IOC_READ | _IOC_WRITE, 'H', 0x07, length)
    return (3 << 30) | (length << 16) | (ord("H") << 8) | 0x07


def find_node():
    for path in glob.glob("/sys/class/hidraw/hidraw*"):
        if ":045E:0C1B." in os.path.realpath(path + "/device").upper():
            return "/dev/" + os.path.basename(path)
    return None


def main():
    node = sys.argv[1] if len(sys.argv) > 1 else find_node()
    if not node:
        sys.exit("IPTS touchscreen (045E:0C1B) not found")
    fd = os.open(node, os.O_RDWR)
    print(f"{node}: feature reports (read only)")
    for rid, size in FEATURES.items():
        buf = bytearray([rid] + [0] * size)
        try:
            n = fcntl.ioctl(fd, hidiocgfeature(len(buf)), buf, True)
            data = bytes(buf[:n]) if isinstance(n, int) and n > 0 else bytes(buf)
            print(f"id {rid:3d} ({size:3d} B): {data.hex(' ')}")
        except OSError as e:
            print(f"id {rid:3d} ({size:3d} B): error {e.strerror}")


if __name__ == "__main__":
    main()
