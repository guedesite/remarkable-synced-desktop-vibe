import QtQuick 2.15
import "util.js" as U

// File manager of the PC: browse, select several files, copy / cut / paste,
// rename, delete to the recycle bin, view on the tablet, open a terminal here.
Item {
    id: page
    property string path: ""
    property var listing: null
    property var places: null
    property var selected: ({})       // full path -> true
    property int selCount: 0
    property var clipboard: null      // { op: "copy"|"move", paths: [] }
    property string error: ""
    property bool loading: false
    property var history: []
    property var searchResults: null
    property bool searching: false

    Connections {
        target: app
        function onFilesPathRequest(p) { page.navigate(p) }
        function onConnectedChanged() { page.loadPlaces(); if (page.path) page.navigate(page.path) }
        function onJobUpdated(job) { if (job.state !== "running" && page.path) page.navigate(page.path, true) }
    }
    // Start where we were asked to go (app.openFiles before this page existed), else at home.
    Component.onCompleted: { loadPlaces(); if (!path) navigate(app.filesWanted || "~") }

    function loadPlaces() {
        app.request("fs.places", { fast: true }, function (e, d) {
            if (e) return
            page.places = d
            if (!d.explorer.length && app.features.indexOf("places") >= 0)
                app.request("fs.explorer", {}, function (e2, w) { if (!e2) page.places = Object.assign({}, page.places, { explorer: w }) })
        })
    }
    property string wanted: ""
    function navigate(p, keepSel) {
        if (!p) return
        loading = true
        searchResults = null
        error = ""
        wanted = p
        app.request("fs.list", { path: p, hidden: app.settings.showHidden }, function (e, d) {
            if (page.wanted !== p) return   // another folder was touched meanwhile
            loading = false
            if (e) { page.error = e; return }
            if (d.path !== page.path) { if (page.path) page.history = page.history.concat([page.path]).slice(-30); if (!keepSel) clearSel() }
            page.error = ""
            page.listing = d
            page.path = d.path
            list.positionViewAtBeginning()
        })
    }
    function back() { if (history.length) { var h = history.slice(); var p = h.pop(); history = h; navigate(p) } }
    function clearSel() { selected = {}; selCount = 0 }
    function toggle(full) {
        var s = Object.assign({}, selected)
        if (s[full]) delete s[full]; else s[full] = true
        selected = s
        selCount = Object.keys(s).length
    }
    function selPaths() { return Object.keys(selected) }
    function open(e) {
        var full = U.join(listing.path, e.n)
        if (e.d) { navigate(full); return }
        app.openViewer({ kind: U.kindOf(e.n), path: full, title: e.n, size: e.s })
    }
    function crumbs() {
        if (!path) return []
        var parts = path.split("\\").filter(function (x) { return x !== "" })
        var res = [], acc = ""
        for (var i = 0; i < parts.length; i++) { acc = i === 0 ? parts[0] + "\\" : U.join(acc, parts[i]); res.push({ n: parts[i], p: acc }) }
        return res
    }

    // ------------------------------------------------------------ left: places
    Flickable {
        id: side
        width: app.landscape ? 400 : 0
        visible: app.landscape
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.topMargin: 20
        contentHeight: sideCol.height + 30
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: sideCol
            width: parent.width - 20
            spacing: 8
            Text { text: "Explorateurs ouverts"; font.pixelSize: 26; font.bold: true; visible: !!(page.places && page.places.explorer.length) }
            Repeater {
                model: page.places ? page.places.explorer : []
                delegate: PlaceRow { width: sideCol.width; label: modelData.title; sub: modelData.selected.length ? modelData.selected.length + " sélectionné(s)" : U.shortPath(modelData.path); onClicked: {
                    page.navigate(modelData.path)
                    if (modelData.selected.length) { var s = {}; modelData.selected.forEach(function (x) { s[x] = true }); page.selected = s; page.selCount = modelData.selected.length }
                } }
            }
            Text { text: "Raccourcis"; font.pixelSize: 26; font.bold: true; topPadding: 12 }
            Repeater {
                model: page.places ? page.places.places : []
                delegate: PlaceRow { width: sideCol.width; label: modelData.name; onClicked: page.navigate(modelData.path) }
            }
            Repeater {
                model: page.places ? page.places.drives : []
                delegate: PlaceRow { width: sideCol.width; label: "Disque " + modelData.name + ":"; sub: modelData.free ? U.size(modelData.free) + " libres" : ""; onClicked: page.navigate(modelData.root) }
            }
            // Folders where a terminal is open (hidden when there are none).
            Text { text: "Dossiers des terminaux"; visible: termDirs.count > 0; font.pixelSize: 26; font.bold: true; topPadding: 12 }
            Repeater {
                id: termDirs
                model: app.sessions.map(function (s) { return s.cwd }).filter(function (v, i, a) { return !!v && a.indexOf(v) === i }).slice(0, 8)
                delegate: PlaceRow { width: sideCol.width; label: U.base(modelData); sub: "terminal ouvert"; onClicked: page.navigate(modelData) }
            }
        }
    }
    Rectangle { visible: side.visible; x: side.width + 6; width: 2; height: parent.height; color: "#999999" }

    // ------------------------------------------------------------ main column
    Item {
        anchors.left: side.visible ? side.right : parent.left
        anchors.leftMargin: side.visible ? 28 : 0
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom

        Item {
            id: top
            width: parent.width
            height: 120
            Row {
                id: nav
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Btn { small: true; text: "‹"; enabled: page.history.length > 0; onClicked: page.back() }
                Btn { small: true; text: "↑"; enabled: !!(page.listing && page.listing.parent); onClicked: page.navigate(page.listing.parent) }
            }
            Flickable {
                anchors.left: nav.right; anchors.leftMargin: 16
                anchors.right: topBtns.left; anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                height: 70
                contentWidth: crumbRow.width
                contentX: Math.max(0, crumbRow.width - width)
                clip: true
                Row {
                    id: crumbRow
                    spacing: 4
                    Repeater {
                        model: page.crumbs()
                        delegate: Text {
                            height: 70; verticalAlignment: Text.AlignVCenter
                            text: (index ? " › " : "") + modelData.n
                            font.pixelSize: 30; font.bold: index === page.crumbs().length - 1
                            MouseArea { anchors.fill: parent; onClicked: page.navigate(modelData.p) }
                        }
                    }
                }
            }
            Row {
                id: topBtns
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Btn { small: true; text: "Terminal ici"; onClicked: app.newTerminal({ cwd: page.path }) }
                Btn { small: true; text: "★ Projet"; onClicked: app.act("projects.favorite", { path: page.path, on: true }, function () { app.toast("Ajouté aux projets", U.shortPath(page.path)) }) }
                Btn { small: true; text: "Claude ici"; primary: true; onClicked: app.newTerminal({ cwd: page.path, preset: "claude", title: "Claude · " + U.base(page.path) }) }
                Btn { small: true; text: "⋯"; onClicked: folderMenu.open() }
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
        }

        // selection / clipboard bar
        Rectangle {
            id: actionBar
            anchors.top: top.bottom
            width: parent.width
            // Grows with its buttons: they wrap onto several lines on a narrow screen.
            height: (page.selCount > 0 || page.clipboard) ? actFlow.implicitHeight + 24 : 0
            visible: height > 0
            color: "white"
            Flow {
                id: actFlow
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                spacing: 10
                Text { visible: page.selCount > 0; height: 70; verticalAlignment: Text.AlignVCenter; text: page.selCount + " sélectionné(s)"; font.pixelSize: 26; font.bold: true }
                Btn { small: true; visible: page.selCount > 0; text: "Copier"; onClicked: { page.clipboard = { op: "copy", paths: page.selPaths() }; app.send("clip.set", { files: page.selPaths() }); page.clearSel() } }
                Btn { small: true; visible: page.selCount > 0; text: "Couper"; onClicked: { page.clipboard = { op: "move", paths: page.selPaths() }; app.send("clip.set", { files: page.selPaths(), cut: true }); page.clearSel() } }
                Btn { small: true; visible: page.selCount === 1; text: "Renommer"; onClicked: renameSheet.openIt(page.selPaths()[0]) }
                Btn { small: true; visible: page.selCount > 0; text: "Chemins → terminal"; onClicked: pathsSheet.openIt(page.selPaths()) }
                Btn { small: true; visible: page.selCount > 0; text: "Envoyer aux Reçus"; onClicked: { page.selPaths().forEach(function (p) { app.send("fs.toInbox", { path: p }) }); app.toast("Envoyé aux Reçus", ""); page.clearSel() } }
                Btn { small: true; visible: page.selCount > 0; text: "Corbeille"; onClicked: deleteSheet.openIt(page.selPaths()) }
                Btn { small: true; visible: page.selCount > 0; text: "Désélect."; onClicked: page.clearSel() }
                Btn { small: true; visible: !!page.clipboard && page.selCount === 0; primary: true
                      text: page.clipboard ? (page.clipboard.op === "move" ? "Déplacer ici (" : "Coller ici (") + page.clipboard.paths.length + ")" : ""
                      onClicked: { app.act("fs.transfer", { op: page.clipboard.op, paths: page.clipboard.paths, dest: page.path }, function () { app.toast("Transfert en cours…", "") }); if (page.clipboard.op === "move") page.clipboard = null } }
                Btn { small: true; visible: !!page.clipboard && page.selCount === 0; text: "Vider"; onClicked: page.clipboard = null }
            }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; color: "#999999" }
        }

        // Over the previous folder's list, so that a touch is answered at once.
        Rectangle {
            z: 2
            visible: page.loading || page.error !== ""
            anchors.top: actionBar.bottom
            width: parent.width; height: filesLoad.height + 48
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; color: "#999999" }
            Loading {
                id: filesLoad
                y: 20; width: parent.width
                active: page.loading; error: page.error
                label: page.searching ? "Recherche dans " + U.base(page.path) + "…" : "Ouverture de " + (page.wanted === "~" ? "votre dossier" : U.base(page.wanted) || page.wanted) + "…"
                onRetry: page.navigate(page.wanted)
            }
        }

        ListView {
            id: list
            anchors.top: actionBar.bottom
            anchors.topMargin: 6
            anchors.bottom: parent.bottom
            width: parent.width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.searchResults ? page.searchResults : (page.listing ? page.listing.entries : [])
            footer: Item {
                width: list.width
                height: hid.visible ? 110 : 0
                Btn {
                    id: hid
                    visible: !page.searchResults && !!page.listing && page.listing.hiddenCount > 0
                    anchors.centerIn: parent
                    small: true
                    text: page.listing ? page.listing.hiddenCount + " élément(s) caché(s) (.git, .cursor…) · Afficher" : ""
                    onClicked: { app.setSetting("showHidden", true); page.navigate(page.path, true) }
                }
            }
            delegate: Rectangle {
                readonly property string full: page.searchResults ? modelData.path : U.join(page.listing.path, modelData.n)
                readonly property bool sel: !!page.selected[full]
                width: list.width
                height: 92
                color: sel ? "black" : (rma.pressed ? "#dddddd" : "white")
                Rectangle {
                    id: check
                    width: 92; height: 92; color: "transparent"
                    Rectangle {
                        anchors.centerIn: parent; width: 46; height: 46; radius: 6
                        border.width: 3; border.color: sel ? "white" : "black"; color: "transparent"
                        Text { anchors.centerIn: parent; visible: sel; text: "✓"; color: "white"; font.pixelSize: 34; font.bold: true }
                    }
                    MouseArea { anchors.fill: parent; onClicked: page.toggle(full) }
                }
                Text {
                    id: icon
                    anchors.left: check.right; anchors.verticalCenter: parent.verticalCenter
                    width: 84
                    text: U.fileIcon(modelData)
                    font.pixelSize: modelData.d ? 34 : 22; font.bold: true; font.family: app.mono
                    color: sel ? "white" : "black"
                }
                Column {
                    anchors.left: icon.right; anchors.right: meta.left; anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    Text { width: parent.width; text: modelData.n + (modelData.d ? "\\" : ""); font.pixelSize: 29; font.bold: modelData.d; elide: Text.ElideMiddle; color: sel ? "white" : (modelData.h ? "#666666" : "black") }
                    Text { visible: !!page.searchResults; width: parent.width; text: U.shortPath(U.dir(modelData.path || "")); font.pixelSize: 20; elide: Text.ElideMiddle; color: sel ? "#dddddd" : "#555555" }
                }
                Text {
                    id: meta
                    anchors.right: parent.right; anchors.rightMargin: 16; anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    text: page.searchResults ? "" : ((modelData.d ? "" : U.size(modelData.s) + "   ") + (modelData.m ? U.dateShort(modelData.m) + " " + U.hm(modelData.m) : ""))
                    font.pixelSize: 22; color: sel ? "#dddddd" : "#555555"
                }
                MouseArea {
                    id: rma
                    anchors.left: check.right; anchors.right: parent.right; height: parent.height
                    onClicked: {
                        if (page.selCount > 0) { page.toggle(full); return }
                        if (page.searchResults) { if (modelData.d) page.navigate(modelData.path); else app.openViewer({ kind: U.kindOf(modelData.n), path: modelData.path, title: modelData.n }) }
                        else page.open(modelData)
                    }
                    onPressAndHold: page.toggle(full)
                }
                Rectangle { anchors.bottom: parent.bottom; x: 92; width: parent.width - 92; height: 1; color: "#bbbbbb" }
            }
            Text {
                anchors.centerIn: parent
                visible: list.count === 0 && !page.loading && page.error === ""
                text: page.searchResults ? "Aucun résultat" : "Dossier vide"
                font.pixelSize: 30; color: "#666666"
            }
        }
    }

    // ------------------------------------------------------------ sheets
    Sheet {
        id: folderMenu
        title: U.base(page.path) || page.path
        Column {
            width: parent.width
            spacing: 16
            Flow {
                width: parent.width; spacing: 12
                Btn { text: "Nouveau dossier"; onClicked: { folderMenu.close(); nameSheet.openIt("mkdir", "Nouveau dossier") } }
                Btn { text: "Nouveau fichier"; onClicked: { folderMenu.close(); nameSheet.openIt("newfile", "notes.md") } }
                Btn { text: "Rechercher…"; onClicked: { folderMenu.close(); searchSheet.open(); searchField.focusIt() } }
                Btn { text: "Autre outil ▾"; onClicked: { folderMenu.close(); newSheet.openIt(page.path) } }
                Btn { text: "Git"; visible: !!(page.listing && page.listing.git); onClicked: { folderMenu.close(); app.openGit(page.path) } }
                Btn { text: "Copier le chemin"; onClicked: { app.send("clip.set", { text: page.path }); app.toast("Chemin copié", ""); folderMenu.close() } }
                Btn { text: app.settings.showHidden ? "Masquer les fichiers cachés" : "Afficher les fichiers cachés"; onClicked: { app.setSetting("showHidden", !app.settings.showHidden); folderMenu.close(); page.navigate(page.path, true) } }
                Btn { text: "Ouvrir sur l'écran du PC"; onClicked: { app.send("explorer.open", { path: page.path }); folderMenu.close() } }
                Btn { text: "Tout sélectionner"; onClicked: { var s = {}; page.listing.entries.forEach(function (e) { s[U.join(page.listing.path, e.n)] = true }); page.selected = s; page.selCount = page.listing.entries.length; folderMenu.close() } }
            }
        }
    }

    Sheet {
        id: nameSheet
        property string op: ""
        title: op === "mkdir" ? "Nouveau dossier" : "Nouveau fichier"
        function openIt(o, def) { op = o; nameField.text = def; open(); nameField.focusIt() }
        Column {
            width: parent.width; spacing: 18
            Field { id: nameField; width: parent.width; onAccepted: nameOk.clicked() }
            Btn { id: nameOk; text: "Créer"; primary: true; onClicked: {
                app.act(nameSheet.op === "mkdir" ? "fs.mkdir" : "fs.newfile", { dir: page.path, name: nameField.text }, function (p) {
                    page.navigate(page.path, true)
                    if (nameSheet.op === "newfile") app.openViewer({ kind: "text", path: p, title: U.base(p), edit: true })
                })
                nameSheet.close()
            } }
        }
    }

    Sheet {
        id: renameSheet
        property string target: ""
        title: "Renommer"
        function openIt(p) { target = p; renameField.text = U.base(p); open(); renameField.focusIt() }
        Column {
            width: parent.width; spacing: 18
            Field { id: renameField; width: parent.width; onAccepted: renameOk.clicked() }
            Btn { id: renameOk; text: "Renommer"; primary: true; onClicked: { app.act("fs.rename", { path: renameSheet.target, name: renameField.text }, function () { page.clearSel(); page.navigate(page.path, true) }); renameSheet.close() } }
        }
    }

    Sheet {
        id: deleteSheet
        property var targets: []
        title: "Mettre à la corbeille ?"
        function openIt(t) { targets = t; open() }
        Column {
            width: parent.width; spacing: 18
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26; text: deleteSheet.targets.map(U.base).join("\n") }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"; text: "Les éléments vont dans la corbeille de Windows : on peut les restaurer depuis le PC." }
            Row { spacing: 14
                Btn { text: "Mettre à la corbeille"; primary: true; onClicked: { app.act("fs.delete", { paths: deleteSheet.targets }, function () { app.toast("Mis à la corbeille", ""); page.clearSel(); page.navigate(page.path, true) }); deleteSheet.close() } }
                Btn { text: "Annuler"; onClicked: deleteSheet.close() }
            }
        }
    }

    Sheet {
        id: pathsSheet
        property var targets: []
        title: "Insérer les chemins dans un terminal"
        function openIt(t) { targets = t; open() }
        function text() { return targets.map(function (f) { return f.indexOf(" ") >= 0 ? '"' + f + '"' : f }).join(" ") }
        Column {
            width: parent.width; spacing: 14
            Text { width: parent.width; wrapMode: Text.WrapAnywhere; font.family: app.mono; font.pixelSize: 22; text: pathsSheet.text() }
            Btn { text: "Copier dans le presse-papiers du PC"; onClicked: { app.send("clip.set", { text: pathsSheet.text() }); app.toast("Chemins copiés", ""); pathsSheet.close() } }
            Repeater {
                model: app.sessions.filter(function (s) { return s.status !== "exited" })
                delegate: Btn { width: parent.width; text: "Coller dans « " + modelData.name + " »"; sub: U.shortPath(modelData.cwd); onClicked: { app.send("session.paste", { id: modelData.id, text: pathsSheet.text() + " " }); pathsSheet.close(); page.clearSel(); app.openTerminal(modelData.id) } }
            }
        }
    }

    Sheet {
        id: searchSheet
        title: "Rechercher dans " + U.base(page.path)
        Column {
            width: parent.width; spacing: 18
            Field { id: searchField; width: parent.width; placeholder: "Nom de fichier (plusieurs mots possibles)"; onAccepted: searchGo.clicked() }
            Btn { id: searchGo; text: "Rechercher"; primary: true; onClicked: {
                searchSheet.close()
                page.loading = true; page.searching = true; page.error = ""
                app.request("fs.search", { path: page.path, query: searchField.text }, function (e, d) { page.loading = false; page.searching = false; if (e) page.error = e; else page.searchResults = d })
            } }
        }
    }

    NewTerminalSheet { id: newSheet }

    Pager { id: pager; flick: list }
    Pager { flick: side }
}
