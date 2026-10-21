import QtQuick 6.11
import QtQuick.Shapes

// The bar icon: a closed Surface from the front. The lid has the four-pane
// logo cut out of it, and the thinner base shows under the lid. The paths
// use a 16 × 16 view box, the size of the bar's icon canvas.
Item {
  id: root

  property color color: "white"

  implicitWidth: 16
  implicitHeight: 16

  Shape {
    width: 16
    height: 16
    anchors.centerIn: parent
    scale: Math.min(root.width, root.height) / 16
    preferredRendererType: Shape.CurveRenderer

    // The lid. OddEvenFill makes the four logo panes into holes.
    ShapePath {
      fillRule: ShapePath.OddEvenFill
      fillColor: root.color
      strokeColor: "transparent"
      PathSvg {
        path: "M4 1.5 H12 Q14 1.5 14 3.5 V9.5 Q14 11.5 12 11.5 H4 Q2 11.5 2 9.5 V3.5 Q2 1.5 4 1.5 Z"
          + " M5.1 3.6 H7.7 V6.2 H5.1 Z M8.3 3.6 H10.9 V6.2 H8.3 Z"
          + " M5.1 6.8 H7.7 V9.4 H5.1 Z M8.3 6.8 H10.9 V9.4 H8.3 Z"
      }
    }

    // The base, a little dimmer than the lid.
    ShapePath {
      fillColor: Qt.rgba(root.color.r, root.color.g, root.color.b, 0.7)
      strokeColor: "transparent"
      PathSvg { path: "M3.5 12.6 H12.5 Q13.5 12.6 13.5 13.6 Q13.5 14.6 12.5 14.6 H3.5 Q2.5 14.6 2.5 13.6 Q2.5 12.6 3.5 12.6 Z" }
    }
  }
}
