// Botones de una canción: Me gusta · Añadir a la cola (o "−" si ya está:
// quitarla) · Añadir a playlist.
// Se usan en las filas (cola, playlists, buscador; aparecen al pasar el
// mouse) y, solo el corazón, en la tarjeta de la canción actual.
// El estado de Me gusta viene del puente (bridge.liked), así que todas las
// vistas de una misma canción cambian a la vez.
import QtQuick

Row {
    id: root

    property var    bridge
    property string uri: ""
    property color  accent: "white"
    property color  textColor: "white"
    property real   size: 28
    property bool   showQueue: true
    property bool   showPlaylist: true
    // Fila concreta de la cola ("A continuación"): el botón siempre es "−" y
    // quita esa fila. Fuera de la cola: "−" si ya se añadió a mano.
    property string queueUid: ""
    // Pide la lista flotante de playlists, colocada junto a `from`
    signal pickPlaylist(string uri, Item from)

    readonly property bool liked: !!bridge && bridge.liked[uri] === true
    readonly property bool usable: !!bridge && bridge.connected && uri.startsWith("spotify:track:")
    readonly property bool inQueue: queueUid !== "" || (!!bridge && bridge.isQueued(uri))

    spacing: 4
    visible: usable

    component Btn: Rectangle {
        id: btn
        property string icon
        property bool   on: false
        signal clicked()
        width: root.size
        height: width
        radius: width / 2
        color: ma.containsMouse ? Qt.alpha(root.accent, 0.32) : Qt.alpha(root.textColor, 0.1)
        scale: ma.pressed ? 0.88 : 1
        Behavior on scale { NumberAnimation { duration: 110; easing.type: Easing.OutCubic } }
        Behavior on color { ColorAnimation { duration: 120 } }
        Text {
            anchors.centerIn: parent
            text: btn.icon
            font.family: "Material Symbols Rounded"
            font.pixelSize: Math.round(root.size * 0.6)
            font.variableAxes: { "FILL": btn.on ? 1 : 0 }
            color: btn.on ? root.accent : root.textColor
        }
        MouseArea {
            id: ma
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: btn.clicked()
        }
    }

    Btn {
        icon: "favorite"
        on: root.liked
        onClicked: root.bridge.setLiked(root.uri, !root.liked)
    }
    Btn {
        visible: root.showQueue
        icon: root.inQueue ? "remove" : "add"
        on: root.inQueue
        onClicked: root.inQueue ? root.bridge.queueRemove(root.uri, root.queueUid)
                                : root.bridge.queueAdd(root.uri)
    }
    Btn {
        id: plBtn
        visible: root.showPlaylist
        icon: "playlist_add"
        onClicked: root.pickPlaylist(root.uri, plBtn)
    }
}
