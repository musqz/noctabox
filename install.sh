#!/usr/bin/env bash
# Install the packages mabox-noctalia-ce needs, then build and install mabox-noctalia-ce itself.
# Already installed packages are skipped; mabox-noctalia-ce is rebuilt on every run.
# --uninstall removes only the packages this script installed.
# --reset-config backs up and overwrites the user config with the one in this repo.
# --save-config backs up the user config without changing it.
# --sync-configs copies edited live config files back into this repo.
# --recover-profile [timestamp] restores the newest --reset-config backup, or the one with the given timestamp
# (also --save-config copies).
set -euo pipefail

dir=$(dirname "$(readlink -f "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}/mabox-noctalia-ce"
state="$data/installed"
plugins=/usr/share/mabox-noctalia-ce/plugins
read_list() { grep -v '^\s*\(#\|$\)' "$1"; }

conf="$HOME/.config"
backup_config() {
    local tag=${1:-bak} ts d
    ts=$(date +%Y%m%d-%H%M%S)
    for d in mabox-noctalia-ce noctalia; do
        [[ -d $conf/$d ]] || continue
        cp -a "$conf/$d" "$conf/$d.$tag-$ts" || { rm -rf "$conf/$d.$tag-$ts"; echo "Backup of $conf/$d failed; nothing changed." >&2; exit 1; }
        echo "Backup: $conf/$d.$tag-$ts"
    done
}

