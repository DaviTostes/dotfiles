import Quickshell
import QtQuick
import "../hyprconf"

// Compact live status pills in the top bar: only visible while active
// (Screen Recording with live timer, Caffeine idle inhibitor, Do Not Disturb).
Row {
  id: root

  spacing: 6
  visible: SystemState.recording || SystemState.caffeine || Notifs.dnd

  // ----- active screen recording pill -----
  Rectangle {
    id: recPill
    visible: SystemState.recording
    anchors.verticalCenter: parent.verticalCenter
    width: recRow.implicitWidth + 14
    height: 20
    radius: 10
    color: Qt.alpha(Theme.err, recMa.containsMouse ? 0.28 : 0.16)
    border.width: 1
    border.color: Qt.alpha(Theme.err, 0.6)
    scale: recMa.pressed ? 0.94 : (recMa.containsMouse ? 1.05 : 1)
    Behavior on color { ColorAnimation { duration: 150 } }
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Row {
      id: recRow
      anchors.centerIn: parent
      spacing: 5

      Rectangle {
        anchors.verticalCenter: parent.verticalCenter
        width: 6
        height: 6
        radius: 3
        color: Theme.err

        SequentialAnimation on opacity {
          loops: Animation.Infinite
          alwaysRunToEnd: true
          running: SystemState.recording
          NumberAnimation { to: 0.2; duration: 550; easing.type: Easing.InOutSine }
          NumberAnimation { to: 1.0; duration: 550; easing.type: Easing.InOutSine }
        }
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "REC " + SystemState.recordClock
        font.family: Theme.font
        font.bold: true
        font.pixelSize: 10
        color: Theme.err
      }
    }

    MouseArea {
      id: recMa
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: SystemState.toggleRecording()
    }

    Tip {
      target: recPill
      shown: recMa.containsMouse
      text: "Screen recording active"
      subtitle: "click to stop and save"
    }
  }

  // ----- Caffeine pill -----
  Rectangle {
    id: cafPill
    visible: SystemState.caffeine
    anchors.verticalCenter: parent.verticalCenter
    width: 22
    height: 20
    radius: 6
    color: cafMa.containsMouse ? Theme.hover : Theme.surface
    border.width: 1
    border.color: Qt.alpha(Theme.accent, 0.45)
    scale: cafMa.pressed ? 0.92 : (cafMa.containsMouse ? 1.08 : 1)
    Behavior on color { ColorAnimation { duration: 150 } }
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Text {
      anchors.centerIn: parent
      text: "\uf0f4"
      font.family: Theme.font
      font.pixelSize: 11
      color: Theme.accent
    }

    MouseArea {
      id: cafMa
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: SystemState.toggleCaffeine()
    }

    Tip {
      target: cafPill
      shown: cafMa.containsMouse
      text: "Caffeine active"
      subtitle: "idle lock inhibited · click to disable"
    }
  }

  // ----- Do Not Disturb pill -----
  Rectangle {
    id: dndPill
    visible: Notifs.dnd
    anchors.verticalCenter: parent.verticalCenter
    width: 22
    height: 20
    radius: 6
    color: dndMa.containsMouse ? Theme.hover : Theme.surface
    border.width: 1
    border.color: Theme.border
    scale: dndMa.pressed ? 0.92 : (dndMa.containsMouse ? 1.08 : 1)
    Behavior on color { ColorAnimation { duration: 150 } }
    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

    Text {
      anchors.centerIn: parent
      text: "\uf1f7"
      font.family: Theme.font
      font.pixelSize: 11
      color: Theme.muted
    }

    MouseArea {
      id: dndMa
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: Notifs.dnd = false
    }

    Tip {
      target: dndPill
      shown: dndMa.containsMouse
      text: "Do Not Disturb"
      subtitle: "toasts silenced · click to disable"
    }
  }
}
