// Reproductores de música (MPRIS) y volumen de la aplicación (PipeWire).
//
// - `players`: reproductores con canción. Se ignoran los vacíos (Spotify
//   publica además un `chromium.instance<pid>` sin datos).
// - `active`: el elegido a mano (cycle()) → el que suena (preferido primero)
//   → el preferido → el primero.
// - Volumen: el de los streams de PipeWire de esa aplicación (como en el
//   mezclador), emparejados por nombre; el volumen MPRIS de los navegadores no
//   funciona. Si no hay stream, se usa el MPRIS si el reproductor lo admite.
import QtQuick
import Quickshell
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import Quickshell.Io

Item {
    id: root

    property string preferred: ""       // identidad preferida ("Spotify", "Brave"…)
    property MprisPlayer manual: null

    // Plataformas permitidas (identidad MPRIS, sin distinguir mayúsculas).
    // Vacía = todas. DaniOS Music la usa para quedarse con Spotify y YouTube
    // Music y dejar fuera los navegadores.
    property var allowed: []
    function isAllowed(p) {
        if (!allowed || allowed.length === 0)
            return true
        const id = (p.identity || "").toLowerCase()
        return allowed.some(a => String(a).toLowerCase() === id)
    }

    // Con canción, o con los datos vacíos de Spotify (ver "Datos vacíos" abajo:
    // tiene id de pista y no está detenido)
    readonly property var players: Mpris.players.values.filter(p => isAllowed(p)
        && ((p.trackTitle ?? "") !== "" || (trackId(p) !== "" && p.playbackState !== MprisPlaybackState.Stopped)))

    readonly property MprisPlayer active: {
        const list = players
        if (manual && list.includes(manual))
            return manual
        const pref = p => preferred !== "" && p.identity.toLowerCase() === preferred.toLowerCase()
        return list.find(p => p.isPlaying && pref(p))
            ?? list.find(p => p.isPlaying)
            ?? list.find(pref)
            ?? list[0]
            ?? null
    }

    readonly property bool playing: active ? active.isPlaying : false

    // Color vivo de la portada actual (lo calcula la tarjeta al cargar la
    // portada); transparente si aún no hay.
    property color artColor: "transparent"
    onActiveChanged: artColor = "transparent"

    function cycle() {
        const list = players
        if (list.length < 2)
            return
        manual = list[(list.indexOf(active) + 1) % list.length]
    }

    // ── Datos vacíos de Spotify ──────────────────────────────────────────────
    // Con algunas canciones Spotify reproduce otra edición de la misma canción
    // ("relinking": otro id de pista). Al cambiar de canción manda por MPRIS los
    // datos buenos y, 0,1 s después, un segundo aviso con ese otro id y TODO
    // vacío, que nunca corrige (medido 2026-12-04, Spotify 1.3.8). Quien
    // escucha los avisos (Quickshell, también la barra de Caelestia) se queda
    // sin título. Leídos en el momento (playerctl) los datos sí están: se piden
    // así, reintentando cada segundo hasta que llegan.
    // Los componentes leen siempre con title(p), artist(p), album(p),
    // length(p) y artUrl(p).
    function trackId(p) { return p ? String(p.metadata["mpris:trackid"] ?? "") : "" }
    property var fix: ({ bus: "", id: "", title: "", artist: "", album: "", artUrl: "", length: 0 })
    function fixed(p) {
        return !!p && (p.trackTitle ?? "") === "" && fix.title !== "" && fix.bus === p.dbusName && fix.id === trackId(p)
    }
    function title(p) { return !p ? "" : fixed(p) ? fix.title : (p.trackTitle ?? "") }
    function artist(p) { return !p ? "" : fixed(p) ? fix.artist : (p.trackArtist ?? "") }
    function album(p) { return !p ? "" : fixed(p) ? fix.album : (p.trackAlbum ?? "") }
    function length(p) { return !p ? 0 : fixed(p) ? fix.length : (p.lengthSupported ? p.length : 0) }

    // El reproductor activo con datos vacíos (y la pista concreta)
    readonly property string brokenKey: active && (active.trackTitle ?? "") === "" && trackId(active) !== ""
                                        ? active.dbusName + "|" + trackId(active) : ""
    property int fixTries: 0
    onBrokenKeyChanged: {
        fixTries = 0
        if (brokenKey !== "")
            fixProc.running = true
    }
    Process {
        id: fixProc
        readonly property string bus: root.brokenKey.split("|")[0]
        command: ["playerctl", "-p", bus.replace("org.mpris.MediaPlayer2.", ""), "metadata", "--format",
                  "{{mpris:trackid}}\u001f{{xesam:title}}\u001f{{xesam:artist}}\u001f{{xesam:album}}\u001f{{mpris:artUrl}}\u001f{{mpris:length}}"]
        stdout: StdioCollector {
            onStreamFinished: {
                const f = text.trim().split("\u001f")
                const key = root.brokenKey
                if (key === "" || f.length < 6)
                    return
                if (f[1] !== "" && key === fixProc.bus + "|" + f[0]) {
                    root.fix = { bus: fixProc.bus, id: f[0], title: f[1], artist: f[2], album: f[3],
                                 artUrl: f[4], length: (Number(f[5]) || 0) / 1e6 }
                    console.info("media: datos vacíos de", fixProc.bus, "→ recuperados:", f[1], "(intento", root.fixTries + 1 + ")")
                }
                else if (++root.fixTries < 10)
                    fixRetry.restart()
            }
        }
    }
    Timer {
        id: fixRetry
        interval: 1000
        onTriggered: if (root.brokenKey !== "") fixProc.running = true
    }

    function artUrl(p) {
        if (!p)
            return ""
        if (fixed(p) && fix.artUrl)
            return fix.artUrl
        if (p.trackArtUrl)
            return p.trackArtUrl
        // YouTube en el navegador a veces no manda portada: miniatura del video
        const url = p.metadata["xesam:url"] ?? ""
        const id = url.match(/youtube\.com\/watch.*[?&]v=([\w-]{11})/)?.[1]
        return id ? "https://img.youtube.com/vi/" + id + "/hqdefault.jpg" : ""
    }

    // ── Volumen de la aplicación ─────────────────────────────────────────────
    function matches(node, player) {
        const id = (player.identity || "").toLowerCase()
        const entry = (player.desktopEntry || "").toLowerCase()
        const app = (node.properties["application.name"] || "").toLowerCase()
        const bin = (node.properties["application.process.binary"] || "").toLowerCase()
        if (!id && !entry)
            return false
        return (app !== "" && (app === id || id.includes(app) || app.includes(id)))
            || (bin !== "" && (bin === entry || bin === id))
    }

    readonly property var streams: active
        ? Pipewire.nodes.values.filter(n => n.isStream && n.audio && !n.isSink && matches(n, active))
        : []

    PwObjectTracker {
        objects: root.streams
    }

    readonly property bool volumeSupported: streams.length > 0 || (active?.volumeSupported ?? false)
    readonly property real volume: streams.length > 0 ? (streams[0].audio?.volume ?? 1)
                                 : active?.volumeSupported ? active.volume : 1
    readonly property bool muted: streams.length > 0 && (streams[0].audio?.muted ?? false)

    function setVolume(v) {
        v = Math.max(0, Math.min(1, v))
        if (streams.length > 0) {
            for (const s of streams)
                if (s.audio) {
                    s.audio.volume = v
                    if (v > 0 && s.audio.muted)
                        s.audio.muted = false
                }
        } else if (active?.volumeSupported) {
            active.volume = v
        }
    }

    function toggleMute() {
        for (const s of streams)
            if (s.audio)
                s.audio.muted = !muted
    }
}
