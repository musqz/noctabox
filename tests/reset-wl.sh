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
# what noctabox writes itself is not a difference, a change of the user is
eval "$(sed -n '/^overrides() {/,/^}/p' lib/scripts/reset-wl)"
printf '[widget.updates]\nglyph = "circle-check"\ncolor = "on_surface"\n\n[widget.launcher]\ncustom_image = "/h/.local/share/noctabox/launcher-logo-1.svg"\n\n[shell]\nsetup = true\n' > "$nstate/settings.toml"
! overrides "$nstate/settings.toml" || { echo "FAIL own writes counted"; exit 1; }
printf '[widget.launcher]\ncustom_image = "/h/mine.png"\n' > "$nstate/settings.toml"
overrides "$nstate/settings.toml" || { echo "FAIL own picture ignored"; exit 1; }
printf '[theme]\nmode = "light"\n' > "$nstate/settings.toml"
overrides "$nstate/settings.toml" || { echo "FAIL theme ignored"; exit 1; }
! overrides "$nstate/none.toml" || { echo "FAIL missing file counted"; exit 1; }
printf '[widget.screenrec]\nglyph = "camera"\ncolor = "on_surface"\ntooltip = "L:Screenshot M:Area R:Record"\n\n[widget.screenrec.actions]\nleft = "exec noctabox show-menu screenshot"\n' > "$nstate/settings.toml"
! overrides "$nstate/settings.toml" || { echo "FAIL restored camera button counted"; exit 1; }
printf "[widget.screenrec.actions]\nleft = 'exec foo'\n" > "$nstate/settings.toml"
overrides "$nstate/settings.toml" || { echo "FAIL own camera action ignored"; exit 1; }
printf '[widget.screenrec.actions]\nleft = "exec noctabox screenshot screenshot-region"\n' > "$nstate/settings.toml"
overrides "$nstate/settings.toml" || { echo "FAIL old camera action ignored"; exit 1; }
printf '[widget.launcher]\ncustom_image = "/h/my-launcher-logo-v2.png"\n' > "$nstate/settings.toml"
overrides "$nstate/settings.toml" || { echo "FAIL own logo name ignored"; exit 1; }
echo ok
