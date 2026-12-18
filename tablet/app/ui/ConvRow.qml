import QtQuick 2.15
import "util.js" as U

// One earlier Claude Code / Codex conversation, to resume.
Rectangle {
    id: cr
    property var conv: ({})
    property string agent: "claude"
    property bool showDir: false
    signal picked
    height: col.height + 28
    radius: 10
    border.width: 2
    color: ma.pressed ? "#dddddd" : "white"
    Column {
        id: col
        x: 22; y: 14
        width: parent.width - 44
        spacing: 4
        Text {
            width: parent.width
            text: (cr.agent === "codex" ? "Codex" : "Claude") + " · " + U.ago(cr.conv.mtime) + (cr.showDir && cr.conv.cwd ? " · " + U.shortPath(cr.conv.cwd) : "")
            font.pixelSize: 21; color: "#555555"; elide: Text.ElideMiddle
        }
        Text {
            width: parent.width
            text: cr.conv.title || cr.conv.prompt || "(sans titre)"
            font.pixelSize: 26
            wrapMode: Text.Wrap
            maximumLineCount: 2
            elide: Text.ElideRight
        }
    }
    MouseArea { id: ma; anchors.fill: parent; onClicked: cr.picked() }
}
