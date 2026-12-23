import QtQuick 2.15
import "util.js" as U

// The terminal's text (screen + history) as selectable text, to copy from.
Rectangle {
    id: cv
    property string sessionId: ""
    property string text: ""
    property int lineCount: 0
    signal closed
    property bool loading: false
    property string error: ""
    anchors.fill: parent
    visible: false
    z: 90
    color: "white"
    function openIt() {
        visible = true
        text = ""; error = ""; loading = true
        app.request("session.text", { id: sessionId, scope: "last", count: 3000 }, function (err, t) {
            cv.loading = false
            if (err) { cv.error = err; return }
            cv.text = t
            cv.lineCount = cv.text.split("\n").length
            Qt.callLater(function () { flick.contentY = Math.max(0, flick.contentHeight - flick.height) })
        })
    }
    function close() { visible = false; edit.deselect(); closed() }
    function copy(t, label) {
        if (!t) { app.toast("Rien de sélectionné", ""); return }
        app.act("clip.set", { text: t }, function () { app.toast(label + " (" + t.length + " caractères) dans le presse-papiers du PC", "") })
    }
    Rectangle {
        id: bar
        width: parent.width; height: 112
        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 3; color: "black" }
        Btn { id: back; small: true; text: "‹ Terminal"; anchors.left: parent.left; anchors.leftMargin: 18; anchors.verticalCenter: parent.verticalCenter; onClicked: cv.close() }
        Text { anchors.left: back.right; anchors.leftMargin: 22; anchors.verticalCenter: parent.verticalCenter; text: "Copier · " + cv.lineCount + " lignes"; font.pixelSize: 32; font.bold: true }
        Row {
            anchors.right: parent.right; anchors.rightMargin: 18; anchors.verticalCenter: parent.verticalCenter
            spacing: 10
            Btn { small: true; text: "Copier la sélection"; primary: true; onClicked: cv.copy(edit.selectedText, "Sélection copiée") }
            Btn { small: true; text: "Coller dans le terminal"; onClicked: { if (edit.selectedText) app.send("session.paste", { id: cv.sessionId, text: edit.selectedText }); cv.close() } }
            Btn { small: true; text: "50 dernières lignes"; onClicked: cv.copy(cv.text.split("\n").slice(-50).join("\n"), "50 lignes copiées") }
            Btn { small: true; text: "Tout"; onClicked: cv.copy(cv.text, "Tout copié") }
            Btn { small: true; text: "Garder"; onClicked: { app.act("inbox.note", { kind: "text", name: "terminal", text: edit.selectedText || cv.text, title: "Extrait de terminal", session: cv.sessionId }, function () { app.toast("Gardé dans Reçus", "") }) } }
        }
    }
    Text {
        id: hint
        anchors.top: bar.bottom; anchors.topMargin: 10
        x: 24
        text: "Glissez le doigt pour sélectionner. Les boutons ↑↓ font défiler d'une page."
        font.pixelSize: 22; color: "#555555"
    }
    Flickable {
        id: flick
        anchors.top: hint.bottom; anchors.topMargin: 10
        anchors.bottom: parent.bottom; anchors.bottomMargin: 10
        anchors.left: parent.left; anchors.leftMargin: 24
        anchors.right: scrollBtns.left; anchors.rightMargin: 16
        contentHeight: edit.paintedHeight + 40
        contentWidth: width
        clip: true
        interactive: false
        TextEdit {
            id: edit
            width: flick.width
            text: cv.text
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.WrapAnywhere
            font.family: app.mono
            font.pixelSize: Math.max(18, app.settings.fontSize - 2)
            selectionColor: "black"
            selectedTextColor: "white"
        }
    }
    Column {
        id: scrollBtns
        anchors.right: parent.right; anchors.rightMargin: 16
        anchors.verticalCenter: flick.verticalCenter
        spacing: 14
        Btn { text: "Début"; onClicked: flick.contentY = 0 }
        Btn { text: "↑"; onClicked: flick.contentY = Math.max(0, flick.contentY - flick.height * 0.9) }
        Btn { text: "↓"; onClicked: flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), flick.contentY + flick.height * 0.9) }
        Btn { text: "Fin"; onClicked: flick.contentY = Math.max(0, flick.contentHeight - flick.height) }
    }

    Loading { anchors.centerIn: parent; width: 800; active: cv.loading; error: cv.error; label: "Lecture du texte du terminal…"; onRetry: cv.openIt() }
    Pager { id: pager; flick: flick; controls: false }
}
