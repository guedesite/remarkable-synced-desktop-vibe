import QtQuick 2.15

// State of the link to the PC, shown only when there is something to say:
// connecting (which attempt, for how long, why the last one failed) or slow.
Rectangle {
    id: b
    readonly property bool needed: !app.online || app.linkSlow
    property bool typing: false     // over a terminal: say what happens to the keys
    visible: needed
    height: needed ? 104 : 0
    radius: 10
    color: app.online ? "white" : "black"
    border.width: 3
    border.color: "black"
    readonly property color ink: app.online ? "black" : "white"
    Column {
        anchors.left: parent.left; anchors.leftMargin: 24
        anchors.right: again.left; anchors.rightMargin: 20
        anchors.verticalCenter: parent.verticalCenter
        spacing: 8
        Text {
            width: parent.width; color: b.ink; font.pixelSize: 26; font.bold: true; elide: Text.ElideRight
            text: app.online ? "Réseau lent : pas de réponse depuis " + app.silent + " s" : app.linkText()
        }
        Row {
            width: parent.width
            spacing: 18
            Progress { id: pr; anchors.verticalCenter: parent.verticalCenter; width: Math.min(420, parent.width * 0.4); ink: b.ink }
            Text {
                width: parent.width - pr.width - 18; color: b.ink; font.pixelSize: 21; elide: Text.ElideRight
                text: app.online ? "Une seconde connexion se prépare en secours."
                    : (app.linkError !== "" ? app.linkError : "") + (b.typing ? (app.linkError !== "" ? " · " : "") + "ce que vous tapez n'est pas envoyé" : "")
            }
        }
    }
    Btn { id: again; small: true; anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter; text: "Réessayer"; onClicked: app.reconnectNow() }
}
