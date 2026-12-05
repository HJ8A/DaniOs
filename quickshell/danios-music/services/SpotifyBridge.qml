// Puente con Spotify vía la extensión de Spicetify (spicetify/danios-bridge.js).
// DaniOS Music es el servidor WebSocket (solo 127.0.0.1); la extensión, dentro
// de Spotify, se conecta y envía la cola y la biblioteca, y recibe órdenes.
// MPRIS sigue usándose para lo básico (play/pausa, metadatos, posición).
import QtQuick
import QtWebSockets

Item {
    id: root

    property int port: 47321

    // Estado
    readonly property bool connected: client !== null
    property var  apis: ({})
    property var  current: null
    property var  queueNext: []
    property var  playlists: []
    property var  tracks: ({ uri: "", items: [] })
    property string lastError: ""

    // Búsqueda: cada petición lleva un número; solo vale la respuesta de la
    // última (si se escribe rápido, una respuesta lenta no pisa a otra nueva)
    property int    searchSeq: 0
    property bool   searching: false
    property var    results: ({ query: "", tracks: [], artists: [], albums: [], playlists: [] })

    property var client: null

    function sendCmd(obj) {
        if (client)
            client.sendTextMessage(JSON.stringify(obj))
    }

    function refreshQueue() { sendCmd({ cmd: "getQueue" }) }
    function loadPlaylists() { sendCmd({ cmd: "getPlaylists" }) }
    function loadTracks(uri) {
        tracks = { uri: uri, items: [], loading: true }
        sendCmd({ cmd: "getTracks", uri: uri })
    }
    function play(uri, context) { sendCmd({ cmd: "play", uri: uri, context: context || "" }) }
    function skipTo(track) { sendCmd({ cmd: "skipTo", uri: track.uri, uid: track.uid }) }

    // Avisos breves para la interfaz (Toast en shell.qml)
    signal notice(string text, string icon)

    // ── Cola: añadir / quitar ────────────────────────────────────────────────
    // `pendingQueue`: añadidas que aún no llegaron en la cola (el "−" sale al
    // instante y un segundo clic ya no la duplica)
    property var pendingQueue: ({})
    function isQueued(uri) {
        return pendingQueue[uri] === true || queueNext.some(t => t.uri === uri && t.queued)
    }
    function queueAdd(uri) {
        if (!client)
            return
        pendingQueue = Object.assign({}, pendingQueue, { [uri]: true })
        sendCmd({ cmd: "queueAdd", uri: uri })
        notice("Añadida a la cola", "queue_music")
    }
    // uid: la fila concreta de la cola; sin uid, la primera añadida a mano
    function queueRemove(uri, uid) {
        if (!client)
            return
        const i = queueNext.findIndex(t => uid ? t.uid === uid : (t.uri === uri && t.queued))
        if (i >= 0)                      // optimista: desaparece ya de la lista
            queueNext = queueNext.slice(0, i).concat(queueNext.slice(i + 1))
        const p = Object.assign({}, pendingQueue)
        delete p[uri]
        pendingQueue = p
        sendCmd({ cmd: "queueRemove", uri: uri, uid: uid || "" })
        notice("Quitada de la cola", "playlist_remove")
    }

    // ── Me gusta ─────────────────────────────────────────────────────────────
    // uri → true/false. Se rellena al llegar la cola, las canciones de una
    // playlist o resultados de búsqueda (una sola petición por lista).
    property var liked: ({})
    function isLiked(uri) { return liked[uri] === true }
    function mergeLiked(map) {
        const next = Object.assign({}, liked)
        for (const k in map)
            next[k] = map[k]
        liked = next
    }
    function checkLiked(uris) {
        const list = (uris || []).filter(u => typeof u === "string" && u.startsWith("spotify:track:"))
        if (list.length)
            sendCmd({ cmd: "checkLiked", uris: list })
    }
    // Cambio optimista (el corazón responde al instante); la extensión
    // confirma el estado real y, si falla, se vuelve a preguntar
    function setLiked(uri, on) {
        if (!client)
            return
        mergeLiked({ [uri]: on })
        sendCmd({ cmd: "setLiked", uri: uri, on: on })
        notice(on ? "Guardada en Tus me gusta" : "Quitada de Tus me gusta", on ? "favorite" : "heart_minus")
    }

    // ── Añadir a una playlist ────────────────────────────────────────────────
    function addToPlaylist(playlist, uri) {
        sendCmd({ cmd: "addToPlaylist", playlist: playlist.uri, name: playlist.name, uri: uri })
    }

    // Letras de Spotify para una canción: { uri, synced, lines: [{t (ms), text}], error }
    property var lyrics: ({ uri: "", synced: false, lines: [], error: "" })
    function getLyrics(uri) { sendCmd({ cmd: "getLyrics", uri: uri }) }
    // Si se busca sin conexión (p. ej. justo al abrir, antes de que la
    // extensión se reconecte), la búsqueda se envía al conectar
    property string pendingQuery: ""
    onConnectedChanged: if (connected && pendingQuery) search(pendingQuery)

    function search(query) {
        if (!client) {
            pendingQuery = query
            searching = query.trim() !== ""
            return
        }
        pendingQuery = ""
        searchSeq += 1
        if (!query.trim()) {
            searching = false
            results = { query: "", tracks: [], artists: [], albums: [], playlists: [] }
            return
        }
        searching = true
        sendCmd({ cmd: "search", query: query.trim(), id: searchSeq })
    }

    function handle(message) {
        let msg
        try { msg = JSON.parse(message) } catch (e) { return }
        switch (msg.type) {
        case "hello":
            apis = msg.apis || {}
            console.info("danios-music: puente conectado, APIs:", JSON.stringify(apis))
            break
        case "queue":
            current = msg.current
            queueNext = msg.next || []
            pendingQueue = {}
            checkLiked([current?.uri].concat(queueNext.map(t => t.uri)))
            break
        case "playlists":
            playlists = msg.items || []
            break
        case "tracks":
            tracks = { uri: msg.uri, items: msg.items || [], loading: false }
            if (msg.uri === "spotify:collection:tracks") {        // todas tienen Me gusta
                const all = {}
                for (const t of tracks.items)
                    all[t.uri] = true
                mergeLiked(all)
            } else {
                checkLiked(tracks.items.map(t => t.uri))
            }
            break
        case "search":
            if (msg.id !== searchSeq)          // respuesta vieja
                break
            searching = false
            results = { query: msg.query, via: msg.via, tracks: msg.tracks || [], artists: msg.artists || [],
                        albums: msg.albums || [], playlists: msg.playlists || [] }
            checkLiked(results.tracks.map(t => t.uri))
            break
        case "liked":
            mergeLiked(msg.map || {})
            break
        case "libraryChanged":           // Me gusta desde Spotify u otro dispositivo
            checkLiked(Object.keys(liked))
            break
        case "added":
            notice(msg.dup ? "Ya estaba en " + msg.name : "Añadida a " + msg.name, msg.dup ? "info" : "playlist_add_check")
            if (!msg.dup) {
                // el número de canciones de esa playlist cambió
                loadPlaylists()
                if (tracks.uri === msg.playlist)
                    loadTracks(msg.playlist)
            }
            break
        case "lyrics":
            lyrics = { uri: msg.uri, synced: !!msg.synced, source: msg.source, lines: msg.lines || [], error: msg.error || "" }
            break
        case "error":
            searching = false
            lastError = msg.what + ": " + msg.message
            console.warn("danios-music: puente:", lastError)
            if (msg.what === "setLiked") {
                checkLiked([msg.uri])            // deshacer el cambio optimista
                notice("No se pudo cambiar Me gusta", "error")
            } else if (msg.what === "addToPlaylist") {
                notice("No se pudo añadir a la playlist", "error")
            } else if (msg.what === "queueAdd") {
                pendingQueue = {}
                notice("No se pudo añadir a la cola", "error")
            } else if (msg.what === "queueRemove") {
                refreshQueue()                   // deshacer el cambio optimista
                notice("No se pudo quitar de la cola", "error")
            }
            break
        }
    }

    WebSocketServer {
        id: server
        host: "127.0.0.1"
        port: root.port
        listen: true
        accept: true

        onClientConnected: socket => {
            // Una sola extensión a la vez: la nueva reemplaza a la anterior
            if (root.client && root.client !== socket)
                root.client.active = false
            root.client = socket
            socket.onTextMessageReceived.connect(root.handle)
            socket.onStatusChanged.connect(() => {
                if ((socket.status === WebSocket.Closed || socket.status === WebSocket.Error) && root.client === socket) {
                    root.client = null
                    root.current = null
                    root.queueNext = []
                    root.liked = {}
                }
            })
        }
        onErrorStringChanged: () => {
            if (server.errorString)
                console.warn("danios-music: servidor del puente:", server.errorString)
        }
    }

    // Si el puerto está ocupado (otra instancia que aún no terminó de
    // cerrarse), reintentar cada 5 s en vez de quedarse sin puente
    Timer {
        interval: 5000
        repeat: true
        running: !root.connected && server.errorString !== ""     // nunca con una extensión conectada
        onTriggered: {
            server.listen = false
            server.listen = true
        }
    }
}
