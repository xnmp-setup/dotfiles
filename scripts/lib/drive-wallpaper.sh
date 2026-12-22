# Google Drive as the shared source of theme wallpapers.
#
# "My Drive/Pictures/Wallpaper/Theme" holds one image per theme, named after
# its slug (catppuccin-mocha.png). Replacing the image there changes the
# theme's wallpaper on every machine at its next set-theme. An image under the
# filename listed in theme_wallpapers works too.
#
# Images are copied to a private cache before use: Hyprland, the lock screen
# and the greeter read the wallpaper when Drive may not be mounted. The cache
# is separate from ~/Pictures/Wallpaper, which is never written, because the
# same filename can hold a different picture there. Cached names carry the
# Drive file's size and mtime, so a file that exists is current, and a changed
# wallpaper gets a new path (macOS ignores a new image at an unchanged path).
#
# How Drive is reached, by what is present:
#   - a mounted folder: rclone's ~/GDrive (rclone-gdrive.service) or Google
#     Drive for desktop on macOS;
#   - under WSL, Drive for desktop on Windows, through PowerShell: its virtual
#     drive letter is not visible in WSL.
# Without any of them everything degrades to the cache, then to the local
# associations. Every access is time-bounded, since a mount can hang offline.
#
# Needs windows-theme.sh for the WSL route. No work at source time.

drive_wallpaper_subdir="Pictures/Wallpaper/Theme"
drive_wallpaper_error=""
drive_wallpaper_path=""
drive_wallpaper_kind=""      # "folder" or "windows"
drive_wallpaper_dir=""
declare -A drive_wallpaper_files=()   # filename -> "size-mtime"
declare -A drive_wallpaper_stems=()   # filename without extension -> filename

# Themes that share another theme's image.
declare -A drive_wallpaper_aliases=(
  [catppuccin-lavender]=catppuccin-latte
)

drive_wallpaper_cache_dir() { printf '%s\n' "$HOME/.local/share/set-theme/wallpapers"; }

# drive_wallpaper_bounded <seconds> <command...>: macOS has no timeout(1), but
# ships perl.
drive_wallpaper_bounded() {
  local seconds="$1"
  shift
  if command -v timeout &>/dev/null; then
    timeout -k 2 "$seconds" "$@"
  elif command -v perl &>/dev/null; then
    perl -e 'alarm shift; exec @ARGV or exit 127' "$seconds" "$@"
  else
    "$@"
  fi
}

# Candidate mounted folders, best first.
drive_wallpaper_folders() {
  if [[ -n "${SET_THEME_DRIVE_WALLPAPER_DIR:-}" ]]; then
    printf '%s\n' "$SET_THEME_DRIVE_WALLPAPER_DIR"
    return
  fi
  local root
  for root in "$HOME/GDrive" \
      "$HOME/Library/CloudStorage/GoogleDrive-"*"/My Drive" \
      "$HOME/Google Drive/My Drive"; do
    printf '%s\n' "$root/$drive_wallpaper_subdir"
  done
}

# Both listings print "kind<TAB>folder", then "size<TAB>mtime<TAB>name" lines.
drive_wallpaper_list_folder() {
  local -a folders=()
  mapfile -t folders < <(drive_wallpaper_folders)
  # shellcheck disable=SC2016 # expanded by the child shell
  drive_wallpaper_bounded 15 bash -c '
    for dir in "$@"; do
      [[ -d "$dir" ]] || continue
      printf "folder\t%s\n" "$dir"
      for file in "$dir"/*; do
        [[ -f "$file" ]] || continue
        # GNU stat, then BSD stat (macOS).
        info=$(stat -L -c "%s %Y" "$file" 2>/dev/null || stat -L -f "%z %m" "$file" 2>/dev/null) || continue
        printf "%s\t%s\t%s\n" "${info% *}" "${info#* }" "${file##*/}"
      done
      exit 0
    done
    exit 1
  ' drive-wallpaper "${folders[@]}"
}

drive_wallpaper_powershell() {
  drive_wallpaper_bounded "$1" powershell.exe -NoProfile -NonInteractive \
    -ExecutionPolicy Bypass -Command "$2" </dev/null
}

drive_wallpaper_list_windows() {
  windows_theme_home &>/dev/null && command -v powershell.exe &>/dev/null || return 1
  drive_wallpaper_powershell 20 "
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding \$false
foreach (\$drive in [IO.DriveInfo]::GetDrives()) {
  if (-not \$drive.IsReady) { continue }
  \$dir = Join-Path \$drive.Name 'My Drive\\${drive_wallpaper_subdir//\//\\}'
  if (-not (Test-Path -LiteralPath \$dir -PathType Container)) { continue }
  \"windows\`t\$dir\"
  foreach (\$file in (New-Object IO.DirectoryInfo \$dir).GetFiles()) {
    \"\$(\$file.Length)\`t\$(([DateTimeOffset]\$file.LastWriteTimeUtc).ToUnixTimeSeconds())\`t\$(\$file.Name)\"
  }
  exit 0
}
exit 1" 2>/dev/null | tr -d '\r'
  return "${PIPESTATUS[0]}"
}

