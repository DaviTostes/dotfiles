import Quickshell
import Quickshell.Services.Mpris
import QtQuick
import Qt5Compat.GraphicalEffects
import "../hyprconf"

// Now-playing pill rendered as a vertical soundwave (equalizer) instead of the
// track title. The bars animate while any media plays and sit still otherwise
// (the wave is always visible). Hovering the pill opens the media panel to the
// left; scrolling the pill cycles through every MPRIS player (Spotify, browser
// media, …) and the panel shows one dot per source to pick/see them. The panel
// stays open while either the pill or the panel is hovered.
Pill {
  id: root

  // all MPRIS players; scroll on the pill cycles which one is shown (a little
  // "slider" so Spotify + browser media etc. can all be reached)
  readonly property var players: Mpris.players.values
  property int playerIndex: 0
  // once the user scrolls, stop auto-following the preferred player
  property bool manual: false

  readonly property MprisPlayer player: players.length
      ? players[Math.max(0, Math.min(playerIndex, players.length - 1))] : null

  function preferredIndex() {
    const ps = players;
    for (let i = 0; i < ps.length; i++) {
      const p = ps[i];
      if ((p.identity + " " + (p.desktopEntry || "")).toLowerCase().includes("spotif")) return i;
    }
    for (let i = 0; i < ps.length; i++)
      if (ps[i].playbackState === MprisPlaybackState.Playing) return i;
    return 0;
  }

  onPlayersChanged: {
    if (players.length === 0) { playerIndex = 0; manual = false; return; }
    if (!manual) playerIndex = Math.min(preferredIndex(), players.length - 1);
    else if (playerIndex >= players.length) playerIndex = players.length - 1;
  }

  // scroll-to-switch: slides the content in from the scroll direction and has
  // a cooldown so it can't be spammed (one switch per animation)
  property real slideOfs: 0
  property bool slideAnimate: true
  Behavior on slideOfs {
    enabled: root.slideAnimate
    NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
  }

  Timer { id: switchCooldown; interval: 200 }

  function requestSwitch(delta) {
    const n = players.length;
    if (n < 2 || switchCooldown.running) return;
    switchCooldown.restart();
    manual = true;
    playerIndex = ((playerIndex + delta) % n + n) % n;
    // snap to an offset, then animate back to 0 (the new content slides in)
    slideAnimate = false;
    slideOfs = -delta * 36;
    Qt.callLater(function() { root.slideAnimate = true; root.slideOfs = 0; });
  }

  readonly property bool playing: player && player.playbackState === MprisPlaybackState.Playing
  readonly property bool hasArt: player && player.trackArtUrl !== ""
  readonly property bool hasProgress: player && player.lengthSupported && player.length > 0
  property int posTick: 0
  readonly property real curPos: {
    root.posTick;
    return root.player && root.player.positionSupported ? Math.max(0, root.player.position) : 0;
  }
  readonly property real trackLen: root.hasProgress ? root.player.length : 0
  readonly property real progFrac: trackLen > 0 ? Math.max(0, Math.min(1, curPos / trackLen)) : 0

  function fmtTime(sec) {
    const t = Math.max(0, Math.floor(sec || 0));
    const m = Math.floor(t / 60);
    const s = t % 60;
    return m + ":" + (s < 10 ? "0" : "") + s;
  }

  Timer {
    interval: 1000
    repeat: true
    running: root.panelOpen && root.playing && root.hasProgress
    onTriggered: {
      if (root.player) root.player.positionChanged();
      root.posTick++;
    }
  }
  // true if ANY source is playing (the wave moves whenever something plays)
  readonly property bool anyPlaying: {
    const ps = players;
    for (let i = 0; i < ps.length; i++)
      if (ps[i].playbackState === MprisPlaybackState.Playing) return true;
    return false;
  }

  // ---------- panel ----------
  property bool panelOpen: false
  // border while the media panel is open
  pillOpen: root.panelOpen
  // hovered state of the popup itself (tracked so moving onto the panel keeps
  // it open instead of falling through to the close timer)
  property bool panelHover: false

  visible: true

  // ---------- pill: vertical soundwave ----------
  implicitWidth: 24
  implicitHeight: wave.implicitHeight + 12
  height: wave.implicitHeight + 12

  Column {
    id: wave
    anchors.centerIn: parent
    spacing: 2

    Repeater {
      id: rep
      model: Cava.bars

      Item {
        width: root.width
        height: 2
        // 0..1 per-bar level; driven by cava while it is live, else waveTimer
        property real level: 0

        Rectangle {
          anchors.centerIn: parent
          height: 2
          radius: 1
          color: root.anyPlaying ? Theme.accent : Theme.muted
          Behavior on color { ColorAnimation { duration: 200 } }
          // still stub when nothing is playing; grows toward full width while playing
          width: root.anyPlaying ? 6 + parent.level * Math.max(0, root.width - 12) : 6
          Behavior on width { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
      }
    }
  }

  // real spectrum: while cava is feeding frames, mirror its levels onto the
  // bars (the Cava singleton runs the one shared process for every bar)
  Connections {
    target: Cava
    function onLevelsChanged() {
      const lv = Cava.levels;
      for (let i = 0; i < rep.count; i++) {
        const it = rep.itemAt(i);
        if (it) it.level = (lv && i < lv.length) ? lv[i] : 0;
      }
    }
  }

  // fallback: synthetic animation while media plays but cava is not live
  // (not installed, or between frames). The wave stays visible regardless.
  Timer {
    id: waveTimer
    running: root.visible && root.anyPlaying && !Cava.live
    interval: 120
    repeat: true
    onTriggered: {
      for (let i = 0; i < rep.count; i++) {
        const it = rep.itemAt(i);
        if (it) it.level = 0.15 + Math.random() * 0.85;
      }
    }
  }

  MouseArea {
    id: ma
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onEntered: {
      closeTimer.stop();
      if (!root.panelOpen) openTimer.restart();
    }
    onExited: {
      openTimer.stop();
      closeTimer.restart();
    }
    onClicked: {
      openTimer.stop();
      root.panelOpen = !root.panelOpen;
    }
    // scroll cycles through all the media players
    onWheel: wheel => root.requestSwitch(wheel.angleDelta.y > 0 ? 1 : -1)
  }

  // short dwell before mapping the PopupWindow so sweeping across the bar
  // never pays a full Wayland surface + GL context build
  Timer {
    id: openTimer
    interval: 240
    onTriggered: if (ma.containsMouse) root.panelOpen = true
  }

  // close right after the pointer leaves both the pill and the panel
  Timer {
    id: closeTimer
    interval: 100
    onTriggered: if (!ma.containsMouse && !root.panelHover) root.panelOpen = false
  }

  // drive the popup's close fade (see the dropdown panel below)
  onPanelOpenChanged: {
    if (panelOpen) { closeTimer.stop(); hideAnim.stop(); }
    else hideAnim.restart();
  }

  // ---------- dropdown panel ----------
  PopupWindow {
    id: panel

    // stays mapped briefly while closing so the fade can play
    visible: root.panelOpen || hideAnim.running
    color: "transparent"

    Timer { id: hideAnim; interval: 220 }

    implicitWidth: panelBody.implicitWidth + 24
    implicitHeight: panelBody.implicitHeight + 16
    onVisibleChanged: if (visible) anchor.updateAnchor()
    onImplicitWidthChanged: if (visible) anchor.updateAnchor()
    onImplicitHeightChanged: if (visible) anchor.updateAnchor()

    anchor {
      window: root.QsWindow.window
      edges: Edges.Right
      gravity: Edges.Left
    }

    anchor.onAnchoring: {
      // The anchor rect is in the BAR WINDOW's local coordinates, so clamp
      // against the window's own height (not the screen's) — the right bar
      // starts below the top bar. Horizontally, open left of the pill with a
      // clear gap from the bar.
      const p = root.mapToItem(null, 0, 0);
      const win = root.QsWindow.window;
      const wh = win && win.height > 0 ? win.height : 1000;
      const h = panel.implicitHeight;
      anchor.rect.x = p.x - 15;
      anchor.rect.y = Math.max(8, Math.min(p.y, wh - h - 8));
      anchor.rect.width = 1;
      anchor.rect.height = h;
    }

    // the background also clips the content so the switch slide stays inside
    Rectangle {
      anchors.fill: parent
      color: Theme.bg
      radius: 10
      border.color: Theme.border
      border.width: 1
      clip: true
      opacity: root.panelOpen ? 1 : 0
      scale: root.panelOpen ? 1.0 : 0.96
      Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
      Behavior on scale { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
      transform: Translate {
        x: root.panelOpen ? 0 : 8
        Behavior on x { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
      }

      // panel hover tracking: a HoverHandler (not a MouseArea) so hovering the
      // control buttons doesn't clear the hovered state and close the panel
      HoverHandler {
        id: panelHoverHandler
        onHoveredChanged: {
          root.panelHover = hovered;
          if (hovered) closeTimer.stop();
          else closeTimer.restart();
        }
      }

      Item {
        id: panelBody
        anchors.centerIn: parent
        implicitWidth: 264
        implicitHeight: col.implicitHeight

        transform: Translate { x: root.slideOfs }

        Column {
          id: col
          anchors.horizontalCenter: parent.horizontalCenter
          width: 264
          spacing: 10

          // ----- player selector chips (when multiple MPRIS sources exist) -----
          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 5
            visible: root.players.length > 1

            Repeater {
              model: root.players

              Rectangle {
                id: pChip
                required property var modelData
                required property int index
                readonly property bool sel: index === root.playerIndex

                width: Math.min(82, pChipTxt.implicitWidth + 14)
                height: 19
                radius: 5
                color: sel ? Theme.accent
                     : (pChipMa.containsMouse ? Theme.hover : Theme.surface)
                border.width: 1
                border.color: sel ? Theme.accent : Theme.border
                scale: pChipMa.pressed ? 0.94 : 1
                Behavior on color { ColorAnimation { duration: 150 } }
                Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                Text {
                  id: pChipTxt
                  anchors.centerIn: parent
                  width: parent.width - 8
                  horizontalAlignment: Text.AlignHCenter
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: pChip.modelData.identity || ("Player " + (pChip.index + 1))
                  font.family: Theme.font
                  font.bold: pChip.sel
                  font.pixelSize: 9
                  color: pChip.sel ? Theme.deep : (pChipMa.containsMouse ? Theme.text : Theme.muted)
                }

                MouseArea {
                  id: pChipMa
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    if (pChip.index === root.playerIndex) return;
                    const delta = pChip.index > root.playerIndex ? 1 : -1;
                    root.manual = true;
                    root.playerIndex = pChip.index;
                    root.slideAnimate = false;
                    root.slideOfs = -delta * 28;
                    Qt.callLater(function() { root.slideAnimate = true; root.slideOfs = 0; });
                  }
                }
              }
            }
          }

          // ----- art + track info -----
          Row {
            width: parent.width
            spacing: 10

            Rectangle {
              width: 58; height: 58; radius: 8
              color: Theme.surface
              border.width: 1
              border.color: Theme.border

              Text {
                anchors.centerIn: parent
                visible: !root.hasArt || art.status !== Image.Ready
                text: "󰎈"
                font.family: Theme.font
                font.pixelSize: 22
                color: Theme.muted
              }

              Image {
                id: art
                anchors.fill: parent
                anchors.margins: 1
                visible: root.hasArt
                asynchronous: true
                fillMode: Image.PreserveAspectCrop
                source: root.hasArt ? root.player.trackArtUrl : ""
                sourceSize.width: 116
                sourceSize.height: 116
                opacity: status === Image.Ready ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                layer.enabled: root.hasArt
                layer.effect: OpacityMask {
                  maskSource: Rectangle {
                    width: 56; height: 56; radius: 7
                  }
                }
              }
            }

            Column {
              anchors.verticalCenter: parent.verticalCenter
              width: col.width - 58 - 10
              spacing: 3

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.player && root.player.trackTitle ? root.player.trackTitle : "Nothing playing"
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 12
                color: Theme.text
              }

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: root.player && root.player.trackArtist ? root.player.trackArtist : ""
                visible: text !== ""
                font.family: Theme.font
                font.pixelSize: 10
                color: Theme.muted
              }

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                visible: root.player !== null && root.players.length === 1
                text: root.player ? root.player.identity : ""
                font.family: Theme.font
                font.pixelSize: 9
                color: Theme.idleText
              }
            }
          }

          // ----- seekable progress bar -----
          Column {
            visible: root.hasProgress
            width: parent.width
            spacing: 4

            Item {
              id: seekWrap
              width: parent.width
              height: 12

              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: seekMa.containsMouse || seekMa.pressed ? 6 : 4
                radius: height / 2
                color: Theme.surface
                Behavior on height { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

                Rectangle {
                  width: Math.max(0, Math.min(parent.width, parent.width * root.progFrac))
                  height: parent.height
                  radius: parent.radius
                  color: Theme.accent
                  Behavior on width { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                }

                Rectangle {
                  x: Math.max(0, Math.min(parent.width, parent.width * root.progFrac)) - width / 2
                  anchors.verticalCenter: parent.verticalCenter
                  width: 10; height: 10; radius: 5
                  color: Theme.text
                  scale: seekMa.containsMouse || seekMa.pressed ? 1 : 0
                  Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                }
              }

              MouseArea {
                id: seekMa
                anchors.fill: parent
                hoverEnabled: true
                enabled: root.player !== null && root.player.canSeek && root.trackLen > 0
                cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                onPressed: mouse => applySeek(mouse.x)
                onPositionChanged: mouse => { if (pressed) applySeek(mouse.x); }

                function applySeek(mx) {
                  if (!root.player || width <= 0 || root.trackLen <= 0) return;
                  const f = Math.max(0, Math.min(1, mx / width));
                  root.player.position = f * root.trackLen;
                  root.posTick++;
                }
              }
            }

            Item {
              width: parent.width
              height: 11

              Text {
                anchors.left: parent.left
                text: root.fmtTime(root.curPos)
                font.family: Theme.font
                font.pixelSize: 9
                color: Theme.muted
              }

              Text {
                anchors.right: parent.right
                text: root.fmtTime(root.trackLen)
                font.family: Theme.font
                font.pixelSize: 9
                color: Theme.muted
              }
            }
          }

          // ----- controls -----
          component Ctrl: Rectangle {
            id: ctrl

            property string glyph
            property bool dim: false
            signal activated

            width: 34
            height: 28
            radius: 7
            color: !ctrl.dim && ctrlMa.containsMouse ? Theme.hover : "transparent"
            scale: ctrlMa.pressed ? 0.9 : (!ctrl.dim && ctrlMa.containsMouse ? 1.08 : 1)
            Behavior on color { ColorAnimation { duration: 150 } }
            Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

            Text {
              anchors.centerIn: parent
              text: ctrl.glyph
              font.family: Theme.font
              font.bold: true
              font.pixelSize: 13
              color: ctrl.dim ? Theme.idleText : (ctrlMa.containsMouse ? Theme.accent : Theme.text)
              Behavior on color { ColorAnimation { duration: 150 } }
            }

            MouseArea {
              id: ctrlMa
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: ctrl.dim ? Qt.ArrowCursor : Qt.PointingHandCursor
              onClicked: ctrl.activated()
            }
          }

          Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 8

            Ctrl {
              glyph: "󰒮"
              dim: !(root.player && root.player.canGoPrevious)
              onActivated: if (root.player && root.player.canGoPrevious) root.player.previous()
            }

            Rectangle {
              width: 46; height: 30; radius: 8
              color: playMa.containsMouse ? Theme.accent : Theme.surface
              border.width: 1
              border.color: playMa.containsMouse ? Theme.accent : Theme.border
              scale: playMa.pressed ? 0.92 : (playMa.containsMouse ? 1.07 : 1)
              Behavior on color { ColorAnimation { duration: 160 } }
              Behavior on border.color { ColorAnimation { duration: 160 } }
              Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

              Text {
                anchors.centerIn: parent
                text: root.playing ? "󰏤" : "󰐊"
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 15
                color: playMa.containsMouse ? Theme.deep : Theme.text
                Behavior on color { ColorAnimation { duration: 160 } }
              }

              MouseArea {
                id: playMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: if (root.player) root.player.togglePlaying()
              }
            }

            Ctrl {
              glyph: "󰒭"
              dim: !(root.player && root.player.canGoNext)
              onActivated: if (root.player && root.player.canGoNext) root.player.next()
            }
          }
        }
      }
    }

    // full-panel wheel catcher (no buttons, so clicks still reach the controls;
    // no hover, so it doesn't steal the hover above): scrolling anywhere over
    // the panel switches media
    MouseArea {
      anchors.fill: parent
      acceptedButtons: Qt.NoButton
      onWheel: wheel => {
        wheel.accepted = true;
        root.requestSwitch(wheel.angleDelta.y > 0 ? 1 : -1);
      }
    }
  }
}
