import QtQuick 2.15
import "util.js" as U

// Full-screen reader: PDF pages, pictures, Markdown, text (editable for PC
// files), and the text of other terminal windows of the PC.
Rectangle {
    id: v
    visible: false
    z: 80
    color: "white"
    property var spec: ({})
    property string kind: ""
    property string text: ""
    property bool editing: false
    property double mtime: 0
    property int pages: 0
    property real ratio: 1.414
    property real zoom: 1.0
    property bool loading: false
    property string err: ""

    function show(s) {
        // Empty the old page list before switching documents: otherwise the
        // previous PDF's pages briefly ask the new item for its "pages".
        pages = 0
        kind = s.kind || "text"
        spec = s
        text = s.text || ""
        editing = false
        err = ""
        zoom = 1.0
        pages = s.pages || 0
        ratio = s.ratio || 1.414
        visible = true
        flick.contentY = 0
        flick.contentX = 0
        if (kind === "foreign") loadForeign()
        else if ((kind === "text" || kind === "markdown") && !s.text) loadText()
        else if (kind === "pdf" && s.path && !s.pages) {
            loading = true
            app.request("fs.info", { path: s.path }, function (e, d) { loading = false; if (e) v.err = e; else { v.pages = d.pages; v.ratio = d.ratio || 1.414; v.mtime = d.mtime } })
        }
        if (s.edit) editing = true
    }
    function close() { visible = false; spec = ({}); app.forceActiveFocus() }

    function loadText() {
        loading = true
        if (spec.item) app.request("inbox.read", { id: spec.item.id }, function (e, d) { loading = false; v.text = e ? "Erreur : " + e : d })
        else app.request("fs.read", { path: spec.path }, function (e, d) {
            loading = false
            if (e) { v.err = e; return }
            v.mtime = d.mtime
            v.text = d.binary ? "(fichier binaire : aperçu impossible)" : d.text + (d.truncated ? "\n\n[… tronqué : fichier de " + U.size(d.size) + "]" : "")
        })
    }
    function loadForeign() {
        loading = true
        v.text = ""
        app.request("foreign.read", { hwnd: spec.hwnd }, function (e, d) {
            loading = false
            v.text = e ? "Erreur : " + e : (d.text || "(aucun texte lisible)")
            Qt.callLater(function () { flick.contentY = Math.max(0, flick.contentHeight - flick.height) })
        })
    }
    function save() {
        app.request("fs.write", { path: spec.path, text: editor.text, mtime: v.mtime }, function (e, d) {
            if (e) { app.toast("Non enregistré : " + e, ""); return }
            v.mtime = d.mtime
            v.text = editor.text
            v.editing = false
            app.toast("Enregistré sur le PC", "")
        })
    }
    function pageUrl(n) {
        var w = Math.min(3000, Math.round(flick.width * v.zoom))
        w = Math.ceil(w / 270) * 270   // few distinct sizes: better caching
        if (spec.item) return app.blob("/inbox/" + spec.item.id + "/page/" + n + "?w=" + w)
        return app.blob("/fs/page?path=" + encodeURIComponent(spec.path) + "&n=" + n + "&w=" + w + "&_v=" + v.mtime)
    }
    function imageUrl() {
        var w = Math.min(3000, Math.ceil(flick.width * v.zoom / 270) * 270)
        if (spec.item) return app.blob("/inbox/" + spec.item.id + "/image?w=" + w)
        return app.blob("/fs/image?path=" + encodeURIComponent(spec.path) + "&w=" + w + "&_v=" + (spec.size || 0))
    }

    // ------------------------------------------------------------ bar
    Rectangle {
        id: bar
        width: parent.width; height: 112
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
        Btn { id: backBtn; small: true; text: "‹ Retour"; anchors.left: parent.left; anchors.leftMargin: 18; anchors.verticalCenter: parent.verticalCenter; onClicked: v.close() }
        Column {
            anchors.left: backBtn.right; anchors.leftMargin: 22
            anchors.right: tools.left; anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            Text { width: parent.width; text: v.spec.title || ""; font.pixelSize: 32; font.bold: true; elide: Text.ElideMiddle }
            Text {
                width: parent.width; font.pixelSize: 22; color: "#444444"; elide: Text.ElideMiddle
                text: v.spec.item ? (U.dateShort(v.spec.item.created) + " " + U.hm(v.spec.item.created) + (v.spec.item.session ? " · depuis " + (v.spec.item.session.name || "") + (v.spec.item.session.cwd ? " (" + U.shortPath(v.spec.item.session.cwd) + ")" : "") : "") + (v.spec.item.note ? " · " + v.spec.item.note : ""))
                      : (v.spec.path ? U.shortPath(v.spec.path) : (v.kind === "foreign" ? "Lecture seule · texte visible de la fenêtre" : ""))
            }
        }
        Row {
            id: tools
            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Text { visible: v.kind === "pdf"; anchors.verticalCenter: parent.verticalCenter; text: v.pages + " p."; font.pixelSize: 26 }
            Btn { small: true; visible: v.kind === "pdf" || v.kind === "image"; text: "−"; onClicked: v.zoom = Math.max(1, v.zoom - 0.5) }
            Btn { small: true; visible: v.kind === "pdf" || v.kind === "image"; text: "+"; onClicked: v.zoom = Math.min(3, v.zoom + 0.5) }
            Btn { small: true; visible: v.kind === "foreign"; text: "Actualiser"; onClicked: v.loadForeign() }
            Btn { small: true; visible: !!v.spec.path && (v.kind === "text" || v.kind === "markdown") && !v.editing; text: "Modifier"; onClicked: { v.editing = true; editor.forceActiveFocus() } }
            Btn { small: true; visible: v.editing; primary: true; text: "Enregistrer"; onClicked: v.save() }
            Btn { small: true; visible: v.editing; text: "Annuler"; onClicked: { v.editing = false; editor.text = v.text } }
            Btn { small: true; visible: !!v.spec.path && !v.editing; text: "→ Reçus"; onClicked: app.act("fs.toInbox", { path: v.spec.path }, function () { app.toast("Gardé dans Reçus (lisible hors ligne)", "") }) }
            Btn { small: true; visible: (v.kind === "text" || v.kind === "markdown" || v.kind === "foreign") && !v.editing; text: "Copier"; onClicked: app.act("clip.set", { text: v.text }, function () { app.toast("Texte copié dans le presse-papiers du PC", "") }) }
            Btn { small: true; visible: (v.kind === "text" || v.kind === "markdown") && !v.editing; primary: true; text: "→ Terminal…"; onClicked: toTerm.openIt(v.text) }
            Btn { small: true; visible: !!v.spec.item; text: "Enregistrer dans…"; onClicked: saveSheet.openIt() }
        }
    }

    Loading {
        id: load
        z: 2
        anchors.centerIn: parent
        width: 800
        readonly property bool fetching: v.kind === "image" && img.status === Image.Loading
        active: v.loading || fetching
        error: v.err !== "" ? v.err : (v.kind === "image" && img.status === Image.Error ? "image non reçue" : "")
        value: fetching ? app.downloadValue() : -1
        label: fetching ? "Réception de l'image…  " + app.downloadText() : "Chargement de " + (v.spec.title || "") + "…"
        onRetry: v.show(v.spec)
    }

    // ------------------------------------------------------------ content
    Flickable {
        id: flick
        anchors.top: bar.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: navCol.left
        anchors.leftMargin: 20
        anchors.rightMargin: 10
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: v.kind === "pdf" || v.kind === "image" ? width * v.zoom : width
        contentHeight: content.height + 40
        interactive: !v.editing

        Item {
            id: content
            width: flick.contentWidth
            height: v.kind === "pdf" ? pdfCol.height : (v.kind === "image" ? img.height : (v.editing ? editor.height : txt.height))

            Column {
                id: pdfCol
                visible: v.kind === "pdf"
                width: parent.width
                spacing: 16
                Repeater {
                    model: v.kind === "pdf" ? v.pages : 0
                    delegate: Rectangle {
                        width: pdfCol.width
                        height: pimg.status === Image.Ready ? pimg.paintedHeight + 4 : width * v.ratio
                        border.width: 2
                        Image {
                            id: pimg
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 2
                            width: parent.width - 4
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            cache: false
                            // pages load when they come near the screen
                            property bool near: (parent.y + parent.height > flick.contentY - flick.height) && (parent.y < flick.contentY + 2 * flick.height)
                            property bool wanted: false
                            onNearChanged: if (near) wanted = true
                            Component.onCompleted: if (near) wanted = true
                            source: wanted ? v.pageUrl(index) : ""
                        }
                        Loading {
                            anchors.centerIn: parent; width: 640
                            active: pimg.status === Image.Loading
                            error: pimg.status === Image.Error ? "page " + (index + 1) + " non reçue" : ""
                            value: app.downloadValue()
                            label: "Page " + (index + 1) + "…  " + app.downloadText()
                            onRetry: { pimg.wanted = false; pimg.wanted = true }
                        }
                    }
                }
            }

            Image {
                id: img
                visible: v.kind === "image"
                width: parent.width
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                source: v.kind === "image" && v.visible ? v.imageUrl() : ""
            }

            Text {
                id: txt
                visible: (v.kind === "text" || v.kind === "markdown" || v.kind === "foreign") && !v.editing
                width: parent.width - 20
                // Markdown code blocks never wrap and would be cut at the right
                // edge: show them as wrapping lines instead (U.wrapCodeBlocks).
                text: v.kind === "markdown" ? U.wrapCodeBlocks(v.text) : v.text
                textFormat: v.kind === "markdown" ? Text.MarkdownText : Text.PlainText
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                font.family: v.kind === "markdown" ? "" : app.mono
                font.pixelSize: v.kind === "markdown" ? 30 : 24
                onLinkActivated: (l) => app.toast(l, "")
            }
            TextEdit {
                id: editor
                visible: v.editing
                width: parent.width - 20
                height: Math.max(flick.height, contentHeight + 40)
                text: v.text
                font.family: app.mono
                font.pixelSize: 26
                wrapMode: TextEdit.WrapAnywhere
                selectByMouse: true
                selectionColor: "black"
                selectedTextColor: "white"
            }
        }

        PinchArea {
            anchors.fill: parent
            enabled: v.kind === "pdf" || v.kind === "image"
            property real startZoom: 1
            onPinchStarted: { startZoom = v.zoom; zooming.on = true }
            onPinchUpdated: (p) => {
                // what is between the fingers stays there
                var old = v.zoom, x = p.center.x - flick.contentX, y = p.center.y - flick.contentY
                v.zoom = Math.max(1, Math.min(3, startZoom * p.scale))
                var k = v.zoom / old
                flick.contentX = Math.max(0, Math.min(flick.contentWidth - flick.width, p.center.x * k - x))
                flick.contentY = Math.max(0, Math.min(Math.max(0, flick.contentHeight - flick.height), p.center.y * k - y))
            }
            onPinchFinished: zooming.on = false
        }
    }
    FastInk { id: zooming; anchors.fill: flick; hold: false }

    Column {
        id: navCol
        anchors.right: parent.right; anchors.rightMargin: 14
        anchors.verticalCenter: flick.verticalCenter
        spacing: 14
        width: 96
        Btn { width: 96; fontSize: 24; text: "Haut"; onClicked: flick.contentY = 0 }
        Btn { width: 96; text: "↑"; onClicked: flick.contentY = Math.max(0, flick.contentY - flick.height * 0.9) }
        Btn { width: 96; text: "↓"; onClicked: flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), flick.contentY + flick.height * 0.9) }
        Btn { width: 96; text: "Fin"; onClicked: flick.contentY = Math.max(0, flick.contentHeight - flick.height) }
    }

    // Copy an item of Reçus into a project folder on the PC.
    Sheet {
        id: saveSheet
        title: "Enregistrer sur le PC"
        property var projects: []
        property var places: []
        function openIt() {
            open()
            app.request("fs.places", {}, function (e, d) { if (!e) saveSheet.places = d.places })
            app.request("projects.list", {}, function (e, d) { if (!e) saveSheet.projects = d.slice(0, 25) })
        }
        Column {
            width: parent.width; spacing: 10
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"; text: "Copie « " + (v.spec.item ? v.spec.item.file : "") + " » dans le dossier choisi." }
            Repeater {
                model: saveSheet.places
                delegate: Btn { width: parent.width; small: true; text: modelData.name; onClicked: { app.act("inbox.save", { id: v.spec.item.id, dest: modelData.path }, null); saveSheet.close() } }
            }
            Repeater {
                model: saveSheet.projects
                delegate: Btn { width: parent.width; small: true; text: modelData.name; sub: U.shortPath(modelData.path); onClicked: { app.act("inbox.save", { id: v.spec.item.id, dest: modelData.path }, null); saveSheet.close() } }
            }
        }
    }

    SendToTerminalSheet { id: toTerm; offerClipboard: false }
    Pager { id: pager; flick: flick; controls: false; pictures: v.kind === "pdf" || v.kind === "image" }
}
