// Tarjeta de vidrio con la portada, el título y el artista. La portada
// (AlbumArt de desktop-widgets) calcula además el color vivo de la canción.
// Es clicable (abre el buscador): cursor de mano y crece un poco al pasar.
// Corazón (Me gusta) a la derecha del artista, con la canción que da el
// puente de Spotify.
import QtQuick
import "../dw/common" as DW

Glass {
    id: root

    property var    media
    property var    bridge
    property real   coverSize: 220
    property color  textColor: "white"
    property color  subColor: "#d0d0d0"
    property string fontFamily: "Rubik"

    readonly property var player: media ? media.active : null
    readonly property var vivid: cover.vivid       // color de la canción (o null)
    readonly property string artUrl: media ? media.artUrl(player) : ""
    signal clicked()

    // HoverHandler: sigue "dentro" con el mouse sobre el corazón (no tiembla)
    scale: cardMa.pressed ? 0.98 : cardHover.hovered ? 1.035 : 1
    Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    radius: 26
    width: coverSize + 36
    height: coverSize + 36 + titleText.implicitHeight + artistText.implicitHeight + 14

    DW.AlbumArt {
        id: cover
        x: 18
        y: 18
        width: root.coverSize
        height: width
        radius: 16
        media: root.media
        source: root.artUrl
        placeholderColor: root.subColor
    }

    Text {
        id: titleText
        anchors.top: cover.bottom
        anchors.topMargin: 12
        anchors.left: cover.left
        anchors.right: cover.right
        horizontalAlignment: Text.AlignHCenter
        text: root.media ? root.media.title(root.player) : ""
        elide: Text.ElideRight
        color: root.textColor
        font.family: root.fontFamily
        font.pixelSize: Math.round(root.coverSize * 0.085)
        font.weight: Font.DemiBold
    }
    Text {
        id: artistText
        anchors.top: titleText.bottom
        anchors.left: cover.left
        anchors.right: cover.right
        // margen simétrico para el corazón: el título usa todo el ancho y el
        // artista (casi siempre corto) sigue centrado
        anchors.leftMargin: heart.visible ? heart.width + 4 : 0
        anchors.rightMargin: anchors.leftMargin
        horizontalAlignment: Text.AlignHCenter
        text: root.media ? (root.media.artist(root.player) || root.media.album(root.player)) : ""
        elide: Text.ElideRight
        color: root.subColor
        font.family: root.fontFamily
        font.pixelSize: Math.round(root.coverSize * 0.065)
    }

    HoverHandler { id: cardHover }
    MouseArea {
        id: cardMa
        anchors.fill: parent
        hoverEnabled: true                  // para el cursor de mano
        cursorShape: Qt.PointingHandCursor
        onClicked: root.clicked()
    }

    // Solo si lo que suena en Spotify es lo que muestra la tarjeta
    TrackActions {
        id: heart
        anchors.right: cover.right
        anchors.verticalCenter: artistText.verticalCenter
        bridge: root.bridge
        uri: root.bridge?.current?.uri ?? ""
        visible: usable && root.player?.identity === "Spotify"
        showQueue: false
        showPlaylist: false
        accent: root.vivid ?? root.textColor
        textColor: root.textColor
        size: 26
    }
}
