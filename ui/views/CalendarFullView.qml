import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../components"
import "../../model/CalendarModel.js" as CalendarModel

Item {
  id: root

  property var calendarService: null

  property int viewYear: new Date().getFullYear()
  property int viewMonth: new Date().getMonth()
  property int pomoRemainingSec: 25 * 60
  property bool pomoRunning: false

  readonly property bool hasDayEvents: root.calendarService && Array.isArray(root.calendarService.selectedDayEvents) && root.calendarService.selectedDayEvents.length > 0
  readonly property bool hasRecentOrUpcoming: root.calendarService && Array.isArray(root.calendarService.recentOrUpcomingEvents) && root.calendarService.recentOrUpcomingEvents.length > 0

  readonly property var monthNames: [
    "January", "February", "March", "April", "May", "June",
    "July", "August", "September", "October", "November", "December"
  ]

  readonly property var monthCells: CalendarModel.buildMonthGrid(
    root.viewYear,
    root.viewMonth,
    calendarService ? calendarService.selectedDateKey : "",
    calendarService ? calendarService.eventsByDate : ({})
  )

  function syncViewToSelectedDate() {
    if (!root.calendarService || !root.calendarService.selectedDateKey) return
    var parts = String(root.calendarService.selectedDateKey).split("-")
    if (parts.length >= 2) {
      var y = parseInt(parts[0], 10)
      var m = parseInt(parts[1], 10) - 1
      if (!isNaN(y) && !isNaN(m) && m >= 0 && m <= 11) {
        root.viewYear = y
        root.viewMonth = m
      }
    }
  }

  Connections {
    target: root.calendarService
    function onSelectedDateKeyChanged() {
      root.syncViewToSelectedDate()
    }
  }

  onCalendarServiceChanged: root.syncViewToSelectedDate()
  Component.onCompleted: root.syncViewToSelectedDate()

  function prevMonth() {
    if (viewMonth === 0) {
      viewMonth = 11
      viewYear -= 1
    } else {
      viewMonth -= 1
    }
  }

  function nextMonth() {
    if (viewMonth === 11) {
      viewMonth = 0
      viewYear += 1
    } else {
      viewMonth += 1
    }
  }

  Timer {
    interval: 1000
    running: root.pomoRunning
    repeat: true
    onTriggered: {
      if (root.pomoRemainingSec > 0) {
        root.pomoRemainingSec -= 1
      } else {
        root.pomoRunning = false
      }
    }
  }

  RowLayout {
    anchors.fill: parent
    spacing: Style.space(14)

    // Left: Interactive Month Calendar Matrix
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 130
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

          Rectangle {
            width: Style.space(42)
            height: Style.space(36)
            radius: Style.space(6)
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)
            Text { anchors.centerIn: parent; text: "\u25c1"; color: Color.foreground; font.pixelSize: Style.font.heading }
            MouseArea { anchors.fill: parent; onClicked: root.prevMonth() }
          }

          Text {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: root.monthNames[root.viewMonth] + " " + root.viewYear
            color: Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Rectangle {
            width: Style.space(42)
            height: Style.space(36)
            radius: Style.space(6)
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)
            Text { anchors.centerIn: parent; text: "\u25b7"; color: Color.foreground; font.pixelSize: Style.font.heading }
            MouseArea { anchors.fill: parent; onClicked: root.nextMonth() }
          }
        }

        // Weekday headers
        GridLayout {
          Layout.fillWidth: true
          columns: 7
          Repeater {
            model: ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"]
            delegate: Text {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              text: modelData
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        // 42-Cell Touch Month Matrix
        GridLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          columns: 7
          rowSpacing: Style.space(6)
          columnSpacing: Style.space(6)

          Repeater {
            model: root.monthCells
            delegate: Rectangle {
              Layout.fillWidth: true
              Layout.fillHeight: true
              radius: Style.space(8)
              color: modelData.isSelected
                ? Color.accent
                : (modelData.isToday
                    ? Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2)
                    : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, modelData.inMonth ? 0.06 : 0.02))
              border.width: modelData.isToday ? 2 : 1
              border.color: modelData.isToday
                ? Color.accent
                : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)

              Column {
                anchors.centerIn: parent
                spacing: Style.space(3)

                Text {
                  anchors.horizontalCenter: parent.horizontalCenter
                  text: String(modelData.day)
                  color: modelData.isSelected
                    ? Color.background
                    : (modelData.inMonth ? Color.foreground : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.5))
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.bold: modelData.isToday || modelData.isSelected
                }

                Rectangle {
                  visible: modelData.eventCount > 0
                  anchors.horizontalCenter: parent.horizontalCenter
                  width: Style.space(18)
                  height: Style.space(5)
                  radius: Style.space(3)
                  color: modelData.isSelected
                    ? Color.background
                    : (modelData.hasTeams ? "#9ece6a" : Color.accent)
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

    // Right: Day Agenda + Quick Reminder Presets + Focus Timer
    Rectangle {
      Layout.fillHeight: true
      Layout.fillWidth: true
      Layout.preferredWidth: 100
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
          spacing: Style.space(8)

          Text {
            text: "AGENDA \u2022 " + (root.calendarService ? root.calendarService.selectedDateKey : "")
            color: Color.accent
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          Rectangle {
            id: syncBadge
            readonly property string stateVal: root.calendarService ? String(root.calendarService.syncState || "unconfigured") : "unconfigured"
            readonly property color stateColor: {
              if (stateVal.indexOf("live") !== -1) return "#9ece6a"
              if (stateVal.indexOf("cached") !== -1) return "#e0af68"
              return Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
            }
            readonly property string displayText: {
              if (stateVal.indexOf("live") !== -1) return "M365 Connected \u2022 Live"
              if (stateVal.indexOf("cached") !== -1) return "M365 Cached"
              return stateVal
            }
            height: Style.space(24)
            implicitWidth: syncBadgeText.implicitWidth + Style.space(12)
            radius: Style.space(5)
            color: Qt.rgba(stateColor.r, stateColor.g, stateColor.b, 0.18)
            border.width: 1
            border.color: stateColor

            Text {
              id: syncBadgeText
              anchors.centerIn: parent
              text: syncBadge.displayText
              color: syncBadge.stateColor
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          Item { Layout.fillWidth: true }

          Rectangle {
            height: Style.space(28)
            implicitWidth: pasteBtnText.implicitWidth + Style.space(14)
            radius: Style.space(6)
            color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, pasteMouse.pressed ? 0.3 : 0.16)
            border.width: 1
            border.color: Color.accent

            Text {
              id: pasteBtnText
              anchors.centerIn: parent
              text: "Paste M365 ICS URL from Clipboard"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            MouseArea {
              id: pasteMouse
              anchors.fill: parent
              onClicked: {
                if (!root.calendarService) return
                if (typeof root.calendarService.pasteIcsUrlFromClipboard === "function") {
                  root.calendarService.pasteIcsUrlFromClipboard()
                } else if (typeof root.calendarService.refresh === "function") {
                  root.calendarService.refresh()
                }
              }
            }
          }

          Rectangle {
            width: Style.space(76)
            height: Style.space(28)
            radius: Style.space(6)
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)
            border.width: 1
            border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.2)
            Text {
              anchors.centerIn: parent
              text: "Sync M365"
              color: Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
            MouseArea {
              anchors.fill: parent
              onClicked: if (root.calendarService) root.calendarService.refresh()
            }
          }
        }

        // Header for fallback recent/upcoming events
        Text {
          Layout.fillWidth: true
          visible: !root.hasDayEvents && root.hasRecentOrUpcoming
          text: "No events on selected date \u2014 Recent & Upcoming M365 Events (Tap to jump):"
          color: "#e0af68"
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
          wrapMode: Text.WordWrap
        }

        ListView {
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          spacing: Style.space(6)
          model: root.hasDayEvents
            ? root.calendarService.selectedDayEvents
            : (root.hasRecentOrUpcoming ? root.calendarService.recentOrUpcomingEvents : [])

          delegate: Column {
            id: delegateRoot
            width: ListView.view ? ListView.view.width : parent.width
            spacing: Style.space(3)

            // When displaying fallback recent/upcoming events, show date and tap-to-jump indicator
            Item {
              visible: !root.hasDayEvents
              width: parent.width
              height: Style.space(22)

              RowLayout {
                anchors.fill: parent
                spacing: Style.space(6)

                Rectangle {
                  height: Style.space(20)
                  implicitWidth: dateBadgeText.implicitWidth + Style.space(10)
                  radius: Style.space(4)
                  color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.18)
                  border.width: 1
                  border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.4)

                  Text {
                    id: dateBadgeText
                    anchors.centerIn: parent
                    text: String((modelData && modelData.dateKey) || "") + " \u2022 " + String((modelData && modelData.startText) || "")
                    color: Color.accent
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                    font.bold: true
                  }
                }

                Text {
                  text: "Tap to jump"
                  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }

                Item { Layout.fillWidth: true }
              }

              MouseArea {
                anchors.fill: parent
                onClicked: {
                  if (root.calendarService) {
                    if (typeof root.calendarService.jumpToEventDate === "function") {
                      root.calendarService.jumpToEventDate(modelData)
                    } else if (modelData && modelData.dateKey) {
                      root.calendarService.selectedDateKey = String(modelData.dateKey)
                    }
                  }
                }
              }
            }

            Item {
              width: parent.width
              height: itemCard.implicitHeight

              AgendaItemCard {
                id: itemCard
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

              MouseArea {
                anchors.fill: parent
                enabled: !root.hasDayEvents
                z: -1
                onClicked: {
                  if (root.calendarService) {
                    if (typeof root.calendarService.jumpToEventDate === "function") {
                      root.calendarService.jumpToEventDate(modelData)
                    } else if (modelData && modelData.dateKey) {
                      root.calendarService.selectedDateKey = String(modelData.dateKey)
                    }
                  }
                }
              }
            }
          }

          Text {
            anchors.centerIn: parent
            visible: parent.count === 0
            text: "No events on this date."
            color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        // One-Tap Quick Event / Reminder Creators
        Text {
          text: "ONE-TAP REMINDER / BLOCK"
          color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Repeater {
            model: [
              { label: "+15m Standup", offset: 15, dur: 15 },
              { label: "+30m Focus", offset: 30, dur: 30 },
              { label: "+1h Sync", offset: 60, dur: 45 }
            ]
            delegate: Rectangle {
              Layout.fillWidth: true
              height: Style.space(38)
              radius: Style.space(6)
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.08)
              border.width: 1
              border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.16)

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
                  if (root.calendarService)
                    root.calendarService.addQuickEvent(modelData.label, modelData.offset, modelData.dur)
                }
              }
            }
          }
        }

        // Touch Pomodoro Focus Timer
        Rectangle {
          Layout.fillWidth: true
          height: Style.space(58)
          radius: Style.space(8)
          color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.12)
          border.width: 1
          border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.35)

          RowLayout {
            anchors.fill: parent
            anchors.margins: Style.space(10)
            spacing: Style.space(10)

            Column {
              Layout.fillWidth: true
              Text {
                text: "DEEP WORK TIMER"
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Text {
                text: CalendarModel.pad2(Math.floor(root.pomoRemainingSec / 60)) + ":"
                  + CalendarModel.pad2(root.pomoRemainingSec % 60)
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.bold: true
              }
            }

            Rectangle {
              width: Style.space(72)
              height: Style.space(36)
              radius: Style.space(6)
              color: Color.accent
              Text {
                anchors.centerIn: parent
                text: root.pomoRunning ? "Pause" : "Start"
                color: Color.background
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
              }
              MouseArea {
                anchors.fill: parent
                onClicked: root.pomoRunning = !root.pomoRunning
              }
            }

            Rectangle {
              width: Style.space(64)
              height: Style.space(36)
              radius: Style.space(6)
              color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)
              Text {
                anchors.centerIn: parent
                text: "25m"
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
              MouseArea {
                anchors.fill: parent
                onClicked: {
                  root.pomoRunning = false
                  root.pomoRemainingSec = 25 * 60
                }
              }
            }
          }
        }
      }
    }
  }
}
