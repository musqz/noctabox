#!/usr/bin/env bash
# noctabox places-menu against a throwaway home and a stubbed lsblk.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME=$tmp XDG_CONFIG_HOME=$tmp/.config XDG_STATE_HOME=$tmp/.local/state PATH=$tmp/bin:$PATH
fail() { echo "FAIL $1"; exit 1; }

mkdir -p "$tmp/bin" "$tmp/Documents" "$tmp/My \"B&W\" photos" "$tmp/.config/gtk-3.0" "$tmp/.local/share/Trash/files"
data=$XDG_STATE_HOME/noctabox/noctalia/plugins/data/noctabox/places
mkdir -p "$data/quick-profiles"
cat > "$tmp/bin/lsblk" <<'STUB'
#!/usr/bin/env bash
echo '{"blockdevices":[{"name":"/dev/sda","type":"disk","children":[
{"name":"/dev/sda1","type":"part","fstype":"ext4","mountpoint":"/","size":"20G"},
{"name":"/dev/sda2","type":"part","fstype":"vfat","label":"STICK","mountpoint":null,"size":"4G"}]}]}'
STUB
chmod +x "$tmp/bin/lsblk"
printf 'file://%s/My%%20%%22B&W%%22%%20photos\nfile://%s/gone Gone\n' "$tmp" "$tmp" > "$tmp/.config/gtk-3.0/bookmarks"
touch "$tmp/it's a file.txt" "$tmp/.local/share/Trash/files/old"
printf '<bookmark href="file://%s/it%%27s%%20a%%20file.txt" modified="2026-01-01">\n' "$tmp" > "$tmp/.local/share/recently-used.xbel"
printf 'd\t%s/Documents\n' "$tmp" > "$data/quick-profiles/work.list"

"$root/lib/scripts/places-menu" project work
"$root/lib/scripts/places-menu" | python3 -c '
import shlex, sys, xml.dom.minidom as m
d = m.parseString(sys.stdin.read())
labels = [e.getAttribute("label") for e in d.getElementsByTagName("item") + d.getElementsByTagName("menu")]
commands = [shlex.split(e.getAttribute("command")) for e in d.getElementsByTagName("action")]
ids = [e.getAttribute("id") for e in d.getElementsByTagName("menu")]
assert len(ids) == len(set(ids)), ids
for want in ("Documents", "Documents/", "Trash (1)", "● work", "○ STICK  4G", "it\x27s a file.txt", "My \"B&W\" photos"):
    assert want in labels, (want, labels)
assert "Gone" not in labels and not any("sda1" in str(c) for c in commands), labels
assert ["noctabox", "places-menu", "mount", "/dev/sda2"] in commands
assert any(c[0] == "xdg-open" and c[1].endswith("it\x27s a file.txt") for c in commands)
' || fail "menu"

echo ok
