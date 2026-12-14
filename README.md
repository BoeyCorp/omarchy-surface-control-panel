<img src="assets/icon.svg" width="64" height="64" alt="">

# Omarchy Surface Control Panel (`boeycorp.surface-panel`)

![Surface Panel](preview.png)

Touch-first, full-screen Omarchy control panel engineered for the Microsoft Surface display (`eDP-1`, `2400×1600@120Hz` @ `1.6×` scale) running natively inside `omarchy-shell` (**Quickshell / QtQuick 6.11**).

See [`docs/PLAN.md`](docs/PLAN.md) for the original feature plan. This README describes what the plugin does today.

## Key Capabilities

- **Pinned window on the Surface**: a full-screen Quickshell window that [`config/surface-panel.lua`](config/surface-panel.lua) places on `eDP-1` workspace 10, fully opaque. Opening the panel moves it to the workspace from the `targetWorkspace` setting and focuses it. Every control works with touch, the pen and the mouse.
- **Bar glyph**: a Surface Laptop glyph in the Omarchy bar opens the panel.
- **Dashboard**:
  - Microsoft 365 agenda with upcoming events only. Tap an event for its full details, or tap **Join** to open its Teams meeting.
  - A 3 × 5 grid of colour-coded touch tiles, one row per group: audio (Audio Mute, Mic Mute, Change Output), screen (Nightlight, Caffeine, Theme), connectivity (Wi-Fi, Tailscale, Bluetooth), capture & tools (Screenshot, Screen Record, Clipboard), and power & session (Power Mode, System Menu, Lock Screen).
  - Touch sliders for PipeWire volume and the backlight, and Now Playing (cliamp or any MPRIS player).
  - Agent Hub overview (Claude Code, Antigravity, Codex) from the `boeycorp.agent-hub` plugin cache, with the quota bars and the reset times.
- **Microsoft 365 Calendar**: mini month, the selected day's events, and a week time grid with coloured event blocks and a line for the current time.
  - Events come from the live Outlook session of `omaoutlook` (Microsoft 365 REST), a published ICS feed, and local reminders. Each event keeps its own time zone. Daily, weekly, monthly and yearly repeats work, also for old series.
  - The event details popup shows the full body with tappable links, attendees and their responses, and buttons to join the Teams meeting (in `omateams`) or open the event in Outlook (workspace 8).
  - **Meeting alerts**: a notification comes `meetingAlertMinutes` before each meeting, with **Join** and **Open** buttons. The alerts also come while the panel is closed.
  - One sync process stays open, so a sync takes less than a second.
- **Macro Deck**: a 4-column touch grid from `~/.config/omarchy/surface-panel/deck.json`, with [`config/default-deck.json`](config/default-deck.json) as the fallback. Category pills filter the tiles.
  - **Deck editor**: tap **Edit** (or press and hold a tile) to change a tile's label, badge, subtitle, command, category and colour. You can also add, delete and move tiles. The editor saves to `deck.json`.
- **Whiteboard & To-Do**:
  - **To-do list**: add, tick off and delete tasks. Done tasks move to the end, and **Clear done** removes them. The list is in `todo.json`.
  - **Whiteboards**: draw with the pen (with pressure) or a finger. The tools are Pen, Marker, Eraser, Line, Arrow, Box and Circle, with three sizes and six colours. The backgrounds are Plain, Grid, Dots and Lines. Undo, Redo, Clear (two taps) and Save PNG (to `~/Pictures/SurfaceNotes/`) are in the toolbar. Turn the pen over to erase.
  - **Notebook tabs**: up to 12 boards, as tabs under the drawing area. Tap **+** for a new board. Press and hold (or right-click) a tab to rename or delete it. Each board saves itself to `~/.config/omarchy/surface-panel/whiteboards/`.
