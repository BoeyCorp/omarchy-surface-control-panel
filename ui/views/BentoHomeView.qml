import QtQuick 6.11
import QtQuick.Layouts
import QtQuick.Effects
import qs.Commons
import "../components"

Item {
  id: root

  property var calendarService: null
  property var systemService: null
  property var surfaceService: null
  property var agentService: null
  signal requestViewChange(string viewId)


  // Agenda shows only events that have not ended yet (in-progress meetings stay
  // until their end time), soonest first, across all upcoming days.
  readonly property var displayedAgendaEvents: {
    if (!calendarService || !Array.isArray(calendarService.events)) return []
    var now = Number(calendarService.nowMs) || Date.now()
    var list = []
    for (var i = 0; i < calendarService.events.length; i++) {
      var ev = calendarService.events[i]
      if (ev && Number(ev.endMs) > now) list.push(ev)
    }
    list.sort(function(x, y) { return (Number(x.startMs) - Number(y.startMs)) || (Number(x.endMs) - Number(y.endMs)) })
    return list
  }

  // The three dashboard panels share the row width equally, whatever their content.
  readonly property real columnWidth: Math.max(0, (columnsRow.width - columnsRow.spacing * 2) / 3)

  function formatNum(n) {
    if (root.agentService && typeof root.agentService.formatNumber === "function") {
      return root.agentService.formatNumber(n)
    }
    if (n === undefined || n === null) return "0"
    var num = Number(n)
    if (isNaN(num)) return "0"
    if (num >= 1e9) return (num / 1e9).toFixed(2) + "B"
    if (num >= 1e6) return (num / 1e6).toFixed(1) + "M"
    if (num >= 1e3) return (num / 1e3).toFixed(1) + "K"
    return String(Math.round(num))
  }

  function formatTimeSec(sec) {
    var total = Math.max(0, Math.floor(Number(sec) || 0))
    var m = Math.floor(total / 60)
    var s = total % 60
    return (m < 10 ? "0" + m : String(m)) + ":" + (s < 10 ? "0" + s : String(s))
  }

  RowLayout {
    id: columnsRow
    anchors.fill: parent
    spacing: Style.space(14)

    // =========================================================================
    // COLUMN 1: Microsoft 365 Agenda
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.preferredWidth: root.columnWidth
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        Text {
          Layout.fillWidth: true
          text: "MICROSOFT 365 AGENDA"
          color: Color.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // Upcoming Agenda List
        ListView {
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: Style.space(6)
          model: root.displayedAgendaEvents

          delegate: Item {
            width: ListView.view.width
            implicitHeight: agendaCard.implicitHeight

            AgendaItemCard {
              id: agendaCard
              anchors.fill: parent
              eventData: modelData
              onOpenClicked: function(ev) {
                if (root.calendarService) root.calendarService.showEventDetails(ev)
              }
              onJoinClicked: function(url) {
                if (root.calendarService) root.calendarService.joinTeamsMeeting(url)
              }
              onDeleteClicked: function(eventId) {
                if (!root.calendarService) return
                if (typeof root.calendarService.deleteEvent === "function") {
                  root.calendarService.deleteEvent(eventId)
                } else if (typeof root.calendarService.deleteLocalEvent === "function") {
                  root.calendarService.deleteLocalEvent(eventId)
                } else if (typeof root.calendarService.removeLocalEvent === "function") {
                  root.calendarService.removeLocalEvent(eventId)
                }
              }
            }
          }

          Text {
            anchors.centerIn: parent
            visible: parent.count === 0
            text: "No upcoming events.\nTap 'Calendar' tab below to add or configure M365 ICS."
            horizontalAlignment: Text.AlignHCenter
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }
      }
    }

    // =========================================================================
    // COLUMN 2: Touch Quick-Action Matrix, Sliders & Now Playing
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.preferredWidth: root.columnWidth
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        RowLayout {
          Layout.fillWidth: true
          Text {
            text: "QUICK ACTIONS & SYSTEM CONTROLS"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }
          Item { Layout.fillWidth: true }
          Text {
            text: "Touch-First Matrix"
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        // One row per function group, each with its own colour:
        // audio, screen, connectivity, capture & tools, power & session.
        GridLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          columns: 3
          rows: 5
          rowSpacing: Style.space(8)
          columnSpacing: Style.space(8)


          // Audio (purple)
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "SPKR"
            stateText: (root.systemService && root.systemService.audioMuted) ? "MUTED" : "LIVE"
            label: "Audio Mute"
            accentRole: "purple"
            active: root.systemService ? root.systemService.audioMuted : false
            onTapped: if (root.systemService) root.systemService.toggleAudioMute()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "MIC"
            stateText: (root.systemService && root.systemService.micMuted) ? "MUTED" : "LIVE"
            label: "Mic Mute"
            accentRole: "purple"
            active: root.systemService ? root.systemService.micMuted : false
            onTapped: if (root.systemService) root.systemService.toggleMicMute()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "AUDIO"
            stateText: "Switch"
            label: "Change Output"
            accentRole: "purple"
            onTapped: if (root.systemService) root.systemService.switchAudioOutput()
          }

          // Screen & display (amber)
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "WARM"
            stateText: (root.systemService && root.systemService.nightlightActive) ? "4500K" : "Off"
            label: "Nightlight"
            accentRole: "amber"
            active: root.systemService ? root.systemService.nightlightActive : false
            onTapped: if (root.systemService) root.systemService.toggleNightlight()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "IDLE"
            stateText: (root.systemService && root.systemService.caffeineActive) ? "Awake" : "Normal"
            label: "Caffeine"
            accentRole: "amber"
            active: root.systemService ? root.systemService.caffeineActive : false
            onTapped: if (root.systemService) root.systemService.toggleCaffeine()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "THEME"
            stateText: "Picker"
            label: "Theme"
            accentRole: "amber"
            onTapped: if (root.systemService) root.systemService.openThemePicker()
          }

          // Connectivity (green)
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "WIFI"
            stateText: "Panel"
            label: "Wi-Fi"
            accentRole: "green"
            onTapped: if (root.systemService) root.systemService.openWifiPanel()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "VPN"
            stateText: (root.systemService && root.systemService.tailscaleConnected) ? "ON" : "Panel"
            label: "Tailscale"
            accentRole: "green"
            active: root.systemService ? root.systemService.tailscaleConnected : false
            onTapped: if (root.systemService) root.systemService.toggleTailscale()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "BT"
            stateText: (root.systemService && root.systemService.bluetoothPowered) ? "ON" : "Off"
            label: "Bluetooth"
            accentRole: "green"
            active: root.systemService ? root.systemService.bluetoothPowered : false
            onTapped: if (root.systemService) root.systemService.toggleBluetooth()
          }

          // Capture & tools (teal)
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "SNAP"
            stateText: "Capture"
            label: "Screenshot"
            accentRole: "teal"
            onTapped: if (root.systemService) root.systemService.runCommand(["/usr/share/omarchy/bin/omarchy-capture-region"])
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "REC"
            stateText: (root.systemService && root.systemService.screenRecording) ? "REC" : "Region"
            label: "Screen Record"
            accentRole: "teal"
            active: root.systemService ? root.systemService.screenRecording : false
            onTapped: if (root.systemService) root.systemService.toggleScreenRecording()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "CLIP"
            stateText: "History"
            label: "Clipboard"
            accentRole: "teal"
            onTapped: if (root.systemService) root.systemService.openClipboardHistory()
          }

          // Power & session (red)
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "PWR"
            stateText: "Profile"
            label: "Power Mode"
            accentRole: "urgent"
            onTapped: if (root.systemService) root.systemService.openPowerProfiles()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "MENU"
            stateText: "Omarchy"
            label: "System Menu"
            accentRole: "urgent"
            onTapped: if (root.systemService) root.systemService.openOmarchyMenu()
          }
          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "LOCK"
            stateText: "Session"
            label: "Lock Screen"
            accentRole: "urgent"
            onTapped: if (root.systemService) root.systemService.lockSession()
          }
        }

        TouchSlider {
          Layout.fillWidth: true
          Layout.preferredHeight: Math.round(Style.space(44) * 0.8)
          label: (root.systemService && root.systemService.audioMuted) ? "Audio Output (MUTED)" : "Master Volume (PipeWire)"
          value: root.systemService ? root.systemService.volumePercent : 65
          valueText: (root.systemService ? root.systemService.volumePercent : 65) + "%"
          accentRole: "accent"
          onValueMoved: function(v) {
            if (root.systemService) root.systemService.setVolume(v)
          }
        }

        TouchSlider {
          Layout.fillWidth: true
          Layout.preferredHeight: Math.round(Style.space(44) * 0.8)
          label: "Surface eDP-1 Backlight"
          value: root.systemService ? root.systemService.brightnessPercent : 80
          minimumValue: 5
          maximumValue: 100
          valueText: (root.systemService ? root.systemService.brightnessPercent : 80) + "%"
          accentRole: "amber"
          onValueMoved: function(v) {
            if (root.systemService) root.systemService.setBrightness(v)
          }
        }

        // Compact Now Playing (cliamp / MPRIS) Deck
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: nowPlayingCol.implicitHeight + Style.space(16)
          radius: Style.space(8)
          color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.06)
          border.width: 1
          border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)

          ColumnLayout {
            id: nowPlayingCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Style.space(10)
            spacing: Style.space(4)

            // Header Row: NOW PLAYING + player badge
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)

              Text {
                text: "NOW PLAYING"
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              Item { Layout.fillWidth: true }

              // Player badge
              Rectangle {
                implicitHeight: Style.space(20)
                implicitWidth: playerBadgeText.implicitWidth + Style.space(10)
                radius: Style.space(4)
                color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.14)
                border.width: 1
                border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.3)

                Text {
                  id: playerBadgeText
                  anchors.centerIn: parent
                  text: {
                    var player = (root.systemService && root.systemService.mediaPlayer && root.systemService.mediaPlayer.length > 0)
                      ? root.systemService.mediaPlayer : "cliamp"
                    var status = (root.systemService && root.systemService.mediaStatus && root.systemService.mediaStatus.length > 0)
                      ? root.systemService.mediaStatus : "Idle"
                    return player + " • " + status
                  }
                  color: Color.accent
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            // Track Title
            Text {
              Layout.fillWidth: true
              text: root.systemService ? (root.systemService.mediaTitle || "No active media") : "No active media"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
              elide: Text.ElideRight
            }

            // Artist
            Text {
              visible: Boolean(root.systemService && root.systemService.mediaArtist && root.systemService.mediaArtist.length > 0)
              Layout.fillWidth: true
              text: root.systemService ? (root.systemService.mediaArtist || "") : ""
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              elide: Text.ElideRight
            }

            // Live track progress bar and MM:SS / MM:SS
            ColumnLayout {
              visible: Boolean(root.systemService && root.systemService.mediaDurationSec > 0)
              Layout.fillWidth: true
              spacing: 2

              Rectangle {
                Layout.fillWidth: true
                height: Style.space(4)
                radius: Style.space(2)
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.15)
                clip: true

                Rectangle {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: {
                    var dur = (root.systemService && root.systemService.mediaDurationSec) || 0
                    var p = (root.systemService && root.systemService.mediaProgress !== undefined)
                      ? Number(root.systemService.mediaProgress) : 0
                    if (p > 1.0) p = p / 100.0
                    return Math.max(0, Math.min(parent.width, parent.width * Math.max(0.0, Math.min(1.0, p))))
                  }
                  radius: Style.space(2)
                  color: Color.accent
                }
              }

              RowLayout {
                Layout.fillWidth: true
                Text {
                  text: {
                    var dur = (root.systemService && root.systemService.mediaDurationSec) || 0
                    var p = (root.systemService && root.systemService.mediaProgress !== undefined) ? Number(root.systemService.mediaProgress) : 0
                    if (p > 1.0) p = p / 100.0
                    var posSec = dur * Math.max(0.0, Math.min(1.0, p))
                    return root.formatTimeSec(posSec)
                  }
                  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
                Item { Layout.fillWidth: true }
                Text {
                  text: root.formatTimeSec((root.systemService && root.systemService.mediaDurationSec) || 0)
                  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }
            }

            // Transport buttons
            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(6)

              Repeater {
                model: [
                  { label: "|◁ Prev", act: "prev" },
                  { label: (root.systemService && root.systemService.mediaStatus === "Playing") ? "|| Pause" : "▶ Play", act: "toggle" },
                  { label: "Next ▷|", act: "next" }
                ]
                delegate: Rectangle {
                  Layout.fillWidth: true
                  // Same height as the volume and backlight sliders above.
                  Layout.preferredHeight: Math.round(Style.space(44) * 0.8)
                  radius: Style.space(6)
                  color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.85)
                  border.width: 1
                  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)

                  Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    color: Color.foreground
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }

                  MouseArea {
                    anchors.fill: parent
                    onClicked: {
                      if (!root.systemService) return
                      if (modelData.act === "prev") root.systemService.mediaPrev()
                      else if (modelData.act === "toggle") root.systemService.mediaPlayPause()
                      else if (modelData.act === "next") root.systemService.mediaNext()
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    // =========================================================================
    // COLUMN 3: Agent Hub Overview
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.preferredWidth: root.columnWidth
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(12)
        spacing: Style.space(8)

        // 1. Header Row
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Text {
            text: "AGENT HUB OVERVIEW"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Item { Layout.fillWidth: true }

          // Active session badge
          Rectangle {
            visible: (root.agentService ? root.agentService.activeAgentCount : 0) > 0
            height: Style.space(22)
            width: activeBadgeRow.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: Qt.rgba(0.06, 0.72, 0.51, 0.16)
            border.width: 1
            border.color: "#10B981"

            Row {
              id: activeBadgeRow
              anchors.centerIn: parent
              spacing: Style.space(4)

              Rectangle {
                width: 6
                height: 6
                radius: 3
                color: "#10B981"
                anchors.verticalCenter: parent.verticalCenter
              }

              Text {
                text: (root.agentService ? root.agentService.activeAgentCount : 0) + " Active"
                color: "#10B981"
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }

          // Open Hub Button
          Rectangle {
            height: Style.space(22)
            width: openHubText.implicitWidth + Style.space(12)
            radius: Style.space(4)
            color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.14)
            border.width: 1
            border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.35)

            Text {
              id: openHubText
              anchors.centerIn: parent
              text: "Open Hub ▸"
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              anchors.fill: parent
              onClicked: if (root.agentService) root.agentService.openAgentHub()
            }
          }
        }

        // 2. Scrollable / Flickable Overview Stack
        Flickable {
          Layout.fillWidth: true
          Layout.fillHeight: true
          contentWidth: width
          contentHeight: overviewStack.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          ColumnLayout {
            id: overviewStack
            width: parent.width
            spacing: Style.space(8)

            Repeater {
              model: [
                {
                  id: "claude",
                  title: "Claude Code",
                  titleColor: "#D97757",
                  icon: "../../assets/claude.svg",
                  defaultModel: "Claude",
                  overview: root.agentService ? root.agentService.claudeOverview : null
                },
                {
                  id: "antigravity",
                  title: "Google Antigravity",
                  titleColor: "#38BDF8",
                  icon: "../../assets/antigravity.svg",
                  defaultModel: "Gemini",
                  overview: root.agentService ? root.agentService.antigravityOverview : null
                },
                {
                  id: "codex",
                  title: "OpenAI Codex",
                  titleColor: "#10A37F",
                  icon: "../../assets/codex.svg",
                  defaultModel: "Codex",
                  overview: root.agentService ? root.agentService.codexOverview : null
                }
              ]

              delegate: Rectangle {
                id: providerCard
                required property var modelData
                readonly property var overview: modelData.overview || ({ model: modelData.defaultModel, activeCount: 0, state: "ok", message: "", quotaGroups: [] })
                readonly property var quotaGroups: overview.quotaGroups || []
                readonly property color titleColor: modelData.titleColor

                Layout.fillWidth: true
                implicitHeight: cardCol.implicitHeight + 20
                radius: Style.cornerRadius
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
                border.width: 1
                border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)

                ColumnLayout {
                  id: cardCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: 10
                  spacing: 6

                  // Header Row
                  RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumHeight: 18
                    spacing: 6

                    Item {
                      width: 14
                      height: 14
                      Layout.preferredWidth: 14
                      Layout.preferredHeight: 14
                      Layout.alignment: Qt.AlignVCenter

                      Image {
                        id: sectionIconImage
                        anchors.fill: parent
                        source: Qt.resolvedUrl(providerCard.modelData.icon)
                        sourceSize.width: 28
                        sourceSize.height: 28
                        fillMode: Image.PreserveAspectFit
                        visible: false
                        layer.enabled: true
                      }

                      MultiEffect {
                        anchors.fill: sectionIconImage
                        source: sectionIconImage
                        colorization: 1.0
                        colorizationColor: providerCard.titleColor
                      }
                    }

                    Text {
                      text: providerCard.modelData.title
                      color: providerCard.titleColor
                      font.family: Style.font.family
                      font.pixelSize: 11
                      font.bold: true
                      elide: Text.ElideRight
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                    }

                    Rectangle {
                      visible: Boolean(providerCard.overview.model && providerCard.overview.model.length > 0)
                      radius: 3
                      implicitHeight: 18
                      implicitWidth: badgeLabel.implicitWidth + 10
                      color: Qt.rgba(providerCard.titleColor.r, providerCard.titleColor.g, providerCard.titleColor.b, 0.15)
                      border.color: Qt.rgba(providerCard.titleColor.r, providerCard.titleColor.g, providerCard.titleColor.b, 0.35)
                      border.width: 1
                      Layout.alignment: Qt.AlignVCenter | Qt.AlignRight

                      Text {
                        id: badgeLabel
                        anchors.centerIn: parent
                        text: providerCard.overview.model || ""
                        color: providerCard.titleColor
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }
                    }
                  }

                  // Subtitle Text directly under the Header Row
                  Text {
                    Layout.fillWidth: true
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                    elide: Text.ElideRight
                    text: {
                      var act = providerCard.overview.activeCount || 0
                      if (providerCard.modelData.id === "claude") {
                        return act > 0 ? ("Active (" + act + " session" + (act > 1 ? "s" : "") + " running) • Anthropic Claude Code") : "Anthropic Claude Code CLI"
                      } else if (providerCard.modelData.id === "antigravity") {
                        return act > 0 ? ("Active (" + act + " session" + (act > 1 ? "s" : "") + " running) • Google Antigravity") : "Google Antigravity Agentic Assistant"
                      } else {
                        return act > 0 ? ("Active (" + act + " session" + (act > 1 ? "s" : "") + " running) • OpenAI Codex") : "OpenAI Codex CLI"
                      }
                    }
                  }

                  // Quota Status Notice if state is not ok
                  Rectangle {
                    visible: Boolean(providerCard.overview.state && providerCard.overview.state !== "ok" && providerCard.overview.message && providerCard.overview.message.length > 0)
                    Layout.fillWidth: true
                    implicitHeight: 24
                    radius: 4
                    color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.15)
                    border.width: 1
                    border.color: Color.urgent

                    Text {
                      anchors.centerIn: parent
                      text: providerCard.overview.message || ""
                      color: Color.urgent
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                    }
                  }

                  // Quota Groups Body
                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    Text {
                      visible: providerCard.quotaGroups.length > 0
                      text: "Quota Limits & Reset Forecasting"
                      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    Text {
                      visible: providerCard.quotaGroups.length === 0 && (!providerCard.overview.state || providerCard.overview.state === "ok")
                      text: "No active quota limits configured"
                      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                    }

                    Repeater {
                      model: providerCard.quotaGroups
                      delegate: ColumnLayout {
                        id: groupCol
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 3

                        Text {
                          visible: Boolean(groupCol.modelData.name && groupCol.modelData.name.length > 0)
                          text: groupCol.modelData.name || ""
                          color: groupCol.modelData.color || providerCard.titleColor
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          font.bold: true
                        }

                        Repeater {
                          model: groupCol.modelData.buckets || []
                          delegate: ColumnLayout {
                            id: bucketCol
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 2

                            // Bucket Row 1
                            RowLayout {
                              Layout.fillWidth: true
                              spacing: 4

                              Text {
                                text: bucketCol.modelData.label || bucketCol.modelData.name || "Limit"
                                color: Color.foreground
                                font.family: Style.font.family
                                font.pixelSize: 10
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                elide: Text.ElideRight
                              }

                              Text {
                                visible: Boolean(bucketCol.modelData.burnRateText && bucketCol.modelData.burnRateText.length > 0)
                                text: "🔥 " + bucketCol.modelData.burnRateText
                                color: bucketCol.modelData.paceSeverity === "critical" ? Color.urgent : (bucketCol.modelData.paceSeverity === "warning" ? Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.75) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72))
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                                font.bold: true
                                Layout.alignment: Qt.AlignVCenter
                              }

                              Text {
                                text: bucketCol.modelData.remainingPercent + "% left"
                                color: bucketCol.modelData.remainingPercent <= 25 ? Color.urgent : Color.foreground
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                                font.bold: true
                                Layout.alignment: Qt.AlignVCenter
                              }
                            }

                            // Bucket Row 2
                            Item {
                              Layout.fillWidth: true
                              Layout.preferredHeight: 9

                              Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: 5
                                radius: 2
                                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.24)
                                clip: true

                                Rectangle {
                                  anchors.left: parent.left
                                  anchors.top: parent.top
                                  anchors.bottom: parent.bottom
                                  width: parent.width * Math.max(0.0, Math.min(1.0, (bucketCol.modelData.remainingPercent || 0) / 100.0))
                                  radius: 2
                                  color: bucketCol.modelData.remainingPercent <= 25 ? Color.urgent : (bucketCol.modelData.color || providerCard.titleColor)
                                }
                              }

                              Rectangle {
                                visible: bucketCol.modelData.paceMarker !== undefined && bucketCol.modelData.paceMarker !== null
                                width: 2
                                height: 9
                                radius: 1
                                anchors.verticalCenter: parent.verticalCenter
                                x: Math.max(0, Math.min(parent.width - width, parent.width * (1.0 - Number(bucketCol.modelData.paceMarker || 0)) - width / 2))
                                color: bucketCol.modelData.paceAhead ? Color.urgent : Color.foreground
                                opacity: 0.9
                              }
                            }

                            // Bucket Row 3
                            RowLayout {
                              Layout.fillWidth: true
                              spacing: 4

                              Text {
                                text: bucketCol.modelData.paceText || bucketCol.modelData.forecastText || ""
                                color: bucketCol.modelData.paceText ? (bucketCol.modelData.paceSeverity === "critical" ? Color.urgent : (bucketCol.modelData.paceSeverity === "warning" ? Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.75) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72))) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                              }

                              Text {
                                visible: Boolean(bucketCol.modelData.resetText && bucketCol.modelData.resetText.length > 0)
                                text: bucketCol.modelData.resetText || ""
                                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                              }
                            }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
