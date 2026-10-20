# Omarchy Surface Control Panel (`boeycorp.surface-panel`) — Architecture & Feature Plan

> **Status (2026-10-20):** this is the original plan, kept for reference. The
> [README](../README.md) describes what the plugin does today. Differences from
> this plan:
>
> - Not built: the LayerShell overlay mode, the System Vitals card, Surface Dial
>   mode switching, pen pressure, and the omaoutlook unread-mail badge.
> - Removed later: the Next Up banner, the 7-day week strip, the Pomodoro timer,
>   the quick reminder buttons, and the Pull / Send Window actions (they moved
>   the panel itself, because the panel is the active window when you tap it).
> - Changed: the Calendar tab is a week grid with a mini month; quick actions
>   are a 3 × 5 grid; calendar events come mainly from the live omaoutlook
>   session (Microsoft 365 REST), with the ICS feed as an optional extra.


## 1. Executive Summary

`boeycorp.surface-panel` is a touch-first, full-screen Omarchy-native control panel engineered for the Microsoft Surface display (`eDP-1`, `2400×1600@120Hz` at `1.6×` scale = `1500×1000` logical px, 3:2 aspect ratio) running inside the long-lived `omarchy-shell` (**Quickshell / QtQuick 6.11**) process.

### Core Decisions Locked In
1. **Windowing Strategy — Workspace 10 Default + Dual-Mode Support**:
   - **Default (`workspace` mode)**: Opens a borderless full-screen Quickshell `FloatingWindow` (`title: "Omarchy Surface Control Panel"`) pinned by Hyprland window rules (`~/.config/hypr/surface-panel.lua`) to **`eDP-1` Workspace 10 (`workspace = "10 silent"`, `fullscreen = true`)**. Workspace 9 on `eDP-1` remains available for standard desktop windows, and tapping the header toggle or bar icon switches `eDP-1` to Workspace 10.
   - **Secondary (`overlay` mode)**: Mounts a `PanelWindow` (`WlrLayershell` on `eDP-1`, `WlrLayer.Overlay`) that can be summoned over any active workspace on `eDP-1` via IPC (`omarchy-shell shell toggle boeycorp.surface-panel`) or one-tap mode switch in the top bar.
2. **Primary Calendar & Communications — Microsoft 365 (`omaoutlook` + `omateams`)**:
   - **Live M365 Calendar Pipeline (`scripts/m365_calendar.py` + `services/M365CalendarService.qml`)**:
     - Syncs Microsoft 365 calendar events via published Outlook/M365 `.ics` feed URL (with full `RRULE` recurrence expansion and timezone normalization), cached local M365 JSON feeds, and local quick reminders.
     - Automatically extracts **Microsoft Teams meeting URLs** (`https://teams.microsoft.com/l/meetup-join/...`) from event bodies/locations and exposes a prominent **"Tap to Join in Omateams"** button (`~/.local/share/omateams/bin/omateams open <url>`).
     - Integrates directly with **`omaoutlook`** (`/run/user/1000/omaoutlook/status.json` & `/run/user/1000/omaoutlook.sock`) to display live unread email count, account sign-in state, and one-tap buttons for **Open Mail**, **Open Outlook Calendar**, and **Compose New Message**.

---

## 2. Feature Specification

### A. Top Touch Status Bar (`ui/HeaderBar.qml`)
- **Live Clock & ISO Week Pill**: Large monospace clock, date, ISO week, and current weather (`ashuttl.linecast` integration).
- **Cross-Monitor Workspace Bar**:
  - **Ultrawide (`DP` Workspaces 1–8)**: Tap any workspace pill on the Surface screen to switch the active workspace on your primary Acer ultrawide monitor without moving the mouse cursor.
  - **Surface (`eDP-1` Workspaces 9–10)**: Dedicated `S9` / `S10` pills plus a **Window Mode Toggle (`WS 10` ⇄ `Overlay`)**.
