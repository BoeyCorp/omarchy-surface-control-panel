import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A one-line text field. Enter (or the Save button) submits the text.
RowLayout {
  id: root

  Translations { id: strings; directory: Qt.resolvedUrl("../../i18n") }

  property string label: ""
  property string text: ""
  property string placeholder: ""
  property string buttonText: strings.t("common.save")
  property int maximumLength: 512
  signal submitted(string text)
  signal focusReleased()

  readonly property color fg: Color.foreground
  Layout.fillWidth: true
  spacing: Style.space(8)

  function submit() {
    root.submitted(input.text)
    input.focus = false
    root.focusReleased()
  }

  Text {
    visible: root.label !== ""
    Layout.preferredWidth: Style.space(150)
    text: root.label
    textFormat: Text.PlainText
    color: root.fg
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  Rectangle {
    Layout.fillWidth: true
    Layout.preferredHeight: Style.space(38)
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
      maximumLength: root.maximumLength
      text: root.text
      color: root.fg
      selectionColor: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      onAccepted: root.submit()
      Keys.onEscapePressed: function(event) {
        text = root.text
        focus = false
        root.focusReleased()
        event.accepted = true
      }
    }

    Text {
      anchors.fill: input
      verticalAlignment: Text.AlignVCenter
      visible: input.text === "" && !input.activeFocus
      text: root.placeholder
      textFormat: Text.PlainText
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
  }

  Rectangle {
    Layout.preferredWidth: saveText.implicitWidth + Style.space(20)
    Layout.preferredHeight: Style.space(38)
    radius: Style.space(6)
    color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, saveArea.pressed ? 0.4 : 0.2)
    border.width: 1
    border.color: Color.accent

    Text {
      id: saveText
      anchors.centerIn: parent
      text: root.buttonText
      textFormat: Text.PlainText
      color: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea { id: saveArea; anchors.fill: parent; onClicked: root.submit() }
  }
}
