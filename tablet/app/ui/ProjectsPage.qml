import QtQuick 2.15
import "util.js" as U

// Folders you work in: git repos, places where Claude Code was used, recent
// and favourite folders. One tap to start an agent or a terminal there.
Item {
    id: page
    property var projects: []
    property bool loading: false
    property string error: ""
    function load() {
        loading = true
        error = ""
        app.request("projects.list", {}, function (e, d) { page.loading = false; if (e) page.error = e; else { page.projects = d; app.kvSet("projects", d) } })
    }
    Connections { target: app; function onConnectedChanged() { page.load() } }
    Component.onCompleted: { app.kvGet("projects", function (d) { if (d && !page.projects.length) page.projects = d }); load() }
    function filtered() {
        var q = filter.text.toLowerCase()
        return projects.filter(function (p) { return !q || p.path.toLowerCase().indexOf(q) >= 0 })
    }

    PageHeader {
        id: hdr
        title: "Projets"
        subtitle: page.loading ? "actualisation…" : page.projects.length + " dossiers"
        Btn { text: "+ Ajouter un projet"; primary: true; onClicked: app.pickFolder("", "C'est mon projet", function (p) { app.toast("Projet ajouté", p); page.load() }) }
        Btn { text: "↻"; onClicked: page.load() }
    }
    Field { id: filter; anchors.top: hdr.bottom; anchors.topMargin: 20; width: parent.width; placeholder: "Filtrer…" }

    ListView {
        id: projList
        anchors.top: filter.bottom
        anchors.topMargin: 16
        anchors.bottom: parent.bottom
        width: parent.width
        clip: true
        spacing: 14
        boundsBehavior: Flickable.StopAtBounds
        model: page.filtered()
        delegate: Rectangle {
            width: ListView.view.width
            height: 176
            radius: 12
            border.width: 3
            Column {
                x: 26; y: 16
                width: parent.width - 52
                spacing: 4
                Row {
                    spacing: 14
                    width: parent.width
                    Text { text: modelData.name; font.pixelSize: 34; font.bold: true; elide: Text.ElideRight; width: Math.min(implicitWidth, parent.width - 400) }
                    Pill { anchors.verticalCenter: parent.verticalCenter; visible: modelData.git; text: "git"; fontSize: 20 }
                    Pill { anchors.verticalCenter: parent.verticalCenter; visible: modelData.sources.indexOf("claude") >= 0; text: "claude"; fontSize: 20 }
                    Text { anchors.verticalCenter: parent.verticalCenter; text: modelData.last ? U.ago(modelData.last) : ""; font.pixelSize: 22; color: "#555555" }
                }
                Text { width: parent.width; text: U.shortPath(modelData.path); font.pixelSize: 22; color: "#444444"; elide: Text.ElideMiddle }
                Row {
                    spacing: 10
                    topPadding: 8
                    Btn { small: true; primary: true; text: "Claude"; onClicked: app.newTerminal({ cwd: modelData.path, preset: "claude", title: "Claude · " + modelData.name }) }
                    Btn { small: true; text: "Terminal"; onClicked: app.newTerminal({ cwd: modelData.path }) }
                    Btn { small: true; text: "Autre outil ▾"; onClicked: newSheet.openIt(modelData.path) }
                    Btn { small: true; text: "Fichiers"; onClicked: app.openFiles(modelData.path) }
                    Btn { small: true; visible: modelData.git; text: "Git"; onClicked: app.openGit(modelData.path) }
                    Btn { small: true; text: modelData.fav ? "★" : "☆"; onClicked: app.act("projects.favorite", { path: modelData.path, on: !modelData.fav }, function () { page.load() }) }
                }
            }
        }
    }

    Loading {
        anchors.top: filter.bottom; anchors.topMargin: 40
        width: parent.width
        active: page.loading && !page.projects.length
        error: page.projects.length ? "" : page.error
        label: "Recherche des projets du PC…"
        onRetry: page.load()
    }

    NewTerminalSheet { id: newSheet }

    Pager { id: pager; flick: projList }
}
