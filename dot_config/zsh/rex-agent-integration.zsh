# Rex-specific agent tweaks. Rex (TERM_PROGRAM=rex) passes plain PageUp/PageDown
# straight to the foreground program, except at a shell prompt and in Codex,
# where ~/.config/rex/init.lua scrolls Rex's scrollback instead. Claude Code
# handles the keys itself, but agy's default inline renderer leaves its
# transcript in terminal scrollback and ignores them. Its full-screen (altscreen) renderer
# owns a scrollable conversation viewport where PgUp/PgDn page through history,
# so use that inside Rex only.
#
# --settings is session-only (never written to settings.json), and the Rex
# resume rule in ~/.config/rex/init.lua keeps it, so restored agy sessions come
# back in the same mode. Elsewhere this file defines nothing.
[[ $TERM_PROGRAM == rex ]] || return 0

agy() {
  emulate -L zsh
  # Subcommands (update, mcp, ...) take no session settings, and an explicit
  # --settings from the caller wins.
  if [[ $# -gt 0 && $1 != -* ]] || (( ${@[(I)--settings|--settings=*]} )); then
    command agy "$@"
    return $?
  fi
  command agy --settings '{"altScreenMode":"always"}' "$@"
}

# Under WSL, Rex on Windows sees every Linux process behind the single wsl.exe
# proxy, so prefer_generated_titles=true treats agent OSC titles as shell titles
# and hides them. With prefer_generated_titles=false in Rex's Windows config.ini
# (%LOCALAPPDATA%\Superlogical\Rex\config.ini, outside this repo), agent OSC
# titles show on the tab — but because wsl.exe never exits when an agent quits,
# the last agent title would stick at the shell prompt. Clearing OSC 0 on precmd
# resets the title to "" so Rex falls back to its generated wsl.exe + cwd title
# when back at the prompt. Harmless if prefer_generated_titles is left on.
if [[ -n ${WSL_DISTRO_NAME:-} ]]; then
  __rex_clear_wsl_tab_title() {
    printf '\e]0;\e\\'
  }
  autoload -Uz add-zsh-hook
  add-zsh-hook -d precmd __rex_clear_wsl_tab_title 2>/dev/null
  add-zsh-hook precmd __rex_clear_wsl_tab_title
fi

# Rex's server can start before Hyprland or outlive a Hyprland restart, so Rex
# shells may miss or hold a stale HYPRLAND_INSTANCE_SIGNATURE. Sync it to the
# newest Hyprland socket on startup and before each prompt (pure zsh, no forks;
# no-op on macOS/WSL or any Linux machine without a running Hyprland session).
__rex_sync_hyprland_env() {
  emulate -L zsh
  local hypr_dir="${XDG_RUNTIME_DIR:-/run/user/$UID}/hypr"
  [[ -d $hypr_dir ]] || return 0

  local sockets=("$hypr_dir"/*/.socket.sock(N=om[1]))
  if (( ${#sockets} )); then
    export HYPRLAND_INSTANCE_SIGNATURE="${${sockets[1]:h}:t}"
  else
    unset HYPRLAND_INSTANCE_SIGNATURE
  fi
}
__rex_sync_hyprland_env
autoload -Uz add-zsh-hook
add-zsh-hook -d precmd __rex_sync_hyprland_env 2>/dev/null
add-zsh-hook precmd __rex_sync_hyprland_env
