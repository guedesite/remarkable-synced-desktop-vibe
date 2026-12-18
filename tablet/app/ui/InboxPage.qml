import QtQuick 2.15
import "util.js" as U

// "Reçus": documents, screenshots and notes sent to the tablet, newest first,
// grouped by day, with the terminal or folder they came from.
Item {
    id: page
    property string filter: "all"   // all | pdf | image | text | session:<id>

    Connections {
        target: app
        function onInboxOpenRequest(id) {
            for (var i = 0; i < app.inbox.length; i++) if (app.inbox[i].id === id) { page.openItem(app.inbox[i]); return }
        }
    }

    function matches(it) {
        if (filter === "all") return true
        if (filter === "pinned") return it.pinned
        if (filter === "pdf") return it.kind === "pdf"
        if (filter === "image") return it.kind === "image"
        if (filter === "text") return it.kind === "text" || it.kind === "markdown" || it.kind === "note"
        if (filter.indexOf("src:") === 0) return it.session && (it.session.name || it.session.id) === filter.substr(4)
        return true
    }
    function rows() {
        var out = [], last = ""
        var list = app.inbox.filter(matches)
        for (var i = 0; i < list.length; i++) {
            var g = U.dayGroup(list[i].created)
            if (g !== last) { out.push({ header: g }); last = g }
            out.push(list[i])
        }
        return out
    }
    function sources() {
        var seen = {}, res = []
        app.inbox.forEach(function (it) { var n = it.session && (it.session.name || it.session.id); if (n && !seen[n]) { seen[n] = 1; res.push(n) } })
        return res.slice(0, 8)
    }
    function openItem(it) {
        if (!it.read) app.send("inbox.update", { id: it.id, patch: { read: true } })
        var spec = { kind: it.kind, title: it.title, item: it }
        if (it.kind === "pdf") { spec.pages = it.pages || 1; spec.ratio = it.ratio || 1.41 }
        app.openViewer(spec)
    }

    PageHeader {
        id: hdr
        title: "Reçus"
        subtitle: app.inbox.length + " élément(s)" + (app.unread ? " · " + app.unread + " non lu(s)" : "")
        Btn { text: "Tout marquer lu"; visible: app.unread > 0; onClicked: app.inbox.forEach(function (it) { if (!it.read) app.send("inbox.update", { id: it.id, patch: { read: true } }) }) }
        Btn { text: "Capturer…"; onClicked: captureSheet.openIt() }
        Btn { text: "↻"; onClicked: app.refreshInbox() }
    }

    Flow {
        id: chips
        anchors.top: hdr.bottom; anchors.topMargin: 18
        width: parent.width
        spacing: 10
        Repeater {
            model: [{ id: "all", l: "Tout" }, { id: "pinned", l: "Épinglés" }, { id: "pdf", l: "Documents" }, { id: "image", l: "Captures" }, { id: "text", l: "Textes" }]
            delegate: Btn { small: true; text: modelData.l; checked: page.filter === modelData.id; onClicked: page.filter = modelData.id }
        }
        Repeater {
            model: page.sources()
            delegate: Btn { small: true; text: "⌁ " + modelData; checked: page.filter === "src:" + modelData; onClicked: page.filter = "src:" + modelData }
        }
    }

    ListView {
        id: list
        anchors.top: chips.bottom; anchors.topMargin: 16
        anchors.bottom: parent.bottom
        width: parent.width
        clip: true
        spacing: 10
        boundsBehavior: Flickable.StopAtBounds
        model: page.rows()
        delegate: Loader {
            width: list.width
            sourceComponent: modelData.header ? headerC : itemC
            property var d: modelData
        }
        Text {
            anchors.centerIn: parent
            visible: list.count === 0
            width: parent.width * 0.8
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.pixelSize: 30; color: "#555555"
            text: "Rien pour l'instant.\nDepuis le PC, Claude Code peut vous envoyer un PDF, une capture ou une note avec la commande « paper send ».\nLe bouton « Capturer… » prend une capture d'une page web ou d'une fenêtre."
        }
    }
    Component {
        id: headerC
        Text { text: d.header; font.pixelSize: 30; font.bold: true; topPadding: 14; bottomPadding: 4 }
    }
    Component {
        id: itemC
        Rectangle {
            height: 150
            radius: 12
            border.width: d.read ? 2 : 5
            color: ima.pressed ? "#dddddd" : "white"
            Rectangle {
                id: thumb
                x: 14; y: 14; width: 100; height: 122; radius: 6
                border.width: 2
                clip: true
                Image {
                    anchors.fill: parent; anchors.margins: 2
                    visible: d.kind === "image" || d.kind === "pdf"
                    asynchronous: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize.width: 200
                    source: d.kind === "image" ? app.blob("/inbox/" + d.id + "/image?w=1620") : (d.kind === "pdf" ? app.blob("/inbox/" + d.id + "/page/0?w=1620") : "")
                }
                Text {
                    anchors.centerIn: parent
                    visible: d.kind !== "image" && d.kind !== "pdf"
                    text: d.kind === "markdown" ? "MD" : "TXT"
                    font.pixelSize: 28; font.bold: true
                }
            }
            Column {
                anchors.left: thumb.right; anchors.leftMargin: 24
                anchors.right: actions.left; anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 4
                Text { width: parent.width; text: (d.pinned ? "★ " : "") + d.title; font.pixelSize: 30; font.bold: !d.read; elide: Text.ElideRight }
                Text { width: parent.width; visible: d.note !== ""; text: d.note; font.pixelSize: 24; elide: Text.ElideRight; maximumLineCount: 1 }
                Text {
                    width: parent.width
                    text: U.hm(d.created) + " · " + (d.kind === "pdf" ? (d.pages || 1) + " p." : d.kind) + " · " + U.size(d.size)
                          + (d.session ? " · depuis " + (d.session.name || "terminal") : (d.source ? " · " + d.source : ""))
                    font.pixelSize: 21; color: "#555555"; elide: Text.ElideRight
                }
            }
            Row {
                id: actions
                anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Btn { small: true; text: d.pinned ? "Désépingler" : "Épingler"; onClicked: app.send("inbox.update", { id: d.id, patch: { pinned: !d.pinned } }) }
                Btn { small: true; text: "Suppr."; onClicked: app.send("inbox.delete", { id: d.id }) }
            }
            MouseArea { id: ima; anchors.left: parent.left; anchors.right: actions.left; height: parent.height; onClicked: page.openItem(d) }
        }
    }

    // Capture a web page or a window of the PC into Reçus.
    Sheet {
        id: captureSheet
        title: "Capturer dans Reçus"
        wide: true
        property var windows: null
        function openIt() { windows = null; open(); app.request("windows.list", {}, function (e, d) { captureSheet.windows = e ? [] : d }) }
        Column {
            width: parent.width; spacing: 16
            Text { text: "Page web (fonctionne écrans éteints)"; font.pixelSize: 30; font.bold: true }
            Field { id: urlField; width: parent.width; placeholder: "localhost:3000, https://…, ou chemin d'un fichier .html"; mono: true }
            Row {
                spacing: 12
                Btn { text: "Capture (format tablette)"; primary: true; onClicked: { app.act("capture.url", { url: urlField.text }, function () { app.toast("Capture ajoutée", "") }); app.toast("Capture en cours…", ""); captureSheet.close() } }
                Btn { text: "Page entière en PDF"; onClicked: { app.act("capture.url", { url: urlField.text, pdf: true }, function () { app.toast("PDF ajouté", "") }); app.toast("Conversion en cours…", ""); captureSheet.close() } }
            }
            Text { text: "Fenêtre du PC"; font.pixelSize: 30; font.bold: true }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 22; color: "#555555"; text: "Si les écrans sont éteints, certaines fenêtres peuvent sortir noires." }
            Btn { text: "Tout l'écran"; onClicked: { app.act("capture.window", { hwnd: 0, title: "Écran" }, function () { app.toast("Capture ajoutée", "") }); captureSheet.close() } }
            Text { visible: !captureSheet.windows; text: "Liste des fenêtres…"; font.pixelSize: 26 }
            Repeater {
                model: captureSheet.windows || []
                delegate: Btn { width: parent.width; small: true; text: modelData.title; onClicked: { app.act("capture.window", { hwnd: modelData.hwnd, title: modelData.title }, function () { app.toast("Capture ajoutée", "") }); captureSheet.close() } }
            }
        }
    }

    Pager { id: pager; flick: list }
}
