# Resolve the Gemini key in the host's interactive session. Sandboxed tools
# inherit it but cannot connect to the host Secret Service over D-Bus.
#
# A shell can start before the login keyring is unlocked: Rex restores its tabs
# at boot when the user manager lingers. `secret-tool lookup` would then ask for
# an unlock prompt and could wait forever, leaving a blank terminal. `search`
# (without --unlock) never prompts; it lists a locked item without its secret.
# In that case the lookup is repeated before each prompt until the keyring is
# unlocked. secret-tool comes from libsecret; without it this is all skipped.
__gemini_key_load() {
  local found
  local -a secret
  if [[ -z ${GEMINI_API_KEY:-} ]]; then
    # The timeout covers a Secret Service that accepts the call but never replies.
    found="$(timeout 2 secret-tool search service gemini-api key api-key 2>/dev/null)"
    secret=(${(M)${(f)found}:#secret = ?*})
    if (( $#secret )); then
      export GEMINI_API_KEY="${secret[1]#secret = }"
    elif [[ -n $found ]]; then
      return 0  # stored but locked: keep the hook and try again
    fi
  fi
  add-zsh-hook -d precmd __gemini_key_load
  unfunction __gemini_key_load
}
if [[ -z ${GEMINI_API_KEY:-} ]] && (( $+commands[secret-tool] && $+commands[timeout] )); then
  autoload -Uz add-zsh-hook
  add-zsh-hook precmd __gemini_key_load
  __gemini_key_load
else
  unfunction __gemini_key_load
fi

# Prompt engine: Starship where its binary is installed, Powerlevel10k
# otherwise. Starship comes from the system package manager (pacman, brew, a
# NixOS/home-manager package) or a user install in ~/.local/bin or ~/.cargo/bin;
# those dirs and Homebrew's join PATH further down, so they are checked here by
# path. A machine without Starship keeps the p10k prompt unchanged. Set
# ZSH_PROMPT_ENGINE=p10k in the environment to force the old prompt.
# The `-` in (N-*) follows symlinks: Nix and Homebrew binaries are symlinks, which
# `*` (executable regular files) alone never matches.
if [[ -z ${ZSH_PROMPT_ENGINE:-} ]]; then
  if () { (( $# )) } $^path/starship(N-*) ~/.local/bin/starship(N-*) \
      ~/.cargo/bin/starship(N-*) /opt/homebrew/bin/starship(N-*); then
    typeset -g ZSH_PROMPT_ENGINE=starship
  else
    typeset -g ZSH_PROMPT_ENGINE=p10k
  fi
fi

# Enable Powerlevel10k instant prompt. Should stay close to the top of ~/.zshrc.
# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block; everything else may go below.
if [[ $ZSH_PROMPT_ENGINE == p10k && -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

[[ $PWD == "$HOME" ]] && cd ~/Documents/Inbox
