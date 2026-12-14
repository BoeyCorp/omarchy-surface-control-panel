import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons
import "../../model/DeckModel.js" as DeckModel

// The sheet that edits one Macro Deck tile, over the deck. open(tile) edits a
// tile; open(null) makes a new one. The deck view saves the result.
Rectangle {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property var categories: []
  // The tile being edited (a raw deck.json tile), or null for a new tile.
  property var tile: null
  readonly property bool isNew: !tile || !tile.id
  readonly property bool hasAction: !!(tile && tile.action && !(Array.isArray(tile.command) && tile.command.length))
  property bool shown: false

  property string category: "all"
  property string accent: "accent"
  property string error: ""

  signal saved(var tile)
  signal deleted(string id)
  signal moved(string id, int delta)
  signal closed()

  readonly property color fg: Color.foreground

  function open(t) {
    tile = t ? JSON.parse(JSON.stringify(t)) : null
    labelField.text = tile ? String(tile.label || "") : ""
    badgeField.text = tile ? String(tile.badge || "") : ""
    stateField.text = tile ? String(tile.state || "") : ""
    commandField.text = tile && Array.isArray(tile.command) ? DeckModel.formatCommand(tile.command) : ""
    category = tile && tile.category ? String(tile.category) : "all"
    accent = tile && tile.accent ? String(tile.accent) : "accent"
    error = ""
    deleteButton.reset()
    shown = true
    labelField.focusInput()
  }

  function close() {
    if (!shown) return
    shown = false
    deleteButton.reset()
    root.closed()
  }

  function save() {
    var label = labelField.text.trim()
    if (label === "") { error = strings.t("tile.error.label"); return }
    var argv = DeckModel.parseCommand(commandField.text)
    if (argv === null) { error = strings.t("tile.error.quote"); return }
    argv = argv.filter(function(a) { return a !== "" })
    if (argv.length === 0 && !hasAction) { error = strings.t("tile.error.command"); return }
    var out = {
      label: label,
      badge: badgeField.text.trim() || "ACT",
      state: stateField.text.trim() || "Tap",
      category: category,
      accent: accent
    }
    if (tile && tile.id) out.id = tile.id
    if (argv.length > 0) out.command = argv
    saved(out)
    close()
  }

  visible: shown
  color: Qt.rgba(Color.background.r, Color.background.g, Color.background.b, 0.72)
  focus: shown
  onShownChanged: if (shown) forceActiveFocus()
  Keys.onPressed: function(event) {
    if (event.key === Qt.Key_Escape) root.close()
    // Block all shortcut keys (including 1-5) while the modal is open.
    event.accepted = true
  }

  // A tap on the dim area closes the sheet; wheel events stay blocked.
  MouseArea { anchors.fill: parent; onClicked: root.close() }
  WheelHandler {
    acceptedDevices: PointerDevice.AllDevices
    onWheel: function(event) { event.accepted = true }
  }

  component Field: ColumnLayout {
    id: field
    property string label: ""
    property string placeholder: ""
    property alias text: input.text
    property bool mono: false
    property int maximumLength: 120
    function focusInput() { input.forceActiveFocus() }
    Layout.fillWidth: true
    spacing: Style.space(4)

    Text {
      text: field.label
      textFormat: Text.PlainText
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.72)
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: Style.space(42)
      radius: Style.space(6)
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.06)
      border.width: 1
      border.color: input.activeFocus ? Color.accent : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.18)

      TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        maximumLength: field.maximumLength
        color: root.fg
        selectionColor: Color.accent
        font.family: field.mono ? "monospace" : Style.font.family
        font.pixelSize: Style.font.body
        onAccepted: root.save()
        Keys.onEscapePressed: function(event) {
          root.close()
          event.accepted = true
        }
      }
      Text {
        anchors.fill: input
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && !input.activeFocus
        text: field.placeholder
        textFormat: Text.PlainText
        color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideRight
      }
    }
  }

  component SheetButton: Rectangle {
    id: btn
    property string text: ""
    property color tint: root.fg
    property bool primary: false
    signal clicked()
    Layout.preferredHeight: Style.space(44)
    Layout.preferredWidth: Math.max(Style.space(64), btnText.implicitWidth + Style.space(28))
    radius: Style.space(8)
    opacity: enabled ? 1 : 0.4
    color: Qt.rgba(tint.r, tint.g, tint.b, btnArea.pressed ? 0.35 : (primary ? 0.24 : 0.08))
    border.width: 1
    border.color: Qt.rgba(tint.r, tint.g, tint.b, primary ? 1 : 0.35)
    Text {
      id: btnText
      anchors.centerIn: parent
      text: btn.text
      textFormat: Text.PlainText
      color: btn.tint
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
    }
    MouseArea { id: btnArea; anchors.fill: parent; onClicked: btn.clicked() }
  }

  Rectangle {
    id: card
    anchors.centerIn: parent
    width: Math.min(parent.width - Style.space(40), Style.space(620))
    height: Math.min(parent.height - Style.space(40), content.implicitHeight + Style.space(40))
    radius: Math.max(Style.space(12), Style.cornerRadius)
    color: Color.background
    border.width: 1
    border.color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.2)

    // Keep taps on the card away from the dim area.
    MouseArea { anchors.fill: parent }

    Flickable {
      anchors.fill: parent
      anchors.margins: Style.space(20)
      contentHeight: content.implicitHeight
      boundsBehavior: Flickable.StopAtBounds
      clip: true

      ColumnLayout {
        id: content
        width: parent.width
        spacing: Style.space(12)

        Text {
          text: root.isNew ? strings.t("tile.newTile") : strings.t("tile.editTile")
          textFormat: Text.PlainText
          color: root.fg
          font.family: Style.font.family
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Field { id: labelField; label: strings.t("tile.label"); placeholder: strings.t("tile.labelPlaceholder"); maximumLength: 120 }
        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(12)
          Field { id: badgeField; label: strings.t("tile.badgeTopLeft"); placeholder: strings.t("tile.badgePlaceholder"); maximumLength: 32 }
          Field { id: stateField; label: strings.t("tile.subtitleTopRight"); placeholder: strings.t("tile.subtitlePlaceholder"); maximumLength: 48 }
        }
        Field {
          id: commandField
          label: root.hasAction
            ? strings.t("tile.commandEmptyKeepsTheBuilt").arg(root.tile.action)
            : strings.t("tile.commandRunsWithNoShell")
          placeholder: root.hasAction ? "" : "omarchy-launch-browser"
          mono: true
          maximumLength: 512
        }

        ChoiceChips {
          Layout.fillWidth: true
          label: strings.t("tile.category")
          options: root.categories.map(function(c) { return { value: String(c.id), label: c.id === "all" ? strings.t("tile.none") : String(c.label) } })
          value: root.category
          onChosen: function(v) { root.category = v }
        }
        ChoiceChips {
          Layout.fillWidth: true
          label: strings.t("tile.colour")
          options: [
            { value: "accent", label: strings.t("tile.accent") }, { value: "green", label: strings.t("tile.green") },
            { value: "amber", label: strings.t("tile.amber") }, { value: "teal", label: strings.t("tile.teal") },
            { value: "purple", label: strings.t("tile.purple") }, { value: "urgent", label: strings.t("tile.red") }
          ]
          value: root.accent
          onChosen: function(v) { root.accent = v }
        }

        Text {
          visible: root.error !== ""
          Layout.fillWidth: true
          text: root.error
          textFormat: Text.PlainText
          color: Color.urgent
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          wrapMode: Text.WordWrap
        }

        RowLayout {
          Layout.fillWidth: true
          Layout.topMargin: Style.space(6)
          spacing: Style.space(8)

          SheetButton {
            visible: !root.isNew
            text: "◀"
            onClicked: root.moved(root.tile.id, -1)
          }
          SheetButton {
            visible: !root.isNew
            text: "▶"
            onClicked: root.moved(root.tile.id, 1)
          }
          // Delete in two taps, as on the calendar cards.
          ConfirmActionButton {
            id: deleteButton
            visible: !root.isNew
            Layout.preferredHeight: Style.space(44)
            Layout.preferredWidth: implicitWidth
            radius: Style.space(8)
            idleText: strings.t("common.delete")
            armedText: strings.t("common.deleteConfirm")
            idleTint: Color.urgent
            armedTint: Color.urgent
            horizontalPadding: Style.space(28)
            minIdleWidth: Style.space(64)
            minArmedWidth: Style.space(76)
            idleFontSize: Style.font.body
            armedFontSize: Style.font.body
            onConfirmed: { root.deleted(root.tile.id); root.close() }
          }
          Item { Layout.fillWidth: true }
          SheetButton { text: strings.t("common.cancel"); onClicked: root.close() }
          SheetButton { text: strings.t("common.save"); tint: Color.accent; primary: true; onClicked: root.save() }
        }
      }
    }
  }
}
