#!/usr/bin/env bash
# Shellcheck, Python syntax and XML syntax of the tracked files.
set -euo pipefail
cd "$(dirname "$0")/.."

sh=() py=()
while IFS= read -r -d '' f; do
    IFS= read -r first < "$f" 2>/dev/null || true
    case $first in
        '#!'*python*) py+=("$f") ;;
        '#!'*bash|'#!'*'bash '*|'#!'*/sh|'#!'*'/sh '*|'#!'*'env sh') sh+=("$f") ;;
    esac
    first=
done < <(git ls-files -z -- . ':!*.png' ':!*.jpg' ':!docs')

# SC2336: cp -r is fine, this is Linux only
shellcheck -S warning -e SC2336 "${sh[@]}"
# these have no shebang
shellcheck -S warning -e SC2336 -s bash configs/mabox-noctalia-ce/{autostart,shutdown}

python3 - "${py[@]}" <<'PY'
import subprocess, sys
import xml.dom.minidom
for path in sys.argv[1:]:
    compile(open(path, "rb").read(), path, "exec")
xml_files = subprocess.check_output(["git", "ls-files", "-z", "*.xml", "*.xml.all", "*.svg", ":!docs"], text=True)
for path in filter(None, xml_files.split("\0")):
    try:
        xml.dom.minidom.parse(path)
    except Exception as e:
        sys.exit(f"{path}: {e}")
PY
echo "ok: ${#sh[@]} shell, ${#py[@]} python"
