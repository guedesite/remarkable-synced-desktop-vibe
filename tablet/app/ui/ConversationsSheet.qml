import QtQuick 2.15
import "util.js" as U

// All recent Claude Code / Codex conversations on the PC, any folder.
Sheet {
    id: cs
    title: "Reprendre une conversation"
    wide: true
    property var convs: null
    property string error: ""
    function openIt() {
        convs = null; error = ""
        open()
        app.request("conversations", { limit: 40 }, function (e, d) { if (e) cs.error = e; else cs.convs = d })
    }
    Column {
        width: parent.width
        spacing: 14
        Loading { width: parent.width; active: !cs.convs && cs.error === ""; error: cs.error; label: "Lecture des conversations…"; onRetry: cs.openIt() }
        Text { visible: !!cs.convs; text: "Claude Code"; font.pixelSize: 30; font.bold: true }
        Repeater {
            model: cs.convs ? cs.convs.claude : []
            delegate: ConvRow { width: parent.width; conv: modelData; agent: "claude"; showDir: true; onPicked: { cs.close(); app.resumeConversation("claude", modelData.id, modelData.cwd, "Claude · " + U.base(modelData.cwd)) } }
        }
        Text { visible: !!(cs.convs && cs.convs.codex.length); text: "Codex"; font.pixelSize: 30; font.bold: true }
        Repeater {
            model: cs.convs ? cs.convs.codex : []
            delegate: ConvRow { width: parent.width; conv: modelData; agent: "codex"; showDir: true; onPicked: { cs.close(); app.resumeConversation("codex", modelData.id, modelData.cwd, "Codex · " + U.base(modelData.cwd)) } }
        }
    }
}
