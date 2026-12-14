import Quickshell
import Quickshell.Hyprland
import QtQuick
import "../hyprconf"

Pill {
  id: root

  required property HyprlandMonitor monitor

  implicitWidth: wsArea.implicitWidth + 12

  readonly property var monWorkspaces: {
    const m = root.monitor;
    if (!m) return [];
    const list = [];
    for (const ws of Hyprland.workspaces.values)
      if (ws.monitor && ws.monitor.name == m.name && ws.id > 0) list.push(ws);
    list.sort((a, b) => a.id - b.id);
    return list;
  }

  // scroll on the workspaces pill cycles this monitor's workspaces
  WheelHandler {
    id: wheelHandler
    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    onWheel: event => {
      const list = root.monWorkspaces;
      if (list.length < 2) return;
      let cur = -1;
      for (let i = 0; i < list.length; i++) if (list[i].active) { cur = i; break; }
      if (cur < 0) return;
      const step = event.angleDelta.y > 0 ? -1 : 1;
      const next = list[(cur + step + list.length) % list.length];
      if (next) Hyprland.dispatch("hl.dsp.focus({ workspace = " + next.id + " })");
    }
  }

  Item {
    id: wsArea

    anchors.centerIn: parent
    implicitWidth: row.implicitWidth
    implicitHeight: row.implicitHeight

    // accent pill that slides under the active workspace chip
    property Item activeBtn: null
    // suppress the slide on the very first placement
    property bool ready: false

    Rectangle {
      id: pill
      visible: wsArea.activeBtn !== null
      x: wsArea.activeBtn ? wsArea.activeBtn.x : 0
      width: wsArea.activeBtn ? wsArea.activeBtn.width : 0
      height: parent.height
      radius: 10
      color: Theme.hover

      Behavior on x { enabled: wsArea.ready; NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
      Behavior on width { enabled: wsArea.ready; NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
    }

    Row {
      id: row
      spacing: 4

      Repeater {
        model: ScriptModel {
          values: root.monWorkspaces
        }

        Rectangle {
          id: btn

          required property var modelData
          readonly property bool isActive: modelData.active
          readonly property int winCount:
              modelData.toplevels && modelData.toplevels.values
              ? modelData.toplevels.values.length : 0

          implicitWidth: chipRow.implicitWidth + 10
          implicitHeight: label.implicitHeight + 6
          radius: 10
          color: modelData.urgent && !modelData.active
              ? Qt.alpha(Theme.live, 0.5)
              : (!modelData.active && mouse.containsMouse ? Theme.surface : "transparent")
          scale: mouse.pressed ? 0.9 : (mouse.containsMouse && !modelData.active ? 1.07 : 1)
          Behavior on color { ColorAnimation { duration: 150 } }
          Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

          onIsActiveChanged: {
            if (isActive) {
              wsArea.activeBtn = btn;
              wsArea.ready = true;
            } else if (wsArea.activeBtn === btn) {
              wsArea.activeBtn = null;
            }
          }
          Component.onCompleted: {
            if (isActive) {
              wsArea.activeBtn = btn;
              wsArea.ready = true;
            }
          }
          Component.onDestruction: {
            if (wsArea.activeBtn === btn) wsArea.activeBtn = null;
          }

          Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 4

            Text {
              id: label
              anchors.verticalCenter: parent.verticalCenter
              text: btn.modelData.name
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 12
              color: mouse.containsMouse || btn.modelData.active ? Theme.text : Theme.muted
              Behavior on color { ColorAnimation { duration: 160 } }
            }

            // subtle window-presence dots (up to 3) on occupied workspaces
            Row {
              visible: btn.winCount > 0
              anchors.verticalCenter: parent.verticalCenter
              spacing: 2

              Repeater {
                model: Math.min(3, btn.winCount)
                Rectangle {
                  width: 3
                  height: 3
                  radius: 1.5
                  color: btn.isActive ? Theme.accent : Theme.idleText
                  Behavior on color { ColorAnimation { duration: 160 } }
                }
              }
            }
          }

          MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: Hyprland.dispatch(
                "hl.dsp.focus({ workspace = " + btn.modelData.id + " })")
          }
        }
      }
    }
  }
}
