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
