import QtQuick 6.11
import QtQuick.Layouts
import QtQuick.Effects
import qs.Commons
import "../theme"
import "../components"

Item {
  id: root

  // The media status from SystemActionService (Playing, Paused, Stopped) in
  // the panel language. An empty status means no player: Idle.
  function mediaStatusText(status) {
    if (status === "Playing") return strings.t("home.media.playing")
    if (status === "Paused") return strings.t("home.media.paused")
    if (status === "Stopped") return strings.t("home.media.stopped")
    return status ? status : strings.t("home.media.idle")
  }

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var calendarService: null
  property var systemService: null
  property var surfaceService: null
  property var agentService: null

  readonly property bool narrow: root.width < Style.space(1080)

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

  // The three dashboard panels share the row width equally when wide.
  readonly property real columnWidth: Math.max(0, (columnsGrid.width - columnsGrid.columnSpacing * 2) / 3)

  function formatTimeSec(sec) {
    var total = Math.max(0, Math.floor(Number(sec) || 0))
    var m = Math.floor(total / 60)
    var s = total % 60
    return (m < 10 ? "0" + m : String(m)) + ":" + (s < 10 ? "0" + s : String(s))
  }

  Flickable {
    id: mainFlick
    anchors.fill: parent
    interactive: root.narrow
    contentWidth: width
    contentHeight: root.narrow ? columnsGrid.implicitHeight : height
    flickableDirection: Flickable.VerticalFlick
    boundsBehavior: Flickable.StopAtBounds
    clip: true

    GridLayout {
      id: columnsGrid
      width: mainFlick.width
      height: root.narrow ? implicitHeight : mainFlick.height
      columns: root.narrow ? 1 : 3
      columnSpacing: Style.space(14)
      rowSpacing: Style.space(14)

      // =========================================================================
      // COLUMN 1: Microsoft 365 Agenda
      // =========================================================================
      Rectangle {
        Layout.fillWidth: root.narrow
        Layout.preferredWidth: root.narrow ? columnsGrid.width : root.columnWidth
        Layout.fillHeight: !root.narrow
        Layout.preferredHeight: root.narrow
          ? Math.max(Style.space(220), Math.min(Style.space(420), agendaList.contentHeight + Style.space(64)))
          : -1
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
            text: strings.t("home.microsoft365Agenda")
            textFormat: Text.PlainText
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          // Upcoming Agenda List
          ListView {
            id: agendaList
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
                  if (root.calendarService) root.calendarService.deleteLocalEvent(eventId)
                }
              }
            }

            Text {
              anchors.centerIn: parent
              visible: parent.count === 0
              text: strings.t("home.noUpcomingEvents")
              textFormat: Text.PlainText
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
        Layout.fillWidth: root.narrow
        Layout.preferredWidth: root.narrow ? columnsGrid.width : root.columnWidth
        Layout.fillHeight: !root.narrow
        Layout.preferredHeight: root.narrow ? (quickActionsCol.implicitHeight + Style.space(28)) : -1
        radius: Math.max(Style.space(10), Style.cornerRadius)
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
        border.width: 1
        border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

        ColumnLayout {
          id: quickActionsCol
          anchors.fill: parent
          anchors.margins: Style.space(14)
          spacing: Style.space(10)

          RowLayout {
            Layout.fillWidth: true
            Text {
              text: strings.t("home.quickActionsSystemControls")
              textFormat: Text.PlainText
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            Item { Layout.fillWidth: true }
            Text {
              text: strings.t("home.touchFirstMatrix")
              textFormat: Text.PlainText
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          // One row per function group, each with its own colour:
          // audio, screen, connectivity, capture & tools, power & session.
          GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: !root.narrow
            Layout.preferredHeight: root.narrow ? Style.space(390) : -1
            columns: 3
            rows: 5
            rowSpacing: Style.space(8)
            columnSpacing: Style.space(8)

            // Audio (purple)
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "SPKR"
              stateText: (root.systemService && root.systemService.audioMuted) ? strings.t("home.state.muted") : strings.t("home.state.live")
              label: strings.t("home.audioMute")
              accentRole: "purple"
              active: root.systemService ? root.systemService.audioMuted : false
              onTapped: if (root.systemService) root.systemService.toggleAudioMute()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "MIC"
              stateText: (root.systemService && root.systemService.micMuted) ? strings.t("home.state.muted") : strings.t("home.state.live")
              label: strings.t("home.micMute")
              accentRole: "purple"
              active: root.systemService ? root.systemService.micMuted : false
              onTapped: if (root.systemService) root.systemService.toggleMicMute()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "AUDIO"
              stateText: strings.t("home.state.switch")
              label: strings.t("home.changeOutput")
              accentRole: "purple"
              onTapped: if (root.systemService) root.systemService.switchAudioOutput()
            }

            // Screen & display (amber)
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "WARM"
              stateText: (root.systemService && root.systemService.nightlightActive) ? strings.t("home.state.on") : strings.t("home.state.off")
              label: strings.t("home.nightlight")
              accentRole: "amber"
              active: root.systemService ? root.systemService.nightlightActive : false
              onTapped: if (root.systemService) root.systemService.toggleNightlight()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "IDLE"
              stateText: (root.systemService && root.systemService.caffeineActive) ? strings.t("home.state.awake") : strings.t("home.state.normal")
              label: strings.t("home.caffeine")
              accentRole: "amber"
              active: root.systemService ? root.systemService.caffeineActive : false
              onTapped: if (root.systemService) root.systemService.toggleCaffeine()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "THEME"
              stateText: strings.t("home.state.picker")
              label: strings.t("home.theme")
              accentRole: "amber"
              onTapped: if (root.systemService) root.systemService.openThemePicker()
            }

            // Connectivity (green)
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "WIFI"
              stateText: strings.t("home.state.panel")
              label: strings.t("home.wiFi")
              accentRole: "green"
              onTapped: if (root.systemService) root.systemService.openWifiPanel()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "VPN"
              stateText: (root.systemService && root.systemService.tailscaleConnected) ? strings.t("home.state.on") : strings.t("home.state.panel")
              label: "Tailscale"
              accentRole: "green"
              active: root.systemService ? root.systemService.tailscaleConnected : false
              onTapped: if (root.systemService) root.systemService.toggleTailscale()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "BT"
              stateText: (root.systemService && root.systemService.bluetoothPowered) ? strings.t("home.state.on") : strings.t("home.state.off")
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
              stateText: strings.t("home.state.capture")
              label: strings.t("surface.action.screenshot")
              accentRole: "teal"
              onTapped: if (root.systemService) root.systemService.runCommand(["/usr/share/omarchy/bin/omarchy-capture-region"])
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "REC"
              stateText: (root.systemService && root.systemService.screenRecording) ? strings.t("home.state.rec") : strings.t("home.state.region")
              label: strings.t("home.screenRecord")
              accentRole: "teal"
              active: root.systemService ? root.systemService.screenRecording : false
              onTapped: if (root.systemService) root.systemService.toggleScreenRecording()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "CLIP"
              stateText: strings.t("home.state.history")
              label: strings.t("home.clipboard")
              accentRole: "teal"
              onTapped: if (root.systemService) root.systemService.openClipboardHistory()
            }

            // Power & session (red)
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "PWR"
              stateText: strings.t("home.state.profile")
              label: strings.t("home.powerMode")
              accentRole: "urgent"
              onTapped: if (root.systemService) root.systemService.openPowerProfiles()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "MENU"
              stateText: "Omarchy"
              label: strings.t("home.systemMenu")
              accentRole: "urgent"
              onTapped: if (root.systemService) root.systemService.openOmarchyMenu()
            }
            TouchTile {
              Layout.fillWidth: true
              Layout.fillHeight: true
              badge: "LOCK"
              stateText: strings.t("home.state.session")
              label: strings.t("home.lockScreen")
              accentRole: "urgent"
              onTapped: if (root.systemService) root.systemService.lockSession()
            }
          }

          TouchSlider {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.round(Style.space(44) * 0.8)
            label: (root.systemService && root.systemService.audioMuted) ? strings.t("home.audioOutputMuted") : strings.t("home.masterVolumePipewire")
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
            label: strings.t("home.surfaceEdp1Backlight")
            value: root.systemService ? root.systemService.brightnessPercent : 80
            lowestValue: 5
            valueText: (root.systemService ? root.systemService.brightnessPercent : 80) + "%"
            accentRole: "amber"
            onValueMoved: function(v) {
              if (root.systemService) root.systemService.setBrightness(v)
            }
          }

          // Compact Now Playing (cliamp / MPRIS) Deck
          Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: nowPlayingCol.implicitHeight + Style.space(20)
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
                  text: strings.t("home.nowPlaying")
                  textFormat: Text.PlainText
                  color: Color.accent
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                Item { Layout.fillWidth: true }

                // Player badge
                Rectangle {
                  Layout.preferredHeight: Style.space(20)
                  Layout.preferredWidth: playerBadgeText.implicitWidth + Style.space(10)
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
                        ? root.systemService.mediaStatus : ""
                      return strings.t("home.playerStatus").arg(player).arg(root.mediaStatusText(status))
                    }
                    textFormat: Text.PlainText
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
                text: root.systemService ? (root.systemService.mediaTitle || strings.t("home.noActiveMedia")) : strings.t("home.noActiveMedia")
                textFormat: Text.PlainText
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
                // The service shows "Idle" as the artist when no player runs.
                text: !root.systemService ? ""
                  : root.systemService.mediaArtist === "Idle" ? root.mediaStatusText("")
                  : (root.systemService.mediaArtist || "")
                textFormat: Text.PlainText
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
              }

              // Live track progress bar and MM:SS / MM:SS
              ColumnLayout {
                visible: Boolean(root.systemService && root.systemService.mediaDurationSec > 0)
                Layout.fillWidth: true
                spacing: Style.space(2)

                Rectangle {
                  Layout.fillWidth: true
                  Layout.preferredHeight: Style.space(4)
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
                    textFormat: Text.PlainText
                    color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }
                  Item { Layout.fillWidth: true }
                  Text {
                    text: root.formatTimeSec((root.systemService && root.systemService.mediaDurationSec) || 0)
                    textFormat: Text.PlainText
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
                    { label: strings.t("home.prev"), act: "prev" },
                    { label: (root.systemService && root.systemService.mediaStatus === "Playing") ? strings.t("home.pause") : strings.t("home.play"), act: "toggle" },
                    { label: strings.t("home.next"), act: "next" }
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
                      textFormat: Text.PlainText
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
        Layout.fillWidth: root.narrow
        Layout.preferredWidth: root.narrow ? columnsGrid.width : root.columnWidth
        Layout.fillHeight: !root.narrow
        Layout.preferredHeight: root.narrow ? (agentHubCol.implicitHeight + Style.space(24)) : -1
        radius: Math.max(Style.space(10), Style.cornerRadius)
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
        border.width: 1
        border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

        ColumnLayout {
          id: agentHubCol
          anchors.fill: parent
          anchors.margins: Style.space(12)
          spacing: Style.space(8)

          // 1. Header Row
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(6)

            Text {
              text: strings.t("home.agentHubOverview")
              textFormat: Text.PlainText
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Item { Layout.fillWidth: true }

            // Active session badge
            Rectangle {
              visible: (root.agentService ? root.agentService.activeAgentCount : 0) > 0
              Layout.preferredHeight: Style.space(26)
              Layout.preferredWidth: activeBadgeRow.implicitWidth + Style.space(12)
              radius: Style.space(4)
              color: Qt.rgba(ThemeColors.green.r, ThemeColors.green.g, ThemeColors.green.b, 0.16)
              border.width: 1
              border.color: ThemeColors.green

              Row {
                id: activeBadgeRow
                anchors.centerIn: parent
                spacing: Style.space(4)

                Rectangle {
                  width: Style.space(6)
                  height: Style.space(6)
                  radius: Style.space(3)
                  color: ThemeColors.green
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  text: (root.agentService ? root.agentService.activeAgentCount : 0) + " Active"
                  textFormat: Text.PlainText
                  color: ThemeColors.green
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            // Open Hub Button
            Rectangle {
              Layout.preferredHeight: Style.space(36)
              Layout.preferredWidth: openHubText.implicitWidth + Style.space(18)
              radius: Style.space(6)
              color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, openHubArea.pressed ? 0.28 : 0.14)
              border.width: 1
              border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.35)

              Text {
                id: openHubText
                anchors.centerIn: parent
                text: strings.t("home.openHub")
                textFormat: Text.PlainText
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }

              MouseArea {
                id: openHubArea
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.agentService) root.agentService.openAgentHub()
              }
            }
          }

          // 2. Scrollable / Flickable Overview Stack
          Flickable {
            id: overviewFlick
            Layout.fillWidth: true
            Layout.fillHeight: !root.narrow
            Layout.preferredHeight: root.narrow ? overviewStack.implicitHeight : -1
            interactive: !root.narrow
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
                  implicitHeight: cardCol.implicitHeight + Style.space(20)
                  radius: Style.cornerRadius
                  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
                  border.width: 1
                  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)

                  ColumnLayout {
                    id: cardCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: Style.space(10)
                    spacing: Style.space(6)

                    // Header Row
                    RowLayout {
                      Layout.fillWidth: true
                      Layout.minimumHeight: Style.space(18)
                      spacing: Style.space(6)

                      Item {
                        Layout.preferredWidth: Style.space(14)
                        Layout.preferredHeight: Style.space(14)
                        Layout.alignment: Qt.AlignVCenter

                        Image {
                          id: sectionIconImage
                          anchors.fill: parent
                          source: Qt.resolvedUrl(providerCard.modelData.icon)
                          sourceSize.width: Math.round(Style.space(28))
                          sourceSize.height: Math.round(Style.space(28))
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
                        textFormat: Text.PlainText
                        color: providerCard.titleColor
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                        elide: Text.ElideRight
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                      }

                      Rectangle {
                        visible: Boolean(providerCard.overview.model && providerCard.overview.model.length > 0)
                        radius: Style.space(3)
                        Layout.preferredHeight: Style.space(18)
                        Layout.preferredWidth: badgeLabel.implicitWidth + Style.space(10)
                        color: Qt.rgba(providerCard.titleColor.r, providerCard.titleColor.g, providerCard.titleColor.b, 0.15)
                        border.color: Qt.rgba(providerCard.titleColor.r, providerCard.titleColor.g, providerCard.titleColor.b, 0.35)
                        border.width: 1
                        Layout.alignment: Qt.AlignVCenter | Qt.AlignRight

                        Text {
                          id: badgeLabel
                          anchors.centerIn: parent
                          text: providerCard.overview.model || ""
                          textFormat: Text.PlainText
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
                      textFormat: Text.PlainText
                      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                      elide: Text.ElideRight
                      text: {
                        var act = providerCard.overview.activeCount || 0
                        var id = providerCard.modelData.id
                        var product = id === "claude" ? "Anthropic Claude Code"
                          : id === "antigravity" ? "Google Antigravity" : "OpenAI Codex"
                        if (act > 0) return strings.tn("home.agentActive", act).arg(I18n.formatNumber(act)).arg(product)
                        return id === "claude" ? "Anthropic Claude Code CLI"
                          : id === "antigravity" ? strings.t("home.antigravityIdle") : "OpenAI Codex CLI"
                      }
                    }

                    // Quota Status Notice if state is not ok
                    Rectangle {
                      visible: Boolean(providerCard.overview.state && providerCard.overview.state !== "ok" && providerCard.overview.message && providerCard.overview.message.length > 0)
                      Layout.fillWidth: true
                      Layout.preferredHeight: Math.max(Style.space(24), noticeText.implicitHeight + Style.space(8))
                      radius: Style.space(4)
                      color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.15)
                      border.width: 1
                      border.color: Color.urgent

                      Text {
                        id: noticeText
                        anchors.centerIn: parent
                        width: parent.width - Style.space(12)
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        text: providerCard.overview.message || ""
                        textFormat: Text.PlainText
                        color: Color.urgent
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                      }
                    }

                    // Quota Groups Body
                    ColumnLayout {
                      Layout.fillWidth: true
                      spacing: Style.space(4)

                      Text {
                        visible: providerCard.quotaGroups.length > 0
                        text: strings.t("home.quotaLimitsResetForecasting")
                        textFormat: Text.PlainText
                        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                      }

                      Text {
                        visible: providerCard.quotaGroups.length === 0 && (!providerCard.overview.state || providerCard.overview.state === "ok")
                        text: strings.t("home.noActiveQuotaLimitsConfigured")
                        textFormat: Text.PlainText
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
                          spacing: Style.space(3)

                          Text {
                            visible: Boolean(groupCol.modelData.name && groupCol.modelData.name.length > 0)
                            text: groupCol.modelData.name || ""
                            textFormat: Text.PlainText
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
                              spacing: Style.space(2)

                              // Bucket Row 1
                              RowLayout {
                                Layout.fillWidth: true
                                spacing: Style.space(4)

                                Text {
                                  text: bucketCol.modelData.label || bucketCol.modelData.name || strings.t("home.limit")
                                  textFormat: Text.PlainText
                                  color: Color.foreground
                                  font.family: Style.font.family
                                  font.pixelSize: Style.font.caption
                                  Layout.fillWidth: true
                                  Layout.alignment: Qt.AlignVCenter
                                  elide: Text.ElideRight
                                }

                                Text {
                                  visible: Boolean(bucketCol.modelData.burnRateText && bucketCol.modelData.burnRateText.length > 0)
                                  text: "🔥 " + bucketCol.modelData.burnRateText
                                  textFormat: Text.PlainText
                                  color: bucketCol.modelData.paceSeverity === "critical" ? Color.urgent : (bucketCol.modelData.paceSeverity === "warning" ? Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.75) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72))
                                  font.family: Style.font.family
                                  font.pixelSize: Style.font.caption
                                  font.bold: true
                                  Layout.alignment: Qt.AlignVCenter
                                }

                                Text {
                                  text: bucketCol.modelData.remainingPercent + "% left"
                                  textFormat: Text.PlainText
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
                                Layout.preferredHeight: Style.space(10)

                                Rectangle {
                                  anchors.left: parent.left
                                  anchors.right: parent.right
                                  anchors.verticalCenter: parent.verticalCenter
                                  height: Style.space(5)
                                  radius: Style.space(2)
                                  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.24)
                                  clip: true

                                  Rectangle {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: parent.width * Math.max(0.0, Math.min(1.0, (bucketCol.modelData.remainingPercent || 0) / 100.0))
                                    radius: Style.space(2)
                                    color: bucketCol.modelData.remainingPercent <= 25 ? Color.urgent : (bucketCol.modelData.color || providerCard.titleColor)
                                  }
                                }

                                Rectangle {
                                  visible: bucketCol.modelData.paceMarker !== undefined && bucketCol.modelData.paceMarker !== null
                                  width: Style.space(2)
                                  height: Style.space(10)
                                  radius: Style.space(1)
                                  anchors.verticalCenter: parent.verticalCenter
                                  x: Math.max(0, Math.min(parent.width - width, parent.width * (1.0 - Number(bucketCol.modelData.paceMarker || 0)) - width / 2))
                                  color: bucketCol.modelData.paceAhead ? Color.urgent : Color.foreground
                                  opacity: 0.9
                                }
                              }

                              // Bucket Row 3
                              RowLayout {
                                Layout.fillWidth: true
                                spacing: Style.space(4)

                                Text {
                                  text: bucketCol.modelData.paceText || bucketCol.modelData.forecastText || ""
                                  textFormat: Text.PlainText
                                  color: bucketCol.modelData.paceText ? (bucketCol.modelData.paceSeverity === "critical" ? Color.urgent : (bucketCol.modelData.paceSeverity === "warning" ? Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.75) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72))) : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                                  font.family: Style.font.family
                                  font.pixelSize: Style.font.caption
                                  elide: Text.ElideRight
                                  Layout.fillWidth: true
                                }

                                Text {
                                  visible: Boolean(bucketCol.modelData.resetText && bucketCol.modelData.resetText.length > 0)
                                  text: bucketCol.modelData.resetText || ""
                                  textFormat: Text.PlainText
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
}
