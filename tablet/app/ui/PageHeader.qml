import QtQuick 2.15

// Title row of a page, with room for buttons on the right.
Item {
    id: h
    property string title: ""
    property string subtitle: ""
    default property alias actions: row.data
    width: parent ? parent.width : 0
    height: 120
    Column {
        anchors.left: parent.left
        anchors.right: row.left
        anchors.rightMargin: 20
        anchors.verticalCenter: parent.verticalCenter
        Text { width: parent.width; text: h.title; font.pixelSize: 46; font.bold: true; elide: Text.ElideRight }
        Text { width: parent.width; visible: h.subtitle !== ""; text: h.subtitle; font.pixelSize: 26; color: "#444444"; elide: Text.ElideMiddle }
    }
    Row { id: row; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: 14 }
    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
}
