#!/usr/bin/env bash
# noctabox show-menu presses the key rc.xml binds to the menu, and says so when the bind is missing.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp XDG_CONFIG_HOME=$tmp/.config XDG_STATE_HOME=$tmp/state PATH=$tmp/bin:$PATH
fail() { echo "FAIL $1"; exit 1; }

mkdir -p "$tmp/bin" "$tmp/.config/noctabox" "$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/wallpaper-dirs"
for c in wtype notify-send; do printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' $c "$tmp" > "$tmp/bin/$c"; done
chmod +x "$tmp/bin/"*

# one key, one bind: a second bind on a key would silently replace the first
dup=$(python3 -c 'import sys, xml.etree.ElementTree as E; print(*(k.get("key") for k in E.parse(sys.argv[1]).iter("keybind")), sep="\n")' "$root/configs/noctabox/rc.xml" | sort | uniq -d)
[[ -z $dup ]] || fail "key bound twice: $dup"

cp "$root/configs/noctabox/rc.xml" "$tmp/.config/noctabox/rc.xml"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nexec "%s/lib/scripts/$1" "${@:2}"\n' "$root" > "$tmp/bin/noctabox"
printf '#!/bin/sh\necho "noctalia $*" >> "%s/calls"\n' "$tmp" > "$tmp/bin/noctalia"
# a screen of the height in $tmp/height, plus a disabled tall one
cat > "$tmp/bin/wlr-randr" <<STUB
#!/bin/sh
printf 'eDP-1 "a"\n  Enabled: yes\n  Modes:\n    1366x%s px, 60.000000 Hz (preferred, current)\n  Scale: 1.000000\nDP-9 "b"\n  Enabled: no\n  Modes:\n    3840x2160 px, 60.000000 Hz (current)\n' "\$(cat "$tmp/height")"
STUB
echo 768 > "$tmp/height"
chmod +x "$tmp/bin/"*
ui=$root/lib/scripts/ui
[[ $("$ui") == menu ]] || fail "low screen"
echo 1080 > "$tmp/height"; [[ $("$ui") == panel ]] || fail "tall screen"
# a mode without a refresh rate has no comma after px
mv "$tmp/bin/wlr-randr" "$tmp/wlr-randr.rate"
cat > "$tmp/bin/wlr-randr" <<'STUB'
#!/bin/sh
printf 'H "h"\n  Enabled: yes\n  Modes:\n    1920x1080 px (current)\n'
STUB
chmod +x "$tmp/bin/wlr-randr"; [[ $("$ui") == panel ]] || fail "no refresh rate"
mv "$tmp/wlr-randr.rate" "$tmp/bin/wlr-randr"
"$ui" menu; [[ $("$ui") == menu ]] || fail "chosen menu"
# the smallest screen decides, and a rotated one counts by its short side
cp "$tmp/bin/wlr-randr" "$tmp/wlr-randr.height"
printf '#!/bin/sh\nprintf '"'"'A "a"\\n  Enabled: yes\\n    1080x1920 px (current)\\nB "b"\\n  Enabled: yes\\n    1366x768 px (current)\\n'"'"'\n' > "$tmp/bin/wlr-randr"
chmod +x "$tmp/bin/wlr-randr"; "$ui" auto; [[ $("$ui") == menu ]] || fail "smallest screen"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/wlr-randr"; [[ $("$ui") == menu ]] || fail "no wlr-randr"
mv "$tmp/wlr-randr.height" "$tmp/bin/wlr-randr"
"$ui" panel; "$root/lib/scripts/show-menu" screenshot menu
grep -qx 'wtype -k F19' "$tmp/calls" || fail "forced menu: $(cat "$tmp/calls")"
: > "$tmp/calls"
"$root/lib/scripts/show-menu" updates
grep -qx 'noctalia msg panel-toggle noctabox/status:updates' "$tmp/calls" || fail "panel: $(cat "$tmp/calls")"
grep -q wtype "$tmp/calls" && fail "panel mode pressed a key"
out=$("$ui" pipe); grep -q '● Panels' <<<"$out" || fail "pipe menu"
"$ui" auto; echo 768 > "$tmp/height"; : > "$tmp/calls"
for m in wallpaper sessions reset places status capture screenshot updates; do
    "$root/lib/scripts/show-menu" $m || fail "no bind for $m"
done
[[ $(grep -c '^wtype -k F' "$tmp/calls") == 8 ]] || fail "keys: $(cat "$tmp/calls")"

echo '<labwc_config/>' > "$tmp/.config/noctabox/rc.xml"
: > "$tmp/calls"
"$root/lib/scripts/show-menu" status && fail "missing bind accepted"
grep -q 'reset-wl rc menu' "$tmp/calls" || fail "no hint"

# a saved wallpaper folder can be dropped
list=$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/wallpaper-dirs/dirs
printf '/a\n/a b\n' > "$list"
"$root/lib/scripts/wallpaper-menu" remove /a
[[ $(cat "$list") == '/a b' ]] || fail "remove: $(cat "$list")"

echo ok
