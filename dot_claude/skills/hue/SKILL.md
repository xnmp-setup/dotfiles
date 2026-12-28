---
name: hue
description: Control Philips Hue lights (light bars, bulbs, rooms, zones, scenes) via the local Philips Hue Bridge using the `hue` CLI or `hue_*` MCP tools. Use when the user asks to turn lights on/off, dim, change color or color temperature, activate a scene, flash/signal lights, or check light status.
allowed-tools: Bash(hue *)
---

# Philips Hue Control (`hue`)

Control Philips Hue lights on the local network via `~/.local/bin/hue` (Hue CLIP API v2) or the `hue` MCP server (`hue_status`, `hue_set`, `hue_toggle`, `hue_scene`, `hue_flash`).

Prefer the `hue_*` MCP tools when available (they work even when the shell is network-sandboxed). Otherwise invoke the `hue` CLI directly (note: reaching the LAN bridge requires network access).

## First-Time Pairing

Credentials live outside git at `~/.config/hue/config.json` (`0600`), or via `HUE_BRIDGE_IP` / `HUE_APP_KEY` env vars.

```bash
hue discover                        # Find bridge IP on the LAN
hue pair [BRIDGE_IP]                # Press physical button on Hue Bridge; saves config
hue config default "Hue play"       # Optional: set default target when target is omitted
hue config show                     # Verify bridge IP and default target (key redacted)
```

## Common Commands

Always pass `--json` when parsing output programmatically.

```bash
# Inspect lights, rooms, zones, and scenes
hue status --json

# Power
hue on [target] [--brightness 60] [--color warm]
hue off [target] [--transition 500]
hue toggle [target]

# Brightness, color, color temperature, effects
hue set [target] --brightness 50
hue set [target] --dim +15                     # Relative brightness delta (-100..+100)
hue set [target] --hex "#FF5500" --brightness 70 --transition 400
hue set [target] --color cyan                  # Named RGB: red, orange, amber, yellow, lime, green, teal, cyan, sky, blue, indigo, violet, purple, magenta, pink, white
hue set [target] --color warm                  # White presets: candle, nightlight, relax, warm, soft, neutral, focus, cool, daylight, energize
hue set [target] --kelvin 2700                 # 2000 (warm) .. 6500 (cool)
hue set [target] --effect candle               # no_effect, prism, opal, glisten, sparkle, fire, candle

# Rooms, zones, and all lights
hue set "Office" --room --color focus
hue off --all

# Scenes
hue scene --json                               # List available scenes
hue scene "Relax" [--room "Office"] [--brightness 50] [--duration 1000]

# Visual notification / flash
hue flash [target]                             # Breathe alert
hue flash [target] --color green --duration 3000

# Apply a theme to Hue Play light bars (used by set-theme; light mode turns bars off)
hue theme "#a7c080" [--mode dark|light] [--brightness 25] [--transition 400]

# Power lifecycle (boot/wake restore from active theme, sleep/shutdown off, Linux daemon)
hue power on [--wait-network 15]
hue power off
hue power watch --restore-on-start
```

## Target Resolution

- Omit `target` to control `default_target` (or the sole light if only one exists).
- Pass a light UUID, exact name, or unique substring (e.g. `"play"` for `"Hue play 1"`).
- Pass `--room` to force room/zone matching, or `--all` / `all` for every light.
- Changing brightness, color, temperature, or effect automatically powers the light on unless `--keep-power` is passed.

## MCP Server

The same binary exposes a zero-dependency stdio MCP server:

```bash
hue mcp
```

Tools: `hue_status`, `hue_set`, `hue_toggle`, `hue_scene`, `hue_flash`.
Register for Claude Code with `claude mcp add hue -- hue mcp` (Antigravity and Codex are already wired via dotfiles).
