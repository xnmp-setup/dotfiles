function zj() {
  zellij attach $(zellij list-sessions | fzf) || zellij
}

# --- zoxide ---
_zoxide_cache="${XDG_CACHE_HOME:-$HOME/.cache}/zoxide-init.zsh"
if [[ ! -f "$_zoxide_cache" || "$(command -v zoxide)" -nt "$_zoxide_cache" ]]; then
  zoxide init zsh >| "$_zoxide_cache"
fi
source "$_zoxide_cache"

fzf-cd() {
  local dir
  zle -I
  dir=$(zoxide query -l | fzf --height=40% --border --prompt="cd > ") || return
  builtin cd -- "$dir" || return
  BUFFER=""
  zle -M "cd → $PWD"
  zle accept-line
}
zle -N fzf-cd
bindkey '^O' fzf-cd

cd-tree() {
  local current_root rel_path worktrees next_tree

  current_root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "Not in a git repo"
    return 1
  }

  worktrees=($(git worktree list --porcelain | awk '/^worktree / {print $2}' | sort))

  if (( ${#worktrees[@]} <= 1 )); then
    echo "(no other worktrees)"
    return 0
  fi

  local idx=0
  for i in {1..${#worktrees[@]}}; do
    if [[ "${worktrees[$i]}" == "$current_root" ]]; then
      idx=$i
      break
    fi
  done

  local next_idx=$(( (idx % ${#worktrees[@]}) + 1 ))
  next_tree="${worktrees[$next_idx]}"

  rel_path="${PWD#$current_root}"
  rel_path="${rel_path#/}"

  local target="$next_tree"
  [[ -n "$rel_path" ]] && target="$next_tree/$rel_path"

  if [[ -d "$target" ]]; then
    builtin cd -- "$target"
    echo "→ $target"
  else
    builtin cd -- "$next_tree"
    echo "→ $next_tree (subdir '$rel_path' not found)"
  fi
}

# --- Yazi ---
function yz() {
  local tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
  yazi "$@" --cwd-file="$tmp"
  if cwd="$(command cat -- "$tmp")" && [ -n "$cwd" ] && [ "$cwd" != "$PWD" ]; then
    builtin cd -- "$cwd"
  fi
  rm -f -- "$tmp"
}

ve() {
  local root main_root rel dir venv

  root=$(git rev-parse --show-toplevel 2>/dev/null) || {
    echo "Not in a git repo"
    return 1
  }

  main_root=$(git worktree list --porcelain 2>/dev/null | awk '/^worktree / {print $2; exit}')
  [[ -z "$main_root" ]] && main_root="$root"

  rel="${PWD#$root}"
  rel="${rel#/}"

  dir="$main_root"
  [[ -n "$rel" ]] && dir="$main_root/$rel"

  while :; do
    venv="$dir/.venv"
    if [[ -f "$venv/bin/activate" ]]; then
      source "$venv/bin/activate"
      return 0
    fi
    [[ "$dir" == "$main_root" ]] && break
    dir="${dir:h}"
  done

  echo "No .venv found under $main_root (starting from $main_root/${rel})"
  return 1
}
