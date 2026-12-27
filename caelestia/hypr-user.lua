-- DaniOS — personal Hyprland overrides on top of vanilla Caelestia.
-- Install: copy this file (and hypr-vars.lua) to ~/.config/caelestia/
--
-- The sections marked "MACHINE-SPECIFIC" below are examples from the
-- original author's laptop — edit them to match your own hardware before
-- using this file as-is.

local home = os.getenv("HOME")

-- Re-enable middle click paste (Caelestia disables it in misc.lua)
hl.config({
    misc = {
        middle_click_paste = true,
    },
})

-- Monitors: managed by the display-control panel (Super+P), see
-- ../quickshell/display-control. monitores.lua is GENERATED per machine; create
-- it once with `~/.config/quickshell/display-control/displayctl.py confirmar`.
-- Not using the panel? Replace this block with your own hl.monitor({ ... }).
local ok_mon, err_mon = pcall(require, "monitores")
if not ok_mon then hl.notification.create({ text = "monitores.lua: " .. tostring(err_mon), timeout = 8000 }) end

-- Don't switch the screen to HDR when a colour-managed app goes fullscreen
-- (Brave/Chromium, YouTube). Since Hyprland 0.57 (cm_auto_hdr = 1 by default)
-- that caused a black flash, a colour-gamut notification and a duller picture
-- on HDR-capable panels. Remove this block if you do want automatic HDR.
hl.config({
    render = {
        cm_auto_hdr = 0,
    },
})

-- NVIDIA fix — only needed if you have an NVIDIA GPU
hl.env("WLR_NO_HARDWARE_CURSORS", "1")
hl.config({
    cursor = {
        no_hardware_cursors = true,
    },
})

-- MACHINE-SPECIFIC: keyboard layout(s). Comma-separated to enable switching
-- between them (click the keyboard icon in the bar, or its keybind).
hl.config({
    input = {
        kb_layout  = "us,latam",
        kb_variant = "intl,",
    },
})

-- MACHINE-SPECIFIC: default audio sink. Find your sink name with
-- `pactl list short sinks` — a PipeWire *node ID* (a bare number) is NOT
-- stable across reboots, always use the sink *name* instead.
hl.on("hyprland.start", function()
    -- Desktop widgets (clock, …): ~/.config/quickshell/desktop-widgets
    hl.exec_cmd("qs -c desktop-widgets")
    hl.exec_cmd("sleep 3 && pactl set-default-sink alsa_output.pci-0000_00_1f.3.analog-stereo")
end)

