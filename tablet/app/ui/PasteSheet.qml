import QtQuick 2.15
import "util.js" as U

// Choose what to paste: the PC clipboard, earlier copies, or file paths.
Sheet {
    id: ps
    title: "Coller"
    wide: true
    property var board: null   // not "clip": every Item already has one
    property string error: ""
    signal pasteText(string text)
    function openIt() {
        board = null; error = ""
        open()
        app.request("clip.get", {}, function (err, d) { if (err) ps.error = err; else ps.board = d })
    }
    function pick(t) { pasteText(t); close() }
    function filesText(files) { return files.map(function (f) { return f.indexOf(" ") >= 0 ? '"' + f + '"' : f }).join(" ") }
    Column {
        width: parent.width
        spacing: 16
        Loading { width: parent.width; active: !ps.board && ps.error === ""; error: ps.error; label: "Lecture du presse-papiers du PC…"; onRetry: ps.openIt() }
        Text { visible: !!ps.board; text: "Presse-papiers du PC"; font.pixelSize: 30; font.bold: true }
        ClipEntry {
            visible: !!(ps.board && (ps.board.pc.text || ps.board.pc.files.length))
            width: parent.width
            entry: ps.board ? ps.board.pc : null
            onChosen: (t) => ps.pick(t)
        }
        Text { visible: !!(ps.board && !ps.board.pc.text && !ps.board.pc.files.length); text: "(vide)"; font.pixelSize: 26; color: "#666666" }
        Text { visible: !!(ps.board && ps.board.history.length); text: "Copiés récemment"; font.pixelSize: 30; font.bold: true }
        Repeater {
            model: ps.board ? ps.board.history : []
            delegate: ClipEntry { width: parent.width; entry: modelData; onChosen: (t) => ps.pick(t) }
        }
    }
}
