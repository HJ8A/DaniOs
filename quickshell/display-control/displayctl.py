#!/usr/bin/env python3
"""display-control: backend del panel de pantallas (Super+P).

Única pieza que habla con Hyprland. El panel (shell.qml) y los eventos de
conexión (monitores.lua) la llaman; no guarda estado propio fuera de:

  ~/.config/display-control/perfiles.json   perfiles confirmados (fuente de verdad)
  ~/.config/caelestia/monitores.lua          reglas para el arranque (GENERADO)
  ~/.local/state/display-control/            cambio pendiente de confirmar + lock

Las pantallas se reconocen por su descripción EDID (fabricante, modelo,
serie), no por el conector: la misma TV se recuerda aunque cambie de puerto o
de GPU. Una pantalla nueva recibe modo y zoom calculados (ver recomendar()).

Órdenes:
  estado                  JSON con pantallas, modos, zooms válidos y disposición
  aplicar '<json>'        aplica en vivo y arma la reversión automática (15 s)
  confirmar               mantiene lo aplicado y lo guarda como perfil
  revertir                vuelve a lo anterior al último 'aplicar'
  conectado [--inicio]    lo llama Hyprland al conectar/desconectar pantallas
  vigilar <token>         (interno) proceso que revierte si no se confirmó
"""
from __future__ import annotations

import fcntl
import json
import math
import os
import re
import subprocess
import sys
import time
import uuid
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path

HOME = Path.home()
CONF_DIR = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "display-control"
STATE_DIR = Path(os.environ.get("XDG_STATE_HOME", HOME / ".local/state")) / "display-control"
PERFILES = CONF_DIR / "perfiles.json"
PENDIENTE = STATE_DIR / "pendiente.json"
LOCK = STATE_DIR / "lock"
LUA_OUT = Path(os.environ.get("XDG_CONFIG_HOME", HOME / ".config")) / "caelestia" / "monitores.lua"

SEGUNDOS_CONFIRMAR = 15
DISPOSICIONES = ("extender", "espejo", "solo-interna", "solo-externa")
INTERNAS = re.compile(r"^(eDP|LVDS|DSI)-")

ETIQUETAS = {
    (7680, 4320): "8K", (5120, 2880): "5K", (4096, 2160): "4K DCI", (3840, 2160): "4K UHD",
    (3440, 1440): "UWQHD", (2560, 1600): "WQXGA", (2560, 1440): "QHD", (2560, 1080): "UW-FHD",
    (1920, 1200): "WUXGA", (1920, 1080): "Full HD", (1680, 1050): "WSXGA+", (1600, 900): "HD+",
    (1366, 768): "WXGA", (1280, 720): "HD",
}


class Error(Exception):
    """Fallo esperado: se informa al panel como {"ok": false, "error": ...}."""


# ── Modelo ────────────────────────────────────────────────────────────────────

@dataclass(frozen=True)
class Modo:
    w: int
    h: int
    hz: float

    @classmethod
    def parse(cls, texto: str) -> "Modo":
        m = re.fullmatch(r"\s*(\d+)x(\d+)@([\d.]+)(?:Hz)?\s*", texto)
        if not m:
            raise Error(f"modo inválido: {texto!r}")
        return cls(int(m[1]), int(m[2]), float(m[3]))

    def __str__(self) -> str:
        return f"{self.w}x{self.h}@{self.hz:.2f}"


@dataclass
class Monitor:
    nombre: str          # conector: eDP-1, HDMI-A-2…
    desc: str            # descripción EDID: identidad estable
    activa: bool
    modo: Modo
    escala: float
    x: int
    y: int
    transform: int
    espejo_de: str | None
    modos: list[Modo]
    fisico_mm: tuple[int, int]
    fabricante: str = ""
    modelo: str = ""
    clave: str = ""      # selector para hl.monitor (desc:… o el conector)

    @property
    def interna(self) -> bool:
        return bool(INTERNAS.match(self.nombre))

    @property
    def titulo(self) -> str:
        """Nombre legible: "Pantalla de la laptop", "Hisense 52″", "Dell U2723QE"…"""
        if self.interna:
            return "Pantalla de la laptop"
        marca = re.split(r"[\s,]+", self.fabricante.strip())[0] if self.fabricante.strip() else ""
        modelo = self.modelo.strip()
        if modelo.lower() == marca.lower() or re.fullmatch(r"0x[0-9a-fA-F]+", modelo):
            modelo = ""
        pulgadas = diagonal_pulgadas(self)
        partes = [marca.capitalize() if marca.isupper() else marca, modelo]
        if not modelo and pulgadas:
            partes.append(f"{pulgadas:.0f}″")
        return " ".join(p for p in partes if p) or self.desc or self.nombre

    @property
    def id(self) -> str:
        """Clave de perfil: la identidad de la pantalla, no el puerto."""
        return self.desc or self.nombre

    def logico(self, modo: Modo | None = None, escala: float | None = None) -> tuple[int, int]:
        modo, escala = modo or self.modo, escala or self.escala
        w, h = (modo.h, modo.w) if self.transform % 2 else (modo.w, modo.h)
        return round(w / escala), round(h / escala)


