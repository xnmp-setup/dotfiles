# --- atuin ---
[[ -f "$HOME/.local/bin/env" ]] && . "$HOME/.local/bin/env"
_atuin_bin="$(command -v atuin)"
if [[ -n "$_atuin_bin" ]]; then
  # Search lives on Ctrl+H, not Ctrl+R: Rex Rune takes Ctrl+R for its session
  # switcher. Every terminal here sends ^W for Ctrl+Backspace (Ghostty, WezTerm,
  # Windows Terminal and Rex Rune configs), so ^H only arrives from Ctrl+H.
  _atuin_flags=(--disable-up-arrow --disable-ctrl-r)
  # The flags are part of the cache name, so changing them regenerates it.
  _atuin_cache="${XDG_CACHE_HOME:-$HOME/.cache}/atuin-init${(j::)_atuin_flags}.zsh"
  if [[ ! -f "$_atuin_cache" || "$_atuin_bin" -nt "$_atuin_cache" ]]; then
    "$_atuin_bin" init zsh "${_atuin_flags[@]}" >| "$_atuin_cache"
  fi
  source "$_atuin_cache"
  bindkey -M emacs '^H' atuin-search
  bindkey -M viins '^H' atuin-search-viins
  bindkey -M vicmd '/' atuin-search
fi
unset _atuin_bin _atuin_cache _atuin_flags
