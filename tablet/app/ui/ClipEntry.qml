import QtQuick 2.15
import "util.js" as U

// One clipboard entry (text or list of files). Emits the text to paste.
Rectangle {
    id: ce
    property var entry: null
    signal chosen(string text)
    signal removeIt
    property bool removable: false
    readonly property bool isFiles: !!(entry && entry.files && entry.files.length)
    readonly property string pasteValue: !entry ? "" : (isFiles ? entry.files.map(function (f) { return f.indexOf(" ") >= 0 ? '"' + f + '"' : f }).join(" ") : (entry.text || ""))
    height: col.height + 30
    radius: 10
    border.width: 2
    color: ma.pressed ? "#dddddd" : "white"
    Column {
        id: col
        x: 20; y: 15
        width: parent.width - 40 - (ce.removable ? 150 : 0)
        spacing: 6
        Text {
            width: parent.width
            text: ce.isFiles ? (ce.entry.files.length + " fichier(s)" + (ce.entry.cut ? " · couper" : "")) : ((ce.entry && ce.entry.at) ? U.ago(ce.entry.at) + (ce.entry.from ? " · " + ce.entry.from : "") : "")
            visible: text !== ""
            font.pixelSize: 22; color: "#555555"
        }
        Text {
            width: parent.width
            text: ce.isFiles ? ce.entry.files.map(U.shortPath).join("\n") : (ce.entry ? ce.entry.text : "")
            font.family: app.mono
            font.pixelSize: 24
            wrapMode: Text.WrapAnywhere
            maximumLineCount: 6
            elide: Text.ElideRight
        }
    }
    MouseArea { id: ma; anchors.fill: parent; onClicked: ce.chosen(ce.pasteValue) }
    Btn { visible: ce.removable; small: true; text: "Retirer"; anchors.right: parent.right; anchors.rightMargin: 10; anchors.top: parent.top; anchors.topMargin: 8; onClicked: ce.removeIt() }
}
