import Quickshell
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import "../hyprconf"

// Center top-bar clock pill + unified Calendar & Notification Center dropdown.
Pill {
  id: root

  property bool calOpen: false
  signal toggleRequested()

  pillOpen: root.calOpen
  implicitWidth: pillRow.implicitWidth + 16

  SystemClock {
    id: clock
    precision: SystemClock.Minutes
  }

  Row {
    id: pillRow
    anchors.centerIn: parent
    spacing: 6

    Text {
      id: clockText
      anchors.verticalCenter: parent.verticalCenter
      text: Qt.formatDateTime(clock.date, "ddd dd, HH:mm")
      font.family: Theme.font
      font.bold: true
      font.pixelSize: 12
      color: root.calOpen || click.containsMouse ? Theme.text : Theme.accent
      scale: click.pressed ? 0.96 : (click.containsMouse ? 1.03 : 1)
      Behavior on color { ColorAnimation { duration: 160 } }
      Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
    }

    // subtle notification counter dot when notifications exist in history
    Rectangle {
      visible: Notifs.historyCount > 0
      anchors.verticalCenter: parent.verticalCenter
      width: 6
      height: 6
      radius: 3
      color: Notifs.dnd ? Theme.muted : Theme.accent
      Behavior on color { ColorAnimation { duration: 160 } }
    }
  }

  MouseArea {
    id: click
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    cursorShape: Qt.PointingHandCursor
    onClicked: mouse => {
      if (mouse.button === Qt.RightButton) {
        Notifs.dnd = !Notifs.dnd;
        return;
      }
      root.toggleRequested();
    }
  }

  onCalOpenChanged: {
    if (root.calOpen) hideTimer.stop();
    else hideTimer.restart();
  }

  Catcher {
    screen: root.QsWindow.window ? root.QsWindow.window.screen : null
    active: root.calOpen
    onClicked: root.calOpen = false
  }

  Timer { id: hideTimer; interval: 210 }

  // =========================================================================
  //  Calendar + Notification Center PopupWindow
  // =========================================================================
  PopupWindow {
    id: popup

    visible: root.calOpen || hideTimer.running
    color: "transparent"

    readonly property var barWin: root.QsWindow.window
    readonly property int screenW: barWin && barWin.screen ? barWin.screen.width : 1920
    readonly property int screenH: barWin && barWin.screen ? barWin.screen.height : 1080
    readonly property int barH: barWin && barWin.height > 0 ? barWin.height : 28

    implicitWidth: Math.min(544, Math.max(380, popup.screenW - 44))
    implicitHeight: Math.min(436, Math.max(320, popup.screenH - popup.barH - 24))

    onVisibleChanged: if (visible) anchor.updateAnchor()

    anchor {
      window: popup.barWin
      edges: Edges.Top
      gravity: Edges.Bottom
      onAnchoring: {
        const ww = popup.barWin && popup.barWin.width > 0
            ? popup.barWin.width : popup.screenW;
        const p = root.mapToItem(null, 0, 0);
        const cx = Math.round(p.x + root.width / 2 - popup.implicitWidth / 2);
        anchor.rect.x = Math.max(8, Math.min(cx, ww - popup.implicitWidth - 36));
        anchor.rect.y = popup.barH + 8;
        anchor.rect.width = popup.implicitWidth;
        anchor.rect.height = 1;
      }
    }

    Loader {
      anchors.fill: parent
      active: popup.visible
      sourceComponent: panelBody
    }
  }

  Component {
    id: panelBody

    Rectangle {
      id: frame

      radius: 10
      color: Theme.bg
      border.color: Theme.border
      border.width: 1
      opacity: root.calOpen ? 1 : 0
      scale: root.calOpen ? 1.0 : 0.985
      Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      transform: Translate {
        y: root.calOpen ? 0 : -8
        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      }

      RowLayout {
        anchors.fill: parent
        anchors.margins: 12
        spacing: 12

        // ===================================================================
        //  left column: notification history + DND switch
        // ===================================================================
        ColumnLayout {
          Layout.fillWidth: true
          Layout.fillHeight: true
          spacing: 8

          // header
          RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 22

            Text {
              Layout.fillWidth: true
              text: "NOTIFICATIONS" + (Notifs.historyCount > 0 ? " · " + Notifs.historyCount : "")
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 10
              font.letterSpacing: 0.7
              color: Theme.accent2
            }

            Rectangle {
              visible: Notifs.historyCount > 0
              implicitWidth: clearLabel.implicitWidth + 12
              implicitHeight: 20
              radius: 5
              color: clearMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: Theme.border
              scale: clearMa.pressed ? 0.94 : 1
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

              Text {
                id: clearLabel
                anchors.centerIn: parent
                text: "clear all"
                font.family: Theme.font
                font.pixelSize: 9
                color: clearMa.containsMouse ? Theme.text : Theme.muted
              }

              MouseArea {
                id: clearMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Notifs.clearAll()
              }
            }
          }

          // list / empty state
          Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Column {
              anchors.centerIn: parent
              spacing: 8
              visible: Notifs.historyCount === 0

              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Notifs.dnd ? "\uf1f7" : "\uf0a2"
                font.family: Theme.font
                font.pixelSize: 32
                color: Theme.idleText
              }

              Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: Notifs.dnd ? "Do Not Disturb active" : "All caught up"
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 11
                color: Theme.muted
              }
            }

            ListView {
              id: notifList
              visible: Notifs.historyCount > 0
              anchors.fill: parent
              clip: true
              spacing: 6
              model: Notifs.historyModel
              boundsBehavior: Flickable.StopAtBounds

              ScrollBar.vertical: ScrollBar {
                id: nBar
                policy: ScrollBar.AsNeeded
                width: 4
                contentItem: Rectangle {
                  implicitWidth: 4
                  radius: 2
                  color: nBar.pressed ? Theme.accent2 : Theme.border
                  opacity: nBar.active ? 0.9 : 0.45
                }
                background: Item { }
              }

              add: Transition {
                ParallelAnimation {
                  NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 180; easing.type: Easing.OutCubic }
                  NumberAnimation { property: "scale"; from: 0.96; to: 1; duration: 180; easing.type: Easing.OutCubic }
                }
              }
              remove: Transition {
                ParallelAnimation {
                  NumberAnimation { property: "opacity"; to: 0; duration: 140; easing.type: Easing.OutCubic }
                  NumberAnimation { property: "scale"; to: 0.95; duration: 140; easing.type: Easing.OutCubic }
                }
              }
              displaced: Transition {
                NumberAnimation { properties: "y"; duration: 180; easing.type: Easing.OutCubic }
              }

              delegate: Rectangle {
                id: row
                required property int nid
                required property string app
                required property string summary
                required property string body
                required property bool critical

                width: notifList.width - (nBar.visible ? 8 : 0)
                height: rowCol.implicitHeight + 14
                radius: 7
                color: rowMa.containsMouse ? Theme.hover : Theme.surface
                border.width: 1
                border.color: row.critical
                    ? Qt.alpha(Theme.err, 0.5)
                    : (rowMa.containsMouse ? Theme.accent2 : Theme.border)
                Behavior on color { ColorAnimation { duration: 150 } }
                Behavior on border.color { ColorAnimation { duration: 150 } }

                MouseArea {
                  id: rowMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: Notifs.open(row.nid)
                }

                Column {
                  id: rowCol
                  x: 9; y: 7
                  width: parent.width - 18
                  spacing: 2

                  RowLayout {
                    width: parent.width
                    spacing: 5

                    Rectangle {
                      visible: row.critical
                      Layout.preferredWidth: 5
                      Layout.preferredHeight: 5
                      Layout.alignment: Qt.AlignVCenter
                      radius: 2.5
                      color: Theme.err
                    }

                    Text {
                      Layout.fillWidth: true
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: row.app
                      font.family: Theme.font
                      font.pixelSize: 9
                      color: Theme.muted
                    }

                    // dismiss single notification
                    Text {
                      text: "\uf00d"
                      font.family: Theme.font
                      font.pixelSize: 10
                      color: delMa.containsMouse ? Theme.err : Theme.idleText
                      opacity: rowMa.containsMouse || delMa.containsMouse ? 1 : 0.45
                      Behavior on color { ColorAnimation { duration: 150 } }
                      Behavior on opacity { NumberAnimation { duration: 140 } }

                      MouseArea {
                        id: delMa
                        anchors.fill: parent
                        anchors.margins: -4
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Notifs.removeHistory(row.nid)
                      }
                    }
                  }

                  Text {
                    width: parent.width
                    visible: row.summary !== ""
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: row.summary
                    font.family: Theme.font
                    font.bold: true
                    font.pixelSize: 11
                    color: Theme.text
                  }

                  Text {
                    width: parent.width
                    visible: row.body !== ""
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: row.body
                    font.family: Theme.font
                    font.pixelSize: 10
                    color: Theme.muted
                  }
                }
              }
            }
          }

          // bottom DND toggle bar
          Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 32
            radius: 7
            color: dndMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Notifs.dnd ? Qt.alpha(Theme.accent, 0.45) : Theme.border
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on border.color { ColorAnimation { duration: 150 } }

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: 10
              anchors.rightMargin: 10
              spacing: 8

              Text {
                text: Notifs.dnd ? "\uf1f7" : "\uf0a2"
                font.family: Theme.font
                font.pixelSize: 11
                color: Notifs.dnd ? Theme.accent : Theme.muted
                Behavior on color { ColorAnimation { duration: 160 } }
              }

              Text {
                Layout.fillWidth: true
                text: "Do Not Disturb"
                font.family: Theme.font
                font.bold: Notifs.dnd
                font.pixelSize: 11
                color: Notifs.dnd ? Theme.text : Theme.muted
                Behavior on color { ColorAnimation { duration: 160 } }
              }

              Rectangle {
                Layout.preferredWidth: 34
                Layout.preferredHeight: 18
                radius: 9
                color: Notifs.dnd ? Theme.accent : Theme.bg
                border.color: Notifs.dnd ? Theme.accent : Theme.border
                border.width: 1
                Behavior on color { ColorAnimation { duration: 180 } }

                Rectangle {
                  x: Notifs.dnd ? parent.width - width - 3 : 3
                  anchors.verticalCenter: parent.verticalCenter
                  width: 12; height: 12; radius: 6
                  color: Notifs.dnd ? Theme.deep : Theme.muted
                  Behavior on x { NumberAnimation { duration: 180; easing.type: Easing.OutBack; easing.overshoot: 1.1 } }
                  Behavior on color { ColorAnimation { duration: 160 } }
                }
              }
            }

            MouseArea {
              id: dndMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Notifs.dnd = !Notifs.dnd
            }
          }
        }

        // divider
        Rectangle {
          Layout.preferredWidth: 1
          Layout.fillHeight: true
          color: Theme.border
        }

        // ===================================================================
        //  right column: date + interactive calendar
        // ===================================================================
        ColumnLayout {
          id: rightCol
          Layout.preferredWidth: 248
          Layout.minimumWidth: 248
          Layout.maximumWidth: 248
          Layout.fillHeight: true
          spacing: 8

          readonly property var base: clock.date
          property int monthOffset: 0
          readonly property var shown:
              new Date(base.getFullYear(), base.getMonth() + monthOffset, 1)
          readonly property int offset:
              (new Date(shown.getFullYear(), shown.getMonth(), 1).getDay() + 6) % 7

          function stepMonth(delta) {
            monthOffset += delta;
            calAnim.restart();
          }

          // date hero card
          Rectangle {
            Layout.fillWidth: true
            implicitHeight: 62
            radius: 8
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            RowLayout {
              anchors.fill: parent
              anchors.margins: 10
              spacing: 8

              ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                Text {
                  text: Qt.formatDate(rightCol.base, "dddd").toUpperCase()
                  font.family: Theme.font
                  font.bold: true
                  font.pixelSize: 9
                  font.letterSpacing: 0.7
                  color: Theme.accent2
                }

                Text {
                  text: Qt.formatDate(rightCol.base, "d MMMM yyyy")
                  font.family: Theme.font
                  font.bold: true
                  font.pixelSize: 15
                  color: Theme.text
                }
              }

              // quick jump back to current month
              Rectangle {
                readonly property bool away: rightCol.monthOffset !== 0
                opacity: away ? 1 : 0
                enabled: away
                Behavior on opacity { NumberAnimation { duration: 150; easing.type: Easing.OutCubic } }
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: todayLbl.implicitWidth + 12
                implicitHeight: 20
                radius: 5
                color: todayMa.containsMouse ? Theme.hover : Theme.bg
                border.width: 1
                border.color: Theme.border
                Behavior on color { ColorAnimation { duration: 150 } }

                Text {
                  id: todayLbl
                  anchors.centerIn: parent
                  text: "today"
                  font.family: Theme.font
                  font.pixelSize: 9
                  color: Theme.accent
                }

                MouseArea {
                  id: todayMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: { rightCol.monthOffset = 0; calAnim.restart(); }
                }
              }
            }
          }

          // month navigation
          RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 24

            Rectangle {
              Layout.preferredWidth: 24
              Layout.preferredHeight: 22
              radius: 5
              color: prevMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: Theme.border
              scale: prevMa.pressed ? 0.9 : 1
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: "\uf104"
                font.family: Theme.font
                font.pixelSize: 10
                color: prevMa.containsMouse ? Theme.accent : Theme.text
              }

              MouseArea {
                id: prevMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: rightCol.stepMonth(-1)
              }
            }

            Text {
              Layout.fillWidth: true
              horizontalAlignment: Text.AlignHCenter
              text: Qt.formatDate(rightCol.shown, "MMMM yyyy")
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 12
              color: Theme.accent
            }

            Rectangle {
              Layout.preferredWidth: 24
              Layout.preferredHeight: 22
              radius: 5
              color: nextMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: Theme.border
              scale: nextMa.pressed ? 0.9 : 1
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: "\uf105"
                font.family: Theme.font
                font.pixelSize: 10
                color: nextMa.containsMouse ? Theme.accent : Theme.text
              }

              MouseArea {
                id: nextMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: rightCol.stepMonth(1)
              }
            }
          }

          // calendar card
          Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: 8
            color: Theme.surface
            border.width: 1
            border.color: Theme.border

            Column {
              id: calGridWrap
              anchors.centerIn: parent
              spacing: 4

              NumberAnimation {
                id: calAnim
                target: calGridWrap
                property: "opacity"
                from: 0.45; to: 1.0; duration: 170; easing.type: Easing.OutCubic
              }

              Grid {
                columns: 7
                horizontalItemAlignment: Grid.AlignHCenter
                verticalItemAlignment: Grid.AlignVCenter

                Repeater {
                  model: ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]

                  Text {
                    required property string modelData
                    width: 32
                    height: 20
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: modelData
                    font.family: Theme.font
                    font.bold: true
                    font.pixelSize: 9
                    color: Theme.accent2
                  }
                }
              }

              Grid {
                columns: 7
                horizontalItemAlignment: Grid.AlignHCenter
                verticalItemAlignment: Grid.AlignVCenter

                Repeater {
                  model: 42

                  Item {
                    id: cell
                    required property int index

                    readonly property var date:
                        new Date(rightCol.shown.getFullYear(),
                                 rightCol.shown.getMonth(), 1 - rightCol.offset + index)
                    readonly property bool inMonth:
                        date.getMonth() === rightCol.shown.getMonth()
                    readonly property bool weekend: index % 7 >= 5
                    readonly property bool isToday:
                        date.getFullYear() === rightCol.base.getFullYear()
                        && date.getMonth() === rightCol.base.getMonth()
                        && date.getDate() === rightCol.base.getDate()

                    width: 32
                    height: 30

                    Rectangle {
                      anchors.centerIn: parent
                      width: 24; height: 24; radius: 12
                      color: cell.isToday ? Theme.accent
                           : (dayMa.containsMouse ? Theme.hover : "transparent")
                      Behavior on color { ColorAnimation { duration: 140 } }
                    }

                    Text {
                      anchors.centerIn: parent
                      text: cell.date.getDate()
                      font.family: Theme.font
                      font.bold: cell.isToday
                      font.pixelSize: 11
                      color: cell.isToday ? Theme.deep
                           : !cell.inMonth ? Theme.idleText
                           : cell.weekend ? Theme.muted
                           : Theme.text
                    }

                    MouseArea {
                      id: dayMa
                      anchors.fill: parent
                      hoverEnabled: true
                    }
                  }
                }
              }
            }
          }
        }
      }

      Shortcut {
        sequence: "Escape"
        context: Qt.ApplicationShortcut
        enabled: root.calOpen
        onActivated: root.calOpen = false
      }
    }
  }
}
