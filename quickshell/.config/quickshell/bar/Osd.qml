import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import QtQuick.Layouts
import "../hyprconf"

// Native volume & mute OSD (replaces swayosd-server).
// Reacts automatically to PipeWire default sink volume/mute changes, shows at
// the bottom-center of the focused monitor, and passes all mouse input through.
PanelWindow {
  id: root

  property bool shown: false
  property bool ready: false
  property int lastVol: -1
  property bool lastMuted: false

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
  visible: root.shown || hideTimer.running
  color: "transparent"

  anchors { bottom: true }
  margins { bottom: 56 }
  implicitWidth: 248
  implicitHeight: 54
  exclusionMode: ExclusionMode.Ignore
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.namespace: "quickshell-osd"
  // never intercept mouse clicks
  mask: Region {}

  // brief startup grace so initial PipeWire sync doesn't flash the OSD on boot
  Timer {
    interval: 1500
    running: true
    onTriggered: {
      root.lastVol = Audio.volume;
      root.lastMuted = Audio.muted;
      root.ready = true;
    }
  }

  Timer {
    id: autoHide
    interval: 1500
    onTriggered: {
      root.shown = false;
      hideTimer.restart();
    }
  }

  Timer { id: hideTimer; interval: 220 }

  function pop() {
    if (!root.ready) return;
    hideTimer.stop();
    root.shown = true;
    autoHide.restart();
  }

  Connections {
    target: Audio
    function onVolumeChanged() {
      if (!root.ready) return;
      if (Audio.volume === root.lastVol) return;
      root.lastVol = Audio.volume;
      root.pop();
    }
    function onMutedChanged() {
      if (!root.ready) return;
      if (Audio.muted === root.lastMuted) return;
      root.lastMuted = Audio.muted;
      root.pop();
    }
  }

  readonly property real frac: Math.max(0, Math.min(1.5, Audio.volume / 100.0)) / 1.5
  readonly property bool boosted: !Audio.muted && Audio.volume > 100

  Rectangle {
    anchors.fill: parent
    anchors.margins: 4
    radius: 12
    color: Theme.bg
    border.width: 1
    border.color: Audio.muted ? Qt.alpha(Theme.err, 0.55) : Theme.border

    opacity: root.shown ? 1 : 0
    scale: root.shown ? 1.0 : 0.94
    Behavior on opacity { NumberAnimation { duration: 170; easing.type: Easing.OutCubic } }
    Behavior on scale { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
    Behavior on border.color { ColorAnimation { duration: 160 } }
    transform: Translate {
      y: root.shown ? 0 : 12
      Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
    }

    RowLayout {
      anchors.fill: parent
      anchors.leftMargin: 14
      anchors.rightMargin: 14
      spacing: 12

      Text {
        Layout.preferredWidth: 18
        Layout.alignment: Qt.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        text: Audio.volumeIcon(Audio.volume, Audio.muted)
        font.family: Theme.font
        font.pixelSize: 16
        color: Audio.muted ? Theme.err : (root.boosted ? Theme.err : Theme.accent)
        Behavior on color { ColorAnimation { duration: 160 } }
      }

      // animated progress bar with 100% unity mark
      Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 7
        Layout.alignment: Qt.AlignVCenter
        radius: 3.5
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        Rectangle {
          x: Math.round(parent.width * (1.0 / 1.5))
          anchors.verticalCenter: parent.verticalCenter
          width: 1
          height: parent.height + 6
          color: Qt.alpha(Theme.muted, 0.45)
        }

        Rectangle {
          width: Math.max(0, Math.min(parent.width, parent.width * root.frac))
          height: parent.height
          radius: parent.radius
          color: Audio.muted ? Theme.paused
               : root.boosted ? Theme.err
               : Theme.accent
          Behavior on width { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
          Behavior on color { ColorAnimation { duration: 160 } }
        }
      }

      Text {
        Layout.preferredWidth: 36
        Layout.alignment: Qt.AlignVCenter
        horizontalAlignment: Text.AlignRight
        text: Audio.muted ? "mute" : Audio.volume + "%"
        font.family: Theme.font
        font.bold: true
        font.pixelSize: 11
        color: Audio.muted || root.boosted ? Theme.err : Theme.text
        Behavior on color { ColorAnimation { duration: 160 } }
      }
    }
  }
}
