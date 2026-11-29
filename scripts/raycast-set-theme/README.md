# Raycast "Set Theme" (Windows)

A Raycast for Windows extension: pick **Set Theme**, then pick a theme from the
list. It runs `scripts/set-theme.sh <slug>` in WSL through `wsl.exe`.

The theme list comes from `%LOCALAPPDATA%\set-theme\raycast-themes.json`, which
`set-theme` rewrites on every run under WSL (`windows_theme_raycast_catalog` in
`scripts/lib/windows-theme.sh`). That file also names the WSL distro and the
`set-theme.sh` path, so the extension hard-codes neither.

## Build and install (from WSL)

The Raycast CLI must run on Windows, so build from a copy on the Windows disk:

```sh
dest=~/win/AppData/Local/set-theme/raycast-extension
mkdir -p "$dest"
rsync -a --delete --exclude node_modules --exclude dist \
  ~/.local/share/chezmoi/scripts/raycast-set-theme/ "$dest/"
cd "$dest"
cmd.exe /c "bun install"
# ray checks for node_modules/.bin/tsc, but bun on Windows only creates
# tsc.exe; an empty placeholder satisfies the check and tsc.exe still runs.
: > node_modules/.bin/tsc
cmd.exe /c "bun run typecheck && bun run dev"   # Ctrl+C once it says "ready"
```

`ray develop` installs the extension into
`%USERPROFILE%\.config\raycast\extensions\set-theme`; it stays installed after
the command exits.

## Tests

```sh
bun test src/catalog.test.ts
```
