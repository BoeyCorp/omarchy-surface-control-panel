import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../theme"
import "../../model/CalendarModel.js" as CalendarModel

// Microsoft 365 Calendar tab.
// Left (or top on narrow/portrait screens): mini month (the shown week is banded)
// and the selected day's events. Right (or bottom): a week time grid with
// coloured event blocks. Tap a block or a row to open the event details popup.
Item {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var calendarService: null

  property int viewYear: new Date().getFullYear()
  property int viewMonth: new Date().getMonth()

  readonly property bool narrow: root.width < Style.space(1080)
  readonly property var formatLocale: Qt.locale(typeof I18n !== "undefined" && I18n && I18n.formatLocale ? I18n.formatLocale : "en-US")

  readonly property double nowMs: calendarService ? calendarService.nowMs : Date.now()
  readonly property string todayKey: CalendarModel.dateKeyFromDate(new Date(root.nowMs))
  readonly property string selectedKey: (calendarService && calendarService.selectedDateKey)
    ? String(calendarService.selectedDateKey) : root.todayKey
  readonly property var eventsByDate: calendarService ? calendarService.eventsByDate : ({})
  readonly property var allEvents: (calendarService && Array.isArray(calendarService.events)) ? calendarService.events : []

  readonly property color fg: Color.foreground
  readonly property color accentText: Color.accent
  readonly property color secondaryText: Qt.rgba(fg.r, fg.g, fg.b, 0.72)
  readonly property color cardColor: Qt.rgba(fg.r, fg.g, fg.b, 0.04)
  readonly property color cardBorder: Qt.rgba(fg.r, fg.g, fg.b, 0.12)
  readonly property color gridLine: Qt.rgba(fg.r, fg.g, fg.b, 0.10)
  readonly property color nowColor: Color.urgent
  readonly property real cardRadius: Math.max(Style.space(10), Style.cornerRadius)

  readonly property real hourHeight: Style.space(56)
  readonly property real gutterWidth: Style.space(74)
  readonly property real gridTopPad: Style.space(8)
  readonly property real dayGap: Style.space(6)

  readonly property var monthNames: {
    var names = []
    for (var i = 0; i < 12; i++) names.push(root.formatLocale.standaloneMonthName(i, Locale.LongFormat))
    return names
  }

  // ---------- date helpers ----------

  function dateFromKey(key) {
    var p = String(key || "").split("-")
    if (p.length < 3) return new Date()
    return new Date(parseInt(p[0], 10), parseInt(p[1], 10) - 1, parseInt(p[2], 10))
  }

  function shiftKey(key, days) {
    var d = dateFromKey(key)
    return CalendarModel.dateKeyFromDate(new Date(d.getFullYear(), d.getMonth(), d.getDate() + days))
  }

  function selectDate(key) {
    if (root.calendarService) root.calendarService.selectedDateKey = key
  }

  function hourLabel(h) {
    var hh = h % 12 === 0 ? 12 : h % 12
    return hh + ":00 " + (h < 12 ? "AM" : "PM")
  }

  // "8:30 – 10:30 AM" when both ends share AM/PM, else "11:30 AM – 12:30 PM".
  function compactRange(ev) {
    if (!ev) return ""
    if (ev.isAllDay === true) return strings.t("cal.allDayRange")
    var s = String(ev.startText || "")
    var e = String(ev.endText || "")
    var sm = s.slice(-2)
    if (e && s.length > 3 && sm === e.slice(-2) && (sm === "AM" || sm === "PM")) s = s.slice(0, -3)
    return e ? s + " – " + e : s
  }

  function initials(name) {
    var parts = String(name || "").replace(/[<>()]/g, " ").trim().split(/[\s@._-]+/)
    var out = ""
    for (var i = 0; i < parts.length && out.length < 2; i++) {
      if (parts[i]) out += parts[i].charAt(0).toUpperCase()
    }
    return out || "?"
  }

  // Same colour meaning as the Dashboard agenda stripes.
  function eventColor(ev) {
    if (!ev) return Color.accent
    if (ev.isCancelled === true) return root.nowColor
    var status = String(ev.status || "")
    if (status === "REMINDER" || ev.source === "local") return ThemeColors.yellow
    if (status === "TENTATIVE") return ThemeColors.magenta
    if (ev.teamsUrl) return ThemeColors.green
    return Color.accent
  }

  // ---------- week model ----------

  readonly property var weekDays: {
    var sel = dateFromKey(root.selectedKey)
    var offset = (sel.getDay() + 6) % 7 // Monday = 0
    var list = []
    for (var i = 0; i < 7; i++) {
      var d = new Date(sel.getFullYear(), sel.getMonth(), sel.getDate() - offset + i)
      var next = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1)
      var k = CalendarModel.dateKeyFromDate(d)
      list.push({
        key: k,
        startMs: d.getTime(),
        endMs: next.getTime(),
        label: d.toLocaleDateString(root.formatLocale, "ddd") + " " + d.getDate(),
        isToday: k === root.todayKey,
        isSelected: k === root.selectedKey
      })
    }
    return list
  }
  readonly property string weekStartKey: weekDays.length ? weekDays[0].key : ""

  readonly property string weekTitle: {
    if (weekDays.length < 7) return ""
    var a = new Date(weekDays[0].startMs)
    var b = new Date(weekDays[6].startMs)
    if (a.getMonth() === b.getMonth()) return root.monthNames[a.getMonth()] + " " + a.getFullYear()
    if (a.getFullYear() === b.getFullYear())
      return a.toLocaleDateString(root.formatLocale, "MMM") + " – " + b.toLocaleDateString(root.formatLocale, "MMM") + " " + b.getFullYear()
    return a.toLocaleDateString(root.formatLocale, "MMM yyyy") + " – " + b.toLocaleDateString(root.formatLocale, "MMM yyyy")
  }

  readonly property string tzLabel: {
    var mins = -new Date(root.nowMs).getTimezoneOffset()
    var sign = mins >= 0 ? "+" : "-"
    var abs = Math.abs(mins)
    var h = Math.floor(abs / 60)
    var m = abs % 60
    return "GMT" + sign + h + (m ? ":" + CalendarModel.pad2(m) : "")
  }

  // All-day events that touch the shown week (multi-day events included).
  readonly property var weekAllDay: {
    var out = []
    if (weekDays.length < 7) return out
    var ws = weekDays[0].startMs
    var we = weekDays[6].endMs
    for (var i = 0; i < root.allEvents.length; i++) {
      var ev = root.allEvents[i]
      if (!ev || ev.isAllDay !== true) continue
      var s = Number(ev.startMs)
      var e = Number(ev.endMs) > s ? Number(ev.endMs) : s + 86400000
      if (e > ws && s < we) out.push(ev)
    }
    return out
  }

  function allDayFor(day) {
    var out = []
    for (var i = 0; i < root.weekAllDay.length; i++) {
      var ev = root.weekAllDay[i]
      var s = Number(ev.startMs)
      var e = Number(ev.endMs) > s ? Number(ev.endMs) : s + 86400000
      if (e > day.startMs && s < day.endMs) out.push(ev)
    }
    return out
  }

  // Timed events for one day, laid out side by side where they overlap.
  // Returns [{ ev, s, e, col, cols }], with s/e clipped to the day.
  // The wall-clock hour (0..24) of `ms` in `day`. The grid has 24 equal
  // rows, so a DST day (23 or 25 hours long) must not use ms / 3600000.
  function hourOf(ms, day) {
    if (ms <= day.startMs) return 0
    if (ms >= day.endMs) return 24
    var d = new Date(ms)
    return d.getHours() + d.getMinutes() / 60 + d.getSeconds() / 3600
  }

  function layoutDay(day, map) {
    var m = map || ({})
    // groupEventsByDate puts an event under each day that it covers.
    var pool = Array.isArray(m[day.key]) ? m[day.key] : []
    var items = []
    for (var i = 0; i < pool.length; i++) {
      var ev = pool[i]
      if (!ev || ev.isAllDay === true) continue
      var s = Number(ev.startMs)
      var e = Number(ev.endMs)
      if (!(e > s)) e = s + 30 * 60000
      if (e <= day.startMs || s >= day.endMs) continue
      items.push({ ev: ev, s: Math.max(s, day.startMs), e: Math.min(e, day.endMs), col: 0, cols: 1 })
    }
    items.sort(function(a, b) { return (a.s - b.s) || (b.e - a.e) })

    var out = []
    var cluster = []
    var colEnds = []
    var clusterEnd = -1
    function flush() {
      for (var c = 0; c < cluster.length; c++) cluster[c].cols = colEnds.length
      out = out.concat(cluster)
      cluster = []
      colEnds = []
      clusterEnd = -1
    }
    for (var j = 0; j < items.length; j++) {
      var it = items[j]
      if (cluster.length && it.s >= clusterEnd) flush()
      var col = -1
      for (var k = 0; k < colEnds.length; k++) {
        if (colEnds[k] <= it.s) { col = k; break }
      }
      if (col < 0) { col = colEnds.length; colEnds.push(it.e) } else { colEnds[col] = it.e }
      it.col = col
      cluster.push(it)
      clusterEnd = Math.max(clusterEnd, it.e)
    }
    flush()
    return out
  }

  // Selected day's events for the sidebar list, sorted by start.
  readonly property var dayList: {
    var list = Array.isArray(root.eventsByDate[root.selectedKey]) ? root.eventsByDate[root.selectedKey].slice() : []
    list.sort(function(a, b) { return (Number(a.startMs) || 0) - (Number(b.startMs) || 0) })
    return list
  }

  readonly property var monthCells: CalendarModel.buildMonthGrid(root.viewYear, root.viewMonth, root.selectedKey, root.eventsByDate, root.todayKey)

  // ---------- view sync ----------

  function syncViewToSelectedDate() {
    var d = dateFromKey(root.selectedKey)
    root.viewYear = d.getFullYear()
    root.viewMonth = d.getMonth()
  }

  function prevMonth() {
    if (viewMonth === 0) { viewMonth = 11; viewYear -= 1 } else { viewMonth -= 1 }
  }

  function nextMonth() {
    if (viewMonth === 11) { viewMonth = 0; viewYear += 1 } else { viewMonth += 1 }
  }

  // Scroll the grid to now (this week) or to the first event of the week,
  // and keep the selected day in view when the week grid scrolls horizontally.
  function autoScroll() {
    if (!gridFlick || gridFlick.height <= 0) return
    var hour = 7.5
    var today = null
    var selIdx = 0
    for (var i = 0; i < root.weekDays.length; i++) {
      if (root.weekDays[i].isToday) today = root.weekDays[i]
      if (root.weekDays[i].isSelected) selIdx = i
    }
    if (today) {
      hour = root.hourOf(root.nowMs, today) - 1.5
    } else {
      var first = 24
      for (var d = 0; d < root.weekDays.length; d++) {
        var blocks = root.layoutDay(root.weekDays[d], root.eventsByDate)
        for (var b = 0; b < blocks.length; b++) {
          first = Math.min(first, root.hourOf(blocks[b].s, root.weekDays[d]))
        }
      }
      if (first < 24) hour = first - 0.5
    }
    var maxY = Math.max(0, gridFlick.contentHeight - gridFlick.height)
    gridFlick.contentY = Math.max(0, Math.min(maxY, root.gridTopPad + hour * root.hourHeight))
    var maxX = Math.max(0, gridFlick.contentWidth - gridFlick.width)
    if (maxX > 0) {
      var targetX = selIdx * (mainColumn.colW + root.dayGap) - (mainColumn.areaWidth - mainColumn.colW) / 2
      gridFlick.contentX = Math.max(0, Math.min(maxX, targetX))
    } else {
      gridFlick.contentX = 0
    }
    gridFlick.autoScrolled = true
  }

  onSelectedKeyChanged: root.syncViewToSelectedDate()
  onWeekStartKeyChanged: Qt.callLater(root.autoScroll)
  onVisibleChanged: if (visible) Qt.callLater(root.autoScroll)
  Component.onCompleted: {
    root.syncViewToSelectedDate()
    Qt.callLater(root.autoScroll)
  }

  // ---------- small controls ----------

  component CircleButton: Rectangle {
    id: cb
    property string glyph: ""
    signal tapped()
    implicitWidth: Style.space(38)
    implicitHeight: Style.space(38)
    radius: width / 2
    color: cbArea.pressed ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18) : "transparent"
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.28)

    Text {
      anchors.centerIn: parent
      text: cb.glyph
      textFormat: Text.PlainText
      color: root.fg
      font.family: Style.font.family
      font.pixelSize: Style.font.title
      font.bold: true
    }

    MouseArea { id: cbArea; anchors.fill: parent; onClicked: cb.tapped() }
  }

  component PillButton: Rectangle {
    id: pb
    property string label: ""
    property bool filled: false
    property color tint: root.fg
    signal tapped()
    implicitWidth: pbText.implicitWidth + Style.space(22)
    implicitHeight: Style.space(38)
    radius: Style.space(6)
    color: filled
      ? (pbArea.pressed ? Qt.darker(tint, 1.2) : tint)
      : Qt.rgba(tint.r, tint.g, tint.b, pbArea.pressed ? 0.24 : 0.08)
    border.width: filled ? 0 : 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, 0.45)

    Text {
      id: pbText
      anchors.centerIn: parent
      text: pb.label
      textFormat: Text.PlainText
      color: pb.filled ? Color.background : pb.tint
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea { id: pbArea; anchors.fill: parent; onClicked: pb.tapped() }
  }

  // ---------- layout ----------

  GridLayout {
    anchors.fill: parent
    columns: root.narrow ? 1 : 2
    columnSpacing: Style.space(14)
    rowSpacing: Style.space(14)

    // ===== Sidebar (left when wide, top strip when narrow/portrait) =====
    GridLayout {
      columns: root.narrow ? 2 : 1
      columnSpacing: Style.space(12)
      rowSpacing: Style.space(14)
      Layout.fillWidth: root.narrow
      Layout.fillHeight: !root.narrow
      Layout.preferredWidth: root.narrow ? -1 : Math.round(root.width * 0.3)
      Layout.maximumWidth: root.narrow ? root.width : Math.round(root.width * 0.3)
      Layout.preferredHeight: root.narrow ? monthCard.implicitHeight : -1

      // Mini month
      Rectangle {
        id: monthCard
        Layout.fillWidth: true
        Layout.preferredHeight: monthColumn.implicitHeight + Style.space(28)
        implicitHeight: monthColumn.implicitHeight + Style.space(28)
        radius: root.cardRadius
        color: root.cardColor
        border.width: 1
        border.color: root.cardBorder

        ColumnLayout {
          id: monthColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: Style.space(14)
          spacing: Style.space(6)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Text {
              Layout.fillWidth: true
              text: (root.monthNames[root.viewMonth] + " " + root.viewYear).toUpperCase()
              textFormat: Text.PlainText
              color: root.accentText
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }
            CircleButton { glyph: "‹"; onTapped: root.prevMonth() }
            CircleButton { glyph: "›"; onTapped: root.nextMonth() }
          }

          Row {
            Layout.fillWidth: true
            Layout.topMargin: Style.space(2)
            Repeater {
              model: ["M", "T", "W", "T", "F", "S", "S"]
              delegate: Text {
                width: monthColumn.width / 7
                horizontalAlignment: Text.AlignHCenter
                text: modelData
                textFormat: Text.PlainText
                color: root.secondaryText
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }

          Column {
            Layout.fillWidth: true
            spacing: Style.space(2)

            Repeater {
              model: 6
              delegate: Item {
                id: weekRow
                readonly property int rowIndex: index
                readonly property bool isShownWeek: {
                  for (var c = 0; c < 7; c++) {
                    var cell = root.monthCells[rowIndex * 7 + c]
                    if (cell && cell.key === root.weekStartKey) return true
                  }
                  return false
                }
                width: monthColumn.width
                height: Style.space(36)

                // Band behind the week that the grid shows.
                Rectangle {
                  anchors.fill: parent
                  visible: weekRow.isShownWeek
                  radius: height / 2
                  color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.16)
                  border.width: 1
                  border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.35)
                }

                Row {
                  anchors.fill: parent
                  Repeater {
                    model: 7
                    delegate: Item {
                      readonly property var cell: root.monthCells[weekRow.rowIndex * 7 + index]
                      width: weekRow.width / 7
                      height: weekRow.height

                      Rectangle {
                        anchors.centerIn: parent
                        width: Math.min(parent.width, parent.height) - Style.space(2)
                        height: width
                        radius: width / 2
                        color: (cell && cell.isSelected) ? root.fg : "transparent"
                        border.width: (cell && cell.isToday && !cell.isSelected) ? 2 : 0
                        border.color: Color.accent
                      }

                      Text {
                        anchors.centerIn: parent
                        text: cell ? String(cell.day) : ""
                        textFormat: Text.PlainText
                        color: !cell ? root.fg
                          : (cell.isSelected ? Color.background
                            : (cell.inMonth ? root.fg : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)))
                        font.family: Style.font.family
                        font.pixelSize: Style.font.body
                        font.bold: !!(cell && (cell.isSelected || cell.isToday))
                      }

                      Rectangle {
                        visible: !!(cell && cell.eventCount > 0 && !cell.isSelected)
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Style.space(2)
                        width: Style.space(4)
                        height: width
                        radius: width / 2
                        color: (cell && cell.hasTeams) ? ThemeColors.green : Color.accent
                      }

                      MouseArea {
                        anchors.fill: parent
                        onClicked: if (cell) root.selectDate(cell.key)
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // Selected day's events
      Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: root.narrow ? monthCard.implicitHeight : -1
        radius: root.cardRadius
        color: root.cardColor
        border.width: 1
        border.color: root.cardBorder

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: Style.space(14)
          spacing: Style.space(8)

          RowLayout {
            Layout.fillWidth: true

            Text {
              Layout.fillWidth: true
              text: root.selectedKey === root.todayKey
                ? strings.t("cal.eventsToday")
                : strings.t("cal.events").arg(root.dateFromKey(root.selectedKey).toLocaleDateString(root.formatLocale, "ddd d MMM").toUpperCase())
              textFormat: Text.PlainText
              color: root.accentText
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
              elide: Text.ElideRight
            }
            Text {
              text: strings.tn("cal.eventCount", root.dayList.length).arg(I18n.formatNumber(root.dayList.length))
              textFormat: Text.PlainText
              color: root.secondaryText
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          ListView {
            id: dayListView
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            spacing: Style.space(4)
            model: root.dayList
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
              readonly property var ev: modelData
              readonly property bool past: Number(ev.endMs) <= root.nowMs
              width: dayListView.width
              height: Style.space(40)
              radius: Style.space(6)
              color: rowArea.pressed ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12) : "transparent"
              border.width: 1
              border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
              opacity: past ? 0.55 : 1

              RowLayout {
                anchors.fill: parent
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(8)

                Rectangle {
                  Layout.preferredWidth: Style.space(8)
                  Layout.preferredHeight: Style.space(8)
                  radius: width / 2
                  color: root.eventColor(ev)
                }
                Text {
                  Layout.fillWidth: true
                  text: String(ev.title || strings.t("cal.untitledEvent"))
                  textFormat: Text.PlainText
                  color: root.fg
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  font.strikeout: ev.isCancelled === true
                  elide: Text.ElideRight
                }
                Text {
                  text: root.compactRange(ev)
                  textFormat: Text.PlainText
                  color: root.secondaryText
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              MouseArea {
                id: rowArea
                anchors.fill: parent
                onClicked: if (root.calendarService) root.calendarService.showEventDetails(ev)
              }
            }

            Text {
              anchors.centerIn: parent
              visible: dayListView.count === 0
              text: strings.t("cal.noEventsOnThisDay")
              textFormat: Text.PlainText
              color: root.secondaryText
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }
          }
        }
      }
    }

    // ===== Week grid =====
    Rectangle {
      Layout.fillWidth: true
      Layout.fillHeight: true
      radius: root.cardRadius
      color: root.cardColor
      border.width: 1
      border.color: root.cardBorder

      ColumnLayout {
        id: mainColumn
        anchors.fill: parent
        anchors.margins: Style.space(14)
        spacing: Style.space(10)

        readonly property real areaWidth: Math.max(0, width - root.gutterWidth)
        readonly property real colW: Math.max(Style.space(120), (areaWidth - root.dayGap * 6) / 7)
        readonly property real daysTrackWidth: colW * 7 + root.dayGap * 6
        readonly property bool horizontalScroll: daysTrackWidth > areaWidth + 1

        // Header: title, sync state, Today, week arrows
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Text {
            Layout.fillWidth: true
            text: strings.t("cal.microsoft365Calendar").arg(root.weekTitle.toUpperCase())
            textFormat: Text.PlainText
            color: root.accentText
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
            font.bold: true
            elide: Text.ElideRight
          }

          PillButton {
            readonly property var sync: CalendarModel.syncLabel(root.calendarService ? root.calendarService.syncState : "",
                                                                 !!(root.calendarService && root.calendarService.syncing), strings.t)
            label: sync.label
            tint: sync.kind === "live" ? ThemeColors.green
              : sync.kind === "cached" ? ThemeColors.yellow
              : sync.kind === "error" ? Color.urgent
              : sync.kind === "syncing" ? Color.accent : root.secondaryText
            onTapped: if (root.calendarService) root.calendarService.refresh()
          }
          PillButton {
            label: strings.t("cal.today")
            filled: root.selectedKey !== root.todayKey
            tint: root.selectedKey !== root.todayKey ? Color.accent : root.fg
            onTapped: {
              root.selectDate(root.todayKey)
              Qt.callLater(root.autoScroll)
            }
          }
          CircleButton { glyph: "‹"; onTapped: root.selectDate(root.shiftKey(root.selectedKey, -7)) }
          CircleButton { glyph: "›"; onTapped: root.selectDate(root.shiftKey(root.selectedKey, 7)) }
        }

        // The detail of a failed sync, in one line under the header.
        Text {
          readonly property string detail: CalendarModel.syncErrorText(root.calendarService ? root.calendarService.syncState : "", strings.t)
          visible: detail !== ""
          Layout.fillWidth: true
          text: detail
          textFormat: Text.PlainText
          color: Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          elide: Text.ElideRight
        }

        // Day pills (scrolls horizontally in sync with the time grid when narrow)
        Item {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(40)

          Text {
            width: root.gutterWidth - Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            horizontalAlignment: Text.AlignRight
            text: root.tzLabel
            textFormat: Text.PlainText
            color: root.secondaryText
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Item {
            x: root.gutterWidth
            width: mainColumn.areaWidth
            height: parent.height
            clip: true

            Row {
              x: -gridFlick.contentX
              height: parent.height
              spacing: root.dayGap

              Repeater {
                model: root.weekDays
                delegate: Rectangle {
                  width: mainColumn.colW
                  height: parent.height
                  radius: Style.space(8)
                  color: modelData.isSelected ? root.fg
                    : (pillArea.pressed ? Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.14) : Color.background)
                  border.width: modelData.isToday && !modelData.isSelected ? 2 : 1
                  border.color: modelData.isToday && !modelData.isSelected ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.10)

                  Text {
                    anchors.centerIn: parent
                    text: modelData.label
                    textFormat: Text.PlainText
                    color: modelData.isSelected ? Color.background : (modelData.isToday ? Color.accent : root.fg)
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: modelData.isSelected || modelData.isToday
                  }

                  MouseArea { id: pillArea; anchors.fill: parent; onClicked: root.selectDate(modelData.key) }
                }
              }
            }
          }
        }

        // All-day strip (only when the week has all-day events): one row for
        // each event, up to 3 rows. A day with more shows 2 events and a
        // "+N more" row; tap it to list that day's events in the sidebar.
        Item {
          id: allDayStrip
          readonly property int maxRows: 3
          readonly property real rowHeight: Style.space(32)
          readonly property int rows: {
            var most = 0
            for (var d = 0; d < root.weekDays.length; d++)
              most = Math.max(most, root.allDayFor(root.weekDays[d]).length)
            return Math.min(most, maxRows)
          }
          Layout.fillWidth: true
          Layout.preferredHeight: rows * rowHeight + Math.max(0, rows - 1) * Style.space(2)
          visible: root.weekAllDay.length > 0

          Text {
            width: root.gutterWidth - Style.space(12)
            height: allDayStrip.rowHeight
            verticalAlignment: Text.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: strings.t("cal.allDay")
            textFormat: Text.PlainText
            color: root.secondaryText
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Item {
            x: root.gutterWidth
            width: mainColumn.areaWidth
            height: parent.height
            clip: true

            Row {
              x: -gridFlick.contentX
              height: parent.height
              spacing: root.dayGap

              Repeater {
                model: root.weekDays
                delegate: Column {
                  id: allDayDay
                  required property var modelData
                  readonly property var items: root.allDayFor(modelData)
                  readonly property bool overflow: items.length > allDayStrip.maxRows
                  readonly property var shown: overflow ? items.slice(0, allDayStrip.maxRows - 1) : items
                  width: mainColumn.colW
                  spacing: Style.space(2)

                  Repeater {
                    model: allDayDay.shown
                    delegate: Rectangle {
                      required property var modelData
                      width: allDayDay.width
                      height: allDayStrip.rowHeight
                      radius: Style.space(6)
                      color: root.eventColor(modelData)

                      Text {
                        anchors.fill: parent
                        anchors.leftMargin: Style.space(8)
                        anchors.rightMargin: Style.space(8)
                        verticalAlignment: Text.AlignVCenter
                        text: String(parent.modelData.title || "")
                        textFormat: Text.PlainText
                        color: Color.background
                        font.family: Style.font.family
                        font.pixelSize: Style.font.caption
                        font.bold: true
                        elide: Text.ElideRight
                      }

                      MouseArea {
                        anchors.fill: parent
                        onClicked: if (root.calendarService) root.calendarService.showEventDetails(parent.modelData)
                      }
                    }
                  }

                  Rectangle {
                    visible: allDayDay.overflow
                    width: allDayDay.width
                    height: allDayStrip.rowHeight
                    radius: Style.space(6)
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, moreArea.pressed ? 0.2 : 0.1)

                    Text {
                      anchors.centerIn: parent
                      text: strings.t("cal.more").arg(I18n.formatNumber(allDayDay.items.length - allDayDay.shown.length))
                      textFormat: Text.PlainText
                      color: root.fg
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    MouseArea {
                      id: moreArea
                      anchors.fill: parent
                      onClicked: root.selectDate(allDayDay.modelData.key)
                    }
                  }
                }
              }
            }
          }
        }

        // Time grid
        Flickable {
          id: gridFlick
          property bool autoScrolled: false
          Layout.fillWidth: true
          Layout.fillHeight: true
          clip: true
          contentWidth: root.gutterWidth + mainColumn.daysTrackWidth
          contentHeight: root.gridTopPad * 2 + 24 * root.hourHeight
          flickableDirection: mainColumn.horizontalScroll ? Flickable.AutoFlickIfNeeded : Flickable.VerticalFlick
          boundsBehavior: Flickable.StopAtBounds
          onHeightChanged: if (!autoScrolled && height > 0) root.autoScroll()

          Item {
            width: gridFlick.contentWidth
            height: gridFlick.contentHeight

            // Horizontal hour grid lines
            Repeater {
              model: 25
              delegate: Rectangle {
                x: root.gutterWidth - Style.space(6)
                y: root.gridTopPad + index * root.hourHeight
                width: parent.width - x
                height: 1
                color: root.gridLine
              }
            }

            // Half-hour lines
            Repeater {
              model: 24
              delegate: Rectangle {
                x: root.gutterWidth
                y: root.gridTopPad + (index + 0.5) * root.hourHeight
                width: parent.width - x
                height: 1
                color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.04)
              }
            }

            // Day columns with event blocks
            Row {
              x: root.gutterWidth
              height: parent.height
              spacing: root.dayGap

              Repeater {
                model: root.weekDays
                delegate: Item {
                  id: dayCol
                  readonly property var day: modelData
                  readonly property var blocks: root.layoutDay(day, root.eventsByDate)
                  width: mainColumn.colW
                  height: parent.height

                  Rectangle {
                    anchors.fill: parent
                    visible: dayCol.day.isSelected
                    radius: Style.space(6)
                    color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.035)
                  }

                  Repeater {
                    model: dayCol.blocks
                    delegate: Rectangle {
                      id: block
                      readonly property var ev: modelData.ev
                      readonly property color tint: root.eventColor(ev)
                      readonly property real slotW: dayCol.width / Math.max(1, modelData.cols)
                      readonly property var people: Array.isArray(ev.attendees) ? ev.attendees : []
                      x: modelData.col * slotW
                      y: root.gridTopPad + root.hourOf(modelData.s, dayCol.day) * root.hourHeight + 1
                      width: Math.max(Style.space(12), slotW - Style.space(4))
                      height: Math.max(Style.space(20), (root.hourOf(modelData.e, dayCol.day) - root.hourOf(modelData.s, dayCol.day)) * root.hourHeight - Style.space(2))
                      // Smaller corners on narrow or short blocks, so they stay rectangles.
                      radius: Math.min(Style.space(6), width / 4, height / 4)
                      color: blockArea.pressed ? Qt.darker(tint, 1.15) : tint
                      opacity: Number(ev.endMs) <= root.nowMs ? 0.5 : 1
                      clip: true

                      ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: block.height < Style.space(36) ? Style.space(3) : Style.space(6)
                        anchors.leftMargin: block.width < Style.space(60) ? Style.space(4) : Style.space(8)
                        anchors.rightMargin: block.width < Style.space(60) ? Style.space(2) : Style.space(6)
                        spacing: 1

                        Text {
                          Layout.fillWidth: true
                          text: String(block.ev.title || strings.t("cal.untitledEvent"))
                          textFormat: Text.PlainText
                          color: Color.background
                          font.family: Style.font.family
                          font.pixelSize: Style.font.body
                          font.bold: true
                          font.strikeout: block.ev.isCancelled === true
                          wrapMode: Text.WordWrap
                          maximumLineCount: block.height < Style.space(60) ? 1 : 3
                          elide: Text.ElideRight
                        }
                        Text {
                          Layout.fillWidth: true
                          visible: block.height >= Style.space(36)
                          text: root.compactRange(block.ev)
                          textFormat: Text.PlainText
                          color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.85)
                          font.family: Style.font.family
                          font.pixelSize: Style.font.caption
                          elide: Text.ElideRight
                        }
                        Item { Layout.fillHeight: true }

                        // Attendee initials, like avatars
                        Row {
                          visible: block.people.length > 0 && block.height >= Style.space(90)
                          spacing: -Style.space(4)
                          Repeater {
                            model: block.people.slice(0, 3)
                            delegate: Rectangle {
                              width: Style.space(20)
                              height: width
                              radius: width / 2
                              color: Color.background
                              border.width: 1
                              border.color: block.tint
                              Text {
                                anchors.centerIn: parent
                                text: root.initials(modelData.name || modelData.email)
                                textFormat: Text.PlainText
                                color: block.tint
                                font.family: Style.font.family
                                font.pixelSize: Style.font.caption
                                font.bold: true
                              }
                            }
                          }
                          Text {
                            visible: block.people.length > 3
                            leftPadding: Style.space(6)
                            anchors.verticalCenter: parent.verticalCenter
                            text: "+" + (block.people.length - 3)
                            textFormat: Text.PlainText
                            color: Color.background
                            font.family: Style.font.family
                            font.pixelSize: Style.font.caption
                            font.bold: true
                          }
                        }
                      }

                      MouseArea {
                        id: blockArea
                        anchors.fill: parent
                        onClicked: if (root.calendarService) root.calendarService.showEventDetails(block.ev)
                      }
                    }
                  }

                  // Current time line
                  Item {
                    visible: dayCol.day.isToday
                    y: root.gridTopPad + root.hourOf(root.nowMs, dayCol.day) * root.hourHeight
                    width: parent.width
                    height: 1
                    z: 10

                    Rectangle {
                      anchors.verticalCenter: parent.verticalCenter
                      width: parent.width
                      height: 2
                      color: root.nowColor
                    }
                    Rectangle {
                      anchors.verticalCenter: parent.verticalCenter
                      x: -width / 2
                      width: Style.space(8)
                      height: width
                      radius: width / 2
                      color: root.nowColor
                    }
                  }
                }
              }
            }

            // Pinned left time gutter (stays fixed during horizontal scroll)
            Item {
              x: gridFlick.contentX
              y: 0
              width: root.gutterWidth - Style.space(4)
              height: parent.height
              z: 15

              Rectangle {
                anchors.fill: parent
                visible: gridFlick.contentX > 0
                color: Color.background
              }

              Repeater {
                model: 24
                delegate: Text {
                  y: root.gridTopPad + index * root.hourHeight - height / 2
                  width: root.gutterWidth - Style.space(12)
                  horizontalAlignment: Text.AlignRight
                  text: root.hourLabel(index)
                  textFormat: Text.PlainText
                  color: root.secondaryText
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                }
              }

              // Current time label in the gutter (this week only)
              Rectangle {
                readonly property var today: {
                  for (var i = 0; i < root.weekDays.length; i++) if (root.weekDays[i].isToday) return root.weekDays[i]
                  return null
                }
                visible: !!today
                x: Style.space(4)
                y: today ? root.gridTopPad + root.hourOf(root.nowMs, today) * root.hourHeight - height / 2 : 0
                z: 16
                width: root.gutterWidth - Style.space(8)
                height: Style.space(18)
                radius: Style.space(4)
                color: root.nowColor

                Text {
                  anchors.centerIn: parent
                  text: new Date(root.nowMs).toLocaleTimeString(root.formatLocale, "h:mm AP")
                  textFormat: Text.PlainText
                  color: Color.background
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }
          }
        }
      }
    }
  }
}
