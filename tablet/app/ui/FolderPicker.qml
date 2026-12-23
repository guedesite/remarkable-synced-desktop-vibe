import QtQuick 2.15
import "util.js" as U

// Browse the PC's folders like the Files page and pick one.
// "Choisir ce dossier" picks the folder being shown.
Sheet {
    id: fp
    title: "Choisir un dossier"
    wide: true
    property string path: ""
    property var listing: null
    property var places: null
    property bool asProject: true
    property string action: "Choisir ce dossier"
    signal picked(string path)
    property bool loading: false
    property string error: ""
    property string wanted: ""
    // Opens on a real list at once (the home folder when nothing was asked).
    function openAt(p) {
        open()
        app.request("fs.places", { fast: true }, function (e, d) {
            if (e) return
            fp.places = d
            if (!d.explorer.length && app.features.indexOf("places") >= 0)
                app.request("fs.explorer", {}, function (e2, w) { if (!e2) fp.places = Object.assign({}, fp.places, { explorer: w }) })
        })
        path = ""; listing = null
        go(p || "~")
    }
    function go(p) {
        filter.text = ""
        wanted = p
        loading = true
        error = ""
        app.request("fs.list", { path: p }, function (e, d) {
            if (fp.wanted !== p) return    // another folder was touched meanwhile
            fp.loading = false
            if (e) { fp.error = String(e); return }
            fp.path = d.path
            fp.listing = d
        })
    }
    function dirs() {
        if (!listing) return []
        var q = filter.text.toLowerCase()
        return listing.entries.filter(function (x) { return x.d && !x.h && (!q || x.n.toLowerCase().indexOf(q) >= 0) })
    }
    function join(n) { return path.replace(/[\\/]+$/, "") + "\\" + n }
    function choose() {
        var p = path
        if (asProject) app.act("projects.favorite", { path: p, on: true }, function () {})
        close()
        picked(p)
    }

    Column {
        width: parent.width
        spacing: 14

        // Places: always visible, the quickest way to start
        Flow {
            width: parent.width; spacing: 10
            Repeater {
                model: fp.places ? fp.places.places : []
                delegate: Btn { small: true; text: modelData.name; checked: fp.path === modelData.path; onClicked: fp.go(modelData.path) }
            }
            Repeater {
                model: fp.places ? fp.places.drives : []
                delegate: Btn { small: true; text: "Disque " + modelData.name; onClicked: fp.go(modelData.root) }
            }
        }
        Column {
            visible: !!(fp.places && fp.places.explorer && fp.places.explorer.length)
            width: parent.width; spacing: 8
            Text { text: "Ouvert dans l'Explorateur du PC"; font.pixelSize: 24; color: "#555555" }
            Flow {
                width: parent.width; spacing: 10
                Repeater {
                    model: fp.places ? fp.places.explorer.filter(function (x) { return !!x.path }) : []
                    delegate: Btn { small: true; text: modelData.title; onClicked: fp.go(modelData.path) }
                }
            }
        }

        Rectangle { width: parent.width; height: 2; color: "black" }

        Loading {
            width: parent.width
            active: fp.loading
            error: fp.error
            label: "Lecture de " + (fp.wanted === "~" ? "votre dossier" : U.base(fp.wanted) || fp.wanted) + "…"
            onRetry: fp.go(fp.wanted)
        }

        // Current folder + actions
        Row {
            visible: fp.path !== ""
            width: parent.width; spacing: 12
            Btn { id: upBtn; small: true; text: "‹ Parent"; enabled: !!(fp.listing && fp.listing.parent); onClicked: fp.go(fp.listing.parent) }
            Text { anchors.verticalCenter: parent.verticalCenter; width: parent.width - upBtn.width - 12; text: U.shortPath(fp.path); font.pixelSize: 28; font.bold: true; font.family: app.mono; elide: Text.ElideLeft }
        }
        Row {
            visible: fp.path !== ""
            spacing: 14
            Btn { text: fp.action; primary: true; onClicked: fp.choose() }
            Btn { text: fp.asProject ? "☑ l'ajouter aux projets" : "☐ l'ajouter aux projets"; onClicked: fp.asProject = !fp.asProject }
        }
        Field { id: filter; visible: fp.path !== "" && !!fp.listing && fp.listing.entries.length > 12; width: parent.width; placeholder: "Filtrer les sous-dossiers…" }
        Text {
            visible: !fp.loading && fp.path !== "" && !!fp.listing && fp.dirs().length === 0
            text: "Aucun sous-dossier."; font.pixelSize: 26; color: "#555555"
        }
        Grid {
            visible: fp.path !== "" && !fp.loading
            width: parent.width
            columns: 2
            spacing: 10
            Repeater {
                model: fp.dirs()
                delegate: Rectangle {
                    width: (parent.width - 10) / 2; height: 78; radius: 10; border.width: 2
                    color: dma.pressed ? "#dddddd" : "white"
                    Text { x: 20; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 40; text: "▸ " + modelData.n; font.pixelSize: 27; elide: Text.ElideRight }
                    MouseArea { id: dma; anchors.fill: parent; onClicked: fp.go(fp.join(modelData.n)) }
                }
            }
        }
    }
}
