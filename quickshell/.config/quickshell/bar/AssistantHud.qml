import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import "../hyprconf"

// Floating HUD for the Gemini 4 Live voice assistant.
// Anchored top-center below the bar on the focused monitor with clean 12px
// chrome matching the rest of the shell. Clicking outside minimizes it into a
// compact floating pill without stopping the session.
PanelWindow {
  id: root

  // Separate visual state so opening plays a true entrance animation even
  // though Quickshell rebuilds the layer surface when visible flips true.
  property bool shown: false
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
  implicitHeight: 590
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "quickshell-assistant"
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

  // Click-through everywhere outside the card, and 100% click-through during
  // UI pointer/keyboard injection so the assistant never clicks its own HUD.
  Region { id: islandMask; item: island }
  Region { id: emptyMask }
  mask: Assistant.uiControlling ? emptyMask : islandMask

  // Click-outside shield: only active while expanded and not injecting UI input
  Catcher {
    screen: root.focusedScreen
    active: Assistant.open && !Assistant.minimized && !Assistant.uiControlling
    instantDrop: Assistant.uiControlling
    onClicked: Assistant.minimize()
  }

  Timer {
    id: enterTimer
    interval: 16
    onTriggered: {
      if (Assistant.open) root.shown = true;
    }
  }

  Timer { id: hideTimer; interval: 250 }

  Connections {
    target: Assistant
    function onOpenChanged() {
      if (Assistant.open) {
        hideTimer.stop();
        root.shown = false;
        enterTimer.restart();
      } else {
        enterTimer.stop();
        root.shown = false;
        root.volDrawerOpen = false;
        hideTimer.restart();
      }
    }
    function onMinimizedChanged() {
      if (Assistant.minimized) root.volDrawerOpen = false;
    }
  }

  readonly property bool hasContent: Assistant.userText !== ""
      || Assistant.aiText !== ""
      || Assistant.actions.length > 0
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

  // Always opaque border matching Theme.border with a gentle state tint
  readonly property color cardBorder: {
    if (Assistant.state === "speaking") return Qt.tint(Theme.border, Qt.alpha(Theme.live, 0.35));
    if (Assistant.state === "thinking" || Assistant.state === "connecting")
      return Qt.tint(Theme.border, Qt.alpha(Theme.tagColors[4], 0.35));
    if (Assistant.state === "error" || Assistant.micMuted)
      return Qt.tint(Theme.border, Qt.alpha(Theme.err, 0.45));
    return Theme.border;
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

  function volumeIcon(vol) {
    if (vol <= 0) return "\uf026";
    if (vol < 50) return "\uf027";
    return "\uf028";
  }

  function toolIcon(name) {
    if (name === "run_shell") return "\uf120";
    if (name === "files") return "\uf15c";
    if (name === "open_url") return "\uf08e";
    if (name === "launch_app") return "\uf135";
    if (name === "capture_screen") return "\uf030";
    if (name === "control_audio") return "\uf028";
    if (name === "control_media") return "\uf001";
    if (name === "clipboard") return "\uf0c5";
    if (name === "control_hyprland") return "\uf2d2";
    if (name === "control_system") return "\uf085";
    if (name === "control_network") return "\uf1eb";
    if (name === "set_timer") return "\uf017";
    if (name === "google_search") return "\uf002";
    if (name === "ui_click" || name === "ui_move") return "\uf245";
    if (name === "ui_drag") return "\uf0b2";
    if (name === "ui_scroll") return "\uf07d";
    if (name === "ui_type" || name === "ui_key") return "\uf11c";
    return "\uf013";
  }

  function openSourceUrl(url) {
    if (!url || !/^https?:\/\//.test(url)) return;
    Quickshell.execDetached(["xdg-open", url]);
  }

  // =========================================================================
  //  Floating HUD Card (fixed crisp 12px radius, fluid OutExpo morph)
  // =========================================================================
  Rectangle {
    id: island

    anchors.top: parent.top
    anchors.horizontalCenter: parent.horizontalCenter
    anchors.topMargin: 4

    width: Assistant.minimized ? 52 : (root.hasContent ? 516 : 448)
    height: Assistant.minimized
        ? 52
        : Math.min(574, Math.max(58, bodyCol.implicitHeight + 22))
    radius: Assistant.minimized ? 26 : 12
    antialiasing: true
    color: Theme.bg
    border.width: 1
    border.color: Assistant.minimized && orbMa.containsMouse
        ? Qt.tint(Theme.border, Qt.alpha(root.stateColor, 0.55))
        : root.cardBorder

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

    opacity: root.shown ? (Assistant.uiControlling ? 0.14 : 1) : 0
    scale: root.shown
        ? (Assistant.minimized
           ? (orbMa.pressed ? 0.93 : (orbMa.containsMouse ? 1.07 : 1.0))
           : 1.0)
        : 0.92
    transform: Translate {
      y: root.shown ? 0 : -14
      Behavior on y { NumberAnimation { duration: 260; easing.type: Easing.OutExpo } }
    }

    Behavior on width { NumberAnimation { duration: 280; easing.type: Easing.OutExpo } }
    Behavior on height { NumberAnimation { duration: 260; easing.type: Easing.OutExpo } }
    Behavior on radius { NumberAnimation { duration: 260; easing.type: Easing.OutExpo } }
    Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutExpo } }
    Behavior on border.color { ColorAnimation { duration: 220 } }

    // Clip inner content cleanly inside the border without distorting the border
    Item {
      anchors.fill: parent
      anchors.margins: 1
      clip: true

      // =====================================================================
      //  MINIMIZED MODE: Pure circular orb with live audio wave
      // =====================================================================
      Item {
        id: miniOrb
        anchors.fill: parent
        opacity: Assistant.minimized ? 1 : 0
        scale: Assistant.minimized ? 1.0 : 0.72
        visible: opacity > 0.01
        enabled: Assistant.minimized
        Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutExpo } }

        // Soft reactive inner glow aura
        Rectangle {
          anchors.centerIn: parent
          width: 42
          height: 42
          radius: 21
          antialiasing: true
          color: Qt.alpha(root.stateColor, 0.09 + root.activeLevel * 0.16)
          border.width: 1
          border.color: Qt.alpha(root.stateColor, 0.20 + root.activeLevel * 0.35)
          scale: 0.92 + root.activeLevel * 0.14
          Behavior on scale { SmoothedAnimation { duration: 70; velocity: -1 } }
          Behavior on color { ColorAnimation { duration: 200 } }
          Behavior on border.color { ColorAnimation { duration: 200 } }

          SequentialAnimation on opacity {
            running: Assistant.open && Assistant.minimized && Assistant.state === "listening" && !Assistant.micMuted
            loops: Animation.Infinite
            alwaysRunToEnd: true
            NumberAnimation { to: 0.55; duration: 1350; easing.type: Easing.InOutSine }
            NumberAnimation { to: 1.0; duration: 1350; easing.type: Easing.InOutSine }
          }
        }

        // Orbiting dot while connecting or thinking
        Item {
          anchors.centerIn: parent
          width: 44
          height: 44
          opacity: (Assistant.state === "connecting" || Assistant.state === "thinking") ? 1 : 0
          Behavior on opacity { NumberAnimation { duration: 180 } }

          RotationAnimator on rotation {
            from: 0
            to: 360
            duration: 1050
            loops: Animation.Infinite
            running: Assistant.open && Assistant.minimized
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
        }

        // 5-bar centered live audio wave (hidden only when muted)
        Row {
          visible: !Assistant.micMuted
          anchors.centerIn: parent
          spacing: 3

          Repeater {
            model: [1, 3, 4, 5, 7]
            delegate: Rectangle {
              required property int modelData
              anchors.verticalCenter: parent.verticalCenter
              width: 3
              radius: 1.5
              readonly property real lvl: (Assistant.bars && Assistant.bars.length > modelData)
                  ? Number(Assistant.bars[modelData]) : 0.08
              height: Math.max(4, Math.min(24, 4 + lvl * 20))
              color: Qt.alpha(root.stateColor, 0.62 + lvl * 0.38)
              Behavior on height { SmoothedAnimation { duration: 65; velocity: -1 } }
              Behavior on color { ColorAnimation { duration: 180 } }
            }
          }
        }

        // Muted mic glyph when muted
        Text {
          visible: Assistant.micMuted
          anchors.centerIn: parent
          text: "\uf131"
          font.family: Theme.font
          font.pixelSize: 15
          color: Theme.err
        }

        // Left-click: expand · Right-click: mute mic · Middle-click: stop · Wheel: volume
        MouseArea {
          id: orbMa
          anchors.fill: parent
          hoverEnabled: true
          acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
          cursorShape: Qt.PointingHandCursor
          onClicked: mouse => {
            if (mouse.button === Qt.RightButton) Assistant.toggleMicMute();
            else if (mouse.button === Qt.MiddleButton) Assistant.closeSession();
            else Assistant.restore();
          }
          onWheel: wheel => Assistant.stepVolume(wheel.angleDelta.y > 0 ? 5 : -5)
        }
      }

      // =====================================================================
      //  EXPANDED HUD VIEW (crossfades smoothly with miniRow)
      // =====================================================================
      ColumnLayout {
        id: bodyCol
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: 10
        anchors.leftMargin: 13
        anchors.rightMargin: 13
        spacing: 9

        opacity: !Assistant.minimized ? 1 : 0
        scale: !Assistant.minimized ? 1.0 : 0.97
        visible: opacity > 0.01
        enabled: !Assistant.minimized
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutExpo } }

        // -------------------------------------------------------------------
        //  Header: Reactive Orb + 9-bar waveform + status + controls
        // -------------------------------------------------------------------
        RowLayout {
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.minimumHeight: 36
          Layout.preferredHeight: 36
          Layout.maximumHeight: 36
          spacing: 9

          // Reactive Orb (click while speaking interrupts playback)
          Item {
            Layout.preferredWidth: 34
            Layout.preferredHeight: 34
            Layout.alignment: Qt.AlignVCenter

            // Subtle breathing outer halo
            Rectangle {
              id: orbHalo
              anchors.centerIn: parent
              width: 34
              height: 34
              radius: 17
              antialiasing: true
              color: Qt.alpha(root.stateColor, 0.09 + root.activeLevel * 0.14)
              border.width: 1
              border.color: Qt.alpha(root.stateColor, 0.24 + root.activeLevel * 0.42)
              scale: 0.91 + root.activeLevel * 0.19
              Behavior on scale { SmoothedAnimation { duration: 75; velocity: -1 } }
              Behavior on color { ColorAnimation { duration: 200 } }
              Behavior on border.color { ColorAnimation { duration: 200 } }

              SequentialAnimation on opacity {
                running: Assistant.open && !Assistant.minimized && Assistant.state === "listening" && !Assistant.micMuted
                loops: Animation.Infinite
                alwaysRunToEnd: true
                NumberAnimation { to: 0.58; duration: 1300; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 1300; easing.type: Easing.InOutSine }
              }
            }

            // Smooth orbital dots when connecting / thinking
            Item {
              anchors.centerIn: parent
              width: 30
              height: 30
              opacity: (Assistant.state === "connecting" || Assistant.state === "thinking") ? 1 : 0
              Behavior on opacity { NumberAnimation { duration: 180 } }

              RotationAnimator on rotation {
                from: 0
                to: 360
                duration: 1050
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
                color: Qt.alpha(root.stateColor, 0.5)
              }
            }

            Rectangle {
              anchors.centerIn: parent
              width: 22
              height: 22
              radius: 11
              antialiasing: true
              color: Qt.alpha(root.stateColor, 0.20)
              border.width: 1
              border.color: Qt.alpha(root.stateColor, 0.60)
              scale: 0.95 + root.activeLevel * 0.12
              Behavior on scale { SmoothedAnimation { duration: 70; velocity: -1 } }
              Behavior on color { ColorAnimation { duration: 200 } }
              Behavior on border.color { ColorAnimation { duration: 200 } }

              Text {
                anchors.centerIn: parent
                text: Assistant.state === "error" ? "!"
                    : (Assistant.micMuted ? "\uf131" : "\uf130")
                font.family: Theme.font
                font.pixelSize: 11
                font.bold: Assistant.state === "error"
                color: root.stateColor
                Behavior on color { ColorAnimation { duration: 200 } }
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

          // 9-bar real-time audio visualizer (SmoothedAnimation = zero stutter)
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
                  height: Math.max(3, Math.min(24, 3 + lvl * 21))
                  color: Qt.alpha(root.stateColor, 0.55 + lvl * 0.45)
                  Behavior on height { SmoothedAnimation { duration: 65; velocity: -1 } }
                  Behavior on color { ColorAnimation { duration: 180 } }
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
            Behavior on color { ColorAnimation { duration: 180 } }
          }

          // Compact action chips
          Row {
            Layout.alignment: Qt.AlignVCenter
            spacing: 5

            // Default voice volume chip (click: slide drawer · r-click: mute · wheel: ±5%)
            Rectangle {
              visible: !Assistant.needKey
              width: volChipRow.implicitWidth + 12
              height: 24
              radius: 7
              color: root.volDrawerOpen || volChipMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: root.volDrawerOpen ? Theme.accent2 : Theme.border
              scale: volChipMa.pressed ? 0.94 : (volChipMa.containsMouse ? 1.04 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on border.color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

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
              radius: 7
              color: voiceMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: Theme.border
              scale: voiceMa.pressed ? 0.94 : (voiceMa.containsMouse ? 1.04 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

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
              radius: 7
              color: Assistant.micMuted
                  ? Qt.alpha(Theme.err, 0.22)
                  : (muteMa.containsMouse ? Theme.hover : Theme.surface)
              border.width: 1
              border.color: Assistant.micMuted ? Qt.alpha(Theme.err, 0.55) : Theme.border
              scale: muteMa.pressed ? 0.92 : (muteMa.containsMouse ? 1.05 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: Assistant.micMuted ? "\uf131" : "\uf130"
                font.family: Theme.font
                font.pixelSize: 11
                color: Assistant.micMuted ? Theme.err : Theme.accent
                Behavior on color { ColorAnimation { duration: 150 } }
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
              radius: 7
              color: Assistant.copied
                  ? Qt.alpha(Theme.live, 0.22)
                  : (copyMa.containsMouse ? Theme.hover : Theme.surface)
              border.width: 1
              border.color: Assistant.copied ? Qt.alpha(Theme.live, 0.55) : Theme.border
              scale: copyMa.pressed ? 0.92 : (copyMa.containsMouse ? 1.05 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: Assistant.copied ? "\uf00c" : "\uf0c5"
                font.family: Theme.font
                font.pixelSize: 11
                color: Assistant.copied ? Theme.live : Theme.accent
                Behavior on color { ColorAnimation { duration: 150 } }
              }

              MouseArea {
                id: copyMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Assistant.copyAiText()
              }
            }

            // Minimize button
            Rectangle {
              width: 24
              height: 24
              radius: 7
              color: minMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: Theme.border
              scale: minMa.pressed ? 0.92 : (minMa.containsMouse ? 1.05 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: "\uf068"
                font.family: Theme.font
                font.pixelSize: 10
                color: minMa.containsMouse ? Theme.text : Theme.muted
                Behavior on color { ColorAnimation { duration: 150 } }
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
              radius: 7
              color: stopMa.containsMouse ? Qt.alpha(Theme.err, 0.24) : Theme.surface
              border.width: 1
              border.color: stopMa.containsMouse ? Qt.alpha(Theme.err, 0.65) : Theme.border
              scale: stopMa.pressed ? 0.92 : (stopMa.containsMouse ? 1.05 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on border.color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: "\uf04d"
                font.family: Theme.font
                font.pixelSize: 9
                color: stopMa.containsMouse ? Theme.err : Theme.muted
                Behavior on color { ColorAnimation { duration: 150 } }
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

        // -------------------------------------------------------------------
        //  Smoothly collapsible Default Output Volume Slider
        // -------------------------------------------------------------------
        Item {
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.preferredHeight: root.volDrawerOpen ? 38 : 0
          visible: Layout.preferredHeight > 0.5
          clip: true
          Behavior on Layout.preferredHeight { NumberAnimation { duration: 220; easing.type: Easing.OutExpo } }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 38
            radius: 9
            color: Theme.surface
            border.width: 1
            border.color: Theme.border
            opacity: root.volDrawerOpen ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

            RowLayout {
              anchors.fill: parent
              anchors.leftMargin: 10
              anchors.rightMargin: 12
              spacing: 10

              Rectangle {
                Layout.preferredWidth: 24
                Layout.preferredHeight: 24
                Layout.alignment: Qt.AlignVCenter
                radius: 6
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
                    Behavior on width { NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
                    Behavior on color { ColorAnimation { duration: 150 } }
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
                  Behavior on x { NumberAnimation { duration: 75; easing.type: Easing.OutCubic } }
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
        }

        // -------------------------------------------------------------------
        //  Dynamic Action Cards (terminal output, prints, web search, PC ops)
        // -------------------------------------------------------------------
        Flickable {
          id: actionsFlick
          visible: Assistant.actions.length > 0
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.preferredHeight: Math.min(248, actionsCol.implicitHeight)
          contentWidth: width
          contentHeight: actionsCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          Behavior on Layout.preferredHeight { NumberAnimation { duration: 190; easing.type: Easing.OutExpo } }

          onContentHeightChanged: {
            if (contentHeight > height)
              contentY = contentHeight - height;
          }

          Column {
            id: actionsCol
            width: actionsFlick.width
            spacing: 6

            Repeater {
              model: Assistant.actions
              delegate: Rectangle {
                id: actCard
                required property var modelData
                readonly property bool isUrl: Boolean(modelData.url && /^https?:\/\//.test(modelData.url))
                readonly property bool hasPreview: Boolean(modelData.preview && modelData.preview !== "")
                readonly property bool hasImage: Boolean(modelData.image && modelData.image !== "")

                width: actionsCol.width
                height: cardCol.implicitHeight + 12
                radius: 9
                color: actCard.isUrl && cardMa.containsMouse ? Theme.hover : Theme.surface
                border.width: 1
                border.color: modelData.running
                    ? Qt.tint(Theme.border, Qt.alpha(Theme.tagColors[4], 0.50))
                    : (!modelData.ok
                       ? Qt.tint(Theme.border, Qt.alpha(Theme.err, 0.50))
                       : Theme.border)
                Behavior on border.color { ColorAnimation { duration: 180 } }
                Behavior on color { ColorAnimation { duration: 140 } }

                MouseArea {
                  id: cardMa
                  anchors.fill: parent
                  enabled: actCard.isUrl
                  hoverEnabled: actCard.isUrl
                  cursorShape: actCard.isUrl ? Qt.PointingHandCursor : Qt.ArrowCursor
                  onClicked: root.openSourceUrl(modelData.url)
                }

                ColumnLayout {
                  id: cardCol
                  anchors.top: parent.top
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.topMargin: 6
                  anchors.leftMargin: 9
                  anchors.rightMargin: 9
                  spacing: 6

                  RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 20
                    spacing: 7

                    // Tool icon badge
                    Rectangle {
                      Layout.preferredWidth: 20
                      Layout.preferredHeight: 20
                      Layout.alignment: Qt.AlignVCenter
                      radius: 6
                      color: modelData.running
                          ? Qt.alpha(Theme.tagColors[4], 0.18)
                          : (!modelData.ok ? Qt.alpha(Theme.err, 0.18) : Theme.bg)
                      border.width: 1
                      border.color: modelData.running
                          ? Qt.alpha(Theme.tagColors[4], 0.45)
                          : (!modelData.ok ? Qt.alpha(Theme.err, 0.45) : Theme.border)

                      Text {
                        anchors.centerIn: parent
                        text: root.toolIcon(modelData.name)
                        font.family: Theme.font
                        font.pixelSize: 10
                        color: modelData.running
                            ? Theme.tagColors[4]
                            : (!modelData.ok ? Theme.err : Theme.accent)
                      }
                    }

                    Text {
                      Layout.alignment: Qt.AlignVCenter
                      text: modelData.label || modelData.name
                      textFormat: Text.PlainText
                      font.family: Theme.font
                      font.pixelSize: 11
                      font.bold: true
                      color: Theme.text
                    }

                    Text {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      text: modelData.detail || modelData.summary || ""
                      textFormat: Text.PlainText
                      font.family: Theme.font
                      font.pixelSize: 11
                      color: Theme.muted
                      elide: Text.ElideRight
                    }

                    // Short result summary badge when both detail & summary exist
                    Text {
                      visible: Boolean(modelData.detail && modelData.summary)
                      Layout.alignment: Qt.AlignVCenter
                      Layout.maximumWidth: 140
                      text: modelData.summary || ""
                      textFormat: Text.PlainText
                      font.family: Theme.font
                      font.pixelSize: 10
                      color: modelData.ok ? Theme.accent2 : Theme.err
                      elide: Text.ElideRight
                    }

                    // Copy preview button
                    Rectangle {
                      visible: actCard.hasPreview
                      Layout.preferredWidth: 18
                      Layout.preferredHeight: 18
                      Layout.alignment: Qt.AlignVCenter
                      radius: 5
                      color: prevCopyMa.containsMouse ? Theme.hover : "transparent"

                      Text {
                        anchors.centerIn: parent
                        text: "\uf0c5"
                        font.family: Theme.font
                        font.pixelSize: 9
                        color: prevCopyMa.containsMouse ? Theme.text : Theme.muted
                      }

                      MouseArea {
                        id: prevCopyMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Assistant.copyText(modelData.preview)
                      }
                    }

                    // Running pulse or done check/error icon
                    Text {
                      Layout.alignment: Qt.AlignVCenter
                      text: modelData.running ? "•••"
                          : (modelData.ok ? "\uf00c" : "\uf00d")
                      font.family: Theme.font
                      font.pixelSize: 10
                      color: modelData.running ? Theme.tagColors[4]
                          : (modelData.ok ? Theme.live : Theme.err)

                      SequentialAnimation on opacity {
                        running: modelData.running
                        loops: Animation.Infinite
                        alwaysRunToEnd: true
                        NumberAnimation { to: 0.35; duration: 420; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 420; easing.type: Easing.InOutSine }
                      }
                    }
                  }

                  // Terminal / file / stats preview block
                  Rectangle {
                    visible: actCard.hasPreview
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: Math.min(92, prevText.implicitHeight + 10)
                    radius: 6
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Text {
                      id: prevText
                      anchors.top: parent.top
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.margins: 5
                      text: modelData.preview || ""
                      textFormat: Text.PlainText
                      font.family: Theme.font
                      font.pixelSize: 10
                      color: Theme.accent
                      wrapMode: Text.WrapAnywhere
                      lineHeight: 1.2
                    }
                  }

                  // Live screenshot thumbnail
                  Rectangle {
                    visible: actCard.hasImage
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 124
                    radius: 6
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.border
                    clip: true

                    Image {
                      anchors.fill: parent
                      anchors.margins: 3
                      source: modelData.image || ""
                      fillMode: Image.PreserveAspectFit
                      asynchronous: true
                      cache: false
                      smooth: true
                    }
                  }
                }
              }
            }
          }
        }

        // -------------------------------------------------------------------
        //  Live transcript area (user speech + live word-by-word AI stream)
        // -------------------------------------------------------------------
        Rectangle {
          visible: Assistant.userText !== "" || Assistant.aiText !== ""
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.preferredHeight: Math.min(204, Math.max(44, transcriptCol.implicitHeight + 18))
          radius: 9
          color: Theme.surface
          border.width: 1
          border.color: Theme.border
          clip: true
          Behavior on Layout.preferredHeight { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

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

        // -------------------------------------------------------------------
        //  Clickable Google Search source chips
        // -------------------------------------------------------------------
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
              radius: 7
              color: srcMa.containsMouse ? Theme.hover : Theme.surface
              border.width: 1
              border.color: srcMa.containsMouse ? Theme.accent2 : Theme.border
              scale: srcMa.pressed ? 0.96 : (srcMa.containsMouse ? 1.03 : 1.0)
              Behavior on color { ColorAnimation { duration: 150 } }
              Behavior on border.color { ColorAnimation { duration: 150 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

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

        // -------------------------------------------------------------------
        //  Error banner with quick retry
        // -------------------------------------------------------------------
        Rectangle {
          visible: Assistant.errorMsg !== ""
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.preferredHeight: errRow.implicitHeight + 14
          radius: 9
          color: Qt.alpha(Theme.err, 0.14)
          border.width: 1
          border.color: Qt.tint(Theme.border, Qt.alpha(Theme.err, 0.55))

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

        // -------------------------------------------------------------------
        //  First-run inline API key setup (saves chmod 0600 gemini.key)
        // -------------------------------------------------------------------
        Rectangle {
          visible: Assistant.needKey
          Layout.fillWidth: true
          Layout.fillHeight: false
          Layout.preferredHeight: keyCol.implicitHeight + 18
          radius: 9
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
                Behavior on color { ColorAnimation { duration: 150 } }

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
                  Behavior on border.color { ColorAnimation { duration: 150 } }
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
                Behavior on color { ColorAnimation { duration: 150 } }
                Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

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
}