case ${1:-} in
    "") ;;
    --save-config)
        [[ -d $conf/mabox-noctalia-ce || -d $conf/noctalia ]] || { echo "Nothing to save." >&2; exit 1; }
        backup_config save
        exit 0 ;;
    --sync-configs)
        git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || { echo "$dir is not a git checkout." >&2; exit 1; }
        n=0
        while IFS= read -r -d '' f; do
            live="$conf/${f#configs/}"
            [[ -f $live ]] && ! cmp -s "$live" "$dir/$f" || continue
            cp "$live" "$dir/$f"
            echo "synced ${f#configs/}"
            n=$((n + 1))
        done < <(git -C "$dir" ls-files -z configs/mabox-noctalia-ce configs/noctalia | grep -zv "autostart.local$")
        (( n )) && echo "Review with: git -C $dir diff" || echo "No changes."
        exit 0 ;;
    --recover-profile)
        pick=${2:-$(ls -1d "$conf"/mabox-noctalia-ce.bak-* 2>/dev/null | sed 's/.*\.bak-//' | sort | tail -n1 || true)}
        tag=
        for t in bak save; do
            [[ $pick =~ ^[0-9]{8}-[0-9]{6}$ && -d $conf/mabox-noctalia-ce.$t-$pick ]] && { tag=$t; break; }
        done
        if [[ -z $tag ]]; then
            echo "No backup${2:+ $2}. Available:" >&2
            ls -1d "$conf"/mabox-noctalia-ce.{bak,save}-* 2>/dev/null | sed 's|.*/mabox-noctalia-ce\.|  |' >&2 || true
            exit 1
        fi
        backup_config
        for d in mabox-noctalia-ce noctalia; do
            [[ -d $conf/$d.$tag-$pick ]] || continue
            rm -rf "$conf/${d:?}"
            cp -a "$conf/$d.$tag-$pick" "$conf/$d"
        done
        labwc --reconfigure >/dev/null 2>&1 || true
        echo "Config restored from $tag-$pick. Log out and back in to apply it all."
        exit 0 ;;
    --uninstall)
        for id in music colors notes status configs reset tools system sysinfo sys-info-graph keys insert capture wallpaper-dirs info quoter desk polaroids snapshot cava equalizer places crypto todo recolor agents install autostart bars sessions; do noctalia msg plugins disable "mabox/$id" >/dev/null 2>&1 || true; done
        noctalia msg plugins source remove mabox >/dev/null 2>&1 \
            || echo "Noctalia not running: run 'noctalia msg plugins source remove mabox' in the session." >&2
        [[ -s $state ]] || { echo "Nothing recorded in $state"; exit 0; }
        mapfile -t pkgs < <(while read -r p; do pacman -Qq "$p" 2>/dev/null; done < "$state")
        (( ${#pkgs[@]} )) && sudo pacman -Rns "${pkgs[@]}"
        rm -f "$state"
        exit 0 ;;
    --reset-config)
        backup_config
        rm -rf "$conf/mabox-noctalia-ce"
        mkdir -p "$conf/noctalia"
        cp -r "$dir/configs/mabox-noctalia-ce" "$conf/"
        rm -rf "$conf/mabox-noctalia-ce/plugins"
        chmod 755 "$conf/mabox-noctalia-ce/autostart"
        cp -rf "$dir/configs/noctalia/." "$conf/noctalia/"
        labwc --reconfigure >/dev/null 2>&1 || true
        echo "Config reset from $dir/configs. Log out and back in to apply it all."
        exit 0 ;;
    *) echo "usage: ${0##*/} [--uninstall|--reset-config|--save-config|--sync-configs|--recover-profile [timestamp]]" >&2; exit 2 ;;
esac

mkdir -p "$(dirname "$state")"
record() { printf '%s\n' "$@" >> "$state"; }

ver=$(pacman -Q noctalia 2>/dev/null | cut -d' ' -f2 || true)
if [[ -z $ver ]] || (( $(vercmp "$ver" 5.5) < 0 )); then
    pacman -Sl maboxlinux >/dev/null 2>&1 || { echo "noctalia 5.5+ is required: enable repo [maboxlinux] in /etc/pacman.conf." >&2; exit 1; }
fi

mapfile -t repo < <(read_list "$dir/lists/pacman.txt")

missing() {
    local p
    for p in "$@"; do pacman -Qq "$p" >/dev/null 2>&1 || echo "$p"; done
}

mapfile -t need_repo < <(missing "${repo[@]}")

if (( ${#need_repo[@]} )); then
    echo "Installing: ${need_repo[*]}"
    sudo pacman -S --needed "${need_repo[@]}"
    record "${need_repo[@]}"
fi

tmp=
built=()
trap '[[ -z $tmp ]] || rm -rf "$tmp"' EXIT
while read -r -u 3 cmd url; do
    command -v "$cmd" >/dev/null 2>&1 && continue
    echo "Building $cmd from $url"
    tmp=$(mktemp -d)
    git clone --depth 1 "$url" "$tmp/src"
    (cd "$tmp/src/packaging" && makepkg -si)
    record "$(cd "$tmp/src/packaging" && makepkg --printsrcinfo | sed -n 's/^pkgname = //p')"
    built+=("$cmd")
    rm -rf "$tmp"; tmp=
done 3< <(read_list "$dir/lists/github.txt")

for c in labwc noctalia; do
    command -v "$c" >/dev/null 2>&1 || { echo "$c is not in PATH" >&2; exit 1; }
done
echo "Building mabox-noctalia-ce"
new=; pacman -Qq mabox-noctalia-ce >/dev/null 2>&1 || new=1
# Build the working tree in a temp folder: packaging/ can hold an old tarball and an old src/, and makepkg prefers both.
pkgver=$(sed -n 's/^pkgver=//p' "$dir/packaging/PKGBUILD")
[[ $pkgver =~ ^[0-9A-Za-z._+-]+$ ]] || { echo "cannot read pkgver from packaging/PKGBUILD" >&2; exit 1; }
tmp=$(mktemp -d)
(cd "$dir" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' f; do [[ -e $f ]] && printf '%s\0' "$f"; done \
    | tar --null -T - --transform "s,^,mabox-noctalia-ce-$pkgver/," -czf "$tmp/mabox-noctalia-ce-$pkgver.tar.gz")
cp "$dir"/packaging/PKGBUILD "$dir"/packaging/*.install "$tmp/"
(cd "$tmp" && makepkg -fsi --skipchecksums)
[[ -z $new ]] || record mabox-noctalia-ce
# Existing installs: disable the old musqz/* ids and keep their data under mabox/*.
for id in music colors notes; do noctalia msg plugins disable "musqz/$id" >/dev/null 2>&1 || true; done
pdata="${XDG_STATE_HOME:-$HOME/.local/state}/noctalia/plugins/data"
[[ -d $pdata/musqz && ! -e $pdata/mabox ]] && cp -r "$pdata/musqz" "$pdata/mabox"
# Older installs: drop the copied plugins and the musqz-local source.
noctalia msg plugins source remove musqz-local >/dev/null 2>&1 || true
rm -rf "$data/plugins"
if noctalia msg plugins source add mabox path "$plugins" >/dev/null 2>&1 \
    && { noctalia msg plugins enable mabox/music; noctalia msg plugins enable mabox/colors; noctalia msg plugins enable mabox/notes; noctalia msg plugins enable mabox/status; noctalia msg plugins enable mabox/configs; noctalia msg plugins enable mabox/reset; noctalia msg plugins enable mabox/tools; noctalia msg plugins enable mabox/capture; noctalia msg plugins enable mabox/keys; noctalia msg plugins enable mabox/insert; noctalia msg plugins enable mabox/system; noctalia msg plugins enable mabox/sysinfo; noctalia msg plugins enable mabox/sys-info-graph; noctalia msg plugins enable mabox/wallpaper-dirs; noctalia msg plugins enable mabox/info; noctalia msg plugins enable mabox/polaroids; noctalia msg plugins enable mabox/snapshot; noctalia msg plugins enable mabox/cava; noctalia msg plugins enable mabox/equalizer; noctalia msg plugins enable mabox/places; noctalia msg plugins enable mabox/crypto; noctalia msg plugins enable mabox/todo; noctalia msg plugins enable mabox/recolor; noctalia msg plugins enable mabox/agents; noctalia msg plugins enable mabox/autostart; noctalia msg plugins enable mabox/bars; noctalia msg plugins enable mabox/sessions; noctalia msg plugins enable mabox/install; } >/dev/null 2>&1; then
    plugins_on=1
else
    plugins_on=0
fi

al=$conf/mabox-noctalia-ce/autostart.local
if [[ -d $conf/mabox-noctalia-ce && ! -e $al ]]; then
    cp "$dir/configs/mabox-noctalia-ce/autostart.local" "$al"
    al_new=1
fi

report() {
    local opt=() p
    echo; echo "Install summary"
    echo "[done] repo packages: ${#need_repo[@]} installed, $(( ${#repo[@]} - ${#need_repo[@]} )) already present"
    echo "[done] GitHub builds: ${built[*]:-none, all present}"
    echo "[done] mabox-noctalia-ce package built and installed"
    [[ -z ${al_new:-} ]] || echo "[done] created $al from the template"
    echo "[done] plugin source mabox: $plugins"
    if (( plugins_on )); then echo "[done] plugins mabox/music, mabox/colors, mabox/notes, mabox/status, mabox/configs, mabox/reset, mabox/tools, mabox/capture, mabox/keys, mabox/insert, mabox/system, mabox/sysinfo, mabox/sys-info-graph, mabox/wallpaper-dirs, mabox/info, mabox/polaroids, mabox/snapshot, mabox/cava, mabox/equalizer, mabox/places, mabox/crypto, mabox/todo, mabox/recolor, mabox/agents, mabox/autostart, mabox/bars, mabox/sessions and mabox/install enabled"
    else echo "[skip] plugins not enabled: noctalia not running or the source call failed"; fi

    echo; echo "To do by hand"
    [[ -d $conf/mabox-noctalia-ce ]] || echo "[todo] config: cp -rn /etc/skel/.config/mabox-noctalia-ce ~/.config/"
    if (( ! plugins_on )); then
        echo "[todo] in the session run:"
        echo "         noctalia msg plugins source add mabox path $plugins"
        echo "         noctalia msg plugins enable mabox/music"
        echo "         noctalia msg plugins enable mabox/colors"
        echo "         noctalia msg plugins enable mabox/notes"
        echo "         noctalia msg plugins enable mabox/status"
        echo "         noctalia msg plugins enable mabox/configs"
        echo "         noctalia msg plugins enable mabox/reset"
        echo "         noctalia msg plugins enable mabox/tools"
        echo "         noctalia msg plugins enable mabox/keys"
        echo "         noctalia msg plugins enable mabox/capture"
        echo "         noctalia msg plugins enable mabox/insert"
        echo "         noctalia msg plugins enable mabox/system"
        echo "         noctalia msg plugins enable mabox/sysinfo"
        echo "         noctalia msg plugins enable mabox/sys-info-graph"
        echo "         noctalia msg plugins enable mabox/info"
        echo "         noctalia msg plugins enable mabox/polaroids"
        echo "         noctalia msg plugins enable mabox/wallpaper-dirs"
        echo "         noctalia msg plugins enable mabox/equalizer"
        echo "         noctalia msg plugins enable mabox/places"
        echo "         noctalia msg plugins enable mabox/crypto"
        echo "         noctalia msg plugins enable mabox/todo"
        echo "         noctalia msg plugins enable mabox/recolor"
        echo "         noctalia msg plugins enable mabox/agents"
        if [[ -d $pdata/musqz ]]; then
            for id in music colors notes; do echo "         noctalia msg plugins disable musqz/$id"; done
        fi
    fi
    if grep -qs 'musqz/\(notes\|colors\|music\)' "$conf/mabox-noctalia-ce/rc.xml" "$conf/noctalia/config.toml"; then
        echo "[todo] keybinds or bar button still use the old plugin ids; run:"
        echo "         sed -i 's#musqz/\(notes\|colors\|music\)#mabox/\1#g' ~/.config/mabox-noctalia-ce/rc.xml ~/.config/noctalia/config.toml && labwc --reconfigure"
    fi
    local skel=/etc/skel/.config/mabox-noctalia-ce live=$conf/mabox-noctalia-ce src_cfg=$dir/configs/mabox-noctalia-ce f pl out=()
    if [[ -d $live ]]; then
        while IFS= read -r f; do
            if [[ -e $live/$f ]]; then out+=("         meld $src_cfg/$f $live/$f")
            else out+=("         cp -n $src_cfg/$f $live/$f   # new in the package"); fi
        done < <(cd "$skel" && find . -type f ! -name autostart.local ! -path './plugins/*' -print | sed 's#^\./##' | sort \
                 | while read -r f; do cmp -s "$skel/$f" "$live/$f" || echo "$f"; done)
        if (( ${#out[@]} )); then
            echo "[todo] your config differs from the package default; repo file left, yours right:"
            printf '%s\n' "${out[@]}"
        else echo "[done] config matches the package default"; fi
    fi
    if command -v mb-reset-wl >/dev/null && grep -Eq '^noctalia[[:space:]]+differs' < <(mb-reset-wl 2>/dev/null); then
        echo "[todo] bar and theme differ from the new defaults: mb-reset-wl -c noctalia to compare, mb-reset-wl noctalia to reset, then log out and in"
    fi
    pl=$conf/mabox/mb-music/yt_music_list.csv src=$dir/configs/mabox/mb-music/yt_music_list.csv
    if [[ ! -e $pl ]]; then echo "[todo] default /music playlist: mkdir -p ${pl%/*} && cp -n $src $pl"
    elif ! cmp -s "$src" "$pl"; then echo "[todo] /music playlist differs from the default: meld $src $pl"; fi
    if [[ -f /usr/share/wayland-sessions/noctalia-ce.desktop ]]; then echo "[todo] pick \"Noctalia CE\" at the login screen"
    else echo "[todo] noctalia-ce.desktop session file is missing: reinstall the package"; fi
    [[ ! -f $conf/mabox-noctalia-ce/autostart ]] || grep -q autostart.local "$conf/mabox-noctalia-ce/autostart" \
        || echo "[todo] autostart: add the line  [ -f ~/.config/mabox-noctalia-ce/autostart.local ] && bash ~/.config/mabox-noctalia-ce/autostart.local &"
    grep -qv '^\s*\(#\|$\)' "$al" 2>/dev/null \
        || echo "[todo] autostart.local (optional): add personal startup programs in $al"
    if command -v kanshi >/dev/null && [[ ! -f $conf/kanshi/config ]]; then echo "[todo] kanshi needs ~/.config/kanshi/config"; fi
    if ! command -v radicale >/dev/null; then echo "[todo] calendar (optional): sudo pacman -S radicale, then mb-calendar-setup"
    elif systemctl --user is-enabled radicale >/dev/null 2>&1; then echo "[done] calendar: radicale service enabled (Noctalia: Settings > Calendar > Local (vdir))"
    else echo "[todo] calendar (optional): run mb-calendar-setup, then Noctalia Settings > Calendar > Local (vdir)"; fi
    for p in kitty pavucontrol pix ffmpeg colormenu beautysolar-icon-theme pyradio python-pywalfox quickbox-qt; do
        pacman -Qq "$p" >/dev/null 2>&1 || opt+=("$p")
    done
    if (( ${#opt[@]} )); then echo "[todo] optional packages not installed: ${opt[*]}"; fi
    echo "[todo] log out and back in"
}
report
