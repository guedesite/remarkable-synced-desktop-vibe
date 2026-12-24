import QtQuick 2.15

// The quick e-ink mode of the tablet, the one its own documents use while they
// scroll: put this over what moves, and switch it on while it moves.
// Leaving that mode makes the tablet draw the whole area again (about half a
// second, clearly visible). For text it is not worth it: with `hold`, the mode
// stays after the first movement, until the page is left or fine() is called.
// Outside xochitl (test bench, other system version) it does nothing.
Item {
    id: fi
    property bool on: false
    property bool hold: true
    property bool quick: false         // the mode is in use
    property var impl: null
    onOnChanged: if (on) quick = true; else if (!hold) quick = false
    onVisibleChanged: if (!visible) quick = false
    onQuickChanged: if (impl) impl.visible = quick
    function fine() { quick = false }
    Component.onCompleted: {
        try {
            impl = Qt.createQmlObject("import QtQuick\nimport xofm.libs.epaper\nScreenModeItem { anchors.fill: parent; visible: false; mode: ScreenModeItem.Animation }", fi, "FastInkMode")
            impl.visible = quick
        } catch (e) { impl = null }
    }
}
