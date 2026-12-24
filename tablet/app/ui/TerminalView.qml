import QtQuick 2.15
import "util.js" as U

// Full-screen terminal: a grid of rows received from the PC, the Type Folio
// keyboard, a key bar for the keys a tablet lacks, and tools around it.
Rectangle {
    id: tv
    color: "white"
    property string sessionId: ""
    property string attachedId: ""
    property var info: app.sessionById(sessionId) || ({})
    property int cols: 80
    property int rows: 24
    property var cursor: [0, 0, 1]
    property bool exited: false
    property bool composeMode: false

    readonly property bool isPc: info.kind === "pc"
    // PC consoles send real colours already adapted: never invert them
    readonly property string colorMode: isPc && app.settings.colorMode === "paper" ? "raw" : app.settings.colorMode

    // ------------------------------------------------------------ size
    // Terminals opened from the tablet take the size of the screen. Those
    // opened on the PC keep their own width: the text shrinks a little to fit
    // it, but never below what can be read. Past that, long lines are folded.
    readonly property int readable: 20
    readonly property int fitPx: Math.floor(grid.width / Math.max(20, cols) / 0.602)
    readonly property bool folded: isPc && fitPx < Math.min(readable, app.settings.fontSize)
    readonly property int fontPx: isPc && !folded ? Math.min(app.settings.fontSize, fitPx) : app.settings.fontSize
    FontMetrics { id: fm; font.family: app.mono; font.pixelSize: tv.fontPx }
    readonly property real cw: fm.font.pixelSize > 0 ? fm.advanceWidth("M") : 1   // reading fm.font makes it follow size changes
    readonly property real ch: Math.ceil(fm.height * 1.06)
    readonly property int viewCols: Math.max(20, Math.floor(grid.width / cw))
    readonly property int viewRows: Math.max(5, Math.floor(grid.height / ch))
    // False while the page is being laid out or the font loaded: a terminal
    // resized with those numbers would come out far too big or too small.
    function sizeKnown() { return grid.width > 300 && grid.height > 200 && cw > fontPx * 0.5 && cw < fontPx * 0.7 }

    property bool adapting: false      // new size asked, not seen yet
    property int fitTries: 0
    function geometryMoved() { fitTries = 0; resizeTimer.restart() }
    onViewColsChanged: geometryMoved()
    onViewRowsChanged: geometryMoved()
    onFoldedChanged: rebuild()
    onFoldColsChanged: if (isPc) geometryMoved()
    onColorModeChanged: rebuild()
    Timer {
        id: resizeTimer
        interval: 250      // several presses on A+ make one resize
        onTriggered: tv.fit()
    }
    Timer { id: fitCheck; interval: 3000; onTriggered: tv.fit() }
    function fit() {
        if (isPc && attachedId && foldCols !== sentFold && app.features.indexOf("pchistory") >= 0) { attach(); return }   // the PC folds the history the same way
        if (!visible || !attachedId || isPc || !sizeKnown()) { adapting = false; if (visible && isPc && folded) rebuild(); return }
        if (cols === viewCols && rows === viewRows) { adapting = false; return }
        if (++fitTries > 4) { adapting = false; return }    // another device imposes its size
        adapting = true
        app.send("session.resize", { id: sessionId, cols: viewCols, rows: viewRows })
        fitCheck.restart()
    }

    // ------------------------------------------------------------ attach
    property bool opened: false        // a first screen has been received
    onVisibleChanged: if (visible) { attach(); forceActiveFocus() } else detach()
    onSessionIdChanged: { forget(); if (visible) attach() }

    Connections {
        target: app
        function onConnectedChanged() { if (tv.visible && tv.sessionId) { tv.attachedId = ""; tv.attach() } }
        function onScreenMessage(m) { if (m.id === tv.sessionId) tv.applyScreen(m) }
    }
    Timer { id: attachLater; interval: 60; onTriggered: tv.attach() }

    function attach() {
        if (!sessionId || !app.online || !visible) return
        if (!sizeKnown()) { attachLater.restart(); return }
        if (attachedId && attachedId !== sessionId) app.send("session.detach", { id: attachedId })
        attachedId = sessionId
        fitTries = 0
        if (sentFold !== foldCols) { sentFold = foldCols; if (isPc && sb >= 0) { var f = follow; dropHistory(); follow = f } }   // folded otherwise: other numbers
        app.request("session.attach", { id: sessionId, cols: viewCols, rows: viewRows, interval: app.settings.interval, ack: true, fold: sentFold }, function (err) {
            if (!err || !app.online) return    // a lost link attaches again by itself
            app.toast("Terminal indisponible : " + err, ""); app.openSession = ""
        })
    }
    function detach() {
        if (attachedId && app.online) app.send("session.detach", { id: attachedId })
        attachedId = ""
    }
    function forget() {
        opened = false; exited = false; follow = true; adapting = false
        screen = []; live = []; dropHistory(); base = 0; liveAt = 0; sb = -1; altScreen = false
        rebuild()
    }

    // ------------------------------------------------------------ content
    // The list shows every row of the history, then the live screen. History
    // rows have a number that never changes. All have their place from the
    // start and are filled in when received: nothing is ever inserted above
    // what is being read, so the view cannot jump.
    property var screen: []            // rows of the live screen
    property var hist: ({})            // number -> entry
    property int histCount: 0          // entries in hist
    property double base: 0            // number of the first row of the list
    property double sb: -1             // number of the first live row; -1: not known (terminals of the PC)
    property bool altScreen: false     // a full-screen program scrolls by itself
    property bool histAsked: false
    property bool histLoading: false
    property bool follow: true         // stay on the newest rows
    // Terminals of the PC: recent services number their history too.
    readonly property bool numbered: !isPc || sb >= 0
    readonly property int foldCols: folded ? viewCols : 0
    property int sentFold: 0
    property int gen: 0                // changes when the history of a PC terminal is another one
    readonly property bool wheelOnly: altScreen || (isPc && (sb >= 0 ? sb <= base : histAsked && histCount === 0))
    property var live: []              // entries of the live part: { r: runs, s: styled runs (made when first drawn) }
    property int liveAt: 0             // where the live part starts in the list
    property var foldAt: []            // for each live row, its place in the live part
    ListModel { id: ticks }

    function entry(runs) { return { r: runs, s: null } }
    function entryAt(i) { return i < liveAt ? hist[base + i] : live[i - liveAt] }
    function rowTextAt(i) { var e = entryAt(i); return e ? U.rowText(e.r) : "" }
    function layLive() {
        var out = [], at = [], last = screen.length
        if (folded) while (last > 1 && !(screen[last - 1] || []).length && last - 1 > cursor[1]) last--   // blank bottom
        for (var i = 0; i < last; i++) {
            at.push(out.length)
            var x = screen[i] || []
            if (folded) U.foldRow(x, viewCols).forEach(function (y) { out.push(entry(y)) }); else out.push(entry(x))
        }
        foldAt = at
        live = out
    }
    function resizeTicks() {
        var d = liveAt + live.length - ticks.count
        if (d > 0) { var a = []; for (var i = 0; i < d; i++) a.push({ k: 0 }); ticks.append(a) }
        else if (d < 0) ticks.remove(ticks.count + d, -d)
    }
    function dropHistory() { hist = ({}); histCount = 0; histAsked = false; pcRows = []; follow = true }
    function rebuild() {
        if (!numbered) layPc(); else for (var k in hist) hist[k].s = null
        layLive()
        resizeTicks()
        redraw()
    }
    // Only the rows near the screen exist as items: refresh those (all, or
    // just the listed ones). While the finger moves the list, live changes wait.
    property bool stale: false
    function redraw(only, now) {
        if (list.moving && !now) { stale = true; return }
        if (!list.moving) stale = false
        var kids = list.contentItem.children
        for (var i = 0; i < kids.length; i++) {
            var k = kids[i]
            if (k.isTermRow && k.at >= 0 && (!only || only[k.at])) k.refresh()
        }
        if (follow && !list.moving) toEnd()
    }
    function styled(i) {
        var e = entryAt(i)
        if (!e) return []
        if (!e.s) e.s = U.styleRow(e.r, colorMode)
        return e.s
    }
    function toEnd() {
        list.forceLayout()
        list.contentY = list.originY + Math.max(0, list.contentHeight - list.height)
    }

    function applyScreen(m) {
        var resized = m.cols !== cols || m.rows !== rows, reset = resized || !!m.alt !== altScreen
        if (reset) { cols = m.cols; rows = m.rows; altScreen = !!m.alt; dropHistory() }
        if (m.full || reset) screen = []
        exited = !!m.exited
        var changed = {}, i
        for (i = 0; i < m.lines.length; i++) { screen[m.lines[i][0]] = m.lines[i][1]; changed[m.lines[i][0]] = true }
        for (i = 0; i < rows; i++) if (!screen[i]) screen[i] = []
        screen.length = rows
        cursor = m.cur
        opened = true
        if (isPc && (m.sb >= 0) !== (sb >= 0) || (m.gen || 0) !== gen) {     // the history appears, goes away or is another one
            dropHistory(); base = 0; liveAt = 0; reset = true; gen = m.gen || 0
            if (!(m.sb >= 0)) sb = -1
        }
        if (!isPc || m.sb >= 0) {
            var nsb = altScreen || m.sb === undefined ? 0 : m.sb, nmin = altScreen ? 0 : (m.sbMin || 0)
            if (nsb < sb) { dropHistory(); reset = true }          // the program cleared the history
            if (follow && base !== nmin) {                         // the PC has forgotten the oldest rows
                base = nmin
                for (var k in hist) if (+k < nmin) { delete hist[k]; histCount-- }
                reset = true
            }
            if (sb !== nsb) reset = true
            sb = nsb
            liveAt = Math.max(0, sb - base)
        }
        if (cols === viewCols && rows === viewRows) adapting = false
        else if (!isPc && !adapting) resizeTimer.restart()

        if (reset || folded || live.length !== rows) { layLive(); resizeTicks(); redraw(); if (rowsFromEnd >= 0) { backToPlace(resized); fillView() } }
        else {
            var rowsOf = {}
            for (var c in changed) { live[c] = entry(screen[c]); rowsOf[liveAt + (+c)] = true }
            redraw(rowsOf)
        }
        if (!altScreen && numbered) histLater.restart()
    }

    // Rows just above the live screen are fetched once the output calms down,
    // so that they are already there when the finger comes.
    Timer { id: histLater; interval: 1200; onTriggered: tv.fill(tv.sb - 80, tv.sb) }
    // Rows around what is on screen.
    function fillView() {
        if (!numbered) { if (!histAsked && !histLoading) fillPc(); return }
        var top = base + Math.floor((list.contentY - list.originY) / ch)
        fill(top - 120, top + viewRows + 40)
    }
    function fill(from, to) {
        if (altScreen || histLoading || !attachedId || sb < 0) return
        from = Math.max(base, from); to = Math.min(sb, to)
        while (to > from && hist[to - 1]) to--
        while (from < to && hist[from]) from++
        if (from >= to) return
        histLoading = true
        var id = sessionId, c = cols, n = Math.min(300, to - from), q = { id: id, before: to, count: n }, g = gen, w = sentFold
        if (isPc) { q.fold = w; q.gen = g }
        app.request("session.scrollback", q, function (err, d) {
            tv.histLoading = false
            if (err || !d || id !== tv.sessionId || c !== tv.cols || tv.altScreen || g !== tv.gen || w !== tv.sentFold) return
            if (tv.isPc && d.gen !== g) return     // a new screen is on its way
            var got = {}
            for (var i = 0; i < d.lines.length; i++) {
                var at = d.start + i
                if (!tv.hist[at]) tv.histCount++
                tv.hist[at] = tv.entry(d.lines[i])
                got[at - tv.base] = true
            }
            // rows the PC no longer has: do not ask for them again
            for (var j = to - n; j < to; j++) if (!tv.hist[j]) tv.hist[j] = tv.entry([])
            tv.redraw(got, true)
            if (!tv.follow) tv.fillView()
        })
    }

    // Terminals of the PC: only classic consoles have a history, read at once.
    property var pcRows: []
    function layPc() {
        var h = {}, n = 0
        pcRows.forEach(function (x) { (folded ? U.foldRow(x, viewCols) : [x]).forEach(function (y) { h[n++] = entry(y) }) })
        hist = h; histCount = n; base = 0; liveAt = n
    }
    function fillPc() {
        var id = sessionId
        histLoading = true
        app.request("session.scrollback", { id: id, count: 400 }, function (err, d) {
            tv.histLoading = false
            if (id !== tv.sessionId) return
            tv.histAsked = true
            if (err || !d || !d.lines.length) return
            tv.pcRows = d.lines
            tv.rebuild()
        })
    }

    // Full-screen programs (Claude Code in full screen, less, vim…): the swipe
    // becomes turns of the mouse wheel, grouped to spare the link.
    property real wheelLeft: 0
    function wheelBy(px) {
        wheelLeft += px / ch / (isPc ? Math.max(3, viewRows / 4) : 3)    // on the PC, one turn is a whole page
        if (!wheelTimer.running) wheelTimer.start()
    }
    Timer {
        id: wheelTimer
        interval: 120
        onTriggered: {
            var n = wheelLeft > 0 ? Math.floor(wheelLeft) : Math.ceil(wheelLeft)
            if (!n) return
            wheelLeft -= n
            if (app.features.indexOf("scroll") >= 0) app.send("session.wheel", { id: tv.sessionId, n: n })
            else tv.sendKey(n < 0 ? "pageup" : "pagedown")
        }
    }

    // ------------------------------------------------------------ input
    function typing() { if (!follow) { follow = true; toEnd() } }
    function sendText(t) { if (t) { typing(); app.send("session.input", { id: sessionId, data: t }) } }
    function sendKey(k, mods) { typing(); app.send("session.key", { id: sessionId, key: k, mods: mods || {} }) }

    function keyName(k) {
        switch (k) {
        case Qt.Key_Up: return "up"; case Qt.Key_Down: return "down"
        case Qt.Key_Left: return "left"; case Qt.Key_Right: return "right"
        case Qt.Key_Home: return "home"; case Qt.Key_End: return "end"
        case Qt.Key_PageUp: return "pageup"; case Qt.Key_PageDown: return "pagedown"
        case Qt.Key_Delete: return "delete"; case Qt.Key_Insert: return "insert"
        case Qt.Key_Return: case Qt.Key_Enter: return "enter"
        case Qt.Key_Tab: return "tab"; case Qt.Key_Backtab: return "tab"
        case Qt.Key_Backspace: return "backspace"; case Qt.Key_Escape: return "escape"
        case Qt.Key_F1: return "f1"; case Qt.Key_F2: return "f2"; case Qt.Key_F3: return "f3"; case Qt.Key_F4: return "f4"
        case Qt.Key_F5: return "f5"; case Qt.Key_F6: return "f6"; case Qt.Key_F7: return "f7"; case Qt.Key_F8: return "f8"
        case Qt.Key_F9: return "f9"; case Qt.Key_F10: return "f10"; case Qt.Key_F11: return "f11"; case Qt.Key_F12: return "f12"
        }
        return ""
    }

    Keys.onPressed: (e) => {
        if (!sessionId) return
        var ctrl = !!(e.modifiers & Qt.ControlModifier), alt = !!(e.modifiers & Qt.AltModifier), shift = !!(e.modifiers & Qt.ShiftModifier)
        if (e.key === Qt.Key_Control || e.key === Qt.Key_Shift || e.key === Qt.Key_Alt || e.key === Qt.Key_AltGr) return
        var armed = keyPad.take()       // Ctrl, Alt, Maj tapped on the floating keys
        ctrl = ctrl || armed.ctrl; alt = alt || armed.alt; shift = shift || armed.shift
        // Ctrl+Shift shortcuts for the app itself
        if (ctrl && shift && e.key === Qt.Key_V) { pasteSheet.openIt(); e.accepted = true; return }
        if (ctrl && shift && e.key === Qt.Key_C) { copyView.openIt(); e.accepted = true; return }
        if (ctrl && (e.key === Qt.Key_Plus || e.key === Qt.Key_Equal)) { fontBigger(); e.accepted = true; return }
        if (ctrl && e.key === Qt.Key_Minus) { fontSmaller(); e.accepted = true; return }
        var n = keyName(e.key)
        if (n) {
            sendKey(n, { ctrl: ctrl, alt: alt && !ctrl, shift: shift || e.key === Qt.Key_Backtab })
            e.accepted = true
            return
        }
        // Ctrl+letter (AltGr gives Ctrl+Alt with a printable text: send the text)
        if (ctrl && !alt && e.key >= Qt.Key_A && e.key <= Qt.Key_Z) {
            sendKey(String.fromCharCode(e.key), { ctrl: true })
            e.accepted = true
            return
        }
        if (ctrl && !alt && (e.key === Qt.Key_Space || e.key === Qt.Key_BracketLeft || e.key === Qt.Key_Backslash || e.key === Qt.Key_BracketRight)) {
            var map = {}
            map[Qt.Key_Space] = "\u0000"; map[Qt.Key_BracketLeft] = "\u001b"; map[Qt.Key_Backslash] = "\u001c"; map[Qt.Key_BracketRight] = "\u001d"
            sendText(map[e.key]); e.accepted = true; return
        }
        if (e.text && e.text.length) {
            var t = e.text
            if (alt && !ctrl) t = "\u001b" + t
            sendText(t)
            e.accepted = true
        }
    }

    function fontBigger() { setFont(app.settings.fontSize + 2) }
    function fontSmaller() { setFont(app.settings.fontSize - 2) }
    function setFont(px) {
        px = Math.max(14, Math.min(48, Math.round(px)))
        if (px === app.settings.fontSize) return
        keepPlace()
        app.setSetting("fontSize", px)
        backToPlace(true)
    }
    // Reading the history while the size changes: the rows get another height,
    // and the PC lays the text out again. Stay at the same distance of the end.
    property real rowsFromEnd: -1
    function keepPlace() { if (!follow && numbered) rowsFromEnd = (list.originY + list.contentHeight - list.contentY - list.height) / ch }
    function backToPlace(wait) {
        if (rowsFromEnd < 0) return
        follow = false
        list.forceLayout()
        list.contentY = Math.max(list.originY, list.originY + list.contentHeight - list.height - rowsFromEnd * ch)
        if (wait) placeDone.restart()    // the program may redraw for a moment
    }
    Timer { id: placeDone; interval: 1000; onTriggered: { if (tv.adapting || resizeTimer.running) { restart(); return } tv.rowsFromEnd = -1; tv.fillView() } }

    // ------------------------------------------------------------ top bar
    Rectangle {
        id: topBar
        width: parent.width
        height: 112
        color: "white"
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
        Btn {
            id: backBtn
            anchors.left: parent.left; anchors.leftMargin: 18; anchors.verticalCenter: parent.verticalCenter
            text: "‹ Terminaux"
            small: true
            onClicked: app.openSession = ""
        }
        Column {
            anchors.left: backBtn.right; anchors.leftMargin: 22
            anchors.right: tools.left; anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            Row {
                spacing: 14
                width: parent.width
                TextMetrics { id: nameSize; text: tv.info.name || "Terminal"; font.pixelSize: 32; font.bold: true }
                Text { text: nameSize.text; font: nameSize.font; elide: Text.ElideRight; width: Math.min(nameSize.advanceWidth + 4, parent.width - st.width - 20) }
                Pill { id: st; text: U.statusLabel(tv.info); dark: tv.info.status === "waiting" || tv.info.status === "done"; anchors.verticalCenter: parent.verticalCenter; fontSize: 20 }
            }
            Text { width: parent.width; text: tv.isPc ? "ouvert sur le PC · " + tv.info.shell + " · " + tv.cols + "×" + tv.rows + (tv.folded ? " · lignes longues repliées" : "") : U.shortPath(tv.info.cwd || ""); font.pixelSize: 22; color: "#444444"; elide: Text.ElideMiddle }
        }
        MouseArea { anchors.left: backBtn.right; anchors.right: tools.left; height: parent.height; onClicked: renameSheet.openIt() }
        Row {
            id: tools
            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Btn { small: true; visible: !tv.isPc; text: "Lancer"; onClicked: launchSheet.openIt() }
            Btn { small: true; visible: !tv.isPc; text: "Fichiers"; onClicked: app.openFiles(tv.info.cwd) }
            Btn { small: true; text: "Git"; onClicked: app.openGit(tv.info.cwd || "") }
            Btn { small: true; text: "Copier"; onClicked: copyView.openIt() }
            Btn { small: true; text: "Coller"; onClicked: pasteSheet.openIt() }
            Btn { small: true; text: "A−"; onClicked: tv.fontSmaller() }
            Btn { small: true; text: "A+"; onClicked: tv.fontBigger() }
            Btn { small: true; text: "⋯"; onClicked: menuSheet.open() }
            Btn { small: true; text: "Fermer"; onClicked: closeSheet.openFor(tv.info) }
        }
    }

    // ------------------------------------------------------------ grid
    Item {
        id: grid
        objectName: "clipped-by-design"   // rows scroll under the edges
        anchors.top: topBar.bottom
        anchors.bottom: keyBar.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 12
        clip: true

        // Two fingers: the text grows with them, as a picture of what is there;
        // the terminal itself is laid out again once, when they leave.
        PinchArea {
            id: pinch
            anchors.fill: parent
            property bool busy: false
            property int px: tv.fontPx           // size under the fingers
            property real cx: 0
            property real cy: 0
            onPinchStarted: (p) => { list.cancelFlick(); cx = p.startCenter.x; cy = p.startCenter.y; px = tv.fontPx; busy = true }
            onPinchUpdated: (p) => px = Math.max(14, Math.min(48, Math.round(tv.fontPx * p.scale)))
            onPinchFinished: { var to = px; busy = false; tv.setFont(to) }

            ListView {
                id: list
                transform: Scale { origin.x: pinch.cx; origin.y: pinch.cy; xScale: pinch.busy ? pinch.px / tv.fontPx : 1; yScale: xScale }
                width: parent.width
                // whole rows only, so that the top one is never cut in half
                height: Math.max(0, Math.min(parent.height, tv.viewRows * tv.ch))
                model: ticks
                // What is already here always follows the finger. When the program
                // scrolls by itself, only pulling past the edge asks the PC for more.
                interactive: !tv.wheelOnly || contentHeight > height + 1
                boundsBehavior: tv.wheelOnly ? Flickable.DragOverBounds : Flickable.StopAtBounds
                property real pulled: 0
                onVerticalOvershootChanged: {
                    if (tv.wheelOnly && dragging && Math.abs(verticalOvershoot) > Math.abs(pulled)) tv.wheelBy(verticalOvershoot - pulled)
                    pulled = verticalOvershoot
                }
                cacheBuffer: Math.max(0, height)
                reuseItems: true
                // Follows the finger like a document, and stops soon after it.
                flickDeceleration: 6000
                maximumFlickVelocity: 6000
                delegate: TermRow {
                    readonly property bool isTermRow: true
                    readonly property int at: index
                    function refresh() { cells = tv.styled(index) }
                    width: list.width
                    height: tv.ch
                    cw: tv.cw
                    px: tv.fontPx
                    face: app.mono
                    Component.onCompleted: refresh()
                    onAtChanged: refresh()
                    ListView.onReused: refresh()
                }
                onMovementStarted: tv.follow = false
                onMovementEnded: {
                    tv.follow = atYEnd || contentY >= originY + contentHeight - height - tv.ch / 2
                    if (tv.stale) tv.redraw()
                    tv.fillView()
                }
                onContentYChanged: if (moving) tv.fillView()
                onHeightChanged: if (tv.follow) tv.toEnd()
                onContentHeightChanged: if (tv.follow && !moving) Qt.callLater(tv.toEnd)

                // Inside the list, so that a swipe scrolls and a tap gives the keyboard back.
                MouseArea {
                    parent: list.contentItem
                    y: list.contentY; width: list.width; height: list.height
                    property real y0: 0
                    onPressed: (m) => { y0 = m.y; if (!list.interactive) return; tv.fillView() }
                    onPositionChanged: (m) => { if (!list.interactive) { tv.wheelBy(y0 - m.y); y0 = m.y } }
                    onClicked: tv.forceActiveFocus()
                    onPressAndHold: if (!tv.wheelOnly) copyView.openIt()
                }
                Rectangle {
                    id: cursorBox
                    parent: list.contentItem
                    z: 2
                    readonly property int row: (tv.foldAt[tv.cursor[1]] || 0) + (tv.folded ? Math.floor(tv.cursor[0] / tv.viewCols) : 0)
                    visible: tv.opened && tv.cursor[2] === 1 && !tv.exited
                    x: (tv.folded ? tv.cursor[0] % tv.viewCols : tv.cursor[0]) * tv.cw - 1
                    y: list.originY + (tv.liveAt + row) * tv.ch
                    width: tv.cw + 2
                    height: tv.ch
                    color: "transparent"
                    border.width: 3
                    border.color: "black"
                }
            }
        }

        FastInk { id: ink; anchors.fill: parent; on: list.moving || pinch.busy }

        // Where we are in the history.
        Rectangle {
            visible: list.contentHeight > list.height + 4 && !tv.follow
            anchors.right: parent.right
            width: 8; radius: 4; color: "#888888"
            height: Math.max(50, list.height * list.height / Math.max(1, list.contentHeight))
            y: (list.height - height) * (list.contentY - list.originY) / Math.max(1, list.contentHeight - list.height)
        }
        Row {
            anchors.right: parent.right; anchors.rightMargin: 24
            anchors.bottom: parent.bottom; anchors.bottomMargin: 16
            spacing: 12
            Pill { visible: tv.histLoading && !tv.follow; anchors.verticalCenter: parent.verticalCenter; text: "suite de l'historique…"; fontSize: 24 }
            Btn { visible: !tv.follow; small: true; primary: true; text: "↓ Revenir au direct"; onClicked: { tv.follow = true; tv.toEnd(); tv.forceActiveFocus() } }
        }
        Pill { visible: pinch.busy; anchors.centerIn: parent; dark: true; fontSize: 40; text: "Taille " + pinch.px }
        Pill { visible: tv.adapting && !pinch.busy; anchors.right: parent.right; anchors.rightMargin: 24; y: 16; dark: true; fontSize: 26; text: "Adaptation à l'écran : " + tv.viewCols + " × " + tv.viewRows + "…" }
        LinkBar { anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right; typing: true }
        Rectangle {
            visible: !tv.opened && app.online
            anchors.centerIn: parent
            width: 820; height: openLoad.height + 70; radius: 16; border.width: 4
            Loading { id: openLoad; anchors.centerIn: parent; width: parent.width - 80; active: parent.visible; label: "Ouverture du terminal…" }
        }

        Rectangle {
            visible: tv.exited
            anchors.centerIn: parent
            width: exitedCol.width + 80; height: exitedCol.height + 60
            color: "white"; border.width: 4; radius: 16
            Column {
                id: exitedCol
                anchors.centerIn: parent
                spacing: 20
                Text { anchors.horizontalCenter: parent.horizontalCenter; text: "Ce terminal est fermé."; font.pixelSize: 34; font.bold: true }
                Row {
                    spacing: 16
                    anchors.horizontalCenter: parent.horizontalCenter
                    Btn { text: "Rouvrir ici"; onClicked: { var c = tv.info.cwd; app.send("session.kill", { id: tv.sessionId }); app.newTerminal({ cwd: c }) } }
                    Btn { text: "Retirer"; onClicked: { app.send("session.kill", { id: tv.sessionId }); app.openSession = "" } }
                }
            }
        }
    }

    // ------------------------------------------------------------ key bar
    Rectangle {
        id: keyBar
        anchors.bottom: parent.bottom
        width: parent.width
        height: composeMode ? 100 : 0
        visible: composeMode
        color: "white"
        Rectangle { width: parent.width; height: 3; color: "black" }
        Field {
            id: compose
            visible: tv.composeMode
            anchors.top: parent.top; anchors.topMargin: 10
            anchors.left: parent.left; anchors.leftMargin: 12
            anchors.right: composeSend.left; anchors.rightMargin: 10
            height: 80
            mono: true
            placeholder: "Écrire ici puis Entrée (envoi d'un bloc, pratique en mauvaise connexion)"
            onAccepted: { tv.sendText(text + "\r"); text = "" }
        }
        Btn { id: composeSend; visible: tv.composeMode; small: true; anchors.right: parent.right; anchors.rightMargin: 12; anchors.verticalCenter: compose.verticalCenter; text: "Envoyer ⏎"; onClicked: { tv.sendText(compose.text + "\r"); compose.text = "" } }
    }

    FastInk { id: padInk; anchors.fill: parent; on: keyPad.active }
    KeyPad {
        id: keyPad
        visible: tv.opened && !tv.exited
        parent: grid
        z: 5
        composing: tv.composeMode
        open: app.settings.padOpen === true
        fx: app.settings.padX === undefined ? 1 : app.settings.padX
        fy: app.settings.padY === undefined ? 0.5 : app.settings.padY
        onMoved: { app.setSetting("padOpen", open); app.setSetting("padX", fx); app.setSetting("padY", fy) }
        onKey: (k, m) => { tv.sendKey(k, m); if (!tv.composeMode) tv.forceActiveFocus() }
        onTyped: (t) => { tv.sendText(t); if (!tv.composeMode) tv.forceActiveFocus() }
        onCompose: { tv.composeMode = !tv.composeMode; if (tv.composeMode) compose.focusIt(); else tv.forceActiveFocus() }
    }

    // ------------------------------------------------------------ sheets
    Sheet {
        id: renameSheet
        title: "Renommer le terminal"
        function openIt() { renameField.text = tv.info.userTitle || tv.info.name || ""; open(); renameField.focusIt() }
        onClosed: tv.forceActiveFocus()
        Column {
            width: parent.width
            spacing: 20
            Field { id: renameField; width: parent.width; onAccepted: renameOk.clicked() }
            Row {
                spacing: 16
                Btn { id: renameOk; text: "Renommer"; primary: true; onClicked: { app.send("session.rename", { id: tv.sessionId, title: renameField.text }); renameSheet.close() } }
                Btn { text: "Nom automatique"; onClicked: { app.send("session.rename", { id: tv.sessionId, title: "" }); renameSheet.close() } }
            }
        }
    }

    Sheet {
        id: menuSheet
        title: tv.info.name || "Terminal"
        onClosed: tv.forceActiveFocus()
        Column {
            width: parent.width
            spacing: 18
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 24; color: "#444444"
                text: (tv.info.cmd ? "Lancé avec : " + tv.info.cmd + "\n" : "") + "Dossier : " + (tv.info.cwd || "") + "\nTaille : " + tv.cols + " × " + tv.rows }
            Flow {
                width: parent.width
                spacing: 14
                Btn { text: "Renommer"; onClicked: { menuSheet.close(); renameSheet.openIt() } }
                Btn { text: "Interrompre (Ctrl+C)"; onClicked: { tv.sendKey("c", { ctrl: true }); menuSheet.close() } }
                Btn { text: "Redessiner"; onClicked: { ink.fine(); padInk.fine(); tv.attachedId = ""; tv.attach(); menuSheet.close() } }
                Btn { text: "Garder le texte dans Reçus"; onClicked: { tv.keepText(); menuSheet.close() } }
                Btn { text: "Fermer le terminal"; onClicked: { app.send("session.kill", { id: tv.sessionId }); app.openSession = ""; menuSheet.close() } }
            }
            Text { text: "Couleurs"; font.pixelSize: 30; font.bold: true }
            Row {
                spacing: 14
                Btn { text: "Papier"; checked: app.settings.colorMode === "paper"; onClicked: app.setSetting("colorMode", "paper") }
                Btn { text: "Brut"; checked: app.settings.colorMode === "raw"; onClicked: app.setSetting("colorMode", "raw") }
                Btn { text: "Niveaux de gris"; checked: app.settings.colorMode === "gray"; onClicked: app.setSetting("colorMode", "gray") }
            }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 22; color: "#555555"
                text: "Papier : inverse la luminosité des couleurs pensées pour un fond noir (Claude Code, PowerShell). Brut : couleurs d'origine." }
            Text { text: "Rafraîchissement"; font.pixelSize: 30; font.bold: true }
            Row {
                spacing: 14
                Btn { text: "Vif (4/s)"; checked: app.settings.interval <= 250; onClicked: { app.setSetting("interval", 250); tv.attachedId = ""; tv.attach() } }
                Btn { text: "Normal (2/s)"; checked: app.settings.interval > 250 && app.settings.interval <= 500; onClicked: { app.setSetting("interval", 500); tv.attachedId = ""; tv.attach() } }
                Btn { text: "Économe (1/s)"; checked: app.settings.interval > 500; onClicked: { app.setSetting("interval", 1000); tv.attachedId = ""; tv.attach() } }
            }
        }
    }

    function keepText() {
        app.request("session.text", { id: tv.sessionId, scope: "last", count: 500 }, function (err, txt) {
            if (err) return app.toast("Erreur : " + err, "")
            app.act("inbox.note", { kind: "text", name: "terminal", text: txt, title: "Texte · " + (tv.info.name || "terminal"), session: tv.sessionId }, function () { app.toast("Texte gardé dans Reçus", "") })
        })
    }

    // Quick commands for the current folder.
    Sheet {
        id: launchSheet
        title: "Lancer dans " + U.base(tv.info.cwd || "")
        wide: true
        property var found: null   // not "data": every Item already has one
        property string error: ""
        function openIt() {
            found = null
            error = ""
            open()
            app.request("launchers", { cwd: tv.info.cwd }, function (err, d) { if (err) launchSheet.error = err; else launchSheet.found = d })
        }
        onClosed: tv.forceActiveFocus()
        function run(cmd) { tv.sendText(cmd + "\r"); close() }
        Column {
            width: parent.width
            spacing: 16
            Loading { width: parent.width; active: !launchSheet.found && launchSheet.error === ""; error: launchSheet.error; label: "Lecture des commandes du dossier…"; onRetry: launchSheet.openIt() }
            Text { width: parent.width; font.pixelSize: 22; color: "#555555"; wrapMode: Text.Wrap
                text: "Touchez une commande pour la taper et l'exécuter dans ce terminal. Appui long : la taper sans l'exécuter." }
            Text { visible: !!launchSheet.found; text: "Agents"; font.pixelSize: 30; font.bold: true }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: launchSheet.found ? launchSheet.found.presets.filter(function (p) { return p.cmd }) : []
                    delegate: Btn { small: true; text: modelData.label; onClicked: launchSheet.run(modelData.cmd); onHeld: { tv.sendText(modelData.cmd); launchSheet.close() } }
                }
                Btn { small: true; visible: !!(launchSheet.found && launchSheet.found.venv); text: "Activer " + (launchSheet.found ? launchSheet.found.venv : ""); onClicked: launchSheet.run(". .\\" + launchSheet.found.venv + "\\Scripts\\Activate.ps1") }
            }
            Text { visible: !!(launchSheet.found && launchSheet.found.scripts.length); text: "Scripts du projet"; font.pixelSize: 30; font.bold: true }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: launchSheet.found ? launchSheet.found.scripts : []
                    delegate: Btn { small: true; text: modelData.cmd; onClicked: launchSheet.run(modelData.cmd); onHeld: { tv.sendText(modelData.cmd); launchSheet.close() } }
                }
                Repeater {
                    model: launchSheet.found ? launchSheet.found.python : []
                    delegate: Btn { small: true; text: "python " + modelData; onClicked: { tv.sendText("python .\\" + modelData + " "); launchSheet.close() } }
                }
            }
            Text { visible: !!(launchSheet.found && launchSheet.found.recent.length); text: "Déjà tapées dans ce dossier"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: launchSheet.found ? launchSheet.found.recent : []
                delegate: CmdRow { width: parent.width; cmd: modelData.c; onRun: launchSheet.run(modelData.c); onType: { tv.sendText(modelData.c); launchSheet.close() } }
            }
            Text { visible: !!launchSheet.found; text: "Fréquentes sur ce PC"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: launchSheet.found ? launchSheet.found.frequent : []
                delegate: CmdRow { width: parent.width; cmd: modelData.c; onRun: launchSheet.run(modelData.c); onType: { tv.sendText(modelData.c); launchSheet.close() } }
            }
        }
    }

    CloseSheet { id: closeSheet; onClosed: tv.forceActiveFocus() }
    PasteSheet { id: pasteSheet; onPasteText: (t) => { app.send("session.paste", { id: tv.sessionId, text: t }); tv.forceActiveFocus() }; onClosed: tv.forceActiveFocus() }
    CopyView { id: copyView; sessionId: tv.sessionId; onClosed: tv.forceActiveFocus() }
}