def hyprctl(*args: str) -> str:
    r = subprocess.run(["hyprctl", *args], capture_output=True, text=True, timeout=10)
    if r.returncode != 0:
        raise Error(f"hyprctl {' '.join(args[:1])}: {r.stderr.strip() or r.stdout.strip()}")
    return r.stdout


def leer_monitores() -> list[Monitor]:
    datos = json.loads(hyprctl("-j", "monitors", "all"))
    # mirrorOf viene como id de monitor ("0"), no como conector
    nombre_por_id = {str(d["id"]): d["name"] for d in datos}
    mons = []
    for d in datos:
        # FALLBACK: pantalla virtual de emergencia de Hyprland cuando no queda
        # ninguna real encendida. No es una pantalla del usuario.
        if d["name"] == "FALLBACK" or d["name"].startswith("HEADLESS-"):
            continue
        modos = []
        for t in d.get("availableModes", []):
            try:
                modos.append(Modo.parse(t))
            except Error:
                pass
        mons.append(Monitor(
            nombre=d["name"],
            desc=(d.get("description") or "").strip(),
            activa=not d.get("disabled", False),
            modo=Modo(d["width"], d["height"], round(d["refreshRate"], 2)),
            escala=round(float(d["scale"]), 4),
            x=d["x"], y=d["y"],
            transform=int(d.get("transform", 0)),
            espejo_de=None if str(d.get("mirrorOf")) in ("None", "", "none")
            else nombre_por_id.get(str(d["mirrorOf"]), str(d["mirrorOf"])),
            modos=modos,
            fisico_mm=(int(d.get("physicalWidth") or 0), int(d.get("physicalHeight") or 0)),
            fabricante=d.get("make") or "",
            modelo=d.get("model") or "",
        ))
    # desc: solo si es única entre las conectadas (dos pantallas idénticas → conector)
    descs = [m.desc for m in mons]
    for m in mons:
        m.clave = f"desc:{m.desc}" if m.desc and descs.count(m.desc) == 1 else m.nombre
    return mons


# ── Cálculos ─────────────────────────────────────────────────────────────────

def escalas_validas(w: int, h: int) -> list[float]:
    """Zooms que dan un tamaño lógico entero (Hyprland trabaja en pasos de 1/120)
    y con 2 decimales como máximo, de 1× a 3×."""
    res = []
    for n in range(120, 361):
        s = n / 120
        if (w * 120) % n or (h * 120) % n:
            continue
        if abs(round(s, 2) - s) > 1e-9:
            continue
        if w / s < 800:
            continue
        res.append(round(s, 2))
    return res or [1.0]


def resoluciones(m: Monitor) -> list[tuple[int, int]]:
    vistas: list[tuple[int, int]] = []
    for md in m.modos:
        if (md.w, md.h) not in vistas:
            vistas.append((md.w, md.h))
    return sorted(vistas, key=lambda r: r[0] * r[1], reverse=True)


def frecuencias(m: Monitor, w: int, h: int) -> list[float]:
    return sorted({md.hz for md in m.modos if (md.w, md.h) == (w, h)}, reverse=True)


def diagonal_pulgadas(m: Monitor) -> float | None:
    pw, ph = m.fisico_mm
    if pw <= 0 or ph <= 0:
        return None
    return math.hypot(pw, ph) / 25.4