- **Surface Hardware Status Strip**: Live battery and connection badges for **Surface Pen**, **Surface Dial** (with active mode indicator), and **Surface Battery** (`UPower` / `sysfs`).

### B. View 1 — Bento Home Dashboard (`ui/views/BentoHomeView.qml`)
A 3-column touch-optimized bento grid designed for `1500×1000` logical resolution:
1. **Column 1 — Microsoft 365 Live Calendar & Mail Hub**:
   - **M365 Status Strip**: Shows `omaoutlook` unread mail badge + quick buttons (`Inbox`, `Calendar`, `New Mail`).
   - **Next Up Hero Banner**: Highlights the current or next upcoming M365 meeting with a live countdown (`IN 18 MIN`), organizer/location, and a large **Join Teams Meeting** touch button.
   - **Chronological Agenda List**: Upcoming M365 meetings and Omarchy reminders for today and tomorrow with color-coded status bars (Busy, Tentative, Reminder).
   - **Interactive 7-Day Week Strip**: Tap any day in the current week to inspect its agenda, or tap `+ Reminder` to trigger `omarchy-reminder`.
2. **Column 2 — Touch Quick-Action Matrix & Sliders**:
   - **3×3 Tactile Tile Grid (`64px+` height)**:
     1. **Audio Output Switch** (`omarchy-audio-output-switch`)
     2. **Mic Mute Toggle** (`omarchy-audio-input-mute` — turns urgent red when muted)
     3. **Nightlight (`hyprsunset`)** (toggle warm color temperature)
     4. **Tailscale VPN** (`omarchy.tailscale` status & toggle)
     5. **Bluetooth Power** (`omarchy-bluetooth-power`)
     6. **Region Screenshot** (`omarchy-capture-region`)
     7. **Pull Window to Surface** (`hyprctl dispatch movetoworkspace 9` for active window)
     8. **Theme Switcher** (summons Omarchy theme switcher)
     9. **Lock Session** (`loginctl lock-session` / `omarchy-apply-lock`)
   - **Full-Width Touch Sliders**:
     - **Master Volume (`wpctl` / PipeWire)** with mute tap.
     - **Surface `eDP-1` Backlight (`brightnessctl` / `omarchy-brightness-display`)**.
3. **Column 3 — System Vitals, AI Agent Hub & MPRIS Media**:
   - **System Vitals**: Live CPU load, CPU temperature, RAM usage, and disk health.
   - **AI Agent Hub Card**: Reads live telemetry from `boeycorp.agent-hub` (active Claude Code, Antigravity, and Codex sessions + 5h quota remaining).
   - **MPRIS Media Transport**: Now-playing track title, artist, player badge, and oversized Previous / Play-Pause / Next touch buttons (`playerctl`).

### C. View 2 — Full Microsoft 365 Calendar & Focus Cockpit (`ui/views/CalendarFullView.qml`)
- **Interactive Month Grid**: Full 6-week calendar matrix with event density dots per day and ISO week numbers.
- **Day Inspector & Meeting Details**: Full meeting metadata, attendee count, location, Teams join action, and M365 ICS sync status / refresh button.
- **Quick Reminder & Focus Timer**: Touch numpad presets (`+15m`, `+30m`, `+1h`) for `omarchy-reminder` plus a built-in **25m / 50m Pomodoro Focus Timer**.

### D. View 3 — Customizable Macro Deck (`ui/views/MacroDeckView.qml`)
- **4×3 StreamDeck-Style Touch Matrix**: Driven by `~/.config/omarchy/surface-panel/deck.json` (falling back to `config/default-deck.json`).
- **Category Pages**:
  - *Window & Workspace Macros* (Focus WS 1–4, Pull Window to WS 9, Send Window to Ultrawide, Toggle Floating, Toggle Fullscreen).
  - *Capture & AI Workflows* (OCR Text Capture, QR Code Scanner, Screen Recording, Clipboard Manager, Emoji Picker, Launch Agent Hub).
  - *M365 & Communication* (Open Outlook Inbox, Compose Mail, Open Teams, Mute/Unmute Call).

