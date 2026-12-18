import QtQuick 2.15
import "util.js" as U

// One terminal in the list: name, state, last lines, and a close button.
Rectangle {
    id: card
    property var s: ({})
    signal openIt
    signal closeIt
    signal menuIt
    readonly property bool hot: s.status === "waiting" || s.status === "done"
    height: 330
    radius: 14
    border.width: hot ? 6 : 3
    color: ma.pressed ? "#e0e0e0" : "white"
    MouseArea { id: ma; anchors.fill: parent; onClicked: card.openIt(); onPressAndHold: card.menuIt() }
    Column {
        x: 26; y: 20
        width: parent.width - 52 - closeBtn.width
        spacing: 8
        Row {
            width: parent.width
            spacing: 12
            Text { text: card.s.name || ""; font.pixelSize: 34; font.bold: true; elide: Text.ElideRight; width: Math.min(implicitWidth, parent.width - pill.width - 20) }
            Pill { id: pill; anchors.verticalCenter: parent.verticalCenter; text: U.statusLabel(card.s); dark: card.hot; fontSize: 21 }
        }
        Text {
            width: parent.width; font.pixelSize: 23; color: "#444444"; elide: Text.ElideMiddle
            text: card.s.kind === "pc" ? "ouvert sur le PC · " + card.s.shell : U.shortPath(card.s.cwd || "")
        }
        Text {
            width: parent.width
            visible: !!card.s.agentMessage && card.hot && card.s.kind !== "pc"
            text: "» " + (card.s.agentMessage || "")
            font.pixelSize: 24; font.bold: true; elide: Text.ElideRight
        }
    }
    Rectangle {
        x: 26; y: 150
        width: parent.width - 52; height: 132; radius: 8
        color: "#f2f2f2"
        Column {
            x: 14; y: 10; width: parent.width - 28
            Repeater {
                model: card.s.preview || []
                delegate: Text { width: parent.width; text: modelData; font.family: app.mono; font.pixelSize: 21; elide: Text.ElideRight }
            }
        }
    }
    Text {
        x: 26; y: 292
        width: parent.width - 52
        text: (card.s.lastCommand ? "$ " + card.s.lastCommand + "  ·  " : "") + "activité " + U.ago(card.s.lastOutput)
        font.pixelSize: 21; color: "#555555"; elide: Text.ElideRight
    }
    Btn {
        id: closeBtn
        anchors.right: parent.right; anchors.rightMargin: 14
        anchors.top: parent.top; anchors.topMargin: 14
        small: true
        text: "Fermer"
        onClicked: card.closeIt()
    }
}
