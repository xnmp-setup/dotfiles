# --- fpath (must be before compinit) ---
fpath=(
  /opt/homebrew/share/zsh/site-functions
  ~/.oh-my-zsh/custom/plugins/zsh-autosuggestions
  ~/.oh-my-zsh/custom/plugins/zsh-history-substring-search
  ~/.oh-my-zsh/custom/plugins/zsh-claude-code-shell
  ~/.oh-my-zsh/custom/plugins/zsh-syntax-highlighting
  $fpath
)

# --- Completion ---
zmodload -i zsh/complist
WORDCHARS=''
unsetopt menu_complete
setopt auto_menu
setopt complete_in_word
setopt always_to_end
zstyle ':completion:*:*:*:*:*' menu select
zstyle ':completion:*' matcher-list 'm:{[:lower:][:upper:]}={[:upper:][:lower:]}' 'r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' special-dirs true
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*:*:kill:*:processes' list-colors '=(#b) #([0-9]#) ([0-9a-z-]#)*=01;34=0=01'
zstyle ':completion:*:*:*:*:processes' command "ps -u $USER -o pid,user,comm -w -w"
zstyle ':completion:*' use-cache yes
zstyle ':completion:*' cache-path "${XDG_CACHE_HOME:-$HOME/.cache}/zcompcache"

autoload -Uz compinit
_zcompdump="${XDG_CACHE_HOME:-$HOME/.cache}/zcompdump"
# NB: use an array glob (Nmh+24) rather than [[ -n "$d"(#qN...) ]] — the (#q...)
# flag form requires EXTENDED_GLOB, which isn't set here, so the old test always
# fell through to the slow full audit (compaudit ~400-500ms) on every shell.
_dump_stale=( "$_zcompdump"(Nmh+24) )
if (( $#_dump_stale )); then
  compinit -d "$_zcompdump"      # >24h old: full rebuild + security audit
  # compinit leaves an up-to-date dump's mtime alone, so without this it would
  # stay "stale" and every later shell would repeat the audit. -s: never create
  # an empty dump, which the fast path would load as "no completions".
  [[ -s "$_zcompdump" ]] && touch "$_zcompdump"
else
  compinit -C -d "$_zcompdump"   # fresh: fast path, skips compaudit
fi
unset _zcompdump _dump_stale

autoload -U +X bashcompinit && bashcompinit

# --- Completion add-ons (each optional) ---
# Both run inside zsh's line editor, unlike pty-wrapping tools (lig,
# inshellisense, Amazon Q) that hide the shell's programs from the terminal.
#
# carapace (carapace.sh): flag/subcommand specs for ~1000 CLIs. Installed per
# machine (AUR carapace-bin, nixpkgs carapace, brew carapace), not by this
# repo. It registers completions only for commands it knows; the rest keep
# zsh's own. Absent -> zsh's completions alone.
if (( $+commands[carapace] )); then
  source <(carapace _carapace zsh)
fi

# fzf-tab: Tab opens the candidates in fzf. Cloned by .chezmoiexternal.toml.
# Must load after compinit and before plugins that wrap ZLE widgets
# (autosuggestions, syntax-highlighting). Missing clone or fzf -> the plain
# `menu select` set above.
_fzf_tab=~/.oh-my-zsh/custom/plugins/fzf-tab/fzf-tab.plugin.zsh
if [[ -r $_fzf_tab ]] && (( $+commands[fzf] )); then
  zstyle ':completion:*' menu no                      # fzf-tab replaces the menu
  zstyle ':completion:*:descriptions' format '[%d]'   # becomes fzf-tab's group headers
  zstyle ':completion:*:git-checkout:*' sort false    # keep git's recency order
  zstyle ':fzf-tab:*' switch-group '<' '>'
  # Seed fzf's query from the candidates' shared prefix only, not the typed
  # word (fzf-tab's default `prefix input first`). carapace completes paths
  # with the full value (dot_claude/agents/) but shows the basename (agents/),
  # so the typed `dot_claude/` became a query no shown candidate matched.
  zstyle ':fzf-tab:*' query-string prefix first
  # Open fzf on the first Tab. With menu_complete off, zsh asks for the
  # matches' shared prefix first (git ch -> git che) and fzf-tab only inserts
  # it, so the popup took a second Tab.
  setopt menu_complete
  if (( $+commands[eza] )); then
    zstyle ':fzf-tab:complete:(cd|z|pushd):*' fzf-preview 'eza -1 --color=always -- $realpath'
  fi
  source $_fzf_tab
fi
unset _fzf_tab
