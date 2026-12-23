# Runs independent set-theme sections side by side. A section is a function
# that prints its progress and updates the globals changed (count), skipped and
# reload (arrays), as inline sections do. Most of a switch is spent waiting on
# other processes (PowerShell above all), so overlapping them saves that wait.
#
# Only for sections that write nothing another running section reads. No work at
# source time.

theme_section_dir=""
theme_section_names=()
theme_section_pids=()

# theme_section_start <function> [args...]: run it in the background. Falls
# back to running it in place when there is nowhere to keep its results.
theme_section_start() {
  local base
  if [[ -z "$theme_section_dir" ]]; then
    theme_section_dir=$(mktemp -d "${TMPDIR:-/tmp}/set-theme-sections.XXXXXX") \
      || { theme_section_dir=""; "$@"; return 0; }
  fi
  base="$theme_section_dir/${#theme_section_pids[@]}"
  (
    changed=0 skipped=() reload=()
    "$@"
    section_changed=$changed
    section_skipped=(${skipped[@]+"${skipped[@]}"})
    section_reload=(${reload[@]+"${reload[@]}"})
    declare -p section_changed section_skipped section_reload >"$base.state"
  ) </dev/null >"$base.out" 2>"$base.err" &
  theme_section_pids+=("$!")
  theme_section_names+=("$1")
}

# theme_sections_finish: wait for every started section, then print its output
# and merge its results in the order the sections were started.
theme_sections_finish() {
  local i base
  for (( i = 0; i < ${#theme_section_pids[@]}; i++ )); do
    base="$theme_section_dir/$i"
    wait "${theme_section_pids[i]}" 2>/dev/null
    cat -- "$base.out"
    cat -- "$base.err" >&2
    # declare -p output, so sourcing it here makes these local.
    local section_changed=0 section_skipped=() section_reload=()
    if [[ -s "$base.state" ]]; then
      # shellcheck source=/dev/null
      source "$base.state"
    else
      section_skipped=("${theme_section_names[i]} (stopped before finishing)")
    fi
    (( changed += section_changed ))
    skipped+=(${section_skipped[@]+"${section_skipped[@]}"})
    reload+=(${section_reload[@]+"${section_reload[@]}"})
  done
  [[ -z "$theme_section_dir" ]] || rm -rf -- "$theme_section_dir"
  theme_section_dir=""
  theme_section_names=()
  theme_section_pids=()
}
