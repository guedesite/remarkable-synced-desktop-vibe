import QtQuick 2.15

// E-ink scrolling: a swipe jumps by whole screens in one redraw instead of
// following the finger frame by frame (slow and smeary on the Paper Pro).
// Declare it anywhere with `flick: someFlickable`.
//
// The Flickable still owns the gesture (so buttons inside keep working), but
// while the finger moves its content is put back where it was before the
// frame is drawn: nothing moves on screen. On release it jumps one screen
// (two or three for a long swipe) in the swipe's direction.
//
// Because the content does not follow the finger, the gesture needs other
// feedback: an arrow shows which page is coming while swiping, and a
// "page 2/9" control with ▲ ▼ sits in the bottom-right corner (the list keeps
// room for it at its end so it never hides the last line).
Item {
    id: pg
    property Flickable flick: null
    property bool controls: true     // false where the page has its own ▲ ▼ buttons
    parent: flick ? flick.parent : null
    x: flick ? flick.x : 0
    y: flick ? flick.y : 0
    width: flick ? flick.width : 0
    height: flick ? flick.height : 0
    z: flick ? flick.z + 1 : 0
    visible: !!flick && flick.visible

    readonly property real step: flick ? Math.max(1, flick.height * 0.9) : 1
    readonly property bool isLong: !!flick && flick.contentHeight > flick.height + 20
    readonly property int pages: isLong ? Math.ceil((flick.contentHeight + flick.bottomMargin - flick.height) / step) + 1 : 1
    readonly property int current: isLong ? (flick.contentY >= maxY() - 2 ? pages : Math.min(pages, Math.floor((flick.contentY - flick.originY) / step + 0.01) + 1)) : 1
    property real y0: 0
    property real pending: 0
    property bool lock: false

    // Content wider than the view (zoomed page, wide code block) still pans
    // sideways by following the finger; only vertical moves jump by pages.
    Binding { target: pg.flick; property: "maximumFlickVelocity"; value: 0; when: !!pg.flick }
    Binding { target: pg.flick; property: "boundsBehavior"; value: Flickable.StopAtBounds; when: !!pg.flick }
    Binding { target: pg.flick; property: "bottomMargin"; value: 90; when: pg.isLong && pg.controls }

    function maxY() { return flick.originY + Math.max(0, flick.contentHeight + flick.bottomMargin - flick.height) }
    function by(n) {
        if (!flick) return
        flick.contentY = Math.max(flick.originY, Math.min(maxY(), flick.contentY + n * step))
    }
    function home() { if (flick) flick.contentY = flick.originY }
    function end() { if (flick) flick.contentY = maxY() }

    Connections {
        target: pg.flick
        function onDraggingVerticallyChanged() {
            if (pg.flick.draggingVertically) { pg.y0 = pg.flick.contentY; pg.pending = 0; return }
            pg.flick.cancelFlick()
            var d = pg.pending
            pg.pending = 0
            pg.lock = true
            pg.flick.contentY = pg.y0
            pg.lock = false
            if (Math.abs(d) < 30) return
            pg.by(d > 0 ? 1 + Math.floor(d / (pg.flick.height * 0.55)) : -1 - Math.floor(-d / (pg.flick.height * 0.55)))
        }
        function onContentYChanged() {
            if (pg.lock || !pg.flick.draggingVertically) return
            pg.pending = pg.flick.contentY - pg.y0
            pg.lock = true
            pg.flick.contentY = pg.y0
            pg.lock = false
        }
    }

    // While swiping: which way the page will go.
    Rectangle {
        visible: Math.abs(pg.pending) >= 30
        anchors.horizontalCenter: parent.horizontalCenter
        y: pg.pending > 0 ? parent.height - height - 24 : 24
        width: hint.implicitWidth + 60; height: 76; radius: 38
        color: "black"
        Text {
            id: hint
            anchors.centerIn: parent
            color: "white"; font.pixelSize: 30; font.bold: true
            text: pg.pending > 0 ? "▼  page suivante" : "▲  page précédente"
        }
    }

    // Page position, and buttons for those who prefer tapping. It floats over
    // the list's last visible line; that is fine because a page jump moves
    // 90 %: what it covers at the bottom shows at the top of the next page.
    Rectangle {
        objectName: "floating-ok"
        visible: pg.isLong && pg.controls
        anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.rightMargin: 8; anchors.bottomMargin: 8
        width: ctl.width + 16; height: 72; radius: 12
        color: "white"; border.width: 2
        Row {
            id: ctl
            anchors.centerIn: parent
            spacing: 4
            Rectangle {
                width: 72; height: 60; radius: 8
                color: upMa.pressed ? "#cccccc" : "white"
                opacity: pg.current > 1 ? 1 : 0.3
                Text { anchors.centerIn: parent; text: "▲"; font.pixelSize: 28 }
                MouseArea { id: upMa; anchors.fill: parent; onClicked: pg.by(-1) }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(implicitWidth, 70); horizontalAlignment: Text.AlignHCenter
                text: pg.current + "/" + pg.pages
                font.pixelSize: 24; font.bold: true
            }
            Rectangle {
                width: 72; height: 60; radius: 8
                color: dnMa.pressed ? "#cccccc" : "white"
                opacity: pg.current < pg.pages ? 1 : 0.3
                Text { anchors.centerIn: parent; text: "▼"; font.pixelSize: 28 }
                MouseArea { id: dnMa; anchors.fill: parent; onClicked: pg.by(1) }
            }
        }
    }
}