def recomendar(m: Monitor) -> tuple[Modo, float]:
    """Modo y zoom para una pantalla que nunca se configuró.

    Modo: la resolución preferida de la pantalla (la primera que anuncia el
    EDID) a su frecuencia más alta.
    Zoom, según qué tan lejos se mira:
      interna (laptop)            ~125 píxeles lógicos por pulgada
      monitor de escritorio <34"  ~100 por pulgada
      TV, proyector o tamaño desconocido: espacio lógico de ~1080 de alto
    Se elige el zoom válido más cercano (sin bajar de 1×).
    """
    if not m.modos:
        return m.modo, m.escala
    pref = m.modos[0]
    hz = max(frecuencias(m, pref.w, pref.h))
    modo = Modo(pref.w, pref.h, hz)

    diag = diagonal_pulgadas(m)
    if m.interna and diag:
        objetivo = (math.hypot(modo.w, modo.h) / diag) / 125
    elif diag and diag < 34:
        objetivo = (math.hypot(modo.w, modo.h) / diag) / 100
    else:
        objetivo = modo.h / 1080
    validas = escalas_validas(modo.w, modo.h)
    escala = min(validas, key=lambda s: (abs(s - max(objetivo, 1.0)), len(str(s))))
    return modo, escala


def disposicion_actual(mons: list[Monitor]) -> str:
    internas = [m for m in mons if m.interna]
    externas = [m for m in mons if not m.interna]
    if not externas or not internas:
        return "extender"
    if any(m.espejo_de for m in mons):
        return "espejo"
    if not any(m.activa for m in externas):
        return "solo-interna"
    if not any(m.activa for m in internas):
        return "solo-externa"
    return "extender"


def clave_conjunto(mons: list[Monitor]) -> str:
    """Disposición recordada por combinación de pantallas externas conectadas."""
    return " | ".join(sorted(m.id for m in mons if not m.interna))


# ── Reglas de Hyprland ───────────────────────────────────────────────────────

def lua_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lua_num(x: float) -> str:
    return f"{x:.4f}".rstrip("0").rstrip(".")


@dataclass
class Regla:
    clave: str
    desactivada: bool = False
    modo: Modo | None = None
    posicion: str = "auto"
    escala: float = 1.0
    transform: int = 0
    espejo: str | None = None
    extra: dict = field(default_factory=dict)

    def lua(self) -> str:
        if self.desactivada:
            return f"hl.monitor({{ output = {lua_str(self.clave)}, disabled = true }})"
        # 'disabled = false' y 'mirror' siempre explícitos: una regla nueva NO
        # deshace un apagado ni un espejo anteriores si no los nombra.
        partes = [f"output = {lua_str(self.clave)}",
                  "disabled = false",
                  f"mode = {lua_str(str(self.modo))}",
                  f"position = {lua_str(self.posicion)}",
                  f"scale = {lua_num(self.escala)}"]
        if self.transform:
            partes.append(f"transform = {self.transform}")
        partes.append(f"mirror = {lua_str(self.espejo or '')}")
        return "hl.monitor({ " + ", ".join(partes) + " })"


def regla_actual(m: Monitor) -> Regla:
    if not m.activa:
        return Regla(m.clave, desactivada=True)
    return Regla(m.clave, modo=m.modo, posicion=f"{m.x}x{m.y}", escala=m.escala,
                 transform=m.transform, espejo=m.espejo_de)


def ejecutar(reglas: list[Regla]) -> None:
    """Aplica en una sola llamada: primero las que encienden, después las que
    apagan, para no pasar nunca por un instante sin ninguna pantalla."""
    if not reglas:
        return
    orden = [r for r in reglas if not r.desactivada] + [r for r in reglas if r.desactivada]
    salida = hyprctl("eval", "\n".join(r.lua() for r in orden)).strip()
    if salida and salida != "ok":
        raise Error(f"Hyprland rechazó la configuración: {salida}")


def verificar(reglas: list[Regla], espera: float = 4.0) -> list[Monitor]:
    """Espera a que Hyprland refleje las reglas. Error si no lo hace o si no
    queda ninguna pantalla real encendida (nunca confiar solo en 'ok')."""
    limite = time.time() + espera
    while True:
        time.sleep(0.4)
        mons = leer_monitores()
        if mons and any(m.activa for m in mons) and coincide(mons, reglas):
            return mons
        if time.time() > limite:
            if not any(m.activa for m in mons):
                raise Error("ninguna pantalla quedó encendida")
            raise Error("Hyprland no aplicó la configuración pedida")


