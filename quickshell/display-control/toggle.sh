#!/bin/sh
# Abre o cierra el panel de pantallas (Super+P). Patrón anclado: sin ^ también
# coincidiría con la shell que ejecuta este comando.
pkill -f '^qs -n -c display-control' || exec qs -n -c display-control
