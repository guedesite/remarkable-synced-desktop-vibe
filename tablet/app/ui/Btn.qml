import QtQuick 2.15

// Bordered button sized for fingers on e-paper.
Rectangle {
    id: b
    property string text: ""
    property string sub: ""
    property bool primary: false
    property bool checked: false
    property bool small: false
    property bool flat: false
    property int fontSize: small ? 26 : 30
    signal clicked
    signal held
    readonly property int pad: small ? 36 : 52
    implicitHeight: sub !== "" ? (small ? 92 : 108) : (small ? 70 : 92)
    implicitWidth: Math.max(implicitHeight, Math.max(t1.implicitWidth, sub !== "" ? t2.implicitWidth : 0) + pad)
    radius: 12
    readonly property bool dark: primary || checked
    color: ma.pressed ? (dark ? "#444444" : "#cfcfcf") : (dark ? "black" : "white")
    border.width: flat ? 0 : 3
    border.color: "black"
    opacity: enabled ? 1 : 0.35
    Column {
        anchors.centerIn: parent
        Text {
            id: t1
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, b.width - 20)
            horizontalAlignment: Text.AlignHCenter
            text: b.text
            font.pixelSize: b.fontSize
            font.bold: true
            color: b.dark ? "white" : "black"
            elide: Text.ElideRight
        }
        Text {
            id: t2
            visible: b.sub !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, b.width - 20)
            horizontalAlignment: Text.AlignHCenter
            text: b.sub
            font.pixelSize: b.fontSize - 8
            color: b.dark ? "#dddddd" : "#444444"
            elide: Text.ElideMiddle
        }
    }
    MouseArea {
        id: ma
        anchors.fill: parent
        anchors.margins: -6
        onClicked: b.clicked()
        onPressAndHold: b.held()
    }
}
