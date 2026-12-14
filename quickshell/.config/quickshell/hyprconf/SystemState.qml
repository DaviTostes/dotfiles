pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Shell-wide system state: Caffeine (systemd-inhibit idle lock), screen
// recording monitor (wf-recorder via `fish -c record`), and session actions.
Item {
    id: root

    // ----- Caffeine (inhibits hypridle via logind idle inhibitor) -----
    property bool caffeine: false

    function toggleCaffeine() { root.caffeine = !root.caffeine; }

    Process {
        id: caffeineProc
        running: root.caffeine
        command: ["systemd-inhibit", "--what=idle", "--who=Quickshell",
                  "--why=Caffeine mode active", "--mode=block", "sleep", "infinity"]
        onExited: if (root.caffeine) root.caffeine = false
    }

    // ----- Screen recording (tracks wf-recorder started by `fish -c record`) -----
    property bool recording: false
    property double recordStartMs: 0
    property int recordSeconds: 0

    readonly property string recordClock: {
        const m = Math.floor(root.recordSeconds / 60);
        const s = root.recordSeconds % 60;
        return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s;
    }

    function toggleRecording() {
        Quickshell.execDetached(["fish", "-c", "record"]);
        // re-check quickly so the bar pill responds right away
        recRecheck.restart();
    }

    Timer {
        id: recRecheck
        interval: 450
        onTriggered: if (!recCheckProc.running) recCheckProc.running = true
    }

    Timer {
        interval: 1500
        running: true
        repeat: true
        onTriggered: if (!recCheckProc.running) recCheckProc.running = true
    }

    Timer {
        interval: 1000
        running: root.recording
        repeat: true
        onTriggered: {
            if (root.recordStartMs > 0)
                root.recordSeconds = Math.max(0, Math.floor((Date.now() - root.recordStartMs) / 1000));
        }
    }

    Process {
        id: recCheckProc
        command: ["pgrep", "-x", "wf-recorder"]
        onExited: code => {
            const active = code === 0;
            if (active && !root.recording) {
                root.recordStartMs = Date.now();
                root.recordSeconds = 0;
            } else if (!active && root.recording) {
                root.recordStartMs = 0;
                root.recordSeconds = 0;
            }
            root.recording = active;
        }
    }

    // ----- Session / Power actions -----
    function lock() { Quickshell.execDetached(["hyprlock"]); }
    function suspend() { Quickshell.execDetached(["systemctl", "suspend"]); }
    function reboot() { Quickshell.execDetached(["systemctl", "reboot"]); }
    function poweroff() { Quickshell.execDetached(["systemctl", "poweroff"]); }
    function reloadShell() {
        Quickshell.execDetached(["sh", "-c",
            "killall quickshell 2>/dev/null; sleep 0.4; setsid -f quickshell"]);
    }

    Component.onCompleted: recCheckProc.running = true
}
