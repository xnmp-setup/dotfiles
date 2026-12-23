# --- FZF ---
if command -v fd >/dev/null; then
  export FZF_DEFAULT_COMMAND="fd --type f --hidden --follow --exclude .git"
else
  export FZF_DEFAULT_COMMAND="fdfind --type f --hidden --follow --exclude .git"
fi

fzr() {
  rg --column --line-number --no-heading --color=always --smart-case -- "${*:-}" |
    fzf --ansi \
        --delimiter : \
        --preview 'sh -c "$BAT --color=always {1} --highlight-line {2}"' \
        --preview-window 'up,60%,border-bottom,+{2}+3/3,~3'
}

fz() {
  if command -v batcat &>/dev/null; then
    fzf --preview '[[ -d {} ]] && eza --tree --color=always {} | head -200 || batcat --color=always --style=numbers --line-range=:500 {}'
  else
    fzf --preview '[[ -d {} ]] && eza --tree --color=always {} | head -200 || bat --color=always --style=numbers --line-range=:500 {}'
  fi
}

# Text if it has a non-binary encoding (us-ascii/utf-8/...), or it's empty.
_is_text_file() {
  [[ -f "$1" ]] || return 1
  local enc type
  enc=$(file -b --mime-encoding -- "$1" 2>/dev/null)
  [[ -n "$enc" && "$enc" != "binary" ]] && return 0
  type=$(file -b --mime-type -- "$1" 2>/dev/null)
  [[ "$type" == "inode/x-empty" ]]
}

# Shell script → how to run it. Succeeds for .sh/.bash files and for
# extensionless files with a sh-family shebang (.zsh files are left alone: here
# they're sourced, not run). Prints nothing when the file is executable (run
# it directly, so its shebang decides), else the interpreter to pass it to.
_shell_script_runner() {
  local f="$1" ext=${${1:t}:l:e} shebang interp
  [[ -f "$f" ]] || return 1
  [[ -n $ext && $ext != (sh|bash) ]] && return 1
  # First 128 bytes only, so a large binary isn't read whole.
  zmodload -F zsh/system b:sysread 2>/dev/null
  [[ -r "$f" ]] && sysread -s 128 shebang < "$f" 2>/dev/null
  shebang=${shebang%%$'\n'*}
  if [[ $shebang =~ '^#!.*[/ ]((ba|da|k|z)?sh)( |$)' ]]; then
    interp=$match[1]
  elif [[ -n $ext ]]; then
    interp=bash
  else
    return 1
  fi
  [[ -x "$f" ]] || print -r -- "$interp"
}

# Pick the command to open a file with, by extension then content.
# Echoes nothing for "no opinion" (caller falls back to the bare filename).
_fzf_open_cmd() {
  local f="$1"
  case "${f:l:e}" in
    csv|tsv|tab)                                  print -r -- tv ;;  # tidy-viewer
    zip|tar|tgz|tbz|tbz2|txz|tzst|gz|bz2|xz|zst|7z|rar|cpio|iso)
                                                  print -r -- 'bsdtar -tf' ;;  # list archive
    png|jpg|jpeg|gif|webp|bmp|svg|ico|tiff|avif)  print -r -- o  ;;  # GUI image viewer
    pdf|epub|mp4|mkv|webm|mov|mp3|flac|wav|ogg|opus|m4a|odt|docx|xlsx|pptx)
                                                  print -r -- o  ;;  # GUI app
    md|markdown|html|htm)                         print -r -- o  ;;  # rendered view (Typora/browser)
    *) _is_text_file "$f" && print -r -- m ;;                        # micro
  esac
}

# Ctrl+P listing: --no-ignore drops every ignore source (per-repo .gitignore,
# .ignore, .fdignore, fd's own global ignore), then --ignore-file adds back a
# single base list. So the widget shows gitignored-but-interesting files
# (.env.example, build configs) while still hiding node_modules/__pycache__.
FD_BASE_IGNORE="$HOME/.config/fd/base-ignore"
_fd_base() {
  fd --hidden --follow --no-ignore --ignore-file "$FD_BASE_IGNORE" "$@"
}

fzf-file-widget() {
  local sel quoted

  sel=$({ _fd_base --type f; _fd_base --type d; zoxide query -l 2>/dev/null } | awk '!seen[$0]++' | fz --multi) || { zle reset-prompt; return }

  if [[ $(echo "$sel" | wc -l) -eq 1 ]] && [[ -d "$sel" ]]; then
    builtin cd -- "$sel"
    zle -M "cd → $PWD"
    zle reset-prompt
    zle accept-line
    return
  fi

  quoted=()
  for f in ${(f)sel}; do
    quoted+=("${(q)f}")
  done

  # Single file on an empty prompt → prefill the command to run it if it's a
  # shell script (Enter runs it, or add arguments first), else the right
  # opener (tv/o/m).
  local cmd runner
  if [[ ${#quoted} -eq 1 && -z "$LBUFFER" ]] && runner=$(_shell_script_runner "$sel"); then
    if [[ -n $runner ]]; then
      LBUFFER="$runner ${quoted[1]} "
    elif [[ $sel == */* ]]; then
      LBUFFER="${quoted[1]} "
    else
      LBUFFER="./${quoted[1]} "
    fi
  elif [[ ${#quoted} -eq 1 && -z "$LBUFFER" ]] && cmd=$(_fzf_open_cmd "${(f)sel}") && [[ -n "$cmd" ]]; then
    LBUFFER="$cmd ${quoted[1]} "
  else
    LBUFFER+="${(j: :)quoted} "
  fi
  zle reset-prompt
}
zle -N fzf-file-widget
bindkey '^P' fzf-file-widget

fzr-widget() {
  local line file lineno

  line=$(fzr) || { zle reset-prompt; return }

  file=${line%%:*}
  lineno=${line#*:}; lineno=${lineno%%:*}

  LBUFFER+="micro +${lineno} ${(q)file} "
  zle reset-prompt
}
zle -N fzr-widget
KEYTIMEOUT=10
bindkey '^[[102;6u' fzr-widget

function _fzf_copy_move() {
  local cmd="cp -v"

  if [[ "$LBUFFER" == *m ]]; then
    cmd="mv -v"
    LBUFFER="${LBUFFER%m}"
  fi

  zle -I

  local sources
  sources=$(
    eval "$FZF_DEFAULT_COMMAND" 2>/dev/null | \
      fzf --multi --height=40% --border --prompt="Select file(s) to ${cmd%% *}: " \
          --header="TAB to multi-select, ENTER to confirm" \
          --preview='[[ -d {} ]] && eza --tree --level=2 --color=always {} || bat --color=always --style=numbers --line-range=:100 {} 2>/dev/null || cat {}'
  )

  [[ -z "$sources" ]] && { zle reset-prompt; return; }

  local dest
  dest=$(
    {
      zoxide query -l 2>/dev/null | head -30
      fd -t d --max-depth 3 . 2>/dev/null
      fd -t d --max-depth 2 . ~ 2>/dev/null
    } | awk '!seen[$0]++' | fzf --height=40% --border --prompt="Destination: " \
        --header="Select destination folder" \
        --preview='eza --tree --level=2 --color=always {}'
  )

  [[ -z "$dest" ]] && { zle reset-prompt; return; }

  local file_array=("${(@f)sources}")
  echo
  for src in "${file_array[@]}"; do
    echo "${cmd} ${(q)src} → ${(q)dest}"
    eval "$cmd ${(q)src} ${(q)dest}"
  done

  zle reset-prompt
}
zle -N _fzf_copy_move
bindkey '^Y' _fzf_copy_move
