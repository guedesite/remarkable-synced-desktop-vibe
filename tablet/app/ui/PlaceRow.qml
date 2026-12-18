import QtQuick 2.15

// Entry of the file manager's side list.
Rectangle {
    id: pr
    property string label: ""
    property string sub: ""
    signal clicked
    height: sub ? 92 : 72
    radius: 8
    color: ma.pressed ? "#dddddd" : "white"
    Column {
        anchors.left: parent.left; anchors.leftMargin: 14
        anchors.right: parent.right; anchors.rightMargin: 8
        anchors.verticalCenter: parent.verticalCenter
        Text { width: parent.width; text: pr.label; font.pixelSize: 27; elide: Text.ElideRight }
        Text { width: parent.width; visible: pr.sub !== ""; text: pr.sub; font.pixelSize: 20; color: "#555555"; elide: Text.ElideMiddle }
    }
    MouseArea { id: ma; anchors.fill: parent; onClicked: pr.clicked() }
}
