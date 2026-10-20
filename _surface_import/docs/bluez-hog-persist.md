# Faster Dial wake-up: patched BlueZ (`bluez-hog-persist`)

This is optional. omarchy-surface works with the Arch `bluez` package.

## Problem

The Surface Dial goes to sleep after about 5 minutes idle. A turn wakes it,
and it connects again. With the Arch `bluez` package, the first turns after
the wake-up are lost. The Dial also gives no detent clicks for that time.

Measured on a Surface Laptop Studio 1 (time from the Bluetooth connection to
the first rotation that surfaced gets):

| bluetoothd | Mode | First input |
|---|---|---|
| Arch `bluez` 5.87 | default | about 950 ms |
| BlueZ master | default | about 800 ms |
| `bluez-hog-persist` 5.87-1 (patches 0001, 0002) | persist | 50–160 ms, but the first turn is too large (see below) |
| `bluez-hog-persist` 5.87-2 (patches 0001–0003) | persist | 50–160 ms, correct steps |

## Cause

The Dial sends its first rotation about 155 ms after the connection. But on
each reconnection, BlueZ removes the input device and makes it again. The
kernel driver must then wait for about 24 Bluetooth reads before the new
input device exists. The Dial input that comes before that is lost.

BlueZ has a mode that keeps the input device while the device is
disconnected: `UserspaceHID=persist` in `/etc/bluetooth/input.conf`. But
BlueZ 5.87 uses this mode only for keyboards.

After a sleep, the Dial also goes back to its default resolution (3600 units
for each turn). surfaced sets it to one unit for each detent. In persist mode,
BlueZ restores this setting: it sends the recorded requests to the Dial again.
In BlueZ 5.87, this list keeps each request since `bluetoothd` started. With
version 5.87-1 of this package, the replay took 0.4–0.7 s. During that time,
the Dial sent its reports in default units. For example, a turn of 3 detents
changed the volume from 50 % to 100 %. Patch 0003 makes the replay one request
long, so it is done before the first report.

## The patches

| Patch | Change |
|---|---|
| `0001-shared-uhid-Allow-persist-mode-for-all-device-types.patch` | Persist mode keeps the input device of all device types, not only keyboards. |
| `0002-input-hog-lib-Register-UHID-handlers-again-on-reconn.patch` | After a reconnection, BlueZ handles the requests of the kernel driver again. Without this patch, the Dial haptics stop after the first sleep. BlueZ master already has this fix. |
| `0003-shared-uhid-Keep-only-the-last-request-of-each-repor.patch` | After a reconnection, BlueZ sends the recorded report requests to the device again (the replay). Without this patch, BlueZ keeps all requests, so the replay gets longer each time. This patch keeps only the last request for each report. |

The package also sets `UserspaceHID=persist` in `/etc/bluetooth/input.conf`.

Patches 0001 and 0003 are offered to BlueZ upstream. If BlueZ accepts them,
this package is not necessary with a later BlueZ release. Then only
`UserspaceHID=persist` is necessary.

## Install

The package replaces only the Arch `bluez` package (`bluetoothd`). Keep
`bluez-utils` and `bluez-libs` from Arch.

1. Build and install the package:

   ```sh
   cd packaging/bluez-hog-persist
   makepkg -si
   ```

2. When pacman asks to remove `bluez`, type `y`.
3. Restart Bluetooth:

   ```sh
   sudo systemctl restart bluetooth
   ```

4. Turn the Dial to connect it.

If you changed `/etc/bluetooth/input.conf` before, pacman keeps your file and
writes `input.conf.pacnew`. Then add this line to `input.conf` yourself:

```ini
UserspaceHID=persist
```

## Check

```sh
pacman -Qo /usr/lib/bluetooth/bluetoothd    # bluez-hog-persist
grep '^UserspaceHID' /etc/bluetooth/input.conf
journalctl --user -u surfaced | grep 'dial: connected'
```

In persist mode, the input device stays while the Dial sleeps. So after a
Dial sleep and a wake-up, surfaced does not log a new `dial: connected` line.
Without persist mode, each wake-up adds a line.

## Updates

pacman does not update `bluez-hog-persist`, because it is not an Arch
package. When Arch releases a new `bluez`:

1. Set `pkgver` in `PKGBUILD` to the new version. Set `pkgrel=1`.
2. Run `makepkg -g`. Put the new checksums in `PKGBUILD`.
3. Run `makepkg -si`. If a patch does not apply, BlueZ changed the code. Go
   back to the Arch package (below) until the patches are updated.

`bluez-utils` and `bluez-libs` update with Arch. A small version difference
to `bluetoothd` is not a problem.

## Go back to the Arch package

```sh
sudo pacman -S bluez
sudo systemctl restart bluetooth
```

When pacman asks to remove `bluez-hog-persist`, type `y`. Then check that
`/etc/bluetooth/input.conf` has no `UserspaceHID=persist` line.

## Differences to the Arch package

- The package builds only `bluetoothd`, with the same plugins as Arch (MIDI,
  sixaxis, experimental).
- It does not install the man page `bluetoothd.8`.
- The patches have an effect only with `UserspaceHID=persist`.
- After an update from 5.87-1, restart Bluetooth. The restart clears the old
  list of recorded requests.

## Risk

Persist mode keeps an input device for each paired BLE input device while it
is disconnected. BlueZ removed this behavior for gamepads (BlueZ issue #848),
because games saw a gamepad that was not connected. If you use a BLE gamepad
and see this problem, go back to the Arch package.
