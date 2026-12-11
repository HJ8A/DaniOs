#!/usr/bin/env bash
# Arranca Spotify con Spicetify garantizado.
#
# spotify-launcher se actualiza solo al arrancar y cada actualización
# reemplaza los archivos de Spotify, lo que borra Spicetify y con él la
# extensión danios-bridge (sin ella DaniOS Music pierde el corazón, la cola
# y las playlists). Aquí se separa la actualización del arranque:
#   1. actualizar sin abrir Spotify (--no-exec);
#   2. si falta la extensión, reaplicar Spicetify (-n: no reinicia nada);
#   3. abrir Spotify sin volver a buscar actualizaciones.
# Los argumentos (p. ej. una URI spotify:) pasan tal cual a Spotify.

set -u

apps="$HOME/.local/share/spotify-launcher/install/usr/share/spotify/Apps"
log="${XDG_CACHE_HOME:-$HOME/.cache}/danios-music/spotify-start.log"
mkdir -p "$(dirname "$log")"

# El instalador oficial deja spicetify en ~/.spicetify, que solo está en el
# PATH de la terminal (no en el de Hyprland ni Quickshell).
spicetify=$(command -v spicetify || echo "$HOME/.spicetify/spicetify")

spotify-launcher --no-exec >>"$log" 2>&1 || echo "$(date -Is) aviso: falló la actualización; sigo con la versión instalada" >>"$log"

if ! grep -qs danios-bridge "$apps/xpui/index.html"; then
    echo "$(date -Is) Spicetify no está aplicado (¿Spotify se actualizó?); reaplicando" >>"$log"
    "$spicetify" backup apply -n >>"$log" 2>&1 || echo "$(date -Is) error: spicetify backup apply falló" >>"$log"
fi

exec spotify-launcher --skip-update "$@"
