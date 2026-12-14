import Quickshell
import Quickshell.Services.Notifications
import QtQuick
import "../hyprconf"

// Per-monitor toast stack: shows every notification currently tracked by
// the Notifs server (shared singleton), top-right, auto-expiring. Panel
// window so toasts are never clipped by the bar surface. The whole toast
// is clickable: invokes the app's default action (or dismisses when the
// app sent no actions).
//
// A PanelWindow defaults to the focused monitor rather than the bar that
// owns it, so Bar.qml binds `screen` and the two gaps below: without them
// every monitor's instance piled up on the same corner.
PanelWindow {
  id: root

  anchors { top: true; right: true }
  exclusionMode: ExclusionMode.Ignore
  color: "transparent"
  // clear of the frame's own strips (set by the bar)
  property int topGap: 34
  property int rightGap: 8
  margins { top: root.topGap; right: root.rightGap }

  visible: Notifs.pending > 0
  implicitWidth: 344
  // never let a big burst of toasts spill off the bottom of the screen
  readonly property int maxStackHeight:
      (root.screen ? root.screen.height : 1080) - root.topGap - 8
  implicitHeight: Math.min(stack.implicitHeight + 16, root.maxStackHeight)

  Item {
    anchors.fill: parent

    Column {
      id: stack
      anchors.horizontalCenter: parent.horizontalCenter
      spacing: 6

      Repeater {
        model: Notifs.toastList

        Rectangle {
          id: toast
          required property var modelData
          readonly property var n: modelData
          readonly property int nid: n.id
          readonly property bool critical: n.urgency === NotificationUrgency.Critical
          property bool wasHovered: false
          property bool entered: false

          width: 344
          height: col.implicitHeight + 16
          radius: 8
          color: Theme.bg
          border.color: critical ? Theme.err
                      : (toast.wasHovered ? Theme.accent2 : Theme.border)
          border.width: 1
          opacity: entered ? 1 : 0
          scale: entered ? 1 : 0.96
          Behavior on border.color { ColorAnimation { duration: 160 } }
          Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
          Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
          transform: Translate {
            x: toast.entered ? 0 : 22
            Behavior on x { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
          }
          Component.onCompleted: toast.entered = true

          // HoverHandler stays hovered across child buttons (close / actions)
          // and reports to the shared Notifs expiry ticker across monitors
          HoverHandler {
            id: toastHover
            onHoveredChanged: {
              if (hovered === toast.wasHovered) return;
              toast.wasHovered = hovered;
              Notifs.setToastHovered(toast.nid, hovered);
            }
          }
          Component.onDestruction: {
            if (toast.wasHovered) Notifs.setToastHovered(toast.nid, false);
          }

          MouseArea {
            id: toastMa
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            // whole toast clickable: open the default action and dismiss
            onClicked: Notifs.open(toast.nid)
          }

          Column {
            id: col
            x: 10; y: 8
            width: parent.width - 20
            spacing: 3

            Row {
              width: parent.width

              Text {
                width: parent.width - 18
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: toast.n.appName
                font.family: Theme.font
                font.pixelSize: 10
                color: Theme.muted
              }

              // dismiss-only: hides the toast without invoking the action
              Text {
                text: "\uf00d"
                font.family: Theme.font
                font.pixelSize: 12
                color: closeMa.containsMouse ? Theme.accent : Theme.muted
                Behavior on color { ColorAnimation { duration: 200 } }

                MouseArea {
                  id: closeMa
                  anchors.fill: parent
                  anchors.margins: -4
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: Notifs.hideToast(toast.n)
                }
              }
            }

            Text {
              width: parent.width
              visible: toast.n.summary !== ""
              wrapMode: Text.Wrap
              textFormat: Text.PlainText
              text: toast.n.summary
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 14
              color: Theme.text
            }

            Text {
              width: parent.width
              visible: toast.n.body !== ""
              wrapMode: Text.Wrap
              maximumLineCount: 5
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: toast.n.body
              font.family: Theme.font
              font.pixelSize: 15
              color: Theme.muted
            }

            Row {
              spacing: 5

              Repeater {
                // "Settings"-style extra actions are dropped (and the app's
                // "Activate" is the whole-toast click already); `actions` can
                // come back null-ish, hence the guard
                model: (toast.n.actions || []).filter(
                    a => a.text !== "" && a.text !== "Activate"
                        && a.text.toLowerCase() !== "settings")

                Rectangle {
                  required property var modelData
                  readonly property var action: modelData

                  width: actionLabel.implicitWidth + 12
                  height: 18
                  radius: 4
                  color: actionMa.containsMouse ? Theme.hover : Theme.surface
                  Behavior on color { ColorAnimation { duration: 200 } }
                  scale: actionMa.containsMouse ? 1.06 : 1
                  Behavior on scale { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                  Text {
                    id: actionLabel
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: parent.action.text
                    font.family: Theme.font
                    font.pixelSize: 12
                    color: Theme.text
                  }

                  MouseArea {
                    id: actionMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      parent.action.invoke();
                      Notifs.hideToast(toast.n);
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
