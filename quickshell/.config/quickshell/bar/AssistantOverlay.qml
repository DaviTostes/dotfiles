import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import "../hyprconf"

// Cinematic Skydive-style visual FX overlay for computer-use actions.
// 100% click-through (empty mask) and mapped ONLY while animations or the
// active AI-control border glow are playing.
//
// Effects supported via Assistant.pointerFx(fx):
//   - "glide"        : smooth cursor comet trail + glowing halo following cursor
//   - "click" / "double_click" / "right_click" / "move" : dual shockwave + spark burst
//   - "drag"         : live glowing tether line from anchor to moving cursor
//   - "scroll"       : 3 staggered animated directional chevrons
//   - "scan"         : sleek top-to-bottom screen scanline sweep
//   - "key"          : mechanical keycap combo pop at bottom-center
//   - "type"         : animated typewriter preview pill at bottom-center
PanelWindow {
  id: root

  property string targetMonitor: ""

  // --- Ambient AI-active screen frame glow ---
  property bool frameGlow: false

  // --- Glide / Drag trail layer ---
  property bool trailActive: false
  property bool trailIsDrag: false
  property real trailX1: 0
  property real trailY1: 0
  property real trailX2: 0
  property real trailY2: 0
  property real trailT: 0
  property int trailDur: 240
  property string trailLabel: ""

  // --- Impact / Click / Scroll ripple layer ---
  property bool burstActive: false
  property string burstKind: "click"
  property real burstX: 0
  property real burstY: 0
  property string burstDir: "down"
  property string burstLabel: ""
  property real burstT: 0

  // --- Screen scanline sweep layer ---
  property bool scanActive: false
  property string scanLabel: ""
  property real scanT: 0

  // --- Keycap / Typewriter HUD toast layer ---
  property bool kbdActive: false
  property bool kbdVisible: false
  property string kbdKind: "key"
  property var kbdKeys: []
  property string kbdText: ""
  property bool kbdEnter: false
  property int kbdRepeat: 1
  property real kbdTypeFrac: 0

  readonly property bool anyActive: root.trailActive
      || root.burstActive
      || root.scanActive
      || root.kbdActive
      || root.frameGlow
      || frameFadeOut.running

  readonly property var targetScreen: {
    const ss = Quickshell.screens;
    if (root.targetMonitor !== "") {
      for (let i = 0; i < ss.length; i++) {
        const sm = Hyprland.monitorFor(ss[i]);
        if (sm && sm.name === root.targetMonitor) return ss[i];
      }
    }
    const fm = Hyprland.focusedMonitor;
    if (fm) {
      for (let i = 0; i < ss.length; i++) {
        const sm = Hyprland.monitorFor(ss[i]);
        if (sm && sm.name === fm.name) return ss[i];
      }
    }
    return ss.length > 0 ? ss[0] : null;
  }

  readonly property color burstColor: {
    if (root.burstKind === "double_click") return Theme.live;
    if (root.burstKind === "right_click") return Theme.tagColors[6];
    return Theme.tagColors[4];
  }

  readonly property color trailColor: root.trailIsDrag ? Theme.tagColors[6] : Theme.tagColors[4]

  // EaseInOutCubic helper matching assistant-daemon.py's cursor glide curve
  function easeCursor(t) {
    const c = Math.max(0, Math.min(1, t));
    return c < 0.5 ? 4 * c * c * c : 1 - Math.pow(-2 * c + 2, 3) / 2;
  }

  screen: root.targetScreen
  visible: root.anyActive
  color: "transparent"
  anchors { top: true; bottom: true; left: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "quickshell-assistant-fx"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  // Always 100% click-through
  mask: Region {}

  // Frame glow linger timer (keeps subtle border lit briefly during multi-step sequences)
  Timer {
    id: frameHold
    interval: 1250
    onTriggered: {
      root.frameGlow = false;
      frameFadeOut.restart();
    }
  }
  Timer { id: frameFadeOut; interval: 260 }

  // Animations
  NumberAnimation {
    id: trailAnim
    target: root
    property: "trailT"
    from: 0
    to: 1
    duration: root.trailDur
    easing.type: Easing.Linear
    onFinished: trailFadeTimer.restart()
  }
  Timer {
    id: trailFadeTimer
    interval: 140
    onTriggered: root.trailActive = false
  }

  NumberAnimation {
    id: burstAnim
    target: root
    property: "burstT"
    from: 0
    to: 1
    duration: 580
    easing.type: Easing.OutExpo
    onFinished: root.burstActive = false
  }

  NumberAnimation {
    id: scanAnim
    target: root
    property: "scanT"
    from: 0
    to: 1
    duration: 460
    easing.type: Easing.OutCubic
    onFinished: root.scanActive = false
  }

  NumberAnimation {
    id: typeAnim
    target: root
    property: "kbdTypeFrac"
    from: 0
    to: 1
    duration: 380
    easing.type: Easing.OutCubic
  }

  Timer {
    id: kbdHold
    interval: 1250
    onTriggered: {
      root.kbdVisible = false;
      kbdHide.restart();
    }
  }
  Timer {
    id: kbdHide
    interval: 220
    onTriggered: root.kbdActive = false
  }

  Connections {
    target: Assistant
    function onPointerFx(fx) {
      if (!fx) return;
      if (fx.monitor) root.targetMonitor = String(fx.monitor);

      // Light up subtle ambient screen frame while operating UI
      frameFadeOut.stop();
      root.frameGlow = true;
      frameHold.restart();

      const kind = String(fx.kind || "click");

      if (kind === "glide" || kind === "drag") {
        trailFadeTimer.stop();
        root.trailIsDrag = (kind === "drag");
        root.trailX1 = Number(fx.x) || 0;
        root.trailY1 = Number(fx.y) || 0;
        root.trailX2 = fx.x2 !== undefined ? Number(fx.x2) : root.trailX1;
        root.trailY2 = fx.y2 !== undefined ? Number(fx.y2) : root.trailY1;
        root.trailDur = Math.max(120, Math.min(700, Number(fx.duration) || 240));
        root.trailLabel = String(fx.label || "");
        root.trailT = 0;
        root.trailActive = true;
        trailAnim.restart();
      } else if (kind === "scan") {
        root.scanLabel = String(fx.label || "Lendo tela");
        root.scanT = 0;
        root.scanActive = true;
        scanAnim.restart();
      } else if (kind === "key" || kind === "type") {
        kbdHide.stop();
        root.kbdKind = kind;
        root.kbdKeys = Array.isArray(fx.keys) ? fx.keys : [];
        root.kbdText = String(fx.text || "");
        root.kbdEnter = Boolean(fx.enter);
        root.kbdRepeat = Math.max(1, Number(fx.repeat) || 1);
        root.kbdActive = true;
        root.kbdVisible = true;
        if (kind === "type") {
          root.kbdTypeFrac = 0;
          typeAnim.restart();
        }
        kbdHold.restart();
      } else {
        // click | double_click | right_click | move | scroll
        root.burstKind = kind;
        root.burstX = Number(fx.x) || 0;
        root.burstY = Number(fx.y) || 0;
        root.burstDir = String(fx.direction || "down");
        root.burstLabel = String(fx.label || "");
        root.burstT = 0;
        root.burstActive = true;
        burstAnim.restart();
      }
    }

    function onOpenChanged() {
      if (!Assistant.open) {
        frameHold.stop();
        root.frameGlow = false;
      }
    }
  }

  // =========================================================================
  //  1. Ambient AI-Active Screen Frame Glow (inset cleanly inside bar frame)
  // =========================================================================
  Rectangle {
    anchors.fill: parent
    anchors.topMargin: 28
    anchors.rightMargin: 28
    anchors.leftMargin: 8
    anchors.bottomMargin: 8
    radius: 8
    antialiasing: true
    color: "transparent"
    border.width: 2
    border.color: Qt.alpha(Theme.tagColors[4], 0.55)
    opacity: root.frameGlow ? 1.0 : 0.0
    Behavior on opacity { NumberAnimation { duration: 240; easing.type: Easing.OutCubic } }

    // Soft inner breathing glow ring
    Rectangle {
      anchors.fill: parent
      anchors.margins: 2
      radius: 6
      antialiasing: true
      color: "transparent"
      border.width: 4
      border.color: Qt.alpha(Theme.tagColors[4], 0.14)

      SequentialAnimation on opacity {
        running: root.frameGlow
        loops: Animation.Infinite
        alwaysRunToEnd: true
        NumberAnimation { to: 0.45; duration: 750; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1.0; duration: 750; easing.type: Easing.InOutSine }
      }
    }
  }

  // =========================================================================
  //  2. Futuristic Top-to-Bottom Screen Scanline Sweep
  // =========================================================================
  Item {
    visible: root.scanActive
    anchors.fill: parent
    anchors.topMargin: 28
    anchors.rightMargin: 28
    anchors.leftMargin: 8
    anchors.bottomMargin: 8
    clip: true

    readonly property real scanY: root.scanT * height

    // Soft glowing sweep gradient trail behind the scanline
    Rectangle {
      x: 0
      y: parent.scanY - 56
      width: parent.width
      height: 56
      opacity: root.scanT < 0.85 ? 0.85 : Math.max(0, (1 - root.scanT) / 0.15)
      gradient: Gradient {
        GradientStop { position: 0.0; color: "transparent" }
        GradientStop { position: 1.0; color: Qt.alpha(Theme.tagColors[4], 0.20) }
      }
    }

    // Crisp bright leading edge line
    Rectangle {
      x: 0
      y: parent.scanY - 2
      width: parent.width
      height: 2
      color: Theme.tagColors[4]
      opacity: root.scanT < 0.85 ? 0.95 : Math.max(0, (1 - root.scanT) / 0.15)
    }

    // Small scan status pill riding near the top-right inner corner
    Rectangle {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.margins: 14
      width: scanRow.implicitWidth + 16
      height: 24
      radius: 8
      color: Theme.bg
      border.width: 1
      border.color: Qt.tint(Theme.border, Qt.alpha(Theme.tagColors[4], 0.55))
      opacity: root.scanT < 0.78 ? 0.95 : Math.max(0, (1 - root.scanT) / 0.22)

      Row {
        id: scanRow
        anchors.centerIn: parent
        spacing: 6

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: "\uf030"
          font.family: Theme.font
          font.pixelSize: 10
          color: Theme.tagColors[4]
        }
        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: root.scanLabel
          textFormat: Text.PlainText
          font.family: Theme.font
          font.pixelSize: 10
          font.bold: true
          color: Theme.text
        }
      }
    }
  }

  // =========================================================================
  //  3. Smooth Cursor Glide Comet Trail & Live Drag Tether
  // =========================================================================
  Item {
    id: trailLayer
    visible: root.trailActive
    anchors.fill: parent

    readonly property real e: root.easeCursor(root.trailT)
    readonly property real headX: root.trailX1 + (root.trailX2 - root.trailX1) * e
    readonly property real headY: root.trailY1 + (root.trailY2 - root.trailY1) * e
    readonly property real dx: headX - root.trailX1
    readonly property real dy: headY - root.trailY1
    readonly property real curDist: Math.sqrt(dx * dx + dy * dy)

    // Luminous trajectory / drag tether line
    Rectangle {
      x: root.trailX1
      y: root.trailY1 - (root.trailIsDrag ? 1.5 : 1)
      width: trailLayer.curDist
      height: root.trailIsDrag ? 3 : 2
      radius: height / 2
      color: root.trailColor
      opacity: root.trailIsDrag ? 0.80 : 0.35
      transformOrigin: Item.Left
      rotation: Math.atan2(trailLayer.dy, trailLayer.dx) * 180 / Math.PI
    }

    // Start anchor dot (stronger during drag)
    Rectangle {
      x: root.trailX1 - 4
      y: root.trailY1 - 4
      width: 8
      height: 8
      radius: 4
      antialiasing: true
      color: root.trailColor
      opacity: root.trailIsDrag ? 0.9 : 0.35
    }

    // 6 glowing comet trail orbs lagging smoothly behind the moving cursor
    Repeater {
      model: 6
      delegate: Rectangle {
        required property int index
        readonly property real lagT: Math.max(0, root.trailT - (index + 1) * 0.055)
        readonly property real le: root.easeCursor(lagT)
        readonly property real px: root.trailX1 + (root.trailX2 - root.trailX1) * le
        readonly property real py: root.trailY1 + (root.trailY2 - root.trailY1) * le
        readonly property real sz: Math.max(3, 12 - index * 1.5)
        x: px - sz / 2
        y: py - sz / 2
        width: sz
        height: sz
        radius: sz / 2
        antialiasing: true
        color: root.trailColor
        opacity: Math.max(0, 0.55 - index * 0.085)
      }
    }

    // Glowing AI Cursor Halo riding on the live pointer tip
    Rectangle {
      x: trailLayer.headX - 13
      y: trailLayer.headY - 13
      width: 26
      height: 26
      radius: 13
      antialiasing: true
      color: Qt.alpha(root.trailColor, 0.18)
      border.width: 2
      border.color: Qt.alpha(root.trailColor, 0.92)

      Rectangle {
        anchors.centerIn: parent
        width: 7
        height: 7
        radius: 3.5
        antialiasing: true
        color: Theme.text
      }
    }
  }

  // =========================================================================
  //  4. Click Shockwave Burst + Directional Scroll Chevrons
  // =========================================================================
  Item {
    visible: root.burstActive
    anchors.fill: parent

    // Outer expanding shockwave ring
    Rectangle {
      visible: root.burstKind !== "scroll"
      readonly property real d: 14 + root.burstT * 54
      x: root.burstX - d / 2
      y: root.burstY - d / 2
      width: d
      height: d
      radius: d / 2
      antialiasing: true
      color: Qt.alpha(root.burstColor, Math.max(0, 0.24 * (1 - root.burstT)))
      border.width: 2
      border.color: Qt.alpha(root.burstColor, Math.max(0, 0.95 * (1 - root.burstT)))
    }

    // Secondary ring for double-click (staggered pulse)
    Rectangle {
      visible: root.burstKind === "double_click"
      readonly property real p2: Math.max(0, (root.burstT - 0.14) / 0.86)
      readonly property real d: 10 + p2 * 44
      x: root.burstX - d / 2
      y: root.burstY - d / 2
      width: d
      height: d
      radius: d / 2
      antialiasing: true
      color: "transparent"
      border.width: 2
      border.color: Qt.alpha(root.burstColor, Math.max(0, 0.9 * (1 - p2)))
    }

    // 4 directional spark particles radiating out on click impact
    Repeater {
      model: (root.burstKind === "click" || root.burstKind === "double_click" || root.burstKind === "right_click") ? 4 : 0
      delegate: Rectangle {
        required property int index
        readonly property real ang: (index * 90 + 45) * Math.PI / 180
        readonly property real rad: 6 + root.burstT * 28
        readonly property real sz: Math.max(2, 5 * (1 - root.burstT * 0.7))
        x: root.burstX + Math.cos(ang) * rad - sz / 2
        y: root.burstY + Math.sin(ang) * rad - sz / 2
        width: sz
        height: sz
        radius: sz / 2
        antialiasing: true
        color: root.burstColor
        opacity: Math.max(0, 0.95 * (1 - root.burstT * 1.1))
      }
    }

    // Crisp center impact flash dot
    Rectangle {
      visible: root.burstKind !== "scroll"
      readonly property real d: 10 * (1 - root.burstT * 0.45)
      x: root.burstX - d / 2
      y: root.burstY - d / 2
      width: d
      height: d
      radius: d / 2
      antialiasing: true
      color: Theme.text
      opacity: Math.max(0, 1 - root.burstT * 1.25)
    }

    // 3 staggered directional scroll chevrons gliding along scroll vector
    Repeater {
      model: root.burstKind === "scroll" ? 3 : 0
      delegate: Text {
        required property int index
        readonly property real st: Math.max(0, Math.min(1, root.burstT * 1.35 - index * 0.16))
        readonly property real travel: (st - 0.35) * 42
        readonly property real dx: root.burstDir === "right" ? travel : (root.burstDir === "left" ? -travel : 0)
        readonly property real dy: root.burstDir === "down" ? travel : (root.burstDir === "up" ? -travel : 0)
        x: root.burstX + dx - width / 2
        y: root.burstY + dy - height / 2
        text: root.burstDir === "up" ? "▲"
            : (root.burstDir === "left" ? "◄"
               : (root.burstDir === "right" ? "►" : "▼"))
        font.family: Theme.font
        font.pixelSize: 13
        font.bold: true
        color: Theme.tagColors[4]
        opacity: st < 0.25 ? (st / 0.25) : Math.max(0, (1 - st) / 0.75)
      }
    }

    // Floating action label pill next to target point
    Rectangle {
      visible: root.burstLabel !== ""
      x: Math.min(root.width - width - 36, Math.max(16, root.burstX + 18))
      y: Math.min(root.height - height - 16, Math.max(36, root.burstY - 28 - root.burstT * 10))
      width: burstLbl.implicitWidth + 16
      height: 22
      radius: 7
      color: Theme.bg
      border.width: 1
      border.color: Qt.tint(Theme.border, Qt.alpha(root.burstColor, 0.6))
      opacity: root.burstT < 0.72 ? 0.96 : Math.max(0, (1 - root.burstT) / 0.28)
      scale: root.burstT < 0.18 ? (0.86 + (root.burstT / 0.18) * 0.14) : 1.0

      Text {
        id: burstLbl
        anchors.centerIn: parent
        text: root.burstLabel
        textFormat: Text.PlainText
        font.family: Theme.font
        font.pixelSize: 10
        font.bold: true
        color: Theme.text
      }
    }
  }

  // =========================================================================
  //  5. Bottom-Center Keycap Combo & Live Typewriter Toast
  // =========================================================================
  Rectangle {
    id: kbdToast
    visible: root.kbdActive
    anchors.bottom: parent.bottom
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.bottomMargin: 42

    width: Math.min(root.width - 80, kbdRow.implicitWidth + 24)
    height: 40
    radius: 11
    antialiasing: true
    color: Theme.bg
    border.width: 1
    border.color: Qt.tint(Theme.border, Qt.alpha(Theme.tagColors[4], 0.50))

    opacity: root.kbdVisible ? 1 : 0
    scale: root.kbdVisible ? 1.0 : 0.90
    transform: Translate {
      y: root.kbdVisible ? 0 : 14
      Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutExpo } }
    }
    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutBack } }

    Row {
      id: kbdRow
      anchors.centerIn: parent
      spacing: 7

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "\uf11c"
        font.family: Theme.font
        font.pixelSize: 13
        color: Theme.tagColors[4]
      }

      // Keycap combo mode (e.g. [Ctrl] + [Shift] + [T])
      Repeater {
        model: root.kbdKind === "key" ? root.kbdKeys : []
        delegate: Row {
          required property var modelData
          required property int index
          anchors.verticalCenter: parent.verticalCenter
          spacing: 6

          Text {
            visible: index > 0
            anchors.verticalCenter: parent.verticalCenter
            text: "+"
            font.family: Theme.font
            font.pixelSize: 11
            color: Theme.muted
          }

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Math.max(26, capTxt.implicitWidth + 14)
            height: 24
            radius: 6
            color: Theme.surface
            border.width: 1
            border.color: Qt.tint(Theme.border, Qt.alpha(Theme.tagColors[4], 0.45))

            Text {
              id: capTxt
              anchors.centerIn: parent
              text: String(modelData)
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 11
              font.bold: true
              color: Theme.text
            }
          }
        }
      }

      Text {
        visible: root.kbdKind === "key" && root.kbdRepeat > 1
        anchors.verticalCenter: parent.verticalCenter
        text: "×" + root.kbdRepeat
        textFormat: Text.PlainText
        font.family: Theme.font
        font.pixelSize: 11
        color: Theme.muted
      }

      // Typewriter text preview mode
      Row {
        visible: root.kbdKind === "type"
        anchors.verticalCenter: parent.verticalCenter
        spacing: 2

        Text {
          anchors.verticalCenter: parent.verticalCenter
          text: root.kbdText.slice(0, Math.max(1, Math.round(root.kbdText.length * root.kbdTypeFrac)))
          textFormat: Text.PlainText
          font.family: Theme.font
          font.pixelSize: 12
          color: Theme.text
        }

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: 2
          height: 14
          radius: 1
          color: Theme.tagColors[4]
          SequentialAnimation on opacity {
            running: root.kbdActive && root.kbdKind === "type"
            loops: Animation.Infinite
            NumberAnimation { to: 0.15; duration: 340 }
            NumberAnimation { to: 1.0; duration: 340 }
          }
        }

        Rectangle {
          visible: root.kbdEnter
          anchors.verticalCenter: parent.verticalCenter
          width: 24
          height: 20
          radius: 5
          color: Theme.surface
          border.width: 1
          border.color: Theme.border

          Text {
            anchors.centerIn: parent
            text: "↵"
            font.family: Theme.font
            font.pixelSize: 11
            color: Theme.live
          }
        }
      }
    }
  }
}
