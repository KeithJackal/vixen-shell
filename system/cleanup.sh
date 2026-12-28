#!/usr/bin/env bash
# Free space after a full Vixen installation and remove auto-installed
# packages/caches on uninstall.
#
# Usage:
#   system/cleanup.sh [repo-root] [arch]   install-time cleanup
#   system/cleanup.sh --all                uninstall-time cleanup of all
#                                          auto-installed packages
set -euo pipefail

MODE="install"
if [ "${1:-}" = "--all" ]; then
    MODE="uninstall"
    shift
fi
REPO_ROOT="${1:-}"
ARCH="${2:-}"
STATE=/var/lib/vixen-install
LIST="$STATE/auto-installed-packages.list"

say() { printf '[vixen-cleanup] %s\n' "$*"; }

detect_pm() {
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
    fi
    local ids=" ${ID:-} ${ID_LIKE:-} "
    case "$ids" in
        *" alpine "*|*" postmarketos "*) command -v apk >/dev/null 2>&1 && { echo apk; return; } ;;
        *" debian "*|*" ubuntu "*|*" linuxmint "*|*" raspbian "*) command -v apt-get >/dev/null 2>&1 && { echo apt; return; } ;;
        *" arch "*|*" endeavouros "*|*" manjaro "*|*" cachyos "*) command -v pacman >/dev/null 2>&1 && { echo pacman; return; } ;;
        *" fedora "*|*" rhel "*|*" centos "*) command -v dnf >/dev/null 2>&1 && { echo dnf; return; } ;;
        *" opensuse "*|*" suse "*|*" sles "*) command -v zypper >/dev/null 2>&1 && { echo zypper; return; } ;;
        *" void "*) command -v xbps-install >/dev/null 2>&1 && { echo xbps; return; } ;;
    esac
    for candidate in apk apt pacman dnf zypper xbps; do
        case "$candidate" in
            apk) command -v apk >/dev/null 2>&1 && { echo apk; return; } ;;
            apt) command -v apt-get >/dev/null 2>&1 && { echo apt; return; } ;;
            pacman) command -v pacman >/dev/null 2>&1 && { echo pacman; return; } ;;
            dnf) command -v dnf >/dev/null 2>&1 && { echo dnf; return; } ;;
            zypper) command -v zypper >/dev/null 2>&1 && { echo zypper; return; } ;;
            xbps) command -v xbps-install >/dev/null 2>&1 && { echo xbps; return; } ;;
        esac
    done
    echo unknown
}

PM="$(detect_pm)"

SUDO_CMD=""
if [ "$(id -u)" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        SUDO_CMD="sudo"
    fi
fi
run_root() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif [ -n "$SUDO_CMD" ]; then
        "$SUDO_CMD" "$@"
    else
        return 1
    fi
}

is_installed() {
    local pkg="$1"
    case "$PM" in
        apk)    apk info -e "$pkg" >/dev/null 2>&1 ;;
        apt)    dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed' ;;
        pacman) pacman -Q "$pkg" >/dev/null 2>&1 ;;
        dnf|zypper) rpm -q "$pkg" >/dev/null 2>&1 ;;
        xbps)   xbps-query "$pkg" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

is_safe_build_pkg() {
    local p="$1"
    case "$PM" in
        apk)
            case "$p" in g++|pkgconf|*-dev) return 0 ;; esac ;;
        apt)
            case "$p" in g++|pkg-config|pkgconf|*-dev|qt6-base-dev-tools) return 0 ;; esac ;;
        pacman)
            case "$p" in gcc|pkgconf) return 0 ;; esac ;;
        dnf|zypper)
            case "$p" in gcc-c++|pkgconf-pkg-config|*-devel) return 0 ;; esac ;;
        xbps)
            case "$p" in gcc|pkgconf|*-devel) return 0 ;; esac ;;
    esac
    return 1
}

remove_packages() {
    local -a pkgs=("$@")
    [ "${#pkgs[@]}" -gt 0 ] || return 0
    case "$PM" in
        apk)
            run_root apk del "${pkgs[@]}" || true
            ;;
        apt)
            run_root env DEBIAN_FRONTEND=noninteractive apt-get purge -y "${pkgs[@]}" || true
            run_root env DEBIAN_FRONTEND=noninteractive apt-get autoremove --purge -y || true
            ;;
        pacman)
            run_root pacman -Rns --noconfirm "${pkgs[@]}" || run_root pacman -R --noconfirm "${pkgs[@]}" || true
            ;;
        dnf)
            run_root dnf remove -y "${pkgs[@]}" || true
            run_root dnf autoremove -y || true
            ;;
        zypper)
            run_root zypper --non-interactive remove "${pkgs[@]}" || true
            ;;
        xbps)
            run_root xbps-remove -y "${pkgs[@]}" || true
            ;;
    esac
}

