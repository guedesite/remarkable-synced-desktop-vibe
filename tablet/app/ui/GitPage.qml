import QtQuick 2.15
import "util.js" as U

// Git, in the spirit of GitHub Desktop: changed files with check boxes, their
// diff, commit, branches, history, and one button that proposes what comes
// next (Pull, Push, Fetch). Everything runs on the PC, without a terminal.
Item {
    id: page
    property string cwd: ""
    property var st: null              // git.status
    property bool loading: false
    property string error: ""
    property string tab: "changes"     // "changes" | "history"
    property var off: ({})             // files left out of the next commit
    // action in progress
    property string doing: ""
    property string doingText: ""
    property int doingPct: -1
    // right side
    property var shown: null           // { file, k, old, commit }
    property var diff: null
    property bool diffLoading: false
    property string diffError: ""
    // history
    property var commits: []
    property bool more: false
    property bool histLoading: false
    property string histError: ""
    property var commit: null          // the commit opened, with its files
    property bool commitLoading: false

    readonly property bool two: app.landscape          // list and diff side by side
    readonly property int leftW: two ? Math.round(width * 0.4) : width

    Component.onCompleted: start(app.gitWanted)
    Connections {
        target: app
        function onGitPathRequest(p) { page.start(p) }
        function onConnectedChanged() { if (page.cwd && page.visible) page.refresh() }
        function onGitProgress(p) {
            if (!page.doing || !page.st || p.root !== page.st.root) return
            page.doingText = p.text
            page.doingPct = p.pct
        }
    }
    onVisibleChanged: if (visible && cwd && !loading) refresh()

    function start(p) {
        if (p) { open(p); return }
        if (cwd) return
        app.kvGet("git", function (d) { if (page.cwd) return; if (d && d.cwd) page.open(d.cwd); else repoSheet.openIt() })
    }
    function open(p) {
        if (p !== cwd) { cwd = p; st = null; off = {}; commits = []; commit = null; shown = null; diff = null; tab = "changes"; msg.text = "" }
        refresh()
    }
    function refresh() {
        var c = cwd
        loading = true
        error = ""
        app.request("git.status", { cwd: c }, function (e, d) {
            if (c !== page.cwd) return
            page.loading = false
            if (e) { page.error = e; return }
            page.take(d)
            if (d.repo) app.kvSet("git", { cwd: c })
        })
        if (tab === "history") loadHistory(true)
    }
    function take(d) {
        st = d
        if (!shown || shown.commit) return
        // the file being read may have changed, or may be gone
        for (var i = 0; i < (d.files || []).length; i++) if (d.files[i].p === shown.file) { show(d.files[i], ""); return }
        shown = null; diff = null
    }
    function show(f, h) {
        var want = { file: f.p, k: f.k, old: f.o || "", commit: h || "" }
        if (!shown || shown.file !== want.file || shown.commit !== want.commit) diff = null
        shown = want
        diffLoading = true; diffError = ""
        var p = { cwd: cwd, file: f.p, kind: f.k }
        if (f.o) p.old = f.o
        if (h) p.commit = h
        app.request("git.file", p, function (e, d) {
            if (!page.shown || page.shown.file !== want.file || page.shown.commit !== want.commit) return
            page.diffLoading = false
            if (e) page.diffError = e; else page.diff = d
        })
    }
    function loadHistory(first) {
        var c = cwd
        histLoading = true; histError = ""
        app.request("git.history", { cwd: c, skip: first ? 0 : commits.length, count: 40 }, function (e, d) {
            if (c !== page.cwd) return
            page.histLoading = false
            if (e) { page.histError = e; return }
            page.commits = first ? d.list : page.commits.concat(d.list)
            page.more = d.more
        })
    }
    function openCommit(h) {
        commitLoading = true
        commit = { h: h, body: "", files: [] }
        app.request("git.commit", { cwd: cwd, h: h }, function (e, d) {
            page.commitLoading = false
            if (e) { app.toast("Erreur : " + e, ""); page.commit = null; return }
            page.commit = d
            Qt.callLater(cfiles.positionViewAtBeginning)
            if (page.two && d.files.length) page.show(d.files[0], d.h)
        })
    }
    readonly property var names: ({ fetch: "Fetch", pull: "Pull", push: "Push", commit: "Commit", "switch": "Changement de branche", create: "Nouvelle branche",
        merge: "Fusion", abort: "Annulation", shelve: "Mise de côté", unshelve: "Reprise", "undo-commit": "Annulation du commit" })
    function act(p, done) {
        if (doing) { app.toast("« " + names[doing] + " » est encore en cours", ""); return }
        doing = p.action; doingText = ""; doingPct = -1
        p.cwd = cwd
        app.request("git.act", p, function (e, d) {
            page.doing = ""
            if (e) {
                failSheet.message = e; failSheet.op = page.names[p.action]; failSheet.open()
                page.refresh()
                return
            }
            app.toast(d.done, "")
            page.take(d.status)
            if (done) done()
            if (page.tab === "history") page.loadHistory(true)
        })
    }
    function chosen() { return st && st.files ? st.files.filter(function (f) { return !page.off[f.p] }) : [] }
    function pathsOf(files) { var a = []; files.forEach(function (f) { a.push(f.p); if (f.o) a.push(f.o) }); return a }
    function toggle(p) { var o = Object.assign({}, off); if (o[p]) delete o[p]; else o[p] = true; off = o }
    function commitNow(push) {
        act({ action: "commit", message: msg.text, paths: pathsOf(chosen()), push: push }, function () { msg.text = ""; page.off = {} })
    }
    // What GitHub Desktop would propose now.
    function next() {
        if (!st || !st.repo) return null
        if (!st.remotes.length) return null
        if (!st.upstream) return { l: "Publier la branche", a: "push" }
        if (st.behind) return { l: "Pull  ↓ " + st.behind, a: "pull" }
        if (st.ahead) return { l: "Push  ↑ " + st.ahead, a: "push" }
        return { l: "Fetch", a: "fetch" }
    }
    readonly property var marks: ({ M: "modifié", A: "ajouté", D: "supprimé", R: "renommé", U: "conflit", "?": "nouveau" })

    // ------------------------------------------------------------ top bar
    Item {
        id: bar
        width: parent.width; height: 120
        Row {
            id: barL
            anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Btn { visible: app.gitFrom !== ""; small: true; text: "‹ Terminal"; height: 86; onClicked: app.openTerminal(app.gitFrom) }
            Btn { small: true; height: 86; width: Math.min(implicitWidth, 460); text: page.cwd ? U.base(page.st && page.st.root || page.cwd) + " ▾" : "Choisir un dépôt ▾"; sub: "dépôt"; onClicked: repoSheet.openIt() }
            Btn { visible: !!(page.st && page.st.repo); small: true; height: 86; width: Math.min(implicitWidth, 460); text: page.st ? page.st.branch + " ▾" : ""; sub: page.st && page.st.upstream ? "branche" : "branche locale"; onClicked: branchSheet.openIt() }
        }
        Row {
            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Btn {
                visible: !!page.next()
                height: 86; small: true; primary: true
                text: page.next() ? page.next().l : ""
                sub: page.st && page.st.fetched ? "vérifié " + U.ago(page.st.fetched) : "jamais vérifié"
                enabled: page.doing === ""
                onClicked: page.act({ action: page.next().a })
            }
            Btn { small: true; height: 86; text: "↻"; onClicked: page.refresh() }
            Btn { small: true; height: 86; text: "⋯"; visible: !!(page.st && page.st.repo); onClicked: moreSheet.open() }
        }
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
    }

    // ------------------------------------------------------------ what is going on
    Item {
        id: work
        anchors.top: bar.bottom
        width: parent.width
        height: page.doing !== "" ? 96 : (page.st && page.st.busy ? 96 : 0)
        visible: height > 0
        Column {
            visible: page.doing !== ""
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width; spacing: 10
            Text { width: parent.width; elide: Text.ElideRight; font.pixelSize: 26; font.bold: true; text: (page.names[page.doing] || "") + " en cours…  " + page.doingText }
            Progress { width: parent.width; value: page.doingPct >= 0 ? page.doingPct / 100 : -1 }
        }
        Row {
            visible: page.doing === "" && !!(page.st && page.st.busy)
            anchors.verticalCenter: parent.verticalCenter
            spacing: 16
            Text { anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 26; font.bold: true; text: page.st && page.st.busy === "merge" ? "Fusion en attente : résolvez les conflits, puis commit." : "Opération « " + (page.st ? page.st.busy : "") + " » en attente." }
            Btn { small: true; text: "Tout annuler"; onClicked: page.act({ action: "abort" }) }
        }
    }

    Column {
        anchors.top: work.bottom; anchors.topMargin: 40
        width: parent.width; spacing: 24
        visible: !page.st || !page.st.repo
        Loading { width: parent.width; active: page.loading; error: page.error; label: "Lecture du dépôt " + U.base(page.cwd) + "…"; onRetry: page.refresh() }
        Text { visible: !!page.st && !page.st.repo; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 28; text: "« " + U.shortPath(page.cwd) + " » n'est pas un dépôt git." }
        Btn { visible: !page.loading; text: "Choisir un dépôt…"; onClicked: repoSheet.openIt() }
    }

    // ------------------------------------------------------------ left: files or commits
    Item {
        id: left
        visible: !!(page.st && page.st.repo) && (page.two || !page.shown)
        anchors.top: work.bottom; anchors.topMargin: 14
        anchors.bottom: parent.bottom
        width: page.leftW
        Row {
            id: tabs
            spacing: 10
            Btn { small: true; text: "Modifications" + (page.st && page.st.total ? "  " + page.st.total : ""); checked: page.tab === "changes"; onClicked: { page.tab = "changes"; page.shown = null; page.diff = null } }
            Btn { small: true; text: "Historique"; checked: page.tab === "history"; onClicked: { page.tab = "history"; page.shown = null; page.diff = null; page.commit = null; page.loadHistory(true) } }
        }

        // ---- changes
        Item {
            visible: page.tab === "changes"
            anchors.top: tabs.bottom; anchors.topMargin: 10
            anchors.bottom: parent.bottom
            width: parent.width
            Item {
                id: allRow
                width: parent.width; height: visible ? 64 : 0
                visible: !!(page.st && page.st.files && page.st.files.length)
                readonly property bool all: page.chosen().length === (page.st && page.st.files ? page.st.files.length : 0)
                Text { x: 16; anchors.verticalCenter: parent.verticalCenter; font.pixelSize: 24; text: (allRow.all ? "☑" : "☐") + "  " + page.chosen().length + " sur " + (page.st && page.st.files ? page.st.files.length : 0) + " dans le commit" }
                MouseArea { anchors.fill: parent; onClicked: { var o = {}; if (allRow.all) page.st.files.forEach(function (f) { o[f.p] = true }); page.off = o } }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; color: "#999999" }
            }
            ListView {
                id: files
                anchors.top: allRow.bottom
                anchors.bottom: box.top; anchors.bottomMargin: 10
                width: parent.width
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: page.st && page.st.files ? page.st.files : []
                delegate: Rectangle {
                    readonly property bool cur: !!page.shown && page.shown.file === modelData.p
                    readonly property color ink: cur ? "white" : "black"
                    width: files.width; height: 84
                    color: cur ? "black" : (fma.pressed ? "#dddddd" : "white")
                    MouseArea { id: fma; anchors.fill: parent; onClicked: page.show(modelData, "") }
                    Text { id: box1; x: 16; anchors.verticalCenter: parent.verticalCenter; text: page.off[modelData.p] ? "☐" : "☑"; font.pixelSize: 38; color: parent.ink }
                    MouseArea { width: 84; height: parent.height; onClicked: page.toggle(modelData.p) }
                    Column {
                        anchors.left: parent.left; anchors.leftMargin: 84; anchors.right: mark.left; anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        Text { width: parent.width; text: modelData.p.split("/").pop(); font.pixelSize: 27; font.bold: true; elide: Text.ElideMiddle; color: parent.parent.ink }
                        Text { width: parent.width; visible: modelData.p.indexOf("/") > 0; text: modelData.p.replace(/\/[^\/]*$/, ""); font.pixelSize: 20; elide: Text.ElideMiddle; color: parent.parent.cur ? "#dddddd" : "#555555" }
                    }
                    Text { id: mark; anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: page.marks[modelData.k] || modelData.k; font.pixelSize: 21; font.bold: modelData.k === "U"; color: parent.ink }
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#bbbbbb" }
                }
                Text {
                    anchors.centerIn: parent
                    visible: files.count === 0
                    horizontalAlignment: Text.AlignHCenter
                    width: parent.width * 0.85; wrapMode: Text.Wrap
                    font.pixelSize: 28; color: "#444444"
                    text: "Aucune modification." + (page.st && page.st.last ? "\nDernier commit " + U.ago(page.st.last.at) + " :\n« " + page.st.last.s + " »" : "")
                }
            }
            Column {
                id: box
                anchors.bottom: parent.bottom; anchors.bottomMargin: 16
                width: parent.width
                spacing: 10
                visible: !!(page.st && page.st.files && page.st.files.length)
                height: visible ? implicitHeight : 0
                readonly property bool ready: msg.text.trim() !== "" && page.doing === "" && (page.chosen().length > 0 || !!page.st && page.st.busy === "merge")
                Field { id: msg; width: parent.width; placeholder: "Message du commit"; onAccepted: if (box.ready) page.commitNow(false) }
                Row {
                    width: parent.width; spacing: 10
                    Btn { small: true; primary: true; width: parent.width - cp.width - 10; enabled: box.ready; text: "Commit (" + page.chosen().length + ") sur " + (page.st ? page.st.branch : ""); onClicked: page.commitNow(false) }
                    Btn { id: cp; small: true; enabled: box.ready; visible: !!(page.st && page.st.repo && page.st.remotes.length); text: "+ Push"; onClicked: page.commitNow(true) }
                }
            }
        }

        // ---- history
        ListView {
            id: histList
            visible: page.tab === "history" && !page.commit
            anchors.top: tabs.bottom; anchors.topMargin: 10
            anchors.bottom: parent.bottom
            width: parent.width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.commits
            delegate: Rectangle {
                width: histList.width; height: 96
                color: hma.pressed ? "#dddddd" : "white"
                Column {
                    x: 14; width: parent.width - 28; anchors.verticalCenter: parent.verticalCenter
                    Text { width: parent.width; text: (modelData.local ? "↑ " : "") + modelData.s; font.pixelSize: 26; font.bold: true; elide: Text.ElideRight }
                    Text { width: parent.width; text: modelData.a + " · " + U.ago(modelData.at) + " · " + modelData.h + (modelData.refs.length ? " · " + modelData.refs.join(", ") : ""); font.pixelSize: 21; color: "#555555"; elide: Text.ElideRight }
                }
                MouseArea { id: hma; anchors.fill: parent; onClicked: page.openCommit(modelData.h) }
                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#bbbbbb" }
            }
            footer: Item {
                width: histList.width; height: 150
                Loading { x: 14; y: 20; width: parent.width - 28; active: page.histLoading; error: page.histError; label: "Lecture de l'historique…"; onRetry: page.loadHistory(!page.commits.length) }
                Btn { visible: page.more && !page.histLoading && page.histError === ""; anchors.centerIn: parent; small: true; text: "Commits plus anciens"; onClicked: page.loadHistory(false) }
            }
        }
        Item {
            visible: page.tab === "history" && !!page.commit
            anchors.top: tabs.bottom; anchors.topMargin: 10
            anchors.bottom: parent.bottom
            width: parent.width
            ListView {
                id: cfiles
                anchors.fill: parent
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: page.commit ? page.commit.files : []
                header: Column {
                    width: cfiles.width; spacing: 12; bottomPadding: 14
                    Btn { small: true; text: "‹ Tous les commits"; onClicked: { page.commit = null; page.shown = null; page.diff = null } }
                    Loading { width: parent.width; active: page.commitLoading; label: "Lecture du commit…" }
                    Text { visible: !page.commitLoading; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26; text: page.commit ? page.commit.body : "" }
                    Text { visible: !page.commitLoading; width: parent.width; elide: Text.ElideRight; font.pixelSize: 21; color: "#555555"; text: page.commit && page.commit.a ? page.commit.a + " · " + U.dateShort(page.commit.at) + " " + U.hm(page.commit.at) + " · " + page.commit.h + " · " + page.commit.total + " fichier(s)" : "" }
                    Rectangle { width: parent.width; height: 2; color: "#999999" }
                }
                delegate: Rectangle {
                    readonly property bool cur: !!page.shown && page.shown.file === modelData.p
                    width: cfiles.width; height: 72
                    color: cur ? "black" : (cma.pressed ? "#dddddd" : "white")
                    Text { x: 14; anchors.verticalCenter: parent.verticalCenter; width: parent.width - 170; text: modelData.p; font.pixelSize: 25; elide: Text.ElideLeft; color: parent.cur ? "white" : "black" }
                    Text { anchors.right: parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter; text: page.marks[modelData.k] || modelData.k; font.pixelSize: 21; color: parent.cur ? "white" : "black" }
                    MouseArea { id: cma; anchors.fill: parent; onClicked: page.show(modelData, page.commit.h) }
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: "#bbbbbb" }
                }
            }
        }
    }
    Rectangle { visible: left.visible && page.two; x: page.leftW + 14; anchors.top: work.bottom; anchors.bottom: parent.bottom; width: 2; color: "#999999" }

    // ------------------------------------------------------------ right: the diff
    Item {
        id: right
        visible: !!(page.st && page.st.repo) && (page.two || !!page.shown)
        anchors.top: work.bottom; anchors.topMargin: 14
        anchors.bottom: parent.bottom
        anchors.left: parent.left; anchors.leftMargin: page.two ? page.leftW + 30 : 0
        anchors.right: parent.right
        Text { anchors.centerIn: parent; visible: !page.shown; text: "Touchez un fichier pour voir ses modifications."; font.pixelSize: 26; color: "#666666" }
        Item {
            id: dhead
            visible: !!page.shown
            width: parent.width; height: 70
            Btn { id: dback; visible: !page.two; small: true; text: "‹ Fichiers"; onClicked: { page.shown = null; page.diff = null } }
            Text {
                anchors.left: dback.visible ? dback.right : parent.left; anchors.leftMargin: dback.visible ? 14 : 0
                anchors.right: dbtns.left; anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: page.shown ? page.shown.file : ""; font.pixelSize: 26; font.bold: true; elide: Text.ElideLeft
            }
            Row {
                id: dbtns
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Text { anchors.verticalCenter: parent.verticalCenter; visible: !!page.diff; text: page.diff ? "+" + page.diff.add + "  −" + page.diff.del : ""; font.pixelSize: 26; font.bold: true }
                Btn { small: true; visible: !!page.shown && page.shown.k !== "D" && !page.shown.commit; text: "Ouvrir"; onClicked: app.openViewer({ kind: U.kindOf(page.shown.file), path: U.join(page.st.root, page.shown.file.replace(/\//g, "\\")), title: page.shown.file }) }
                Btn { small: true; visible: !!page.shown && !page.shown.commit; text: "Mettre de côté…"; onClicked: { shelveSheet.files = page.st.files.filter(function (f) { return f.p === page.shown.file }); shelveSheet.open() } }
            }
        }
        Loading { anchors.top: dhead.bottom; anchors.topMargin: 24; width: parent.width; active: page.diffLoading && !page.diff; error: page.diffError; label: "Lecture des modifications…"; onRetry: page.show({ p: page.shown.file, k: page.shown.k, o: page.shown.old }, page.shown.commit) }
        Text { anchors.top: dhead.bottom; anchors.topMargin: 24; visible: !!page.diff && !page.diff.lines.length; font.pixelSize: 26; color: "#444444"; text: page.diff && page.diff.binary ? "Fichier binaire : pas d'aperçu." : "Aucune ligne changée (fichier vide, renommé, ou droits)." }
        ListView {
            id: diffList
            visible: !!page.diff && !!page.shown
            anchors.top: dhead.bottom; anchors.topMargin: 8
            anchors.bottom: parent.bottom
            width: parent.width
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: page.diff ? page.diff.lines : []
            delegate: Rectangle {
                readonly property string k: modelData[0]
                width: diffList.width
                height: k === "@" ? 52 : dt.height + 4
                color: k === "+" ? "#c9efc9" : k === "-" ? "#f6cccc" : k === "@" ? "#e6e6e6" : "white"
                Text { x: 8; y: 2; visible: parent.k !== "@"; text: parent.k; font.family: app.mono; font.pixelSize: 22; font.bold: true }
                Text {
                    id: dt
                    x: parent.k === "@" ? 12 : 34
                    y: parent.k === "@" ? 11 : 2
                    width: parent.width - x - 8
                    text: modelData[1]
                    textFormat: Text.PlainText
                    wrapMode: parent.k === "@" ? Text.NoWrap : Text.WrapAnywhere; elide: parent.k === "@" ? Text.ElideRight : Text.ElideNone
                    font.family: app.mono
                    font.pixelSize: 22
                    font.bold: parent.k === "@"
                }
            }
            footer: Text { visible: !!page.diff && page.diff.more > 0; height: visible ? 90 : 0; verticalAlignment: Text.AlignVCenter; font.pixelSize: 24; text: page.diff ? "… et " + page.diff.more + " lignes de plus : ouvrez le fichier." : "" }
        }
    }

    // ------------------------------------------------------------ sheets
    Sheet {
        id: repoSheet
        title: "Choisir un dépôt"
        wide: true
        property var repos: null
        property string error: ""
        function openIt() {
            open(); error = ""
            app.request("projects.list", {}, function (e, d) { if (e) repoSheet.error = e; else repoSheet.repos = d.filter(function (p) { return p.git }) })
        }
        Column {
            width: parent.width; spacing: 10
            Loading { width: parent.width; active: !repoSheet.repos && repoSheet.error === ""; error: repoSheet.error; label: "Recherche des dépôts du PC…"; onRetry: repoSheet.openIt() }
            Row {
                width: parent.width; spacing: 12
                Field { id: rf; width: parent.width - other.width - 12; placeholder: "Filtrer…" }
                Btn { id: other; text: "Autre dossier…"; onClicked: { repoSheet.close(); app.pickFolder("", "Ouvrir ce dépôt", function (p) { page.open(p) }) } }
            }
            Repeater {
                model: (repoSheet.repos || []).filter(function (p) { return !rf.text || p.path.toLowerCase().indexOf(rf.text.toLowerCase()) >= 0 }).slice(0, 60)
                delegate: Btn { width: parent.width; small: true; text: (modelData.fav ? "★ " : "") + modelData.name; sub: U.shortPath(modelData.path); checked: modelData.path === page.cwd; onClicked: { repoSheet.close(); page.open(modelData.path) } }
            }
        }
    }

    Sheet {
        id: branchSheet
        title: "Branches"
        wide: true
        property var b: null
        property string error: ""
        function openIt() {
            open(); b = null; error = ""; bf.text = ""
            app.request("git.branches", { cwd: page.cwd }, function (e, d) { if (e) branchSheet.error = e; else branchSheet.b = d })
        }
        function match(l) { var q = bf.text.toLowerCase(); return (l || []).filter(function (x) { return !q || x.name.toLowerCase().indexOf(q) >= 0 }).slice(0, 80) }
        Column {
            width: parent.width; spacing: 10
            Row {
                width: parent.width; spacing: 12
                Field { id: bf; width: parent.width - nb.width - 12; placeholder: "Filtrer, ou nom d'une nouvelle branche" }
                Btn { id: nb; text: "Créer"; enabled: bf.text.trim() !== ""; onClicked: { var n = bf.text.trim().replace(/\s+/g, "-"); branchSheet.close(); page.act({ action: "create", branch: n }) } }
            }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 22; color: "#555555"; text: "Touchez une branche pour y aller. Une nouvelle branche part de « " + (page.st ? page.st.branch : "") + " »." }
            Loading { width: parent.width; active: !branchSheet.b && branchSheet.error === ""; error: branchSheet.error; label: "Lecture des branches…"; onRetry: branchSheet.openIt() }
            Repeater {
                model: branchSheet.match(branchSheet.b && branchSheet.b.local)
                delegate: Rectangle {
                    width: parent.width; height: 92; radius: 10; border.width: 2
                    color: modelData.head ? "black" : (bma.pressed ? "#dddddd" : "white")
                    MouseArea { id: bma; anchors.fill: parent; enabled: !modelData.head; onClicked: { branchSheet.close(); page.act({ action: "switch", branch: modelData.name }) } }
                    Column {
                        anchors.left: parent.left; anchors.leftMargin: 20; anchors.right: mg.visible ? mg.left : parent.right; anchors.rightMargin: 14; anchors.verticalCenter: parent.verticalCenter
                        Text { width: parent.width; text: modelData.name + (modelData.track ? "   " + modelData.track.replace("ahead ", "↑").replace("behind ", "↓").replace("gone", "supprimée du serveur") : ""); font.pixelSize: 27; font.bold: true; elide: Text.ElideRight; color: modelData.head ? "white" : "black" }
                        Text { width: parent.width; text: U.ago(modelData.at) + " · " + modelData.s; font.pixelSize: 21; elide: Text.ElideRight; color: modelData.head ? "#dddddd" : "#555555" }
                    }
                    Btn { id: mg; visible: !modelData.head; small: true; anchors.right: parent.right; anchors.rightMargin: 11; anchors.verticalCenter: parent.verticalCenter; text: "Fusionner ici"; onClicked: { branchSheet.close(); mergeSheet.from = modelData.name; mergeSheet.open() } }
                }
            }
            Text { visible: branchSheet.match(branchSheet.b && branchSheet.b.remote).length > 0; text: "Sur le serveur"; font.pixelSize: 28; font.bold: true }
            Repeater {
                model: branchSheet.match(branchSheet.b && branchSheet.b.remote)
                delegate: Btn { width: parent.width; small: true; text: modelData.name; sub: U.ago(modelData.at) + " · " + modelData.s; onClicked: { branchSheet.close(); page.act({ action: "switch", branch: modelData.name, remote: true }) } }
            }
        }
    }

    Sheet {
        id: mergeSheet
        property string from: ""
        title: "Fusionner"
        Column {
            width: parent.width; spacing: 20
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 28; text: "Fusionner « " + mergeSheet.from + " » dans « " + (page.st ? page.st.branch : "") + " » ?\nRien n'est envoyé au serveur avant un Push." }
            Row { spacing: 14
                Btn { text: "Fusionner"; primary: true; onClicked: { mergeSheet.close(); page.act({ action: "merge", branch: mergeSheet.from }) } }
                Btn { text: "Annuler"; onClicked: mergeSheet.close() }
            }
        }
    }

    Sheet {
        id: shelveSheet
        property var files: []
        title: "Mettre de côté ?"
        Column {
            width: parent.width; spacing: 20
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26; text: shelveSheet.files.slice(0, 12).map(function (f) { return f.p }).join("\n") + (shelveSheet.files.length > 12 ? "\n… et " + (shelveSheet.files.length - 12) + " autres" : "") }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"; text: "Ces fichiers reviennent à leur version du dernier commit. Vos modifications vont dans le « stash » de git : le menu ⋯ → « Reprendre » les remet." }
            Row { spacing: 14
                Btn { text: "Mettre de côté"; primary: true; onClicked: { shelveSheet.close(); page.act({ action: "shelve", paths: page.pathsOf(shelveSheet.files) }) } }
                Btn { text: "Annuler"; onClicked: shelveSheet.close() }
            }
        }
    }

    Sheet {
        id: moreSheet
        title: page.st ? U.base(page.st.root || page.cwd) : "Git"
        Column {
            width: parent.width; spacing: 16
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#444444"; text: page.st ? U.shortPath(page.st.root || "") + (page.st.upstream ? "\nSuit " + page.st.upstream + " · ↑ " + page.st.ahead + "  ↓ " + page.st.behind : "") + (page.st.stashes && page.st.stashes.length ? "\nMis de côté : " + page.st.stashes.length : "") : "" }
            Flow {
                width: parent.width; spacing: 14
                Btn { text: "Fetch"; onClicked: { moreSheet.close(); page.act({ action: "fetch" }) } }
                Btn { text: "Pull"; onClicked: { moreSheet.close(); page.act({ action: "pull" }) } }
                Btn { text: "Push"; onClicked: { moreSheet.close(); page.act({ action: "push" }) } }
                Btn { text: "Tout mettre de côté…"; visible: !!(page.st && page.st.files && page.st.files.length); onClicked: { moreSheet.close(); shelveSheet.files = page.st.files; shelveSheet.open() } }
                Btn { text: "Reprendre ce qui est de côté"; visible: !!(page.st && page.st.stashes && page.st.stashes.length); onClicked: { moreSheet.close(); page.act({ action: "unshelve" }) } }
                Btn { text: "Annuler le dernier commit"; visible: !!(page.st && page.st.last && (page.st.ahead || !page.st.upstream)); onClicked: { moreSheet.close(); page.act({ action: "undo-commit" }) } }
                Btn { text: "Terminal ici"; onClicked: { moreSheet.close(); app.newTerminal({ cwd: page.st.root }) } }
                Btn { text: "Fichiers"; onClicked: { moreSheet.close(); app.openFiles(page.st.root) } }
            }
        }
    }

    Sheet {
        id: failSheet
        property string message: ""
        property string op: ""
        title: op + " : échec"
        Column {
            width: parent.width; spacing: 20
            Text { width: parent.width; wrapMode: Text.WrapAtWordBoundaryOrAnywhere; font.pixelSize: 28; text: failSheet.message }
            Row { spacing: 14
                Btn { text: "Fermer"; primary: true; onClicked: failSheet.close() }
                Btn { text: "Ouvrir un terminal"; onClicked: { failSheet.close(); app.newTerminal({ cwd: page.st && page.st.root || page.cwd }) } }
            }
        }
    }

    Pager { flick: files }
    Pager { flick: histList }
    Pager { flick: cfiles }
    Pager { flick: diffList }
}
