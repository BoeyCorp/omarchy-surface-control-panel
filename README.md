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
- **Surface Studio**: Surface Pen and Surface Dial status (BlueZ and the `omarchy-surface` daemon), and a pen scratchpad that saves PNG files to `~/Pictures/SurfaceNotes/`.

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
| `targetMonitor` | `eDP-1` | Output name of the Surface touchscreen |
| `targetWorkspace` | `10` | Workspace the panel window moves to when it opens |
| `m365IcsUrl` | empty | Published ICS URL (optional) |
| `refreshMinutes` | `2` | Calendar sync interval |

### IPC Commands

```bash
omarchy-shell boeycorp.surface-panel launch            # open (or focus) the panel
omarchy-shell boeycorp.surface-panel closeApp          # close the panel
omarchy-shell boeycorp.surface-panel openTab calendar  # home | calendar | deck | studio
omarchy-shell boeycorp.surface-panel refreshCalendar   # sync the calendar now
```

### Tests

```bash
python3 -m unittest tests.test_m365_calendar tests.test_plugin_structure tests.test_system_status tests.test_panel_scripts
```
