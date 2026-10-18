import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../components"
import "../../model/CalendarModel.js" as CalendarModel

Item {
  id: root

  property var calendarService: null
  property var systemService: null
  property var surfaceService: null
  property var agentService: null
  signal requestViewChange(string viewId)

  readonly property var nextUp: calendarService ? calendarService.nextUpEvent : null
  readonly property var weekDays: CalendarModel.currentWeekStrip(
    new Date(),
    calendarService ? calendarService.selectedDateKey : "",
    calendarService ? calendarService.eventsByDate : ({})
  )

  readonly property var activeDayEvents: (calendarService && Array.isArray(calendarService.selectedDayEvents)) ? calendarService.selectedDayEvents : []
  readonly property var fallbackUpcomingEvents: {
    if (!calendarService) return []
    if (Array.isArray(calendarService.recentOrUpcomingEvents) && calendarService.recentOrUpcomingEvents.length > 0)
      return calendarService.recentOrUpcomingEvents
    if (Array.isArray(calendarService.events) && calendarService.events.length > 0)
      return calendarService.events
    return []
  }
  readonly property bool isShowingFallbackEvents: activeDayEvents.length === 0 && fallbackUpcomingEvents.length > 0
  readonly property var displayedAgendaEvents: activeDayEvents.length > 0 ? activeDayEvents : fallbackUpcomingEvents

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
    anchors.fill: parent
    spacing: Style.space(14)

    // =========================================================================
    // COLUMN 1: Microsoft 365 Live Calendar & Omaoutlook Cockpit
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 115
      radius: Math.max(Style.space(10), Style.cornerRadius)
      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
      border.width: 1
      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        // Header + M365 Unread Badge
        RowLayout {
          Layout.fillWidth: true

          Text {
            text: "MICROSOFT 365 AGENDA"
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Item { Layout.fillWidth: true }

          Rectangle {
            height: Style.space(24)
            width: outlookRow.implicitWidth + Style.space(16)
            radius: Style.space(6)
            color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.16)
            border.width: 1
            border.color: Color.accent

            Row {
              id: outlookRow
              anchors.centerIn: parent
              spacing: Style.space(6)

              Text {
                text: {
                  var unread = (root.calendarService && root.calendarService.outlook)
                    ? Number(root.calendarService.outlook.unread) || 0 : 0
                  return unread > 0 ? ("Outlook • " + unread + " Unread") : "Outlook M365"
                }
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }

            MouseArea {
              anchors.fill: parent
              onClicked: if (root.calendarService) root.calendarService.openOutlookInbox()
            }
          }
        }

        // Next Up Hero Banner
        Rectangle {
          Layout.fillWidth: true
          implicitHeight: Style.space(108)
          radius: Math.max(Style.space(8), Style.cornerRadius)
          color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.14)
          border.width: 1
          border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.45)
          clip: true

          ColumnLayout {
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(4)

            RowLayout {
              Layout.fillWidth: true
              Text {
                text: root.nextUp
                  ? ("NEXT UP • " + (root.calendarService ? root.calendarService.nextUpCountdown : ""))
                  : "NO UPCOMING MEETINGS"
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Item { Layout.fillWidth: true }
              Text {
                text: root.nextUp ? (root.nextUp.startText + " – " + root.nextUp.endText) : "All Clear"
                color: Color.foreground
                opacity: 0.8
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
              }
            }

            Text {
              Layout.fillWidth: true
              text: root.nextUp
                ? String(root.nextUp.title || "Meeting")
                : "Tap below to open Microsoft 365 Calendar or add a reminder"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.heading
              font.bold: true
              elide: Text.ElideRight
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Rectangle {
                Layout.fillWidth: true
                height: Style.space(34)
                radius: Style.space(6)
                color: Color.accent

                Text {
                  anchors.centerIn: parent
                  text: (root.nextUp && root.nextUp.teamsUrl)
                    ? "▶ Tap to Join Teams Meeting"
                    : "Open Microsoft 365 Calendar"
                  color: Color.background
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  onClicked: {
                    if (!root.calendarService) return
                    if (root.nextUp && root.nextUp.teamsUrl)
                      root.calendarService.joinTeamsMeeting(root.nextUp.teamsUrl)
                    else
                      root.calendarService.openOutlookCalendar()
                  }
                }
              }

              Rectangle {
                width: Style.space(88)
                height: Style.space(34)
                radius: Style.space(6)
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)
                border.width: 1
                border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)

                Text {
                  anchors.centerIn: parent
                  text: "Outlook Cal"
                  color: Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  onClicked: if (root.calendarService) root.calendarService.openOutlookCalendar()
                }
              }

              Rectangle {
                width: Style.space(86)
                height: Style.space(34)
                radius: Style.space(6)
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)
                border.width: 1
                border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)

                Text {
                  anchors.centerIn: parent
                  text: "+ New Mail"
                  color: Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }

                MouseArea {
                  anchors.fill: parent
                  onClicked: if (root.calendarService) root.calendarService.composeEmail()
                }
              }
            }
          }

          // Progress bar at the bottom of the Next Up Hero Banner when calendarService.nextUpProgress > 0
          Rectangle {
            id: nextUpProgressBar
            visible: !!(root.calendarService && root.calendarService.nextUpProgress > 0)
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            height: Style.space(4)
            width: {
              if (!root.calendarService || !(root.calendarService.nextUpProgress > 0)) return 0
              var p = Number(root.calendarService.nextUpProgress) || 0
              if (p > 1.0) p = p / 100.0
              return Math.max(0, Math.min(parent.width, parent.width * p))
            }
            color: Color.accent
          }
        }

        // Section header when showing recent/upcoming fallback events
        Text {
          visible: root.isShowingFallbackEvents
          Layout.fillWidth: true
          text: "RECENT / UPCOMING M365 EVENTS"
          color: Color.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        // Day Agenda List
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

            MouseArea {
              anchors.fill: parent
              z: -1
              onClicked: {
                if (modelData && modelData.dateKey && root.calendarService) {
                  root.calendarService.selectedDateKey = modelData.dateKey
                }
              }
            }
          }

          Text {
            anchors.centerIn: parent
            visible: parent.count === 0
            text: "No events scheduled for selected day.\nTap 'Calendar' tab below to add or configure M365 ICS."
            horizontalAlignment: Text.AlignHCenter
            color: Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        // 7-Day Touch Week Strip
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(4)

          Repeater {
            model: root.weekDays
            delegate: Rectangle {
              Layout.fillWidth: true
              height: Style.space(36)
              radius: Style.space(6)
              color: modelData.isSelected
                ? Color.accent
                : (modelData.isToday
                    ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2)
                    : Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.7))
              border.width: 1
              border.color: modelData.isToday ? Color.accent : "transparent"

              Column {
                anchors.centerIn: parent
                spacing: 1
                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: modelData.label
                  color: modelData.isSelected ? Color.background : Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: modelData.isToday || modelData.isSelected
                }
              }

              MouseArea {
                anchors.fill: parent
                onClicked: {
                  if (root.calendarService) root.calendarService.selectedDateKey = modelData.key
                }
              }
            }
          }
        }
      }
    }

    // =========================================================================
    // COLUMN 2: Touch Quick-Action Matrix & Sliders
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 125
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
            color: Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        GridLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          columns: 3
          rowSpacing: Style.space(8)
          columnSpacing: Style.space(8)

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "VPN"
            stateText: (root.systemService && root.systemService.tailscaleConnected) ? "ON" : "Panel"
            label: "Tailscale"
            active: root.systemService ? root.systemService.tailscaleConnected : false
            onTapped: if (root.systemService) root.systemService.toggleTailscale()
          }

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
            badge: "BT"
            stateText: (root.systemService && root.systemService.bluetoothPowered) ? "ON" : "Off"
            label: "Bluetooth"
            accentRole: "green"
            active: root.systemService ? root.systemService.bluetoothPowered : false
            onTapped: if (root.systemService) root.systemService.toggleBluetooth()
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "MIC"
            stateText: (root.systemService && root.systemService.micMuted) ? "MUTED" : "LIVE"
            label: "Mic Mute"
            accentRole: "urgent"
            active: root.systemService ? root.systemService.micMuted : false
            onTapped: if (root.systemService) root.systemService.toggleMicMute()
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "AUDIO"
            stateText: "Switch"
            label: "Output Sink"
            onTapped: if (root.systemService) root.systemService.switchAudioOutput()
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "PULL"
            stateText: "to WS 9"
            label: "Pull Window"
            accentRole: "green"
            onTapped: if (root.systemService) root.systemService.pullActiveWindowToSurface()
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "SNAP"
            stateText: "Capture"
            label: "Screenshot"
            accentRole: "amber"
            onTapped: if (root.systemService) root.systemService.runCommand(["/usr/share/omarchy/bin/omarchy-capture-region"])
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "IDLE"
            stateText: (root.systemService && root.systemService.caffeineActive) ? "Awake" : "Normal"
            label: "Caffeine"
            active: root.systemService ? root.systemService.caffeineActive : false
            onTapped: if (root.systemService) root.systemService.toggleCaffeine()
          }

          TouchTile {
            Layout.fillWidth: true
            Layout.fillHeight: true
            badge: "LOCK"
            stateText: "Session"
            label: "Lock Screen"
            onTapped: if (root.systemService) root.systemService.lockSession()
          }
        }

        TouchSlider {
          Layout.fillWidth: true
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
      }
    }

    // =========================================================================
    // COLUMN 3: Agent Hub Overview & Now Playing (cliamp / MPRIS)
    // =========================================================================
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 135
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
                font.pixelSize: Math.max(9, Style.font.caption - 1)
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
              font.pixelSize: Math.max(9, Style.font.caption - 1)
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

            // Card 1: Today & Cross-Agent Totals
            Rectangle {
              Layout.fillWidth: true
              implicitHeight: totalsCardCol.implicitHeight + Style.space(16)
              radius: Style.space(8)
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
              border.width: 1
              border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

              ColumnLayout {
                id: totalsCardCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(6)

                // 4 stat blocks in a row
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(6)

                  // Stat 1: Prompts Today
                  Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Style.space(44)
                    radius: Style.space(6)
                    color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
                    Column {
                      anchors.centerIn: parent
                      spacing: 1
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.formatNum(root.agentService ? root.agentService.todayPrompts : 0)
                        color: Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "prompts"
                        color: Color.muted
                        font.family: Style.font.family
                        font.pixelSize: 8
                      }
                    }
                  }

                  // Stat 2: Steps Today
                  Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Style.space(44)
                    radius: Style.space(6)
                    color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
                    Column {
                      anchors.centerIn: parent
                      spacing: 1
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.formatNum(root.agentService ? root.agentService.todaySteps : 0)
                        color: Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "steps"
                        color: Color.muted
                        font.family: Style.font.family
                        font.pixelSize: 8
                      }
                    }
                  }

                  // Stat 3: Tokens Today
                  Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Style.space(44)
                    radius: Style.space(6)
                    color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
                    Column {
                      anchors.centerIn: parent
                      spacing: 1
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.formatNum(root.agentService ? root.agentService.todayTotalTokens : 0)
                        color: Color.accent
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "tokens"
                        color: Color.muted
                        font.family: Style.font.family
                        font.pixelSize: 8
                      }
                    }
                  }

                  // Stat 4: Active Sessions
                  Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: Style.space(44)
                    radius: Style.space(6)
                    color: (root.agentService && root.agentService.activeAgentCount > 0)
                      ? Qt.rgba(0.06, 0.72, 0.51, 0.12)
                      : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
                    border.width: (root.agentService && root.agentService.activeAgentCount > 0) ? 1 : 0
                    border.color: "#10B981"
                    Column {
                      anchors.centerIn: parent
                      spacing: 1
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.agentService ? String(root.agentService.activeAgentCount) : "0"
                        color: (root.agentService && root.agentService.activeAgentCount > 0) ? "#10B981" : Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: true
                      }
                      Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "active"
                        color: Color.muted
                        font.family: Style.font.family
                        font.pixelSize: 8
                      }
                    }
                  }
                }

                // Per-agent token breakdown row
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Text {
                    text: "Claude: " + root.formatNum(root.agentService ? (root.agentService.todayTokensByAgent ? root.agentService.todayTokensByAgent.claude : 0) : 0)
                    color: "#D97757"
                    font.family: Style.font.family
                    font.pixelSize: 9
                    font.bold: true
                  }

                  Text {
                    text: "·"
                    color: Color.muted
                    font.family: Style.font.family
                    font.pixelSize: 9
                  }

                  Text {
                    text: "Antigravity: " + root.formatNum(root.agentService ? (root.agentService.todayTokensByAgent ? root.agentService.todayTokensByAgent.antigravity : 0) : 0)
                    color: "#38BDF8"
                    font.family: Style.font.family
                    font.pixelSize: 9
                    font.bold: true
                  }

                  Text {
                    text: "·"
                    color: Color.muted
                    font.family: Style.font.family
                    font.pixelSize: 9
                  }

                  Text {
                    text: "Codex: " + root.formatNum(root.agentService ? (root.agentService.todayTokensByAgent ? root.agentService.todayTokensByAgent.codex : 0) : 0)
                    color: "#10B981"
                    font.family: Style.font.family
                    font.pixelSize: 9
                    font.bold: true
                  }

                  Item { Layout.fillWidth: true }

                  Text {
                    text: "Total: " + root.formatNum(root.agentService ? root.agentService.totalPrompts : 0) + " prompts"
                    color: Color.muted
                    font.family: Style.font.family
                    font.pixelSize: 9
                    horizontalAlignment: Text.AlignRight
                  }
                }

                // Prompt Cache Efficiency Pill
                Rectangle {
                  Layout.fillWidth: true
                  implicitHeight: Style.space(22)
                  radius: Style.space(4)
                  color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.08)
                  border.width: 1
                  border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.22)

                  RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(6)
                    anchors.rightMargin: Style.space(6)
                    spacing: Style.space(4)

                    Text {
                      text: "⚡ Prompt Cache:"
                      color: Color.accent
                      font.family: Style.font.family
                      font.pixelSize: 9
                      font.bold: true
                    }

                    Text {
                      text: (root.agentService ? Math.round(root.agentService.todayCacheHitRate) : 0) + "% hit rate"
                      color: Color.foreground
                      font.family: Style.font.family
                      font.pixelSize: 9
                      font.bold: true
                    }

                    Text {
                      text: "·"
                      color: Color.muted
                      font.family: Style.font.family
                      font.pixelSize: 9
                    }

                    Text {
                      Layout.fillWidth: true
                      text: "Saved " + root.formatNum(root.agentService ? root.agentService.todayCacheReadTokens : 0) + " cached tokens"
                      color: Color.muted
                      font.family: Style.font.family
                      font.pixelSize: 9
                      elide: Text.ElideRight
                    }
                  }
                }
              }
            }

            // Card 2: Provider Quota & Status Cards (Claude Code, Google Antigravity, OpenAI Codex)
            Repeater {
              model: [
                {
                  id: "claude",
                  name: "Claude Code",
                  color: "#D97757",
                  data: root.agentService ? root.agentService.claudeOverview : null
                },
                {
                  id: "antigravity",
                  name: "Google Antigravity",
                  color: "#38BDF8",
                  data: root.agentService ? root.agentService.antigravityOverview : null
                },
                {
                  id: "codex",
                  name: "OpenAI Codex",
                  color: "#10B981",
                  data: root.agentService ? root.agentService.codexOverview : null
                }
              ]

              delegate: Rectangle {
                id: providerCard
                required property var modelData
                readonly property var overview: modelData.data || ({ model: "", activeCount: 0, state: "ok", message: "", buckets: [] })
                readonly property var buckets: overview.buckets || []

                Layout.fillWidth: true
                implicitHeight: provCol.implicitHeight + Style.space(16)
                radius: Style.space(8)
                color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.05)
                border.width: 1
                border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)

                ColumnLayout {
                  id: provCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(8)
                  spacing: Style.space(6)

                  // Provider Header Row
                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(6)

                    Text {
                      text: providerCard.modelData.name
                      color: providerCard.modelData.color
                      font.family: Style.font.family
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    // Model Badge
                    Rectangle {
                      visible: Boolean(providerCard.overview.model && providerCard.overview.model.length > 0)
                      implicitHeight: Style.space(18)
                      implicitWidth: modelBadgeText.implicitWidth + Style.space(10)
                      radius: Style.space(4)
                      color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)
                      border.width: 1
                      border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.15)

                      Text {
                        id: modelBadgeText
                        anchors.centerIn: parent
                        text: providerCard.overview.model || ""
                        color: Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: 8
                        font.bold: true
                        elide: Text.ElideRight
                      }
                    }

                    Item { Layout.fillWidth: true }

                    // Active session count subtitle
                    Text {
                      text: (providerCard.overview.activeCount > 0)
                        ? ("Active (" + providerCard.overview.activeCount + " running)")
                        : "Idle"
                      color: (providerCard.overview.activeCount > 0) ? "#10B981" : Color.muted
                      font.family: Style.font.family
                      font.pixelSize: 8
                      font.bold: providerCard.overview.activeCount > 0
                    }
                  }

                  // State message if not ok
                  Rectangle {
                    visible: Boolean(providerCard.overview.state !== "ok" && providerCard.overview.message && providerCard.overview.message.length > 0)
                    Layout.fillWidth: true
                    implicitHeight: Style.space(24)
                    radius: Style.space(4)
                    color: Qt.rgba(Color.urgent.r, Color.urgent.g, Color.urgent.b, 0.15)
                    border.width: 1
                    border.color: Color.urgent

                    Text {
                      anchors.centerIn: parent
                      text: providerCard.overview.message || ""
                      color: Color.urgent
                      font.family: Style.font.family
                      font.pixelSize: 9
                    }
                  }

                  // Notice when no buckets
                  Text {
                    visible: providerCard.buckets.length === 0 && providerCard.overview.state === "ok"
                    text: "No active quota limits configured"
                    color: Color.muted
                    font.family: Style.font.family
                    font.pixelSize: 9
                  }

                  // Quota Buckets
                  Repeater {
                    model: providerCard.buckets
                    delegate: ColumnLayout {
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: 2

                      // Bucket row 1: Label, burnRate, remainingPercent
                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(4)

                        Text {
                          Layout.fillWidth: true
                          text: modelData.label || modelData.name || "Limit"
                          color: Color.foreground
                          font.family: Style.font.family
                          font.pixelSize: 9
                          font.bold: true
                          elide: Text.ElideRight
                        }

                        Text {
                          visible: Boolean(modelData.burnRateText && modelData.burnRateText.length > 0)
                          text: "🔥 " + modelData.burnRateText
                          color: "#e0af68"
                          font.family: Style.font.family
                          font.pixelSize: 8
                          font.bold: true
                        }

                        Text {
                          text: modelData.remainingPercent + "% left"
                          color: modelData.remainingPercent <= 10 ? Color.urgent : (modelData.remainingPercent <= 25 ? "#e0af68" : Color.foreground)
                          font.family: Style.font.family
                          font.pixelSize: 9
                          font.bold: true
                        }
                      }

                      // Bucket row 2: Progress meter with pace tick marker
                      Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Style.space(8)

                        Rectangle {
                          anchors.left: parent.left
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          height: Style.space(4)
                          radius: Style.space(2)
                          color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.12)
                          clip: true

                          Rectangle {
                            anchors.left: parent.left
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            width: parent.width * Math.max(0.0, Math.min(1.0, (modelData.remainingPercent || 0) / 100.0))
                            radius: Style.space(2)
                            color: modelData.remainingPercent <= 10 ? Color.urgent : (modelData.color || providerCard.modelData.color || Color.accent)
                          }
                        }

                        // Pace tick marker
                        Rectangle {
                          visible: modelData.paceMarker !== null && modelData.paceMarker !== undefined
                          width: 2
                          height: Style.space(8)
                          radius: 1
                          color: Color.foreground
                          anchors.verticalCenter: parent.verticalCenter
                          x: Math.max(0, Math.min(parent.width - 2, parent.width * ((modelData.paceMarker || 0) > 1.0 ? ((modelData.paceMarker || 0) / 100.0) : (modelData.paceMarker || 0))))
                        }
                      }

                      // Bucket row 3: Sub-row with paceText and resetTime
                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Style.space(4)

                        Text {
                          Layout.fillWidth: true
                          text: modelData.paceText || ""
                          color: Color.muted
                          font.family: Style.font.family
                          font.pixelSize: 8
                          elide: Text.ElideRight
                        }

                        Text {
                          visible: Boolean(modelData.resetTime && modelData.resetTime.length > 0)
                          text: modelData.resetTime || ""
                          color: Color.muted
                          font.family: Style.font.family
                          font.pixelSize: 8
                        }
                      }
                    }
                  }
                }
              }
            }

            // Optional Top Tool Usage Card
            Rectangle {
              visible: Boolean(root.agentService && root.agentService.topTools && root.agentService.topTools.length > 0)
              Layout.fillWidth: true
              implicitHeight: toolCol.implicitHeight + Style.space(14)
              radius: Style.space(8)
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.04)
              border.width: 1
              border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)

              ColumnLayout {
                id: toolCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Style.space(8)
                spacing: Style.space(4)

                Text {
                  text: "TOP TOOL USAGE"
                  color: Color.muted
                  font.family: Style.font.family
                  font.pixelSize: 8
                  font.bold: true
                }

                GridLayout {
                  Layout.fillWidth: true
                  columns: 2
                  columnSpacing: Style.space(6)
                  rowSpacing: 2

                  Repeater {
                    model: (root.agentService && root.agentService.topTools) ? root.agentService.topTools : []
                    delegate: RowLayout {
                      required property var modelData
                      Layout.fillWidth: true
                      spacing: Style.space(4)

                      Text {
                        Layout.fillWidth: true
                        text: modelData.name || ""
                        color: Color.foreground
                        font.family: Style.font.family
                        font.pixelSize: 8
                        elide: Text.ElideRight
                      }

                      Text {
                        text: root.formatNum(modelData.count)
                        color: Color.accent
                        font.family: Style.font.family
                        font.pixelSize: 8
                        font.bold: true
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // 3. Compact Now Playing (cliamp / MPRIS) Deck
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
                  font.pixelSize: Math.max(9, Style.font.caption - 1)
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
              color: Color.muted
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
                  color: Color.muted
                  font.family: Style.font.family
                  font.pixelSize: 8
                }
                Item { Layout.fillWidth: true }
                Text {
                  text: root.formatTimeSec((root.systemService && root.systemService.mediaDurationSec) || 0)
                  color: Color.muted
                  font.family: Style.font.family
                  font.pixelSize: 8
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
                  height: Style.space(32)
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
  }
}
