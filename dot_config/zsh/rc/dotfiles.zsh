zss() {
  local diff
  diff="$(chezmoi diff ~/.zshrc 2>/dev/null)"
  if [[ -n "$diff" ]]; then
    echo "chezmoi has unapplied changes to .zshrc"
    printf "Apply before sourcing? [y]es / [n]o / [v]iew diff: "
    read -r choice
    case "$choice" in
      v|V)
        echo "$diff"
        printf "Apply? [y/n]: "
        read -r choice2
        [[ "$choice2" == [yY] ]] && chezmoi apply ~/.zshrc
        ;;
      y|Y) chezmoi apply ~/.zshrc ;;
    esac
  fi
  source ~/.zshrc && echo '✅ sourced .zshrc.'
}

zse() {
  local chez_file="${HOME}/.local/share/chezmoi/dot_zshrc"
  local target_file="${HOME}/.zshrc"

  local checksum_before
  checksum_before=$(md5sum "$chez_file" 2>/dev/null | cut -d' ' -f1)

  micro +9999999 "$chez_file"

  local checksum_after
  checksum_after=$(md5sum "$chez_file" 2>/dev/null | cut -d' ' -f1)

  if [[ "$checksum_before" == "$checksum_after" ]]; then
    echo "ℹ️  No changes made to dot_zshrc."
    return
  fi

  if zsh -n "$chez_file"; then
    if command -v chezmoi >/dev/null 2>&1; then
      chezmoi apply "$target_file" || {
        echo "❌ chezmoi apply failed."
        return 1
      }
    else
      echo "❌ chezmoi is not installed."
      return 1
    fi
    source "$target_file"
    echo "🚀 Updated, applied, and sourced .zshrc."
  else
    echo "❌ Syntax error detected in dot_zshrc! Not applying or sourcing."
    return 1
  fi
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
    fi
    sudo nixos-rebuild switch --flake .#t14s
  } always {
    cd "$start_dir"
  }
}
