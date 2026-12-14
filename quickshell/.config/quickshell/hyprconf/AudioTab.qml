import QtQuick
import QtQuick.Controls.Basic
import QtQuick.Layouts
import Quickshell.Services.Pipewire

// Audio tab of the unified Control Center: output device picker, per-app
// playback mixer, and microphone / input controls. Master output volume also
// stays pinned at the top of the panel so it is always one drag away.
ScrollView {
    id: root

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
        width: root.availableWidth
        spacing: 12

        // ----- output devices -----
        SectionCard {
            Layout.fillWidth: true
            title: "Output Devices (" + Audio.sinks.length + ")"

            Text {
                visible: Audio.sinks.length === 0
                width: parent.width
                text: "no audio outputs detected"
                color: Theme.muted
                font.family: Theme.font
                font.pixelSize: 11
            }

            Repeater {
                model: Audio.sinks

                Rectangle {
                    id: sinkRow
                    required property var modelData
                    readonly property bool active: modelData === Pipewire.defaultAudioSink

                    width: parent.width
                    height: 36
                    radius: 7
                    color: active
                        ? Qt.alpha(Theme.accent, sinkMa.containsMouse ? 0.16 : 0.11)
                        : (sinkMa.containsMouse ? Theme.hover : Theme.bg)
                    border.width: 1
                    border.color: active ? Qt.alpha(Theme.accent, 0.45) : Theme.border
                    Behavior on color { ColorAnimation { duration: 160 } }
                    Behavior on border.color { ColorAnimation { duration: 160 } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 9

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: Audio.deviceIcon(sinkRow.modelData, false)
                            font.family: Theme.font
                            font.pixelSize: 13
                            color: sinkRow.active ? Theme.accent : Theme.muted
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: sinkRow.modelData.description
                                || sinkRow.modelData.nickname || sinkRow.modelData.name
                            font.family: Theme.font
                            font.bold: sinkRow.active
                            font.pixelSize: 12
                            color: sinkRow.active ? Theme.text : Theme.muted
                            Behavior on color { ColorAnimation { duration: 160 } }
                        }

                        Rectangle {
                            visible: sinkRow.active
                            Layout.alignment: Qt.AlignVCenter
                            width: activeBadge.implicitWidth + 10
                            height: 18
                            radius: 9
                            color: Qt.alpha(Theme.live, 0.16)
                            border.width: 1
                            border.color: Qt.alpha(Theme.live, 0.45)

                            Text {
                                id: activeBadge
                                anchors.centerIn: parent
                                text: "active"
                                font.family: Theme.font
                                font.bold: true
                                font.pixelSize: 9
                                color: Theme.live
                            }
                        }
                    }

                    MouseArea {
                        id: sinkMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Audio.setSink(sinkRow.modelData)
                    }
                }
            }
        }

        // ----- per-app mixer -----
        SectionCard {
            Layout.fillWidth: true
            title: "Applications" + (Audio.appGroups.length > 0
                ? " (" + Audio.appGroups.length + ")" : "")

            Item {
                visible: Audio.appGroups.length === 0
                width: parent.width
                height: 44

                Row {
                    anchors.centerIn: parent
                    spacing: 8

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\uf001"
                        font.family: Theme.font
                        font.pixelSize: 13
                        color: Theme.idleText
                    }

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "no apps playing audio"
                        font.family: Theme.font
                        font.pixelSize: 11
                        color: Theme.muted
                    }
                }
            }

            Repeater {
                model: Audio.appGroups

                Rectangle {
                    id: appRow
                    required property var modelData

                    width: parent.width
                    height: appCol.implicitHeight + 16
                    radius: 7
                    color: Theme.bg
                    border.width: 1
                    border.color: Theme.border

                    ColumnLayout {
                        id: appCol
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 7

                            Text {
                                Layout.alignment: Qt.AlignVCenter
                                text: appRow.modelData.icon
                                font.family: Theme.font
                                font.pixelSize: 11
                                color: Theme.accent2
                            }

                            Text {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                elide: Text.ElideRight
                                textFormat: Text.PlainText
                                text: appRow.modelData.name
                                font.family: Theme.font
                                font.bold: true
                                font.pixelSize: 11
                                color: Theme.text
                            }
                        }

                        VolSlider {
                            Layout.fillWidth: true
                            compact: true
                            audios: appRow.modelData.audios
                        }
                    }
                }
            }
        }

        // ----- microphone / input -----
        SectionCard {
            Layout.fillWidth: true
            visible: Audio.sources.length > 0
            title: "Input — Microphone"

            VolSlider {
                width: parent.width
                compact: true
                isMic: true
                maxRange: 1.0
                audios: Audio.sourceAudio ? [Audio.sourceAudio] : []
            }

            Repeater {
                model: Audio.sources

                Rectangle {
                    id: srcRow
                    required property var modelData
                    readonly property bool active: modelData === Pipewire.defaultAudioSource

                    width: parent.width
                    height: 32
                    radius: 6
                    color: active
                        ? Qt.alpha(Theme.accent, srcMa.containsMouse ? 0.16 : 0.10)
                        : (srcMa.containsMouse ? Theme.hover : Theme.bg)
                    border.width: 1
                    border.color: active ? Qt.alpha(Theme.accent, 0.4) : Theme.border
                    Behavior on color { ColorAnimation { duration: 160 } }
                    Behavior on border.color { ColorAnimation { duration: 160 } }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        Text {
                            Layout.alignment: Qt.AlignVCenter
                            text: Audio.deviceIcon(srcRow.modelData, true)
                            font.family: Theme.font
                            font.pixelSize: 12
                            color: srcRow.active ? Theme.accent : Theme.muted
                        }

                        Text {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: srcRow.modelData.description
                                || srcRow.modelData.nickname || srcRow.modelData.name
                            font.family: Theme.font
                            font.bold: srcRow.active
                            font.pixelSize: 11
                            color: srcRow.active ? Theme.text : Theme.muted
                        }

                        Rectangle {
                            visible: srcRow.active
                            Layout.alignment: Qt.AlignVCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: Audio.micMuted ? Theme.err : Theme.live
                        }
                    }

                    MouseArea {
                        id: srcMa
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: Audio.setSource(srcRow.modelData)
                    }
                }
            }
        }
    }
}
