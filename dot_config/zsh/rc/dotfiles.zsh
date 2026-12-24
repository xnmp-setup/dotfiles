# Everything the interactive shell is made of: .zshrc and the files it sources.
_zsh_config_targets=(~/.zshrc ~/.config/zsh)

zss() {
  local diff choice
  diff="$(chezmoi diff --recursive $_zsh_config_targets 2>/dev/null)"
  if [[ -n "$diff" ]]; then
    echo "chezmoi has unapplied changes to the zsh config"
    printf "Apply before sourcing? [y]es / [n]o / [v]iew diff: "
    read -r choice
    if [[ "$choice" == [vV] ]]; then
      echo "$diff"
      printf "Apply? [y/n]: "
      read -r choice
    fi
    [[ "$choice" == [yY] ]] && chezmoi apply $_zsh_config_targets
  fi
  source ~/.zshrc && echo '✅ sourced .zshrc.'
}

# zse [module]: edit one zsh module (aliases, fzf, ...) or `zshrc` itself in the
# chezmoi source, then check, apply and source it. No argument: pick from a list.
zse() {
  local source_dir="$HOME/.local/share/chezmoi" name="$1"
  local module_dir="$source_dir/dot_config/zsh/rc" file before

  if [[ -z "$name" ]]; then
    name=$(print -l zshrc "$module_dir"/*.zsh(N:t:r) \
      | fzf --height=40% --border --prompt="zsh module > ") || return
  fi
  if [[ "$name" == zshrc ]]; then
    file="$source_dir/dot_zshrc"
  else
    file="$module_dir/$name.zsh"
  fi
  if [[ ! -f "$file" ]]; then
    echo "❌ No zsh module '$name' (in $module_dir)." >&2
    return 1
  fi

  before=$(<"$file")
  micro +9999999 "$file"
  if [[ "$before" == "$(<"$file")" ]]; then
    echo "ℹ️  No changes made to ${file:t}."
    return
  fi

  if ! zsh -n "$file"; then
    echo "❌ Syntax error in ${file:t}! Not applying or sourcing." >&2
    return 1
  fi
  chezmoi apply $_zsh_config_targets || {
    echo "❌ chezmoi apply failed." >&2
    return 1
  }
  source ~/.zshrc
  echo "🚀 Updated, applied, and sourced ${file:t}."
}

chz() {
  if [[ "$1" == "link" && -n "$2" ]]; then
    local target_file=$(realpath "$2")
    local filename=$(basename "$target_file")
    local clean_name
    [[ "$filename" == .* ]] && clean_name="$filename" || clean_name=".$filename"
    local link_dir="$HOME/.config/ext-links"
    mkdir -p "$link_dir"
    local link_path="$link_dir/$clean_name"
    echo "🔗 Linking $target_file to $link_path..."
    ln -sf "$target_file" "$link_path"
    command chezmoi add --follow "$link_path"
    echo "✅ Content tracked! Use 'chz addp' to push."
  elif [[ "$1" == "addp" ]]; then
    shift
    if [[ $# -gt 0 ]]; then
      echo "📦 Tracking new files..."
      command chezmoi add --follow "$@"
      local msg="feat: update $filename ($*)"
    else
      echo "🚀 No files specified. Syncing existing changes..."
      local msg="chore: bulk sync dotfiles $(date +'%Y-%m-%d %H:%M')"
    fi
    command chezmoi git add .
    command chezmoi git commit -- -m "$msg"
    command chezmoi git push
    echo "✅ Changes committed and pushed!"
  elif [[ "$1" == "add" && -n "$2" ]]; then
    shift
    echo "NB: to add, commit and push, use \"cz addp\" with a p."
    chezmoi add "$@"
    chezmoi git add .
  elif [[ "$1" == "git" ]]; then
    shift
    command chezmoi git -- "$@"
  elif [[ "$1" == "cd" ]]; then
    builtin cd ~/.local/share/chezmoi
  elif [[ "$1" == "commit-main" ]]; then
    local CHEZMOI_BRANCH="$(chezmoi git -- branch --show-current)"
    chezmoi re-add || return 1
    chezmoi git -- checkout main || {
      echo "Checkout to main failed (likely uncommitted changes)."
      return 1
    }
    chezmoi git -- add -u || return 1
    chezmoi git -- commit -m "updated existing files" || true
    chezmoi git -- checkout $CHEZMOI_BRANCH || return 1
    chezmoi git -- rebase main || return 1
  else
    case "$1" in
      commit|push)
        command chezmoi git -- "$@"
        ;;
      *)
        command chezmoi "$@"
        ;;
    esac
  fi
}

set-theme() {
  bash ~/.local/share/chezmoi/scripts/set-theme.sh "$@"
  # Starship recolours on its own when the terminal palette changes.
}

nix-rebuild() {
  local start_dir="$PWD"
  local flake_dir="$HOME/Repos/nixos-t14s"
  local -i upgrade=0

  case "$1" in
    --upgrade)
      upgrade=1
      shift
      ;;
    "") ;;
    *)
      print -u2 "usage: nix-rebuild [--upgrade]"
      return 2
      ;;
  esac

  if (( $# > 0 )); then
    print -u2 "usage: nix-rebuild [--upgrade]"
    return 2
  fi

  cd "$flake_dir" || return
  {
    if (( upgrade )); then
      nix flake update || return
    else
      # rex-rune is unpinned in the flake (tracks upstream), so refresh it on
      # every rebuild. Best effort: offline or rate-limited, build the old lock.
      nix flake update rex-rune || print -u2 "nix-rebuild: rex-rune update failed; using locked rev"
    fi
    # tauri-explorer is a prebuilt release, not a flake input, so it has its own
    # updater. Best effort too: on failure the recorded release is kept.
    if [[ -x pkgs/tauri-explorer/update.sh ]]; then
      pkgs/tauri-explorer/update.sh || print -u2 "nix-rebuild: tauri-explorer update failed; using recorded release"
    fi
    sudo nixos-rebuild switch --flake .#t14s
  } always {
    cd "$start_dir"
  }
}
