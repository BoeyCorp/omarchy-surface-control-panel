<img src="assets/icon.svg" width="64" height="64" alt="">

# Omarchy Surface Control Panel (`boeycorp.surface-panel`)

Touch-first, full-screen Omarchy control panel engineered for the Microsoft Surface display (`eDP-1`, `2400×1600@120Hz` @ `1.6×` scale) running natively inside `omarchy-shell` (**Quickshell / QtQuick 6.11**).

See [`docs/PLAN.md`](docs/PLAN.md) for the original feature plan. This README describes what the plugin does today.

## Key Capabilities

- **Pinned window on the Surface**: a full-screen Quickshell window that [`config/surface-panel.lua`](config/surface-panel.lua) places on `eDP-1` workspace 10, fully opaque. Opening the panel moves it to the workspace from the `targetWorkspace` setting and focuses it.
- **Dashboard**:
  - Microsoft 365 agenda with upcoming events only. Tap an event for its full details.
  - A 3 × 5 grid of colour-coded touch tiles, one row per group: audio (Audio Mute, Mic Mute, Change Output), screen (Nightlight, Caffeine, Theme), connectivity (Wi-Fi, Tailscale, Bluetooth), capture & tools (Screenshot, Screen Record, Clipboard), and power & session (Power Mode, System Menu, Lock Screen).
  - Touch sliders for PipeWire volume and the backlight, and Now Playing (cliamp or any MPRIS player).
  - Agent Hub overview (Claude Code, Antigravity, Codex) from the `boeycorp.agent-hub` plugin cache.
- **Microsoft 365 Calendar**: mini month, the selected day's events, and a week time grid with coloured event blocks.
  - Events come from the live Outlook session of `omaoutlook` (Microsoft 365 REST), a published ICS feed, and local reminders. Each event keeps its own time zone.
  - The event details popup shows the full body with tappable links, attendees and their responses, and buttons to join the Teams meeting (in `omateams`) or open the event in Outlook (workspace 8).
- **Macro Deck**: a 4-column touch grid from `~/.config/omarchy/surface-panel/deck.json`, with [`config/default-deck.json`](config/default-deck.json) as the fallback.
- **Surface & Accessory Settings** (replaces the deprecated `boeycorp.surface` plugin). Five pages:
  - **Device**: the paired Surface accessories with a drawing of each model and their battery levels (tap the Pen or the Dial to open its page), model and firmware, laptop battery health and cycles, the TLP power mode (through `pkexec`), and the refresh rate of the Surface screen.
  - **Pen**: top-button actions for click, double-click and hold (including "Open scratchpad" and custom commands), the monitor the pen maps to, orientation, left-handed mode, and the active area.
  - **Dial**: the current mode as large buttons, the wheel menu (turn modes on or off, change their order), haptics, hold time, detents and steps, per-app modes, and the custom mode commands.
  - **Touch**: touchscreen on or off, palm rejection, touch off near the pen (iptsd, through `pkexec`), and the monitor that touch maps to.
  - **Scratchpad**: pen drawing with pressure (Soft, Normal or Firm curve), the eraser end of the pen, a live pressure graph, and Save PNG to `~/Pictures/SurfaceNotes/`.
- **Surface Dial menu**: hold the Dial to open the radial mode menu on screen (`ui/DialOverlay.qml`).
- **Low-battery warning**: a notification when the Pen or the Dial drops to the `lowBattery` level.

## The surfaced daemon

The Pen, Dial and Touch settings live in the `surfaced` user daemon (Rust, in [`daemon/`](daemon/)). The panel talks to it over `$XDG_RUNTIME_DIR/omarchy-surface.sock` with one connection that receives live events, so it does not poll. The daemon was the `BoeyCorp/omarchy-surface` repository; it moved here with its history, and that repository is deprecated.

The daemon package (`omarchy-surface`) builds from this repo. There is no AUR package. Run one of these commands:

```bash
./install.sh --with-daemon            # install the panel and the daemon
packaging/install-local.sh            # install or update only the daemon
```

`install-local.sh` builds [`packaging/PKGBUILD`](packaging/PKGBUILD) from the files in this checkout (it does not download anything from GitHub), installs the package with `pacman` (it asks for your password), restarts `surfaced`, and runs `omarchy-surface apply` (the `surface.lua` hook in `hyprland.lua`). The **Install omarchy-surface** button in the Studio tab runs the same script in a terminal. `install.sh` tells you when the installed daemon is older than the panel.

**Dial scroll mode** needs write access to `/dev/uinput`. That access lets every app in your session make virtual input devices, so the package does not turn it on. If you want scroll mode (and Steam's udev rule does not already give the access), run:

```bash
sudo cp /usr/share/omarchy-surface/71-surface-dial-uinput.rules /etc/udev/rules.d/
sudo udevadm control --reload && sudo udevadm trigger --name-match=uinput
```

More detail: [`docs/surface/README.md`](docs/surface/README.md).

## Resource use

Native Quickshell services give PipeWire audio, Hyprland workspaces, UPower battery, BlueZ, and MPRIS without helper processes. The other polls (media, system status, Surface daemon, Agent Hub) run only while the panel window is open. The calendar syncs every `refreshMinutes` (default 2) in the background.

## Installation & Usage

```bash
./install.sh
```

Optional: configure a Microsoft 365 published calendar ICS URL (Outlook Web → Settings → Calendar → Shared calendars → Publish a calendar → ICS link). The live `omaoutlook` session works without it.

```bash
python3 scripts/m365_calendar.py --set-ics-url "https://outlook.office365.com/owa/calendar/.../reachcalendar.ics"
```

### Settings (bar widget)

| Key | Default | Meaning |
|---|---|---|
| `targetWorkspace` | `10` | Workspace the panel window moves to when it opens |
| `m365IcsUrl` | empty | Published ICS URL (optional) |
| `refreshMinutes` | `2` | Calendar sync interval |
| `lowBattery` | `20` | Surface Pen / Dial low-battery warning (%) |

### IPC Commands

```bash
omarchy-shell boeycorp.surface-panel launch            # open (or focus) the panel
omarchy-shell boeycorp.surface-panel closeApp          # close the panel
omarchy-shell boeycorp.surface-panel openTab calendar  # home | calendar | deck | studio
omarchy-shell boeycorp.surface-panel refreshCalendar   # sync the calendar now
omarchy-shell boeycorp.surface-panel openStudio dial   # pen | dial | touch | device | scratchpad

# The old boeycorp.surface target still works (pen, dial, touch, status, ...)
omarchy-shell boeycorp.surface status
```

### Tests

```bash
python3 -m unittest discover -s tests -p "test_*.py"
node --test tests/*.test.mjs
(cd daemon && cargo test)
```
