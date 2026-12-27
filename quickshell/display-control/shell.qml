// display-control: panel de pantallas (Super+P).
//
// Solo presenta y pide: toda la lógica (modos válidos, zoom recomendado,
// aplicar en vivo, reversión a los 15 s, perfiles) está en displayctl.py.
// El panel se dibuja en TODAS las pantallas para que la confirmación siempre
// se vea, aunque el cambio apague aquella en la que se abrió.
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

ShellRoot {
    id: root

    Theme { id: theme }

    readonly property string backend: Qt.resolvedUrl("displayctl.py").toString().replace("file://", "")

    // ── Estado (lo que dice el backend) ──────────────────────────────────────
    property var estado: null
    property string seleccion: ""   // id de la pantalla elegida en el diagrama
    property var borrador: ({})     // id → { w, h, hz, escala }: cambios sin aplicar
    property bool ocupado: false
    property string error: ""
    property int restante: 0        // > 0: esperando "¿Mantener?"

    readonly property var monitores: estado ? estado.monitores : []
    readonly property var monSel: monitores.find(m => m.id === seleccion) || null
    readonly property bool hayBorrador: Object.keys(borrador).length > 0
    readonly property bool puedeDisponer: !!estado && estado.hayExternas && estado.hayInterna

    readonly property var disposiciones: [
        { id: "extender",     nombre: "Extender",     icono: "view_column",  ayuda: "Un escritorio más grande" },
        { id: "espejo",       nombre: "Espejo",       icono: "content_copy", ayuda: "La externa duplica la laptop" },
        { id: "solo-interna", nombre: "Solo laptop",  icono: "laptop",       ayuda: "Apaga las externas" },
        { id: "solo-externa", nombre: "Solo externa", icono: "tv",           ayuda: "Apaga la pantalla de la laptop" },
    ]

    function nombreDe(m) { return m ? (m.titulo || m.nombre) : "" }

    // Resoluciones antiguas (640×480…) ocultas salvo que se pidan o estén en uso
    property bool verTodas: false
    onSeleccionChanged: verTodas = false

    function resolucionesVisibles(m) {
        if (!m) return []
        const v = valor(m)
        return m.resoluciones.filter(r => verTodas || r.comun || (r.w === v.w && r.h === v.h))
    }

    // Valor efectivo (borrador o actual) de la pantalla m
    function valor(m) {
        const b = borrador[m.id]
        return b ? b : { w: m.modo.w, h: m.modo.h, hz: m.modo.hz, escala: m.escala }
    }

    function resolucion(m, w, h) {
        return m.resoluciones.find(r => r.w === w && r.h === h) || null
    }

    function cambiar(m, campos) {
        const v = Object.assign({}, valor(m), campos)
        const nuevo = Object.assign({}, borrador)
        const igual = v.w === m.modo.w && v.h === m.modo.h
                      && Math.abs(v.hz - m.modo.hz) < 0.02 && Math.abs(v.escala - m.escala) < 0.01
        if (igual) delete nuevo[m.id]
        else nuevo[m.id] = v
        borrador = nuevo
    }

    function elegirResolucion(m, r) {
        // Otra resolución: su frecuencia más alta y su zoom recomendado
        const rec = r.escalas.find(e => e.recomendada) || r.escalas[0]
        cambiar(m, { w: r.w, h: r.h, hz: r.frecuencias[0], escala: rec.valor })
    }

    function hz(v) { return Math.abs(v - Math.round(v)) < 0.005 ? Math.round(v) : v.toFixed(2) }

    // ── Llamadas al backend ──────────────────────────────────────────────────
    property var _alTerminar: null

    Process {
        id: proc
        stdout: StdioCollector {
            onStreamFinished: {
                let r = null
                try { r = JSON.parse(text) } catch (e) { r = { ok: false, error: "respuesta inválida del backend" } }
                root.ocupado = false
                const cb = root._alTerminar
                root._alTerminar = null
                if (!r.ok) root.error = r.error || "error desconocido"
                if (cb) cb(r)
            }
        }
    }

    function llamar(args, alTerminar) {
        if (ocupado) return
        ocupado = true
        error = ""
        _alTerminar = alTerminar || null
        proc.command = ["python3", backend].concat(args)
        proc.running = true
    }

    function refrescar() {
        llamar(["estado"], r => {
            if (!r.ok) return
            estado = r
            if (!monitores.some(m => m.id === seleccion))
                seleccion = (monitores.find(m => !m.interna) || monitores[0] || {}).id || ""
            // Descarta borradores de pantallas que ya no están
            const vivos = {}
            for (const id in borrador)
                if (monitores.some(m => m.id === id)) vivos[id] = borrador[id]
            borrador = vivos
            if (r.pendiente && restante === 0) {
                restante = r.pendiente.restante
                cuenta.start()
            }
        })
    }

    function aplicar(disposicion) {
        const cambios = {}
        for (const id in borrador) {
            const v = borrador[id]
            cambios[id] = { modo: v.w + "x" + v.h + "@" + Number(v.hz).toFixed(2), escala: v.escala }
        }
        const pedido = { monitores: cambios }
        if (disposicion) pedido.disposicion = disposicion
        llamar(["aplicar", JSON.stringify(pedido)], r => {
            if (r.ok && !r.sinCambios) {
                borrador = ({})
                restante = r.segundos
                cuenta.start()
            }
            if (r.ok && r.sinCambios) borrador = ({})
            refrescoDiferido.restart()
        })
    }

    function mantener() {
        cuenta.stop()
        restante = 0
        llamar(["confirmar"], () => refrescar())
    }

    function revertir() {
        cuenta.stop()
        restante = 0
        llamar(["revertir"], () => refrescoDiferido.restart())
    }

    function cerrar() {
        // Con un cambio sin confirmar, cerrar = revertir (lo mismo que haría
        // el vigilante del backend, pero ya).
        if (restante > 0) {
            cuenta.stop()
            proc.command = ["python3", backend, "revertir"]
            proc.running = true
            salida.start()
        } else {
            Qt.quit()
        }
    }

    Timer {
        id: cuenta
        interval: 1000
        repeat: true
        onTriggered: {
            root.restante = Math.max(0, root.restante - 1)
            if (root.restante === 0) {
                stop()
                root.revertir()
            }
        }
    }

    // Hyprland tarda un instante en reportar el estado nuevo tras un cambio
    Timer { id: refrescoDiferido; interval: 700; onTriggered: root.refrescar() }
    Timer { id: salida; interval: 400; onTriggered: Qt.quit() }

    // Pantallas que se conectan o desconectan con el panel abierto
    Connections {
        target: Hyprland
        function onRawEvent(evento) {
            if (["monitoradded", "monitoraddedv2", "monitorremoved", "monitorremovedv2"].includes(evento.name))
                refrescoDiferido.restart()
        }
    }

    // Pantalla enfocada. Hyprland la informa un instante después de arrancar;
    // si no llegara, el teclado va a la primera pantalla (sinFoco).
    readonly property string pantallaEnfocada: Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    property bool sinFoco: false
    Timer { interval: 800; running: root.pantallaEnfocada === ""; onTriggered: root.sinFoco = true }

    Component.onCompleted: {
        Hyprland.refreshMonitors()
        refrescar()
    }

    // ── Piezas reutilizables ─────────────────────────────────────────────────
    component Icono: Text {
        font.family: theme.icons
        font.pixelSize: 22
        color: theme.text
    }

    component Etiqueta: Text {
        font.family: theme.font
        font.pixelSize: 13
        color: theme.textVariant
    }

    component Chip: Rectangle {
        id: chip
        property string texto: ""
        property string detalle: ""
        property bool activo: false
        property bool recomendado: false
        signal elegido()
        implicitWidth: fila.implicitWidth + 24
        implicitHeight: detalle ? 46 : 34
        radius: 10
        color: activo ? theme.primary : (zona.containsMouse ? theme.surfaceHighest : theme.surfaceHigh)
        border.width: recomendado && !activo ? 1 : 0
        border.color: theme.primary
        Behavior on color { ColorAnimation { duration: 120 } }
        ColumnLayout {
            id: fila
            anchors.centerIn: parent
            spacing: 0
            Text {
                Layout.alignment: Qt.AlignHCenter
                text: chip.texto + (chip.recomendado ? "  ★" : "")
                font.family: theme.font
                font.pixelSize: 14
                font.weight: Font.Medium
                color: chip.activo ? theme.textoPrimary : theme.text
            }
            Text {
                Layout.alignment: Qt.AlignHCenter
                visible: chip.detalle !== ""
                text: chip.detalle
                font.family: theme.font
                font.pixelSize: 11
                color: chip.activo ? theme.textoPrimary : theme.textVariant
            }
        }
        MouseArea {
            id: zona
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.elegido()
        }
    }

    component Boton: Rectangle {
        id: boton
        property string texto: ""
        property bool principal: false
        property bool habilitado: true
        signal pulsado()
        implicitWidth: t.implicitWidth + 36
        implicitHeight: 40
        radius: 20
        opacity: habilitado ? 1 : 0.4
        color: principal ? theme.primary : (zb.containsMouse ? theme.surfaceHighest : theme.surfaceHigh)
        Text {
            id: t
            anchors.centerIn: parent
            text: boton.texto
            font.family: theme.font
            font.pixelSize: 14
            font.weight: Font.Medium
            color: boton.principal ? theme.textoPrimary : theme.text
        }
        MouseArea {
            id: zb
            anchors.fill: parent
            hoverEnabled: true
            enabled: boton.habilitado
            cursorShape: Qt.PointingHandCursor
            onClicked: boton.pulsado()
        }
    }

    // ── Ventanas: una por pantalla ───────────────────────────────────────────
    Variants {
        model: Quickshell.screens

        PanelWindow {
            id: ventana
            required property var modelData
            screen: modelData

            // Solo una ventana puede pedir el teclado en exclusiva: la de la
            // pantalla enfocada (si dos lo piden, Hyprland se lo da a la última).
            readonly property bool enfocada: root.pantallaEnfocada !== ""
                                             ? root.pantallaEnfocada === modelData.name
                                             : (root.sinFoco && modelData === Quickshell.screens[0])

            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "display-control"
            WlrLayershell.keyboardFocus: enfocada ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            WlrLayershell.exclusiveZone: -1
            anchors { top: true; bottom: true; left: true; right: true }
            color: "transparent"

            Rectangle {
                anchors.fill: parent
                color: "#b3000000"
                opacity: 0
                NumberAnimation on opacity { to: 1; duration: 180; easing.type: Easing.OutCubic }
                MouseArea { anchors.fill: parent; onClicked: root.cerrar() }
            }

            Item {
                anchors.fill: parent
                focus: true
                Keys.onPressed: evento => {
                    if (evento.key === Qt.Key_Escape) {
                        root.restante > 0 ? root.revertir() : root.cerrar()
                    } else if (evento.key === Qt.Key_Return || evento.key === Qt.Key_Enter) {
                        if (root.restante > 0) root.mantener()
                        else if (root.hayBorrador) root.aplicar("")
                    } else if (root.restante === 0 && root.puedeDisponer
                               && evento.key >= Qt.Key_1 && evento.key <= Qt.Key_4) {
                        root.aplicar(root.disposiciones[evento.key - Qt.Key_1].id)
                    } else if (evento.key === Qt.Key_Tab && root.monitores.length > 1) {
                        const i = root.monitores.findIndex(m => m.id === root.seleccion)
                        root.seleccion = root.monitores[(i + 1) % root.monitores.length].id
                    } else {
                        return
                    }
                    evento.accepted = true
                }
            }

            // ── Tarjeta principal ────────────────────────────────────────────
            Rectangle {
                id: tarjeta
                anchors.centerIn: parent
                width: Math.min(parent.width - 48, 780)
                height: Math.min(parent.height - 48, contenido.implicitHeight + 48)
                radius: 24
                color: theme.surface
                border.width: 1
                border.color: theme.outline
                scale: 0.96
                opacity: 0
                NumberAnimation on opacity { to: 1; duration: 200; easing.type: Easing.OutCubic }
                NumberAnimation on scale { to: 1; duration: 220; easing.type: Easing.OutCubic }
                MouseArea { anchors.fill: parent }  // los clics no cierran el panel

                Flickable {
                    anchors.fill: parent
                    anchors.margins: 24
                    contentHeight: contenido.implicitHeight
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    ColumnLayout {
                        id: contenido
                        width: parent.width
                        spacing: 18

                        // Encabezado
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 12
                            Icono { text: "desktop_windows"; font.pixelSize: 28; color: theme.primary }
                            ColumnLayout {
                                spacing: 0
                                Text {
                                    text: "Pantallas"
                                    font.family: theme.font; font.pixelSize: 22; font.weight: Font.Bold
                                    color: theme.text
                                }
                                Etiqueta {
                                    text: !root.estado ? "Leyendo…"
                                          : root.monitores.length + (root.monitores.length === 1 ? " conectada" : " conectadas")
                                            + " · " + (root.disposiciones.find(d => d.id === root.estado.disposicion) || {}).nombre
                                }
                            }
                            Item { Layout.fillWidth: true }
                            Etiqueta { text: "Esc cerrar · Tab pantalla" + (root.puedeDisponer ? " · 1-4 modo" : "") }
                        }

                        // Modos rápidos
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Repeater {
                                model: root.disposiciones
                                Rectangle {
                                    required property var modelData
                                    required property int index
                                    readonly property bool actual: root.estado && root.estado.disposicion === modelData.id
                                    Layout.fillWidth: true
                                    implicitHeight: 92
                                    radius: 16
                                    opacity: root.puedeDisponer ? 1 : 0.35
                                    color: actual ? theme.primaryContainer : (zm.containsMouse ? theme.surfaceHighest : theme.surfaceContainer)
                                    border.width: actual ? 2 : 0
                                    border.color: theme.primary
                                    ColumnLayout {
                                        anchors.centerIn: parent
                                        spacing: 4
                                        Icono {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: modelData.icono
                                            font.pixelSize: 28
                                            color: actual ? theme.primary : theme.text
                                        }
                                        Text {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: modelData.nombre
                                            font.family: theme.font; font.pixelSize: 14; font.weight: Font.Medium
                                            color: theme.text
                                        }
                                        Etiqueta {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: (index + 1) + " · " + modelData.ayuda
                                            font.pixelSize: 11
                                        }
                                    }
                                    MouseArea {
                                        id: zm
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        enabled: root.puedeDisponer && !root.ocupado && root.restante === 0
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.aplicar(modelData.id)
                                    }
                                }
                            }
                        }
                        Etiqueta {
                            visible: !!root.estado && !root.puedeDisponer
                            text: "Conecta una pantalla externa para usar los modos."
                        }

                        // Diagrama de la disposición (tamaños lógicos a escala)
                        Rectangle {
                            id: diagrama
                            Layout.fillWidth: true
                            implicitHeight: 170
                            radius: 16
                            color: theme.surfaceContainer

                            readonly property var visibles: root.monitores.filter(m => m.activa && !m.espejoDe)
                            readonly property real minX: Math.min(...visibles.map(m => m.x), 0)
                            readonly property real minY: Math.min(...visibles.map(m => m.y), 0)
                            readonly property real anchoTotal: Math.max(...visibles.map(m => m.x + m.logico.w), 1) - minX
                            readonly property real altoTotal: Math.max(...visibles.map(m => m.y + m.logico.h), 1) - minY
                            readonly property var apagadas: root.monitores.filter(m => !m.activa || m.espejoDe)
                            readonly property real zonaAncho: width - 40 - (apagadas.length ? 150 : 0)
                            readonly property real factor: Math.min(zonaAncho / anchoTotal, (height - 40) / altoTotal)

                            Item {
                                x: 20 + (diagrama.zonaAncho - diagrama.anchoTotal * diagrama.factor) / 2
                                y: 20 + (diagrama.height - 40 - diagrama.altoTotal * diagrama.factor) / 2
                                Repeater {
                                    model: diagrama.visibles
                                    Rectangle {
                                        required property var modelData
                                        readonly property bool elegida: modelData.id === root.seleccion
                                        x: (modelData.x - diagrama.minX) * diagrama.factor + 3
                                        y: (modelData.y - diagrama.minY) * diagrama.factor + 3
                                        width: modelData.logico.w * diagrama.factor - 6
                                        height: modelData.logico.h * diagrama.factor - 6
                                        radius: 10
                                        color: elegida ? theme.primaryContainer : theme.surfaceHigh
                                        border.width: elegida ? 2 : 1
                                        border.color: elegida ? theme.primary : theme.outline
                                        ColumnLayout {
                                            anchors.centerIn: parent
                                            spacing: 2
                                            Icono {
                                                Layout.alignment: Qt.AlignHCenter
                                                text: modelData.interna ? "laptop" : "tv"
                                                color: elegida ? theme.primary : theme.textVariant
                                            }
                                            Text {
                                                Layout.alignment: Qt.AlignHCenter
                                                text: modelData.interna ? "Laptop" : root.nombreDe(modelData)
                                                font.family: theme.font; font.pixelSize: 12; font.weight: Font.Medium
                                                color: theme.text
                                            }
                                            Etiqueta {
                                                Layout.alignment: Qt.AlignHCenter
                                                text: modelData.nombre + " · " + modelData.logico.w + "×" + modelData.logico.h
                                                font.pixelSize: 11
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.seleccion = modelData.id
                                        }
                                    }
                                }
                            }

                            // Apagadas o en espejo: a un lado, también seleccionables
                            Column {
                                anchors { right: parent.right; rightMargin: 16; verticalCenter: parent.verticalCenter }
                                spacing: 8
                                Repeater {
                                    model: diagrama.apagadas
                                    Rectangle {
                                        required property var modelData
                                        readonly property bool elegida: modelData.id === root.seleccion
                                        width: 134; height: 52; radius: 10
                                        color: elegida ? theme.primaryContainer : "transparent"
                                        border.width: elegida ? 2 : 1
                                        border.color: elegida ? theme.primary : theme.outline
                                        RowLayout {
                                            anchors.centerIn: parent
                                            spacing: 6
                                            Icono { text: modelData.espejoDe ? "content_copy" : "power_settings_new"; font.pixelSize: 18; color: theme.textVariant }
                                            ColumnLayout {
                                                spacing: 0
                                                Text { text: modelData.nombre; font.family: theme.font; font.pixelSize: 12; color: theme.text }
                                                Etiqueta { text: modelData.espejoDe ? "espejo de " + modelData.espejoDe : "apagada"; font.pixelSize: 11 }
                                            }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.seleccion = modelData.id
                                        }
                                    }
                                }
                            }
                        }

                        // Ajustes de la pantalla elegida
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: !!root.monSel
                            spacing: 14

                            RowLayout {
                                spacing: 10
                                Text {
                                    text: root.nombreDe(root.monSel)
                                    font.family: theme.font; font.pixelSize: 17; font.weight: Font.Medium
                                    color: theme.text
                                    elide: Text.ElideRight
                                    Layout.maximumWidth: 460
                                }
                                Etiqueta {
                                    text: root.monSel ? root.monSel.nombre
                                          + (root.monSel.pulgadas ? " · " + root.monSel.pulgadas + "\"" : "")
                                          + (root.monSel.perfil === "automatico" ? " · configurada automáticamente" : "") : ""
                                }
                            }

                            Etiqueta {
                                visible: !!root.monSel && !root.monSel.activa
                                text: "Está apagada por el modo actual. Elige \"Extender\" o \"Espejo\" para encenderla."
                                color: theme.textVariant
                            }

                            // Resolución
                            ColumnLayout {
                                visible: !!root.monSel && root.monSel.activa
                                spacing: 8
                                Etiqueta { text: "Resolución" }
                                Flow {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: tarjeta.width - 48
                                    spacing: 8
                                    Repeater {
                                        model: root.resolucionesVisibles(root.monSel)
                                        Chip {
                                            required property var modelData
                                            readonly property var v: root.monSel ? root.valor(root.monSel) : ({})
                                            texto: modelData.w + "×" + modelData.h
                                            detalle: modelData.etiqueta
                                            activo: v.w === modelData.w && v.h === modelData.h
                                            recomendado: !!root.monSel && root.monSel.recomendado.modo.startsWith(modelData.w + "x" + modelData.h + "@")
                                            onElegido: root.elegirResolucion(root.monSel, modelData)
                                        }
                                    }
                                    Chip {
                                        readonly property int ocultas: root.monSel
                                            ? root.monSel.resoluciones.length - root.resolucionesVisibles(root.monSel).length : 0
                                        visible: root.verTodas || ocultas > 0
                                        texto: root.verTodas ? "Menos" : "Más…"
                                        detalle: root.verTodas ? "" : ocultas + " antiguas"
                                        onElegido: root.verTodas = !root.verTodas
                                    }
                                }
                            }

                            // Frecuencia
                            ColumnLayout {
                                visible: !!root.monSel && root.monSel.activa
                                spacing: 8
                                Etiqueta { text: "Frecuencia" }
                                Flow {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: tarjeta.width - 48
                                    spacing: 8
                                    Repeater {
                                        model: {
                                            if (!root.monSel) return []
                                            const v = root.valor(root.monSel)
                                            const r = root.resolucion(root.monSel, v.w, v.h)
                                            return r ? r.frecuencias : []
                                        }
                                        Chip {
                                            required property var modelData
                                            texto: root.hz(modelData) + " Hz"
                                            activo: Math.abs(root.valor(root.monSel).hz - modelData) < 0.02
                                            onElegido: root.cambiar(root.monSel, { hz: modelData })
                                        }
                                    }
                                }
                            }

                            // Zoom
                            ColumnLayout {
                                visible: !!root.monSel && root.monSel.activa
                                spacing: 8
                                Etiqueta { text: "Zoom  ·  más zoom = todo más grande (se muestra el espacio que queda)" }
                                Flow {
                                    Layout.fillWidth: true
                                    Layout.preferredWidth: tarjeta.width - 48
                                    spacing: 8
                                    Repeater {
                                        model: {
                                            if (!root.monSel) return []
                                            const v = root.valor(root.monSel)
                                            const r = root.resolucion(root.monSel, v.w, v.h)
                                            return r ? r.escalas : []
                                        }
                                        Chip {
                                            required property var modelData
                                            texto: modelData.valor + "×"
                                            detalle: modelData.logico
                                            recomendado: modelData.recomendada
                                            activo: Math.abs(root.valor(root.monSel).escala - modelData.valor) < 0.01
                                            onElegido: root.cambiar(root.monSel, { escala: modelData.valor })
                                        }
                                    }
                                }
                            }
                        }

                        // Pie
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            Text {
                                Layout.fillWidth: true
                                text: root.error ? "⚠ " + root.error
                                      : root.hayBorrador ? "Cambios sin aplicar. ★ = recomendado para esta pantalla."
                                      : "★ = recomendado para esta pantalla."
                                wrapMode: Text.WordWrap
                                font.family: theme.font; font.pixelSize: 13
                                color: root.error ? theme.error : theme.textVariant
                            }
                            Boton {
                                texto: "Deshacer"
                                visible: root.hayBorrador
                                onPulsado: root.borrador = ({})
                            }
                            Boton {
                                texto: root.ocupado ? "Aplicando…" : "Aplicar"
                                principal: true
                                habilitado: root.hayBorrador && !root.ocupado && root.restante === 0
                                onPulsado: root.aplicar("")
                            }
                        }
                    }
                }
            }

            // ── Confirmación con cuenta regresiva ────────────────────────────
            Rectangle {
                anchors.fill: parent
                visible: root.restante > 0
                color: "#99000000"
                MouseArea { anchors.fill: parent }

                Rectangle {
                    anchors.centerIn: parent
                    width: 420
                    height: col.implicitHeight + 48
                    radius: 24
                    color: theme.surface
                    border.width: 2
                    border.color: theme.primary

                    ColumnLayout {
                        id: col
                        anchors.centerIn: parent
                        width: parent.width - 48
                        spacing: 14
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: "¿Mantener esta configuración?"
                            font.family: theme.font; font.pixelSize: 19; font.weight: Font.Bold
                            color: theme.text
                        }
                        Text {
                            Layout.alignment: Qt.AlignHCenter
                            text: root.restante
                            font.family: theme.font; font.pixelSize: 56; font.weight: Font.Bold
                            color: theme.primary
                        }
                        Etiqueta {
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            wrapMode: Text.WordWrap
                            text: "Si no respondes, se vuelve a la anterior. Enter mantiene, Esc revierte."
                        }
                        RowLayout {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 12
                            Boton { texto: "Revertir"; onPulsado: root.revertir() }
                            Boton { texto: "Mantener"; principal: true; onPulsado: root.mantener() }
                        }
                    }
                }
            }
        }
    }
}
