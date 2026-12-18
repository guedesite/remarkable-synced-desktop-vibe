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

    // Terminals opened on the PC keep their own width: shrink the text to fit it.
    readonly property bool isPc: info.kind === "pc"
    // PC consoles send real colours already adapted: never invert them
    readonly property string colorMode: isPc && app.settings.colorMode === "paper" ? "raw" : app.settings.colorMode
    readonly property int fontPx: isPc ? Math.max(12, Math.min(app.settings.fontSize, Math.floor(grid.width / Math.max(20, cols) / 0.602))) : app.settings.fontSize
    FontMetrics { id: fm; font.family: app.mono; font.pixelSize: tv.fontPx }
    readonly property real cw: fm.font.pixelSize > 0 ? fm.advanceWidth("M") : 1   // reading fm.font makes it follow size changes
    readonly property real ch: Math.ceil(fm.height * 1.06)
    readonly property real yShift: Math.min(0, grid.height - rows * ch)

    function geometry() {
        return { cols: Math.max(20, Math.floor((grid.width) / cw)), rows: Math.max(5, Math.floor((grid.height) / ch)) }
    }

    onVisibleChanged: if (visible) { attach(); forceActiveFocus() } else detach()
    onSessionIdChanged: if (visible) attach()
    onCwChanged: resizeTimer.restart()
    onChChanged: resizeTimer.restart()
    onWidthChanged: resizeTimer.restart()
    onHeightChanged: resizeTimer.restart()

    Connections {
        target: app
        function onConnectedChanged() { if (tv.visible && tv.sessionId) { tv.attachedId = ""; tv.attach() } }
        function onScreenMessage(m) { if (m.id === tv.sessionId) tv.applyScreen(m) }
    }

    function attach() {
        if (!sessionId || !app.online) return
        if (attachedId && attachedId !== sessionId) app.send("session.detach", { id: attachedId })
        var g = geometry()
        attachedId = sessionId
        app.request("session.attach", { id: sessionId, cols: g.cols, rows: g.rows, interval: app.settings.interval }, function (err) {
            if (err) { app.toast("Terminal indisponible : " + err, ""); app.openSession = "" }
        })
    }
    function detach() {
        if (attachedId && app.online) app.send("session.detach", { id: attachedId })
        attachedId = ""
    }

    Timer {
        id: resizeTimer
        interval: 400
        onTriggered: {
            if (!tv.visible || !tv.sessionId || tv.isPc) return
            var g = tv.geometry()
            if (g.cols !== tv.cols || g.rows !== tv.rows) app.send("session.resize", { id: tv.sessionId, cols: g.cols, rows: g.rows })
        }
    }

    function applyScreen(m) {
        if (m.cols !== cols || m.rows !== rows) { cols = m.cols; rows = m.rows }
        exited = !!m.exited
        for (var i = 0; i < m.lines.length; i++) {
            var it = rowRep.itemAt(m.lines[i][0])
            if (it) it.runs = m.lines[i][1]
        }
        cursor = m.cur
    }

    // ------------------------------------------------------------ input
    function sendText(t) { if (t) app.send("session.input", { id: sessionId, data: t }) }
    function sendKey(k, mods) { app.send("session.key", { id: sessionId, key: k, mods: mods || {} }) }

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

    function fontBigger() { app.setSetting("fontSize", Math.min(48, app.settings.fontSize + 2)) }
    function fontSmaller() { app.setSetting("fontSize", Math.max(14, app.settings.fontSize - 2)) }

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
                Text { text: tv.info.name || "Terminal"; font.pixelSize: 32; font.bold: true; elide: Text.ElideRight; width: Math.min(implicitWidth, parent.width - st.width - 20) }
                Pill { id: st; text: U.statusLabel(tv.info); dark: tv.info.status === "waiting" || tv.info.status === "done"; anchors.verticalCenter: parent.verticalCenter; fontSize: 20 }
            }
            Text { width: parent.width; text: tv.isPc ? "ouvert sur le PC · " + tv.info.shell + " · " + tv.cols + "×" + tv.rows : U.shortPath(tv.info.cwd || ""); font.pixelSize: 22; color: "#444444"; elide: Text.ElideMiddle }
        }
        MouseArea { anchors.left: backBtn.right; anchors.right: tools.left; height: parent.height; onClicked: renameSheet.openIt() }
        Row {
            id: tools
            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Btn { small: true; visible: !tv.isPc; text: "Lancer"; onClicked: launchSheet.openIt() }
            Btn { small: true; visible: !tv.isPc; text: "Fichiers"; onClicked: app.openFiles(tv.info.cwd) }
            Btn { small: true; visible: !tv.isPc; text: "Git"; onClicked: gitSheet.openFor(tv.info.cwd) }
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
        objectName: "clipped-by-design"   // a PC terminal taller than the screen shows its last lines
        anchors.top: topBar.bottom
        anchors.bottom: keyBar.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: 12
        clip: true

        Repeater {
            id: rowRep
            model: tv.rows
            delegate: Item {
                property var runs: []
                y: index * tv.ch + tv.yShift
                width: grid.width
                height: tv.ch
                Repeater {
                    model: parent.runs
                    delegate: Item {
                        readonly property int flags: modelData[4]
                        readonly property bool inv: (flags & 8) !== 0
                        readonly property int cells: (flags & 64) ? 2 : modelData[1].length
                        x: modelData[0] * tv.cw
                        width: cells * tv.cw
                        height: tv.ch
                        Rectangle {
                            anchors.fill: parent
                            visible: modelData[3] !== "" || parent.inv
                            color: parent.inv ? U.termColor(modelData[2], "fg", tv.colorMode) : U.termColor(modelData[3], "bg", tv.colorMode)
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData[1]
                            font.family: app.mono
                            font.pixelSize: tv.fontPx
                            font.bold: (parent.flags & 1) !== 0
                            font.italic: (parent.flags & 2) !== 0
                            font.underline: (parent.flags & 4) !== 0
                            font.strikeout: (parent.flags & 32) !== 0
                            color: parent.inv ? (modelData[3] ? U.termColor(modelData[3], "bg", tv.colorMode) : "white")
                                              : ((parent.flags & 16) && !modelData[2] ? "#666666" : U.termColor(modelData[2], "fg", tv.colorMode))
                        }
                    }
                }
            }
        }

        Rectangle {
            id: cursorBox
            visible: tv.cursor[2] === 1 && !tv.exited
            x: tv.cursor[0] * tv.cw - 1
            y: tv.cursor[1] * tv.ch + tv.yShift
            width: tv.cw + 2
            height: tv.ch
            color: "transparent"
            border.width: 3
            border.color: "black"
        }

        // Tap on the terminal: take the keyboard focus back.
        MouseArea {
            anchors.fill: parent
            onClicked: tv.forceActiveFocus()
            onPressAndHold: copyView.openIt()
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
        height: composeMode ? 190 : 96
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
        Flickable {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 8
            x: 10
            width: parent.width - 20
            height: 78
            contentWidth: keysRow.width
            flickableDirection: Flickable.HorizontalFlick
            clip: true
            Row {
                id: keysRow
                spacing: 8
                Repeater {
                    model: [
                        { l: "Échap", k: "escape" }, { l: "Tab", k: "tab" }, { l: "⇧Tab", k: "tab", s: true },
                        { l: "↑", k: "up" }, { l: "↓", k: "down" }, { l: "←", k: "left" }, { l: "→", k: "right" },
                        { l: "Ctrl+C", k: "c", c: true }, { l: "Ctrl+D", k: "d", c: true }, { l: "Ctrl+R", k: "r", c: true },
                        { l: "Ctrl+L", k: "l", c: true }, { l: "Ctrl+Z", k: "z", c: true }, { l: "⏎", k: "enter" },
                        { l: "⇧⏎", k: "enter", s: true }, { l: "PgPréc", k: "pageup" }, { l: "PgSuiv", k: "pagedown" },
                        { l: "/", t: "/" }, { l: "!", t: "!" }, { l: "@", t: "@" }
                    ]
                    delegate: Btn {
                        small: true
                        height: 78
                        width: Math.max(96, implicitWidth)
                        text: modelData.l
                        onClicked: {
                            if (modelData.t) tv.sendText(modelData.t)
                            else tv.sendKey(modelData.k, { ctrl: !!modelData.c, shift: !!modelData.s })
                            tv.forceActiveFocus()
                        }
                    }
                }
                Btn { small: true; height: 78; text: tv.composeMode ? "Clavier direct" : "Saisie bloc"; checked: tv.composeMode; onClicked: { tv.composeMode = !tv.composeMode; if (tv.composeMode) compose.focusIt(); else tv.forceActiveFocus() } }
            }
        }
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
                Btn { text: "Redessiner"; onClicked: { tv.attachedId = ""; tv.attach(); menuSheet.close() } }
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
        function openIt() {
            found = null
            open()
            app.request("launchers", { cwd: tv.info.cwd }, function (err, d) { if (!err) launchSheet.found = d })
        }
        onClosed: tv.forceActiveFocus()
        function run(cmd) { tv.sendText(cmd + "\r"); close() }
        Column {
            width: parent.width
            spacing: 16
            Text { visible: !launchSheet.found; text: "Chargement…"; font.pixelSize: 28 }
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
    GitSheet { id: gitSheet; onClosed: tv.forceActiveFocus() }
    CopyView { id: copyView; sessionId: tv.sessionId; onClosed: tv.forceActiveFocus() }
}
