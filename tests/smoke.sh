#!/usr/bin/env bash
# Run in a terminal inside the session, after ./install.sh and a login.
set -uo pipefail
dir=$(dirname "$(readlink -f "$0")")/..
fail=0
check() { local what=$1; shift; "$@" >/dev/null 2>&1 || { echo "FAIL $what"; fail=1; }; }

while read -r p; do check "package $p" pacman -T "$p"; done < <(grep -hv '^\s*\(#\|$\)' "$dir"/lists/{pacman,aur}.txt)
check "package mabox-noctalia-ce" pacman -Qq mabox-noctalia-ce

for f in "$dir"/lib/scripts/*; do check "command ${f##*/}" test -x "/usr/lib/noctabox/${f##*/}"; done
for c in noctabox labwc noctalia terminator jumpapp pactl gtk-launch fittsmon-wl skippy-wl tabdock; do check "command $c" command -v "$c"; done

for u in noctabox-updates.timer noctabox-updates.path noctabox-status-warn.timer; do check "unit $u" systemctl --user is-active "$u"; done

list=$(noctalia msg plugins list 2>/dev/null) || { echo "FAIL noctalia is not running"; exit 1; }
for d in "$dir"/configs/mabox-noctalia-ce/plugins/*/; do
    d=${d%/}; id=mabox/${d##*/}
    check "plugin $id" grep -Eq "^$id .* enabled" <<<"$list"
done

(( fail )) || echo ok
exit "$fail"
