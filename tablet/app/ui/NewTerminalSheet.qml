import QtQuick 2.15
import "util.js" as U

// Pick a folder and what to start in it.
Sheet {
    id: ns
    title: "Nouveau terminal"
    wide: true
    property string cwd: ""
    property var projects: []
    property var launch: null
    property string shell: "powershell"
    property bool useVenv: true
    property bool loading: false
    property string error: ""
    property string launchError: ""
    function openIt(path) {
        cwd = path || ""
        launch = null
        filter.text = ""
        open()
        loadProjects()
        if (cwd) loadLaunch()
    }
    function loadProjects() {
        loading = true; error = ""
        app.request("projects.list", {}, function (e, d) { ns.loading = false; if (e) ns.error = e; else ns.projects = d })
    }
    function pickDir(p) { cwd = p; loadLaunch() }
    function loadLaunch() {
        launch = null; launchError = ""
        var c = cwd
        app.request("launchers", { cwd: c }, function (e, d) { if (c !== ns.cwd) return; if (e) ns.launchError = e; else ns.launch = d })
    }
    function start(o) {
        o.cwd = cwd
        o.shell = shell
        if (launch && launch.venv && useVenv && shell === "powershell") o.venv = launch.venv
        close()
        app.newTerminal(o)
    }
    function filtered() {
        var q = filter.text.toLowerCase()
        return projects.filter(function (p) { return !q || p.path.toLowerCase().indexOf(q) >= 0 }).slice(0, 40)
    }
    Column {
        width: parent.width
        spacing: 18

        // Step 1: the folder
        Row {
            width: parent.width
            spacing: 14
            Text { id: dirLbl; anchors.verticalCenter: parent.verticalCenter; text: "Dossier"; font.pixelSize: 30; font.bold: true }
            // the path takes what the label and the buttons leave
            Text { anchors.verticalCenter: parent.verticalCenter; width: Math.max(80, parent.width - dirLbl.width - (ns.cwd !== "" ? chgBtn.width + brwBtn.width + 3 * 14 : 14)); text: ns.cwd ? U.shortPath(ns.cwd) : "choisissez ci-dessous"; font.pixelSize: 28; font.family: app.mono; elide: Text.ElideMiddle }
            Btn { id: chgBtn; visible: ns.cwd !== ""; small: true; text: "Changer"; onClicked: { ns.cwd = ""; ns.launch = null } }
            Btn { id: brwBtn; visible: ns.cwd !== ""; small: true; text: "Parcourir…"; onClicked: { var me = ns, c = ns.cwd; ns.close(); app.pickFolder(c, "Ouvrir le terminal ici", function (p) { me.openIt(p) }) } }
        }
        Column {
            visible: ns.cwd === ""
            width: parent.width
            spacing: 10
            Row {
                width: parent.width; spacing: 12
                Btn { id: browseBtn; text: "Parcourir les dossiers du PC…"; primary: true; onClicked: { var me = ns; ns.close(); app.pickFolder("", "Ouvrir le terminal ici", function (p) { me.openIt(p) }) } }
                Field { id: filter; width: parent.width - browseBtn.width - 12; placeholder: "ou filtrer les projets connus…" }
            }
            Loading { width: parent.width; active: ns.loading && !ns.projects.length; error: ns.projects.length ? "" : ns.error; label: "Recherche des projets du PC…"; onRetry: ns.loadProjects() }
            Repeater {
                model: ns.filtered()
                delegate: Rectangle {
                    width: parent.width; height: 92; radius: 10; border.width: 2
                    color: pma.pressed ? "#dddddd" : "white"
                    Column {
                        anchors.left: parent.left; anchors.leftMargin: 22; anchors.right: parent.right; anchors.rightMargin: 22
                        anchors.verticalCenter: parent.verticalCenter
                        Text { width: parent.width; text: (modelData.fav ? "★ " : "") + modelData.name + (modelData.git ? "  · git" : ""); font.pixelSize: 29; font.bold: true; elide: Text.ElideRight }
                        Text { width: parent.width; text: U.shortPath(modelData.path) + (modelData.last ? "  · " + U.ago(modelData.last) : ""); font.pixelSize: 21; color: "#555555"; elide: Text.ElideMiddle }
                    }
                    MouseArea { id: pma; anchors.fill: parent; onClicked: ns.pickDir(modelData.path) }
                }
            }
        }

        // Step 2: what to start
        Column {
            visible: ns.cwd !== ""
            width: parent.width
            spacing: 18
            Row {
                spacing: 12
                Text { anchors.verticalCenter: parent.verticalCenter; text: "Shell"; font.pixelSize: 26; font.bold: true }
                Btn { small: true; text: "PowerShell"; checked: ns.shell === "powershell"; onClicked: ns.shell = "powershell" }
                Btn { small: true; text: "cmd"; checked: ns.shell === "cmd"; onClicked: ns.shell = "cmd" }
                Btn { small: true; text: "WSL"; checked: ns.shell === "wsl"; onClicked: ns.shell = "wsl" }
                Btn { small: true; visible: !!(ns.launch && ns.launch.venv); text: "Python " + (ns.launch ? ns.launch.venv : "") + (ns.useVenv ? " ✓" : ""); checked: ns.useVenv; onClicked: ns.useVenv = !ns.useVenv }
            }
            Text { text: "Démarrer"; font.pixelSize: 30; font.bold: true }
            Loading { width: parent.width; active: !ns.launch && ns.launchError === ""; error: ns.launchError; label: "Lecture de ce qui peut être lancé ici…"; onRetry: ns.loadLaunch() }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: ns.launch ? ns.launch.presets : []
                    delegate: Btn { text: modelData.label; primary: modelData.id === "claude"; onClicked: ns.start({ preset: modelData.id, title: modelData.cmd ? modelData.label.split(" ·")[0] + " · " + U.base(ns.cwd) : "" }) }
                }
            }
            Text { visible: !!(ns.launch && ns.launch.scripts.length); text: "Scripts"; font.pixelSize: 30; font.bold: true }
            Flow {
                width: parent.width; spacing: 12
                Repeater {
                    model: ns.launch ? ns.launch.scripts : []
                    delegate: Btn { small: true; text: modelData.cmd; onClicked: ns.start({ cmd: modelData.cmd, title: modelData.name + " · " + U.base(ns.cwd) }) }
                }
                Btn { small: true; visible: !!(ns.launch && ns.launch.compose); text: "docker compose up"; onClicked: ns.start({ cmd: "docker compose up", title: "docker · " + U.base(ns.cwd) }) }
            }
            Text { visible: !!(ns.launch && ns.launch.claude.length); text: "Reprendre une conversation Claude"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: ns.launch ? ns.launch.claude : []
                delegate: ConvRow { width: parent.width; conv: modelData; agent: "claude"; onPicked: { ns.close(); app.resumeConversation("claude", modelData.id, ns.cwd, "Claude · " + U.base(ns.cwd)) } }
            }
            Text { visible: !!(ns.launch && ns.launch.codex.length); text: "Reprendre une conversation Codex"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: ns.launch ? ns.launch.codex : []
                delegate: ConvRow { width: parent.width; conv: modelData; agent: "codex"; onPicked: { ns.close(); app.resumeConversation("codex", modelData.id, ns.cwd, "Codex · " + U.base(ns.cwd)) } }
            }
            Text { visible: !!(ns.launch && ns.launch.recent.length); text: "Déjà lancé ici"; font.pixelSize: 30; font.bold: true }
            Repeater {
                model: ns.launch ? ns.launch.recent.slice(0, 8) : []
                delegate: CmdRow { width: parent.width; cmd: modelData.c; onRun: ns.start({ cmd: modelData.c }); onType: ns.start({ cmd: modelData.c }) }
            }
        }
    }
}
