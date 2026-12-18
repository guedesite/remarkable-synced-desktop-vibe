import QtQuick 2.15

// Modal panel over the page. Put content in it; it scrolls when too tall.
Item {
    id: sheet
    property string title: ""
    property bool wide: false
    property int panelWidth: wide ? Math.min(parent.width - 80, 1500) : Math.min(parent.width - 80, 1000)
    default property alias content: inner.data
    property alias headerExtra: extra.data
    signal closed
    anchors.fill: parent
    visible: false
    z: 100
    function open() { visible = true; flick.contentY = 0 }
    function close() { visible = false; closed() }

    Rectangle { anchors.fill: parent; color: "#80ffffff" }
    MouseArea { anchors.fill: parent; onClicked: sheet.close() }

    Rectangle {
        id: panel
        width: sheet.panelWidth
        height: Math.min(sheet.height - 80, header.height + inner.childrenRect.height + 60)
        anchors.centerIn: parent
        color: "white"
        border.width: 4
        border.color: "black"
        radius: 16
        MouseArea { anchors.fill: parent }
        Item {
            id: header
            width: parent.width
            height: 110
            Text {
                anchors.left: parent.left; anchors.leftMargin: 36
                anchors.right: extra.left; anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                text: sheet.title
                font.pixelSize: 40
                font.bold: true
                elide: Text.ElideRight
            }
            Row {
                id: extra
                anchors.right: closeBtn.left; anchors.rightMargin: 16
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
            }
            Btn { id: closeBtn; text: "✕"; small: true; anchors.right: parent.right; anchors.rightMargin: 24; anchors.verticalCenter: parent.verticalCenter; onClicked: sheet.close() }
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 2; color: "black" }
        }
        Flickable {
            id: flick
            anchors.top: header.bottom
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 30
            contentHeight: inner.childrenRect.height + 10
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            Item { id: inner; width: flick.width; height: childrenRect.height }
        }
    }

    Pager { id: pager; flick: flick }
}
