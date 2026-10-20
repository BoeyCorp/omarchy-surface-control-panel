<img src="assets/icon.svg" width="64" height="64" alt="">

> **Moved (2026-10-20):** this daemon now lives in the Surface Control Panel
> repository (`BoeyCorp/omarchy-surface-control-panel`, folder `daemon/`). Its UI
> is the panel's **Surface & Accessory Settings** tab, plugin `boeycorp.surface-panel`.
> The `boeycorp.surface` bar plugin that this README describes is deprecated.
> Paths in this document that start at the repository root now start at
> `daemon/`, `packaging/` or `docs/surface/`.


# omarchy-surface

Settings for Microsoft Surface accessories on [Omarchy](https://omarchy.org):
the Surface Pen, the Surface Dial, and the touchscreen. The panel is an
omarchy-shell plugin, so it follows your Omarchy theme and works with the
keyboard.

<p>
  <img src="assets/screenshots/pen.png" width="32%" alt="Pen tab">
  <img src="assets/screenshots/dial.png" width="32%" alt="Dial tab">
  <img src="assets/screenshots/touch.png" width="32%" alt="Touch tab">
</p>

## Features

**Surface Pen**
- Map the pen to one monitor, or to all monitors.
- Set the orientation and the left-handed mode.
- Set the active area of the digitizer.
- Give actions to the top button: click, double click, and hold. Actions
  include a screenshot, a region screenshot, the Omarchy menu, play/pause, or
  your own command.

**Surface Dial**
- Modes: volume, brightness, scroll, zoom, workspace, media, undo/redo, and a
  custom mode with your own commands.
- Press and hold the Dial to open the mode menu at the pointer. Turn to
  select a mode. Press to confirm.
- Set the haptic feedback, the number of detents, the hold time, and the step
  of each mode.
- Optional app modes: a different mode for each app (by window class).

<img src="assets/screenshots/menu.png" width="280" alt="Dial mode menu">

**Touchscreen**
- Map the touchscreen to a monitor.
- Turn the touchscreen on or off. The pen still works when touch is off.
- Palm rejection, and touch off while the pen is near the screen (iptsd).

The bar icon shows the battery level of the Pen and the Dial.

## Requirements

| Item | Needed for |
|---|---|
| Omarchy with omarchy-shell and Hyprland (Lua config) | All |
| Bluetooth (BlueZ) | The Surface Dial and the Pen top button |
| A Surface computer with [linux-surface](https://github.com/linux-surface/linux-surface) and `iptsd` | Pen settings on the screen, touchscreen settings |

The Dial works on any Linux computer with Bluetooth. The project was tested
on a Surface Laptop Studio 1, with a Surface Pen 1776 and a Surface Dial.
Other Surface pens and computers are "best effort".

## Install

1. Add the panel:

   ```sh
   omarchy plugin add https://github.com/BoeyCorp/omarchy-surface-control-panel.git --enable
   ```

2. Build and install the daemon and the CLI from the panel's files
   (there is no AUR package):

   ```sh
   ~/.config/omarchy/plugins/boeycorp.surface-panel/packaging/install-local.sh
   ```

3. Start the daemon and connect it to Hyprland:

   ```sh
   omarchy-surface apply
   ```

   This command enables `surfaced.service`, writes
   `~/.config/hypr/surface.lua`, and adds one line to
   `~/.config/hypr/hyprland.lua` that loads it. Before it changes
   `hyprland.lua`, it makes a backup.

4. If the Dial was connected during the install, turn it off and on again.
   Then the new udev rule gives you access to it.

5. Check the installation:

   ```sh
   omarchy-surface doctor
   ```

### Pair the Pen and the Dial

The Omarchy Bluetooth agent does not accept the pairing request of these
devices. Pair them with `bluetoothctl`:

1. Put the device in pairing mode. On the Pen, hold the top button for about 7
   seconds. On the Dial, remove the bottom cover, then hold the button next to
   the batteries.
2. Run these commands. Replace `XX:XX:XX:XX:XX:XX` with the address that
   `scan on` shows.

   ```sh
   bluetoothctl
   scan on
   pair XX:XX:XX:XX:XX:XX
   trust XX:XX:XX:XX:XX:XX
   connect XX:XX:XX:XX:XX:XX
   ```

3. If `bluetoothctl` asks you to confirm, type `yes`.

## Use

- Click the Surface icon in the bar to open the panel.
- Use the keys `1`, `2`, and `3` to go to the Pen, Dial, and Touch tabs.
  The arrow keys move between rows. `Enter` changes a row.
- From a keybind or a script: `omarchy-shell boeycorp.surface pen`, `dial`,
  `touch`, `open`, or `close`.

### CLI

```sh
omarchy-surface status                      # daemon, Hyprland hook, accessories
omarchy-surface get                         # all settings
omarchy-surface set pen.output eDP-1        # change one setting
omarchy-surface set touch.output eDP-1
omarchy-surface monitors                    # monitor names for the settings above
omarchy-surface dial scroll                 # change the Dial mode
omarchy-surface haptic                      # test the Dial haptics
omarchy-surface touch palm on               # iptsd settings (asks for your password)
omarchy-surface touch reset
omarchy-surface doctor                      # check the installation
```

Run `omarchy-surface set --help` for more examples.

## How it works

| Part | Job |
|---|---|
| `surfaced` (systemd user service) | Owns the config. Reads the Dial, sends haptics, and runs the Dial actions. Writes `~/.config/hypr/surface.lua` and reloads Hyprland. |
| `omarchy-surface` | The CLI. It talks to `surfaced` over a Unix socket. |
| `boeycorp.surface` (this repo) | The omarchy-shell plugin: the bar icon, the panel, and the Dial menu. |
| `surface-iptsd-helper` | The only part that runs as root, through `pkexec`. It writes `/etc/iptsd.d/90-omarchy-surface.conf` and restarts iptsd. |

Files:

| File | Content |
|---|---|
| `~/.config/omarchy-surface/config.toml` | Your settings. Edit them in the panel or with the CLI. After a hand edit, run `systemctl --user reload surfaced`. |
| `~/.config/hypr/surface.lua` | Generated. Do not edit it: `surfaced` writes it again. |
| `/etc/iptsd.d/90-omarchy-surface.conf` | The touchscreen settings. They apply to all users of the computer. |

`surface.lua` sets only `input.tablet`, `input.touchdevice`, one layer rule,
and the Pen top button binds. If another tool (for example Hyprforge) also
sets `input.tablet`, the file that Hyprland loads last wins. `omarchy-surface
apply` adds its line at the end of `hyprland.lua`.

## Troubleshooting

| Problem | Fix |
|---|---|
| The panel says that surfaced is not installed | Do step 1 of the install. The panel button opens a terminal for it. |
| The panel says that surfaced is not running | Click the start button in the panel, or run `systemctl --user enable --now surfaced`. Read the log: `journalctl --user -u surfaced`. |
| The settings have no effect | Run `omarchy-surface apply`. It adds the line that loads `surface.lua`. |
| The Dial does nothing | Turn the Dial to wake it. Run `omarchy-surface doctor`. If the device is not readable, turn the Dial off and on again. |
| The touchscreen settings are not available | Install `iptsd` from the linux-surface repository. |
| The first turns after the Dial wakes up are lost | BlueZ makes the input device again on each reconnection. Optional fix: install the patched `bluez-hog-persist` package. See [docs/bluez-hog-persist.md](docs/bluez-hog-persist.md). |
| The Dial on the screen is not detected | Only some Surface computers support this, and only on Windows. The menu opens at the pointer. See [docs/dial-on-screen-research.md](docs/dial-on-screen-research.md). |

## Uninstall

1. Optional: reset the touchscreen settings: `omarchy-surface touch reset`.
2. Stop the daemon: `systemctl --user disable --now surfaced`.
3. Remove the panel: `omarchy plugin remove boeycorp.surface`.
4. Remove the package: `sudo pacman -R omarchy-surface`.
5. Optional: remove `~/.config/omarchy-surface/` and
   `~/.config/hypr/surface.lua`. Then remove the `hypr.surface` line from
   `~/.config/hypr/hyprland.lua`.

## Development

```sh
cd daemon
cargo build
cargo test
node --test ../test/*.test.mjs
```

- Run the daemon from the build directory: `target/debug/surfaced`.
- Link the repo into `~/.config/omarchy/plugins/boeycorp.surface`. After a
  change to a QML or JS file, run `omarchy-restart-shell`.
- Test the Dial without a Dial: `omarchy-surface simulate rotate 3`,
  `simulate press`, and `simulate hold`.
- To build the package from a local tree, see `.github/workflows/ci.yml`.

## License

[MIT](LICENSE)
