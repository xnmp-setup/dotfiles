#!/bin/sh
# Build plugins/minimize_bridge.cpp for the running Hyprland if needed. Run at
# compositor start. It only builds: minimize_bridge.lua loads the result the next
# time the config is read, so after a Hyprland upgrade minimize buttons work from
# the next config reload or login on.
#
# Needs a C++ compiler, pkg-config and Hyprland's headers (Arch: the hyprland
# package; NixOS: hyprland.dev in the environment). Where any is missing it does
# nothing: apps' minimize buttons then stay inert, and SUPER+H still hides.
set -eu

[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ] || exit 0
for tool in pkg-config c++ sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || exit 0
done
pkg-config --exists hyprland || exit 0

source_file=$(dirname "$(readlink -f "$0")")/plugins/minimize_bridge.cpp
[ -r "$source_file" ] || exit 0
cflags=$(pkg-config --cflags hyprland)
# Ask the compiler, not a fixed path: where the headers live varies by distro.
# shellcheck disable=SC2086 # the flags are separate words
versions=$(echo '#include <hyprland/src/version.h>' \
    | c++ -x c++ $cflags -E -dM - 2>/dev/null \
    | grep -E '^#define (GIT_COMMIT_HASH|[A-Z]+_VERSION) ') || exit 0

# Installed headers are newer than the running compositor between a package
# upgrade and the next login. The signature starts with the running commit.
commit=$(echo "$versions" | sed -n 's/^#define GIT_COMMIT_HASH *"\(.*\)"/\1/p')
case $HYPRLAND_INSTANCE_SIGNATURE in
    "$commit"_*) ;;
    *) echo "minimize_bridge: headers do not match the running Hyprland" >&2; exit 0 ;;
esac

cache=${XDG_CACHE_HOME:-$HOME/.cache}/hypr
# minimize_bridge.lua computes this same path.
plugin=$cache/minimize_bridge-$commit.so
# The commit alone misses a rebuild against newer hypr* libraries or an edit here.
key=$({ echo "$versions"; cat "$source_file"; } | sha256sum | cut -d' ' -f1)
[ -e "$plugin" ] && [ "$(cat "$plugin.key" 2>/dev/null)" = "$key" ] && exit 0

mkdir -p "$cache"
partial=$(mktemp "$cache/minimize_bridge.XXXXXX")
trap 'rm -f "$partial"' EXIT
# shellcheck disable=SC2086
c++ -std=c++26 -O2 -shared -fPIC $cflags -o "$partial" "$source_file"
# A whole file or none: a half-written plugin must never be loaded. The rename
# also leaves the copy a running Hyprland has mapped untouched.
chmod 755 "$partial"
mv "$partial" "$plugin"
echo "$key" > "$plugin.key"
for stale in "$cache"/minimize_bridge-*.so; do
    [ "$stale" = "$plugin" ] || rm -f "$stale" "$stale.key"
done
