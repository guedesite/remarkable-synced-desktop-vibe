import QtQuick 2.15

// Progress bar for e-paper. value 0..1 fills it; a negative value means "at
// work, length unknown": a block walks along the bar, two steps a second, so
// each redraw is small. If the block moves, the app is alive.
Rectangle {
    id: p
    property real value: -1
    property bool running: visible
    property color ink: "black"
    property int step: 0
    readonly property int steps: 8
    implicitHeight: 18
    implicitWidth: 400
    radius: height / 2
    color: "transparent"
    border.width: 2
    border.color: ink
    clip: true
    Rectangle {
        x: p.value >= 0 ? 0 : (p.width - width) * (p.step < p.steps ? p.step : 2 * p.steps - p.step) / p.steps
        width: p.value >= 0 ? Math.max(p.height, p.width * Math.min(1, p.value)) : p.width / 5
        height: p.height
        radius: p.radius
        color: p.ink
    }
    Timer {
        interval: 450; repeat: true
        running: p.running && p.visible && p.value < 0
        onTriggered: p.step = (p.step + 1) % (2 * p.steps)
    }
}
