# Phase 0 results

Hardware: Surface Laptop Studio, kernel 7.2.8-7-omarchy-bore, Hyprland 0.56.2,
BlueZ 5.87, iptsd 3.1. Date: 2026-10-18.

| # | Test | Result |
|---|---|---|
| 1 | Dial rotation and press events | **Pass.** 12 presses, rotation in both directions. |
| 2 | Dial haptic pulse | **Pass.** The user felt the clicks. |
| 3 | Pen top button keys | **Pass** with key code binds (see below). |
| 4 | Pen battery over Bluetooth | **Pass.** BlueZ `Battery1` reports 22 %. |
| 5 | `tablet.output` in Lua | **Pass.** |

## 1–2. Surface Dial

- Input devices: `Surface Dial System Multi Axis` (`REL_DIAL`, `BTN_0`) and
  `Surface Dial System Control`. Bus 0005 (Bluetooth), `045E:091B`.
- The Dial disconnects when idle, and the event node number changes on each
  connection. `surfaced` must handle hotplug (udev monitor) and must not store
  node paths.
- Battery: BlueZ `Battery1` reports the value (98 % after the pairing).
- Access: `/dev/input/event*` is `root:input 0660`. `/dev/hidraw*` is
  `root:root 0600`. The user is not in the `input` group. The package must
  install `packaging/70-surface-dial.rules` (`uaccess`).

### HID report descriptor, report ID 1 (haptics part)

Decoded from `/sys/class/hidraw/hidraw13/device/report_descriptor` (488 bytes).

Feature report 1 (8 bytes), "set mode":

| Byte | Field | Notes |
|---|---|---|
| 0 | Report ID = `0x01` | |
| 1–2 | Resolution Multiplier (u16 LE) | Detents per turn, 0–3600 |
| 3 | Repeat Count | |
| 4 | Auto Trigger | 1–7; `0x03` = click on each detent, `0x02` = off |
| 5 | Waveform Cutoff Time | 0–10 |
| 6–7 | Retrigger Period (u16 LE) | 0–2000 |

Output report 1 (5 bytes), "buzz now":

| Byte | Field |
|---|---|
| 0 | Report ID = `0x01` |
| 1 | Repeat Count |
| 2 | Manual Trigger (waveform ordinal, `0x03` = click) |
| 3–4 | Retrigger Period (u16 LE) |

Waveform list (feature report 2): ordinals 3, 4, 5 map to haptic usages
`0x1003`, `0x1004`, `0x1004`.

### Event data (30 s test)

- `REL_DIAL` values are small steps (±1 to ±17 per event). The default
  Resolution Multiplier is 3600, so one unit is about 0.1°. `surfaced` must
  set the multiplier (feature report 1) to get real detents.
- A press often comes with ±1 to ±3 units of rotation. `surfaced` must ignore
  rotation of less than one detent while the button is down.
- `packaging/70-surface-dial.rules` works: it adds an ACL for the user on
  both event nodes and on the hidraw node.

## 3–4. Surface Pen 1776

- Paired and bonded, Modalias `usb:v045Ep0921d0030`.
- Services: Device Information, Battery, HID.
- Pairing note: the Pen paired only while a `bluetoothctl` agent was the
  default agent (see PLAN.md, risk 6).
- The first pairing was broken: BlueZ HOG reads failed with "unlikely error",
  so no input device was made. Remove the record and pair again (the same fix
  as for the Dial). After that: `Surface Pen Keyboard` and `Surface Pen`.

### Top button keys (raw evdev, `spike/key-capture.py`)

| Action | Raw keys | Hyprland bind that works |
|---|---|---|
| Click | `KEY_LEFTMETA` + `KEY_F20` | `SUPER + code:198` |
| Double click | `KEY_LEFTMETA` + `KEY_F19` | `SUPER + code:197` (`SUPER + F19` also works) |
| Hold | `KEY_LEFTMETA` + `KEY_F18` | `SUPER + code:196` |

- The keymap gives F20 the name `XF86AudioMicMute` and F18 the name
  `XF86Launch9`. So binds on the names `F20` and `F18` never fire.
  `surface.lua` must use key codes for all three binds.
- The Pen sends Meta down, F-key down, Meta up, F-key up, all in under 30 ms.
- The "Learn" button needs read access to `Surface Pen Keyboard`. The udev
  rule now covers `045E:0921`.

## 5. Hyprland tablet settings

`hyprctl eval 'hl.config({ input = { tablet = { output = "eDP-1" } } })'`
sets the option at runtime. `hyprctl getoption input:tablet:output` reads it
back. All `input:tablet:*` options exist: `output`, `transform`,
`left_handed`, `region_position`, `region_size`, `relative_input`,
`active_area_size`, `active_area_position`, `absolute_region_position`.

Two monitors are connected (`eDP-1` 2400×1600, `DP-1` 3440×1440), and
`tablet.output` is empty by default. So the "Map pen to" control is necessary.

## Build environment

`cargo` and `rustc` are not installed. Install `rust` before phase 1.
