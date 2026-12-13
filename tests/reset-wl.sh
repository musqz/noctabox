#!/usr/bin/env bash
# noctabox reset-wl noctalia must not leave the anchor bar pointing at a bar it removed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
nstate=$tmp/noctabox/noctalia
mkdir -p "$nstate"
printf '[bar.mine]\nenabled = true\n\n[shell]\npanel_anchor_bar = "mine"\nsetup = true\n' > "$nstate/settings.toml"
eval "$(sed -n '/^strip_state() {/,/^}/p' lib/scripts/reset-wl)"
strip_state >/dev/null
! grep -qE 'bar\.mine|panel_anchor_bar' "$nstate/settings.toml" || { echo "FAIL anchor bar left behind"; exit 1; }
grep -q '^setup = true' "$nstate/settings.toml" || { echo "FAIL other shell keys were dropped"; exit 1; }
echo ok
