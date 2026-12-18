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

    readonly property string version: "1.0"
    readonly property string backend: "http://127.0.0.1:7781"
    readonly property bool landscape: width > height
    readonly property string mono: monoFont.name || "DejaVu Sans Mono"

    // ----------------------------------------------------------- state
    property string token: ""
    property bool online: ws.status === WebSocket.Open && helloDone
    property bool helloDone: false
    property string host: ""
    property int latency: -1
    property string route: ""
    property string lastError: ""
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
        "ConvRow.qml", "ConversationsSheet.qml", "CopyView.qml", "Field.qml", "FilesPage.qml",
        "FolderPicker.qml", "GitSheet.qml", "InboxPage.qml", "NewTerminalSheet.qml", "PageHeader.qml",
        "Pager.qml", "PasteSheet.qml", "PcPage.qml", "Pill.qml", "PlaceRow.qml",
        "ProjectsPage.qml", "SendToTerminalSheet.qml", "SessionCard.qml", "SessionsPage.qml", "Sheet.qml",
        "TerminalView.qml", "Viewer.qml"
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
        ws.active = false
    }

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

    // ----------------------------------------------------------- daemon websocket
    property int rid: 0
    property var pending: ({})
    function request(t, params, cb) {
        if (ws.status !== WebSocket.Open) { if (cb) cb("hors ligne", null); return }
        var m = params || {}
        m.t = t
        if (cb) {
            rid++
            m.rid = "t" + rid
            pending[m.rid] = { cb: cb, at: Date.now() }
        }
        ws.sendTextMessage(JSON.stringify(m))
    }
    function send(t, params) { request(t, params, null) }

    // Shortcut: run a request and show its error in a toast.
    function act(t, params, done) {
        request(t, params, function (err, data) {
            if (err) toast("Erreur : " + err, "")
            else if (done) done(data)
        })
    }

    WebSocket {
        id: ws
        active: false
        url: "ws://127.0.0.1:7780/ws?token=" + app.token
        onStatusChanged: {
            if (ws.status === WebSocket.Open) {
                reconnect.delay = 1000
                app.lastPong = Date.now()
                request("hello", { client: "tablet", ver: app.version }, function (err, d) {
                    if (err) return
                    app.helloDone = true
                    app.host = d.host
                    app.sessions = d.sessions
                    app.unread = d.inboxUnread
                    app.connectedChanged()
                    refreshInbox()
                    kvSet("sessions", d.sessions)
                })
                ping()
            } else if (ws.status === WebSocket.Error || ws.status === WebSocket.Closed) {
                app.helloDone = false
                app.lastError = ws.errorString
                failPending()
                reconnect.restart()
                probe()
            }
        }
        onTextMessageReceived: (msg) => app.onMessage(msg)
    }
    signal connectedChanged
    signal screenMessage(var m)
    signal sessionsUpdated
    signal jobUpdated(var job)
    signal clipsUpdated()

    function failPending() {
        var p = pending
        pending = {}
        for (var k in p) p[k].cb("connexion perdue", null)
    }

    Timer {
        id: reconnect
        property int delay: 2000
        interval: delay
        onTriggered: {
            if (ws.status === WebSocket.Open) return
            delay = Math.min(delay * 1.6, 4000)
            if (!app.token) { loadToken(); return }
            ws.active = false
            ws.active = true
        }
    }

    // After the tablet sleeps, timers were frozen and the link is most likely
    // dead (Tailscale and the PC dropped it). The clock jumps forward: use
    // that to reconnect at once instead of waiting for the next retry.
    property double lastTick: Date.now()
    property bool reconnecting: false
    Timer {
        interval: 2000; repeat: true; running: true
        onTriggered: {
            var now = Date.now(), gap = now - app.lastTick
            app.lastTick = now
            if (gap > 10000) app.wokeUp(gap)
        }
    }
    function wokeUp(gap) {
        console.log("paperdesk: woke up after", Math.round(gap / 1000), "s, reconnecting")
        reconnectNow()
    }
    function reconnectNow() {
        reconnect.delay = 300
        app.helloDone = false
        ws.active = false          // drop a socket that may look open but is dead
        reconnect.restart()
    }

    Timer {
        // keepalive + latency + stale requests
        interval: 10000; repeat: true; running: true
        onTriggered: {
            if (ws.status === WebSocket.Open) ping()
            var now = Date.now()
            for (var k in app.pending) if (now - app.pending[k].at > 90000) { var p = app.pending[k]; delete app.pending[k]; p.cb("délai dépassé", null) }
            if (now - app.lastPong > 25000 && ws.status === WebSocket.Open) app.reconnectNow()
        }
    }
    property double lastPong: Date.now()
    function ping() { send("ping", { ts: Date.now() }) }

    function probe() {
        http("GET", "/status?probe=1", null, function (e, d) {
            if (!e && d) { app.tabletStatus = d; app.route = d.route || ""; if (d.error) app.lastError = d.error }
        })
    }

    function loadToken() {
        http("GET", "/status", null, function (e, d) {
            if (e || !d || !d.token) { app.lastError = "service tablette indisponible"; reconnect.restart(); return }
            app.token = d.token
            app.tabletStatus = d
            ws.active = true
        })
    }

    function onMessage(msg) {
        var m
        try { m = JSON.parse(msg) } catch (e) { return }
        switch (m.t) {
        case "res":
            var p = pending[m.rid]
            if (p) { delete pending[m.rid]; p.cb(m.error || null, m.data) }
            break
        case "screen": screenMessage(m); break
        case "clip": clipsUpdated(); break
        case "pong": lastPong = Date.now(); latency = Date.now() - m.ts; break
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
            for (var k = 0; k < Math.min(list.length, 15); k++) {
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
                    { id: "inbox", label: "Reçus", icon: "✉" },
                    { id: "clip", label: "Presse-\npapiers", icon: "❐" },
                    { id: "pc", label: "PC", icon: "▣" }
                ]
                delegate: Rectangle {
                    width: parent.width
                    height: app.landscape ? 150 : 130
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
                    MouseArea { anchors.fill: parent; onClicked: app.go(modelData.id) }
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
                text: app.online ? (app.latency >= 0 ? app.latency + " ms" : "en ligne") : (ws.status === WebSocket.Connecting || reconnect.running ? "reconnexion…" : "hors ligne")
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

        Rectangle {
            id: offlineBar
            visible: !app.online
            width: parent.width
            height: visible ? 76 : 0
            anchors.top: parent.top
            anchors.topMargin: visible ? 16 : 0
            radius: 10
            color: "black"
            Text {
                anchors.fill: parent; anchors.leftMargin: 24; anchors.rightMargin: 24
                verticalAlignment: Text.AlignVCenter
                color: "white"; font.pixelSize: 26; font.bold: true; elide: Text.ElideRight
                text: app.token === "" ? "Démarrage…" : "Reconnexion au PC… touchez pour réessayer" + (app.lastError ? "  (" + app.lastError + ")" : "")
            }
            MouseArea { anchors.fill: parent; onClicked: { app.reconnectNow(); app.probe() } }
        }

        Item {
            anchors.top: offlineBar.bottom
            anchors.bottom: parent.bottom
            width: parent.width
            Loader { anchors.fill: parent; active: !!app.visited.sessions; visible: app.page === "sessions"; source: "SessionsPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.projects; visible: app.page === "projects"; source: "ProjectsPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
            Loader { anchors.fill: parent; active: !!app.visited.files; visible: app.page === "files"; source: "FilesPage.qml"; onStatusChanged: if (status === Loader.Error) app.reportError(source) }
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
                settings = cur
            }
        })
        kvGet("sessions", function (s) { if (s && !app.online) app.sessions = s })
        kvGet("inbox", function (s) { if (s && !app.online) { app.inbox = s } })
        loadToken()
    }
}
