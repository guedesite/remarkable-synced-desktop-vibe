import QtQuick 2.15

// One-line text input with a border and a placeholder.
Rectangle {
    id: f
    property alias text: input.text
    property alias input: input
    property string placeholder: ""
    property int fontSize: 30
    property bool mono: false
    signal accepted
    implicitHeight: 88
    implicitWidth: 400
    radius: 10
    border.width: input.activeFocus ? 4 : 2
    border.color: "black"
    color: "white"
    TextInput {
        id: input
        anchors.fill: parent
        anchors.leftMargin: 20
        anchors.rightMargin: 20
        verticalAlignment: TextInput.AlignVCenter
        font.pixelSize: f.fontSize
        font.family: f.mono ? "DejaVu Sans Mono" : input.font.family
        clip: true
        selectByMouse: true
        onAccepted: f.accepted()
    }
    Text {
        anchors.fill: input
        verticalAlignment: Text.AlignVCenter
        visible: input.text === "" && !input.activeFocus
        text: f.placeholder
        color: "#777777"
        font.pixelSize: f.fontSize
        elide: Text.ElideRight
    }
    function focusIt() { input.forceActiveFocus() }
}
