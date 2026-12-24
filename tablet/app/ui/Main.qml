import QtQuick 2.15
import QtWebSockets
import "util.js" as U

// Paper Desk: terminals, files and documents of the PC, on paper.
Rectangle {
    id: app
    color: "white"
    focus: true

    // Set by the stub loader.
    property var appRoot
    property var endpoint
    signal requestClose
    signal requestTerminate
    signal requestReload

    readonly property string version: "1.1"
    readonly property string backend: "http://127.0.0.1:7781"
    readonly property bool landscape: width > height
    // Another name until the font is loaded: if the name did not change, text
    // measured too early would keep the metrics of the fallback font for ever
    // (terminals came out with cells almost twice too wide).
    readonly property string mono: monoFont.status === FontLoader.Ready ? monoFont.name : "monospace"

    // ----------------------------------------------------------- state
    property string token: ""
    property bool online: linkUp && helloDone
    property bool helloDone: false
    property string host: ""
    property int latency: -1
    // Link to the PC, as told by the relay (tablet/backend/link.go)
    property bool linkUp: false
    property bool linkSlow: false
    property int silent: 0             // seconds without an answer, when slow
    property int attempt: 0
    property double downSince: Date.now()
    property int downFor: 0
    property string linkError: ""
    property var features: []          // what this PC service can do (empty: older service)
    property string route: ""
    property var sessions: []
    property var inbox: []
    property int unread: 0
    property var jobs: ({})
    property string page: "sessions"
    property string openSession: ""     // id of the terminal shown full screen
    property var settings: ({ fontSize: 26, colorMode: "paper", interval: 250, showHidden: false })
    property var visited: ({ sessions: true })
    property var tabletStatus: ({})

    // A QML file that fails to load: send the compiler message to the PC log.
    function reportError(src) {
        var c = Qt.createComponent(src)
        var msg = c.status === Component.Error ? c.errorString() : "chargement impossible"
        console.warn(msg)
        send("client.log", { level: "error", text: String(src) + ": " + msg })
        toast("Erreur d'interface : " + String(src).split("/").pop(), "")
    }
    // Self-check: compile every component of the interface once, a few seconds
    // after start, and report to the PC log. The tablet's Qt can refuse what
    // the PC's Qt accepts (a property named "long" did): this tells at once.
    // tools/uicheck.py fails if this list and the .qml files differ.
    readonly property var components: [
        "Btn.qml", "ClipEntry.qml", "ClipboardPage.qml", "CloseSheet.qml", "CmdRow.qml",
        "ConvRow.qml", "ConversationsSheet.qml", "CopyView.qml", "Field.qml", "FastInk.qml", "KeyPad.qml", "FilesPage.qml",
        "FolderPicker.qml", "GitPage.qml", "GitSheet.qml", "InboxPage.qml", "LinkBar.qml", "Loading.qml", "NewTerminalSheet.qml", "PageHeader.qml",
        "Pager.qml", "PasteSheet.qml", "PcPage.qml", "Pill.qml", "PlaceRow.qml", "Progress.qml",
        "ProjectsPage.qml", "SendToTerminalSheet.qml", "SessionCard.qml", "SessionsPage.qml", "Sheet.qml",
        "TermRow.qml", "TerminalView.qml", "Viewer.qml"
    ]
    Timer {
        interval: 4000; running: true
        onTriggered: {
            var bad = [], left = app.components.length
            app.components.forEach(function (f) {
                var c = Qt.createComponent(Qt.resolvedUrl(f), Component.Asynchronous)
                var done = function () {
                    if (c.status === Component.Loading) return
                    if (c.status === Component.Error) {
                        bad.push(f)
                        send("client.log", { level: "error", text: "selfcheck " + f + ": " + c.errorString() })
                    }
                    if (--left === 0) {
                        if (bad.length) toast("Erreur d'interface : " + bad.join(", "), "")
                        else send("client.log", { level: "info", text: "selfcheck ok " + app.components.length + " composants" })
                    }
                }
                if (c.status === Component.Loading) c.statusChanged.connect(done); else done()
            })
        }
    }
    FontLoader { id: monoFont; source: "fonts/DejaVuSansMono.ttf" }
    FontLoader { source: "fonts/DejaVuSansMono-Bold.ttf" }

    function unloading() {
        closing = true
        ws.active = false
    }
    property bool closing: false

    // ----------------------------------------------------------- backend (local) http
    function http(method, path, body, cb) {
        var x = new XMLHttpRequest()
        x.onreadystatechange = function () {
            if (x.readyState !== XMLHttpRequest.DONE) return
            var data = null
            try { data = JSON.parse(x.responseText) } catch (e) { data = x.responseText }
            if (cb) cb(x.status === 200 ? null : (x.responseText || "erreur " + x.status), data)
        }
        x.open(method, backend + path)
        if (body !== undefined && body !== null) {
            x.setRequestHeader("Content-Type", "application/json")
            x.send(typeof body === "string" ? body : JSON.stringify(body))
        } else x.send()
    }
    function kvGet(key, cb) { http("GET", "/kv/" + key, null, function (e, d) { cb(e ? null : d) }) }
    function kvSet(key, value) { http("POST", "/kv/" + key, value, null) }
    function blob(path) { return backend + "/blob" + path }

    function saveSettings() { kvSet("settings", settings); settingsChanged() }
    function setSetting(k, v) { var s = Object.assign({}, settings); s[k] = v; settings = s; saveSettings() }

    // ----------------------------------------------------------- requests
    // Requests that only read can wait for the link, and are asked again when
    // it was lost before the answer. The others fail at once: sending a
    // command twice, or minutes later, would be worse than an error.
    readonly property var readOnly: /^(fs\.(list|places|explorer|read|info|search)|projects\.list|launchers|conversations|git\.(status|file|history|commit|branches|info|diff)|inbox\.(list|read)|clip\.get|sys\.info|update\.check|sessions\.(list|closed)|session\.(text|scrollback)|windows\.list|foreign\.(list|read))$/
    property int rid: 0
    property var pending: ({})         // rid -> { t, msg, key, cbs, at }
    property var waiting: []           // same, not sent yet
    property bool busy: false          // an answer has been awaited for more than half a second

    function request(t, params, cb) {
        var m = Object.assign({}, params || {}), ro = !!cb && readOnly.test(t)
        m.t = t
        if (ro) {   // the same question twice: one request, both get the answer
            var key = JSON.stringify(m)
            for (var i = 0; i < waiting.length; i++) if (waiting[i].key === key) { waiting[i].cbs.push(cb); return }
            for (var k in pending) if (pending[k].key === key) { pending[k].cbs.push(cb); return }
        }
        if (!linkUp || (!helloDone && t !== "hello")) {
            if (ro) { waiting.push({ t: t, msg: m, key: key, cbs: [cb], at: Date.now() }); busyTimer.start() }
            else if (cb) cb("hors ligne", null)
            return
        }
        if (cb) post({ t: t, msg: m, key: ro ? key : "", cbs: [cb], at: Date.now() })
        else ws.sendTextMessage(JSON.stringify(m))
    }
    function post(q) {
        var id = "t" + (++rid)
        q.msg.rid = id
        q.sent = Date.now()
        pending[id] = q
        busyTimer.start()
        ws.sendTextMessage(JSON.stringify(q.msg))
    }
    function answer(q, err, data) { q.cbs.forEach(function (cb) { cb(err, data) }) }
    function send(t, params) { request(t, params, null) }

    // Shortcut: run a request and show its error in a toast.
    function act(t, params, done) {
        request(t, params, function (err, data) {
            if (err) toast("Erreur : " + err, "")
            else if (done) done(data)
        })
    }
    Timer {
        id: busyTimer
        interval: 500; repeat: true
        onTriggered: {
            var now = Date.now(), any = waiting.length > 0, k, q
            for (k in pending) {
                q = pending[k]
                if (now - q.sent > 90000) { delete pending[k]; answer(q, "délai dépassé", null) } else any = true
            }
            var old = waiting.filter(function (x) { return now - x.at > 180000 })
            if (old.length) {
                waiting = waiting.filter(function (x) { return now - x.at <= 180000 })
                old.forEach(function (x) { answer(x, "hors ligne", null) })
            }
            app.busy = any
            if (!any) stop()
        }
    }

    // ----------------------------------------------------------- link
    // This socket goes to the relay on the tablet and stays open. The relay
    // connects to the PC, and says how it goes with "link" messages.
    WebSocket {
        id: ws
        active: false
        url: "ws://127.0.0.1:7780/ws?token=" + app.token
        onStatusChanged: {
            if (ws.status === WebSocket.Open) oldRelay.restart()
            else if (ws.status === WebSocket.Error || ws.status === WebSocket.Closed) { oldRelay.stop(); app.linkLost(); reopen.start() }
        }
        onTextMessageReceived: (msg) => app.onMessage(msg)
    }
    Timer {
        id: reopen
        interval: 1500
        onTriggered: {
            if (app.closing || ws.status === WebSocket.Open || ws.status === WebSocket.Connecting) return
            if (!app.token) { app.loadToken(); return }
            ws.active = false
            ws.active = true
            reopen.stop()   // closing the old socket has just started this timer again
        }
    }
    // Just after an update, the relay of the previous version may still run:
    // it says nothing about the link, and only opens when the PC has answered.
    Timer { id: oldRelay; interval: 2500; onTriggered: { app.toast("Mise à jour : quittez puis rouvrez Paper Desk pour la terminer.", ""); app.onLink({ state: "up", fresh: true }) } }

    signal connectedChanged
    signal screenMessage(var m)
    signal sessionsUpdated
    signal jobUpdated(var job)
    signal clipsUpdated()
    signal gitProgress(var p)

    function onLink(m) {
        oldRelay.stop()
        if (m.state === "up") {
            if (m.route) route = m.route
            if (m.ms !== undefined) latency = m.ms
            linkSlow = false
            if (m.fresh) { linkLost(); linkUp = true; hello() }
        } else if (m.state === "slow") {
            silent = m.silent
            linkSlow = true
        } else {
            linkLost()
            attempt = m.attempt
            downSince = m.since
            if (m.error || m.attempt < 2) linkError = m.error
        }
    }
    function hello() {
        request("hello", { client: "tablet", ver: version }, function (err, d) {
            if (err) return
            features = d.features || []
            host = d.host
            sessions = d.sessions
            unread = d.inboxUnread
            linkError = ""
            helloDone = true
            updateAfterHello(d)
            var w = waiting
            waiting = []
            w.forEach(post)
            connectedChanged()
            refreshInbox()
            kvSet("sessions", d.sessions)
        })
    }
    function linkLost() {
        if (linkUp) downSince = Date.now()
        linkUp = false
        helloDone = false
        linkSlow = false
        latency = -1
        var p = pending
        pending = {}
        for (var k in p) {
            if (p[k].key) { p[k].at = Date.now(); waiting.push(p[k]) }
            else answer(p[k], "connexion perdue", null)
        }
    }
    function reconnectNow() {
        if (ws.status === WebSocket.Open) ws.sendTextMessage('{"t":"link.retry"}')
        else if (!reopen.running) reopen.start()
    }
    Timer { interval: 1000; repeat: true; running: !app.online; triggeredOnStart: true; onTriggered: app.downFor = Math.max(0, Math.round((Date.now() - app.downSince) / 1000)) }
    function linkText() {
        if (token === "") return "Démarrage…"
        if (linkUp) return "PC joint, ouverture de la session…"
        return "Connexion au PC…" + (downFor >= 2 ? "  " + downFor + " s" : "") + (attempt > 1 ? "  · essai " + attempt : "")
    }

    // ----------------------------------------------------------- update of the PC, then of the tablet
    property var upd: ({ state: "", text: "" })     // state: "", run, restart, tablet, done, error
    property string pcRev: ""
    readonly property bool updating: upd.state === "run" || upd.state === "restart" || upd.state === "tablet"
    function updateAll() {
        upd = { state: "run", text: "Demande envoyée au PC…" }
        request("update.start", {}, function (e) { if (e && e !== "connexion perdue") upd = { state: "error", text: e } })
    }
    function onUpdate(m) {
        if (m.state === "done") updateTablet(m.text)
        else upd = { state: m.state, text: m.text }
    }
    // The link falls when the service restarts, or by itself: the PC says where it is.
    function updateAfterHello(d) {
        var old = pcRev
        pcRev = d.rev || ""
        if (upd.state === "restart" || (upd.state === "run" && old !== pcRev)) updateTablet("")
        else if (upd.state === "run") {
            if (d.update) onUpdate(d.update)
            else upd = { state: "error", text: "le service a redémarré sans finir la mise à jour" }
        }
    }
    function updateTablet(note) {
        upd = { state: "tablet", text: "Mise à jour de la tablette…" }
        http("POST", "/update", {}, function (e, d) {
            if (e) { upd = { state: "error", text: "tablette : " + e }; return }
            var n = d.changed.length
            upd = { state: "done", text: "PC et tablette à jour (version " + pcRev + ")." + (note ? " " + note + "." : "") }
            if (d.changed.indexOf("backend/entry") >= 0) toast("Mise à jour finie. Quittez puis rouvrez Paper Desk.", "")
            else if (n) { toast("Mise à jour finie : l'interface se recharge.", ""); reloadTimer.start() }
            else toast("PC et tablette à jour", "")
        })
    }

    function probe() {
        http("GET", "/status", null, function (e, d) { if (!e && d) app.tabletStatus = d })
    }

    function loadToken() {
        http("GET", "/status", null, function (e, d) {
            if (e || !d || !d.token) { app.linkError = "service de la tablette indisponible"; reopen.start(); return }
            app.token = d.token
            app.tabletStatus = d
            ws.active = true
        })
    }

    // File downloads in progress: PC path -> { got, total }
    property var downloads: ({})
    function onDownload(m) {
        var d = Object.assign({}, downloads)
        if (m.state) delete d[m.path]; else d[m.path] = { got: m.got, total: m.total }
        downloads = d
    }
    function downloadText() {
        var k = Object.keys(downloads)
        if (!k.length) return ""
        var d = downloads[k[0]]
        return U.size(d.got) + (d.total > 0 ? " / " + U.size(d.total) : "") + (k.length > 1 ? "  (+" + (k.length - 1) + ")" : "")
    }
    function downloadValue() {
        var k = Object.keys(downloads)
        return k.length && downloads[k[0]].total > 0 ? downloads[k[0]].got / downloads[k[0]].total : -1
    }

    function onMessage(msg) {
        var m
        try { m = JSON.parse(msg) } catch (e) { return }
        switch (m.t) {
        case "res":
            var p = pending[m.rid]
            if (!p) break
            delete pending[m.rid]
            if (m.offline && p.key) { p.at = Date.now(); waiting.push(p) }   // the link fell just before
            else answer(p, m.error || null, m.data)
            break
        case "link": onLink(m); break
        case "download": onDownload(m); break
        case "git": gitProgress(m); break
        case "update": onUpdate(m); break
        case "screen":
            screenMessage(m)
            // Tell the PC once this screen is dealt with: it then sends the
            // newest state, never a backlog.
            if (m.n) Qt.callLater(function () { send("session.ack", { id: m.id, n: m.n }) })
            break
        case "clip": clipsUpdated(); break
        case "sessions":
            sessions = m.list
            sessionsUpdated()
            kvSet("sessions", m.list)
            break
        case "inbox":
            unread = m.unread
            refreshInbox()
            if (m.item && !m.item.read) toast("Reçu : " + m.item.title, "inbox:" + m.item.id)
            break
        case "notify":
            var label = m.kind === "waiting" ? " attend ta réponse" : (m.kind === "done" ? " a terminé" : "")
            toast(m.name + label + (m.message && m.kind === "info" ? " : " + m.message : ""), m.session ? "session:" + m.session : "")
            break
        case "job":
            var j = Object.assign({}, jobs); j[m.job.id] = m.job; jobs = j
            jobUpdated(m.job)
            if (m.job.state === "done") toast((m.job.op === "move" ? "Déplacé : " : "Copié : ") + m.job.done + " élément(s)", "")
            if (m.job.state === "error") toast("Erreur : " + m.job.error, "")
            break
        case "tablet.exec":
            http("POST", "/exec", { cmd: m.cmd, timeout: m.timeout || 60 }, function (e, d) {
                send("res", { rid: m.rid, data: d, error: e || undefined })
            })
            break
        case "tablet.update":
            http("POST", "/update", {}, function (e, d) {
                send("res", { rid: m.rid, data: d, error: e || undefined })
                if (!e && d && d.changed && d.changed.length) toast("Mise à jour reçue (" + d.changed.length + " fichiers). Touchez ici pour recharger.", "reload")
            })
            break
        case "tablet.reload":
            send("res", { rid: m.rid, data: { ok: true } })
            reloadTimer.start()
            break
        }
    }
    Timer { id: reloadTimer; interval: 500; onTriggered: app.requestReload() }

    function refreshInbox() {
        request("inbox.list", {}, function (err, list) {
            if (err) return
            inbox = list
            var n = 0
            for (var i = 0; i < list.length; i++) if (!list[i].read) n++
            unread = n
            kvSet("inbox", list)
            // keep documents readable offline: fetch the first page of each new item
            var paths = []
            for (var k = 0; k < Math.min(list.length, route === "usb" ? 15 : 4); k++) {
                var it = list[k]
                if (it.kind === "pdf") paths.push("/inbox/" + it.id + "/page/0?w=1620")
                else if (it.kind === "image") paths.push("/inbox/" + it.id + "/image?w=1620")
            }
            http("POST", "/prefetch", paths.map(function (p) { return "/blob" + p }), null)
        })
    }

    function sessionById(id) {
        for (var i = 0; i < sessions.length; i++) if (sessions[i].id === id) return sessions[i]
        return null
    }

    // ----------------------------------------------------------- navigation
    function go(p) {
        var v = Object.assign({}, visited); v[p] = true; visited = v
        openSession = ""
        gitFrom = ""
        page = p
        app.forceActiveFocus()
    }
    function openTerminal(id) {
        // The viewer sits above the terminal: close it,
        // or the terminal opens hidden behind (as "→ Terminal…" did).
        if (viewer.visible) viewer.close()
        openSession = id
    }
    // Open a new terminal: options { cwd, preset, cmd, venv, title, shell }
    function newTerminal(opts) {
        var o = opts || {}
        var g = termGeometry()
        o.cols = g.cols; o.rows = g.rows
        act("session.create", o, function (s) { openTerminal(s.id) })
    }
    function resumeConversation(agent, id, cwd, title) {
        var g = termGeometry()
        act("session.resume", { agent: agent, id: id, cwd: cwd, title: title, cols: g.cols, rows: g.rows }, function (s) { openTerminal(s.id) })
    }
    function gitRun(params) {
        var g = termGeometry()
        params.cols = g.cols; params.rows = g.rows
        act("git.run", params, function (s) { openTerminal(s.id) })
    }
    function termGeometry() {
        var cw = Math.max(6, settings.fontSize * 0.602)
        var ch = Math.ceil(settings.fontSize * 1.18)
        var w = app.width - 24, h = app.height - 112 - 96 - 12
        return { cols: Math.floor(w / cw), rows: Math.floor(h / ch) }
    }
    property string filesWanted: ""
    function openFiles(path) { filesWanted = path || ""; go("files"); filesPathRequest(path) }
    signal filesPathRequest(string path)
    // Git page for a folder. An older PC service only knows the simple sheet.
    property string gitWanted: ""
    property string gitFrom: ""        // terminal to go back to
    signal gitPathRequest(string path)
    function openGit(path) {
        if (online && features.indexOf("git") < 0) {
            if (path) gitSheet.openFor(path); else toast("Choisissez un projet : ce PC n'a pas encore la page Git (service à mettre à jour).", "")
            return
        }
        var from = openSession
        gitWanted = path || ""
        go("git")
        gitFrom = from
        gitPathRequest(gitWanted)
    }
    function openViewer(spec) { viewer.show(spec) }

    // ----------------------------------------------------------- toasts
    property var toastQueue: []
    function toast(text, action) {
        toastBox.text = text
        toastBox.action = action || ""
        toastBox.visible = true
        toastTimer.restart()
    }
    Timer { id: toastTimer; interval: 7000; onTriggered: toastBox.visible = false }

    // ----------------------------------------------------------- layout
    Rectangle {
        id: rail
        visible: app.openSession === ""
        width: app.landscape ? 190 : 150
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        color: "white"
        Rectangle { anchors.right: parent.right; width: 3; height: parent.height; color: "black" }
        Column {
            width: parent.width - 3
            anchors.top: parent.top
            anchors.topMargin: 24
            spacing: 6
            Repeater {
                model: [
                    { id: "sessions", label: "Terminaux", icon: ">_" },
                    { id: "projects", label: "Projets", icon: "◫" },
                    { id: "files", label: "Fichiers", icon: "▤" },
                    { id: "git", label: "Git", icon: "±" },
                    { id: "inbox", label: "Reçus", icon: "✉" },
                    { id: "clip", label: "Presse-\npapiers", icon: "❐" },
                    { id: "pc", label: "PC", icon: "▣" }
                ]
                delegate: Rectangle {
                    width: parent.width
                    height: app.landscape ? 138 : 130
                    color: app.page === modelData.id ? "black" : "white"
                    Column {
                        anchors.centerIn: parent
                        spacing: 4
                        Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.icon; font.pixelSize: 44; font.bold: true; font.family: app.mono; color: app.page === modelData.id ? "white" : "black" }
                        Text { anchors.horizontalCenter: parent.horizontalCenter; horizontalAlignment: Text.AlignHCenter; text: modelData.label; font.pixelSize: 24; font.bold: true; color: app.page === modelData.id ? "white" : "black" }
                    }
                    Rectangle {
                        visible: modelData.id === "inbox" && app.unread > 0
                        anchors.right: parent.right; anchors.rightMargin: 22; anchors.top: parent.top; anchors.topMargin: 14
                        width: 46; height: 46; radius: 23; color: app.page === "inbox" ? "white" : "black"
                        Text { anchors.centerIn: parent; text: app.unread; color: app.page === "inbox" ? "black" : "white"; font.pixelSize: 24; font.bold: true }
                    }
                    Rectangle {
                        visible: modelData.id === "sessions" && waitingCount > 0
                        property int waitingCount: {
                            var n = 0
                            for (var i = 0; i < app.sessions.length; i++) if (app.sessions[i].status === "waiting" || app.sessions[i].status === "done") n++
                            return n
                        }
                        anchors.right: parent.right; anchors.rightMargin: 22; anchors.top: parent.top; anchors.topMargin: 14
                        width: 46; height: 46; radius: 23; color: app.page === "sessions" ? "white" : "black"
                        Text { anchors.centerIn: parent; text: parent.waitingCount; color: app.page === "sessions" ? "black" : "white"; font.pixelSize: 24; font.bold: true }
                    }
                    MouseArea { anchors.fill: parent; onClicked: modelData.id === "git" ? app.openGit("") : app.go(modelData.id) }
                }
            }
        }
        // connection state at the bottom of the rail
        Column {
            anchors.bottom: closeApp.top
            anchors.bottomMargin: 20
            width: parent.width - 3
            spacing: 4
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                width: 30; height: 30; radius: 15
                color: app.online ? "black" : "white"
                border.width: 3; border.color: "black"
            }
            Text {
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                text: app.online ? (app.linkSlow ? "lent…" : app.latency >= 0 ? app.latency + " ms" : "en ligne") : "connexion…"
                font.pixelSize: 22; font.bold: true
            }
            Text {
                width: parent.width; horizontalAlignment: Text.AlignHCenter
                visible: app.online && app.route !== ""
                text: app.route
                font.pixelSize: 18; color: "#555555"
            }
        }
        MouseArea { anchors.bottom: closeApp.top; width: parent.width; height: 150; onClicked: app.go("pc") }
        Btn {
            id: closeApp
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 20
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.horizontalCenterOffset: -2
            width: parent.width - 40
            small: true
            text: "Quitter"
            onClicked: app.requestClose()
        }
    }

    Item {
        id: pages
        visible: app.openSession === ""
        anchors.left: rail.right
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.leftMargin: 34
        anchors.rightMargin: 34

        LinkBar {
            id: offlineBar
            width: parent.width
            anchors.top: parent.top
            anchors.topMargin: visible ? 16 : 0
        }

        Item {
            anchors.top: offlineBar.bottom
            anchors.bottom: parent.bottom
            width: parent.width
            Loader { anchors.fill: parent; active: !!app.visited.sessions; visible: app.page === "sessions"; source: "SessionsPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.projects; visible: app.page === "projects"; source: "ProjectsPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.files; visible: app.page === "files"; source: "FilesPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.git; visible: app.page === "git"; source: "GitPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.inbox; visible: app.page === "inbox"; source: "InboxPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.clip; visible: app.page === "clip"; source: "ClipboardPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.pc; visible: app.page === "pc"; source: "PcPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
        }
    }

    TerminalView {
        id: termView
        anchors.fill: parent
        visible: app.openSession !== ""
        sessionId: app.openSession
    }

    Viewer { id: viewer; anchors.fill: parent }
    GitSheet { id: gitSheet }

    // Something is being awaited, wherever we are: a thin bar at the very top.
    Progress { visible: app.busy && app.online; z: 150; width: parent.width; height: 10; radius: 0; border.width: 0 }

    // One folder picker for the whole app: app.pickFolder(start, label, callback)
    FolderPicker { id: folderPicker; property var cb: null; onPicked: (p) => { if (cb) cb(p) } }
    function pickFolder(start, label, cb) { folderPicker.action = label || "Choisir ce dossier"; folderPicker.cb = cb; folderPicker.openAt(start || "") }

    // ----------------------------------------------------------- toast
    Rectangle {
        id: toastBox
        property string text: ""
        property string action: ""
        visible: false
        z: 200
        width: Math.min(parent.width - 120, toastText.implicitWidth + 80)
        height: toastText.height + 44
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: app.openSession !== "" ? 130 : 40
        radius: 14
        color: "black"
        Text {
            id: toastText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, app.width - 200)
            wrapMode: Text.Wrap
            text: toastBox.text + (toastBox.action ? "  ›" : "")
            color: "white"
            font.pixelSize: 30
            font.bold: true
        }
        MouseArea {
            anchors.fill: parent
            onClicked: {
                toastBox.visible = false
                var a = toastBox.action
                if (a.indexOf("session:") === 0) app.openTerminal(a.substr(8))
                else if (a.indexOf("inbox:") === 0) { app.go("inbox"); app.inboxOpenRequest(a.substr(6)) }
                else if (a === "reload") app.requestReload()
            }
        }
    }
    signal inboxOpenRequest(string id)

    Component.onCompleted: {
        kvGet("settings", function (s) {
            if (s && typeof s === "object") {
                var cur = settings
                for (var k in s) cur[k] = s[k]
                settings = Object.assign({}, cur)   // a new object: otherwise nothing sees the change
            }
        })
        kvGet("sessions", function (s) { if (s && !app.online) app.sessions = s })
        kvGet("inbox", function (s) { if (s && !app.online) { app.inbox = s } })
        loadToken()
    }
}
