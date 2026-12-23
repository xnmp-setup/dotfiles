# --- Key bindings ---
bindkey -e
if (( ${+terminfo[smkx]} )) && (( ${+terminfo[rmkx]} )); then
  function zle-line-init()   { echoti smkx }
  function zle-line-finish() { echoti rmkx }
  zle -N zle-line-init
  zle -N zle-line-finish
fi
[[ -n "${terminfo[kpp]}"   ]] && bindkey "${terminfo[kpp]}"   up-line-or-history
[[ -n "${terminfo[knp]}"   ]] && bindkey "${terminfo[knp]}"   down-line-or-history
[[ -n "${terminfo[khome]}" ]] && bindkey "${terminfo[khome]}" beginning-of-line
[[ -n "${terminfo[kend]}"  ]] && bindkey "${terminfo[kend]}"  end-of-line
[[ -n "${terminfo[kcbt]}"  ]] && bindkey "${terminfo[kcbt]}"  reverse-menu-complete
[[ -n "${terminfo[kdch1]}" ]] && bindkey "${terminfo[kdch1]}" delete-char
bindkey '^?' backward-delete-char
bindkey '^[[3;5~' kill-word
bindkey '^[[1;5C' forward-word
bindkey '^[[1;5D' backward-word
bindkey ' ' magic-space
bindkey '^[[H' beginning-of-line
bindkey '^[[F' end-of-line
autoload -U edit-command-line
zle -N edit-command-line
bindkey '\C-x\C-e' edit-command-line
bindkey '^[m' copy-prev-shell-word

# --- ZLE magic ---
autoload -Uz bracketed-paste-magic; zle -N bracketed-paste bracketed-paste-magic
autoload -Uz url-quote-magic; zle -N self-insert url-quote-magic
