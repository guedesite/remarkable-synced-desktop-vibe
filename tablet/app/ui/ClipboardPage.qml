import QtQuick 2.15
import "util.js" as U

// The PC clipboard and its history (everything copied on the PC or from the
// tablet), plus a pad to write text and send it to the PC.
Item {
    id: page
    property var board: null     // not "clip" (every Item has one). { pc: {text, files, image}, history: [...] }
    property bool loading: false
    function load() {
        loading = true
        app.request("clip.get", {}, function (e, d) { page.loading = false; if (!e) page.board = d })
    }
    onVisibleChanged: if (visible) load()
    Component.onCompleted: load()
    Connections { target: app; function onClipsUpdated() { if (page.visible) page.load() } }

    PageHeader {
        id: hdr
        title: "Presse-papiers"
        subtitle: page.board ? page.board.history.length + " copie(s) gardée(s)" : (page.loading ? "lecture…" : "")
        Btn { text: "Vider l'historique"; onClicked: app.act("clip.clear", {}, function () { page.load() }) }
        Btn { text: "↻"; onClicked: page.load() }
    }

    Flickable {
        id: flick
        anchors.top: hdr.bottom; anchors.topMargin: 20
        anchors.bottom: parent.bottom
        width: parent.width
        contentHeight: col.height + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickDeceleration: 20000
        Column {
            id: col
            width: parent.width
            spacing: 16

            Text {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 24; color: "#444444"
                text: "Tout ce que tu copies sur le PC (Ctrl+C dans n'importe quel programme) ou depuis la tablette arrive ici, sauf les mots de passe copiés depuis un gestionnaire. Touche une entrée pour la coller dans un terminal ou la remettre dans le presse-papiers du PC."
            }

            Text { text: "Copié en dernier sur le PC"; font.pixelSize: 30; font.bold: true; topPadding: 8 }
            Text { visible: !!(page.board && page.board.pc.image); text: "Une image est copiée sur le PC."; font.pixelSize: 25; color: "#444444" }
            Text { visible: !!(page.board && page.board.pc.secret); text: "Un mot de passe est copié sur le PC (masqué, jamais gardé dans l'historique)."; font.pixelSize: 25; color: "#444444" }
            Text {
                visible: !!page.board && !page.board.pc.text && !page.board.pc.files.length && !page.board.pc.image && !page.board.pc.secret
                text: "Le presse-papiers du PC est vide."; font.pixelSize: 25; color: "#444444"
            }
            ClipEntry {
                visible: !!(page.board && (page.board.pc.text || page.board.pc.files.length))
                width: parent.width
                entry: page.board ? page.board.pc : null
                onChosen: (t) => target.openIt(t)
            }

            Text { text: "Historique"; font.pixelSize: 30; font.bold: true; topPadding: 8; visible: !!(page.board && page.board.history.length) }
            Repeater {
                model: page.board ? page.board.history : []
                delegate: ClipEntry { width: col.width; entry: modelData; removable: true; onChosen: (t) => target.openIt(t); onRemoveIt: app.act("clip.remove", { at: modelData.at }, function () { page.load() }) }
            }

            Text { text: "Écrire un texte pour le PC"; font.pixelSize: 30; font.bold: true; topPadding: 8 }
            Rectangle {
                width: parent.width; height: 200; radius: 10; border.width: 3
                Flickable {
                    anchors.fill: parent; anchors.margins: 16
                    contentHeight: pad.paintedHeight
                    clip: true
                    TextEdit { id: pad; width: parent.width; wrapMode: TextEdit.Wrap; font.pixelSize: 28; selectByMouse: true }
                }
                Text { visible: pad.text === "" && !pad.activeFocus; x: 18; y: 16; text: "Texte, commande, prompt…"; color: "#777777"; font.pixelSize: 28 }
                MouseArea { anchors.fill: parent; enabled: !pad.activeFocus; onClicked: pad.forceActiveFocus() }
            }
            Flow {
                width: parent.width; spacing: 12
                Btn { text: "Copier sur le PC"; primary: true; enabled: pad.text !== ""; onClicked: app.act("clip.set", { text: pad.text }, function () { app.toast("Copié sur le PC", ""); pad.text = ""; page.load() }) }
                Btn { text: "Coller dans un terminal…"; enabled: pad.text !== ""; onClicked: target.openIt(pad.text) }
                Btn { text: "Garder dans Reçus"; enabled: pad.text !== ""; onClicked: app.act("inbox.note", { text: pad.text, title: pad.text.split("\n")[0].slice(0, 60) }, function () { app.toast("Note gardée", ""); pad.text = "" }) }
            }
        }
    }

    SendToTerminalSheet { id: target }

    Pager { id: pager; flick: flick }
}
