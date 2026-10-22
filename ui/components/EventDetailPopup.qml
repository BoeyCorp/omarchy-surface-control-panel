import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../theme"
import "../../model/CalendarModel.js" as CalendarModel

// Full details of one calendar event, shown over the whole panel.
// Opened by calendarService.showEventDetails(ev); tap outside the card,
// press Close, or press Escape to dismiss.
Item {
  id: root

  property var calendarService: null
  readonly property var ev: calendarService ? calendarService.detailEvent : null
  readonly property bool shown: !!ev

  readonly property color secondaryText: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
  readonly property string teamsUrl: String((ev && ev.teamsUrl) || "")
  readonly property bool isAllDay: !!(ev && ev.isAllDay === true)
  readonly property var attendees: (ev && Array.isArray(ev.attendees)) ? ev.attendees : []
  readonly property var categories: (ev && Array.isArray(ev.categories)) ? ev.categories : []
  readonly property string bodyText: String((ev && (ev.body || ev.description)) || "")
  // Rich-text versions from the script: links show their display name only.
  readonly property string bodyHtml: String((ev && ev.bodyHtml) || "")
  readonly property string locationHtml: String((ev && ev.locationHtml) || "")

  readonly property string whenText: {
    if (!ev) return ""
    var start = new Date(Number(ev.startMs))
    var day = Qt.formatDate(start, "dddd d MMMM yyyy")
    if (isAllDay) return day + " • All day"
    return day + " • " + String(ev.startText || "") + " – " + String(ev.endText || "")
  }

  readonly property string durationText: {
    if (!ev || isAllDay) return ""
    var mins = Math.round((Number(ev.endMs) - Number(ev.startMs)) / 60000)
    if (!(mins > 0)) return ""
    var h = Math.floor(mins / 60)
    var m = mins % 60
    if (h === 0) return m + " min"
    return m === 0 ? (h + " h") : (h + " h " + m + " min")
  }

  readonly property string organizerText: {
    if (!ev) return ""
    var name = String(ev.organizer || "")
    var email = String(ev.organizerEmail || "")
    if (name && email && name !== email) return name + " <" + email + ">"
    return name || email
  }

  readonly property var chips: {
    var list = []
    if (!ev) return list
    if (ev.isCancelled === true) list.push({ text: "CANCELLED", color: Color.urgent })
    var status = String(ev.status || "")
    if (status && status !== "BUSY") list.push({ text: status, color: status === "TENTATIVE" ? ThemeColors.magenta : ThemeColors.yellow })
    if (String(ev.importance || "").toLowerCase() === "high") list.push({ text: "HIGH IMPORTANCE", color: Color.urgent })
    if (ev.isRecurring === true) list.push({ text: "RECURRING", color: Color.accent })
    if (teamsUrl !== "") list.push({ text: "TEAMS", color: ThemeColors.green })
    var resp = String(ev.response || "")
    // Organizer is already shown in its own row.
    if (resp && resp !== "None" && resp !== "NotResponded" && resp !== "Organizer") list.push({ text: resp.toUpperCase(), color: Color.foreground })
    return list
  }

  function responseLabel(r) {
    var s = String(r || "")
    if (s === "Accepted") return "Accepted"
    if (s === "Declined") return "Declined"
    if (s === "TentativelyAccepted") return "Tentative"
    if (s === "Organizer") return "Organizer"
    return "No response"
  }

  // Teams join links open in the Teams app; other web and mail links open in
  // the browser or the mail app. Any other scheme (file:, javascript:, a
  // custom handler) does nothing: event bodies come from other people.
  function openLink(url) {
    var link = String(url || "").trim()
    if (link === "") return
    if (CalendarModel.isTeamsUrl(link) && link.indexOf("/l/meetup-join") !== -1 && calendarService) calendarService.joinTeamsMeeting(link)
    else if (CalendarModel.isWebUrl(link) || /^mailto:[^\s]+$/i.test(link)) Qt.openUrlExternally(link)
  }

  function close() {
    if (calendarService) calendarService.closeEventDetails()
  }

  visible: shown || fade.running
  opacity: shown ? 1 : 0

  // Escape closes the popup: take the keyboard focus while it shows.
  focus: shown
  onShownChanged: if (shown) forceActiveFocus()
  Keys.onEscapePressed: function(event) {
    root.close()
    event.accepted = true
  }
  Behavior on opacity { NumberAnimation { id: fade; duration: 120 } }

  // Scrim: blocks the panel behind and closes on tap.
  Rectangle {
    anchors.fill: parent
    color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.78)

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }
  }

  Rectangle {
    id: card
    anchors.centerIn: parent
    width: Math.min(parent.width - Style.space(48), Style.space(820))
    height: Math.min(parent.height - Style.space(48), cardColumn.implicitHeight + Style.space(40))
    radius: Math.max(Style.space(12), Style.cornerRadius)
    color: Color.background
    border.width: 1
    border.color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, 0.6)
    clip: true

    // Swallow taps on the card so they do not reach the scrim.
    MouseArea { anchors.fill: parent }

    ColumnLayout {
      id: cardColumn
      anchors.fill: parent
      anchors.margins: Style.space(20)
      spacing: Style.space(14)

      // Header: title + chips
      ColumnLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Text {
          Layout.fillWidth: true
          text: String((root.ev && root.ev.title) || "Untitled Event")
          textFormat: Text.PlainText
          color: Color.foreground
          font.family: Style.font.family
          font.pixelSize: Style.font.heading + 4
          font.bold: true
          wrapMode: Text.WordWrap
        }

        Flow {
          Layout.fillWidth: true
          visible: root.chips.length > 0
          spacing: Style.space(6)

          Repeater {
            model: root.chips
            delegate: Rectangle {
              height: Style.space(24)
              width: chipText.implicitWidth + Style.space(14)
              radius: Style.space(5)
              color: Qt.rgba(modelData.color.r, modelData.color.g, modelData.color.b, 0.16)
              border.width: 1
              border.color: modelData.color

              Text {
                id: chipText
                anchors.centerIn: parent
                text: modelData.text
                color: modelData.color
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
            }
          }
        }
      }

      Rectangle {
        Layout.fillWidth: true
        height: 1
        color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.14)
      }

      // Scrollable details
      Flickable {
        id: detailsFlick
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredHeight: detailsColumn.implicitHeight
        contentWidth: width
        contentHeight: detailsColumn.implicitHeight
        boundsBehavior: Flickable.StopAtBounds
        clip: true

        ColumnLayout {
          id: detailsColumn
          width: detailsFlick.width
          spacing: Style.space(12)

          Repeater {
            model: [
              { label: "WHEN", value: root.whenText + (root.durationText ? " (" + root.durationText + ")" : "") },
              { label: "LOCATION", value: String((root.ev && root.ev.location) || ""), rich: root.locationHtml },
              { label: "ORGANIZER", value: root.organizerText },
              { label: "CATEGORIES", value: root.categories.join(", ") }
            ]
            delegate: ColumnLayout {
              Layout.fillWidth: true
              visible: modelData.value !== ""
              spacing: 2

              Text {
                text: modelData.label
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Text {
                Layout.fillWidth: true
                text: modelData.rich ? modelData.rich : modelData.value
                textFormat: modelData.rich ? Text.StyledText : Text.PlainText
                linkColor: Color.accent
                onLinkActivated: function(link) { root.openLink(link) }
                color: Color.foreground
                font.family: Style.font.family
                font.pixelSize: Style.font.body + 1
                wrapMode: Text.WordWrap
              }
            }
          }

          // Attendees
          ColumnLayout {
            Layout.fillWidth: true
            visible: root.attendees.length > 0
            spacing: Style.space(4)

            Text {
              text: "ATTENDEES (" + root.attendees.length + ")"
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Repeater {
              model: root.attendees
              delegate: RowLayout {
                Layout.fillWidth: true
                spacing: Style.space(10)

                Text {
                  Layout.fillWidth: true
                  text: String(modelData.name || modelData.email || "")
                    + (String(modelData.type || "") === "Optional" ? "  (optional)" : "")
                  color: Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }
                Text {
                  text: root.responseLabel(modelData.response)
                  color: modelData.response === "Accepted" ? ThemeColors.green
                    : (modelData.response === "Declined" ? (Color.urgent)
                      : (modelData.response === "TentativelyAccepted" ? ThemeColors.magenta : root.secondaryText))
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }
          }

          // Description / body
          ColumnLayout {
            Layout.fillWidth: true
            spacing: 2

            Text {
              text: "DETAILS"
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            Text {
              Layout.fillWidth: true
              text: root.bodyHtml !== "" ? root.bodyHtml : (root.bodyText !== "" ? root.bodyText : "No description.")
              color: root.bodyText !== "" || root.bodyHtml !== "" ? Color.foreground : root.secondaryText
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
              textFormat: root.bodyHtml !== "" ? Text.StyledText : Text.PlainText
              linkColor: Color.accent
              onLinkActivated: function(link) { root.openLink(link) }
            }
          }
        }
      }

      // Actions
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(10)

        Repeater {
          model: {
            var list = []
            if (root.teamsUrl !== "") list.push({ label: "▶ Join Teams Meeting", act: "join", primary: true })
            list.push({ label: "Open in Outlook", act: "outlook", primary: root.teamsUrl === "" })
            list.push({ label: "Close", act: "close", primary: false })
            return list
          }
          delegate: Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: Style.space(44)
            radius: Style.space(8)
            color: modelData.primary
              ? (actionArea.pressed ? Qt.darker(Color.accent, 1.2) : Color.accent)
              : Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, actionArea.pressed ? 0.18 : 0.08)
            border.width: modelData.primary ? 0 : 1
            border.color: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.22)

            Text {
              anchors.centerIn: parent
              text: modelData.label
              color: modelData.primary ? Color.background : Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: true
            }

            MouseArea {
              id: actionArea
              anchors.fill: parent
              onClicked: {
                var ev = root.ev
                if (modelData.act === "join" && root.calendarService) root.calendarService.joinTeamsMeeting(root.teamsUrl)
                else if (modelData.act === "outlook" && root.calendarService) root.calendarService.openEvent(ev)
                root.close()
              }
            }
          }
        }
      }
    }
  }
}
