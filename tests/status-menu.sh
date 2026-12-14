#!/usr/bin/env bash
# noctabox status-menu against a throwaway home; no cleanup touches the system.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp XDG_STATE_HOME=$tmp/state XDG_RUNTIME_DIR=$tmp/run PATH=$tmp/bin:$PATH
ms=$root/lib/scripts/status-menu
fail() { echo "FAIL $1"; exit 1; }

mkdir -p "$tmp/bin" "$tmp/run/noctabox-updates" "$tmp/.local/share/Trash/files" "$tmp/.cache/mozilla" "$tmp/.cache/other"
# nothing of the machine itself is asked or changed
for c in sudo paccache journalctl flatpak snap docker du; do printf '#!/bin/sh\n' > "$tmp/bin/$c"; done
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\n[[ $1 == -Qdtq ]] && echo a || printf "a\\nb\\n"\n' > "$tmp/bin/pacman"
chmod +x "$tmp/bin/"*
printf 'one\ntwo\n' > "$tmp/run/noctabox-updates/repo"

"$ms" | python3 -c '
import sys, xml.dom.minidom as m
d = m.parseString(sys.stdin.read())
menus = [e.getAttribute("label") for e in d.getElementsByTagName("menu")]
ids = [e.getAttribute("id") for e in d.getElementsByTagName("menu")]
assert len(ids) == len(set(ids)), ids
assert "Updates (2)" in menus and "Orphans (1)" in menus, menus
' || fail "menu"

# every cleanup offered has a command
for id in $("$ms" | grep -o 'status-menu term [a-zA-Z0-9-]*' | awk '{print $3}' | grep -v '^big$'); do
    echo n | "$ms" run "$id" >/dev/null 2>&1 || fail "no job $id"
done

touch "$tmp/.local/share/Trash/files/old"
echo n | "$ms" run trash >/dev/null
[[ -f $tmp/.local/share/Trash/files/old ]] || fail "removed without a yes"
printf 'y\n\n' | "$ms" run trash >/dev/null
[[ ! -e $tmp/.local/share/Trash/files ]] || fail "trash not emptied"

# ignored names in ~/.cache stay
touch -a -d '2000-01-01' "$tmp/.cache/mozilla/keep" "$tmp/.cache/other/old"
printf 'y\n\n' | "$ms" run stale >/dev/null
[[ -f $tmp/.cache/mozilla/keep && ! -e $tmp/.cache/other/old ]] || fail "stale files"

echo ok
