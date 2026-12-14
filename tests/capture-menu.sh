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

"$ms" set interval 10
"$ms" set iv_mode area
"$ms" set interval 30
"$ms" folder rec_dir
f=$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/capture/settings
[[ $(cat "$f") == $'iv_mode=area\ninterval=30\n'"rec_dir=$tmp/My Videos" ]] || fail "set: $(cat "$f")"

"$ms" | python3 -c '
import shlex, sys, xml.dom.minidom as m
d = m.parseString(sys.stdin.read())
labels = [e.getAttribute("label") for e in d.getElementsByTagName("item") + d.getElementsByTagName("menu")]
ids = [e.getAttribute("id") for e in d.getElementsByTagName("menu")]
assert len(ids) == len(set(ids)), ids
for want in ("Record screen", "Interval shots: area, 30s", "Interval images (3)", "● 30 s", "● Area", "Use the default", "it\x27s one.png"):
    assert want in labels, (want, labels)
commands = [shlex.split("".join(t.data for t in e.childNodes)) for e in d.getElementsByTagName("command")]
assert any(c[0] == "xdg-open" and c[1].endswith("it\x27s one.png") for c in commands), commands
' || fail "menu"

"$ms" folder rec_dir --default
grep -q '^rec_dir=' "$f" && fail "default not restored"
"$ms" folder nope 2>/dev/null && fail "unknown folder accepted"

# a foreign recorder can only be stopped, a reused pid is no interval run, one folder lists a file once
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/pgrep"
echo $$ > "$tmp/run/noctabox-shots-interval.pid"
"$ms" set gif_dir "$tmp/Pictures/screenshots"
out=$("$ms")
grep -q 'Stop recording' <<<"$out" || fail "foreign recorder"
grep -q 'Pause' <<<"$out" && fail "pause for a foreign recorder"
grep -q 'Stop interval' <<<"$out" && fail "reused pid counted"
[[ $(grep -c '<item label="it' <<<"$out") == 1 ]] || fail "recent file listed twice"

echo ok
