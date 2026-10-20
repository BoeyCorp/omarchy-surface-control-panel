# Surface Dial on the screen: research

Goal: on Windows, on the Surface devices that support it, the Dial can sit
on the screen. The menu then draws a ring around the Dial. To do this on
Linux, the overlay needs the position of the Dial on the screen. This note records what is known.

Hardware: Surface Laptop Studio 1, touchscreen `045E:0C1B` ("Intel Touch Host
Controller", `hidraw12`, driver `ithc`), iptsd 3.1.0. Date: 2026-10-18.

## Result

The Surface Laptop Studio does not support the Dial on the screen, also not
on Windows. The Linux port cannot add it. Three facts show this:

1. **Microsoft's list.** The "Meet Surface Dial" support page names the only
   devices with on-screen support: Surface Studio (all models), Surface Book
   2, Surface Pro 4, Surface Pro (5th Gen), and Surface Pro 6. Community
   answers say that Surface Pro 7, Surface Book 3, and Surface Pro X do not
   have it. A Microsoft MVP answered "Sorry, no, it does not" for the Surface
   Laptop Studio (2022).
2. **The Windows driver pack.** The Surface Laptop Studio pack
   (`SurfaceLaptopStudio_Win11_22631_26.091.12326.0.msi`) has no "Surface
   Dial Detection" or "Surface Digitizer Integration" driver. On the devices
   in the list, these drivers enable the on-screen Dial.
3. **The firmware.** With the Dial on the screen, the digitizer sends no
   contact and no change in the raw heat map (tests 1, 2, and 4). Host
   software (iptsd) cannot find a pattern that the firmware does not send.

The overlay keeps the edge style: near a screen edge, the menu stays at the
pointer and the items sit on an arc (option B in the plugin).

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
| `0xfff4:0x01` | Input 84, 110; Output 85, 111; Feature 86, 112, 115 | 6-byte fields (`0xfff4:0x02`, the size of a Bluetooth address), a flag bit, and a 16-byte field. **For the Pen, not the Dial:** the Windows driver `SurfacePenBleLcAddrAdaptationDriver` binds to `HID\VID_045E&UP:FFF4_U:0001`. It gives the digitizer the Bluetooth address of the paired Pen. |
| `0xff0b:0x101` | Feature 95, 96; Input/Output 96, 98, 101 | Vendor |
| `Digitizer:0x02` | Input 1 | Pen |
| `0xffa1:0x60` | Input 88 | Vendor |
| `0xff0f:0x51` | Feature 102 | Probably the firmware version |

First theory (now false): the Windows drivers "Surface Digitizer
Integration" and "Surface Dial Detection" tell the digitizer about the paired
Dial through the `0xfff4` reports. The driver pack shows that these reports
are for the Pen, and that the two Dial drivers are not in the pack.

## Windows driver pack

The pack was extracted outside the repo (`~/surface-re`, 1283 files).

| Search | Result |
|---|---|
| INF files that name Dial, Puck, or `UP:FFF4` | Only `SurfacePenBleLcAddrAdaptationDriver` (`UP:FFF4_U:0001`, Pen Bluetooth address) |
| SurfaceDialDetection, SurfaceDialIntegration | Not in the pack |
| `SurfaceVirtualFunctionEnum` ("DigitizerIntegration") | Binds to `UP:FF0F_U:0060` and `UP:FF0F_U:0052`. The Surface Laptop Studio descriptor has `0xff0f:0x50` and `0xff0f:0x51`, so the driver does not bind on this device. |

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

None. Do not write to reports 85 or 111: they hold the Pen pairing data, and
a bad write can break the Pen on the screen.

## Sources

- [Microsoft Support: Meet Surface Dial](https://support.microsoft.com/en-us/surface/meet-surface-dial-1e58a0e6-4d4a-6303-afcd-ef0234047628) (list of devices with on-screen support)
- [Microsoft Q&A: Does the new Surface Studio Laptop support Surface Dial on-screen detection?](https://learn.microsoft.com/en-us/answers/questions/2302321/does-the-new-surface-studio-laptop-support-surface)
- [Microsoft Q&A: Surface Dial does not work on-screen with Surface Pro](https://learn.microsoft.com/en-us/answers/questions/196f17b0-4279-48b7-aae7-c2083fa8f7ec/surface-dial-does-not-work-on-screen-w-surface-pro?forum=surface-all)

- [Thurrott: Surface Pro 4 picks up on-screen Surface Dial support](https://www.thurrott.com/mobile/microsoft-surface/156480/surface-pro-4-picks-screen-surface-dial-support)
- [gHacks: Microsoft's Surface Dial](https://www.ghacks.net/2016/10/27/microsoft-surface-dial) ("Touch digitizer reports the onscreen location through a capacitive pattern")
- [LKML: HID: microsoft: support the Surface Dial](https://lkml.iu.edu/hypermail/linux/kernel/1807.1/05376.html)
- [linux-surface/iptsd issue #198](https://github.com/linux-surface/iptsd/issues/198) (`iptsd-dump` output file)
