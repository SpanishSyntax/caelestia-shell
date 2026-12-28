# Path Picker

Fast `zoxide` + `fd` path picker and custom CLI menu provider for the Caelestia launcher.

## Features

- **`>edit <query>`** — Fuzzy search directories and files (`zoxide` + `fd`), opening in your editor on `Enter` (or terminal on `Shift+Enter`). Supports `!f ` (files only) and `!d ` (dirs only) prefixes.
- **`>term <query>`** — Fuzzy search directories and open a terminal inside them (`Shift+Enter`: editor).
- **`>pick <query>`** — Scriptable path picker via IPC (`dirs`, `files`, `all`, or `ext:pdf,md`).
- **`>custom <query>`** — Scriptable CLI command menu via IPC (tab-separated `title\tsubtitle\ticon\tvalue\tbadge`).

## Hyprland Shortcuts & IPC

```lua
-- Global shortcuts (no CLI wrapper overhead)
hl.bind("SUPER + SHIFT + T", hl.dsp.global("caelestia-plugins:pathTerm"))
hl.bind("SUPER + C", hl.dsp.global("caelestia-plugins:pathEdit"))
```

Or via Quickshell IPC:

```bash
qs -c caelestia ipc call pathpicker edit
qs -c caelestia ipc call pathpicker term
qs -c caelestia ipc call pathpicker pick dirs "Open directory in editor..." code 'xdg-open "$1"' 'kitty'
qs -c caelestia ipc call pathpicker custom "Search..." manage_search 2 'rg --line-number -- "$1"' 'xdg-open "$1"' ''
```
