import QtQuick 2.15
import "util.js" as U

// "Paste this text into which terminal?" — then opens that terminal.
Sheet {
    id: st
    title: "Coller dans quel terminal ?"
    property string payload: ""
    property bool offerClipboard: true
    function openIt(t) { payload = t; open() }
    Column {
        width: parent.width; spacing: 12
        Rectangle {
            width: parent.width; height: Math.min(200, pv.implicitHeight + 24); color: "#f2f2f2"; radius: 8
            Text { id: pv; x: 12; y: 12; width: parent.width - 24; wrapMode: Text.WrapAnywhere; maximumLineCount: 5; elide: Text.ElideRight; font.family: app.mono; font.pixelSize: 22; text: st.payload }
        }
        Btn { visible: st.offerClipboard; width: parent.width; text: "Mettre dans le presse-papiers du PC"; onClicked: { app.act("clip.set", { text: st.payload }, function () { app.toast("Copié sur le PC", "") }); st.close() } }
        Text { text: "Terminaux :"; font.pixelSize: 26; font.bold: true; topPadding: 8 }
        Text {
            visible: app.sessions.filter(function (s) { return s.status !== "exited" }).length === 0
            text: "Aucun terminal ouvert."; font.pixelSize: 24; color: "#555555"
        }
        Repeater {
            model: app.sessions.filter(function (s) { return s.status !== "exited" })
            delegate: Btn {
                width: parent.width
                text: modelData.name
                sub: modelData.kind === "pc" ? "ouvert sur le PC" : U.shortPath(modelData.cwd)
                onClicked: { app.send("session.paste", { id: modelData.id, text: st.payload }); st.close(); app.openTerminal(modelData.id) }
            }
        }
    }
}
