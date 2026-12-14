import QtQuick
import QtQuick.Layouts

// Responsive modern audio slider row: [mute button] [track with 100% notch] [pct%]
// Accepts an array of PipeWire PwNodeAudio objects so both single devices and
// merged per-app stream groups share the exact same control.
RowLayout {
    id: root

    property var audios: []
    property real maxRange: 1.5     // 1.5 = 150% (outputs/apps), 1.0 = 100% (mics)
    property bool isMic: false
    property bool compact: false

    readonly property bool hasAudio: audios && audios.length > 0
    readonly property bool muted: hasAudio && audios.every(a => a.muted)
    readonly property real maxVol: {
        if (!hasAudio) return 0;
        let m = 0;
        for (let i = 0; i < audios.length; i++)
            if (audios[i].volume > m) m = audios[i].volume;
        return m;
    }
    readonly property real frac: hasAudio
        ? Math.max(0, Math.min(root.maxRange, maxVol) / root.maxRange) : 0
    readonly property int pct: hasAudio ? Math.round(maxVol * 100) : 0
    readonly property bool boosted: !muted && pct > 100

    spacing: 10
    implicitHeight: compact ? 28 : 32

    // mute toggle button
    Rectangle {
        Layout.preferredWidth: root.compact ? 28 : 32
        Layout.preferredHeight: root.compact ? 28 : 32
        Layout.alignment: Qt.AlignVCenter
        radius: 7
        color: root.muted
            ? Qt.alpha(Theme.err, muteMa.containsMouse ? 0.24 : 0.14)
            : (muteMa.containsMouse ? Theme.hover : Theme.bg)
        border.width: 1
        border.color: root.muted ? Qt.alpha(Theme.err, 0.55) : Theme.border
        scale: muteMa.pressed ? 0.92 : (muteMa.containsMouse ? 1.05 : 1)
        Behavior on color { ColorAnimation { duration: 160 } }
        Behavior on border.color { ColorAnimation { duration: 160 } }
        Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        Text {
            anchors.centerIn: parent
            text: root.isMic
                ? (root.muted ? "\uf131" : "\uf130")
                : Audio.volumeIcon(root.pct, root.muted)
            font.family: Theme.font
            font.pixelSize: root.compact ? 13 : 14
            color: root.muted ? Theme.err : (muteMa.containsMouse ? Theme.accent : Theme.text)
            Behavior on color { ColorAnimation { duration: 160 } }
        }

        MouseArea {
            id: muteMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            enabled: root.hasAudio
            onClicked: {
                const target = !root.muted;
                for (const a of root.audios) a.muted = target;
            }
        }
    }

    // interactive slider track
    Item {
        id: trackWrap
        Layout.fillWidth: true
        Layout.preferredHeight: root.compact ? 24 : 28
        Layout.alignment: Qt.AlignVCenter

        Rectangle {
            id: trackBg
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width
            height: dragArea.containsMouse || dragArea.pressed ? 8 : 6
            radius: height / 2
            color: Theme.bg
            border.width: 1
            border.color: Theme.border
            Behavior on height { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

            // 100% unity marker when maxRange > 1.0
            Rectangle {
                visible: root.maxRange > 1.01
                x: Math.round(parent.width * (1.0 / root.maxRange))
                anchors.verticalCenter: parent.verticalCenter
                width: 1
                height: parent.height + 6
                color: Qt.alpha(Theme.muted, 0.45)
            }

            // filled progress
            Rectangle {
                width: Math.max(0, Math.min(parent.width, parent.width * root.frac))
                height: parent.height
                radius: parent.radius
                color: root.muted ? Theme.paused
                     : root.boosted ? Theme.err
                     : Theme.accent
                Behavior on color { ColorAnimation { duration: 180 } }
            }

            // thumb knob
            Rectangle {
                x: Math.max(0, Math.min(parent.width, parent.width * root.frac)) - width / 2
                anchors.verticalCenter: parent.verticalCenter
                width: 13
                height: 13
                radius: 6.5
                color: root.muted ? Theme.muted : Theme.text
                border.width: 2
                border.color: Theme.bg
                scale: dragArea.pressed ? 1.22 : (dragArea.containsMouse ? 1.12 : 1)
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 160 } }
            }
        }

        MouseArea {
            id: dragArea
            anchors.fill: parent
            hoverEnabled: true
            enabled: root.hasAudio
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => applyX(mouse.x)
            onPositionChanged: mouse => { if (pressed) applyX(mouse.x); }
            onWheel: wheel => {
                if (!root.hasAudio) return;
                const step = wheel.angleDelta.y > 0 ? 0.05 : -0.05;
                const next = Math.max(0, Math.min(root.maxRange, root.maxVol + step));
                for (const a of root.audios) a.volume = next;
            }

            function applyX(mx) {
                if (width <= 0) return;
                let v = Math.max(0, Math.min(root.maxRange, (mx / width) * root.maxRange));
                // gentle magnetic snap around 100% unity so hitting exact 100% is effortless
                if (root.maxRange > 1.01 && Math.abs(v - 1.0) < 0.025) v = 1.0;
                for (const a of root.audios) a.volume = v;
            }
        }
    }

    // percentage readout
    Text {
        Layout.preferredWidth: 38
        Layout.alignment: Qt.AlignVCenter
        horizontalAlignment: Text.AlignRight
        text: !root.hasAudio ? "—" : (root.muted ? "mute" : root.pct + "%")
        font.family: Theme.font
        font.bold: root.boosted || root.muted
        font.pixelSize: 11
        color: root.muted ? Theme.err
             : root.boosted ? Theme.err
             : Theme.accent
        Behavior on color { ColorAnimation { duration: 160 } }
    }
}
