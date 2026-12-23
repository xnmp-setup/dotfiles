# --- Plugins ---
source ~/.oh-my-zsh/custom/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh
source ~/.oh-my-zsh/custom/plugins/zsh-history-substring-search/zsh-history-substring-search.zsh
source ~/.oh-my-zsh/custom/plugins/zsh-claude-code-shell/zsh-claude-code-shell.plugin.zsh
source ~/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# --- Prompt ---
# Starship's colours come from a palette set-theme generates per theme; the
# helper splices it in and exports the directory parts the prompt draws.
if [[ $ZSH_PROMPT_ENGINE == starship ]] && (( $+commands[starship] )); then
  [[ -r ~/.config/zsh/starship-theme.zsh ]] && source ~/.config/zsh/starship-theme.zsh
  eval "$(starship init zsh)"
  [[ -r ~/.config/zsh/starship-transient.zsh ]] && source ~/.config/zsh/starship-transient.zsh
else
  ZSH_PROMPT_ENGINE=p10k
  source ~/.oh-my-zsh/custom/themes/powerlevel10k/powerlevel10k.zsh-theme
  [[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
fi
