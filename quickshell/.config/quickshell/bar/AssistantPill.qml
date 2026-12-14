import QtQuick
import "../hyprconf"

// Compact AI voice assistant pill sitting right beside the top-bar Clock.
// Idle: sleek sparkle glyph. Active: smoothly expands into a 3-bar reactive
// live waveform mirroring the Gemini Live Dynamic Island HUD.
Pill {
  id: root

  pillOpen: Assistant.open
  implicitWidth: Assistant.open ? 56 : 26
  Behavior on implicitWidth { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }

  readonly property color stateColor: {
    if (!Assistant.open) return ma.containsMouse ? Theme.text : Theme.accent;
    if (Assistant.state === "speaking") return Theme.live;
    if (Assistant.state === "thinking" || Assistant.state === "connecting") return Theme.tagColors[4];
    if (Assistant.state === "error" || Assistant.micMuted) return Theme.err;
    return Theme.accent;
  }

  // Idle Material Design triple-sparkles glyph (nf-md-creation, native in Agave Nerd Font)
  Text {
    anchors.centerIn: parent
    text: "\udb81\ude74"
    font.family: Theme.font
    font.pixelSize: 16
    color: root.stateColor
    opacity: Assistant.open ? 0 : 1
    scale: Assistant.open ? 0.5 : (ma.pressed ? 0.88 : (ma.containsMouse ? 1.14 : 1.0))
    Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
    Behavior on color { ColorAnimation { duration: 160 } }
  }

  // Active state: glowing dot + 3-bar mini reactive waveform
  Row {
    anchors.centerIn: parent
    spacing: 3
    opacity: Assistant.open ? 1 : 0
    scale: Assistant.open ? 1.0 : 0.75
    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

    Rectangle {
      anchors.verticalCenter: parent.verticalCenter
      width: 6
      height: 6
      radius: 3
      color: root.stateColor
      Behavior on color { ColorAnimation { duration: 180 } }

      SequentialAnimation on opacity {
        running: Assistant.open && (Assistant.state === "connecting" || Assistant.state === "thinking")
        loops: Animation.Infinite
        NumberAnimation { to: 0.35; duration: 480; easing.type: Easing.InOutSine }
        NumberAnimation { to: 1.0; duration: 480; easing.type: Easing.InOutSine }
      }
    }

    Item {
      anchors.verticalCenter: parent.verticalCenter
      width: 19
      height: 14

      Row {
        anchors.centerIn: parent
        spacing: 3

        Repeater {
          model: [2, 4, 6]
          delegate: Rectangle {
            required property int modelData
            anchors.verticalCenter: parent.verticalCenter
            width: 3
            radius: 1.5
            color: root.stateColor
            readonly property real lvl: (Assistant.bars && Assistant.bars.length > modelData)
                ? Number(Assistant.bars[modelData]) : 0.1
            height: Math.max(3, Math.min(14, Math.round(3 + lvl * 11)))
            Behavior on height { NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 180 } }
          }
        }
      }
    }
  }

  MouseArea {
    id: ma
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    cursorShape: Qt.PointingHandCursor
    onClicked: mouse => {
      if (mouse.button === Qt.RightButton && Assistant.open) {
        Assistant.toggleMicMute();
        return;
      }
      Assistant.toggle();
    }
    onWheel: wheel => {
      if (Assistant.open)
        Assistant.stepVolume(wheel.angleDelta.y > 0 ? 5 : -5);
    }
  }

  Tip {
    target: root
    shown: ma.containsMouse && !Assistant.open
    text: "Gemini Live"
    subtitle: "SUPER+A · falar · vol padrão " + Assistant.volume + "%"
  }
}
