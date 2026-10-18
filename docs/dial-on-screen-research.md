# Surface Dial on the screen: research

Goal: on Windows, when the Surface Dial sits on the screen, the menu draws a
ring around the Dial. To do this on Linux, the overlay needs the position of
the Dial on the screen. This note records what is known.

Hardware: Surface Laptop Studio 1, touchscreen `045E:0C1B` ("Intel Touch Host
Controller", `hidraw12`, driver `ithc`), iptsd 3.1.0. Date: 2026-10-18.

## Result so far

The digitizer firmware does not report the Dial on its own. Windows must send
the firmware a command first. That command is not known.

Until it is known, the overlay uses the edge style: near a screen edge, the
menu stays at the pointer and the items sit on an arc (option B in the plugin).

## Tests

| # | Test | Tool | Result |
|---|---|---|---|
| 1 | Touch events from iptsd while the Dial is on the screen | `spike/touch-capture.py` | 0 frames |
| 2 | Raw heat maps: finger, then the Dial on the screen, then a hand on the Dial while it turns | `iptsd-dump`, `iptsd-plot` | Finger: 152 frames with one clear contact. Dial: 10 empty frames (all pixels equal), then no frames. The firmware sends frames only when it detects contact, and it did not detect the Dial. |
| 3 | Feature reports (read only) | `spike/ipts-features.py` | See "Feature reports". No mode value that is clearly for the Dial. |
| 4 | All input reports while the Pen and the Dial are used | `spike/ipts-listen.py` | Only heat map (7, 8, 26, 28) and Pen (12, 13) reports. The vendor reports (33, 34, 84, 88, 98, 101, 110) never came. |

## Report descriptor

The descriptor (`/sys/class/hidraw/hidraw12/device/report_descriptor`,
1268 bytes) has no Dial or Puck usage. Its main collection is
`Digitizer:0x0F` (Capacitive Heat Map Digitizer): the device sends raw heat
maps, and host software finds the contacts (iptsd on Linux, a Microsoft
driver on Windows).

Application collections:

| Collection | Reports | Notes |
|---|---|---|
| `0xff0b:0x0b` | Feature 41–45, 72; Input 46–55 | Bulk vendor data in many sizes |
| `Digitizer:0x0F` | Input 7, 8, 10–13, 26, 28 (heat map and stylus data); Feature 5 (1 byte, `0xff00:0xc8`), 6 (metadata), 9, 17 | iptsd uses report 5 to set the mode |
| `0xff0f:0x50` | Input/Output 31 (60 bytes); Input 33, 34; Feature 34, 35 | Vendor |
| `Digitizer:0x04` | Input 64 | Simple single-touch report (tip, X, Y) |
| `0xfff4:0x01` | Input 84, 110; Output 85, 111; Feature 86, 112, 115 | **Lead.** 6-byte fields (`0xfff4:0x02`, the size of a Bluetooth address), a flag bit (`0xfff4:0x08`), and in report 111 a 16-byte field (`0xfff4:0x14`, the size of a pairing key) |
| `0xff0b:0x101` | Feature 95, 96; Input/Output 96, 98, 101 | Vendor |
| `Digitizer:0x02` | Input 1 | Pen |
| `0xffa1:0x60` | Input 88 | Vendor |
| `0xff0f:0x51` | Feature 102 | Probably the firmware version |

Theory: the Windows drivers "Surface Digitizer Integration" and "Surface Dial
Detection" tell the digitizer about the paired Dial (for example its
Bluetooth address, through output report 85 or 111). Only then does the
firmware look for the Dial pattern and report it. Microsoft added on-screen
Dial support to Surface Pro 4 later, with a firmware update and these two
drivers, which supports this theory.

## Feature reports (read, full mode not active at the time)

| Report | Value |
|---|---|
| 5 | `00` |
| 6, 96 | Heat map metadata: floats such as 178, 180, 182, 90, 100, 1.0 |
| 9, 17 | All zero |
| 41–43, 72, 34, 35, 86 | Only the report ID (no data) |
| 95 | `00 00 00 01 00 …` |
| 102 | `01 0a b0 35 05 00 28 03 00 00 ea 05 06 …` |
| 112 | `02` (flag `0xfff4:0x22` on, flag `0xfff4:0x10` off) |
| 115 | `fe ff` |

Note: test 3 ran while the digitizer was in single-touch mode (see the
warning below), so report 5 read 0. Read it again in full mode.

## Warning: `iptsd-dump` changes the digitizer mode

`iptsd-dump` switches the digitizer to the full (heat map) mode when it
starts, and back to the single-touch mode when it stops. If iptsd runs at the
same time, iptsd then gets no data: the Pen stops on the screen, and the
iptsd settings have no effect. After `iptsd-dump`, run
`sudo systemctl restart iptsd@dev-hidraw12.service`.

`iptsd-dump` writes to its own file in `/tmp` (`iptsd_<vid>_<pid>_<time>.bin`),
not to standard output.

## Next steps

1. **Windows drivers (no risk to the device).** Get the public Surface Laptop
   Studio driver pack from Microsoft. Look in the "Surface Digitizer
   Integration" and "Surface Dial Detection" drivers for the report IDs 84–86,
   110–112, 115, and for the command format.
2. **Test writes (risk).** Only with a known command format: write to reports
   85 or 111, then record with `iptsd-dump` while the Dial is on the screen.
   A restart probably recovers from a bad mode, but an unknown command can
   make a permanent change.

## Sources

- [Thurrott: Surface Pro 4 picks up on-screen Surface Dial support](https://www.thurrott.com/mobile/microsoft-surface/156480/surface-pro-4-picks-screen-surface-dial-support)
- [gHacks: Microsoft's Surface Dial](https://www.ghacks.net/2016/10/27/microsoft-surface-dial) ("Touch digitizer reports the onscreen location through a capacitive pattern")
- [LKML: HID: microsoft: support the Surface Dial](https://lkml.iu.edu/hypermail/linux/kernel/1807.1/05376.html)
- [linux-surface/iptsd issue #198](https://github.com/linux-surface/iptsd/issues/198) (`iptsd-dump` output file)
