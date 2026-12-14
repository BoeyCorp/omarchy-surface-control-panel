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

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var calendarService: null
  readonly property var ev: calendarService ? calendarService.detailEvent : null
  readonly property bool shown: !!ev

  signal closed()

  readonly property var formatLocale: Qt.locale(typeof I18n !== "undefined" && I18n && I18n.formatLocale ? I18n.formatLocale : "en-US")
  readonly property color secondaryText: Qt.rgba(Color.foreground.r, Color.foreground.g, Color.foreground.b, 0.72)
  readonly property string teamsUrl: String((ev && ev.teamsUrl) || "")
  readonly property bool isAllDay: !!(ev && ev.isAllDay === true)
  readonly property var attendees: (ev && Array.isArray(ev.attendees)) ? ev.attendees : []
  readonly property var categories: (ev && Array.isArray(ev.categories)) ? ev.categories : []
  readonly property string bodyText: String((ev && (ev.body || ev.description)) || "")
  // Rich-text versions from the script, sanitized again here as defense-in-depth.
  readonly property string bodyHtml: sanitizeRichHtml(String((ev && ev.bodyHtml) || ""))
  readonly property string locationHtml: sanitizeRichHtml(String((ev && ev.locationHtml) || ""))

  function hasControlOrSpace(s) {
    return /[\x00-\x1f\x7f\s]/.test(s)
  }

  function decodeHtmlAttr(s) {
    return String(s || "")
      .replace(/&amp;/gi, "&")
      .replace(/&quot;/gi, '"')
      .replace(/&#39;|&apos;/gi, "'")
      .replace(/&lt;/gi, "<")
      .replace(/&gt;/gi, ">")
  }

  function escapeHtmlAttr(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/"/g, "&quot;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
  }

  function isSafeHref(raw) {
    var link = String(raw || "").trim()
    if (!link || hasControlOrSpace(link)) return false
    if (new RegExp('^mailto:[^\\s<>"]+$', "i").test(link)) return true
    var m = link.match(/^https?:\/\/([^\/?#]+)/i)
    if (!m) return false
    // Reject userinfo/@ authority spoofing (e.g. https://teams.microsoft.com@evil.com).
    if (m[1].indexOf("@") !== -1) return false
    return CalendarModel.isWebUrl(link)
  }

  function isSafeTeamsJoinUrl(raw) {
    var link = String(raw || "").trim()
    if (!link || hasControlOrSpace(link)) return false
    var m = link.match(/^https:\/\/([^\/?#]+)(\/|$)/i)
    if (!m) return false
    var authority = m[1]
    if (authority.indexOf("@") !== -1) return false
    var host = authority.split(":")[0].toLowerCase()
    var hosts = ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"]
    var hostOk = false
    for (var i = 0; i < hosts.length; i++) {
      if (host === hosts[i] || host.slice(-(hosts[i].length + 1)) === "." + hosts[i]) {
        hostOk = true
        break
      }
    }
    if (!hostOk) return false
    return CalendarModel.isTeamsUrl(link) && link.indexOf("/l/meetup-join") !== -1
  }

  // Defense-in-depth sanitizer for Qt StyledText: allows only safe
  // <a href="https?://...|mailto:...">, </a>, and <br>; strips every other
  // tag and rejects control chars or @-spoofed URLs.
  function sanitizeRichHtml(html) {
    var src = String(html || "").replace(/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/g, "")
    if (src === "") return ""
    var out = ""
    var re = /<[^>]*>/g
    var last = 0
    var match
    while ((match = re.exec(src)) !== null) {
      out += src.slice(last, match.index).replace(/</g, "&lt;")
      var tag = match[0]
      if (/^<br\s*\/?>$/i.test(tag)) {
        out += "<br>"
      } else if (/^<\/a\s*>$/i.test(tag)) {
        out += "</a>"
      } else {
        var hrefRe = new RegExp('^<a\\b[^>]*\\bhref\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')[^>]*>$', "i")
        var am = tag.match(hrefRe)
        if (am) {
          var href = decodeHtmlAttr(am[1] !== undefined ? am[1] : am[2]).trim()
          if (isSafeHref(href)) {
            out += '<a href="' + escapeHtmlAttr(href) + '">'
          }
        }
      }
      last = re.lastIndex
    }
    out += src.slice(last).replace(/</g, "&lt;")
    return out
  }

  readonly property string whenText: {
    if (!ev) return ""
    var start = new Date(Number(ev.startMs))
    var day = start.toLocaleDateString(root.formatLocale, "dddd d MMMM yyyy")
    if (isAllDay) return day + " • All day"
    return day + " • " + String(ev.startText || "") + " – " + String(ev.endText || "")
  }

  readonly property string durationText: {
    if (!ev || isAllDay) return ""
    var mins = Math.round((Number(ev.endMs) - Number(ev.startMs)) / 60000)
    if (!(mins > 0)) return ""
    var h = Math.floor(mins / 60)
    var m = mins % 60
    if (h === 0) return strings.t("cal.minutes").arg(m)
    return m === 0 ? strings.t("cal.hours").arg(h) : strings.t("cal.hoursMinutes").arg(h).arg(m)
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
    if (ev.isCancelled === true) list.push({ text: strings.t("event.cancelled"), color: Color.urgent })
    var status = String(ev.status || "")
    if (status && status !== "BUSY") list.push({ text: root.statusLabel(status), color: status === "TENTATIVE" ? ThemeColors.magenta : ThemeColors.yellow })
    if (String(ev.importance || "").toLowerCase() === "high") list.push({ text: strings.t("event.highImportance"), color: Color.urgent })
    if (ev.isRecurring === true) list.push({ text: strings.t("event.recurring"), color: Color.accent })
    if (teamsUrl !== "") list.push({ text: strings.t("event.teams"), color: ThemeColors.green })
    var resp = String(ev.response || "")
    // Organizer is already shown in its own row.
    if (resp && resp !== "None" && resp !== "NotResponded" && resp !== "Organizer") list.push({ text: resp.toUpperCase(), color: Color.foreground })
    return list
  }

  // An event status (BUSY, TENTATIVE, OOF, REMINDER, ...) in the panel language.
  function statusLabel(status) {
    var s = String(status || "")
    return strings.t("event.status." + s.toLowerCase(), s)
  }

  function responseLabel(r) {
    var s = String(r || "")
    if (s === "Accepted") return strings.t("event.response.accepted")
    if (s === "Declined") return strings.t("event.response.declined")
    if (s === "TentativelyAccepted") return strings.t("event.response.tentative")
    if (s === "Organizer") return strings.t("event.response.organizer")
    return strings.t("event.response.none")
  }

  // Teams join links open in the Teams app; other web and mail links open in
  // the browser or the mail app. Any other scheme (file:, javascript:, a
  // custom handler) or @-spoofed host does nothing: event bodies come from
  // other people.
  function openLink(url) {
    var link = String(url || "").trim()
    if (!isSafeHref(link)) return
    if (isSafeTeamsJoinUrl(link) && calendarService) calendarService.joinTeamsMeeting(link)
    else Qt.openUrlExternally(link)
  }

  function close() {
    if (calendarService) calendarService.closeEventDetails()
  }

  visible: shown || fade.running
  opacity: shown ? 1 : 0

  // Escape closes the popup and all keys stay trapped while it shows.
  focus: shown
  onShownChanged: {
    if (shown) forceActiveFocus()
    else root.closed()
  }
  Keys.onPressed: function(event) {
    if (!root.shown) return
    if (event.key === Qt.Key_Escape) root.close()
    event.accepted = true
  }
  Behavior on opacity {
    NumberAnimation {
      id: fade
      duration: Style.duration(root.shown ? 180 : 120)
      easing.type: Easing.OutCubic
    }
  }

  // Scrim: blocks the panel behind (taps + wheel) and closes on tap.
  Rectangle {
    anchors.fill: parent
    color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.78)

    MouseArea {
      anchors.fill: parent
      onClicked: root.close()
    }
    WheelHandler {
      acceptedDevices: PointerDevice.AllDevices
      onWheel: function(event) { event.accepted = true }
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
    scale: root.shown ? 1.0 : 0.97
    Behavior on scale {
      NumberAnimation {
        duration: Style.duration(root.shown ? 180 : 120)
        easing.type: Easing.OutCubic
      }
    }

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
          text: String((root.ev && root.ev.title) || strings.t("cal.untitledEvent"))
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
                textFormat: Text.PlainText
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
        Layout.preferredHeight: 1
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
              { label: strings.t("event.when"), value: root.durationText ? strings.t("event.whenDuration").arg(root.whenText).arg(root.durationText) : root.whenText, rich: "" },
              { label: strings.t("event.location"), value: String((root.ev && root.ev.location) || ""), rich: root.locationHtml },
              { label: strings.t("event.organizer"), value: root.organizerText, rich: "" },
              { label: strings.t("event.categories"), value: root.categories.join(", "), rich: "" }
            ]
            delegate: ColumnLayout {
              Layout.fillWidth: true
              visible: modelData.value !== "" || modelData.rich !== ""
              spacing: 2

              Text {
                text: modelData.label
                textFormat: Text.PlainText
                color: Color.accent
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.bold: true
              }
              Text {
                Layout.fillWidth: true
                text: modelData.rich !== "" ? root.sanitizeRichHtml(modelData.rich) : modelData.value
                textFormat: modelData.rich !== "" ? Text.StyledText : Text.PlainText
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
              text: strings.t("event.attendees").arg(I18n.formatNumber(root.attendees.length))
              textFormat: Text.PlainText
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
                    + (String(modelData.type || "") === "Optional" ? "  " + strings.t("event.optional") : "")
                  textFormat: Text.PlainText
                  color: Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.body
                  elide: Text.ElideRight
                }
                Text {
                  text: root.responseLabel(modelData.response)
                  textFormat: Text.PlainText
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
              text: strings.t("event.details")
              textFormat: Text.PlainText
              color: Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
            Text {
              Layout.fillWidth: true
              text: root.bodyHtml !== "" ? root.sanitizeRichHtml(root.bodyHtml) : (root.bodyText !== "" ? root.bodyText : strings.t("event.noDescription"))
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
            if (root.teamsUrl !== "") list.push({ label: strings.t("event.joinTeams"), act: "join", primary: true })
            list.push({ label: strings.t("event.openInOutlook"), act: "outlook", primary: root.teamsUrl === "" })
            list.push({ label: strings.t("event.close"), act: "close", primary: false })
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
              textFormat: Text.PlainText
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
