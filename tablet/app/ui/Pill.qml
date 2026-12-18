import QtQuick 2.15

// Small rounded label (status, counters).
Rectangle {
    property string text: ""
    property bool dark: false
    property int fontSize: 22
    implicitHeight: fontSize + 18
    implicitWidth: t.implicitWidth + 28
    radius: height / 2
    color: dark ? "black" : "white"
    border.width: 2
    border.color: "black"
    Text { id: t; anchors.centerIn: parent; text: parent.text; font.pixelSize: parent.fontSize; font.bold: true; color: parent.dark ? "white" : "black" }
}
