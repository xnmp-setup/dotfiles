# --- Aliases ---
alias ai="NODE_NO_WARNINGS=1 ai"
alias g='git'
alias grep='grep --color=auto --exclude-dir={.bzr,CVS,.git,.hg,.svn}'
alias ls="eza --icons --group-directories-first"
alias ll="eza -l --icons --git --group-directories-first"
alias du="dust"
alias tv='tidy-viewer'

alias m="micro"

alias copy=pbcopy
alias pbcopy='xsel --clipboard --input'
alias pbpaste='xsel --clipboard --output'
alias x='tauri-explorer &>/dev/null & disown'
alias lxl='lite-xl'
alias gg='keifu'
alias y='yazi'
alias ag='agy'

alias zsr="exec $SHELL -l"
alias setpass='read -s "?Password: " PASSWORD; echo; export PASSWORD'
