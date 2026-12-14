#!/usr/bin/env bash
# noctabox capture-menu against a throwaway home and stubbed commands.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp XDG_STATE_HOME=$tmp/state XDG_RUNTIME_DIR=$tmp/run PATH=$tmp/bin:$PATH
ms=$root/lib/scripts/capture-menu
fail() { echo "FAIL $1"; exit 1; }

mkdir -p "$tmp/bin" "$tmp/run" "$tmp/Pictures/screenshots"
cat > "$tmp/bin/noctabox" <<STUB
#!/usr/bin/env bash
case \$1 in
    capture-dir) exec "$root/lib/scripts/capture-dir" "\$2" ;;
    shots-interval) echo 3 ;;
esac
STUB
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/pgrep"
printf '#!/bin/sh\necho "%s/My Videos"\n' "$tmp" > "$tmp/bin/yad"
chmod +x "$tmp/bin/"*
touch "$tmp/Pictures/screenshots/it's one.png"

printf '#!/bin/sh\nprintf "DP-1 \\"a\\"\\n  Enabled: yes\\nHDMI-A-1 \\"b\\"\\n  Enabled: yes\\nDP-2 \\"c\\"\\n  Enabled: no\\n"\n' > "$tmp/bin/wlr-randr"
chmod +x "$tmp/bin/wlr-randr"
for i in 1 2 3 4 5 6; do touch -d "2020-01-0$i" "$tmp/Pictures/screenshots/old$i.png"; done

"$ms" set interval 30
"$ms" folder rec_dir
f=$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/capture/settings
[[ $(cat "$f") == $'interval=30\n'"rec_dir=$tmp/My Videos" ]] || fail "set: $(cat "$f")"

check() {
    python3 -c '
import shlex, sys, xml.dom.minidom as m
d = m.parseString(sys.stdin.read())
labels = [e.getAttribute("label") for e in d.getElementsByTagName("item") + d.getElementsByTagName("menu")]
ids = [e.getAttribute("id") for e in d.getElementsByTagName("menu")]
assert len(ids) == len(set(ids)), ids
commands = [" ".join(shlex.split("".join(t.data for t in e.childNodes))) for e in d.getElementsByTagName("command")]
for want in sys.argv[1:]:
    assert want in labels or want in commands, (want, labels, commands)
' "$@"
}
"$ms" shot | check "One screen" "All screens" "Timer" "Format (png)" "it's one.png" \
    "noctabox screenshot screenshot-fullscreen HDMI-A-1" "noctabox screenshot --delay 5 screenshot-region" \
    "noctabox capture-menu timer screenshot-fullscreen DP-1" || fail "screenshot menu"
[[ $("$ms" shot | grep -c 'label="old') == 4 ]] || fail "not the last five"
"$ms" shot | grep -q 'DP-2' && fail "disabled monitor offered"
"$ms" | check "Record screen" "Record one screen" "Interval and GIF" "Seconds between shots (30)..." "Make a GIF (3 images)" "Clean images (3)" \
    "Use the default" "noctabox screenrec-toggle -o DP-1" "noctabox shots-interval -a 30" || fail "record menu"

"$ms" folder rec_dir --default
grep -q '^rec_dir=' "$f" && fail "default not restored"
"$ms" folder nope 2>/dev/null && fail "unknown folder accepted"

# both menus can be open in one root menu: ids must differ across them
mkdir -p "$tmp/Videos/Recordings"; touch "$tmp/Videos/Recordings/a.mp4"
dup=$({ "$ms" shot; "$ms"; } | grep -o 'menu id="[^"]*"' | sort | uniq -d)
[[ -z $dup ]] || fail "menu ids used twice: $dup"

# typed seconds
printf '#!/bin/sh\necho 45\n' > "$tmp/bin/yad"
"$ms" every
grep -qx interval=45 "$f" || fail "typed interval"

# a foreign recorder can only be stopped, a reused pid is no interval run
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/pgrep"
echo $$ > "$tmp/run/noctabox-shots-interval.pid"
out=$("$ms")
grep -q 'Stop recording' <<<"$out" || fail "foreign recorder"
grep -q 'Pause' <<<"$out" && fail "pause for a foreign recorder"
grep -q 'Stop interval' <<<"$out" && fail "reused pid counted"

echo ok
