import QtQuick 2.15
import "util.js" as U

// Home: every terminal running on the PC, the ones waiting for you first.
Item {
    id: page
    property var closed: []

    function sorted() {
        var rank = { waiting: 0, done: 1, busy: 2, idle: 3, exited: 4 }
        return app.sessions.slice().sort(function (a, b) {
            var r = (rank[a.status] || 9) - (rank[b.status] || 9)
            return r !== 0 ? r : b.lastOutput - a.lastOutput
        })
    }
    function mine() { return sorted().filter(function (x) { return x.kind !== "pc" }) }
    function onPc() { return sorted().filter(function (x) { return x.kind === "pc" }) }
    function loadClosed() { app.request("sessions.closed", {}, function (e, d) { if (!e) page.closed = d }) }
    Connections { target: app; function onConnectedChanged() { page.loadClosed() } function onSessionsUpdated() { page.loadClosed() } }
    Component.onCompleted: loadClosed()

    PageHeader {
        id: hdr
        title: "Terminaux"
        subtitle: app.online ? "sur " + app.host + " · " + page.mine().length + " depuis la tablette · " + page.onPc().length + " sur le PC" : "hors ligne : dernier état connu"
        Btn { text: "Reprendre…"; onClicked: convSheet.openIt() }
        Btn { text: "+ Nouveau terminal"; primary: true; onClicked: newSheet.openIt("") }
    }

    Flickable {
        id: sessFlick
        anchors.top: hdr.bottom
        anchors.topMargin: 24
        anchors.bottom: parent.bottom
        width: parent.width
        contentHeight: body.height + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: body
            width: parent.width
            spacing: 24

            Text {
                visible: page.mine().length === 0
                width: parent.width
                wrapMode: Text.Wrap
                font.pixelSize: 30
                color: "#444444"
                text: "Aucun terminal ouvert depuis la tablette.\nTouchez « + Nouveau terminal », ou allez dans Projets pour lancer Claude Code, Codex ou OpenCode dans un dossier."
            }
            Grid {
                width: parent.width
                columns: app.landscape ? 2 : 1
                spacing: 22
                Repeater {
                    model: page.mine()
                    delegate: SessionCard {
                        width: (body.width - (app.landscape ? 22 : 0)) / (app.landscape ? 2 : 1)
                        s: modelData
                        onOpenIt: app.openTerminal(modelData.id)
                        onCloseIt: closeSheet.openFor(modelData)
                        onMenuIt: { menu.target = modelData; menu.open() }
                    }
                }
            }

            // ------------------------------------------------------ opened on the PC
            Text { visible: page.onPc().length > 0; text: "Ouverts sur le PC"; font.pixelSize: 34; font.bold: true }
            Text {
                visible: page.onPc().length > 0
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"
                text: "Onglets Windows Terminal, consoles et terminaux VS Code lancés directement sur le PC (par exemple un Claude Code laissé ouvert). On peut les lire et y taper comme les autres."
            }
            Grid {
                width: parent.width
                columns: app.landscape ? 2 : 1
                spacing: 22
                Repeater {
                    model: page.onPc()
                    delegate: SessionCard {
                        width: (body.width - (app.landscape ? 22 : 0)) / (app.landscape ? 2 : 1)
                        s: modelData
                        onOpenIt: app.openTerminal(modelData.id)
                        onCloseIt: closeSheet.openFor(modelData)
                        onMenuIt: { menu.target = modelData; menu.open() }
                    }
                }
            }

            // ------------------------------------------------------ closed
            Text { visible: page.closed.length > 0; text: "Fermés récemment"; font.pixelSize: 34; font.bold: true }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: page.closed.slice(0, 8)
                    delegate: Btn {
                        small: true
                        text: modelData.name
                        sub: modelData.cmd ? modelData.cmd : U.shortPath(modelData.cwd)
                        width: Math.min(implicitWidth, 600)
                        onClicked: { var g = app.termGeometry(); app.act("session.reopen", { index: index, cols: g.cols, rows: g.rows }, function (s) { app.openTerminal(s.id) }) }
                    }
                }
            }

        }
    }

    Sheet {
        id: menu
        property var target: ({})
        title: target.name || ""
        Flow {
            width: parent.width; spacing: 14
            Btn { text: "Ouvrir"; primary: true; onClicked: { menu.close(); app.openTerminal(menu.target.id) } }
            Btn { text: "Fichiers du dossier"; visible: menu.target.kind !== "pc"; onClicked: { menu.close(); app.openFiles(menu.target.cwd) } }
            Btn { text: "Interrompre (Ctrl+C)"; onClicked: { app.send("session.interrupt", { id: menu.target.id }); menu.close() } }
            Btn { text: "Fermer le terminal"; onClicked: { menu.close(); closeSheet.openFor(menu.target) } }
        }
    }

    CloseSheet { id: closeSheet }
    NewTerminalSheet { id: newSheet }
    ConversationsSheet { id: convSheet }

    Pager { id: pager; flick: sessFlick }
}
