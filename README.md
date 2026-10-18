<img src="assets/icon.svg" width="64" height="64" alt="">

# Omarchy Surface Control Panel (`boeycorp.surface-panel`)

Touch-first, full-screen Omarchy control panel engineered for the Microsoft Surface display (`eDP-1`, `2400×1600@120Hz` @ `1.6×` scale) running natively inside `omarchy-shell` (**Quickshell / QtQuick 6.11**).

See [`docs/PLAN.md`](docs/PLAN.md) for the full feature specification and architecture plan.

## Key Capabilities

- **Dual Window Modes on `eDP-1`**:
  - **Workspace 10 Mode (Default)**: Full-screen Quickshell window pinned to `eDP-1` Workspace 10 via [`config/surface-panel.lua`](config/surface-panel.lua), keeping Workspace 9 free for normal desktop windows on the Surface.
  - **LayerShell Overlay Mode**: Summonable full-screen overlay on `eDP-1` (`WlrLayer.Overlay`). Switch between modes with one tap in the top header or via IPC.
- **Microsoft 365 Live Calendar & Mail Cockpit**:
  - Reads live `omaoutlook` status (`/run/user/$UID/omaoutlook/status.json`) for unread email count and one-tap **Inbox**, **Outlook Calendar**, and **New Mail (`mailto:`)** actions.
  - Syncs Microsoft 365 published `.ics` calendar feeds (`RRULE` recurrence expansion, local cache, and automatic **Microsoft Teams meeting URL extraction** with one-tap launch into `omateams`).
  - Includes a full interactive month calendar view, one-tap quick reminder creation, and a Pomodoro deep-work timer.
- **Touch Quick-Actions & Macro Deck**:
  - A 3 × 5 grid of colour-coded touch tiles, one row per group: audio (Audio Mute, Mic Mute, Change Output), screen (Nightlight, Caffeine, Theme), connectivity (Wi-Fi, Tailscale, Bluetooth), capture & tools (Screenshot, Screen Record, Clipboard), and power & session (Power Mode, System Menu, Lock Screen).
  - Full-width touch sliders for PipeWire master volume and Surface `eDP-1` backlight.
  - Customizable 4×3 StreamDeck-style macro pad (`~/.config/omarchy/surface-panel/deck.json`).
- **Surface Hardware Studio**:
  - Live Surface Pen and Surface Dial status + freehand Surface Pen scratchpad canvas.

## Installation & Usage

```bash
./install.sh
```

Configure your Microsoft 365 Published Calendar ICS URL (Outlook Web → Settings → Calendar → Shared calendars → Publish a calendar → ICS link):

```bash
python3 scripts/m365_calendar.py --set-ics-url "https://outlook.office365.com/owa/calendar/.../reachcalendar.ics"
```

### IPC Commands

```bash
# Focus Workspace 10 (or toggle active mode)
omarchy-shell boeycorp.surface-panel toggle

# Toggle LayerShell Overlay mode on eDP-1
omarchy-shell boeycorp.surface-panel toggleOverlay

# Switch explicitly between "workspace" (WS 10) and "overlay"
omarchy-shell boeycorp.surface-panel setMode workspace
omarchy-shell boeycorp.surface-panel setMode overlay
```
