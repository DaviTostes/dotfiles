import QtQuick
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Io
import "Conf.js" as Conf

// Thumbnail gallery of a wallpaper directory. Click a thumbnail to apply
// it to the row that opened the grid. Files are listed with find(1)
// (sorted by mtime, newest first) so it works for any reachable path.
Rectangle {
    id: root

    // currently applied path (absolute or ~/ relative) for the highlight
    property string picked: ""
    signal chosen(string p)

    // only scan/render while the gallery is open. It used to run find(1) and
    // decode every thumbnail at shell start, for a popup nobody had opened.
    property bool animate: true

    property string dir: HyprSettings.wallpaperDir
    readonly property string homeDir: Quickshell.env("HOME")
    readonly property string dirPath: Conf.expandPath(dir, root.homeDir)

    implicitWidth: 200
    implicitHeight: 250
    radius: 6
    color: Theme.surface
    border.color: Theme.border

    function load() {
        if (!root.animate) return;
        root.loading = true;
        scanTimer.restart();
    }

    function startScan() {
        if (!root.animate) { root.loading = false; return; }
        const dir = root.dirPath;
        if (dir === "") {
            items.clear();
            root.loading = false;
            return;
        }
        if (listProc.running) {
            listProc.rescan = true;
            return;
        }
        listProc.rescan = false;
        listProc.scannedDir = dir;
        // prefix relative leading-dash paths with "./" so find(1) never parses them as options
        const safeDir = dir.startsWith("-") ? ("./" + dir) : dir;
        listProc.command = ["sh", "-c",
            "find -L \"$1\" -maxdepth 1 -type f \\( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg'"
            + " -o -iname '*.webp' -o -iname '*.bmp' -o -iname '*.gif' -o -iname '*.avif' \\)"
            + " -printf '%T@\\t%p\\n' 2>/dev/null | sort -rn | cut -f2",
            "sh", safeDir];
        listProc.running = true;
    }

    Timer {
        id: scanTimer
        interval: 200
        onTriggered: root.startScan()
    }

    onDirPathChanged: root.load()
    onAnimateChanged: {
        if (root.animate) root.load();
        else items.clear();
    }
    Component.onCompleted: root.load()

    Process {
        id: listProc
        property string scannedDir: ""
        property bool rescan: false
        stdout: StdioCollector {
            onStreamFinished: {
                if (listProc.rescan) {
                    root.startScan();
                    return;
                }
                root.loading = false;
                // the gallery was closed or switched dirs while find(1) ran: drop stale output
                if (!root.animate || listProc.scannedDir !== root.dirPath) return;
                const lines = text.trim().split("\n").filter(l => l !== "");
                items.clear();
                for (const l of lines) items.append({ p: Conf.homeRel(l, root.homeDir) });
            }
        }
    }

    property bool loading: false

    Column {
        anchors.fill: parent
        anchors.margins: 8
        spacing: 8

        Row {
            id: dirRow
            width: parent.width
            spacing: 6

            TextEntry {
                id: dirEntry
                width: parent.width - refreshBtn.width - 6
                text: root.dir
                placeholderText: "/path/to/wallpapers"
                onEditingFinished: {
                    const next = text.trim();
                    if (next !== "" && next !== root.dir) HyprSettings.wallpaperDir = next;
                    text = Qt.binding(() => root.dir);
                }
            }

            TextButton {
                id: refreshBtn
                label: "\uf2f9"
                textSize: 13
                tooltip: "Refresh"
                onClicked: root.load()
            }
        }

        Item {
            width: parent.width
            height: parent.height - dirRow.height - 8

            GridView {
                id: view
                anchors.fill: parent
                // keep the last column clear of the scrollbar
                anchors.rightMargin: 10
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // thumbnails grow with the panel instead of leaving a dead
                // strip on the right: aim for ~130px cells, 2..8 columns
                readonly property int cols:
                    Math.max(2, Math.min(8, Math.floor((width + 8) / 130)))
                cellWidth: cols > 0 ? width / cols : 104
                cellHeight: Math.round(cellWidth * 0.64)
                model: items

                ScrollBar.vertical: ScrollBar {
                    id: vbar

                    policy: ScrollBar.AsNeeded
                    width: 6

                    contentItem: Rectangle {
                        implicitWidth: 6
                        radius: 3
                        color: vbar.pressed ? Theme.accent2 : Theme.border
                        opacity: vbar.policy === ScrollBar.AlwaysOff ? 0
                               : (vbar.active ? 0.9 : 0.55)
                        Behavior on color { ColorAnimation { duration: 150 } }
                    }

                    background: Item { }
                }

                delegate: Item {
                    id: cell
                    required property string p

                    // animated GIFs get a distinct outline + badge so they are
                    // easy to spot in the grid
                    readonly property bool isGif: /\.gif$/i.test(cell.p)

                    width: view.cellWidth - 8
                    height: view.cellHeight - 8

                    Rectangle {
                        id: thumb
                        anchors.fill: parent
                        radius: 5
                        color: Theme.deep
                        clip: true
                        border.width: (selected || cell.isGif) ? 2 : 1
                        border.color: selected ? Theme.accent
                                     : (cellMa.containsMouse ? Theme.accent2
                                     : (cell.isGif ? Theme.live : Theme.border))

                        readonly property bool selected:
                            Conf.expandPath(cell.p, root.homeDir)
                            === Conf.expandPath(root.picked, root.homeDir)

                        WallpaperImage {
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectCrop
                            // decode only while the gallery is open; closing
                            // it frees every thumbnail
                            source: root.animate
                                ? Conf.fileUrl(cell.p, root.homeDir) : ""
                            sourceSize.width: 240
                            animate: root.animate
                            scale: cellMa.containsMouse ? 1.06 : 1
                            Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        }

                        // GIF badge (bottom-right)
                        Rectangle {
                            visible: cell.isGif
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 4
                            width: gifLabel.implicitWidth + 8
                            height: 14
                            radius: 3
                            color: Theme.live

                            Text {
                                id: gifLabel
                                anchors.centerIn: parent
                                text: "GIF"
                                font.family: Theme.font
                                font.bold: true
                                font.pixelSize: 8
                                color: Theme.deep
                            }
                        }

                        MouseArea {
                            id: cellMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.chosen(cell.p)
                            // a MouseArea swallows wheel events, which killed
                            // scrolling over the thumbnails: hand them back
                            onWheel: wheel => { wheel.accepted = false; }
                        }
                    }
                }
            }

            Text {
                visible: items.count === 0 && !root.loading
                anchors.centerIn: parent
                text: root.dirPath === "" ? "set a wallpaper directory"
                                          : "no images found in this directory"
                color: Theme.muted
                font.family: Theme.font
                font.pixelSize: 11
            }
        }
    }

    ListModel { id: items }
}
