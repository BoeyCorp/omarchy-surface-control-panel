#!/usr/bin/env python3
"""Phase 0 spike: read Surface Dial events and send haptic reports.

No third-party modules. Needs packaging/70-surface-dial.rules installed.
Usage: dial-test.py [seconds]
"""
import glob, os, select, struct, sys, time

VID_PID = "045E:091B"
EV_KEY, EV_REL = 0x01, 0x02
BTN_0, REL_DIAL = 0x100, 0x07
EVENT = struct.Struct("llHHi")  # struct input_event on 64-bit Linux


def find_nodes():
    event = hidraw = None
    for path in glob.glob("/sys/class/input/event*/device/id"):
        ids = [open(f"{path}/{f}").read().strip() for f in ("vendor", "product")]
        name = open(f"{path}/../name").read().strip()
        if ids == ["045e", "091b"] and "Multi Axis" in name:
            event = "/dev/input/" + path.split("/")[4]
    for path in glob.glob("/sys/class/hidraw/hidraw*"):
        if VID_PID in os.path.realpath(f"{path}/device"):
            hidraw = "/dev/" + os.path.basename(path)
    return event, hidraw


def buzz(fd, repeat=0, waveform=3):
    # Output report 1: Repeat Count, Manual Trigger (3 = click), Retrigger Period (u16).
    os.write(fd, bytes([0x01, repeat, waveform, 0x00, 0x00]))


def main():
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 30
    event, hidraw = find_nodes()
    print(f"event node: {event}\nhidraw node: {hidraw}")
    if not event or not hidraw:
        sys.exit("Dial not found. Is it connected?")
    ev = os.open(event, os.O_RDONLY | os.O_NONBLOCK)
    hid = os.open(hidraw, os.O_RDWR)
    print("haptic: 3 clicks")
    for _ in range(3):
        buzz(hid); time.sleep(0.3)
    print(f"Rotate and press the Dial for {seconds:.0f} s ...")
    total = presses = 0
    end = time.time() + seconds
    while time.time() < end:
        if not select.select([ev], [], [], 0.2)[0]:
            continue
        data = os.read(ev, EVENT.size * 64)
        for i in range(0, len(data), EVENT.size):
            _, _, etype, code, value = EVENT.unpack_from(data, i)
            if etype == EV_REL and code == REL_DIAL:
                total += value
                print(f"rotate {value:+d}  (total {total:+d})")
            elif etype == EV_KEY and code == BTN_0:
                print("press" if value else "release")
                if value:
                    presses += 1
                    buzz(hid)
    print(f"RESULT rotation_total={total} presses={presses}")


if __name__ == "__main__":
    main()
