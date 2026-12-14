import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "Conf.js" as Conf

// SDDM greeter wallpaper (SilentSDDM "toast" preset).
//
// One image, used by both the greeter lock screen (before a key press) and the
// login screen. The panel only owns ~/.config/sddm-toast/wallpapers.conf: the
// theme lives in /usr/share/sddm (root-owned), so a systemd drop-in runs
// /usr/local/bin/sddm-toast-apply before sddm.service starts and copies the
// pick into the theme. Save stays password-free.
//
// Gallery target: -3 = greeter wallpaper (0..n, -1 and -2 belong to
// WallpaperSection).
ColumnLayout {
    id: root

    property var panel: null
    property var cfg: null
    property string path: ""
    property string status: ""
    property bool dirty: false
    readonly property bool busy: false

    spacing: 10

    function reload() {
        fileView.reload();
        const cfg = Conf.parse(fileView.text());
        root.cfg = cfg;
        // "login" is the key from the old two-wallpaper format
        root.path = Conf.get(cfg, "", "wallpaper", Conf.get(cfg, "", "login", ""));
        root.dirty = false;
        root.status = "";
        root.syncGalleryPicked();
    }

    function setPath(p) {
        if (p === root.path) {
            root.syncGalleryPicked();
            return;
        }
        root.path = p;
        root.dirty = true;
        root.syncGalleryPicked();
    }

    function syncGalleryPicked() {
        if (root.panel === null || HyprSettings.galleryHost !== root.panel)
            return;
        if (HyprSettings.galleryRow === -3) HyprSettings.galleryPicked = root.path;
    }

    function applyGalleryPick(p) {
        if (HyprSettings.galleryRow !== -3) return;
        root.setPath(p);
        HyprSettings.galleryPicked = p;
    }

    function save() {
        const cfg = root.cfg || Conf.parse(fileView.text());
        Conf.set(cfg, "", "wallpaper", root.path);
        fileView.setText(Conf.serialize(cfg));
        root.cfg = cfg;
        root.dirty = false;
        root.status = "Saved wallpapers.conf";
        return "sddm wallpapers.conf";
    }

    FileView {
        id: fileView
        path: HyprSettings.greeterConf
        blockAllReads: true
        preload: true
        watchChanges: true
        onFileChanged: reload()
    }

    SectionCard {
        Layout.fillWidth: true
        title: "Greeter — SDDM"

        Row {
            spacing: 8

            Text {
                height: 26
                verticalAlignment: Text.AlignVCenter
                text: "\uf108 greeter wallpaper"
                color: Theme.accent2
                font.family: Theme.font
                font.bold: true
                font.pixelSize: 11
            }

            TextButton {
                label: "\uf03e"
                textSize: 13
                tooltip: "Pick the greeter wallpaper from gallery"
                onClicked: if (root.panel) root.panel.toggleGallery(-3)
            }
        }

        PathRow {
            width: parent.width
            path: root.path
            onPicked: p => root.setPath(p)
        }

        PreviewBox {
            width: parent.width
            path: root.path
            animate: root.panel === null || (root.panel.visible && root.panel.isHyprlandTab)
        }

        Text {
            width: parent.width - 4
            wrapMode: Text.WordWrap
            text: "same image before and after the key press (lock + login); applied by sddm.service on its next start, no sudo needed"
            color: Theme.muted
            font.family: Theme.font
            font.pixelSize: 11
        }
    }
}
