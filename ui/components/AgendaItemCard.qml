import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../theme"

Rectangle {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var eventData: ({})
  signal openClicked(var eventData)
  signal joinClicked(string teamsUrl)
  signal deleteClicked(string eventId)

  readonly property var formatLocale: Qt.locale(typeof I18n !== "undefined" && I18n && I18n.formatLocale ? I18n.formatLocale : "en-US")
  readonly property string statusText: String((eventData && eventData.status) || "BUSY")
  readonly property string teamsUrl: String((eventData && eventData.teamsUrl) || "")
  readonly property string location: String((eventData && eventData.location) || "")
  readonly property string organizer: String((eventData && eventData.organizer) || "")
  readonly property string description: String((eventData && eventData.description) || "")
  readonly property bool isLocal: !!(eventData && eventData.source === "local")
  readonly property bool isAllDay: !!(eventData && eventData.isAllDay === true)

  readonly property string durationText: {
    if (isAllDay || !eventData) return ""
    var mins = Math.round((Number(eventData.endMs) - Number(eventData.startMs)) / 60000)
    if (!(mins > 0)) return ""
    var h = Math.floor(mins / 60)
    var m = mins % 60
    if (h === 0) return strings.t("cal.minutes").arg(m)
    return m === 0 ? strings.t("cal.hours").arg(h) : strings.t("cal.hoursMinutes").arg(h).arg(m)
  }

  readonly property string dayText: {
    var ms = Number(eventData && eventData.startMs)
    if (!(ms > 0)) return ""
    return new Date(ms).toLocaleDateString(root.formatLocale, "ddd d MMM")
  }

  readonly property color stripeColor: {
    if (statusText === "REMINDER" || isLocal) return ThemeColors.yellow
    if (statusText === "TENTATIVE") return ThemeColors.magenta
    if (teamsUrl !== "") return ThemeColors.green
    return Color.accent
  }
  readonly property color urgentColor: Color.urgent

  implicitHeight: Math.max(Style.space(64), contentRow.implicitHeight + Style.space(20))
  implicitWidth: Style.space(280)
  radius: Math.max(Style.space(6), Style.cornerRadius)
  color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, openArea.pressed ? 0.12 : 0.06)
  border.width: 1
  border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.1)

  // Tapping anywhere on the card opens the event details; the JOIN and
  // delete buttons sit above this area and keep their own actions.
  MouseArea {
    id: openArea
    anchors.fill: parent
    onClicked: root.openClicked(root.eventData)
  }

  Rectangle {
    width: Style.space(4)
    height: parent.height
    radius: Style.space(2)
    color: root.stripeColor
    anchors.left: parent.left
  }

  RowLayout {
    id: contentRow
    anchors.left: parent.left
    anchors.right: parent.right
    anchors.verticalCenter: parent.verticalCenter
    anchors.leftMargin: Style.space(12)
    anchors.rightMargin: Style.space(10)
    spacing: Style.space(10)

    // Time block: start, end, duration
    ColumnLayout {
      Layout.alignment: Qt.AlignTop
      Layout.preferredWidth: Style.space(78)
      spacing: 1

      Text {
        visible: !root.isAllDay
        text: String((root.eventData && root.eventData.startText) || "--:--")
        textFormat: Text.PlainText
        color: Color.accent
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }

      Text {
        visible: !root.isAllDay
        text: String((root.eventData && root.eventData.endText) || "")
        textFormat: Text.PlainText
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Rectangle {
        visible: root.isAllDay
        Layout.preferredHeight: Style.space(22)
        Layout.preferredWidth: allDayBadgeText.implicitWidth + Style.space(10)
        radius: Style.space(4)
        color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.2)
        border.width: 1
        border.color: Color.accent

        Text {
          id: allDayBadgeText
          anchors.centerIn: parent
          text: strings.t("agenda.allDay")
          textFormat: Text.PlainText
          color: Color.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }
    }

    // Detail block: title, meta line, location / organizer, description
    ColumnLayout {
      Layout.fillWidth: true
      Layout.alignment: Qt.AlignTop
      spacing: 2

      Text {
        Layout.fillWidth: true
        text: String((root.eventData && root.eventData.title) || strings.t("cal.untitledEvent"))
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
        elide: Text.ElideRight
      }

      Text {
        Layout.fillWidth: true
        text: {
          var parts = []
          if (root.dayText) parts.push(root.dayText)
          if (root.durationText) parts.push(root.durationText)
          if (root.statusText && root.statusText !== "BUSY") parts.push(strings.t("event.status." + root.statusText.toLowerCase(), root.statusText))
          if (root.teamsUrl !== "") parts.push("Teams")
          return parts.join(" • ")
        }
        textFormat: Text.PlainText
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Text {
        visible: root.location !== ""
        Layout.fillWidth: true
        text: "📍 " + root.location
        textFormat: Text.PlainText
        color: Color.foreground
        opacity: 0.8
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Text {
        visible: root.organizer !== ""
        Layout.fillWidth: true
        text: strings.t("agenda.organizer").arg(root.organizer)
        textFormat: Text.PlainText
        color: Color.foreground
        opacity: 0.8
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      Text {
        visible: root.description !== ""
        Layout.fillWidth: true
        text: root.description
        textFormat: Text.PlainText
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
      }
    }

    // JOIN is the most-used tap on a card: a bigger button, and a hit area
    // larger again, so a tap near its edge joins and does not open details.
    Rectangle {
      visible: root.teamsUrl !== ""
      Layout.alignment: Qt.AlignVCenter
      Layout.preferredWidth: Style.space(64)
      Layout.preferredHeight: Style.space(38)
      radius: Style.space(8)
      color: Qt.rgba(root.stripeColor.r, root.stripeColor.g, root.stripeColor.b, joinArea.pressed ? 0.4 : 0.22)
      border.width: 1
      border.color: root.stripeColor

      Text {
        anchors.centerIn: parent
        text: strings.t("agenda.join")
        textFormat: Text.PlainText
        color: Color.foreground
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      MouseArea {
        id: joinArea
        anchors.fill: parent
        anchors.margins: -Style.space(8)
        onClicked: root.joinClicked(root.teamsUrl)
      }
    }

    // Delete in two taps: the first tap asks ("Delete?"), the second tap
    // within 3 s deletes. A stray tap on a touchscreen deletes nothing.
    ConfirmActionButton {
      visible: root.isLocal
      Layout.alignment: Qt.AlignVCenter
      Layout.preferredWidth: implicitWidth
      Layout.preferredHeight: Style.space(32)
      idleText: "✕"
      armedText: strings.t("common.deleteConfirm")
      idleTint: root.urgentColor
      armedTint: root.urgentColor
      minIdleWidth: Style.space(32)
      horizontalPadding: Style.space(20)
      hitMargin: Style.space(8)
      idleFontSize: Style.font.body
      armedFontSize: Style.font.caption
      idleFillAlpha: 0.16
      armedFillAlpha: 0.28
      idleBorderAlpha: 0.4
      onConfirmed: root.deleteClicked(String((root.eventData && root.eventData.id) || ""))
    }
  }
}