# Read the saved listing. Only plain image names are kept; hyprpaper cannot
# take a path with a comma.
drive_wallpaper_load() {
  local index size mtime name stem previous
  index="$(drive_wallpaper_cache_dir)/index.tsv"
  drive_wallpaper_kind=""
  drive_wallpaper_dir=""
  drive_wallpaper_files=()
  drive_wallpaper_stems=()
  [[ -f "$index" ]] || return 1
  {
    IFS=$'\t' read -r drive_wallpaper_kind drive_wallpaper_dir
    while IFS=$'\t' read -r size mtime name; do
      [[ "$size" =~ ^[1-9][0-9]*$ && "$mtime" =~ ^[0-9]+$ ]] || continue
      [[ "$name" =~ ^[^.,/][^,/]*\.([Jj][Pp][Ee]?[Gg]|[Pp][Nn][Gg]|[Ww][Ee][Bb][Pp])$ ]] || continue
      drive_wallpaper_files[$name]="$size-$mtime"
      # Two images for one theme (a .jpg replaced by a .png): newest wins.
      stem=${name%.*}
      previous=${drive_wallpaper_stems[$stem]:-}
      if [[ -z "$previous" ]] || (( mtime > ${drive_wallpaper_files[$previous]#*-} )); then
        drive_wallpaper_stems[$stem]=$name
      fi
    done
  } <"$index"
}

# Update the saved listing from Drive. When Drive is unreachable the previous
# listing stays in effect and this returns 1.
drive_wallpaper_refresh() {
  local cache listing rc=1
  cache=$(drive_wallpaper_cache_dir)
  listing=$(drive_wallpaper_list_folder 2>/dev/null) \
    || listing=$(drive_wallpaper_list_windows) || listing=""
  if [[ -n "$listing" ]] && mkdir -p "$cache" \
    && printf '%s\n' "$listing" >"$cache/.index.$$" \
    && mv -f -- "$cache/.index.$$" "$cache/index.tsv"; then
    rc=0
  fi
  drive_wallpaper_load
  return "$rc"
}

# The Drive filename for a theme: slug, then the theme it borrows from, then
# the associated filename.
drive_wallpaper_name() {
  local slug="$1" association="${2:-}" stem
  for stem in "$slug" "${drive_wallpaper_aliases[$slug]:-}"; do
    [[ -n "$stem" && -n "${drive_wallpaper_stems[$stem]:-}" ]] || continue
    printf '%s\n' "${drive_wallpaper_stems[$stem]}"
    return 0
  done
  [[ -n "$association" && -n "${drive_wallpaper_files[$association]:-}" ]] || return 1
  printf '%s\n' "$association"
}

# Newest cached copy of any version of <stem>.
drive_wallpaper_cached() {
  local cache file newest=""
  cache=$(drive_wallpaper_cache_dir)
  for file in "$cache/$1".*-*.*; do
    [[ -f "$file" && "${file#"$cache/$1".}" =~ ^[0-9]+-[0-9]+\.[A-Za-z]+$ ]] || continue
    [[ -z "$newest" || "$file" -nt "$newest" ]] && newest=$file
  done
  [[ -n "$newest" ]] && printf '%s\n' "$newest"
}

drive_wallpaper_cached_for() {
  local slug="$1" association="${2:-}" stem
  for stem in "$slug" "${drive_wallpaper_aliases[$slug]:-}" "${association%.*}"; do
    [[ -n "$stem" ]] && drive_wallpaper_cached "$stem" && return 0
  done
  return 1
}

# Whether Drive or the cache has an image for the theme. Uses the saved
# listing only, so listing every theme stays fast.
drive_wallpaper_available() {
  drive_wallpaper_name "$@" >/dev/null || drive_wallpaper_cached_for "$@" >/dev/null
}

drive_wallpaper_copy() {
  local name="$1" destination="$2" source target
  if [[ "$drive_wallpaper_kind" == windows ]]; then
    # wslpath -w needs an existing file.
    : >"$destination" || return 1
    source=$(windows_theme_powershell_escape "$drive_wallpaper_dir\\$name")
    target=$(windows_theme_to_windows_path "$destination") || return 1
    target=$(windows_theme_powershell_escape "$target")
    drive_wallpaper_powershell 120 \
      "\$ErrorActionPreference = 'Stop'; [IO.File]::Copy('$source', '$target', \$true)" &>/dev/null
  else
    drive_wallpaper_bounded 120 cp -- "$drive_wallpaper_dir/$name" "$destination" 2>/dev/null
  fi
}

# drive_wallpaper_resolve <slug> [associated-filename]: sets
# drive_wallpaper_path to a local copy of the theme's Drive image, copying it
# when it is new or changed. Falls back to the last copy when that fails.
# Returns 1, with drive_wallpaper_error, when there is nothing to use. Call it
# directly, not in $(...).
drive_wallpaper_resolve() {
  local slug="$1" association="${2:-}" cache name version stem file temporary old
  drive_wallpaper_error=""
  drive_wallpaper_path=""
  cache=$(drive_wallpaper_cache_dir)

  if name=$(drive_wallpaper_name "$slug" "$association"); then
    version=${drive_wallpaper_files[$name]}
    stem=${name%.*}
    file="$cache/$stem.$version.${name##*.}"
    if [[ -f "$file" ]]; then
      drive_wallpaper_path=$file
      return 0
    fi
    temporary="$cache/.fetch.$$"
    # The size check catches a partial download.
    if drive_wallpaper_copy "$name" "$temporary" \
      && (( $(wc -c <"$temporary") == ${version%-*} )) \
      && mv -f -- "$temporary" "$file"; then
      for old in "$cache/$stem".*-*.*; do
        [[ "$old" != "$file" && "${old#"$cache/$stem".}" =~ ^[0-9]+-[0-9]+\.[A-Za-z]+$ ]] \
          && rm -f -- "$old"
      done
      drive_wallpaper_path=$file
      return 0
    fi
    rm -f -- "$temporary"
    drive_wallpaper_error="could not copy $name from Google Drive"
  else
    drive_wallpaper_error="no image for $slug in Google Drive"
  fi
  drive_wallpaper_path=$(drive_wallpaper_cached_for "$slug" "$association")
}
