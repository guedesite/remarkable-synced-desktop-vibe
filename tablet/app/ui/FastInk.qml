import QtQuick 2.15

// The quick e-ink mode of the tablet, the one its own documents use while they
// scroll: put this over what moves, and switch it on only while it moves. The
// tablet draws the area again in full quality when it goes off.
// Outside xochitl (test bench, other system version) it does nothing.
Item {
    id: fi
    property bool on: false
    property var impl: null
    onOnChanged: if (impl) impl.visible = on
    Component.onCompleted: {
        try {
            impl = Qt.createQmlObject("import QtQuick\nimport xofm.libs.epaper\nScreenModeItem { anchors.fill: parent; visible: false; mode: ScreenModeItem.Animation }", fi, "FastInkMode")
            impl.visible = on
        } catch (e) { impl = null }
    }
}
