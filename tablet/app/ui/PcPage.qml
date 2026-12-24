import QtQuick 2.15
import "util.js" as U

// State of the PC and of the link, plus app settings and maintenance.
Item {
    id: page
    property var info: null
    property bool loading: false
    function load() {
        loading = true
        app.request("sys.info", {}, function (e, d) { page.loading = false; if (!e) page.info = d })
        app.probe()
    }
    onVisibleChanged: if (visible) load()
    Component.onCompleted: load()
    Timer { interval: 15000; repeat: true; running: page.visible && app.online; onTriggered: page.load() }

    function dur(s) {
        var d = Math.floor(s / 86400), h = Math.floor(s % 86400 / 3600), m = Math.floor(s % 3600 / 60)
        return (d ? d + " j " : "") + (h ? h + " h " : "") + m + " min"
    }

    PageHeader {
        id: hdr
        title: "PC"
        subtitle: page.info ? page.info.host + " · allumé depuis " + page.dur(page.info.uptime) : (app.online ? "…" : "hors ligne")
        Btn { text: "↻"; onClicked: page.load() }
    }

    Flickable {
        id: pcFlick
        anchors.top: hdr.bottom; anchors.topMargin: 20
        anchors.bottom: parent.bottom
        width: parent.width
        contentHeight: col.height + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: col
            width: parent.width
            spacing: 20

            // ------------------------------------------------------ load
            Loading { width: parent.width; active: page.loading && !page.info; label: "Lecture de l'état du PC…" }
            Grid {
                visible: !!page.info
                columns: app.landscape ? 4 : 2
                spacing: 18
                width: parent.width
                Repeater {
                    model: page.info ? [
                        { k: "Processeur", v: page.info.cpu + " %", s: page.info.cores + " cœurs" },
                        { k: "Mémoire", v: Math.round(100 * (1 - page.info.memFree / page.info.memTotal)) + " %", s: U.size(page.info.memTotal - page.info.memFree) + " / " + U.size(page.info.memTotal) },
                        { k: "Lien", v: app.latency >= 0 ? app.latency + " ms" : "—", s: "via " + (app.route || "?") },
                        { k: "Service PC", v: page.dur(page.info.daemonUptime), s: "Tailscale " + (page.info.tailscale ? page.info.tailscale.ip : "absent") }
                    ] : []
                    delegate: Rectangle {
                        width: (col.width - 18 * 3) / (app.landscape ? 4 : 2)
                        height: 170; radius: 12; border.width: 3
                        Column {
                            anchors.centerIn: parent
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.k; font.pixelSize: 24; color: "#444444" }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.v; font.pixelSize: 48; font.bold: true }
                            Text { anchors.horizontalCenter: parent.horizontalCenter; text: modelData.s; font.pixelSize: 21; color: "#555555" }
                        }
                    }
                }
            }

            // ------------------------------------------------------ update
            Text { visible: updCol.visible; text: "Mise à jour de Paper Desk"; font.pixelSize: 32; font.bold: true }
            Column {
                id: updCol
                visible: app.updating || app.upd.state !== "" || app.features.indexOf("update") >= 0
                width: parent.width; spacing: 16
                Loading { width: parent.width; active: app.updating; label: app.upd.text; error: app.upd.state === "error" ? app.upd.text : ""; onRetry: updSheet.openIt() }
                Text { visible: !app.updating && app.upd.state !== "error"; width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 25
                    text: app.upd.state === "done" ? app.upd.text : "Version du PC : " + (app.pcRev || "?") }
                Btn { visible: !app.updating && app.upd.state !== "error"; primary: true; text: "Tout mettre à jour"; onClicked: updSheet.openIt() }
            }

            Text { visible: !!page.info; text: "Disques"; font.pixelSize: 32; font.bold: true }
            Repeater {
                model: page.info ? page.info.drives.filter(function (d) { return d.used || d.free }) : []
                delegate: Item {
                    width: col.width; height: 60
                    Text { id: dl; width: 300; anchors.verticalCenter: parent.verticalCenter; text: modelData.name + ":  " + U.size(modelData.free) + " libres"; font.pixelSize: 26 }
                    Rectangle {
                        anchors.left: dl.right; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                        height: 30; radius: 6; border.width: 2
                        Rectangle { height: parent.height; radius: 6; width: parent.width * (modelData.used / Math.max(1, modelData.used + modelData.free)); color: "black" }
                    }
                }
            }

            Text { visible: !!page.info; text: "Programmes les plus gourmands"; font.pixelSize: 32; font.bold: true }
            Flow {
                width: parent.width; spacing: 10
                Repeater {
                    model: page.info ? page.info.procs : []
                    delegate: Pill { text: modelData.name.replace(/\.exe$/i, "") + (modelData.count > 1 ? " ×" + modelData.count : "") + " · " + U.size(modelData.mem); fontSize: 22 }
                }
            }

            Text { text: "Alimentation"; font.pixelSize: 32; font.bold: true }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"
                text: "Le service empêche la mise en veille du PC (les écrans peuvent s'éteindre). Si une extinction a été programmée avec « shutdown -s -t … », annulez-la ici pour garder l'accès." }
            Row {
                spacing: 12
                Btn { text: "Annuler une extinction programmée"; onClicked: app.act("sys.power", { action: "cancel-shutdown" }, function (r) { app.toast(r && r.code === 0 ? "Extinction annulée" : "Aucune extinction n'était programmée", "") }) }
                Btn { text: "Verrouiller la session"; onClicked: app.act("sys.power", { action: "lock" }, function () { app.toast("Session verrouillée (les terminaux continuent)", "") }) }
            }

            // ------------------------------------------------------ tablet
            Text { text: "Tablette"; font.pixelSize: 32; font.bold: true }
            Text {
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 25
                text: "Batterie : " + (app.tabletStatus.battery && app.tabletStatus.battery.capacity ? app.tabletStatus.battery.capacity + " % (" + app.tabletStatus.battery.status + ")" : "?")
                      + "\nChemin vers le PC : " + (app.route || "—") + (app.linkError && !app.online ? "\nDernière erreur : " + app.linkError : "")
                      + "\nCache hors ligne : " + U.size(app.tabletStatus.cacheBytes || 0)
                      + "\nPaper Desk " + app.version
            }
            Flow {
                width: parent.width; spacing: 12
                Btn { text: "Tester la connexion"; onClicked: { app.reconnectNow(); app.toast(app.online ? "Connecté" + (app.latency >= 0 ? " : " + app.latency + " ms" : "") : app.linkText(), "") } }
                Btn { text: "Mettre à jour la tablette seule"; onClicked: app.http("POST", "/update", {}, function (e, d) {
                    if (e) app.toast("Échec : " + e, "")
                    else if (d.changed.length) app.toast(d.changed.length + " fichier(s) mis à jour. Touchez pour recharger.", "reload")
                    else app.toast("Déjà à jour", "")
                }) }
                Btn { text: "Recharger l'interface"; onClicked: app.requestReload() }
                Btn { text: "Vider le cache"; onClicked: app.http("POST", "/cache/clear", {}, function () { app.probe(); app.toast("Cache vidé", "") }) }
            }

            // ------------------------------------------------------ settings
            Text { text: "Affichage des terminaux"; font.pixelSize: 32; font.bold: true }
            Row {
                spacing: 12
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Taille du texte : " + app.settings.fontSize + " px"; font.pixelSize: 26; width: 330 }
                Btn { small: true; text: "−"; onClicked: app.setSetting("fontSize", Math.max(14, app.settings.fontSize - 2)) }
                Btn { small: true; text: "+"; onClicked: app.setSetting("fontSize", Math.min(48, app.settings.fontSize + 2)) }
            }
            Row {
                spacing: 12
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Couleurs"; font.pixelSize: 26; width: 330 }
                Btn { small: true; text: "Papier"; checked: app.settings.colorMode === "paper"; onClicked: app.setSetting("colorMode", "paper") }
                Btn { small: true; text: "Brut"; checked: app.settings.colorMode === "raw"; onClicked: app.setSetting("colorMode", "raw") }
                Btn { small: true; text: "Gris"; checked: app.settings.colorMode === "gray"; onClicked: app.setSetting("colorMode", "gray") }
            }
            Row {
                spacing: 12
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Rafraîchissement"; font.pixelSize: 26; width: 330 }
                Btn { small: true; text: "Vif"; checked: app.settings.interval <= 250; onClicked: app.setSetting("interval", 250) }
                Btn { small: true; text: "Normal"; checked: app.settings.interval > 250 && app.settings.interval <= 500; onClicked: app.setSetting("interval", 500) }
                Btn { small: true; text: "Économe"; checked: app.settings.interval > 500; onClicked: app.setSetting("interval", 1000) }
            }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 23; color: "#555555"
                text: "Sur une connexion lente, choisissez « Économe » : l'écran du terminal est envoyé au plus une fois par seconde, et seules les lignes qui changent transitent." }

            Text { text: "Raccourcis clavier (Type Folio)"; font.pixelSize: 32; font.bold: true }
            Text { width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 24; font.family: app.mono
                text: "Ctrl+Maj+V  coller (choisir)\nCtrl+Maj+C  copier (texte du terminal)\nCtrl+ +/-   taille du texte\nMaj+Entrée  nouvelle ligne dans Claude Code\nMaj+Tab     changer de mode dans Claude Code" }
        }
    }

    Pager { id: pager; flick: pcFlick }

    Sheet {
        id: updSheet
        title: "Mettre à jour le PC et la tablette"
        property var found: null
        property string error: ""
        readonly property int mine: app.sessions.filter(function (s) { return s.kind !== "pc" && s.status !== "exited" }).length
        readonly property bool blocked: !!found && found.changes.length > 0
        function openIt() {
            found = null; error = ""
            open()
            app.request("update.check", {}, function (e, d) { if (e) updSheet.error = e; else updSheet.found = d })
        }
        Column {
            width: parent.width; spacing: 20
            Loading { width: parent.width; active: !updSheet.found && updSheet.error === ""; error: updSheet.error; label: "Recherche d'une nouvelle version…"; onRetry: updSheet.openIt() }
            Text {
                visible: !!updSheet.found
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26
                text: !updSheet.found ? "" : updSheet.blocked ? "Des fichiers de Paper Desk sont modifiés sur le PC. La mise à jour les laisserait de côté, elle est donc bloquée :\n" + updSheet.found.changes.slice(0, 6).join("\n")
                    : updSheet.found.news.length ? "Nouveautés :\n· " + updSheet.found.news.slice(0, 8).join("\n· ")
                    : updSheet.found.restart ? "La nouvelle version est déjà sur le PC, il reste à redémarrer le service." : "Le PC a déjà la dernière version. La tablette sera vérifiée."
            }
            Text {
                visible: !!updSheet.found && !updSheet.blocked && (updSheet.found.news.length > 0 || updSheet.found.restart)
                width: parent.width; wrapMode: Text.Wrap; font.pixelSize: 26; font.bold: updSheet.mine > 0
                text: (updSheet.mine > 0 ? updSheet.mine + " terminal(aux) ouvert(s) depuis la tablette seront fermés, avec ce qui tourne dedans." : "Aucun terminal ouvert depuis la tablette ne sera fermé.")
                      + " Ceux ouverts sur le PC continuent. La nouvelle version est essayée avant de remplacer l'ancienne."
            }
            Row {
                spacing: 14
                Btn { visible: !!updSheet.found && !updSheet.blocked; primary: true; text: "Mettre à jour"; onClicked: { updSheet.close(); app.updateAll() } }
                Btn { text: "Annuler"; onClicked: updSheet.close() }
            }
        }
    }
}
