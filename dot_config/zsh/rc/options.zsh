# --- History ---
HISTFILE="$HOME/.zsh_history"
HISTSIZE=50000
SAVEHIST=10000
setopt extended_history
setopt hist_expire_dups_first
setopt hist_ignore_dups
setopt hist_ignore_space
setopt hist_verify
unsetopt share_history
unsetopt inc_append_history
unsetopt inc_append_history_time
setopt append_history

# --- Directory navigation ---
setopt auto_cd
setopt auto_pushd
setopt pushd_ignore_dups
setopt pushdminus
alias -g ...='../..'
alias -g ....='../../..'
alias -g .....='../../../..'
alias -g ......='../../../../..'
alias -- -='cd -'
alias 1='cd -1'
alias 2='cd -2'
alias 3='cd -3'
alias 4='cd -4'
alias 5='cd -5'
alias 6='cd -6'
alias 7='cd -7'
alias 8='cd -8'
alias 9='cd -9'
alias md='mkdir -p'
alias rd=rmdir

# --- Shell options ---
setopt multios
setopt long_list_jobs
setopt interactivecomments

# --- Colours ---
autoload -U colors && colors
setopt prompt_subst
if command -v dircolors >/dev/null; then
  eval "$(dircolors -b)"
elif command -v gdircolors >/dev/null; then
  eval "$(gdircolors -b)"
fi
