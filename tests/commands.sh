#!/usr/bin/env bash
# Every "noctabox <command>" that is executed somewhere must exist in lib/scripts.
set -euo pipefail
cd "$(dirname "$0")/.."

# rc.xml and menu.xml, argv lists, units and desktop files, shell command position
calls=$(git grep -ohE \
    -e '(command(\.action)?="|<command>)noctabox [a-z-]+' \
    -e '([{\[]|"setsid", "-f",) ?"noctabox", "[a-z-]+"' \
    -e '^Exec(Start)?=(/usr/bin/)?noctabox [a-z-]+' \
    -e '(^|&& |\|\| |; |\$\(|setsid -f |exec |post_hook = "|command = "|execute=")noctabox [a-z-]+' \
    -- configs systemd lib lists)

fail=0
while read -r c; do
    [[ -x lib/scripts/$c ]] || { echo "FAIL no such command: $c"; fail=1; }
done < <(sed -E 's/.*noctabox"?,? "?//; s/"$//' <<<"$calls" | sort -u)
(( fail )) || echo "ok: $(wc -l <<<"$calls") calls"
exit "$fail"
