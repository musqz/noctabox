#!/usr/bin/env bash
# noctabox plugins-enable against a fake noctalia: fresh user, existing install, a plugin added later, a plugin left disabled.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/state"

cat > "$tmp/bin/noctalia" <<'STUB'
#!/usr/bin/env bash
# state file: "id enabled|disabled" per line; enable calls are logged
f=$FAKE_STATE
case "$3" in
    list) while read -r id st; do echo "$id [noctabox-dev] 0.1.0 $st requires mpv, socat"; done < "$f" ;;
    enable) echo "$4" >> "$FAKE_LOG"; sed -i "s|^$4 .*|$4 enabled|" "$f" ;;
esac
STUB
chmod +x "$tmp/bin/noctalia"

run() { FAKE_STATE=$tmp/plugins FAKE_LOG=$tmp/log XDG_STATE_HOME=$tmp/state PATH="$tmp/bin:$PATH" "$root/lib/scripts/plugins-enable"; }
enabled() { sort "$tmp/log" 2>/dev/null | tr '\n' ' '; }
check() { [[ "$(enabled)" == "$2" ]] || { echo "FAIL $1: enabled [$(enabled)] expected [$2]"; exit 1; }; }

printf 'noctabox/a disabled\nnoctabox/b disabled\n' > "$tmp/plugins"; : > "$tmp/log"
run; check "fresh user enables everything" "noctabox/a noctabox/b "

: > "$tmp/log"; run; check "second run does nothing" ""

rm -rf "$tmp/state"; printf 'noctabox/a enabled\nnoctabox/b disabled\n' > "$tmp/plugins"; : > "$tmp/log"
run; check "existing install enables nothing on its first run" ""
printf 'noctabox/a enabled\nnoctabox/b disabled\nnoctabox/c disabled\n' > "$tmp/plugins"
run; check "a plugin added later is enabled once, b stays disabled" "noctabox/c "

echo ok
