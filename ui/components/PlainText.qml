import QtQuick 6.11
import qs.Commons

// Plain-text default for all non-rich UI labels so external/dynamic strings
// can never be parsed as HTML or trigger remote resource loads.
Text {
  textFormat: Text.PlainText
  font.family: Style.font.family
  color: Color.foreground
}