def construir(mons: list[Monitor], disposicion: str,
              cambios: dict[str, dict], perfiles: dict) -> list[Regla]:
    """Reglas para dejar todas las pantallas conectadas en 'disposicion'.

    Modo y zoom de cada pantalla: lo pedido en 'cambios', si no lo actual (si
    está activa), si no su perfil, si no lo recomendado.
    """
    if disposicion not in DISPOSICIONES:
        raise Error(f"disposición desconocida: {disposicion}")
    internas = [m for m in mons if m.interna]
    externas = sorted((m for m in mons if not m.interna), key=lambda m: (m.x, m.nombre))
    if disposicion != "extender" and not (internas and externas):
        raise Error("esa disposición necesita la pantalla de la laptop y una externa")

    def modo_escala(m: Monitor) -> tuple[Modo, float]:
        c = cambios.get(m.id, {})
        if m.activa and not m.espejo_de:
            modo, escala = m.modo, m.escala
        elif m.id in perfiles:
            p = perfiles[m.id]
            modo, escala = Modo.parse(p["modo"]), float(p["escala"])
        else:
            modo, escala = recomendar(m)
        if "modo" in c:
            nuevo = modo_admitido(m, Modo.parse(c["modo"]))
            # Otra resolución sin zoom pedido: el zoom recomendado para ella
            # (mismo tamaño aparente), no el anterior (4K@2 → 1080p@2 = 960×540).
            if "escala" not in c and (nuevo.w, nuevo.h) != (modo.w, modo.h):
                escala = recomendar_escala_para(m, nuevo)
            modo = nuevo
        if "escala" in c:
            escala = float(c["escala"])
            if escala not in escalas_validas(modo.w, modo.h):
                raise Error(f"el zoom {escala} no es válido en {modo.w}x{modo.h}")
        return modo, escala

    reglas: list[Regla] = []
    x = 0
    origen = internas[0] if internas else None
    for m in internas + externas:
        modo, escala = modo_escala(m)
        apagar = (disposicion == "solo-interna" and not m.interna) or \
                 (disposicion == "solo-externa" and m.interna)
        if apagar:
            reglas.append(Regla(m.clave, desactivada=True))
            continue
        espejo = origen.nombre if (disposicion == "espejo" and not m.interna) else None
        if espejo:
            pos = "auto"
        else:
            pos = f"{x}x0"
            x += m.logico(modo, escala)[0]
        reglas.append(Regla(m.clave, modo=modo, posicion=pos, escala=escala,
                            transform=m.transform, espejo=espejo))
    if all(r.desactivada for r in reglas):
        raise Error("no puede quedar ninguna pantalla encendida")
    return reglas


def modo_admitido(m: Monitor, pedido: Modo) -> Modo:
    """El modo real de la pantalla que corresponde a lo pedido, tolerando el
    redondeo de la frecuencia (30 → 29.97 no es lo mismo: 59.94 ≠ 60.00)."""
    candidatos = [md for md in m.modos if (md.w, md.h) == (pedido.w, pedido.h)
                  and abs(md.hz - pedido.hz) < 0.02]
    if not candidatos:
        raise Error(f"{m.nombre} no admite {pedido.w}x{pedido.h} a {pedido.hz:g} Hz")
    return min(candidatos, key=lambda md: abs(md.hz - pedido.hz))


def recomendar_escala_para(m: Monitor, modo: Modo) -> float:
    base_modo, base_escala = recomendar(m)
    objetivo = base_escala * modo.h / base_modo.h
    validas = escalas_validas(modo.w, modo.h)
    return min(validas, key=lambda s: (abs(s - max(objetivo, 1.0)), len(str(s))))


def coincide(mons: list[Monitor], reglas: list[Regla]) -> bool:
    """¿El estado actual ya es el que piden las reglas? (evita bucles con los
    eventos que dispara aplicar)."""
    por_clave = {m.clave: m for m in mons}
    for r in reglas:
        m = por_clave.get(r.clave)
        if m is None:
            return False
        if r.desactivada:
            if m.activa:
                return False
            continue
        if not m.activa or (m.espejo_de or None) != r.espejo:
            return False
        if (m.modo.w, m.modo.h) != (r.modo.w, r.modo.h) or abs(m.modo.hz - r.modo.hz) > 0.02:
            return False
        if abs(m.escala - r.escala) > 0.01:
            return False
        if not r.espejo and r.posicion != "auto" and f"{m.x}x{m.y}" != r.posicion:
            return False
    return True