-- Desktop widgets (quickshell/desktop-widgets): frosted-glass cava bars on the
-- screen edges (they replace Caelestia's background visualiser) and the glass
-- pill of the vinyl player. ignore_alpha = blur only where the surface is
-- (almost) opaque, not behind soft shadows.
hl.layer_rule({ match = { namespace = "desktop-widgets-viz" }, blur = true, ignore_alpha = 0.15 })
hl.layer_rule({ match = { namespace = "desktop-widgets-player" }, blur = true, ignore_alpha = 0.35 })

-- DaniOS Music (quickshell/danios-music): full-screen-style player that lives
-- in the music special workspace (Super+M, via the "toggles" in
-- ~/.config/caelestia/cli.json — see cli.json.example), tiled like any other
-- window (Super+F for full screen). Caelestia tags every org.quickshell window
-- "float", so the tag is removed here.
hl.window_rule({
    match     = { title = "^DaniOS Music$" },
    workspace = "special:music",
    tag       = "-float",
    tile      = true,
})
-- Spotify is only DaniOS Music's audio engine: hidden in its own special
-- workspace (Super+Alt+M). These go after Caelestia's tag rules, so they win.
-- " silent": it lands there WITHOUT showing the special (DaniOS Music starts
-- Spotify when it opens, and Spotify used to pop up on top).
hl.window_rule({
    match     = { class = "^[Ss]potify$" },
    workspace = "special:spotify silent",
})
hl.window_rule({
    match     = { initial_title = "^Spotify( Free| Premium)?$" },
    workspace = "special:spotify silent",
})

-- On Hyprland 0.57 a window rule does NOT create a special workspace that
-- doesn't exist yet (measured 2026-12-04, `persistent` doesn't help). With
-- Spotify closed, special:spotify doesn't exist, the rules above fail and
-- Spotify opened on the workspace in view — after Super+M, next to DaniOS
-- Music in special:music. Moving with the dispatcher does create it;
-- follow = false keeps it hidden. Works whoever starts Spotify, in both modes
-- (in Infinite mode Spotify doesn't join the canvas either).
local function is_spotify(win)
    local cls, icls, ititle = win.class or "", win.initial_class or "", win.initial_title or ""
    return cls:match("^[Ss]potify$") ~= nil or icls:match("^[Ss]potify$") ~= nil
        or ititle == "Spotify" or ititle == "Spotify Free" or ititle == "Spotify Premium"
end
hl.on("window.open", function(win)
    if not win or not win.workspace or not is_spotify(win) then return end
    if tostring(win.workspace.name or "") ~= "special:spotify" then
        hl.dispatch(hl.dsp.window.move({ workspace = "special:spotify", follow = false, window = "address:" .. tostring(win.address) }))
        -- focus stayed on the hidden window: give it back to the previous one
        local active = hl.get_active_window()
        if active and tostring(active.address) == tostring(win.address) then
            hl.dispatch(hl.dsp.focus({ last = true }))
        end
    end
end)

-- Window rules
hl.window_rule({
    match  = { class = "thunar" },
    float  = true,
    size   = "860 560",
    center = true,
})

-- --- Custom keybinds ---

-- Super+I: Wallpaper & colour picker (toggle) — see ../quickshell/wallpaper-picker
hl.bind("SUPER + I", hl.dsp.exec_cmd(home .. "/.config/quickshell/wallpaper-picker/toggle.sh"),
    { description = "Wallpaper & colour picker" })

-- Super+P: display panel (toggle) — see ../quickshell/display-control
hl.bind("SUPER + P", hl.dsp.exec_cmd(home .. "/.config/quickshell/display-control/toggle.sh"),
    { description = "Displays: mode, resolution, zoom, mirror" })

-- Super+Q: Caelestia launcher
hl.bind("SUPER + Q", hl.dsp.global("caelestia:launcher"),
    { description = "Open launcher" })

-- Super+F: fullscreen + auto-hide bar (replaces default fullscreen bind, see hypr-vars.lua note)
hl.bind("SUPER + F", function()
    hl.dispatch(hl.dsp.window.fullscreen({ mode = "fullscreen" }))
    hl.dispatch(hl.dsp.exec_cmd("caelestia shell drawers toggle bar"))
end, { description = "Fullscreen + auto-hide bar" })

-- Floating window alias (keyboard split-friendly, no Alt needed)
hl.bind("SUPER + Space", hl.dsp.window.float(),
    { description = "Toggle floating" })

-- Layout
hl.bind("SUPER + J", hl.dsp.layout("togglesplit"),
    { description = "Toggle split layout" })
hl.bind("SUPER + TAB", hl.dsp.window.cycle_next(),
    { description = "Cycle next window" })

-- Keybinds cheatsheet (Super+H) — see ../quickshell/keybinds-viewer
hl.bind("SUPER + H", hl.dsp.exec_cmd(home .. "/.config/quickshell/keybinds-viewer/toggle.sh"),
    { description = "Show keybinds cheatsheet" })

-- Screenshots (grim + swappy)
hl.bind("Print", hl.dsp.exec_cmd('grim -g "$(slurp -b 1a1a2e80)" - | swappy -f -'),
    { description = "Screenshot region -> Swappy" })
hl.bind("SUPER + Print", hl.dsp.exec_cmd('grim -g "$(slurp -b 1a1a2e80)" - | wl-copy && notify-send "Screenshot" "Copied to clipboard" -t 1000'),
    { description = "Screenshot region -> clipboard" })
-- MACHINE-SPECIFIC: change the save folder to your own (this example uses
-- a localized "Pictures" folder name — adjust to whatever your system uses).
hl.bind("SHIFT + Print", hl.dsp.exec_cmd('grim -g "$(slurp -b 1a1a2e80)" ' .. home .. '/Pictures/Screenshots/save$(date +\'%Y-%m-%d_%H-%M-%S\').png'),
    { description = "Screenshot region -> file" })
