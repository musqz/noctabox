#!/usr/bin/env bash
# noctabox start takes the keyboard layout from localectl.
set -euo pipefail
cd "$(dirname "$0")/.."
cfg=$(mktemp -d)
trap 'rm -rf "$cfg"' EXIT
eval "$(sed -n '/^system_keyboard() {/,/^}/p' lib/scripts/start)"

# run <localectl output>: prints layout|variant|model|options
run() {
    (
        unset XKB_DEFAULT_LAYOUT XKB_DEFAULT_VARIANT XKB_DEFAULT_MODEL XKB_DEFAULT_OPTIONS
        out=$1
        localectl() { printf '%s\n' "$out"; }
        system_keyboard
        echo "${XKB_DEFAULT_LAYOUT:-}|${XKB_DEFAULT_VARIANT:-}|${XKB_DEFAULT_MODEL:-}|${XKB_DEFAULT_OPTIONS:-}"
    )
}
is() { [[ $(run "$1") == "$2" ]] || { echo "FAIL $3: $(run "$1")"; exit 1; }; }

is $'   VC Keymap: us\n  X11 Layout: us\n   X11 Model: pc105' 'us||pc105|' "one layout"
is $'  X11 Layout: us,pl\n X11 Variant: intl,' 'us,pl|intl,||grp:alt_shift_toggle' "two layouts get a toggle"
is $'  X11 Layout: us,se\n X11 Options: grp:caps_toggle' 'us,se|||grp:caps_toggle' "own toggle stays"
is $'  X11 Layout: (unset)' '|||' "unset"
is $'  X11 Layout: us,pl\n X11 Options: ctrl:nocaps' 'us,pl|||ctrl:nocaps,grp:alt_shift_toggle' "toggle added to other options"
echo "XKB_DEFAULT_LAYOUT=se" > "$cfg/environment"
is $'  X11 Layout: us\n X11 Variant: intl' '|||' "own layout in environment"
echo "# XKB_DEFAULT_LAYOUT=se" > "$cfg/environment"
is $'  X11 Layout: us' 'us|||' "commented line"
[[ $(XKB_DEFAULT_OPTIONS=ctrl:nocaps; localectl() { echo "  X11 Options: grp:caps_toggle"; }; system_keyboard; echo "$XKB_DEFAULT_OPTIONS") == ctrl:nocaps ]] || { echo "FAIL preset options"; exit 1; }
[[ $(XKB_DEFAULT_LAYOUT=de; localectl() { echo "  X11 Layout: us"; }; system_keyboard; echo "$XKB_DEFAULT_LAYOUT") == de ]] || { echo "FAIL preset layout"; exit 1; }
echo ok
