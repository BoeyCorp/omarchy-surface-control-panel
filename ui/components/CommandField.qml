import QtQuick 6.11
import QtQuick.Layouts
import qs.Commons

// A one-line text field. Enter (or the Save button) submits the text.
RowLayout {
  id: root

  property string label: ""
  property string text: ""
  property string placeholder: ""
  property string buttonText: "Save"
  signal submitted(string text)

  readonly property color fg: Color.foreground
  Layout.fillWidth: true
  spacing: Style.space(8)

  function submit() {
    root.submitted(input.text)
    input.focus = false
  }

  Text {
    visible: root.label !== ""
    Layout.preferredWidth: Style.space(150)
    text: root.label
    color: root.fg
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  Rectangle {
    Layout.fillWidth: true
    Layout.preferredHeight: Style.space(34)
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
      text: root.text
      color: root.fg
      selectionColor: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      onAccepted: root.submit()
      Keys.onEscapePressed: { text = root.text; focus = false }
    }

    Text {
      anchors.fill: input
      verticalAlignment: Text.AlignVCenter
      visible: input.text === "" && !input.activeFocus
      text: root.placeholder
      color: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.45)
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
    }
  }

  Rectangle {
    Layout.preferredWidth: saveText.implicitWidth + Style.space(20)
    Layout.preferredHeight: Style.space(34)
    radius: Style.space(6)
    color: Qt.rgba(Color.accent.r, Color.accent.g, Color.accent.b, saveArea.pressed ? 0.4 : 0.2)
    border.width: 1
    border.color: Color.accent

    Text {
      id: saveText
      anchors.centerIn: parent
      text: root.buttonText
      color: Color.accent
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    MouseArea { id: saveArea; anchors.fill: parent; onClicked: root.submit() }
  }
}
