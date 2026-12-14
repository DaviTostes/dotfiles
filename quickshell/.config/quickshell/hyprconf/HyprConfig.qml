import Quickshell
import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts

// Unified Arch Control Center: Audio mixer, Wi-Fi, Bluetooth, VPN, and
// Appearance (wallpaper / lock screen / SDDM greeter / idle timers).
// Anchored from the Arch Linux logo at the top-right corner of the bar.
PopupWindow {
    id: root

    required property var barWindow   // the topBar PanelWindow to anchor to
    required property Item pill       // the Arch trigger button
    required property bool panelOpen  // owned by the bar (per monitor)
    property int sideGap: 28          // width of the right sideBar strip
    property bool dnd: false          // bound to Notifs.dnd by Bar.qml
    signal closeRequested()
    signal toggleDndRequested()

    // 2-step confirmation state for destructive power actions
    property string armedPower: ""    // "" | "suspend" | "reboot" | "poweroff"
    Timer { id: powerArmTimer; interval: 3200; onTriggered: root.armedPower = "" }

    function triggerPower(action) {
        if (action === "lock") {
            root.armedPower = "";
            root.closeRequested();
            SystemState.lock();
            return;
        }
        if (root.armedPower === action) {
            powerArmTimer.stop();
            root.armedPower = "";
            root.closeRequested();
            if (action === "suspend") SystemState.suspend();
            else if (action === "reboot") SystemState.reboot();
            else if (action === "poweroff") SystemState.poweroff();
            return;
        }
        root.armedPower = action;
        powerArmTimer.restart();
    }

    // named tab indices — keep in sync with `tabs` and the StackLayout below
    readonly property int tabAudio: 0
    readonly property int tabWifi: 1
    readonly property int tabBluetooth: 2
    readonly property int tabVpn: 3
    readonly property int tabHyprland: 4

    property int tab: tabAudio
    readonly property bool isHyprlandTab: root.tab === root.tabHyprland

    readonly property var tabs: [
        { id: "audio",      label: "Audio",      icon: "\uf028" },
        { id: "wifi",       label: "Wi-Fi",      icon: "\uf1eb" },
        { id: "bluetooth",  label: "Bluetooth",  icon: "\uf293" },
        { id: "vpn",        label: "VPN",        icon: "\uf023" },
        { id: "appearance", label: "Appearance", icon: "\uf03e" }
    ]

    // Accepts "audio", "sound", "volume", "mixer", "wifi", "wi-fi", "bluetooth",
    // "bt", "vpn", "appearance", "hyprland", "hypr", "wallpaper", "lock",
    // "lockscreen", "greeter", "sddm", "idle".
    function tabIndex(name) {
        const norm = s => (s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
        const n = norm(name);
        if (n === "audio" || n === "sound" || n === "volume" || n === "mixer")
            return root.tabAudio;
        if (n === "wifi" || n === "network")
            return root.tabWifi;
        if (n === "bluetooth" || n === "bt")
            return root.tabBluetooth;
        if (n === "vpn" || n === "protonvpn")
            return root.tabVpn;
        if (n === "appearance" || n === "hypr" || n === "hyprland"
                || n === "wallpaper" || n === "lock" || n === "lockscreen"
                || n === "greeter" || n === "sddm" || n === "idle")
            return root.tabHyprland;
        return -1;
    }

    function selectTab(i) {
        const clamped = Math.max(0, Math.min(i, root.tabs.length - 1));
        root.tab = clamped;
        if (root.barWindow && root.barWindow.setSettingsTab)
            root.barWindow.setSettingsTab(clamped);
    }

    // live subtitle shown under "Control Center" in the header
    readonly property string headerSubtitle: {
        if (root.tab === root.tabAudio)
            return Audio.sinkName + " · " + (Audio.muted ? "muted" : Audio.volume + "%");
        if (root.tab === root.tabWifi)
            return wifiTab.connected ? (wifiTab.current + " (" + wifiTab.station + ")")
                 : (wifiTab.station !== "" ? wifiTab.station + " · " + wifiTab.stateText(wifiTab.state)
                    : "network manager");
        if (root.tab === root.tabBluetooth)
            return bluetoothTab.connectedCount > 0
                ? bluetoothTab.connectedCount + " connected"
                : bluetoothTab.adapterText();
        if (root.tab === root.tabVpn)
            return vpnTab.connected && vpnTab.server !== "" ? "connected · " + vpnTab.server
                 : (vpnTab.connected ? "connected" : "proton vpn");
        return HyprSettings.confDir;
    }

    // stays mapped briefly while closing so the fade can play
    visible: root.panelOpen || hideTimer.running
    color: "transparent"

    Timer { id: hideTimer; interval: 220 }

    readonly property int screenW:
        root.barWindow && root.barWindow.screen ? root.barWindow.screen.width : 1920
    readonly property int screenH:
        root.barWindow && root.barWindow.screen ? root.barWindow.screen.height : 1080
    readonly property int barH:
        root.barWindow && root.barWindow.height > 0 ? root.barWindow.height : 28

    implicitWidth: Math.min(680, Math.max(420, root.screenW - root.sideGap - 16))
    implicitHeight: Math.min(636, Math.max(380, root.screenH - root.barH - 24))

    anchor {
        window: root.barWindow
        edges: Edges.Top
        gravity: Edges.Bottom
        onAnchoring: {
            // topBar local coordinates: drop below topBar, aligned flush-right
            // clear of the right sideBar strip with an 8px framing gap.
            const ww = root.barWindow && root.barWindow.width > 0
                ? root.barWindow.width : root.screenW;
            anchor.rect.x = Math.max(8, ww - root.sideGap - root.implicitWidth - 8);
            anchor.rect.y = root.barH + 8;
            anchor.rect.width = root.implicitWidth;
            anchor.rect.height = 1;
        }
    }

    function loadWifiIfVisible() {
        if (root.tab === root.tabWifi) wifiTab.reload();
    }

    function loadVpnIfVisible() {
        if (root.tab === root.tabVpn) vpnTab.reload();
    }

    function loadLazyTabsIfVisible() {
        root.loadWifiIfVisible();
        root.loadVpnIfVisible();
    }

    function openReload() {
        anchor.updateAnchor();
        Audio.syncNodes();
        hyprlandTab.reload();
        bluetoothTab.reload();
        const want = Math.max(0, Math.min(root.barWindow.settingsTab,
                                          root.tabs.length - 1));
        const changed = want !== root.tab;
        root.tab = want;
        if (!changed) root.loadLazyTabsIfVisible();
        if (HyprSettings.galleryHost === root) HyprSettings.galleryOpen = false;
    }

    onVisibleChanged: {
        if (visible && root.panelOpen) root.openReload();
    }

    onTabChanged: root.loadLazyTabsIfVisible()

    // re-opening on another tab while the panel is already visible follows the bar's request
    Connections {
        target: root.barWindow
        function onSettingsTabChanged() {
            if (!root.panelOpen) return;
            root.tab = Math.max(0, Math.min(root.barWindow.settingsTab,
                                            root.tabs.length - 1));
        }
    }

    // gallery popup is owned by this panel; row buttons route through here
    // Gallery targets: >= 0 is a wallpaper row, -1 is every monitor plus the
    // lock screen ("set all"), -2 is the lock screen alone, -3 is SDDM greeter.
    function toggleGallery(row) {
        if (HyprSettings.galleryOpen && HyprSettings.galleryHost === root
                && HyprSettings.galleryRow === row) {
            HyprSettings.galleryOpen = false;
            return;
        }
        HyprSettings.galleryHost = root;
        HyprSettings.galleryRow = row;
        HyprSettings.galleryOpen = true;
        hyprlandTab.syncGalleryPicked();
    }

    onPanelOpenChanged: {
        if (panelOpen) {
            const wasStillVisible = hideTimer.running;
            hideTimer.stop();
            if (HyprSettings.galleryHost === root) HyprSettings.galleryOpen = false;
            if (wasStillVisible) root.openReload();
        } else {
            hideTimer.restart();
            root.armedPower = "";
            powerArmTimer.stop();
            HyprSettings.modalDialogOpen = false;
            if (HyprSettings.galleryHost === root) HyprSettings.galleryOpen = false;
        }
    }

    Rectangle {
        id: shellCard
        anchors.fill: parent
        radius: 10
        color: Theme.bg
        border.color: Theme.border
        border.width: 1
        opacity: root.panelOpen ? 1 : 0
        scale: root.panelOpen ? 1.0 : 0.985
        Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
        transform: Translate {
            y: root.panelOpen ? 0 : -8
            Behavior on y { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 10

            // ===============================================================
            //  header (locked height so badges never shift the body)
            // ===============================================================
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 32
                Layout.preferredHeight: 32
                Layout.maximumHeight: 32
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    Layout.alignment: Qt.AlignVCenter
                    radius: 8
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    Text {
                        anchors.centerIn: parent
                        text: "\uf303"
                        color: Theme.accent
                        font.family: Theme.font
                        font.pixelSize: 16
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 1

                    Text {
                        text: "Control Center"
                        color: Theme.text
                        font.family: Theme.font
                        font.bold: true
                        font.pixelSize: 14
                    }

                    Text {
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: root.headerSubtitle
                        color: Theme.muted
                        font.family: Theme.font
                        font.pixelSize: 10
                    }
                }

                // quick jump badge when Appearance has unsaved edits
                Rectangle {
                    visible: hyprlandTab.dirty && root.tab !== root.tabHyprland
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: dirtyLbl.implicitWidth + 14
                    implicitHeight: 24
                    radius: 6
                    color: Qt.alpha(Theme.err, dirtyMa.containsMouse ? 0.24 : 0.14)
                    border.width: 1
                    border.color: Qt.alpha(Theme.err, 0.5)
                    Behavior on color { ColorAnimation { duration: 160 } }

                    Text {
                        id: dirtyLbl
                        anchors.centerIn: parent
                        text: "unsaved"
                        color: Theme.err
                        font.family: Theme.font
                        font.bold: true
                        font.pixelSize: 10
                    }

                    MouseArea {
                        id: dirtyMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectTab(root.tabHyprland)
                    }
                }

                TextButton {
                    Layout.alignment: Qt.AlignVCenter
                    label: "\uf00d"
                    tooltip: "Close (Esc)"
                    onClicked: root.closeRequested()
                }
            }

            // ===============================================================
            //  pinned master audio quick strip (fixed height across all tabs)
            // ===============================================================
            Rectangle {
                Layout.fillWidth: true
                Layout.minimumHeight: 68
                Layout.preferredHeight: 68
                Layout.maximumHeight: 68
                radius: 8
                color: Theme.surface
                border.width: 1
                border.color: Theme.border

                ColumnLayout {
                    id: audioStripCol
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumHeight: 20
                        Layout.preferredHeight: 20
                        Layout.maximumHeight: 20
                        spacing: 6

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: Audio.deviceIcon(Audio.sink, false)
                            font.family: Theme.font
                            font.pixelSize: 11
                            color: Audio.muted ? Theme.err : Theme.accent2
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: Audio.sinkName
                            font.family: Theme.font
                            font.pixelSize: 11
                            color: Theme.muted
                        }

                        // quick chip to jump to the Audio mixer tab (fades instead of
                        // toggling visibility so the row height never changes)
                        Rectangle {
                            readonly property bool shown: root.tab !== root.tabAudio
                            opacity: shown ? 1 : 0
                            enabled: shown
                            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: mixerLbl.implicitWidth + 12
                            implicitHeight: 18
                            radius: 5
                            color: mixerMa.containsMouse ? Theme.hover : Theme.bg
                            border.width: 1
                            border.color: Theme.border
                            Behavior on color { ColorAnimation { duration: 150 } }

                            Text {
                                id: mixerLbl
                                anchors.centerIn: parent
                                text: Audio.appGroups.length > 0
                                    ? "mixer (" + Audio.appGroups.length + ") ›"
                                    : "audio ›"
                                font.family: Theme.font
                                font.pixelSize: 9
                                color: mixerMa.containsMouse ? Theme.text : Theme.muted
                            }

                            MouseArea {
                                id: mixerMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectTab(root.tabAudio)
                            }
                        }
                    }

                    VolSlider {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        compact: true
                        audios: Audio.audio ? [Audio.audio] : []
                    }
                }
            }

            // ===============================================================
            //  quick toggles strip (DND · Caffeine · Record — fixed 32px)
            // ===============================================================
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumHeight: 32
                Layout.preferredHeight: 32
                Layout.maximumHeight: 32
                spacing: 8

                component QuickTile: Rectangle {
                    id: qtTile
                    property string icon: ""
                    property string label: ""
                    property bool active: false
                    property bool danger: false
                    property bool pulse: false
                    signal activated()

                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 8
                    color: active
                        ? (danger
                            ? Qt.alpha(Theme.err, qtMa.containsMouse ? 0.28 : 0.18)
                            : Qt.alpha(Theme.accent, qtMa.containsMouse ? 0.22 : 0.14))
                        : (qtMa.containsMouse ? Theme.hover : Theme.surface)
                    border.width: 1
                    border.color: active
                        ? (danger ? Qt.alpha(Theme.err, 0.65) : Qt.alpha(Theme.accent, 0.5))
                        : Theme.border
                    scale: qtMa.pressed ? 0.96 : (qtMa.containsMouse ? 1.02 : 1)
                    Behavior on color { ColorAnimation { duration: 160 } }
                    Behavior on border.color { ColorAnimation { duration: 160 } }
                    Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                    Row {
                        anchors.centerIn: parent
                        spacing: 7

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qtTile.icon
                            font.family: Theme.font
                            font.pixelSize: 12
                            color: qtTile.active
                                ? (qtTile.danger ? Theme.err : Theme.accent)
                                : (qtMa.containsMouse ? Theme.text : Theme.muted)
                            Behavior on color { ColorAnimation { duration: 160 } }

                            SequentialAnimation on opacity {
                                loops: Animation.Infinite
                                alwaysRunToEnd: true
                                running: qtTile.pulse && qtTile.active
                                NumberAnimation { to: 0.3; duration: 600; easing.type: Easing.InOutSine }
                                NumberAnimation { to: 1.0; duration: 600; easing.type: Easing.InOutSine }
                            }
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: qtTile.label
                            font.family: Theme.font
                            font.bold: qtTile.active
                            font.pixelSize: 11
                            color: qtTile.active
                                ? (qtTile.danger ? Theme.err : Theme.text)
                                : (qtMa.containsMouse ? Theme.text : Theme.muted)
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }
                    }

                    MouseArea {
                        id: qtMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: qtTile.activated()
                    }
                }

                QuickTile {
                    icon: root.dnd ? "\uf1f7" : "\uf0a2"
                    label: root.dnd ? "DND On" : "Do Not Disturb"
                    active: root.dnd
                    onActivated: root.toggleDndRequested()
                }

                QuickTile {
                    icon: "\uf0f4"
                    label: SystemState.caffeine ? "Caffeine On" : "Caffeine"
                    active: SystemState.caffeine
                    onActivated: SystemState.toggleCaffeine()
                }

                QuickTile {
                    icon: SystemState.recording ? "\uf04d" : "\uf111"
                    label: SystemState.recording ? ("REC " + SystemState.recordClock) : "Record"
                    active: SystemState.recording
                    danger: true
                    pulse: true
                    onActivated: SystemState.toggleRecording()
                }
            }

            // ===============================================================
            //  main body: left navigation rail + right content stack
            // ===============================================================
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 12

                // ----- left navigation rail (locked width across all tabs) -----
                Rectangle {
                    Layout.minimumWidth: 138
                    Layout.preferredWidth: 138
                    Layout.maximumWidth: 138
                    Layout.fillHeight: true
                    radius: 8
                    color: Theme.surface
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 6
                        spacing: 4

                        // nav list wrapper with smooth sliding active pill behind items
                        Item {
                            Layout.fillWidth: true
                            Layout.preferredHeight: root.tabs.length * 40 - 4

                            Rectangle {
                                id: navHighlight
                                x: 0
                                y: root.tab * 40
                                width: parent.width
                                height: 36
                                radius: 7
                                color: Theme.accent
                                Behavior on y { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
                            }

                            Column {
                                anchors.fill: parent
                                spacing: 4

                                Repeater {
                                    model: root.tabs

                                    Rectangle {
                                        id: navItem
                                        required property var modelData
                                        required property int index

                                        readonly property bool active: root.tab === index
                                        readonly property bool liveDot:
                                            (index === root.tabWifi && wifiTab.connected)
                                            || (index === root.tabVpn && vpnTab.connected)
                                            || (index === root.tabBluetooth && bluetoothTab.connectedCount > 0)
                                        readonly property bool warnDot:
                                            (index === root.tabAudio && Audio.muted)
                                            || (index === root.tabHyprland && hyprlandTab.dirty)
                                        readonly property string badgeText: {
                                            if (index === root.tabAudio)
                                                return Audio.muted ? "mute" : Audio.volume + "%";
                                            if (index === root.tabBluetooth && bluetoothTab.connectedCount > 0)
                                                return String(bluetoothTab.connectedCount);
                                            return "";
                                        }

                                        width: parent.width
                                        height: 36
                                        radius: 7
                                        color: active ? "transparent"
                                             : (navMa.containsMouse ? Theme.hover : "transparent")
                                        scale: navMa.pressed ? 0.97 : 1
                                        Behavior on color { ColorAnimation { duration: 150 } }
                                        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 9
                                            spacing: 8

                                            Text {
                                                Layout.preferredWidth: 15
                                                Layout.alignment: Qt.AlignVCenter
                                                horizontalAlignment: Text.AlignHCenter
                                                text: navItem.modelData.icon
                                                font.family: Theme.font
                                                font.pixelSize: 13
                                                color: navItem.active ? Theme.deep
                                                     : (navMa.containsMouse ? Theme.text : Theme.accent2)
                                                Behavior on color { ColorAnimation { duration: 170 } }
                                            }

                                            Text {
                                                Layout.fillWidth: true
                                                Layout.alignment: Qt.AlignVCenter
                                                elide: Text.ElideRight
                                                text: navItem.modelData.label
                                                font.family: Theme.font
                                                font.bold: navItem.active
                                                font.pixelSize: 12
                                                color: navItem.active ? Theme.deep
                                                     : (navMa.containsMouse ? Theme.text : Theme.muted)
                                                Behavior on color { ColorAnimation { duration: 170 } }
                                            }

                                            // optional compact text badge (audio % / BT count)
                                            Text {
                                                visible: navItem.badgeText !== ""
                                                Layout.alignment: Qt.AlignVCenter
                                                text: navItem.badgeText
                                                font.family: Theme.font
                                                font.bold: navItem.warnDot
                                                font.pixelSize: 9
                                                color: navItem.warnDot
                                                    ? (navItem.active ? Theme.deep : Theme.err)
                                                    : (navItem.active ? Theme.deep : Theme.muted)
                                            }

                                            // live / unsaved status dot
                                            Rectangle {
                                                visible: navItem.badgeText === "" && (navItem.liveDot || navItem.warnDot)
                                                Layout.alignment: Qt.AlignVCenter
                                                width: 6
                                                height: 6
                                                radius: 3
                                                color: navItem.warnDot ? Theme.err : Theme.live
                                            }
                                        }

                                        MouseArea {
                                            id: navMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.selectTab(navItem.index)
                                        }
                                    }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        // inline 2-click confirmation hint for power actions
                        Text {
                            Layout.fillWidth: true
                            Layout.minimumHeight: 14
                            Layout.preferredHeight: 14
                            Layout.maximumHeight: 14
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: root.armedPower !== "" ? ("confirm " + root.armedPower + "?") : "Ctrl+1-5 · Esc"
                            font.family: Theme.font
                            font.bold: root.armedPower !== ""
                            font.pixelSize: 9
                            color: root.armedPower !== "" ? Theme.err : Theme.idleText
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }

                        // subtle divider
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.minimumHeight: 1
                            Layout.preferredHeight: 1
                            Layout.maximumHeight: 1
                            color: Theme.border
                        }

                        // 2-step session / power action row
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            Layout.minimumHeight: 28
                            Layout.preferredHeight: 28
                            Layout.maximumHeight: 28
                            spacing: 4

                            component PowerBtn: Rectangle {
                                id: pb
                                property string action: ""
                                property string glyph: ""
                                property bool destructive: false
                                readonly property bool armed: root.armedPower === pb.action

                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 6
                                color: armed
                                    ? Theme.err
                                    : (pbMa.containsMouse
                                        ? (destructive ? Qt.alpha(Theme.err, 0.2) : Theme.hover)
                                        : Theme.bg)
                                border.width: 1
                                border.color: armed ? Theme.err
                                            : (pbMa.containsMouse && destructive
                                                ? Qt.alpha(Theme.err, 0.55) : Theme.border)
                                scale: pbMa.pressed ? 0.9 : (pbMa.containsMouse ? 1.06 : 1)
                                Behavior on color { ColorAnimation { duration: 150 } }
                                Behavior on border.color { ColorAnimation { duration: 150 } }
                                Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                                Text {
                                    anchors.centerIn: parent
                                    text: pb.glyph
                                    font.family: Theme.font
                                    font.pixelSize: 11
                                    color: pb.armed ? Theme.deep
                                         : (pbMa.containsMouse && pb.destructive ? Theme.err
                                         : (pbMa.containsMouse ? Theme.text : Theme.muted))
                                    Behavior on color { ColorAnimation { duration: 150 } }
                                }

                                MouseArea {
                                    id: pbMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: root.triggerPower(pb.action)
                                }
                            }

                            PowerBtn { action: "lock";     glyph: "\uf023" }
                            PowerBtn { action: "suspend";  glyph: "\uf186" }
                            PowerBtn { action: "reboot";   glyph: "\uf01e"; destructive: true }
                            PowerBtn { action: "poweroff"; glyph: "\uf011"; destructive: true }
                        }
                    }
                }

                // ----- right content stack with subtle enter transition -----
                Item {
                    id: tabStage
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    clip: true

                    property real animOpacity: 1
                    property real animY: 0

                    ParallelAnimation {
                        id: tabEnterAnim
                        NumberAnimation {
                            target: tabStage; property: "animOpacity"
                            from: 0.35; to: 1.0; duration: 160; easing.type: Easing.OutCubic
                        }
                        NumberAnimation {
                            target: tabStage; property: "animY"
                            from: 6; to: 0; duration: 180; easing.type: Easing.OutCubic
                        }
                    }

                    Connections {
                        target: root
                        function onTabChanged() {
                            if (root.visible) tabEnterAnim.restart();
                        }
                    }

                    StackLayout {
                        anchors.fill: parent
                        currentIndex: root.tab
                        opacity: tabStage.animOpacity
                        transform: Translate { y: tabStage.animY }

                        AudioTab { id: audioTab; Layout.fillWidth: true; Layout.fillHeight: true }
                        WifiTab { id: wifiTab; Layout.fillWidth: true; Layout.fillHeight: true }
                        BluetoothTab { id: bluetoothTab; Layout.fillWidth: true; Layout.fillHeight: true }
                        VpnTab { id: vpnTab; Layout.fillWidth: true; Layout.fillHeight: true }
                        HyprlandTab { id: hyprlandTab; panel: root; Layout.fillWidth: true; Layout.fillHeight: true }
                    }
                }
            }
        }

        // ----- keyboard shortcuts -----
        Shortcut {
            sequence: "Escape"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open && !HyprSettings.modalDialogOpen
            onActivated: root.closeRequested()
        }

        Shortcut {
            sequence: "Ctrl+S"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && root.isHyprlandTab && !galleryWin.open
            onActivated: hyprlandTab.saveAll()
        }

        Shortcut {
            sequence: "Ctrl+1"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open
            onActivated: root.selectTab(0)
        }
        Shortcut {
            sequence: "Ctrl+2"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open
            onActivated: root.selectTab(1)
        }
        Shortcut {
            sequence: "Ctrl+3"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open
            onActivated: root.selectTab(2)
        }
        Shortcut {
            sequence: "Ctrl+4"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open
            onActivated: root.selectTab(3)
        }
        Shortcut {
            sequence: "Ctrl+5"
            context: Qt.ApplicationShortcut
            enabled: root.panelOpen && !galleryWin.open
            onActivated: root.selectTab(4)
        }
    }

    // Wallpaper gallery — its own popup on the same monitor, opening to the
    // left of the Control Center with matching top alignment and fade.
    PopupWindow {
        id: galleryWin

        readonly property bool open:
            HyprSettings.galleryOpen && HyprSettings.galleryHost === root

        visible: galleryWin.open || gHideTimer.running
        color: "transparent"

        implicitWidth: Math.min(860, Math.max(320, root.screenW - root.sideGap - 24))
        implicitHeight: Math.min(760, Math.max(260, root.screenH - root.barH - 24))

        Timer { id: gHideTimer; interval: 220 }

        onOpenChanged: {
            if (open) {
                gHideTimer.stop();
                anchor.updateAnchor();
                hyprlandTab.syncGalleryPicked();
            } else {
                gHideTimer.restart();
            }
        }

        anchor {
            window: root.barWindow
            edges: Edges.Top
            gravity: Edges.Bottom
            onAnchoring: {
                const ww = root.barWindow && root.barWindow.width > 0
                    ? root.barWindow.width : root.screenW;
                const panelX = Math.max(8, ww - root.sideGap - root.implicitWidth - 8);
                anchor.rect.x = Math.max(8, panelX - galleryWin.implicitWidth - 10);
                anchor.rect.y = root.barH + 8;
                anchor.rect.width = galleryWin.implicitWidth;
                anchor.rect.height = 1;
            }
        }

        Rectangle {
            anchors.fill: parent
            radius: 10
            color: Theme.bg
            border.color: Theme.border
            border.width: 1
            opacity: galleryWin.open ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 190; easing.type: Easing.OutCubic } }
            transform: Translate {
                y: galleryWin.open ? 0 : -8
                Behavior on y { NumberAnimation { duration: 210; easing.type: Easing.OutCubic } }
            }

            WallpaperGrid {
                anchors.fill: parent
                anchors.margins: 10
                animate: galleryWin.visible
                picked: HyprSettings.galleryPicked
                onChosen: p => hyprlandTab.applyGalleryPick(p)
            }

            Shortcut {
                sequence: "Escape"
                context: Qt.ApplicationShortcut
                enabled: galleryWin.open
                onActivated: HyprSettings.galleryOpen = false
            }
        }
    }
}