clean_caches() {
    case "$PM" in
        unknown) ;;
        apk)
            run_root sh -c 'rm -f /var/cache/apk/*.apk' || true
            ;;
        apt)
            run_root apt-get clean || true
            run_root sh -c 'rm -f /var/cache/apt/archives/*.deb' || true
            ;;
        pacman)
            run_root pacman -Sc --noconfirm || true
            ;;
        dnf)
            run_root dnf clean all || true
            ;;
        zypper)
            run_root zypper clean -a || true
            ;;
        xbps)
            run_root xbps-remove -O || true
            ;;
    esac
}

avail_k() { df -Pk / | awk 'NR==2 { print $4 }'; }
BEFORE_KB="$(avail_k)"

declare -a REMOVE=()
declare -a KEEP_LINES=()
if [ -f "$LIST" ]; then
    while IFS='|' read -r pm mode pkg; do
        [ -n "$pm" ] || continue
        if [ "$pm" != "$PM" ] || [ -z "$pkg" ]; then
            KEEP_LINES+=("$pm|$mode|$pkg")
            continue
        fi
        take=0
        if [ "$MODE" = "uninstall" ]; then
            take=1
        elif [ "$mode" = "build" ] && is_safe_build_pkg "$pkg"; then
            take=1
        fi
        if [ "$take" -eq 1 ] && is_installed "$pkg"; then
            REMOVE+=("$pkg")
        elif [ "$take" -eq 1 ] && ! is_installed "$pkg"; then
            # Already gone; drop stale entry.
            continue
        else
            KEEP_LINES+=("$pm|$mode|$pkg")
        fi
    done < "$LIST"
    mapfile -t REMOVE < <(printf '%s\n' "${REMOVE[@]}" | awk 'NF && !seen[$0]++')
fi

if [ "${#REMOVE[@]}" -gt 0 ]; then
    say "removing auto-installed packages ($PM): ${REMOVE[*]}"
    remove_packages "${REMOVE[@]}"
    # Re-read remaining entries: keep anything that could not be removed.
    NEW_LINES=()
    for line in "${KEEP_LINES[@]}"; do
        NEW_LINES+=("$line")
    done
    for pkg in "${REMOVE[@]}"; do
        if is_installed "$pkg"; then
            NEW_LINES+=("$PM|$( [ "$MODE" = "uninstall" ] && echo runtime || echo build )|$pkg")
        fi
    done
    if [ "${#NEW_LINES[@]}" -gt 0 ]; then
        printf '%s\n' "${NEW_LINES[@]}" > "$LIST.tmp"
        if [ "$MODE" = "uninstall" ]; then
            cp "$LIST.tmp" "$LIST" 2>/dev/null || true
        else
            run_root cp "$LIST.tmp" "$LIST" 2>/dev/null || true
        fi
        rm -f "$LIST.tmp"
    else
        if [ "$MODE" = "uninstall" ]; then
            rm -f "$LIST"
        else
            run_root rm -f "$LIST" 2>/dev/null || true
        fi
    fi
fi

clean_caches

if [ "$MODE" = "install" ] && [ -n "$REPO_ROOT" ] && [ -n "$ARCH" ]; then
    if [ -d "$REPO_ROOT/build/$ARCH" ] || [ -d "$REPO_ROOT/dist/$ARCH" ]; then
        rm -rf "$REPO_ROOT/build/$ARCH" "$REPO_ROOT/dist/$ARCH"
        rmdir "$REPO_ROOT/build" "$REPO_ROOT/dist" 2>/dev/null || true
        say "removed build artifacts: build/$ARCH dist/$ARCH"
    fi
fi

AFTER_KB="$(avail_k)"
FREED_KB=$((AFTER_KB - BEFORE_KB))
[ "$FREED_KB" -lt 0 ] && FREED_KB=0
say "cleanup complete (freed ~$((FREED_KB / 1024)) MB)"
