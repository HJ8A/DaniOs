// Aviso breve (cápsula de vidrio con icono): "Añadida a la cola", "Guardada
// en Tus me gusta", "Añadida a Full Ambiente"… Uno a la vez; el nuevo
// reemplaza al anterior y reinicia el tiempo.
import QtQuick

Glass {
    id: root

    property color  accent: "white"
    property color  textColor: "white"
    property string fontFamily: "Rubik"

    property string text: ""
    property string icon: "check"

    function show(t, i) {
        text = t
        icon = i || "check"
        shown = true
        hideTimer.restart()
    }

    property bool shown: false
    visible: opacity > 0
    opacity: shown ? 1 : 0
    // Solo opacidad: moverlo con un transform desfasaría el trozo de fondo que
    // desenfoca Glass (su región se calcula con x/y, no con transformaciones)
    Behavior on opacity { NumberAnimation { duration: 200 } }

    height: 40
    width: row.implicitWidth + 32
    radius: height / 2
    tint: Qt.rgba(1, 1, 1, 0.1)
    borderColor: Qt.alpha(root.accent, 0.45)

    Row {
        id: row
        anchors.centerIn: parent
        spacing: 8
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.icon
            font.family: "Material Symbols Rounded"
            font.pixelSize: 19
            font.variableAxes: { "FILL": 1 }
            color: root.icon === "error" ? "#ff8a80" : root.accent
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: root.text
            color: root.textColor
            font.family: root.fontFamily
            font.pixelSize: 13
        }
    }

    Timer {
        id: hideTimer
        interval: 2200
        onTriggered: root.shown = false
    }
}
