// Colores del esquema activo de Caelestia (~/.local/state/caelestia/scheme.json).
// Se recarga sola si el esquema cambia con el panel abierto.
import QtQuick
import Quickshell
import Quickshell.Io

QtObject {
    id: theme

    property color primary:            "#c2c1ff"
    property color textoPrimary:        "#2a2960"
    property color primaryContainer:   "#414178"
    property color surface:            "#131317"
    property color surfaceContainer:   "#1f1f23"
    property color surfaceHigh:        "#2a292e"
    property color surfaceHighest:     "#35343a"
    property color text:               "#e5e1e7"
    property color textVariant:        "#c8c5d1"
    property color outline:            "#47464f"
    property color error:              "#ffb4ab"

    readonly property string font: "Rubik"
    readonly property string icons: "Material Symbols Rounded"

    function hex(value, fallback) {
        return (value && value.length >= 6) ? "#" + value.slice(-6) : fallback
    }

    property FileView file: FileView {
        path: Quickshell.env("HOME") + "/.local/state/caelestia/scheme.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const c = JSON.parse(text()).colours || {}
                theme.primary          = theme.hex(c.primary, theme.primary)
                theme.textoPrimary     = theme.hex(c.onPrimary, theme.textoPrimary)
                theme.primaryContainer = theme.hex(c.primaryContainer, theme.primaryContainer)
                theme.surface          = theme.hex(c.surface, theme.surface)
                theme.surfaceContainer = theme.hex(c.surfaceContainer, theme.surfaceContainer)
                theme.surfaceHigh      = theme.hex(c.surfaceContainerHigh, theme.surfaceHigh)
                theme.surfaceHighest   = theme.hex(c.surfaceContainerHighest, theme.surfaceHighest)
                theme.text             = theme.hex(c.onSurface, theme.text)
                theme.textVariant      = theme.hex(c.onSurfaceVariant, theme.textVariant)
                theme.outline          = theme.hex(c.outlineVariant, theme.outline)
                theme.error            = theme.hex(c.error, theme.error)
            } catch (e) {
                console.warn("display-control: no se pudo leer scheme.json:", e)
            }
        }
    }
}
