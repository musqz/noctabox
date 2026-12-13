#!/usr/bin/env bash
# noctabox cavactl must leave a config cava can load, also when it starts from cava's own commented defaults.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cfg=$tmp/cava/config
mkdir -p "$tmp/bin" "${cfg%/*}"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/pkill"
chmod +x "$tmp/bin/pkill"
run() { PATH="$tmp/bin:$PATH" XDG_CONFIG_HOME=$tmp ./noctabox cavactl "$@"; }
active() { grep -c "^$1" "$cfg" || true; }

printf "[color]\n; gradient = 0\n; gradient_color_1 = '#59cc33'\n; gradient_color_2 = '#80cc33'\n" > "$cfg"
run mode gradient
[[ $(active 'gradient = 1') == 1 && $(active 'gradient_color_[12] = ') == 2 ]] || { echo "FAIL gradient without colors"; exit 1; }

printf "[color]\ngradient = 1\ngradient_color_1 = '#111111'\ngradient_color_2 = '#222222'\n" > "$cfg"
run reload
grep -q "#111111" "$cfg" || { echo "FAIL own colors were replaced"; exit 1; }

printf "[color]\ngradient = 1\ngradient_color_1 = '#111111'\n" > "$cfg"
run framerate 60
grep -q "#111111" "$cfg" && [[ $(active 'gradient_color_2 = ') == 1 ]] || { echo "FAIL single own color"; exit 1; }

# Follow wallpaper colors on a new install, before any follow option was saved.
printf '#!/bin/sh\necho "color:#d04040"\n' > "$tmp/bin/noctalia"
chmod +x "$tmp/bin/noctalia"
PATH="$tmp/bin:$PATH" XDG_CONFIG_HOME=$tmp ./noctabox cava-theme --force || { echo "FAIL follow without cava-follow"; exit 1; }
grep -q "^gradient_color_2 = '#d04040'" "$tmp/cava/themes/noctalia" || { echo "FAIL theme colors"; exit 1; }

echo ok
