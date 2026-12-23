import QtQuick 2.15

// One row of a terminal. `cells` is what U.styleRow returns.
Item {
    id: row
    property var cells: []
    property real cw: 10
    property int px: 20
    property string face: ""
    Repeater {
        model: row.cells.length    // a number: texts are reused when a row changes
        delegate: Item {
            readonly property var c: row.cells[index] || [0, "", "black", "", 0, 0]
            x: c[0] * row.cw
            width: c[5] * row.cw
            height: row.height
            Rectangle { anchors.fill: parent; visible: parent.c[3] !== ""; color: visible ? parent.c[3] : "white" }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                text: parent.c[1]
                textFormat: Text.PlainText
                font.family: row.face
                font.pixelSize: row.px
                font.bold: (parent.c[4] & 1) !== 0
                font.italic: (parent.c[4] & 2) !== 0
                font.underline: (parent.c[4] & 4) !== 0
                font.strikeout: (parent.c[4] & 32) !== 0
                color: parent.c[2]
            }
        }
    }
}
