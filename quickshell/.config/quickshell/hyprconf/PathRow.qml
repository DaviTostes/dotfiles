import QtQuick
import QtQuick.Dialogs
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "Conf.js" as Conf

// Path entry + browse button. The typed path is checked for existence
// (debounced via test -f): ok border when valid, error border when not.
RowLayout {
    id: root

    property string path: ""
    signal picked(string p)

    readonly property int validity: {
        const t = entry.text.trim();
        if (t === "") return 0;
        return root.exists ? 1 : 2;
    }

    property bool exists: false

    spacing: 6

    TextEntry {
        id: entry
        Layout.fillWidth: true
        Layout.minimumWidth: 160
        text: root.path
        placeholderText: "/path/to/image.png"
        validity: root.validity
        onTextChanged: {
            root.exists = false;
            debounce.restart();
        }
        onEditingFinished: {
            if (text !== root.path) root.picked(text);
            text = Qt.binding(() => root.path);
        }
    }

    Timer {
        id: debounce
        interval: 400
        onTriggered: root.runCheck()
    }

    function runCheck() {
        const p = Conf.expandPath(entry.text.trim(), Quickshell.env("HOME"));
        if (p === "") { root.exists = false; return; }
        if (checkProc.running) {
            checkProc.pending = p;
            return;
        }
        checkProc.pending = "";
        checkProc.target = p;
        checkProc.command = ["test", "-f", p];
        checkProc.running = true;
    }

    Process {
        id: checkProc
        property string target: ""
        property string pending: ""
        onExited: code => {
            if (checkProc.target === Conf.expandPath(entry.text.trim(), Quickshell.env("HOME")))
                root.exists = code === 0;
            if (checkProc.pending !== "") {
                checkProc.pending = "";
                root.runCheck();
            }
        }
    }

    TextButton {
        label: "\uf07c browse"
        tooltip: "Browse…"
        onClicked: {
            // suspend the bar's fullscreen catcher while the dialog is up
            HyprSettings.modalDialogOpen = true;
            dialog.open();
        }
    }

    FileDialog {
        id: dialog
        nameFilters: ["Images (*.png *.jpg *.jpeg *.webp *.bmp *.gif *.avif)", "All files (*)"]
        currentFolder: Conf.fileUrl(Quickshell.env("HOME") + "/Pictures", Quickshell.env("HOME"))
        onAccepted: {
            HyprSettings.modalDialogOpen = false;
            const p = Conf.urlToPath(selectedFile);
            const slash = p.lastIndexOf("/");
            const dir = slash > 0 ? p.substring(0, slash) : "/";
            // remember the folder for the next browse
            dialog.currentFolder = Conf.fileUrl(dir, Quickshell.env("HOME"));
            root.picked(Conf.homeRel(p, Quickshell.env("HOME")));
        }
        onRejected: HyprSettings.modalDialogOpen = false
    }
}
