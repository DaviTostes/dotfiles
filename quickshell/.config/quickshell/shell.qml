//@ pragma UseQApplication
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import "bar"
import "hyprconf"

Scope {
  id: root

  // bars by monitor name — the IPC bridge routes keybind calls to the
  // focused monitor's bar (panels are per-bar; a per-instance IpcHandler
  // would duplicate the target across monitors)
  property var bars: ({})

  Variants {
    model: Quickshell.screens;

    delegate: Component {
      Bar {
        id: bar

        required property var modelData
        property string monName: ""
        screen: modelData

        Component.onCompleted: {
          const m = Hyprland.monitorFor(screen);
          if (m) {
            bar.monName = m.name;
            root.bars[m.name] = bar;
          }
        }
        Component.onDestruction: {
          if (bar.monName !== "" && root.bars[bar.monName] === bar)
            delete root.bars[bar.monName];
        }
      }
    }
  }

  // Super+Space app launcher. One instance for all monitors — it moves
  // itself to the focused monitor when opened (see Launcher.openFocused),
  // so unlike the bars it is not part of the Variants above.
  Launcher {
    id: launcher
    onRunAction: action => {
      const m = Hyprland.focusedMonitor;
      const bar = m ? root.bars[m.name] : null;
      if (action === "assistant") {
        Assistant.toggle();
      } else if (action.startsWith("settings:")) {
        if (bar) bar.openSettings(action.slice(9));
      } else if (action === "github") {
        if (bar) bar.toggleGithub();
      } else if (action === "notifs") {
        if (bar) bar.toggleNotifPanel();
      } else if (action === "clipboard") {
        clipboard.toggle();
      } else if (action === "toggle:dnd") {
        Notifs.dnd = !Notifs.dnd;
      } else if (action === "toggle:caffeine") {
        SystemState.toggleCaffeine();
      } else if (action === "toggle:record") {
        SystemState.toggleRecording();
      } else if (action === "toggle:mute") {
        Audio.toggleMute();
      } else if (action === "sys:lock") {
        SystemState.lock();
      } else if (action === "sys:suspend") {
        SystemState.suspend();
      } else if (action === "sys:reboot") {
        SystemState.reboot();
      } else if (action === "sys:poweroff") {
        SystemState.poweroff();
      } else if (action === "sys:reload") {
        SystemState.reloadShell();
      }
    }
  }

  // Super+Alt+Space clipboard history (same fullscreen-overlay trick).
  ClipHistory {
    id: clipboard
  }

  // Monkeytype-style typing test, shown in the middle of the desktop while the
  // focused workspace has no windows. `qs ipc call typetest toggle` (or the
  // widget's hide button) turns it on/off; the choice persists.
  TypeTest {
    id: typeTest
  }

  // Native volume/mute OSD (follows focused monitor, replaces swayosd-server).
  Osd {
    id: osd
  }

  // Gemini 4 Live voice assistant Dynamic Island HUD (SUPER+A) + pointer FX overlay.
  AssistantHud {
    id: assistantHud
  }
  AssistantOverlay {
    id: assistantOverlay
  }

  // global keybind bridge — hyprland.lua: SUPER+N → `qs ipc call notifs
  // toggle` (calendar panel with notifications)
  IpcHandler {
    target: "notifs"

    function toggle() {
      const m = Hyprland.focusedMonitor;
      const bar = m ? root.bars[m.name] : null;
      if (bar) bar.toggleNotifPanel();
    }

    function clear() { Notifs.clearAll(); }
  }

  // GitHub pill: `qs ipc call github toggle` (SUPER+SHIFT+G)
  IpcHandler {
    target: "github"

    function toggle() {
      const m = Hyprland.focusedMonitor;
      const bar = m ? root.bars[m.name] : null;
      if (bar) bar.toggleGithub();
    }

    function close() {
      for (const k in root.bars) root.bars[k].closeGithub();
    }

    function status(): string {
      return "prs=" + Github.prCount + " unread=" + Github.unreadCount
          + " runs=" + Github.runningCount + " loading=" + Github.loading
          + " panels=" + Github.panelsOpen
          + " repos=" + Github.recentRepos.length
          + " error=" + (Github.error === "" ? "none" : Github.error);
    }

    function repos(): string { return Github.recentRepos.join(","); }
  }

  // SUPER+Space — app launcher (replaces wofi --show drun)
  IpcHandler {
    target: "launcher"

    function toggle() {
      // the two overlays are both fullscreen + Exclusive: never stack them
      if (!launcher.open) clipboard.close();
      launcher.toggle();
    }

    function close() { launcher.close(); }

    // wipes the frecency history (usage ordering)
    function clearUsage() { launcher.clearUsage(); }
  }

  // SUPER+ALT+Space — clipboard history (replaces wofi -S dmenu)
  IpcHandler {
    target: "clipboard"

    function toggle() {
      if (!clipboard.open) launcher.close();
      clipboard.toggle();
    }

    function close() { clipboard.close(); }
  }

  // desk typing test on/off (the dock's type tab does the same)
  IpcHandler {
    target: "typetest"

    function toggle() { typeTest.view = typeTest.view === 0 ? -1 : 0; }
    function enable() { typeTest.view = 0; }
    function disable() { if (typeTest.view === 0) typeTest.view = -1; }
  }

  // Gemini 4 Live voice assistant (`qs ipc call assistant toggle`, SUPER+A)
  IpcHandler {
    target: "assistant"

    function toggle() { Assistant.toggle(); }
    function open() { Assistant.openSession(); }
    function close() { Assistant.closeSession(); }
    function minimize() { Assistant.minimize(); }
    function restore() { Assistant.restore(); }
    function interrupt() { Assistant.interrupt(); }
    function status(): string {
      return "open=" + Assistant.open + " minimized=" + Assistant.minimized
          + " state=" + Assistant.state + " voice=" + Assistant.voice
          + " volume=" + Assistant.volume + " muted=" + Assistant.micMuted
          + " needKey=" + Assistant.needKey;
    }
  }

  // Control Center dropdown, straight on a tab by name: `qs ipc call settings
  // open audio|wifi|bluetooth|vpn|appearance` (SUPER+SHIFT+B / W / V).
  // Tab names live in HyprConfig.tabs.
  IpcHandler {
    target: "settings"

    function open(tab: string) {
      const m = Hyprland.focusedMonitor;
      const bar = m ? root.bars[m.name] : null;
      if (bar) bar.openSettings(tab);
    }

    function close() {
      for (const k in root.bars) root.bars[k].closeSettings();
    }
  }
}