# ── Persistencia ─────────────────────────────────────────────────────────────

@contextmanager
def bloqueo():
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    with open(LOCK, "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        yield


def escribir_atomico(ruta: Path, texto: str) -> None:
    ruta.parent.mkdir(parents=True, exist_ok=True)
    tmp = ruta.with_suffix(ruta.suffix + ".tmp")
    tmp.write_text(texto)
    os.replace(tmp, ruta)


def leer_perfiles() -> dict:
    try:
        d = json.loads(PERFILES.read_text())
    except (OSError, ValueError):
        d = {}
    d.setdefault("version", 1)
    d.setdefault("monitores", {})
    d.setdefault("disposiciones", {})
    return d


def guardar_perfiles(p: dict) -> None:
    escribir_atomico(PERFILES, json.dumps(p, indent=2, ensure_ascii=False) + "\n")
    generar_lua(p)


def generar_lua(p: dict) -> None:
    """Reglas de arranque: cada pantalla conocida con su modo y zoom. Las
    disposiciones (espejo, apagar una) NO se escriben aquí: las aplica
    'conectado' solo si las pantallas están presentes, así un arranque sin la
    TV nunca deja la laptop apagada."""
    lineas = [
        "-- GENERADO por ~/.config/quickshell/display-control/displayctl.py: no editar a mano.",
        "-- Se reescribe al confirmar cambios en el panel de pantallas (Super+P).",
        "",
    ]
    for ident, perfil in sorted(p["monitores"].items(), key=lambda kv: (not kv[1].get("interna"), kv[0])):
        clave = f"desc:{ident}" if perfil.get("por_desc", True) else ident
        pos = "0x0" if perfil.get("interna") else "auto"
        try:
            modo = Modo.parse(perfil["modo"])
        except Error:
            continue
        lineas.append(Regla(clave, modo=modo, posicion=pos, escala=float(perfil["escala"])).lua())
    lineas += [
        "",
        "-- Al conectar o desconectar pantallas: perfil conocido, disposición",
        "-- recordada o configuración recomendada; y nunca todas apagadas.",
        'local displayctl = os.getenv("HOME") .. "/.config/quickshell/display-control/displayctl.py"',
        'for _, evento in ipairs({ "monitor.added", "monitor.removed" }) do',
        '    hl.on(evento, function() hl.exec_cmd(displayctl .. " conectado") end)',
        "end",
        'hl.on("hyprland.start", function() hl.exec_cmd(displayctl .. " conectado --inicio") end)',
        "-- Una recarga de Hyprland borra lo aplicado en vivo (espejo, apagadas):",
        "-- se vuelve a aplicar la disposición recordada.",
        'hl.on("config.reloaded", function() hl.exec_cmd(displayctl .. " conectado --inicio") end)',
        "",
    ]
    texto = "\n".join(lineas)
    # Solo si cambia: Hyprland recarga su config al ver el archivo modificado.
    try:
        if LUA_OUT.read_text() == texto:
            return
    except OSError:
        pass
    escribir_atomico(LUA_OUT, texto)


def recordar(p: dict, m: Monitor, origen: str) -> None:
    p["monitores"][m.id] = {
        "nombre": m.desc or m.nombre,
        "conector": m.nombre,
        "interna": m.interna,
        "por_desc": m.clave.startswith("desc:"),
        "modo": str(m.modo),
        "escala": m.escala,
        "origen": origen,
    }


def notificar(titulo: str, texto: str) -> None:
    subprocess.Popen(["notify-send", "-a", "Pantallas", "-i", "video-display", titulo, texto],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


# ── Órdenes ──────────────────────────────────────────────────────────────────

def cmd_estado() -> dict:
    mons = leer_monitores()
    perfiles = leer_perfiles()["monitores"]
    pend = None
    try:
        d = json.loads(PENDIENTE.read_text())
        pend = {"restante": max(0, round(d["expira"] - time.time()))}
    except (OSError, ValueError, KeyError):
        pass

    def info(m: Monitor) -> dict:
        rec_modo, rec_escala = recomendar(m)
        res = []
        for w, h in resoluciones(m):
            rec_aqui = rec_escala if (w, h) == (rec_modo.w, rec_modo.h) else \
                recomendar_escala_para(m, Modo(w, h, 60))
            res.append({
                "w": w, "h": h,
                "etiqueta": ETIQUETAS.get((w, h), ""),
                # Las antiguas (640×480…) van detrás de "Más…" en el panel
                "comun": w >= 1280 and h >= 720,
                "frecuencias": frecuencias(m, w, h),
                "escalas": [{"valor": s, "logico": f"{round(w / s)}×{round(h / s)}",
                             "recomendada": s == rec_aqui} for s in escalas_validas(w, h)],
            })
        lw, lh = m.logico()
        return {
            "nombre": m.nombre, "descripcion": m.desc, "titulo": m.titulo, "id": m.id, "interna": m.interna,
            "activa": m.activa, "espejoDe": m.espejo_de,
            "modo": {"w": m.modo.w, "h": m.modo.h, "hz": m.modo.hz},
            "escala": m.escala, "x": m.x, "y": m.y, "logico": {"w": lw, "h": lh},
            "pulgadas": round(diagonal_pulgadas(m) or 0, 1),
            "resoluciones": res,
            "recomendado": {"modo": str(rec_modo), "escala": rec_escala},
            "perfil": perfiles.get(m.id, {}).get("origen"),
        }

    return {
        "ok": True,
        "monitores": [info(m) for m in sorted(mons, key=lambda m: (not m.interna, m.x, m.nombre))],
        "disposicion": disposicion_actual(mons),
        "hayExternas": any(not m.interna for m in mons),
        "hayInterna": any(m.interna for m in mons),
        "pendiente": pend,
        "segundosConfirmar": SEGUNDOS_CONFIRMAR,
    }


def cmd_aplicar(pedido: dict) -> dict:
    with bloqueo():
        mons = leer_monitores()
        perfiles = leer_perfiles()["monitores"]
        disposicion = pedido.get("disposicion") or disposicion_actual(mons)
        reglas = construir(mons, disposicion, pedido.get("monitores") or {}, perfiles)
        if coincide(mons, reglas):
            return {"ok": True, "sinCambios": True}

        # Si ya había un cambio sin confirmar, la reversión vuelve al estado
        # confirmado anterior, no a uno intermedio.
        try:
            previo = json.loads(PENDIENTE.read_text())["anterior"]
        except (OSError, ValueError, KeyError):
            previo = [regla_actual(m).__dict__ | {"modo": str(m.modo)} for m in mons]
        token = uuid.uuid4().hex
        escribir_atomico(PENDIENTE, json.dumps({
            "token": token, "expira": time.time() + SEGUNDOS_CONFIRMAR, "anterior": previo,
        }))
        try:
            ejecutar(reglas)
            verificar(reglas)
        except Error:
            restaurar(previo)
            PENDIENTE.unlink(missing_ok=True)
            raise
    subprocess.Popen([sys.executable, os.path.abspath(__file__), "vigilar", token],
                     start_new_session=True, stdin=subprocess.DEVNULL,
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    return {"ok": True, "segundos": SEGUNDOS_CONFIRMAR}


def restaurar(previo: list[dict]) -> None:
    reglas = []
    for d in previo:
        d = dict(d)
        d["modo"] = Modo.parse(d["modo"]) if not d.get("desactivada") else None
        reglas.append(Regla(**d))
    try:
        ejecutar(reglas)
        verificar(reglas)
    except Error:
        rescatar()


def rescatar() -> str | None:
    """Última red: enciende la pantalla interna (o la primera) si ninguna real
    está encendida. Devuelve el conector rescatado."""
    mons = leer_monitores()
    if not mons or any(m.activa for m in mons):
        return None
    p = leer_perfiles()["monitores"]
    m = next((m for m in mons if m.interna), mons[0])
    if m.id in p:
        modo, escala = Modo.parse(p[m.id]["modo"]), float(p[m.id]["escala"])
    else:
        modo, escala = recomendar(m)
    ejecutar([Regla(m.clave, modo=modo, posicion="0x0", escala=escala)])
    return m.nombre


def cmd_confirmar() -> dict:
    with bloqueo():
        PENDIENTE.unlink(missing_ok=True)
        mons = leer_monitores()
        p = leer_perfiles()
        for m in mons:
            if m.activa and not m.espejo_de:
                recordar(p, m, "usuario")
            elif m.espejo_de and m.id not in p["monitores"]:
                recordar(p, m, "usuario")
        if any(not m.interna for m in mons):
            p["disposiciones"][clave_conjunto(mons)] = disposicion_actual(mons)
        guardar_perfiles(p)
    return {"ok": True}


def cmd_revertir(token: str | None = None) -> dict:
    with bloqueo():
        try:
            d = json.loads(PENDIENTE.read_text())
        except (OSError, ValueError):
            return {"ok": True, "nada": True}
        if token and d.get("token") != token:
            return {"ok": True, "nada": True}  # ya se confirmó o hubo otro cambio
        restaurar(d["anterior"])
        PENDIENTE.unlink(missing_ok=True)
    return {"ok": True}


def cmd_vigilar(token: str) -> dict:
    time.sleep(SEGUNDOS_CONFIRMAR + 0.5)
    r = cmd_revertir(token)
    if not r.get("nada"):
        notificar("Configuración de pantallas restaurada",
                  "No se confirmó el cambio a tiempo, así que se volvió a la anterior.")
    return r


def cmd_conectado(inicio: bool = False) -> dict:
    time.sleep(0.4)  # deja que Hyprland termine de registrar la pantalla
    with bloqueo():
        mons = leer_monitores()
        if not mons:
            return {"ok": True}
        p = leer_perfiles()
        pendiente = PENDIENTE.exists()

        # A prueba de fallos: nunca todas apagadas (p. ej. "solo TV" y se
        # desconecta la TV, o la TV entra en reposo sin señal).
        rescatada = rescatar()
        if rescatada:
            PENDIENTE.unlink(missing_ok=True)
            notificar("Pantalla restaurada", f"No quedaba ninguna pantalla encendida: se encendió {rescatada}.")
            return {"ok": True, "rescate": rescatada}
        if pendiente:
            return {"ok": True, "pendiente": True}  # el usuario está confirmando

        nuevas = [m for m in mons if m.id not in p["monitores"]]
        for m in nuevas:
            modo, escala = recomendar(m)
            m.modo, m.escala = modo, escala
            recordar(p, m, "automatico")
        disposicion = p["disposiciones"].get(clave_conjunto(mons), "extender") \
            if any(not x.interna for x in mons) else "extender"
        cambios = {m.id: {"modo": str(m.modo), "escala": m.escala} for m in nuevas}
        mons_reales = leer_monitores()
        reglas = construir(mons_reales, disposicion, cambios, p["monitores"])
        if not coincide(mons_reales, reglas):
            ejecutar(reglas)
        if nuevas:
            guardar_perfiles(p)
            if not inicio:
                for m in nuevas:
                    lw, lh = m.logico()
                    notificar(f"Pantalla nueva: {m.titulo}",
                              f"{m.modo.w}×{m.modo.h} a {m.modo.hz:g} Hz, zoom {m.escala:g} "
                              f"({lw}×{lh}). Ajústala con Super+P.")
    return {"ok": True, "nuevas": [m.nombre for m in nuevas], "disposicion": disposicion}


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__)
        return 2
    orden, args = argv[0], argv[1:]
    try:
        if orden == "estado":
            r = cmd_estado()
        elif orden == "aplicar":
            r = cmd_aplicar(json.loads(args[0]) if args else {})
        elif orden == "confirmar":
            r = cmd_confirmar()
        elif orden == "revertir":
            r = cmd_revertir()
        elif orden == "conectado":
            r = cmd_conectado(inicio="--inicio" in args)
        elif orden == "vigilar":
            r = cmd_vigilar(args[0])
        else:
            raise Error(f"orden desconocida: {orden}")
    except Error as e:
        r = {"ok": False, "error": str(e)}
    except (subprocess.SubprocessError, OSError, ValueError, KeyError) as e:
        r = {"ok": False, "error": f"{type(e).__name__}: {e}"}
    print(json.dumps(r, ensure_ascii=False))
    return 0 if r.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
