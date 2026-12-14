import Quickshell
import Quickshell.Services.UPower
import QtQuick
import "../hyprconf"

Pill {
  id: root

  readonly property UPowerDevice dev: UPower.displayDevice
  readonly property bool ready: dev !== null && dev.ready
  // UPowerDevice.percentage is normalized in [0.0, 1.0]
  readonly property int pct: ready ? Math.max(0, Math.min(100, Math.round(dev.percentage * 100))) : 0
  readonly property bool charging: dev !== null && (
      dev.state === UPowerDeviceState.Charging
      || dev.state === UPowerDeviceState.PendingCharge
      || dev.state === UPowerDeviceState.FullyCharged)

  visible: dev !== null && dev.isLaptopBattery
  implicitWidth: label.implicitWidth + 16

  Text {
    id: label
    anchors.centerIn: parent
    font.family: Theme.font
    font.bold: true
    font.pixelSize: 12
    color: root.charging || root.pct > 15 ? Theme.accent : Theme.err
    Behavior on color { ColorAnimation { duration: 200 } }

    // soft pulse while discharging low
    SequentialAnimation on opacity {
      loops: Animation.Infinite
      alwaysRunToEnd: true
      running: root.ready && !root.charging && root.pct <= 15
      NumberAnimation { to: 0.35; duration: 600 }
      NumberAnimation { to: 1; duration: 600 }
    }

    text: {
      if (!root.ready) return "";
      if (root.charging) return "󱐋";
      const icons = ["󰂎", "󰁼", "󰁿", "󰂁", "󰁹"];
      return icons[Math.min(4, Math.floor(root.pct / 20))];
    }
  }

  MouseArea {
    id: hover
    anchors.fill: parent
    hoverEnabled: true
  }

  Tip {
    target: root
    shown: hover.containsMouse && root.ready
    text: root.pct + "%"
  }
}
