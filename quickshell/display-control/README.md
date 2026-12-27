# display-control — panel de pantallas (Super+P)

Modos rápidos (extender, espejo, solo laptop, solo externa) y resolución,
frecuencia y zoom de cada pantalla, aplicados en vivo con confirmación.
Funciona con cualquier pantalla: la reconoce por su EDID, no por el puerto.

## Piezas

| Archivo | Qué hace |
|---|---|
| `displayctl.py` | Backend y única pieza que habla con Hyprland (`hyprctl eval` con `hl.monitor`). Sin dependencias. |
| `shell.qml`, `Theme.qml` | Panel de Quickshell. Solo presenta y pide; colores del esquema de Caelestia. |
| `toggle.sh` | Abre o cierra el panel (`qs -n`: una sola instancia). |
| `~/.config/display-control/perfiles.json` | Perfiles confirmados: modo y zoom por pantalla, y disposición por combinación de externas. |
| `~/.config/caelestia/monitores.lua` | **Generado.** Reglas de arranque y ganchos de Hyprland. Lo carga `hypr-user.lua`. |
| `~/.local/state/display-control/` | Cambio pendiente de confirmar y lock. |

## Comportamiento

- **Confirmación:** cada cambio arranca un vigilante independiente que revierte a
  los 15 s si no se confirma, aunque el panel se cierre o la pantalla quede negra.
  Después de aplicar se verifica el resultado real; si no coincide, se revierte al momento.
- **Pantalla nueva:** al conectarla recibe la resolución preferida de su EDID a la
  frecuencia más alta, y un zoom según su tamaño (laptop ~125 ppp lógicos, monitor
  <34" ~100, TV o proyector: 1080 lógicos de alto). Se avisa con una notificación
  y queda como perfil "automático".
- **Nunca todo apagado:** si no queda ninguna pantalla real encendida (por ejemplo
  "solo externa" y se desconecta la TV), se enciende la laptop.
- **Disposiciones** (espejo, apagar una) no se escriben en `monitores.lua`: se
  aplican al conectar, al iniciar y tras cada recarga, y solo si esas pantallas
  están presentes. Un arranque sin la TV nunca deja la laptop apagada.

## Particularidades de Hyprland 0.57 (aprendidas probando)

- Una regla `hl.monitor` nueva **no deshace** un apagado ni un espejo anteriores:
  hay que poner `disabled = false` y `mirror = ""` explícitamente.
- `mirrorOf` en `hyprctl monitors -j` es el **id** del monitor (`"0"`), no el conector.
- Con todo apagado aparece una pantalla virtual `FALLBACK`; no cuenta como real.
- Reescribir un archivo que carga la config provoca una **recarga automática**,
  que borra lo aplicado en vivo. Por eso `monitores.lua` solo se reescribe si
  cambia, y la disposición se reaplica en `config.reloaded`.

## Uso desde la terminal

```sh
displayctl.py estado                     # JSON: pantallas, modos, zooms válidos, recomendados
displayctl.py aplicar '{"disposicion":"espejo"}'
displayctl.py aplicar '{"monitores":{"<descripción EDID>":{"modo":"1920x1080@119.88","escala":1}}}'
displayctl.py confirmar | revertir
```

## Pendiente (siguientes fases)

Posición arrastrando, rotación, VRR/HDR, salida de audio HDMI, mover
workspaces entre pantallas y perfiles con nombre.
