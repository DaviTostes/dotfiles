import QtQuick

// Card with a crisp uppercase section label and rounded surface body.
Column {
    id: root

    property string title: ""
    default property alias content: inner.data

    spacing: 6

    Text {
        visible: root.title !== ""
        text: root.title.toUpperCase()
        font.family: Theme.font
        font.bold: true
        font.pixelSize: 10
        font.letterSpacing: 0.7
        color: Theme.accent2
        leftPadding: 2
    }

    Rectangle {
        width: parent.width
        height: inner.implicitHeight + 20
        radius: 8
        color: Theme.surface
        border.color: Theme.border
        border.width: 1

        Column {
            id: inner
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8
        }
    }
}
