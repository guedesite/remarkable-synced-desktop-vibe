import QtQuick 2.15

// Scrolling for lists and pages: the content follows the finger all along, as
// in the tablet's own documents (quick e-ink mode, see FastInk.qml). Declare it anywhere with `flick: someFlickable`.
//
// A "page 2/9" control with ▲ ▼ sits in the bottom-right corner to go further
// at once (the list keeps room for it at its end so it never hides the last line).
Item {
    id: pg
    property Flickable flick: null
    property bool pictures: false    // images: full quality again once it stops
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

    // Stops soon after the finger: long glides are hard to read on e-ink.
    Binding { target: pg.flick; property: "maximumFlickVelocity"; value: 6000; when: !!pg.flick }
    Binding { target: pg.flick; property: "flickDeceleration"; value: 6000; when: !!pg.flick }
    Binding { target: pg.flick; property: "boundsBehavior"; value: Flickable.StopAtBounds; when: !!pg.flick }
    Binding { target: pg.flick; property: "bottomMargin"; value: 90; when: pg.isLong && pg.controls }

    function maxY() { return flick.originY + Math.max(0, flick.contentHeight + flick.bottomMargin - flick.height) }
    function by(n) {
        if (!flick) return
        flick.contentY = Math.max(flick.originY, Math.min(maxY(), flick.contentY + n * step))
    }
    function home() { if (flick) flick.contentY = flick.originY }
    function end() { if (flick) flick.contentY = maxY() }

    FastInk { anchors.fill: parent; hold: !pg.pictures; on: !!pg.flick && pg.flick.moving }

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
