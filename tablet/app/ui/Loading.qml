import QtQuick 2.15
import "util.js" as U

// What is being waited for, for how long, and why it takes time; or what
// failed, with a button to try again. Nothing on screen may stay silently empty.
Column {
    id: l
    property bool active: false
    property string label: "Chargement…"
    property string error: ""
    property real value: -1
    property int elapsed: 0
    signal retry
    visible: active || error !== ""
    spacing: 14
    onActiveChanged: elapsed = 0
    Timer { interval: 1000; repeat: true; running: l.active && l.visible; onTriggered: l.elapsed++ }
    Text {
        width: l.width; wrapMode: Text.Wrap; font.pixelSize: 28; font.bold: true
        text: l.error !== "" && !l.active ? "Échec : " + l.error : l.label + (l.elapsed >= 3 ? "  " + l.elapsed + " s" : "")
    }
    Progress { visible: l.active; width: Math.min(l.width, 700); value: l.value }
    Text {
        width: l.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#444444"
        visible: l.active && text !== ""
        text: !app.online ? app.linkText() : (app.linkSlow ? "Le réseau ne répond plus depuis " + app.silent + " s. La demande repartira toute seule." : (l.elapsed >= 6 ? "Le PC a bien reçu la demande, il y travaille encore." : ""))
    }
    Btn { visible: l.error !== "" && !l.active; small: true; text: "Réessayer"; onClicked: l.retry() }
}
