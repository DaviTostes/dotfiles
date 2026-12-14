import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import "../hyprconf"

// Dynamic Island floating HUD for the Gemini 4 Live voice assistant.
// Anchored top-center below the bar on the focused monitor.
// Clicking outside minimizes it into a compact floating pill without stopping
// the session; the stop button ends the session completely.
PanelWindow {
  id: root

  property bool volDrawerOpen: false

  readonly property var focusedScreen: {
    const m = Hyprland.focusedMonitor;
    if (!m) return null;
    const ss = Quickshell.screens;
    for (let i = 0; i < ss.length; i++) {
      const sm = Hyprland.monitorFor(ss[i]);
      if (sm && sm.name === m.name) return ss[i];
    }
    return null;
  }

  screen: root.focusedScreen
  visible: Assistant.open || hideTimer.running
  color: "transparent"

  anchors { top: true }
  margins { top: 34 }
  implicitWidth: 560
  implicitHeight: 450
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "quickshell-assistant"
  // Constant OnDemand: never steals focus from active windows, allows clicking
  // into the API key input / Escape when focused, and unmaps cleanly when hidden.
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

  // Click-through everywhere outside the morphing Dynamic Island rectangle
  mask: Region { item: island }

  // Click-outside shield: only active while expanded, minimizes instead of
  // stopping so the assistant keeps running in its compact floating pill.
  Catcher {
    screen: root.focusedScreen
    active: Assistant.open && !Assistant.minimized
    onClicked: Assistant.minimize()
  }

  Connections {
    target: Assistant
    function onOpenChanged() {
      if (Assistant.open) {
        hideTimer.stop();
      } else {
        root.volDrawerOpen = false;
        hideTimer.restart();
      }
    }
    function onMinimizedChanged() {
      if (Assistant.minimized) root.volDrawerOpen = false;
    }
  }

  Timer { id: hideTimer; interval: 240 }

  readonly property bool hasContent: Assistant.userText !== ""
      || Assistant.aiText !== ""
      || Assistant.activeTool !== null
      || Assistant.sources.length > 0
      || Assistant.errorMsg !== ""
      || Assistant.needKey
      || root.volDrawerOpen

  readonly property color stateColor: {
    if (Assistant.state === "speaking") return Theme.live;
    if (Assistant.state === "thinking" || Assistant.state === "connecting") return Theme.tagColors[4];
    if (Assistant.state === "error") return Theme.err;
    if (Assistant.micMuted) return Theme.err;
    return Theme.accent;
  }

  readonly property real activeLevel: Assistant.state === "speaking"
      ? Assistant.aiLevel : (Assistant.micMuted ? 0 : Assistant.micLevel)

  readonly property string statusLabel: {
    if (Assistant.needKey && Assistant.errorMsg === "") return "Configurar API Key";
    if (Assistant.state === "error") return "Erro na conexão";
    if (Assistant.state === "connecting") return "Conectando…";
    if (Assistant.state === "thinking") return "Pensando…";
    if (Assistant.state === "speaking") return "Falando…";
    if (Assistant.micMuted) return "Microfone mudo";
    return "Ouvindo…";
  }

  readonly property string miniStatusLabel: {
    if (Assistant.state === "error") return "Erro";
    if (Assistant.state === "connecting") return "Conect…";
    if (Assistant.state === "thinking") return "Pensando";
    if (Assistant.state === "speaking") return "Falando";
    if (Assistant.micMuted) return "Mudo";
    return "Ouvindo";
  }

  function volumeIcon(vol) {
    if (vol <= 0) return "\uf026";
    if (vol < 50) return "\uf027";
    return "\uf028";
  }

  function toolIcon(name) {
    if (name === "run_shell") return "\uf120";
    if (name === "open_url") return "\uf0ac";
    if (name === "launch_app") return "\uf135";
    if (name === "control_audio") return "\uf028";
    if (name === "clipboard") return "\uf0c5";
    if (name === "control_hyprland") return "\uf2d2";
    if (name === "capture_screen") return "\uf030";
    return "\uf013";
  }

  function openSourceUrl(url) {
    if (!url || !/^https?:\/\//.test(url)) return;
    Quickshell.execDetached(["xdg-open", url]);
  }

  // =========================================================================
  //  Morphing Dynamic Island container
  // =========================================================================
  Rectangle {
    id: island

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.topMargin: 4

    width: Assistant.minimized ? 236 : (root.hasContent ? 520 : 452)
    height: Assistant.minimized
        ? 40
        : Math.min(436, Math.max(58, bodyCol.implicitHeight + 22))
    radius: Assistant.minimized ? 20 : (root.hasContent ? 16 : 24)
    color: Theme.bg
    border.width: 1
    border.color: Qt.alpha(root.stateColor, Assistant.open ? 0.38 : 0.12)
    clip: true

    focus: Assistant.open && !Assistant.needKey
    Keys.onEscapePressed: {
      if (!Assistant.minimized) Assistant.minimize();
      else Assistant.closeSession();
    }
    Keys.onSpacePressed: event => {
      if (Assistant.state === "speaking") {
        Assistant.interrupt();
        event.accepted = true;
      }
    }

    opacity: Assistant.open ? 1 : 0
    scale: Assistant.open ? 1.0 : 0.93
    transform: Translate {
      y: Assistant.open ? 0 : -16
      Behavior on y { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    }

    Behavior on width { NumberAnimation { duration: 230; easing.type: Easing.OutCubic } }
    Behavior on height { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
    Behavior on radius { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
    Behavior on border.color { ColorAnimation { duration: 200 } }

    // =======================================================================
    //  MINIMIZED / REDUCED PILL MODE (keeps running; click body to expand)
    // =======================================================================
    RowLayout {
      id: miniRow
      visible: Assistant.minimized
      anchors.fill: parent
      anchors.leftMargin: 9
      anchors.rightMargin: 8
      spacing: 7

      // Clickable restore area + wheel volume adjust
      Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        MouseArea {
          id: restoreMa
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Assistant.restore()
          onWheel: wheel => Assistant.stepVolume(wheel.angleDelta.y > 0 ? 5 : -5)
        }

        RowLayout {
          anchors.fill: parent
          spacing: 7

          // Mini reactive orb
          Item {
            Layout.preferredWidth: 22
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter

            Rectangle {
              anchors.centerIn: parent
              width: 22
              height: 22
              radius: 11
              color: Qt.alpha(root.stateColor, 0.16 + root.activeLevel * 0.18)
              border.width: 1
              border.color: Qt.alpha(root.stateColor, 0.55)
              scale: 0.90 + root.activeLevel * 0.18
              Behavior on scale { NumberAnimation { duration: 85; easing.type: Easing.OutCubic } }
              Behavior on color { ColorAnimation { duration: 160 } }

              Text {
                anchors.centerIn: parent
                text: Assistant.micMuted ? "\uf131" : "\udb81\ude74"
                font.family: Theme.font
                font.pixelSize: Assistant.micMuted ? 10 : 12
                color: root.stateColor
                Behavior on color { ColorAnimation { duration: 160 } }
              }
            }
          }

          // 5-bar mini live waveform
          Row {
            Layout.alignment: Qt.AlignVCenter
            spacing: 2

            Repeater {
              model: [1, 3, 4, 5, 7]
              delegate: Rectangle {
                required property int modelData
                anchors.verticalCenter: parent.verticalCenter
                width: 2.5
                radius: 1.25
                readonly property real lvl: (Assistant.bars && Assistant.bars.length > modelData)
                    ? Number(Assistant.bars[modelData]) : 0.08
                height: Math.max(3, Math.min(16, Math.round(3 + lvl * 13)))
                color: Qt.alpha(root.stateColor, 0.6 + lvl * 0.4)
                Behavior on height { NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 160 } }
              }
            }
          }

          // Compact status (brightens on hover to hint expand)
          Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: root.miniStatusLabel
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            font.bold: true
            color: restoreMa.containsMouse ? Theme.text : Theme.accent
            elide: Text.ElideRight
            Behavior on color { ColorAnimation { duration: 140 } }
          }
        }
      }

      // Quick mic mute button in reduced mode
      Rectangle {
        Layout.preferredWidth: 24
        Layout.preferredHeight: 24
        Layout.alignment: Qt.AlignVCenter
        radius: 12
        color: Assistant.micMuted
            ? Qt.alpha(Theme.err, 0.22)
            : (miniMuteMa.containsMouse ? Theme.hover : Theme.surface)
        border.width: 1
        border.color: Assistant.micMuted ? Qt.alpha(Theme.err, 0.55) : Theme.border
        scale: miniMuteMa.pressed ? 0.92 : (miniMuteMa.containsMouse ? 1.06 : 1.0)
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        Text {
          anchors.centerIn: parent
          text: Assistant.micMuted ? "\uf131" : "\uf130"
          font.family: Theme.font
          font.pixelSize: 10
          color: Assistant.micMuted ? Theme.err : Theme.accent
        }

        MouseArea {
          id: miniMuteMa
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Assistant.toggleMicMute()
        }
      }

      // Stop permanently button
      Rectangle {
        Layout.preferredWidth: 24
        Layout.preferredHeight: 24
        Layout.alignment: Qt.AlignVCenter
        radius: 12
        color: miniStopMa.containsMouse ? Qt.alpha(Theme.err, 0.24) : Theme.surface
        border.width: 1
        border.color: miniStopMa.containsMouse ? Qt.alpha(Theme.err, 0.65) : Theme.border
        scale: miniStopMa.pressed ? 0.92 : (miniStopMa.containsMouse ? 1.06 : 1.0)
        Behavior on color { ColorAnimation { duration: 140 } }
        Behavior on border.color { ColorAnimation { duration: 140 } }
        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        Text {
          anchors.centerIn: parent
          text: "\uf04d"
          font.family: Theme.font
          font.pixelSize: 9
          color: miniStopMa.containsMouse ? Theme.err : Theme.muted
          Behavior on color { ColorAnimation { duration: 140 } }
        }

        MouseArea {
          id: miniStopMa
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: Assistant.closeSession()
        }
      }
    }

    // =======================================================================
    //  EXPANDED DYNAMIC ISLAND VIEW
    // =======================================================================
    ColumnLayout {
      id: bodyCol
      visible: !Assistant.minimized
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.topMargin: 11
      anchors.leftMargin: 14
      anchors.rightMargin: 14
      spacing: 10

      // ---------------------------------------------------------------------
      //  Header: Reactive Orb + 9-bar live waveform + status + quick controls
      // ---------------------------------------------------------------------
      RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.minimumHeight: 36
        Layout.preferredHeight: 36
        Layout.maximumHeight: 36
        spacing: 9

        // Reactive AI Orb (click while speaking interrupts playback)
        Item {
          Layout.preferredWidth: 34
          Layout.preferredHeight: 34
          Layout.alignment: Qt.AlignVCenter

          Rectangle {
            anchors.centerIn: parent
            width: 34
            height: 34
            radius: 17
            color: Qt.alpha(root.stateColor, 0.10 + root.activeLevel * 0.14)
            border.width: 1
            border.color: Qt.alpha(root.stateColor, 0.25 + root.activeLevel * 0.45)
            scale: 0.90 + root.activeLevel * 0.22
            Behavior on scale { NumberAnimation { duration: 85; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 180 } }
            Behavior on border.color { ColorAnimation { duration: 180 } }
          }

          Item {
            anchors.centerIn: parent
            width: 30
            height: 30
            opacity: (Assistant.state === "connecting" || Assistant.state === "thinking") ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 160 } }

            RotationAnimator on rotation {
              from: 0
              to: 360
              duration: 1100
              loops: Animation.Infinite
              running: Assistant.open && !Assistant.minimized
                  && (Assistant.state === "connecting" || Assistant.state === "thinking")
            }

            Rectangle {
              anchors.top: parent.top
              anchors.horizontalCenter: parent.horizontalCenter
              width: 4
              height: 4
              radius: 2
              color: root.stateColor
            }
            Rectangle {
              anchors.bottom: parent.bottom
              anchors.horizontalCenter: parent.horizontalCenter
              width: 3
              height: 3
              radius: 1.5
              color: Qt.alpha(root.stateColor, 0.55)
            }
          }

          Rectangle {
            anchors.centerIn: parent
            width: 22
            height: 22
            radius: 11
            color: Qt.alpha(root.stateColor, 0.22)
            border.width: 1
            border.color: Qt.alpha(root.stateColor, 0.65)
            scale: 0.94 + root.activeLevel * 0.14
            Behavior on scale { NumberAnimation { duration: 80; easing.type: Easing.OutCubic } }
            Behavior on color { ColorAnimation { duration: 180 } }
            Behavior on border.color { ColorAnimation { duration: 180 } }

            Text {
              anchors.centerIn: parent
              text: Assistant.state === "error" ? "!"
                  : (Assistant.micMuted ? "\uf131" : "\udb81\ude74")
              font.family: Theme.font
              font.pixelSize: Assistant.state === "error" || Assistant.micMuted ? 11 : 14
              font.bold: Assistant.state === "error"
              color: root.stateColor
              Behavior on color { ColorAnimation { duration: 180 } }
            }
          }

          MouseArea {
            anchors.fill: parent
            cursorShape: Assistant.state === "speaking" ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
              if (Assistant.state === "speaking") Assistant.interrupt();
            }
          }
        }

        // 9-bar real-time audio visualizer
        Item {
          Layout.preferredWidth: 48
          Layout.preferredHeight: 26
          Layout.alignment: Qt.AlignVCenter

          Row {
            anchors.centerIn: parent
            spacing: 2.5

            Repeater {
              model: 9
              delegate: Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: 3
                radius: 1.5
                readonly property real lvl: (Assistant.bars && Assistant.bars.length > index)
                    ? Number(Assistant.bars[index]) : 0.08
                height: Math.max(3, Math.min(24, Math.round(3 + lvl * 21)))
                color: Qt.alpha(root.stateColor, 0.55 + lvl * 0.45)
                Behavior on height { NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 160 } }
              }
            }
          }
        }

        // State label
        Text {
          Layout.fillWidth: true
          Layout.alignment: Qt.AlignVCenter
          text: root.statusLabel
          textFormat: Text.PlainText
          font.family: Theme.font
          font.pixelSize: 12
          font.bold: true
          color: Assistant.state === "error" ? Theme.err : Theme.text
          elide: Text.ElideRight
          Behavior on color { ColorAnimation { duration: 160 } }
        }

        // Compact action chips
        Row {
          Layout.alignment: Qt.AlignVCenter
          spacing: 5

          // Default voice output volume chip (click: toggle slider · scroll: ±5%)
          Rectangle {
            visible: !Assistant.needKey
            width: volChipRow.implicitWidth + 12
            height: 24
            radius: 12
            color: root.volDrawerOpen
                ? Theme.hover
                : (volChipMa.containsMouse ? Theme.hover : Theme.surface)
            border.width: 1
            border.color: root.volDrawerOpen ? Theme.accent2 : Theme.border
            scale: volChipMa.pressed ? 0.94 : (volChipMa.containsMouse ? 1.04 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Row {
              id: volChipRow
              anchors.centerIn: parent
              spacing: 4

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: root.volumeIcon(Assistant.volume)
                font.family: Theme.font
                font.pixelSize: 10
                color: Assistant.volume === 0 || Assistant.volume > 100 ? Theme.err : Theme.accent
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: Assistant.volume + "%"
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 10
                color: Assistant.volume === 0 || Assistant.volume > 100 ? Theme.err : Theme.muted
              }
            }

            MouseArea {
              id: volChipMa
              anchors.fill: parent
              hoverEnabled: true
              acceptedButtons: Qt.LeftButton | Qt.RightButton
              cursorShape: Qt.PointingHandCursor
              onClicked: mouse => {
                if (mouse.button === Qt.RightButton) Assistant.toggleOutputMute();
                else root.volDrawerOpen = !root.volDrawerOpen;
              }
              onWheel: wheel => Assistant.stepVolume(wheel.angleDelta.y > 0 ? 5 : -5)
            }
          }

          // Voice selector chip
          Rectangle {
            visible: !Assistant.needKey
            width: voiceTxt.implicitWidth + 12
            height: 24
            radius: 12
            color: voiceMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Theme.border
            scale: voiceMa.pressed ? 0.94 : (voiceMa.containsMouse ? 1.04 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              id: voiceTxt
              anchors.centerIn: parent
              text: Assistant.voice
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 10
              color: Theme.muted
            }

            MouseArea {
              id: voiceMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.cycleVoice()
            }
          }

          // Mic mute button
          Rectangle {
            visible: !Assistant.needKey
            width: 24
            height: 24
            radius: 12
            color: Assistant.micMuted
                ? Qt.alpha(Theme.err, 0.22)
                : (muteMa.containsMouse ? Theme.hover : Theme.surface)
            border.width: 1
            border.color: Assistant.micMuted ? Qt.alpha(Theme.err, 0.55) : Theme.border
            scale: muteMa.pressed ? 0.92 : (muteMa.containsMouse ? 1.06 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: Assistant.micMuted ? "\uf131" : "\uf130"
              font.family: Theme.font
              font.pixelSize: 11
              color: Assistant.micMuted ? Theme.err : Theme.accent
              Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
              id: muteMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.toggleMicMute()
            }
          }

          // Copy AI response button
          Rectangle {
            visible: Assistant.aiText !== ""
            width: 24
            height: 24
            radius: 12
            color: Assistant.copied
                ? Qt.alpha(Theme.live, 0.22)
                : (copyMa.containsMouse ? Theme.hover : Theme.surface)
            border.width: 1
            border.color: Assistant.copied ? Qt.alpha(Theme.live, 0.55) : Theme.border
            scale: copyMa.pressed ? 0.92 : (copyMa.containsMouse ? 1.06 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: Assistant.copied ? "\uf00c" : "\uf0c5"
              font.family: Theme.font
              font.pixelSize: 11
              color: Assistant.copied ? Theme.live : Theme.accent
              Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
              id: copyMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.copyAiText()
            }
          }

          // Minimize button (keeps running in compact pill)
          Rectangle {
            width: 24
            height: 24
            radius: 12
            color: minMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Theme.border
            scale: minMa.pressed ? 0.92 : (minMa.containsMouse ? 1.06 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: "\uf068"
              font.family: Theme.font
              font.pixelSize: 10
              color: minMa.containsMouse ? Theme.text : Theme.muted
              Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
              id: minMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.minimize()
            }
          }

          // Stop permanently button
          Rectangle {
            width: 24
            height: 24
            radius: 12
            color: stopMa.containsMouse ? Qt.alpha(Theme.err, 0.24) : Theme.surface
            border.width: 1
            border.color: stopMa.containsMouse ? Qt.alpha(Theme.err, 0.65) : Theme.border
            scale: stopMa.pressed ? 0.92 : (stopMa.containsMouse ? 1.06 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: "\uf04d"
              font.family: Theme.font
              font.pixelSize: 9
              color: stopMa.containsMouse ? Theme.err : Theme.muted
              Behavior on color { ColorAnimation { duration: 140 } }
            }

            MouseArea {
              id: stopMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.closeSession()
            }
          }
        }
      }

      // ---------------------------------------------------------------------
      //  Inline Default Output Volume Slider (persisted across sessions)
      // ---------------------------------------------------------------------
      Rectangle {
        visible: root.volDrawerOpen
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: 38
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: 10
          anchors.rightMargin: 12
          spacing: 10

          Rectangle {
            Layout.preferredWidth: 24
            Layout.preferredHeight: 24
            Layout.alignment: Qt.AlignVCenter
            radius: 7
            color: outMuteMa.containsMouse ? Theme.hover : "transparent"

            Text {
              anchors.centerIn: parent
              text: root.volumeIcon(Assistant.volume)
              font.family: Theme.font
              font.pixelSize: 12
              color: Assistant.volume === 0 || Assistant.volume > 100 ? Theme.err : Theme.accent
            }

            MouseArea {
              id: outMuteMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.toggleOutputMute()
            }
          }

          Text {
            Layout.alignment: Qt.AlignVCenter
            text: "Volume padrão"
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            color: Theme.muted
          }

          // Custom draggable 0..150% slider with 100% unity mark
          Item {
            id: volTrackArea
            Layout.fillWidth: true
            Layout.preferredHeight: 22
            Layout.alignment: Qt.AlignVCenter

            readonly property real frac: Math.max(0, Math.min(1, Assistant.volume / 150.0))

            Rectangle {
              id: volTrack
              anchors.verticalCenter: parent.verticalCenter
              anchors.left: parent.left
              anchors.right: parent.right
              height: 6
              radius: 3
              color: Theme.bg
              border.width: 1
              border.color: Theme.border

              // 100% unity mark
              Rectangle {
                x: Math.round(parent.width * (100.0 / 150.0))
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: parent.height + 6
                color: Qt.alpha(Theme.muted, 0.45)
              }

              Rectangle {
                width: Math.max(0, Math.min(parent.width, parent.width * volTrackArea.frac))
                height: parent.height
                radius: parent.radius
                color: Assistant.volume === 0 ? Theme.paused
                     : (Assistant.volume > 100 ? Theme.err : Theme.accent)
                Behavior on color { ColorAnimation { duration: 140 } }
              }
            }

            Rectangle {
              x: Math.max(0, Math.min(parent.width - width,
                  Math.round(volTrackArea.frac * parent.width - width / 2)))
              anchors.verticalCenter: parent.verticalCenter
              width: 12
              height: 12
              radius: 6
              color: Theme.text
              border.width: 1
              border.color: Theme.deep
              scale: volDrag.pressed ? 1.18 : (volDrag.containsMouse ? 1.08 : 1.0)
              Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
            }

            MouseArea {
              id: volDrag
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              function applyX(mx) {
                const ratio = Math.max(0, Math.min(1, mx / Math.max(1, width)));
                Assistant.setVolume(Math.round(ratio * 150));
              }
              onPressed: mouse => applyX(mouse.x)
              onPositionChanged: mouse => { if (pressed) applyX(mouse.x); }
              onWheel: wheel => Assistant.stepVolume(wheel.angleDelta.y > 0 ? 5 : -5)
            }
          }

          Text {
            Layout.preferredWidth: 36
            Layout.alignment: Qt.AlignVCenter
            horizontalAlignment: Text.AlignRight
            text: Assistant.volume + "%"
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            font.bold: true
            color: Assistant.volume === 0 || Assistant.volume > 100 ? Theme.err : Theme.text
          }
        }
      }

      // ---------------------------------------------------------------------
      //  Active PC tool chip (direct execution feedback)
      // ---------------------------------------------------------------------
      Rectangle {
        visible: Assistant.activeTool !== null
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: 28
        radius: 8
        color: Theme.surface
        border.width: 1
        border.color: Assistant.activeTool && Assistant.activeTool.running
            ? Qt.alpha(Theme.tagColors[4], 0.45)
            : (Assistant.activeTool && !Assistant.activeTool.ok
               ? Qt.alpha(Theme.err, 0.45) : Theme.border)
        Behavior on border.color { ColorAnimation { duration: 180 } }

        RowLayout {
          anchors.fill: parent
          anchors.leftMargin: 10
          anchors.rightMargin: 10
          spacing: 8

          Text {
            Layout.alignment: Qt.AlignVCenter
            text: Assistant.activeTool ? root.toolIcon(Assistant.activeTool.name) : ""
            font.family: Theme.font
            font.pixelSize: 11
            color: Assistant.activeTool && Assistant.activeTool.running
                ? Theme.tagColors[4] : Theme.accent
          }

          Text {
            Layout.alignment: Qt.AlignVCenter
            text: Assistant.activeTool ? Assistant.activeTool.name : ""
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            font.bold: true
            color: Theme.text
          }

          Text {
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignVCenter
            text: Assistant.activeTool ? Assistant.activeTool.detail : ""
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            color: Theme.muted
            elide: Text.ElideRight
          }

          Text {
            Layout.alignment: Qt.AlignVCenter
            text: Assistant.activeTool
                ? (Assistant.activeTool.running ? "•••"
                   : (Assistant.activeTool.ok ? "\uf00c" : "\uf00d"))
                : ""
            font.family: Theme.font
            font.pixelSize: 11
            color: Assistant.activeTool
                ? (Assistant.activeTool.running ? Theme.tagColors[4]
                   : (Assistant.activeTool.ok ? Theme.live : Theme.err))
                : Theme.muted
          }
        }
      }

      // ---------------------------------------------------------------------
      //  Live transcript area (user speech + live word-by-word AI stream)
      // ---------------------------------------------------------------------
      Rectangle {
        visible: Assistant.userText !== "" || Assistant.aiText !== ""
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: Math.min(204, Math.max(44, transcriptCol.implicitHeight + 18))
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: Theme.border
        clip: true

        Flickable {
          id: transcriptFlick
          anchors.fill: parent
          anchors.margins: 9
          contentWidth: width
          contentHeight: transcriptCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds

          onContentHeightChanged: {
            if (contentHeight > height)
              contentY = contentHeight - height;
          }

          Column {
            id: transcriptCol
            width: transcriptFlick.width
            spacing: 7

            RowLayout {
              visible: Assistant.userText !== ""
              width: parent.width
              spacing: 6

              Text {
                Layout.alignment: Qt.AlignTop
                Layout.topMargin: 2
                text: "\uf130"
                font.family: Theme.font
                font.pixelSize: 10
                color: Theme.muted
              }

              Text {
                Layout.fillWidth: true
                text: Assistant.userText
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 11
                color: Theme.muted
                wrapMode: Text.Wrap
                lineHeight: 1.25
              }
            }

            Rectangle {
              visible: Assistant.userText !== "" && Assistant.aiText !== ""
              width: parent.width
              height: 1
              color: Qt.alpha(Theme.border, 0.8)
            }

            Text {
              visible: Assistant.aiText !== ""
              width: parent.width
              text: Assistant.aiText
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 13
              color: Theme.text
              wrapMode: Text.Wrap
              lineHeight: 1.32
            }
          }
        }
      }

      // ---------------------------------------------------------------------
      //  Clickable Google Search source chips
      // ---------------------------------------------------------------------
      Flow {
        visible: Assistant.sources.length > 0
        Layout.fillWidth: true
        spacing: 6

        Repeater {
          model: Assistant.sources
          delegate: Rectangle {
            required property var modelData
            width: Math.min(230, srcRow.implicitWidth + 16)
            height: 24
            radius: 12
            color: srcMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: srcMa.containsMouse ? Theme.accent2 : Theme.border
            scale: srcMa.pressed ? 0.96 : (srcMa.containsMouse ? 1.03 : 1.0)
            Behavior on color { ColorAnimation { duration: 140 } }
            Behavior on border.color { ColorAnimation { duration: 140 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Row {
              id: srcRow
              anchors.verticalCenter: parent.verticalCenter
              anchors.left: parent.left
              anchors.leftMargin: 8
              anchors.right: parent.right
              anchors.rightMargin: 8
              spacing: 5

              Text {
                anchors.verticalCenter: parent.verticalCenter
                text: "\uf0ac"
                font.family: Theme.font
                font.pixelSize: 10
                color: Theme.tagColors[4]
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, 194)
                text: modelData.title || modelData.url || ""
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 10
                color: Theme.accent
                elide: Text.ElideRight
              }
            }

            MouseArea {
              id: srcMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.openSourceUrl(modelData.url)
            }
          }
        }
      }

      // ---------------------------------------------------------------------
      //  Error banner with quick retry
      // ---------------------------------------------------------------------
      Rectangle {
        visible: Assistant.errorMsg !== ""
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: errRow.implicitHeight + 14
        radius: 9
        color: Qt.alpha(Theme.err, 0.14)
        border.width: 1
        border.color: Qt.alpha(Theme.err, 0.45)

        RowLayout {
          id: errRow
          anchors.fill: parent
          anchors.margins: 7
          spacing: 8

          Text {
            Layout.fillWidth: true
            text: Assistant.errorMsg
            textFormat: Text.PlainText
            font.family: Theme.font
            font.pixelSize: 11
            color: Theme.err
            wrapMode: Text.Wrap
          }

          Rectangle {
            visible: !Assistant.needKey
            Layout.preferredWidth: retryTxt.implicitWidth + 16
            Layout.preferredHeight: 24
            radius: 7
            color: retryMa.containsMouse ? Theme.hover : Theme.surface
            border.width: 1
            border.color: Theme.border

            Text {
              id: retryTxt
              anchors.centerIn: parent
              text: "Tentar"
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 11
              color: Theme.text
            }

            MouseArea {
              id: retryMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: Assistant.startDaemon()
            }
          }
        }
      }

      // ---------------------------------------------------------------------
      //  First-run inline API key setup (saves chmod 0600 gemini.key)
      // ---------------------------------------------------------------------
      Rectangle {
        visible: Assistant.needKey
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.preferredHeight: keyCol.implicitHeight + 18
        radius: 10
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        ColumnLayout {
          id: keyCol
          anchors.fill: parent
          anchors.margins: 9
          spacing: 7

          RowLayout {
            Layout.fillWidth: true
            spacing: 6

            Text {
              Layout.fillWidth: true
              text: "Cole sua Gemini API key (salva em ~/.local/state/quickshell/gemini.key)"
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 11
              color: Theme.muted
              wrapMode: Text.Wrap
            }

            Text {
              text: "aistudio.google.com ↗"
              textFormat: Text.PlainText
              font.family: Theme.font
              font.pixelSize: 10
              color: linkMa.containsMouse ? Theme.text : Theme.tagColors[4]
              Behavior on color { ColorAnimation { duration: 140 } }

              MouseArea {
                id: linkMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.openSourceUrl("https://aistudio.google.com/apikey")
              }
            }
          }

          RowLayout {
            Layout.fillWidth: true
            Layout.fillHeight: false
            Layout.preferredHeight: 30
            spacing: 8

            TextField {
              id: keyField
              Layout.fillWidth: true
              Layout.preferredHeight: 30
              echoMode: TextInput.Password
              placeholderText: "AIza..."
              placeholderTextColor: Theme.idleText
              color: Theme.text
              font.family: Theme.font
              font.pixelSize: 12
              selectByMouse: true
              leftPadding: 10
              rightPadding: 10
              background: Rectangle {
                radius: 7
                color: Theme.bg
                border.width: 1
                border.color: keyField.activeFocus ? Theme.accent : Theme.border
                Behavior on border.color { ColorAnimation { duration: 140 } }
              }
              onAccepted: {
                if (keyField.text.trim() !== "") {
                  Assistant.saveApiKey(keyField.text);
                  keyField.text = "";
                }
              }
            }

            Rectangle {
              Layout.preferredWidth: saveLbl.implicitWidth + 20
              Layout.preferredHeight: 30
              radius: 7
              color: saveMa.containsMouse ? Theme.text : Theme.accent
              scale: saveMa.pressed ? 0.95 : 1.0
              Behavior on color { ColorAnimation { duration: 140 } }
              Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

              Text {
                id: saveLbl
                anchors.centerIn: parent
                text: Assistant.keySaving ? "Salvando…" : "Salvar"
                textFormat: Text.PlainText
                font.family: Theme.font
                font.pixelSize: 11
                font.bold: true
                color: Theme.deep
              }

              MouseArea {
                id: saveMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                  if (keyField.text.trim() !== "") {
                    Assistant.saveApiKey(keyField.text);
                    keyField.text = "";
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