### E. View 4 — Surface Studio Hardware & Pen Scratchpad (`ui/views/SurfaceStudioView.qml`)
- **`surfaced` Live Controls**: Connects to `/run/user/$UID/surfaced.sock` to display Surface Pen & Surface Dial status, cycle Dial modes, and switch `iptsd` touch modes (*Multitouch*, *Stylus-Only / Palm Reject*, *Disabled*).
- **Surface Pen Quick-Ink Canvas**: Pressure/touch-friendly freehand drawing & note canvas with color swatches (`accent`, `green`, `amber`, `urgent`, `foreground`), stroke width selector, Clear, and **Save to PNG** (`~/Pictures/SurfaceNotes/`).

---

## 3. Application Directory Structure

```text
/home/boeyadmin/.t3/projects/omarchy-surface-control-panel/
├── manifest.json                  # Omarchy shell plugin manifest (id: "boeycorp.surface-panel")
├── README.md                      # Quickstart, configuration, and IPC documentation
├── install.sh                     # Symlinks plugin + installs ~/.config/hypr/surface-panel.lua rule
├── uninstall.sh                   # Clean removal of plugin symlink and Hyprland rule
├── assets/
│   └── icon.svg                   # Plugin vector icon
├── config/
│   ├── default-deck.json          # Default 12-tile macro deck definitions
│   └── surface-panel.lua          # Hyprland window rule pinning the app to eDP-1 Workspace 10
├── docs/
│   └── PLAN.md                    # This architectural & feature specification
├── model/
│   ├── CalendarModel.js           # Pure JS date/month grid math, ICS/event formatting, countdowns
│   └── DeckModel.js               # Pure JS macro grid normalization, filtering, and state helpers
├── scripts/
│   └── m365_calendar.py           # M365 ICS / OWA / local cache aggregator outputting JSON
├── services/
│   ├── M365CalendarService.qml    # Polls m365_calendar.py + watches /run/user/$UID/omaoutlook/status.json
│   ├── SystemActionService.qml    # Wraps wpctl, brightnessctl, playerctl, hyprctl, and omarchy-* scripts
│   └── SurfaceDaemonClient.qml    # UNIX socket client for /run/user/$UID/surfaced.sock
├── ui/
│   ├── SurfaceControlPanel.qml    # Service root: manages WS 10 FloatingWindow + eDP-1 Overlay PanelWindow + IPC
│   ├── BarWidget.qml              # Bar button showing WS 10 / M365 next-event indicator & quick toggle
│   ├── ShellContent.qml           # Shared responsive touch UI mounted inside active window mode
│   ├── HeaderBar.qml              # Top touch bar (Clock, Weather, WS 1-10 switcher, Pen/Dial/Bat, Mode toggle)
│   ├── BottomDock.qml             # Bottom thumb navigation bar (Bento, M365 Calendar, Macro Deck, Surface Studio)
│   ├── components/
│   │   ├── TouchTile.qml          # 64px+ tactile button with active state, icon, badge, and press animation
│   │   ├── TouchSlider.qml        # Full-width horizontal touch drag slider (Volume / Brightness)
│   │   └── AgendaItemCard.qml     # M365 calendar event row with Teams join button & status bar
│   └── views/
│       ├── BentoHomeView.qml      # 3-column all-in-one dashboard view
│       ├── CalendarFullView.qml   # Full M365 month grid + day timeline + Pomodoro timer
│       ├── MacroDeckView.qml      # 4×3 customizable StreamDeck shortcut matrix
│       └── SurfaceStudioView.qml  # Surface Pen/Dial/iptsd controls + freehand Pen Ink Canvas
└── tests/
    ├── test_m365_calendar.py      # Unit tests for M365 ICS parsing, RRULE expansion, Teams link extraction
    └── test_models.js             # Verification tests for CalendarModel.js and DeckModel.js
```
