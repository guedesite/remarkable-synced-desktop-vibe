import QtQuick 2.15
import "util.js" as U

// Git state of a folder and the usual actions. Actions run in a new terminal
// so their output (and any conflict) stays visible.
Sheet {
    id: gs
    title: "Git · " + U.base(cwd)
    wide: true
    property string cwd: ""
    property var g: null
    property string err: ""
    function openFor(path) {
        cwd = path
        g = null; err = ""
        commitMsg.text = ""
        open()
        refresh()
    }
    function refresh() {
        app.request("git.info", { cwd: cwd }, function (e, d) { if (e) gs.err = e; else gs.g = d })
    }
    function runGit(p) {
        p.cwd = cwd
        close()
        app.gitRun(p)
    }
    // dev -> preprod -> prod style chains, found from branch names.
    function promotions() {
        if (!g || !g.branches) return []
        var names = g.branches.map(function (b) { return b.name })
        var order = [["dev", "develop", "development"], ["preprod", "pre-prod", "staging", "rc", "recette"], ["prod", "production", "main", "master"]]
        var found = []
        for (var i = 0; i < order.length; i++) {
            for (var j = 0; j < order[i].length; j++) if (names.indexOf(order[i][j]) >= 0) { found.push(order[i][j]); break }
        }
        var res = []
        for (var k = 0; k + 1 < found.length; k++) res.push({ from: found[k], into: found[k + 1] })
        if (found.length === 3) res.push({ from: found[0], into: found[2] })
        return res
    }
    Column {
        width: parent.width
        spacing: 18
        Loading { width: parent.width; active: !gs.g && !gs.err; label: "Lecture du dépôt…" }
        Text { visible: gs.err !== ""; text: gs.err; font.pixelSize: 28 }
        Text { visible: !!(gs.g && !gs.g.repo); text: "Ce dossier n'est pas un dépôt git."; font.pixelSize: 28 }

        Column {
            visible: !!(gs.g && gs.g.repo)
            width: parent.width
            spacing: 18
            Row {
                spacing: 16
                Text { text: gs.g ? "branche " + gs.g.branch : ""; font.pixelSize: 36; font.bold: true; font.family: app.mono }
                Pill { anchors.verticalCenter: parent.verticalCenter; visible: !!(gs.g && gs.g.ahead); text: gs.g ? "↑ " + gs.g.ahead + " à pousser" : "" }
                Pill { anchors.verticalCenter: parent.verticalCenter; visible: !!(gs.g && gs.g.behind); text: gs.g ? "↓ " + gs.g.behind + " à tirer" : "" }
                Pill { anchors.verticalCenter: parent.verticalCenter; dark: true; visible: !!(gs.g && gs.g.changed); text: gs.g ? gs.g.changed + " modifié(s)" : "" }
                Text { anchors.verticalCenter: parent.verticalCenter; visible: !!(gs.g && gs.g.upstream); text: gs.g ? "suit " + gs.g.upstream : ""; font.pixelSize: 24; color: "#555555" }
            }
            Flow {
                width: parent.width; spacing: 12
                Btn { text: "Pull"; onClicked: gs.runGit({ action: "pull" }) }
                Btn { text: "Push"; onClicked: gs.runGit({ action: "push" }) }
                Btn { text: "Fetch"; onClicked: gs.runGit({ action: "fetch" }) }
                Btn { text: "Statut"; onClicked: gs.runGit({ action: "status" }) }
                Btn { text: "Historique"; onClicked: gs.runGit({ action: "log" }) }
                Btn { text: "Voir le diff"; onClicked: { app.request("git.diff", { cwd: gs.cwd }, function (e, d) { if (!e) app.openViewer({ kind: "text", title: "Diff · " + U.base(gs.cwd), text: (d.stat || "") + "\n" + (d.diff || "(aucune modification non indexée)"), mono: true }) }) } }
                Btn { text: "↻"; onClicked: gs.refresh() }
            }

            Text { text: "Commit"; font.pixelSize: 30; font.bold: true }
            Field { id: commitMsg; width: parent.width; placeholder: "Message du commit" }
            Row {
                spacing: 12
                Btn { text: "Commit (tout)"; primary: true; enabled: commitMsg.text !== ""; onClicked: gs.runGit({ action: "commit", message: commitMsg.text, all: true }) }
                Btn { text: "Commit + Push"; enabled: commitMsg.text !== ""; onClicked: gs.runGit({ action: "commit", message: commitMsg.text, all: true, push: true }) }
            }

            Text { visible: gs.promotions().length > 0; text: "Promouvoir (fusionne, pousse, puis revient sur " + (gs.g ? gs.g.branch : "") + ")"; font.pixelSize: 30; font.bold: true }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: gs.promotions()
                    delegate: Btn { text: modelData.from + " → " + modelData.into; onClicked: gs.runGit({ action: "merge", from: modelData.from, into: modelData.into, back: gs.g.branch, label: modelData.from + " → " + modelData.into }) }
                }
            }

            Text { text: "Branches"; font.pixelSize: 30; font.bold: true }
            Text { width: parent.width; font.pixelSize: 22; color: "#555555"; wrapMode: Text.Wrap; text: "Touchez une branche pour y aller. « Fusionner ici » fusionne la branche actuelle dans celle-ci, pousse, puis revient." }
            Repeater {
                model: gs.g ? gs.g.branches : []
                delegate: Rectangle {
                    width: parent.width; height: 84; radius: 8; border.width: 2
                    color: modelData.name === gs.g.branch ? "black" : "white"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 20; anchors.verticalCenter: parent.verticalCenter
                        anchors.right: mergeBtn.left; anchors.rightMargin: 12
                        text: modelData.name + (modelData.track ? "  " + modelData.track : "") + (modelData.date ? "  · " + modelData.date : "")
                        color: modelData.name === gs.g.branch ? "white" : "black"
                        font.pixelSize: 26; font.family: app.mono; elide: Text.ElideRight
                    }
                    MouseArea { anchors.fill: parent; enabled: modelData.name !== gs.g.branch; onClicked: gs.runGit({ action: "checkout", branch: modelData.name }) }
                    Btn {
                        id: mergeBtn
                        visible: modelData.name !== gs.g.branch
                        small: true; height: 64
                        anchors.right: parent.right; anchors.rightMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        text: "Fusionner ici"
                        onClicked: gs.runGit({ action: "merge", from: gs.g.branch, into: modelData.name, back: gs.g.branch, label: gs.g.branch + " → " + modelData.name })
                    }
                }
            }

            Text { visible: !!(gs.g && gs.g.files.length); text: "Fichiers modifiés"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: gs.g ? gs.g.files.slice(0, 60) : []
                delegate: Rectangle {
                    width: parent.width; height: 64; color: fma.pressed ? "#dddddd" : "white"
                    Text {
                        anchors.left: parent.left; anchors.leftMargin: 10; anchors.verticalCenter: parent.verticalCenter
                        width: parent.width - 20
                        text: (modelData.x + modelData.y).replace(/ /g, "·") + "  " + modelData.path
                        font.family: app.mono; font.pixelSize: 24; elide: Text.ElideMiddle
                    }
                    MouseArea { id: fma; anchors.fill: parent; onClicked: app.request("git.diff", { cwd: gs.cwd, file: modelData.path }, function (e, d) { if (!e) app.openViewer({ kind: "text", title: modelData.path, text: d.diff || "(fichier non suivi ou sans diff)", mono: true }) }) }
                }
            }

            Text { text: "Derniers commits"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: gs.g ? gs.g.log : []
                delegate: Text {
                    width: parent.width
                    text: modelData.h + "  " + modelData.s + "  · " + modelData.a + ", " + modelData.r
                    font.family: app.mono; font.pixelSize: 23; elide: Text.ElideRight
                }
            }
        }
    }
}
