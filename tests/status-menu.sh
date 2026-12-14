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
for c in expac sudo paccache journalctl flatpak snap docker du; do printf '#!/bin/sh\n' > "$tmp/bin/$c"; done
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
for id in $("$ms" | grep -o 'status-menu term [a-zA-Z0-9-]*' | awk '{print $3}' | grep -vE '^(big|updates)$'); do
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

# settings are kept in the panel's file, one line per key
f=$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/status/settings
printf '#!/bin/sh\n' > "$tmp/bin/noctabox"; chmod +x "$tmp/bin/noctabox"
"$ms" set big_pkgs 20; "$ms" set warn '#bd1e24'; "$ms" set big_pkgs 5
[[ $(cat "$f") == $'warn=#bd1e24\nbig_pkgs=5' ]] || fail "set: $(cat "$f")"
out=$("$ms")
grep -q 'label="● 5"' <<<"$out" || fail "count mark"
grep -q 'label="● Red"' <<<"$out" || fail "colour mark"
printf '#!/bin/sh\necho "a b"\n' > "$tmp/bin/yad"; chmod +x "$tmp/bin/yad"
"$ms" ignore; grep -qx 'cache_ignore=a b' "$f" || fail "ignore list"
printf '#!/bin/sh\necho " , "\n' > "$tmp/bin/yad"
"$ms" ignore; grep -q '^cache_ignore=borg .* mozilla ' "$f" || fail "empty ignore list: $(cat "$f")"

echo ok
