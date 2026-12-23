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
[ -s "/home/chong/.bun/_bun" ] && source "/home/chong/.bun/_bun"

# --- Editor ---
export EDITOR='micro'
export VISUAL='micro'

# OpenClaw Completion
[[ -f /home/chong/.openclaw/completions/openclaw.zsh ]] && source /home/chong/.openclaw/completions/openclaw.zsh
