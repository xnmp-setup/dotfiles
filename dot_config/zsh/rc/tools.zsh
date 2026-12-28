command -v fdfind >/dev/null && alias fd=fdfind || alias fdfind=fd

[ -f ~/.zellig_rc.sh ] && source ~/.zellig_rc.sh

if command -v batcat &>/dev/null; then
  BAT=batcat
else
  BAT=bat
fi
export PAGER="$BAT"
alias cat="$BAT --plain --tabs 0 --style=grid"

# bun completions
[ -s "$HOME/.bun/_bun" ] && source "$HOME/.bun/_bun"

# --- Editor ---
export EDITOR='micro'
export VISUAL='micro'
# micro 2.0.13 rounds theme colours to the 256-colour palette unless told not
# to, even when the terminal advertises full colour. Unset elsewhere, so other
# terminals keep that fallback.
[[ "$COLORTERM" == (truecolor|24bit) ]] && export MICRO_TRUECOLOR=1

# OpenClaw Completion
[[ -f ~/.openclaw/completions/openclaw.zsh ]] && source ~/.openclaw/completions/openclaw.zsh
