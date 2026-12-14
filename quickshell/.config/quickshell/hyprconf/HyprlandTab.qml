import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// Hyprland settings tab. The compositor itself (monitors, look & feel, input,
// animations, autostart) is hand-edited in ~/.config/hypr/hyprland.lua — the
// panel only edits the side configs it can round-trip losslessly:
// wallpaper.conf / hyprlock.conf (via WallpaperSection), sddm wallpapers
// (via GreeterSection) and hypridle.conf (via IdleSection).
ColumnLayout {
    id: root

    property var panel: null
    property bool applyWallpaperAfterSave: true
    property bool restartIdleAfterSave: true
    property string status: ""

    readonly property bool dirty:
        wallpaperSection.dirty
        || greeterSection.dirty
        || idleSection.dirty

    readonly property bool busy:
        wallpaperSection.busy
        || idleSection.busy

    spacing: 10

    function reload() {
        wallpaperSection.reload();
        greeterSection.reload();
        idleSection.reload();
        root.status = "";
    }

    function syncGalleryPicked() {
        const i = HyprSettings.galleryRow;
        if (i === -3) greeterSection.syncGalleryPicked();
        else wallpaperSection.syncGalleryPicked();
    }

    function applyGalleryPick(p) {
        const i = HyprSettings.galleryRow;
        if (i === -3) greeterSection.applyGalleryPick(p);
        else wallpaperSection.applyGalleryPick(p);
    }

    function saveAll() {
        if (!root.dirty) return;

        const savedParts = [];

        if (wallpaperSection.dirty) {
            const parts = wallpaperSection.save(root.applyWallpaperAfterSave);
            if (parts !== "") savedParts.push(parts);
        }

        if (greeterSection.dirty) {
            greeterSection.save();
            savedParts.push("sddm wallpapers.conf");
        }

        if (idleSection.dirty) {
            idleSection.save(root.restartIdleAfterSave);
            savedParts.push(root.restartIdleAfterSave ? "hypridle.conf (restarting)" : "hypridle.conf");
        }

        root.status = savedParts.length ? "Saved " + savedParts.join(", ") : "";
    }

    ScrollView {
        id: scroll
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentWidth: availableWidth
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical: ScrollBar {
            id: vbar
            policy: ScrollBar.AsNeeded
            width: 5
            contentItem: Rectangle {
                implicitWidth: 5
                radius: 2.5
                color: vbar.pressed ? Theme.accent2 : Theme.border
                opacity: vbar.active ? 0.9 : 0.45
                Behavior on color { ColorAnimation { duration: 150 } }
            }
            background: Item { }
        }

        ColumnLayout {
            width: scroll.availableWidth
            spacing: 12

            // 1. Wallpaper (monitors + lock screen)
            WallpaperSection {
                id: wallpaperSection
                Layout.fillWidth: true
                panel: root.panel
            }

            // 2. SDDM greeter (login + lock screen)
            GreeterSection {
                id: greeterSection
                Layout.fillWidth: true
                panel: root.panel
            }

            // 3. Idle
            IdleSection {
                id: idleSection
                Layout.fillWidth: true
            }
        }
    }

    // status feedback strip (appears only while saving/applying or showing status)
    StatusLine {
        visible: root.status !== "" || root.busy
        Layout.fillWidth: true
        text: root.status
        busy: root.busy
        labelWidth: Math.max(80, width - (root.busy ? 20 : 0))
    }

    // footer action bar — pinned cleanly below the scroll area, never clipped
    Rectangle {
        Layout.fillWidth: true
        Layout.minimumHeight: 42
        Layout.preferredHeight: 42
        Layout.maximumHeight: 42
        radius: 8
        color: Theme.surface
        border.width: 1
        border.color: Theme.border

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 10
            anchors.rightMargin: 8
            spacing: 12

            CheckRow {
                Layout.alignment: Qt.AlignVCenter
                label: "Apply wallpaper"
                checked: root.applyWallpaperAfterSave
                onToggled: c => root.applyWallpaperAfterSave = c
            }

            CheckRow {
                Layout.alignment: Qt.AlignVCenter
                label: "Restart hypridle"
                checked: root.restartIdleAfterSave
                onToggled: c => root.restartIdleAfterSave = c
            }

            Item { Layout.fillWidth: true }

            TextButton {
                Layout.alignment: Qt.AlignVCenter
                label: "\uf0c7 save"
                accent: true
                dot: root.dirty
                tooltip: "Save dirty sections (Ctrl+S)"
                onClicked: root.saveAll()
            }
        }
    }
}