- **Surface & Accessory Settings** (replaces the deprecated `boeycorp.surface` plugin). Five pages:
  - **Device**: the paired Surface accessories with a drawing of each model and their battery levels (tap the Pen or the Dial to open its page), model and firmware, laptop battery health and cycles, the TLP power mode (through `pkexec`), the refresh rate of the Surface screen, and the **screen rotation lock** (Normal, 90°, 180°, 270°). The pen and touch input turn with the screen, and the panel applies the rotation again after a Hyprland reload.
  - **Pen**: top-button actions for click, double-click and hold (including "Open scratchpad" and custom commands), the monitor the pen maps to, orientation, left-handed mode, and the active area.
  - **Dial**: the current mode as large buttons, the wheel menu (turn modes on or off, change their order), haptics, hold time, detents and steps, per-app modes, and the custom mode commands.
  - **Touch**: touchscreen on or off, palm rejection, touch off near the pen (iptsd, through `pkexec`), and the monitor that touch maps to.
  - **Scratchpad** (pen calibration): pen drawing with pressure and **tilt shading** (lean the pen to draw a wider line), the eraser end of the pen, live pressure and tilt gauges, and Save PNG. A left column shows the pressure curve and the tilt curve. Sliders set the firmness, the lightest line, the shading, and the lean angles where the shading starts and is full. The values are in `pen-feel.json`.
- **Third-party pens**: a Bluetooth pen with "pen" and "Surface" in its name (for example "Pen for Surface") shows in the accessory list with its battery. Pens that use the Microsoft Pen Protocol draw through the touchscreen, as the Surface Pen does. If the top button sends the Surface Pen keys (Super + F20, F19 or F18), the Pen page actions work for it too.
- **Surface Dial menu**: hold the Dial to open the radial mode menu on screen (`ui/DialOverlay.qml`).
- **Low-battery warning**: a notification when the Pen or the Dial drops to the `lowBattery` level.
- **Australian dates**: all dates show as "Thu 22 Oct" or "30 Jun 2026", and times use 12-hour AM/PM.

## The surfaced daemon

The Pen, Dial and Touch settings live in the `surfaced` user daemon (Rust, in [`daemon/`](daemon/)). The daemon also reads the pen tilt for the Scratchpad (`tilt-watch`), only while the Scratchpad is open. The panel talks to it over `$XDG_RUNTIME_DIR/omarchy-surface.sock` with one connection that receives live events, so it does not poll. The daemon was the `BoeyCorp/omarchy-surface` repository; it moved here with its history, and that repository is deprecated.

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

Native Quickshell services give PipeWire audio, Hyprland workspaces, UPower battery, BlueZ, and MPRIS without helper processes. The other polls (media, system status, Surface daemon, Agent Hub) run only while the panel window is open. The calendar syncs every `refreshMinutes` (default 2) while the panel is on screen, and every 15 minutes while it is hidden (often enough for the meeting alerts).

## Installation & Usage

This repository is an Omarchy shell plugin: `manifest.json` is at the root, and `omarchy plugin validate .` passes. Install it in one of two ways.

**As a git plugin** (the standard Omarchy method):

```bash
omarchy plugin add https://github.com/BoeyCorp/omarchy-surface-control-panel.git --enable
omarchy plugin update boeycorp.surface-panel    # later updates
```

`omarchy plugin add` does not run install scripts. The panel still opens and moves to `targetWorkspace`. For the window rule (pin to `eDP-1`, fully opaque) and the `surfaced` daemon, run `install.sh` from the plugin folder once:

```bash
~/.config/omarchy/plugins/boeycorp.surface-panel/install.sh --with-daemon
```

**From a local checkout** (for development): `install.sh` links the checkout into `~/.config/omarchy/plugins/`. Each save reloads the plugin.

```bash
./install.sh
```

If the plugin folder is already a real folder (from `omarchy plugin add`), `install.sh` does not replace it.

### Translations

All the text of the panel, the bar widget and the notifications is in [`i18n/en.json`](i18n/en.json). The shell reads it through `Translations`, so the text follows the language from Setup › Region › Language without a restart. To add a language, add a file with its Omarchy language code (for example `de.json`, `pt-BR.json`). A missing key falls back to English.

- The text functions in `model/*.js` take an optional last argument `t` (the `Translations.t` of the view). Without it, they return English, as in the node tests.
- Brand names (Microsoft 365, Teams, Tailscale, Bluetooth, Claude Code, Codex), units, the tile badges, log output and the window title stay in English. The Hyprland window rule finds the panel by its title.
- `tests/test_plugin_structure.py` fails when code uses a key that `en.json` does not have.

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
| `meetingAlertMinutes` | `2` | Meeting alert, minutes before the start (`0` = off) |
| `lowBattery` | `20` | Surface Pen / Dial low-battery warning (%) |

### IPC Commands

```bash
omarchy-shell boeycorp.surface-panel launch            # open (or focus) the panel
omarchy-shell boeycorp.surface-panel closeApp          # close the panel
omarchy-shell boeycorp.surface-panel openTab calendar  # home | calendar | deck | board | studio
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
