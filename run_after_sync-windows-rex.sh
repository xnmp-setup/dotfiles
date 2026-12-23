#!/bin/sh
# Merge the tracked Rex settings (scripts/rex-windows/config.ini) into the
# Windows app's config.ini, which Rex applies live. Does nothing outside WSL,
# or until Rex has been installed and run once. Needs the ~/win symlink to the
# Windows profile and python3; a failed merge is reported and leaves config.ini
# alone, without failing the apply.

set -eu

[ -n "${WSL_DISTRO_NAME:-}" ] || exit 0

config=$HOME/win/AppData/Local/Superlogical/Rex/config.ini
[ -f "$config" ] || exit 0

command -v python3 >/dev/null 2>&1 || {
    printf 'windows Rex sync: skipped, python3 not found\n' >&2
    exit 0
}

scripts=${CHEZMOI_SOURCE_DIR:?run by chezmoi apply}/scripts
python3 -I "$scripts/lib/rex_windows_config.py" "$scripts/rex-windows/config.ini" "$config" ||
    printf 'windows Rex sync: skipped, config.ini left as it was\n' >&2
