export ANTHROPIC_MODEL="opus"
# The pct override is honored only when Claude Code compacts proactively, which
# a local session on most models does not do unless AUTO_COMPACT_WINDOW is set.
export CLAUDE_CODE_AUTO_COMPACT_WINDOW=1000000
export CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=40

# Sends a prompt to haiku and prints the response. Uses OAuth creds,
# ANTHROPIC_API_KEY, or falls back to the claude CLI.
_anthropic_haiku() {
  local prompt="$1"
  local max_tokens="${2:-256}"
  [[ "$max_tokens" == <-> ]] || max_tokens=256
  local _haiku_model="${ANTHROPIC_DEFAULT_HAIKU_MODEL:-claude-haiku-4-5-20251001}"
  local _base_url="${ANTHROPIC_BASE_URL:-https://api.anthropic.com}"
  local _creds=~/.claude/.credentials.json
  local _auth_header _token _expires _now
  _now=$(( $(date +%s) * 1000 ))

  if [[ -f "$_creds" ]]; then
    _token=$(jq -r '.claudeAiOauth.accessToken // empty' "$_creds" 2>/dev/null)
    _expires=$(jq -r '.claudeAiOauth.expiresAt // 0' "$_creds" 2>/dev/null)
    (( _expires > _now )) && _auth_header="Authorization: Bearer $_token"
  fi

  [[ -z "$_auth_header" ]] && [[ -n "$ANTHROPIC_API_KEY" ]] && \
    _auth_header="x-api-key: $ANTHROPIC_API_KEY"

  if [[ -n "$_auth_header" ]]; then
    curl -s "$_base_url/v1/messages" \
      -H "$_auth_header" \
      -H "anthropic-version: 2023-06-01" \
      -H "content-type: application/json" \
      -d "{\"model\":\"$_haiku_model\",\"max_tokens\":$max_tokens,\"messages\":[{\"role\":\"user\",\"content\":$(printf '%s' "$prompt" | jq -Rs .)}]}" \
      2>/dev/null \
      | jq -r '.content[0].text // empty'
  else
    command claude -p "$prompt" --model haiku 2>/dev/null
  fi
}

# Fast one-off questions: `q` prefills one command; `qq` prints a full answer.
# A bare `q` replays the failed commands since the last success and prefills a fix.
# Backed by GPT-5.6 Luna with a Haiku fallback.
[[ -r ~/.config/zsh/quick-question.zsh ]] && source ~/.config/zsh/quick-question.zsh

_cc_launch_claude() {
  # Tell WezTerm this tab is claude (a function is opaque to the preexec hook
  # that publishes WEZTERM_PROG); no-op outside WezTerm+WSL.
  __wezterm_set_prog claude
  if [[ $TERM_PROGRAM == ghostty ]] \
    && (( ${+functions[__ghostty_run_agent]} ))
  then
    __ghostty_run_agent claude "$@"
  else
    # Preserve the original direct executable dispatch in every other terminal.
    command claude "$@"
  fi
}

cc() {
  # No args or flags passed directly → skip routing
  if [[ $# -eq 0 ]] || [[ "$1" == -* ]]; then
    _cc_launch_claude --permission-mode auto --model "$ANTHROPIC_MODEL" "$@"
    return
  fi

  local query="$*"
  local routing_prompt="Classify this query's complexity with exactly one phrase: simple, medium, complex, or very complex. simple = anything a small fast model can handle: greetings, factual lookups, unit conversions, short summaries, basic how-to questions. medium = tasks needing some reasoning or context but no deep expertise: writing drafts, debugging a small snippet, explaining a concept in depth. complex = multi-step reasoning, research, planning, architecture decisions, non-trivial code tasks. very complex = exhaustive analysis, large-scale design, deep technical work requiring sustained reasoning. Reply with only that phrase, nothing else.\n\nQuery: $query"

  local complexity
  complexity=$(
    _anthropic_haiku "$routing_prompt" \
      | grep -oi '\(very complex\|complex\|medium\|simple\)' | head -1 | tr '[:upper:]' '[:lower:]'
  )

  local model
  case "$complexity" in
    simple)         model="haiku"  ;;
    medium)         model="sonnet" ;;
    complex)        model="opus"   ;;
    "very complex") model="fable"  ;;
    *)              model="$ANTHROPIC_MODEL" ;;
  esac

  print -P "%F{cyan}→ $model%f"
  _cc_launch_claude --permission-mode auto --model "$model" "$query"
}
alias cca="claude agents"
alias ccs="claude --permission-mode auto --model sonnet"
alias ccf="claude --permission-mode auto --model fable"
alias cco="claude --permission-mode auto --model opus"
alias cch="claude --permission-mode auto --model haiku"
alias ccr="claude --resume --permission-mode auto"
alias ccw="claude --permission-mode auto --worktree"
alias ccc="claude --continue --permission-mode auto"
alias cx="codex"
alias cxl="codex --model gpt-6-luna -c 'model_reasoning_effort=\"high\"'"
alias cxr="codex resume"
alias cxc="codex resume --last"
# Attach to the live global voice session; Super+Shift+V toggles voice.
alias cxv="codex-global-voice attach"
alias v="codex-global-voice attach"
alias voice="codex-global-voice attach"
alias cc-dsp='docker sandbox run claude . --dangerously-skip-permissions'

alias cc-box='~/Repos/claude-docker-base/run_cc-box.sh'
alias cc-vagrant='~/Repos/claude-docker-base/run_cc-vagrant.sh'

# Claude Code provider launchers are managed executables in ~/.local/bin.
alias ccr-glm="cc-glm --resume"
alias ccr-ds="cc-ds --resume"

# --- Claude Code against local Ollama Qwen ----------------------------------
# Isolated config root: separate session history; `claude` stays on Anthropic.
cc-qwen() {
  local d="$HOME/.cc-qwen"
  CLAUDE_CONFIG_DIR="$d" \
  ANTHROPIC_AUTH_TOKEN=ollama \
  ANTHROPIC_API_KEY= \
  ANTHROPIC_BASE_URL=http://127.0.0.1:11434 \
  claude --permission-mode auto --model qwen3.5:9b "$@"
}
alias ccr-qwen="cc-qwen --resume"
# ---------------------------------------------------------------------------

# Quantized Gemma 4 uses a managed launcher with enforced GPU safety checks.
alias ccr-gemma="cc-gemma --resume"
