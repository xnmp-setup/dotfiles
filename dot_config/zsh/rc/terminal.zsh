# --- WezTerm shell integration: emit OSC 7 on directory change ---
__wezterm_osc7() {
  printf '\e]7;file://%s%s\e\\' "${HOST}" "${PWD}"
}
chpwd_functions=(${chpwd_functions[@]} __wezterm_osc7)
__wezterm_osc7  # emit on shell startup too

# Ghostty-specific title, key-routing, and agent-status integration.
[[ -r ~/.config/zsh/ghostty-shell-integration.zsh ]] \
  && source ~/.config/zsh/ghostty-shell-integration.zsh

# Rex-specific agent tweaks (agy full-screen mode so PgUp/PgDn scroll).
[[ -r ~/.config/zsh/rex-agent-integration.zsh ]] \
  && source ~/.config/zsh/rex-agent-integration.zsh

# Hyprland session restore reopens each terminal in its saved directory and
# hands back whatever was running in it. `print -z` pushes onto zsh's buffer
# stack, so the command lands on the first prompt ready to edit or run — it is
# never executed for you. Restoring a session must not relaunch a build, a
# deploy or an agent behind your back. -r because the command is data: without
# it print expands escapes, so a Windows path loses its backslashes and a \c
# truncates the line.
if [[ -n ${HYPR_RESTORE_CMD:-} ]]; then
  print -rz -- "$HYPR_RESTORE_CMD"
  unset HYPR_RESTORE_CMD
fi
