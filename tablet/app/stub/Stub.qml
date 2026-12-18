// Tiny entry point compiled into resources.rcc. It loads the real UI from
// loose files on the tablet so the UI can be updated without rebuilding rcc.
import QtQuick 2.15
import net.asivery.AppLoad 1.0

Item {
    id: root
    anchors.fill: parent
    signal close
    property string uiRoot: "file:///home/root/xovi/exthome/appload/paperdesk/ui/"
    // Served by our backend under a fresh URL each time: xochitl's QML engine
    // caches components by URL, so file:// URLs would keep old versions.
    property int tries: 0
    function uiUrl() { return "http://127.0.0.1:7781/ui/" + Date.now() + "/Main.qml" }
    // The backend starts with the app and may need several seconds (more after
    // a wake-up). Keep trying over HTTP for ~30 s: the file:// fallback gets
    // stale cached components from xochitl (empty buttons).
    function load() { loader.source = ""; loader.source = tries < 40 ? uiUrl() : uiRoot + "Main.qml?v=" + Date.now() }
    Component.onCompleted: load()
    Timer { id: retry; interval: Math.min(1000, 300 + root.tries * 50); onTriggered: root.load() }

    function unloading() {
        if (loader.item && loader.item.unloading) loader.item.unloading()
    }

    AppLoad {
        id: endpoint
        applicationID: "paperdesk"
        onMessageReceived: (type, contents) => {
            if (loader.item && loader.item.backendMessage) loader.item.backendMessage(type, contents)
        }
    }

    Loader {
        id: loader
        anchors.fill: parent
        focus: true
        onStatusChanged: {
            if (status === Loader.Error) {
                // the backend may still be starting: retry, then fall back to file://
                if (root.tries++ < 40) retry.start()
                else errText.text = "Erreur de chargement de l'interface:\n" + source
            } else if (status === Loader.Ready) { root.tries = 0; errText.text = "" }
        }
        onLoaded: {
            if (item.appRoot !== undefined) item.appRoot = root
            if (item.endpoint !== undefined) item.endpoint = endpoint
            item.forceActiveFocus()
        }
    }
    Connections {
        target: loader.item
        ignoreUnknownSignals: true
        function onRequestClose() { root.close() }
        function onRequestTerminate() { endpoint.terminate() }
        function onRequestReload() { root.tries = 0; root.load() }
    }
    Text { id: errText; anchors.centerIn: parent; font.pixelSize: 36; color: "black"; text: "" }
}
