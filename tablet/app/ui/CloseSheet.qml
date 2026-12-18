import QtQuick 2.15

// Confirmation before closing a terminal for good.
Sheet {
    id: cs
    property var target: ({})
    title: "Fermer « " + (target.name || "") + " » ?"
    function openFor(s) { target = s; open() }
    Column {
        width: parent.width; spacing: 20
        Text {
            width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26
            text: cs.target.kind === "pc"
                  ? "Ce terminal est ouvert sur le PC (" + cs.target.shell + "). Le fermer arrête son contenu (Claude, script…) et ferme l'onglet sur le PC."
                  : "Le terminal et ce qui tourne dedans (Claude, serveur, script…) seront arrêtés. Il restera dans « Fermés récemment » pour le rouvrir dans le même dossier."
        }
        Row {
            spacing: 14
            Btn { text: "Fermer le terminal"; primary: true; onClicked: {
                var id = cs.target.id
                app.act("session.kill", { id: id }, function () { app.toast("Terminal fermé", "") })
                if (app.openSession === id) app.openSession = ""
                cs.close()
            } }
            Btn { text: "Annuler"; onClicked: cs.close() }
        }
    }
}
