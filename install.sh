#!/usr/bin/env bash
# Install the packages noctabox needs, then build and install noctabox itself.
# Already installed packages are skipped; noctabox is rebuilt on every run.
# Without a login manager it offers greetd with the Noctalia greeter.
# --uninstall removes only the packages this script installed.
# --reset-config backs up and overwrites the user config with the one in this repo.
# --save-config backs up the user config without changing it.
# --sync-configs copies edited live config files back into this repo.
# --recover-profile [timestamp] restores the newest --reset-config backup, or the one with the given timestamp
# (also --save-config copies).
set -euo pipefail

dir=$(dirname "$(readlink -f "$0")")
data="${XDG_DATA_HOME:-$HOME/.local/share}/noctabox"
state="$data/installed"
read_list() { grep -v '^\s*\(#\|$\)' "$1"; }

conf="$HOME/.config"
backup_config() {
    local tag=${1:-bak} d=$conf/noctabox bak
    [[ -d $d ]] || return 0
    bak=$d.$tag-$(date +%Y%m%d-%H%M%S)
    cp -a "$d" "$bak" || { rm -rf "$bak"; echo "Backup of $d failed; nothing changed." >&2; exit 1; }
    echo "Backup: $bak"
}

case ${1:-} in
    "") ;;
    --save-config)
        [[ -d $conf/noctabox ]] || { echo "Nothing to save." >&2; exit 1; }
        backup_config save
        exit 0 ;;
    --sync-configs)
        git -C "$dir" rev-parse --git-dir >/dev/null 2>&1 || { echo "$dir is not a git checkout." >&2; exit 1; }
        n=0
        while IFS= read -r -d '' f; do
            live=${f#configs/}
            [[ $live != noctalia/* ]] || live=noctabox/$live
            live="$conf/$live"
            [[ -f $live ]] && ! cmp -s "$live" "$dir/$f" || continue
            cp "$live" "$dir/$f"
            echo "synced ${f#configs/}"
            n=$((n + 1))
        done < <(git -C "$dir" ls-files -z configs/noctabox configs/noctalia | grep -zv "autostart.local$")
        (( n )) && echo "Review with: git -C $dir diff" || echo "No changes."
        exit 0 ;;
    --recover-profile)
        pick=${2:-$(ls -1d "$conf"/noctabox.bak-* 2>/dev/null | sed 's/.*\.bak-//' | sort | tail -n1 || true)}
        tag=
        for t in bak save; do
            [[ $pick =~ ^[0-9]{8}-[0-9]{6}$ && -d $conf/noctabox.$t-$pick ]] && { tag=$t; break; }
        done
        if [[ -z $tag ]]; then
            echo "No backup${2:+ $2}. Available:" >&2
            ls -1d "$conf"/noctabox.{bak,save}-* 2>/dev/null | sed 's|.*/noctabox\.|  |' >&2 || true
            exit 1
        fi
        backup_config
        rm -rf "$conf/noctabox"
        cp -a "$conf/noctabox.$tag-$pick" "$conf/noctabox"
        labwc --reconfigure >/dev/null 2>&1 || true
        echo "Config restored from $tag-$pick. Log out and back in to apply it all."
        exit 0 ;;
    --uninstall)
        [[ -s $state ]] || { echo "Nothing recorded in $state"; exit 0; }
        mapfile -t pkgs < <(while read -r p; do pacman -Qq "$p" 2>/dev/null; done < "$state")
        # first: without noctabox the greeter preselects a missing session
        if [[ -f ${XDG_STATE_HOME:-$HOME/.local/state}/noctabox/previous-login-manager ]]; then
            "$dir/lib/scripts/extras" restore-login || echo "Login manager unchanged." >&2
        fi
        (( ${#pkgs[@]} )) && sudo pacman -Rns "${pkgs[@]}"
        rm -f "$state"
        exit 0 ;;
    --reset-config)
        backup_config
        # Copied over, not replaced: playlists, sessions and the rest of your files stay.
        mkdir -p "$conf/noctabox/noctalia"
        (cd "$dir/configs/noctabox" && tar -cf - --exclude=./plugins .) | tar -xf - -C "$conf/noctabox"
        chmod 755 "$conf/noctabox/autostart"
        cp -rf "$dir/configs/noctalia/." "$conf/noctabox/noctalia/"
        labwc --reconfigure >/dev/null 2>&1 || true
        echo "Config reset from $dir/configs. Log out and back in to apply it all."
        exit 0 ;;
    *) echo "usage: ${0##*/} [--uninstall|--reset-config|--save-config|--sync-configs|--recover-profile [timestamp]]" >&2; exit 2 ;;
esac

mkdir -p "$(dirname "$state")"
record() { printf '%s\n' "$@" >> "$state"; }

mapfile -t repo < <(read_list "$dir/lists/pacman.txt")

missing() { pacman -T "$@" || true; }

mapfile -t need_repo < <(missing "${repo[@]}")

if (( ${#need_repo[@]} )); then
    echo "Installing: ${need_repo[*]}"
    sudo pacman -S --needed "${need_repo[@]}"
    record "${need_repo[@]}"
fi

# Needed by makepkg; not recorded, --uninstall leaves them.
sudo pacman -S --needed base-devel git

tmp=
built=()
trap '[[ -z $tmp ]] || rm -rf "$tmp"' EXIT

mapfile -t aur < <(read_list "$dir/lists/aur.txt")
mapfile -t need_aur < <(missing "${aur[@]}")
if (( ${#need_aur[@]} )); then
    echo "Installing from the AUR: ${need_aur[*]}"
    if helper=$(command -v paru || command -v yay); then
        "$helper" -S --needed "${need_aur[@]}"
        record "${need_aur[@]}"
    else
        for p in "${need_aur[@]}"; do
            tmp=$(mktemp -d)
            git clone --depth 1 "https://aur.archlinux.org/$p.git" "$tmp/src"
            (cd "$tmp/src" && makepkg -si)
            record "$p"
            rm -rf "$tmp"; tmp=
        done
    fi
fi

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
echo "Building noctabox"
new=; pacman -Qq noctabox >/dev/null 2>&1 || new=1
# Build the working tree in a temp folder: packaging/ can hold an old tarball and an old src/, and makepkg prefers both.
pkgver=$(sed -n 's/^pkgver=//p' "$dir/packaging/PKGBUILD")
[[ $pkgver =~ ^[0-9A-Za-z._+-]+$ ]] || { echo "cannot read pkgver from packaging/PKGBUILD" >&2; exit 1; }
tmp=$(mktemp -d)
(cd "$dir" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' f; do [[ -e $f ]] && printf '%s\0' "$f"; done \
    | tar --null -T - --transform "s,^,noctabox-$pkgver/," -czf "$tmp/noctabox-$pkgver.tar.gz")
cp "$dir"/packaging/PKGBUILD "$dir"/packaging/*.install "$tmp/"
(cd "$tmp" && makepkg -fsi --skipchecksums)
[[ -z $new ]] || record noctabox
al=$conf/noctabox/autostart.local
if [[ -d $conf/noctabox && ! -e $al ]]; then
    cp "$dir/configs/noctabox/autostart.local" "$al"
    al_new=1
fi

# ly is enabled per tty, without the display-manager.service link
has_login=
if [[ -L /etc/systemd/system/display-manager.service ]] \
    || compgen -G '/etc/systemd/system/*.wants/ly@*.service' >/dev/null; then has_login=1; fi

report() {
    local opt=() p
    echo; echo "Install summary"
    echo "[done] repo packages: ${#need_repo[@]} installed, $(( ${#repo[@]} - ${#need_repo[@]} )) already present"
    echo "[done] AUR packages: ${#need_aur[@]} installed, $(( ${#aur[@]} - ${#need_aur[@]} )) already present"
    echo "[done] GitHub builds: ${built[*]:-none, all present}"
    echo "[done] noctabox package built and installed"
    [[ -z ${al_new:-} ]] || echo "[done] created $al from the template"
    echo; echo "To do by hand"
    [[ -f $conf/noctabox/autostart ]] || echo "[todo] config: cp -rn /etc/skel/.config/noctabox ~/.config/"
    local skel=/etc/skel/.config/noctabox live=$conf/noctabox src_cfg=$dir/configs/noctabox f pl out=()
    if [[ -f $live/autostart ]]; then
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
    pl=$conf/noctabox/music/yt_music_list.csv src=$dir/configs/music/yt_music_list.csv
    if [[ ! -e $pl && ! -L $pl ]]; then install -Dm644 "$src" "$pl"; echo "[done] copied the default /music playlist to $pl"
    elif ! cmp -s "$src" "$pl"; then echo "[todo] /music playlist differs from the default: meld $src $pl"; fi
    if [[ ! -f /usr/share/wayland-sessions/noctabox.desktop ]]; then echo "[todo] noctabox.desktop session file is missing: reinstall the package"
    elif [[ -n $has_login ]]; then echo "[todo] pick \"noctabox\" at the login screen"; fi
    [[ ! -f $conf/noctabox/autostart ]] || grep -q autostart.local "$conf/noctabox/autostart" \
        || echo "[todo] autostart: add the line  [ -f ~/.config/noctabox/autostart.local ] && bash ~/.config/noctabox/autostart.local &"
    grep -qv '^\s*\(#\|$\)' "$al" 2>/dev/null \
        || echo "[todo] autostart.local (optional): add personal startup programs in $al"
    if command -v kanshi >/dev/null && [[ ! -f $conf/kanshi/config ]]; then echo "[todo] kanshi needs ~/.config/kanshi/config"; fi
    if ! command -v radicale >/dev/null; then echo "[todo] calendar (optional): sudo pacman -S radicale, then noctabox calendar-setup"
    elif systemctl --user is-enabled radicale >/dev/null 2>&1; then echo "[done] calendar: radicale service enabled (Noctalia: Settings > Calendar > Local (vdir))"
    else echo "[todo] calendar (optional): run noctabox calendar-setup, then Noctalia Settings > Calendar > Local (vdir)"; fi
    for p in kitty pyradio python-pywalfox; do
        pacman -Qq "$p" >/dev/null 2>&1 || opt+=("$p")
    done
    if (( ${#opt[@]} )); then echo "[todo] optional packages not installed: ${opt[*]}"; fi
    [[ -z $has_login ]] || echo "[todo] log out and back in"
}
report
# After the report: it ends by offering a reboot.
if [[ -z $has_login ]]; then
    echo; echo "No login screen yet."
    "$dir/lib/scripts/extras" login
fi
