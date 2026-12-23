# Resolve the Gemini key in the host's interactive session. Sandboxed tools
# inherit it but cannot connect to the host Secret Service over D-Bus.
if [[ -z "${GEMINI_API_KEY:-}" ]] && command -v secret-tool >/dev/null 2>&1; then
  _gemini_api_key="$(secret-tool lookup service gemini-api key api-key 2>/dev/null)"
  [[ -n "$_gemini_api_key" ]] && export GEMINI_API_KEY="$_gemini_api_key"
  unset _gemini_api_key
fi

# Prompt engine: Starship where its binary is installed, Powerlevel10k
# otherwise. Starship comes from the system package manager (pacman, brew, a
# NixOS/home-manager package) or a user install in ~/.local/bin or ~/.cargo/bin;
# those dirs and Homebrew's join PATH further down, so they are checked here by
# path. A machine without Starship keeps the p10k prompt unchanged. Set
# ZSH_PROMPT_ENGINE=p10k in the environment to force the old prompt.
if [[ -z ${ZSH_PROMPT_ENGINE:-} ]]; then
  if () { (( $# )) } $^path/starship(N*) ~/.local/bin/starship(N*) \
      ~/.cargo/bin/starship(N*) /opt/homebrew/bin/starship(N*); then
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
