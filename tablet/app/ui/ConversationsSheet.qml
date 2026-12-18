import QtQuick 2.15
import "util.js" as U

// All recent Claude Code / Codex conversations on the PC, any folder.
Sheet {
    id: cs
    title: "Reprendre une conversation"
    wide: true
    property var convs: null
    function openIt() {
        convs = null
        open()
        app.request("conversations", { limit: 40 }, function (e, d) { cs.convs = e ? { claude: [], codex: [] } : d })
    }
    Column {
        width: parent.width
        spacing: 14
        Text { visible: !cs.convs; text: "Lecture de l'historique…"; font.pixelSize: 28 }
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
