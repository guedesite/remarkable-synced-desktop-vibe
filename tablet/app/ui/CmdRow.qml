import QtQuick 2.15

// A command line shown in monospace; tap to run it, hold to only type it.
Rectangle {
    id: r
    property string cmd: ""
    signal run
    signal type
    height: Math.max(76, t.implicitHeight + 24)
    radius: 8
    color: ma.pressed ? "#d6d6d6" : "white"
    border.width: 2
    border.color: "#999999"
    Text {
        id: t
        anchors.left: parent.left; anchors.leftMargin: 20
        anchors.right: parent.right; anchors.rightMargin: 20
        anchors.verticalCenter: parent.verticalCenter
        text: r.cmd
        font.family: app.mono
        font.pixelSize: 24
        wrapMode: Text.WrapAnywhere
        maximumLineCount: 3
        elide: Text.ElideRight
    }
    MouseArea { id: ma; anchors.fill: parent; onClicked: r.run(); onPressAndHold: r.type() }
}
