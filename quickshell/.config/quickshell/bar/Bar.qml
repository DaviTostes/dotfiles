import Quickshell
import Quickshell.Hyprland
import QtQuick
import QtQuick.Shapes
import "../hyprconf"

// One opaque bar frame around the whole monitor, flush to the edges, with
// rounded outer corners and concave inner corners so it reads as a single
// rounded border:
//
//   top     workspaces · clock + notifications · tray · github · Arch Control Center
//   right   media wave
//   left    (empty)
//   bottom  (empty)
//
// The four edges are separate PanelWindows that each reserve their strip, so
// windows never slide underneath. The component root is a Scope: shell.qml
// instantiates one per monitor and routes the keybind IPC calls here.
Scope {
  id: root

  required property var screen

  // ----- geometry (px) ---------------------------------------------------
  readonly property int topBarH: 28
  readonly property int sideBarW: 28
  readonly property int thinW: 8         // thin left/bottom edges
  readonly property int radius: 8        // inner corner radius

  // ----- panel state (lives on the top bar's Arch Control Center button) --
  property bool panelOpen: false
  property int settingsTab: 0

  // =======================================================================
  //  top edge
  // =======================================================================
  PanelWindow {
    id: topBar

    screen: root.screen
    anchors { top: true; left: true; right: true }
    implicitHeight: root.topBarH
    color: "transparent"
    exclusiveZone: root.topBarH
    // holds the keyboard while any top-bar dropdown is open (Esc / Ctrl+1-5)
    focusable: trayPill.menuOpen || root.panelOpen || githubPill.panelOpen || clockPill.calOpen
    // exposed for HyprConfig (it reads `barWindow.settingsTab`)
    property int settingsTab: root.settingsTab
    function setSettingsTab(i) { root.settingsTab = i; }

    Rectangle {
      anchors.fill: parent
      color: Theme.bg
    }

    // full-screen catcher: closes the Control Center on an outside click
    // (suspended while a native file dialog is open — its clicks must pass)
    Catcher {
      screen: root.screen
      active: root.panelOpen && !HyprSettings.modalDialogOpen
      onClicked: root.closeSettings()
    }

    Workspaces {
      anchors.left: parent.left
      anchors.leftMargin: 8
      anchors.verticalCenter: parent.verticalCenter
      monitor: Hyprland.monitorFor(root.screen)
      color: "transparent"
    }

    Clock {
      id: clockPill
      anchors.centerIn: parent
      color: "transparent"
      onToggleRequested: root.toggleNotifPanel()
    }

    AssistantPill {
      id: assistantPill
      anchors.left: clockPill.right
      anchors.leftMargin: 4
      anchors.verticalCenter: parent.verticalCenter
      color: "transparent"
    }

    Row {
      anchors.right: parent.right
      // leave the rightmost sideBarW px for the Arch Control Center trigger, plus a gap
      anchors.rightMargin: root.sideBarW + 6
      anchors.verticalCenter: parent.verticalCenter
      spacing: 7

      StatusIndicators { anchors.verticalCenter: parent.verticalCenter }
      Tray { id: trayPill; color: "transparent" }
      GithubPill {
        id: githubPill
        color: "transparent"
        onToggleRequested: root.toggleGithub()
      }
      Battery { color: "transparent" }
    }

    // Arch logo trigger in the top-right square:
    //   left-click: toggle unified Control Center (Audio + Wi-Fi + BT + VPN + Appearance)
    //   right-click: toggle master mute · scroll: step master volume
    Pill {
      id: archBtn

      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: root.sideBarW
      height: root.topBarH
      color: "transparent"
      pillOpen: root.panelOpen

      Text {
        anchors.centerIn: parent
        text: "\uf303"        // Arch Linux (Nerd Font)
        font.family: Theme.font
        font.pixelSize: 16
        color: Audio.muted ? Theme.err
             : (root.panelOpen || archMa.containsMouse ? Theme.text : Theme.accent)
        scale: archMa.pressed ? 0.9 : (archMa.containsMouse ? 1.08 : 1)
        Behavior on color { ColorAnimation { duration: 180 } }
        Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
      }

      // subtle mute marker when audio is muted
      Rectangle {
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 4
        width: 5
        height: 5
        radius: 2.5
        color: Theme.err
        scale: Audio.muted ? 1 : 0
        Behavior on scale { NumberAnimation { duration: 150; easing.type: Easing.OutBack } }
      }

      MouseArea {
        id: archMa
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onClicked: mouse => {
          if (mouse.button === Qt.RightButton) {
            Audio.toggleMute();
            return;
          }
          const open = !root.panelOpen;
          if (open) root.closeDockedPanels();
          root.panelOpen = open;
        }
        onWheel: wheel => Audio.stepVolume(wheel.angleDelta.y > 0 ? 0.05 : -0.05)
      }

      Tip {
        target: archBtn
        shown: archMa.containsMouse && !root.panelOpen
        text: "Control Center"
        subtitle: (Audio.muted ? "muted" : "vol " + Audio.volume + "%")
            + " · scroll: vol · r-click: mute"
      }
    }

    // unified Control Center dropdown, anchored below topBar at the top-right
    HyprConfig {
      id: hyprConfig
      barWindow: topBar
      pill: archBtn
      sideGap: root.sideBarW
      panelOpen: root.panelOpen
      dnd: Notifs.dnd
      onCloseRequested: root.closeSettings()
      onToggleDndRequested: Notifs.dnd = !Notifs.dnd
    }

    // native toast popups for incoming notifications (Notifs server) — pinned
    // to this bar's monitor and clear of the frame's reserved strips
    Toasts {
      screen: root.screen
      topGap: root.topBarH + 8
      rightGap: root.sideBarW + 8
    }
  }

  // =======================================================================
  //  bottom edge (thin)
  // =======================================================================
  PanelWindow {
    screen: root.screen
    anchors { bottom: true; left: true; right: true }
    implicitHeight: root.thinW
    color: Theme.bg
    exclusiveZone: root.thinW
  }

  // =======================================================================
  //  left edge (thin, empty)
  // =======================================================================
  PanelWindow {
    screen: root.screen
    anchors { left: true; top: true; bottom: true }
    implicitWidth: root.thinW
    color: Theme.bg
    exclusiveZone: root.thinW
  }

  // =======================================================================
  //  right edge (media wave)
  // =======================================================================
  PanelWindow {
    id: sideBar

    screen: root.screen
    anchors { right: true; top: true; bottom: true }
    implicitWidth: root.sideBarW
    color: "transparent"
    exclusiveZone: root.sideBarW

    Rectangle {
      anchors.fill: parent
      color: Theme.bg
    }

    // media soundwave, vertically centered; hover opens the player panel
    Player {
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: parent.right
      color: "transparent"
    }
  }

  // =======================================================================
  //  inner corner fillets (fuse the four edges)
  // =======================================================================
  EdgeCorner { screen: root.screen; corner: 0; radius: root.radius; edgeX: root.thinW; edgeY: root.topBarH }
  EdgeCorner { screen: root.screen; corner: 1; radius: root.radius; edgeX: root.sideBarW; edgeY: root.topBarH }
  EdgeCorner { screen: root.screen; corner: 2; radius: root.radius; edgeX: root.sideBarW; edgeY: root.thinW }
  EdgeCorner { screen: root.screen; corner: 3; radius: root.radius; edgeX: root.thinW; edgeY: root.thinW }

  // =======================================================================
  //  IPC bridge entry points (shell.qml routes keybind calls here)
  // =======================================================================

  // The calendar, github and settings dropdowns all unfold over the same part
  // of the screen. Opening one from the IPC bridge closes the others first, so
  // two of them can never be stacked.
  function closeDockedPanels() {
    root.closeSettings();
    clockPill.calOpen = false;
    githubPill.panelOpen = false;
  }

  function toggleGithub() {
    if (githubPill.panelOpen) {
      githubPill.panelOpen = false;
      return;
    }
    root.closeDockedPanels();
    githubPill.panelOpen = true;
  }

  function closeGithub() { githubPill.panelOpen = false; }

  // SUPER+SHIFT+B / SUPER+SHIFT+W / SUPER+SHIFT+V → settings on a tab
  function openSettings(name) {
    const i = hyprConfig.tabIndex(name);
    root.settingsTab = i >= 0 ? i : 0;
    root.closeDockedPanels();
    root.panelOpen = true;
  }

  function closeSettings() {
    root.panelOpen = false;
    if (HyprSettings.galleryHost === hyprConfig) HyprSettings.galleryOpen = false;
  }

  // notifications live in the clock pill's calendar panel (per-bar state)
  function toggleNotifPanel() {
    const open = !clockPill.calOpen;
    if (open) root.closeDockedPanels();
    clockPill.calOpen = open;
  }
}
