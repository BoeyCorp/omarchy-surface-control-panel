import QtQuick 6.11
import QtQuick.Shapes
import qs.Commons

// A vector drawing of one accessory model, in the colours of the Omarchy
// theme: the body from the foreground colour, the details from the accent.
// `art` is a key from SurfaceModel.accessoryArt (pen, slim-pen, slim-pen-2,
// dial, mouse, headphones, earbuds, keyboard, laptop-studio, laptop,
// generic). The paths use a
// 64 × 64 view box. Each art has up to five parts, one path for each role.
Item {
  id: root

  property string art: "generic"
  // False dims the drawing (the accessory is asleep or not connected).
  property bool active: true

  readonly property color fg: Color.foreground
  readonly property color accent: Color.accent || "#7aa2f7"
  readonly property var shape: drawings[art] || drawings.generic

  implicitWidth: Style.space(56)
  implicitHeight: implicitWidth
  opacity: active ? 1 : 0.5

  // body: filled and outlined. shade: a darker fill (tips, sides, keys).
  // detail: an accent fill. line: a thin highlight. stroke: a thick accent line.
  readonly property var drawings: ({
    "pen": {
      rotation: -38,
      body: "M12 28 H50 V36 H12 Z M51.6 28 H56 A4 4 0 0 1 56 36 H51.6 Z",
      shade: "M12 28.6 L7 31 V33 L12 35.4 Z M7 31.3 L4 32 L7 32.7 Z",
      detail: "M50 28 H51.6 V36 H50 Z",
      line: "M14 29.8 H48"
    },
    "slim-pen": {
      rotation: -38,
      body: "M11 27 H57 Q60 27 60 30 V34 Q60 37 57 37 H11 Z",
      shade: "M5 32 L11 29 V35 Z",
      detail: "M53 27 H55 V37 H53 Z",
      line: "M13 29.2 H51"
    },
    "slim-pen-2": {
      rotation: -38,
      body: "M16 27.5 H57 Q60 27.5 60 30.5 V33.5 Q60 36.5 57 36.5 H16 L10 33.2 V30.8 Z",
      shade: "M4 32 L10 30.8 V33.2 Z",
      detail: "M52 27.5 H53.6 V36.5 H52 Z",
      line: "M18 29.4 H50"
    },
    "dial": {
      rotation: 0,
      shade: "M10 30 V40 A22 9 0 0 0 54 40 V30 A22 9 0 0 1 10 30 Z",
      body: root.ellipse(32, 30, 22, 9),
      line: root.ellipse(32, 30, 15, 6),
      stroke: "M10.5 40.5 A22 9 0 0 0 53.5 40.5"
    },
    "mouse": {
      rotation: -28,
      body: "M26 8 H38 Q42 8 42 12 V52 Q42 56 38 56 H26 Q22 56 22 52 V12 Q22 8 26 8 Z",
      line: "M22 24 H42",
      stroke: "M32 9.5 V22"
    },
    "headphones": {
      rotation: 0,
      body: "M10 34 Q10 30 14 30 H18 V50 H14 Q10 50 10 46 Z M54 34 Q54 30 50 30 H46 V50 H50 Q54 50 54 46 Z",
      detail: "M18 36 H20 V44 H18 Z M44 36 H46 V44 H44 Z",
      stroke: "M14 30 C14 6 50 6 50 30"
    },
    "earbuds": {
      rotation: 0,
      body: root.ellipse(18, 32, 11, 11) + root.ellipse(46, 32, 11, 11),
      line: root.ellipse(18, 32, 6, 6) + root.ellipse(46, 32, 6, 6),
      detail: root.ellipse(18, 32, 1.5, 1.5) + root.ellipse(46, 32, 1.5, 1.5)
    },
    "keyboard": {
      rotation: 0,
      body: "M7 20 H57 Q60 20 60 23 V41 Q60 44 57 44 H7 Q4 44 4 41 V23 Q4 20 7 20 Z",
      shade: root.keyGrid(),
      detail: "M20 38 H44 V41 H20 Z"
    },
    // Surface Laptop Studio, from the front: the screen, the keyboard deck,
    // and the smaller base under the deck (the Studio's two-level body).
    "laptop-studio": {
      rotation: 0,
      body: "M11 10 H53 Q55 10 55 12 V40 H9 V12 Q9 10 11 10 Z M5 41 H59 L57 45 H7 Z",
      shade: "M11.5 12.5 H52.5 V37.5 H11.5 Z M13 45 H51 V48 Q51 49 50 49 H14 Q13 49 13 48 Z",
      detail: root.ellipse(32, 11.2, 0.7, 0.7),
      line: "M26 43 H38",
      stroke: "M17 31 Q25 22 32 27 T47 19"
    },
    // Another laptop: the same front view with no base.
    "laptop": {
      rotation: 0,
      body: "M11 11 H53 Q55 11 55 13 V41 H9 V13 Q9 11 11 11 Z M5 42 H59 L57 47 H7 Z",
      shade: "M11.5 13.5 H52.5 V38.5 H11.5 Z",
      line: "M26 44.5 H38"
    },
    "generic": {
      rotation: 0,
      body: root.ellipse(32, 32, 20, 20),
      stroke: "M26 25 L38 39 L32 45 V19 L38 25 L26 39"
    }
  })

  // A closed ellipse from four quarter arcs. (Two half arcs between opposite
  // points are ambiguous, and the renderer then draws a line across.)
  function ellipse(cx, cy, rx, ry) {
    var a = " A" + rx + " " + ry + " 0 0 1 "
    return "M" + (cx - rx) + " " + cy + a + cx + " " + (cy - ry) + a + (cx + rx) + " " + cy
      + a + cx + " " + (cy + ry) + a + (cx - rx) + " " + cy + " Z "
  }

  // Three rows of keys for the keyboard.
  function keyGrid() {
    var d = ""
    for (var row = 0; row < 3; row++)
      for (var col = 0; col < 10; col++) {
        var x = 8 + col * 5
        var y = 24 + row * 4.5
        d += "M" + x + " " + y + " h3.6 v3 h-3.6 Z "
      }
    return d
  }

  Shape {
    width: 64
    height: 64
    anchors.centerIn: parent
    scale: Math.min(root.width, root.height) / 64
    rotation: root.shape.rotation || 0
    preferredRendererType: Shape.CurveRenderer

    ShapePath {
      fillRule: ShapePath.WindingFill
      fillColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.12)
      strokeColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.55)
      strokeWidth: 1.2
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: root.shape.shade || "" }
    }

    ShapePath {
      fillRule: ShapePath.WindingFill
      fillColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.24)
      strokeColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.75)
      strokeWidth: 1.2
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: root.shape.body || "" }
    }

    ShapePath {
      fillRule: ShapePath.WindingFill
      fillColor: root.accent
      strokeColor: "transparent"
      PathSvg { path: root.shape.detail || "" }
    }

    ShapePath {
      fillColor: "transparent"
      strokeColor: Qt.rgba(root.fg.r, root.fg.g, root.fg.b, 0.4)
      strokeWidth: 0.9
      capStyle: ShapePath.RoundCap
      PathSvg { path: root.shape.line || "" }
    }

    ShapePath {
      fillColor: "transparent"
      strokeColor: root.accent
      strokeWidth: 2.4
      capStyle: ShapePath.RoundCap
      joinStyle: ShapePath.RoundJoin
      PathSvg { path: root.shape.stroke || "" }
    }
  }
}
