// Lista flotante "Añadir a playlist": panel de vidrio junto al botón que la
// abrió, con tus playlists editables (propias o colaborativas), portada y un
// campo para filtrar. Clic o Enter = añadir (el aviso lo da el Toast).
// Esc o clic fuera = cerrar. Ocupa toda la ventana solo para captar ese clic.
import QtQuick
import Quickshell.Widgets

Item {
    id: root

    property var    bridge
    property Item   backdrop
    property color  accent: "white"
    property color  textColor: "white"
    property color  subColor: "#cccccc"
    property string fontFamily: "Rubik"
    signal closed()

    property string trackUri: ""
    readonly property bool open: trackUri !== ""
    // Botón de origen, en coordenadas de este Item
    property rect from: Qt.rect(0, 0, 0, 0)

    visible: open

    readonly property var choices: {
        if (!bridge)
            return []
        const q = filter.text.trim().toLowerCase()
        return bridge.playlists.filter(p => p.uri !== "spotify:collection:tracks"
                                         && p.editable !== false
                                         && (q === "" || (p.name || "").toLowerCase().includes(q)))
    }

    function openFor(uri, item) {
        if (!bridge || !item)
            return
        if (bridge.playlists.length === 0)
            bridge.loadPlaylists()
        const p = item.mapToItem(root, 0, 0)
        from = Qt.rect(p.x, p.y, item.width, item.height)
        filter.text = ""
        trackUri = uri
        filter.forceActiveFocus()
    }

    function close() {
        if (!open)
            return
        trackUri = ""
        closed()
    }

    function pick(p) {
        if (!p)
            return
        bridge.addToPlaylist(p, trackUri)
        close()
    }

    // Clic fuera = cerrar
    MouseArea {
        anchors.fill: parent
        onClicked: root.close()
    }

    Glass {
        id: panel
        backdrop: root.backdrop
        width: 300
        height: Math.min(head.height + list.contentHeight + 22, 400)
        radius: 20
        tint: Qt.rgba(1, 1, 1, 0.1)
        borderColor: Qt.alpha(root.accent, 0.4)

        // Debajo del botón y centrado con él; si no cabe abajo, encima
        readonly property bool above: root.from.y + root.from.height + 8 + height > root.height - 12
        x: Math.max(12, Math.min(root.width - width - 12, root.from.x + root.from.width / 2 - width / 2))
        y: above ? Math.max(12, root.from.y - height - 8) : root.from.y + root.from.height + 8

        // Entrada suave. Solo opacidad: una escala desfasaría el trozo de
        // fondo que desenfoca Glass (su región sale de x/y, no de transformaciones)
        opacity: root.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 140 } }

        MouseArea { anchors.fill: parent }       // no cerrar al hacer clic dentro

        Column {
            id: head
            x: 12
            y: 12
            width: parent.width - 24
            spacing: 8

            Text {
                leftPadding: 4
                text: "Añadir a playlist"
                color: root.subColor
                font.family: root.fontFamily
                font.pixelSize: 11
                font.letterSpacing: 1
            }

            Rectangle {
                width: parent.width
                height: 34
                radius: 17
                color: Qt.alpha(root.textColor, 0.08)
                border.color: filter.activeFocus ? Qt.alpha(root.accent, 0.5) : "transparent"
                Text {
                    id: lens
                    x: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "search"
                    font.family: "Material Symbols Rounded"
                    font.pixelSize: 18
                    color: root.subColor
                }
                TextInput {
                    id: filter
                    anchors.left: lens.right
                    anchors.leftMargin: 8
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    color: root.textColor
                    selectionColor: Qt.alpha(root.accent, 0.5)
                    font.family: root.fontFamily
                    font.pixelSize: 13
                    clip: true
                    Text {
                        anchors.fill: parent
                        verticalAlignment: Text.AlignVCenter
                        visible: filter.text === ""
                        text: "Filtrar"
                        color: Qt.alpha(root.subColor, 0.7)
                        font: filter.font
                    }
                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Escape)
                            root.close()
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                            root.pick(root.choices[0])
                        else
                            return
                        event.accepted = true
                    }
                }
            }
        }

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: head.bottom
            anchors.topMargin: 14
            visible: root.choices.length === 0
            text: root.bridge && root.bridge.playlists.length === 0 ? "Cargando…" : "Ninguna playlist coincide"
            color: root.subColor
            font.family: root.fontFamily
            font.pixelSize: 12
        }

        ListView {
            id: list
            anchors.top: head.bottom
            anchors.topMargin: 6
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 6
            anchors.bottomMargin: 8
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: root.choices
            delegate: Item {
                id: row
                required property var modelData
                width: list.width
                height: 46

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 2
                    radius: 10
                    color: rowMa.containsMouse ? Qt.alpha(root.accent, 0.18) : "transparent"
                    Behavior on color { ColorAnimation { duration: 100 } }
                }
                ClippingRectangle {
                    id: thumb
                    x: 8
                    anchors.verticalCenter: parent.verticalCenter
                    width: 34
                    height: 34
                    radius: 6
                    color: Qt.alpha(root.textColor, 0.08)
                    Image {
                        anchors.fill: parent
                        source: row.modelData.image || ""
                        sourceSize: Qt.size(68, 68)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                    }
                }
                Column {
                    anchors.left: thumb.right
                    anchors.leftMargin: 10
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        width: parent.width
                        text: row.modelData.name || ""
                        elide: Text.ElideRight
                        color: rowMa.containsMouse ? root.accent : root.textColor
                        font.family: root.fontFamily
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                    }
                    Text {
                        width: parent.width
                        visible: !!row.modelData.count
                        text: row.modelData.count + (row.modelData.count === 1 ? " canción" : " canciones")
                        color: root.subColor
                        font.family: root.fontFamily
                        font.pixelSize: 11
                    }
                }
                MouseArea {
                    id: rowMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.pick(row.modelData)
                }
            }
        }
    }
}
