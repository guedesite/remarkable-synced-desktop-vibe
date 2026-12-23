import QtQuick 2.15

// Floating keys for a terminal: a round button that opens a small panel. Both
// can be dragged anywhere and stay where they were left.
//   - keep a key down (arrows, ⌫, PgUp…) and it repeats;
//   - Ctrl, Alt, Maj: one tap for the next key only, a long press to lock.
//     They also apply to the next key of the real keyboard.
Item {
    id: pad
    objectName: "floating-ok"
    signal key(string name, var mods)
    signal typed(string text)
    signal compose
    property bool composing: false
    property bool open: false
    property bool fn: false              // F1…F12 instead of the usual keys
    property real fx: 1                  // place, as a share of the free room:
    property real fy: 0.5                // still right after a rotation
    property bool dragging: false
    readonly property bool active: dragging || repeater.running
    signal moved                         // place or open state changed: to be saved

    // 0 off, 1 for the next key, 2 locked
    property var mod: ({ ctrl: 0, alt: 0, shift: 0 })
    function setMod(m, v) { var o = Object.assign({}, mod); o[m] = v; mod = o }
    // What applies to the key pressed now.
    function take() {
        var o = { ctrl: mod.ctrl > 0, alt: mod.alt > 0, shift: mod.shift > 0 }
        if (mod.ctrl === 1 || mod.alt === 1 || mod.shift === 1)
            mod = { ctrl: mod.ctrl === 2 ? 2 : 0, alt: mod.alt === 2 ? 2 : 0, shift: mod.shift === 2 ? 2 : 0 }
        return o
    }
    function press(k) {
        if (k.t) { var a = take(); typed((a.alt ? "\u001b" : "") + k.t); return }
        var m = take()
        key(k.k, { ctrl: m.ctrl || !!k.c, alt: m.alt, shift: m.shift || !!k.s })
    }

    width: open ? panel.width : 104
    height: open ? panel.height : 104
    x: Math.round(fx * Math.max(0, parent.width - width))
    y: Math.round(fy * Math.max(0, parent.height - height))

    function dragTo(px, py) {
        fx = Math.max(0, Math.min(1, px / Math.max(1, parent.width - width)))
        fy = Math.max(0, Math.min(1, py / Math.max(1, parent.height - height)))
    }

    readonly property var usual: [
        { l: "Échap", k: "escape" }, { l: "Tab", k: "tab" }, { l: "⇧Tab", k: "tab", s: 1 }, { l: "⇧⏎", k: "enter", s: 1 }, { l: "⏎", k: "enter" },
        { l: "Ctrl", m: "ctrl" }, { l: "Alt", m: "alt" }, { l: "Maj", m: "shift" }, { l: "⌫", k: "backspace", r: 1 }, { l: "Suppr", k: "delete", r: 1 },
        { l: "Ctrl C", k: "c", c: 1 }, { l: "Ctrl D", k: "d", c: 1 }, { l: "Ctrl R", k: "r", c: 1 }, { l: "Ctrl L", k: "l", c: 1 }, { l: "Ctrl Z", k: "z", c: 1 },
        { l: "Début", k: "home" }, { l: "↑", k: "up", r: 1 }, { l: "Fin", k: "end" }, { l: "Pg↑", k: "pageup", r: 1 }, { l: "/", t: "/" },
        { l: "←", k: "left", r: 1 }, { l: "↓", k: "down", r: 1 }, { l: "→", k: "right", r: 1 }, { l: "Pg↓", k: "pagedown", r: 1 }, { l: "!", t: "!" },
        { l: "@", t: "@" }, { l: "|", t: "|" }, { l: "~", t: "~" }, { l: "F1-12", a: "fn" }, { l: "Bloc", a: "compose" }
    ]
    readonly property var functions: {
        var o = []
        for (var i = 1; i <= 12; i++) o.push({ l: "F" + i, k: "f" + i })
        o.push({ l: "Inser", k: "insert" }, { l: "Ctrl", m: "ctrl" }, { l: "Retour", a: "fn" })
        return o
    }

    Timer {
        id: repeater
        property var k: null
        property bool first: true
        interval: first ? 450 : 110
        repeat: true
        onTriggered: { first = false; pad.press(k) }
        function begin(x) { k = x; first = true; restart() }
    }
    onVisibleChanged: if (!visible) repeater.stop()

    // ---- closed: the round button
    Rectangle {
        visible: !pad.open
        anchors.fill: parent
        radius: width / 2
        color: ball.pressed ? "#444444" : "black"
        border.width: 4; border.color: "white"
        Text { anchors.centerIn: parent; text: "⌨"; font.pixelSize: 52; color: "white" }
        // something is armed: visible even when closed
        Rectangle { visible: pad.mod.ctrl + pad.mod.alt + pad.mod.shift > 0; width: 28; height: 28; radius: 14; color: "white"; border.width: 4; anchors.right: parent.right }
        DragZone { id: ball; anchors.fill: parent; onTapped: { pad.open = true; pad.moved() } }
    }

    // ---- open: the panel
    Rectangle {
        id: panel
        visible: pad.open
        width: 5 * 108 + 4 * 8 + 24
        height: 64 + grid.height + 14
        radius: 16
        color: "white"
        border.width: 4; border.color: "black"
        MouseArea { anchors.fill: parent }     // taps between keys do not reach the terminal
        Item {
            width: parent.width; height: 60
            Text { x: 20; anchors.verticalCenter: parent.verticalCenter; text: "≡  Touches"; font.pixelSize: 26; font.bold: true }
            DragZone { anchors.fill: parent }
            Rectangle {
                anchors.right: parent.right; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                width: 108; height: 48; radius: 10
                color: shut.pressed ? "#cfcfcf" : "white"
                Text { anchors.centerIn: parent; text: "—"; font.pixelSize: 32; font.bold: true }
                MouseArea { id: shut; anchors.fill: parent; anchors.margins: -6; onClicked: { pad.open = false; pad.moved() } }
            }
        }
        Grid {
            id: grid
            x: 12; y: 62
            columns: 5
            spacing: 8
            Repeater {
                model: pad.fn ? pad.functions : pad.usual
                delegate: Rectangle {
                    id: keyBox
                    readonly property int armed: modelData.m ? pad.mod[modelData.m] : (modelData.a === "compose" && pad.composing ? 2 : 0)
                    width: 108; height: 84; radius: 10
                    color: armed === 2 ? "black" : (ka.pressed || armed === 1 ? "#cfcfcf" : "white")
                    border.width: 3; border.color: "black"
                    Text {
                        anchors.centerIn: parent
                        text: modelData.l
                        color: keyBox.armed === 2 ? "white" : "black"
                        font.pixelSize: modelData.l.length > 2 ? 26 : 34
                        font.bold: true
                    }
                    MouseArea {
                        id: ka
                        anchors.fill: parent
                        anchors.margins: -4
                        pressAndHoldInterval: 500
                        // Repeating keys act at once, the others when released.
                        onPressed: if (modelData.r) { var k = Object.assign({}, modelData); pad.press(k); repeater.begin(k) }
                        onReleased: repeater.stop()
                        onCanceled: repeater.stop()
                        onPressAndHold: if (modelData.m) pad.setMod(modelData.m, 2)
                        onClicked: {
                            if (modelData.r) return
                            if (modelData.m) pad.setMod(modelData.m, pad.mod[modelData.m] ? 0 : 1)
                            else if (modelData.a === "fn") pad.fn = !pad.fn
                            else if (modelData.a === "compose") pad.compose()
                            else pad.press(modelData)
                        }
                    }
                }
            }
        }
    }

    component DragZone: MouseArea {
        property real sx: 0
        property real sy: 0
        property bool far: false
        signal tapped
        preventStealing: true
        onPressed: (m) => { sx = m.x; sy = m.y; far = false }
        onPositionChanged: (m) => {
            if (!far && Math.abs(m.x - sx) + Math.abs(m.y - sy) < 24) return
            far = true
            pad.dragging = true
            pad.dragTo(pad.x + m.x - sx, pad.y + m.y - sy)
        }
        onReleased: { if (far) pad.moved(); else tapped(); pad.dragging = false }
        onCanceled: pad.dragging = false
    }
}
