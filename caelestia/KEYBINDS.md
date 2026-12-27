# DaniOS — differences from vanilla Caelestia keybinds

Only what changed. Everything not listed here is still the upstream
default — see the [main Caelestia README](https://github.com/caelestia-dots/caelestia#keybinds)
for the full default list.

## Remapped

| Action | Upstream default | DaniOS |
|---|---|---|
| Terminal | `Super + T` | `Super + Return` |
| Close window | `Super + Q` | `Super + W` |
| Move window to workspace (modifier) | `Super + Alt` | `Super + Shift` |
| Toggle window group | `Super + ,` | `Super + G` |
| Ungroup window | `Super + U` | `Super + Shift + G` |
| Cycle next in group | `Ctrl + Alt + Tab` | `Super + ]` |
| Cycle previous in group | `Ctrl + Shift + Alt + Tab` | `Super + [` |
| Move window to special workspace | `Super + Alt + S` or `Ctrl + Super + Shift + Up` | `Super + Shift + S` (single combo) |
| Pin window | `Super + P` | `Super + Shift + P` (`Super + P` opens the display panel) |
| Delete clipboard entry | `Super + Alt + V` | `Super + Shift + V` (reachable on a split keyboard without `Alt`) |

## Disabled (freed up / redundant)

| Action | Upstream default | Why disabled |
|---|---|---|
| Browser | `Super + Alt + B` | Not used |
| Move window (keyboard) | `Super + Z` | Redundant with `Super + drag` (mouse) |
| Move window out of special workspace | `Ctrl + Super + Shift + Down` | Not used |
| Record screen / with sound / region | `Ctrl + Alt + R` / `Super + Alt + R` / `Super + Shift + Alt + R` | Not used |
| Fullscreen (default dispatcher) | `Super + F` | Replaced — see custom bind below, same key, different behaviour |
| Screenshot (frozen) | `Super + Shift + S` | Freed to avoid colliding with "move to special workspace" above |
| Move window to next/prev workspace, `Ctrl+Super+Shift+arrow` variants | — | Kept the mouse-scroll/PageUp/PageDown alternatives only |
| Launcher on `Super` tap | `Super` | Launcher only on `Super + Q` |
| Screenshot (default `caelestia screenshot`) | `Print` | Fired together with the custom `Print` bind below |
| Screenshot region (Caelestia) | `Super + Shift + Alt + S` | Not used |
| Editor | `Super + C` | Not used |
| Audio settings | `Ctrl + Alt + V` | Not used |
| Toggle floating (default) | `Super + Alt + Space` | Duplicate of `Super + Space` |
| Bordered fullscreen | `Super + Alt + F` | Not used |
| Resize, `Super + Alt + arrow` variants | — | Kept `Super (+ Shift) + Minus/Equal` only |
| Paste latest clipboard entry | `Ctrl + Shift + Alt + V` | Needs `ydotool` |
| Media stop | `Ctrl + Super + Backspace` | Not used (`XF86AudioStop` still works) |

## New / custom

| Keybind | Action |
|---|---|
| `Super + I` | [Wallpaper Picker](../quickshell/wallpaper-picker) — wallpaper, colour scheme, bar mode, effects, GIFs |
| `Super + H` | [Keybinds Viewer](../quickshell/keybinds-viewer) — this list, live, in a searchable overlay |
| `Super + P` | [Display panel](../quickshell/display-control) — extend / mirror / single screen, resolution, refresh rate, zoom |
| `Super + Q` | Open launcher (freed up since Close Window moved to `Super + W`) |
| `Super + F` | Fullscreen **and** auto-hide the bar in one action |
| `Super + Space` | Toggle floating (the only floating toggle — `Super + Alt + Space` is disabled) |
| `Super + J` | Toggle split layout (`togglesplit`) |
| `Super + Tab` | Cycle next window (extra alias of the default `Alt + Tab`) |
| `Print` | Screenshot region → Swappy |
| `Super + Print` | Screenshot region → clipboard |
| `Shift + Print` | Screenshot region → file |
| `Super + Ctrl + I` | Switch to/from the [infinite desktop mode](../phantomat) — keys that change in that mode are listed there |

## Known gotcha this fixed

`kbMoveWinToWsSpecial` was remapped to `Super + Shift + S` without
noticing that's also the upstream default for `kbScreenshotFreeze` —
Hyprland happily registers both, so pressing it fired **two** actions at
once. Fixed by explicitly disabling `kbScreenshotFreeze`. If you remap a
keybind variable here, always check it doesn't already belong to something
else — [Keybinds Viewer](../quickshell/keybinds-viewer) (`Super + H`) is
the easiest way to check what's already bound to a combo before reusing it.
