#!/usr/bin/env bash
# Vixen full installation / revert script for target hardware.
#
# Usage:
#   ./install.sh --install [--from-build] [--yes] [--dry-run]
#   ./install.sh --uninstall [--reboot]
#   ./install.sh --status
#   ./install.sh --check
#
# Full installation copies the compiled runtime to /opt/vixen-qt, installs the
# Vixen session/helper scripts and boot-splash assets, and makes Vixen the
# primary tty1 interface on boot. Existing desktop startup scripts, local.d
# hooks and boot splash files are backed up under /var/lib/vixen-install so
# Settings -> Debug -> Restore default desktop (or --uninstall) can restore the
# default desktop environment. Bootloader/boot partitions are never touched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
STATE=/var/lib/vixen-install
BACKUP="$STATE/backups"
ACTION=""
FROM_BUILD=0
FORCE=0
ASSUME_YES=0
DRY_RUN=0
REBOOT=0
REBUILD=1

say()  { printf '%s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<'USAGE'
Usage:
  ./install.sh --install [--from-build] [--no-build] [--yes] [--dry-run] [--force]
  ./install.sh --uninstall [--reboot]
  ./install.sh --status
  ./install.sh --check

  --install       Install Vixen as the primary boot interface (default action).
  --from-build    Use existing dist/<arch> build output (do not build automatically).
  --no-build      Do not build if build output is missing (same as --from-build).
  --rebuild       Rebuild even when dist/<arch> already exists.
  --yes, -y       Assume yes for confirmation prompts (still runs checks).
  --dry-run       Run checks and prompts without modifying the system.
  --force         Allow installation on non-aarch64 hosts (for debugging only).
  --uninstall     Remove Vixen boot integration and restore the default desktop.
  --reboot        With --uninstall: reboot immediately after restoring.
  --status        Show current installation and desktop startup state.
  --check         Check Wayland/GPU compatibility and exit.
USAGE
}

while [ $# -gt 0 ]; do
    case "$1" in
        --install|-i) ACTION=install ;;
        --uninstall|-u) ACTION=uninstall ;;
        --status) ACTION=status ;;
        --check) ACTION=check ;;
        --from-build|--no-build) FROM_BUILD=1; REBUILD=0 ;;
        --rebuild) REBUILD=1 ;;
        --yes|-y) ASSUME_YES=1 ;;
        --dry-run) DRY_RUN=1; FROM_BUILD=1; REBUILD=0 ;;
        --force) FORCE=1 ;;
        --reboot) REBOOT=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage; exit 2 ;;
    esac
    shift
done
[ -n "$ACTION" ] || ACTION=install

ask_yes_no() {
    local prompt="$1" default="${2:-n}" reply=""
    if [ "$ASSUME_YES" -eq 1 ]; then
        return 0
    fi
    while true; do
        printf '%s ' "$prompt"
        IFS= read -r reply || reply=""
        [ -n "$reply" ] || reply="$default"
        case "$reply" in
            y|Y|yes|YES) return 0 ;;
            n|N|no|NO) return 1 ;;
            *) say "Please answer y or n." ;;
        esac
    done
}

detect_arch() {
    case "$(uname -m)" in
        aarch64|arm64) echo aarch64 ;;
        x86_64|amd64) echo x86_64 ;;
        *) uname -m ;;
    esac
}

# ---------------------------------------------------------------------------
# Wayland / GPU capability check
# ---------------------------------------------------------------------------
CHECK_MISSING=()
WAYLAND_OK=0
GPU_OK=0

check_wayland_gpu() {
    CHECK_MISSING=()
    WAYLAND_OK=0
    GPU_OK=0

    local qt_wayland_plugin=0 qml_compositor=0
    local plat
    for plat in /usr/lib/qt6/plugins/platforms /usr/lib64/qt6/plugins/platforms \
                /usr/lib/qt5/plugins/platforms /usr/lib64/qt5/plugins/platforms; do
        if compgen -G "$plat/libqwayland*.so" >/dev/null 2>&1; then
            qt_wayland_plugin=1
            break
        fi
    done
    local base
    for base in /usr/lib/qt6/qml /usr/lib64/qt6/qml /usr/lib/qt5/qml /usr/lib64/qt5/qml; do
        if [ -d "$base/QtWayland/Compositor" ] && [ -d "$base/QtWayland/Compositor/XdgShell" ]; then
            qml_compositor=1
            break
        fi
    done

    local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    local active_wayland=0
    if [ -n "${WAYLAND_DISPLAY:-}" ] && [ -S "$runtime/$WAYLAND_DISPLAY" ]; then
        active_wayland=1
    fi

    local hybris_egl=0 hybris_gles=0 hybris_platform=0 mali=0
    if compgen -G "/opt/mali/lib/libEGL.so*" >/dev/null 2>&1; then hybris_egl=1; fi
    if compgen -G "/opt/mali/lib/libGLESv2.so*" >/dev/null 2>&1; then hybris_gles=1; fi
    if [ -f /opt/mali/lib/libhybris/eglplatform_fbdev.so ] || \
       [ -f /opt/mali/lib/libhybris/eglplatform_wayland.so ]; then
        hybris_platform=1
    fi
    if [ -e /dev/mali0 ] || [ -d /sys/class/misc/mali0 ]; then mali=1; fi

    local drm=0 drm_node=""
    local node
    for node in /dev/dri/renderD* /dev/dri/card*; do
        if [ -e "$node" ]; then drm=1; drm_node="$node"; break; fi
    done
    local generic_egl=0
    for node in /usr/lib/libEGL.so* /usr/lib64/libEGL.so* \
                /usr/lib/libGLESv2.so* /usr/lib64/libGLESv2.so*; do
        if [ -e "$node" ]; then generic_egl=1; break; fi
    done

    local gpu_detail wayland_detail
    if [ "$hybris_egl" -eq 1 ] && [ "$hybris_gles" -eq 1 ] && [ "$hybris_platform" -eq 1 ] && [ "$mali" -eq 1 ]; then
        GPU_OK=1
        gpu_detail="Mali GPU via libhybris EGL/GLES ($( [ -e /dev/mali0 ] && echo /dev/mali0 || echo /sys/class/misc/mali0 ))"
    elif [ "$drm" -eq 1 ] && [ "$generic_egl" -eq 1 ]; then
        GPU_OK=1
        gpu_detail="DRM device $drm_node with EGL/GLES libraries"
    else
        gpu_detail="none detected"
        CHECK_MISSING+=("GPU acceleration: no Mali/libhybris EGL or DRM render node + EGL/GLES stack detected")
    fi

    if [ "$qt_wayland_plugin" -eq 1 ] && [ "$qml_compositor" -eq 1 ] && \
       { [ "$active_wayland" -eq 1 ] || [ "$hybris_egl" -eq 1 ] || [ "$drm" -eq 1 ]; }; then
        WAYLAND_OK=1
        if [ "$active_wayland" -eq 1 ]; then
            wayland_detail="Qt Wayland platform plugin + QtWayland Compositor + active Wayland session ($runtime/$WAYLAND_DISPLAY)"
        elif [ "$hybris_egl" -eq 1 ]; then
            wayland_detail="Qt Wayland platform plugin + QtWayland Compositor + Mali/libhybris Wayland/fbdev EGL"
        else
            wayland_detail="Qt Wayland platform plugin + QtWayland Compositor + DRM display"
        fi
    else
        wayland_detail="missing one or more requirements"
        local wmissing=()
        [ "$qt_wayland_plugin" -eq 1 ] || wmissing+=("Qt Wayland platform plugin (libqwayland*.so)")
        [ "$qml_compositor" -eq 1 ] || wmissing+=("QtWayland Compositor QML module")
        [ "$active_wayland" -eq 1 ] || [ "$hybris_egl" -eq 1 ] || [ "$drm" -eq 1 ] || \
            wmissing+=("no active Wayland session, libhybris EGL or DRM display path")
        CHECK_MISSING+=("Wayland compatibility: missing ${wmissing[*]}")
    fi

    say "Wayland compatibility: $( [ "$WAYLAND_OK" -eq 1 ] && echo OK || echo MISSING ) — $wayland_detail"
    say "GPU acceleration:      $( [ "$GPU_OK" -eq 1 ] && echo OK || echo MISSING ) — $gpu_detail"
    [ "${#CHECK_MISSING[@]}" -eq 0 ]
}

show_disclaimer() {
    cat <<'EOF'

FULL INSTALLATION DISCLAIMER
----------------------------
This will modify system files so Vixen starts automatically on boot:
  * installs the Vixen runtime under /opt/vixen-qt
  * installs Vixen session/helper scripts under /usr/local and /etc/local.d
  * replaces the tty1 desktop autostart with the Vixen shell
  * installs the Vixen boot splash/logo assets under /opt/vixen-qt/boot
  * backs up replaced files under /var/lib/vixen-install so the default desktop
    can be restored later from Settings -> Debug -> Restore default desktop
    or with ./install.sh --uninstall
The existing desktop environment is NOT deleted. The bootloader, boot
partitions and preloader are never touched. Vixen user settings in
/root/.config/Vixen are preserved.
EOF
}

# ---------------------------------------------------------------------------
# Installation state helpers
# ---------------------------------------------------------------------------
OWNED_LIST="$STATE/owned-files.txt"
RESTORE_LIST="$STATE/restore-files.txt"

record_owned() {
    local target="$1"
    mkdir -p "$STATE"
    if ! grep -qxF "$target" "$OWNED_LIST" 2>/dev/null; then
        printf '%s\n' "$target" >> "$OWNED_LIST"
    fi
}

install_owned() {
    local src="$1" dst="$2"
    [ -f "$src" ] || die "Missing source file: $src"
    mkdir -p "$(dirname "$dst")"
    cp -p "$src" "$dst"
    chown root:root "$dst" 2>/dev/null || true
    record_owned "$dst"
}

install_tree_owned() {
    local src_dir="$1" dst_dir="$2" rel
    [ -d "$src_dir" ] || die "Missing source directory: $src_dir"
    while IFS= read -r -d '' rel; do
        rel="${rel#./}"
        install_owned "$src_dir/$rel" "$dst_dir/$rel"
    done < <(cd "$src_dir" && find . -type f -print0)
}

record_restore() {
    local target="$1"
    mkdir -p "$STATE"
    if grep -qF "$target|" "$RESTORE_LIST" 2>/dev/null; then
        return
    fi
    if [ -e "$target" ] || [ -L "$target" ]; then
        mkdir -p "$BACKUP$(dirname "$target")"
        cp -a "$target" "$BACKUP$target"
        printf '%s|%s\n' "$target" "$target" >> "$RESTORE_LIST"
    else
        printf '%s|-\n' "$target" >> "$RESTORE_LIST"
    fi
}

detect_desktop_profiles() {
    local f base moved=0 dormant=0
    for f in /etc/profile.d/*; do
        [ -f "$f" ] || continue
        base="$(basename "$f")"
        case "$base" in
            99-vixen-qt-tty1.sh|99-vixen-qt-tty1.sh.*) continue ;;
        esac
        grep -q '/dev/tty1' "$f" 2>/dev/null || continue
        grep -Eq 'start-|startplasma|startxfce|startsway|start-hypr|xfce4-session|gnome-session|plasma|weston|Xorg' "$f" 2>/dev/null || continue
        case "$base" in
            *.sh)
                mv -f "$f" "$f.vixen-disabled"
                printf '%s\n' "$base" >> "$STATE/relocated-profiles.txt"
                say "Disabled default desktop tty1 startup: /etc/profile.d/$base -> .vixen-disabled"
                moved=$((moved + 1))
                ;;
            *.disabled)
                printf '%s\n' "$f" >> "$STATE/dormant-profiles.txt"
                say "Recorded dormant default desktop startup: $f"
                dormant=$((dormant + 1))
                ;;
        esac
    done
    if [ "$moved" -eq 0 ] && [ "$dormant" -eq 0 ]; then
        warn "No default desktop tty1 startup script was detected in /etc/profile.d."
        say "Vixen will still be installed; --uninstall will remove Vixen's tty1 hook."
    fi
}

do_install() {
    local arch="$1" dist="$ROOT/dist/$1"
    [ -x "$dist/bin/vixen-shell" ] || die "Build output missing: $dist/bin/vixen-shell"
    [ -d "$dist/share/vixen" ] || die "Build output missing: $dist/share/vixen"
    [ -d "$ROOT/system" ] || die "Missing system integration files: $ROOT/system"

    mkdir -p "$STATE"
    touch "$OWNED_LIST" "$RESTORE_LIST" \
          "$STATE/relocated-profiles.txt" "$STATE/dormant-profiles.txt"

    local systemd_mode=0 desktop_service=""
    if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
        systemd_mode=1
        if [ -L /etc/systemd/system/display-manager.service ]; then
            desktop_service="$(basename "$(readlink -f /etc/systemd/system/display-manager.service)")"
        fi
        if [ -z "$desktop_service" ] && [ -f /usr/lib/systemd/system/plasma-mobile.service ]; then
            desktop_service="plasma-mobile.service"
        fi
    fi

    local fresh_state=0
    if [ ! -f "$STATE/install-info.txt" ]; then
        fresh_state=1
        if [ "$systemd_mode" -eq 1 ]; then
            printf 'systemd=1\n' > "$STATE/systemd-mode.txt"
            [ -n "$desktop_service" ] && printf '%s\n' "$desktop_service" > "$STATE/systemd-desktop-service.txt"
            record_restore /etc/systemd/system/display-manager.service
        else
            detect_desktop_profiles
        fi
        {
            printf 'installed=1\n'
            printf 'date=%s\n' "$(date -Iseconds)"
            printf 'arch=%s\n' "$arch"
            printf 'source=%s\n' "$ROOT"
            printf 'repo_commit=%s\n' "$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo unknown)"
            [ "$systemd_mode" -eq 1 ] && printf 'interface=systemd\n'
        } > "$STATE/install-info.txt"
    elif [ -f "$STATE/systemd-mode.txt" ]; then
        systemd_mode=1
        desktop_service="$(cat "$STATE/systemd-desktop-service.txt" 2>/dev/null || true)"
    fi

    say "Installing Vixen runtime to /opt/vixen-qt ..."
    install_owned "$dist/bin/vixen-shell" /opt/vixen-qt/vixen-shell
    chmod 755 /opt/vixen-qt/vixen-shell

    install_tree_owned "$dist/share/vixen/apps" /opt/vixen-qt/apps
    chmod 755 /opt/vixen-qt/apps/vixen-* 2>/dev/null || true
    chmod 755 /opt/vixen-qt/apps/vixen-browser /opt/vixen-qt/apps/vixen-browser.py 2>/dev/null || true

    install_tree_owned "$dist/share/vixen/qml" /opt/vixen-qt/qml
    install_tree_owned "$dist/share/vixen/icons" /opt/vixen-qt/icons
    install_tree_owned "$dist/share/vixen/wallpapers" /opt/vixen-qt/wallpapers
    install_owned "$ROOT/qml/shell.qml" /opt/vixen-qt/shell.qml
    install_owned "$ROOT/README.md" /opt/vixen-qt/README
    install_tree_owned "$ROOT/docs" /opt/vixen-qt/docs
    install_tree_owned "$ROOT/src" /opt/vixen-qt/src
    install_owned "$ROOT/qml/shell.qml" /opt/vixen-qt/src/shell.qml
    local f
    for f in "$ROOT"/qml/Vixen*.qml "$ROOT"/qml/Vixen*.js; do
        [ -f "$f" ] || continue
        install_owned "$f" "/opt/vixen-qt/src/motion/$(basename "$f")"
    done

    # Boot splash: PNG variants plus generated raw framebuffer images.
    say "Installing boot splash assets ..."
    local bootdst=/opt/vixen-qt/boot
    for f in "$ROOT"/assets/boot/splash-*.png; do
        [ -f "$f" ] || continue
        install_owned "$f" "$bootdst/$(basename "$f")"
    done
    for f in README.md update-splash-links.sh vixen-logo.png; do
        [ -f "$ROOT/assets/boot/$f" ] && install_owned "$ROOT/assets/boot/$f" "$bootdst/$f"
    done
    chmod 755 "$bootdst/update-splash-links.sh" 2>/dev/null || true
    for f in "$ROOT"/assets/boot/splash-*.png; do
        [ -f "$f" ] || continue
        local base raw
        base="$(basename "$f" .png)"
        raw="$bootdst/${base}.raw"
        mkdir -p "$bootdst"
        python3 "$ROOT/system/tools/gen_boot_splash_raw.py" "$f" "$raw"
        chmod 644 "$raw"
        record_owned "$raw"
    done
    ( VIXEN_SETTINGS_CONF="${VIXEN_SETTINGS_CONF:-/root/.config/Vixen/vixen-settings.conf}" \
      sh "$bootdst/update-splash-links.sh" >/dev/null 2>&1 || true )
    record_owned "$bootdst/boot-splash.png"
    record_owned "$bootdst/boot-splash.raw"

    # System integration scripts and hooks.
    say "Installing Vixen session / helper scripts ..."
    local base
    for f in "$ROOT"/system/usr/local/sbin/*; do
        [ -f "$f" ] || continue
        base="$(basename "$f")"
        case "$base" in
            autologin-root)
                if [ ! -e /usr/local/sbin/autologin-root ]; then
                    record_restore /usr/local/sbin/autologin-root
                    mkdir -p /usr/local/sbin
                    cp -p "$f" /usr/local/sbin/autologin-root
                    chmod 755 /usr/local/sbin/autologin-root
                fi
                ;;
            vixen-uninstall)
                mkdir -p /usr/local/sbin
                cp -p "$f" /usr/local/sbin/vixen-uninstall
                chmod 755 /usr/local/sbin/vixen-uninstall
                ;;
            *)
                record_restore "/usr/local/sbin/$base"
                mkdir -p /usr/local/sbin
                cp -p "$f" "/usr/local/sbin/$base"
                chown root:root "/usr/local/sbin/$base" 2>/dev/null || true
                chmod 755 "/usr/local/sbin/$base"
                ;;
        esac
    done
    for f in "$ROOT"/system/usr/local/bin/*; do
        [ -f "$f" ] || continue
        base="$(basename "$f")"
        record_restore "/usr/local/bin/$base"
        mkdir -p /usr/local/bin
        cp -p "$f" "/usr/local/bin/$base"
        chown root:root "/usr/local/bin/$base" 2>/dev/null || true
        chmod 755 "/usr/local/bin/$base"
    done

    if [ "$systemd_mode" -eq 0 ]; then
        for f in "$ROOT"/system/etc/local.d/*; do
            [ -f "$f" ] || continue
            base="$(basename "$f")"
            record_restore "/etc/local.d/$base"
            mkdir -p /etc/local.d
            cp -p "$f" "/etc/local.d/$base"
            chown root:root "/etc/local.d/$base" 2>/dev/null || true
            chmod 755 "/etc/local.d/$base"
        done
    fi

    if [ -f "$ROOT/system/cleanup.sh" ]; then
        cp -p "$ROOT/system/cleanup.sh" /usr/local/sbin/vixen-cleanup
        chown root:root /usr/local/sbin/vixen-cleanup 2>/dev/null || true
        chmod 755 /usr/local/sbin/vixen-cleanup
    fi

    if [ "$systemd_mode" -eq 1 ]; then
        say "Installing systemd display-manager service ..."
        install_owned "$ROOT/system/etc/systemd/system/vixen-qt.service" \
                      /etc/systemd/system/vixen-qt.service
        chmod 644 /etc/systemd/system/vixen-qt.service
        systemctl daemon-reload
        if [ -n "$desktop_service" ] && [ "$desktop_service" != "vixen-qt.service" ]; then
            systemctl disable "$desktop_service" >/dev/null 2>&1 || true
        fi
        systemctl enable vixen-qt.service >/dev/null 2>&1 || warn "Failed to enable vixen-qt.service"
    else
        install_owned "$ROOT/system/etc/profile.d/99-vixen-qt-tty1.sh" \
                      /etc/profile.d/99-vixen-qt-tty1.sh
        chown root:root /etc/profile.d/99-vixen-qt-tty1.sh 2>/dev/null || true
        chmod 755 /etc/profile.d/99-vixen-qt-tty1.sh

        # Ensure tty1 autologin is active (backup/restore /etc/inittab if changed).
        if ! grep -Eq '^tty1:.*autologin-root' /etc/inittab 2>/dev/null; then
            if grep -Eq '^tty1::respawn:/sbin/getty.*tty1' /etc/inittab 2>/dev/null; then
                record_restore /etc/inittab
                sed -i 's|^tty1::respawn:/sbin/getty.*|tty1::respawn:/sbin/getty -n -l /usr/local/sbin/autologin-root 38400 tty1 linux|' /etc/inittab
                say "Enabled tty1 root autologin in /etc/inittab"
            else
                warn "/etc/inittab has no expected tty1 getty line; autologin was not modified"
            fi
        fi

        # Ensure OpenRC local service runs the installed /etc/local.d hooks.
        if [ -d /etc/runlevels/default ] && [ ! -e /etc/runlevels/default/local ] && \
           command -v rc-update >/dev/null 2>&1; then
            record_restore /etc/runlevels/default/local
            rc-update add local default >/dev/null 2>&1 || true
        fi
    fi

    sort -u "$OWNED_LIST" -o "$OWNED_LIST"

    say
    say "Vixen installed successfully."
    say "  Runtime:   /opt/vixen-qt"
    say "  State:     $STATE"
    if [ "$systemd_mode" -eq 1 ]; then
        say "  Interface: systemd service vixen-qt.service (default desktop disabled)"
    else
        say "  Desktop profiles disabled: $(wc -l < "$STATE/relocated-profiles.txt") relocated, $(wc -l < "$STATE/dormant-profiles.txt") dormant"
    fi
    say "  Reboot to start Vixen as the primary interface on boot."
    say "  Undo later from Settings -> Debug -> Restore default desktop, or:"
    say "    /usr/local/sbin/vixen-uninstall --reboot"
}

do_uninstall() {
    [ "$(id -u)" -eq 0 ] || die "Run as root to uninstall Vixen"
    if [ ! -x /usr/local/sbin/vixen-uninstall ]; then
        die "Installed uninstall helper not found: /usr/local/sbin/vixen-uninstall"
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
        say "Dry run: would run /usr/local/sbin/vixen-uninstall $([ "$REBOOT" -eq 1 ] && echo --reboot)"
        return
    fi
    if [ "$REBOOT" -eq 1 ]; then
        exec /usr/local/sbin/vixen-uninstall --reboot
    else
        exec /usr/local/sbin/vixen-uninstall
    fi
}

show_status() {
    local arch
    arch="$(detect_arch)"
    say "Architecture: $arch"
    if [ -f "$STATE/install-info.txt" ]; then
        say "Install state: $STATE"
        sed 's/^/  /' "$STATE/install-info.txt"
        say "  Managed runtime/helper files: $(sort -u "$OWNED_LIST" 2>/dev/null | wc -l)"
        say "  Restored-on-uninstall system files: $(wc -l < "$RESTORE_LIST" 2>/dev/null || echo 0)"
        if [ -f "$STATE/systemd-mode.txt" ]; then
            say "  Systemd service: vixen-qt.service ($(systemctl is-enabled vixen-qt.service 2>/dev/null || echo unknown), $(systemctl is-active vixen-qt.service 2>/dev/null || echo inactive))"
        else
            say "  Relocated desktop profiles: $(cat "$STATE/relocated-profiles.txt" 2>/dev/null | tr '\n' ' ')"
            say "  Dormant desktop profiles: $(cat "$STATE/dormant-profiles.txt" 2>/dev/null | tr '\n' ' ')"
        fi
    else
        say "Install state: not installed (no $STATE)"
    fi
    local active=0 f
    for f in /etc/profile.d/*.sh; do
        [ -f "$f" ] || continue
        case "$f" in *99-vixen-qt-tty1.sh) continue ;; esac
        if grep -q '/dev/tty1' "$f" 2>/dev/null; then
            say "Default desktop profile active: $f"
            active=1
        fi
    done
    if [ -f /etc/profile.d/99-vixen-qt-tty1.sh ]; then
        say "Vixen tty1 profile: /etc/profile.d/99-vixen-qt-tty1.sh present"
    fi
    if [ "$active" -eq 0 ]; then
        for f in /etc/profile.d/*.disabled; do
            [ -f "$f" ] || continue
            if grep -q '/dev/tty1' "$f" 2>/dev/null; then
                say "Default desktop profile available (disabled): $f"
            fi
        done
    fi
    say
    check_wayland_gpu || true
}

check_only() {
    if check_wayland_gpu; then
        exit 0
    else
        exit 1
    fi
}

install_flow() {
    local arch dist
    arch="$(detect_arch)"
    dist="$ROOT/dist/$arch"

    if [ "$arch" != "aarch64" ] && [ "$FORCE" -ne 1 ]; then
        warn "Full installation targets Nura/YMP-A1 aarch64 hardware (detected $arch)."
        if ! ask_yes_no "Continue installation on this host anyway? [y/N]" n; then
            say "Installation cancelled."
            exit 1
        fi
    fi

    if [ "$DRY_RUN" -eq 0 ]; then
        [ "$(id -u)" -eq 0 ] || die "Full installation must be run as root (try: sudo ./install.sh --install)"
    fi

    if [ "$FROM_BUILD" -eq 0 ] && { [ "$REBUILD" -eq 1 ] || [ ! -x "$dist/bin/vixen-shell" ]; }; then
        say "Building Vixen first ..."
        "$ROOT/build.sh" --no-prompt
    fi
    if [ "$FROM_BUILD" -eq 1 ] && [ ! -x "$dist/bin/vixen-shell" ]; then
        die "Build output missing: $dist/bin/vixen-shell (run ./build.sh first)"
    fi
    if [ "$FROM_BUILD" -eq 0 ] && [ ! -x "$dist/bin/vixen-shell" ]; then
        die "Build output missing: $dist/bin/vixen-shell"
    fi

    show_disclaimer
    if ! ask_yes_no "Proceed with full installation? [y/N]" n; then
        say "Installation cancelled."
        exit 1
    fi

    say
    say "Checking runtime and bundled-app dependencies ..."
    if [ "$DRY_RUN" -eq 1 ]; then
        VIXEN_DEPS_DRY_RUN=1 "$ROOT/system/deps.sh" apps || true
    elif [ -x "$ROOT/system/deps.sh" ]; then
        "$ROOT/system/deps.sh" apps
    fi

    say
    say "Checking Wayland and GPU acceleration compatibility ..."
    if ! check_wayland_gpu; then
        say
        warn "Wayland/GPU compatibility check failed:"
        local m
        for m in "${CHECK_MISSING[@]}"; do
            say "  - $m"
        done
        say "Vixen is a Wayland compositor and needs GPU acceleration; some apps or"
        say "the shell session may not work without a compatible stack."
        if ! ask_yes_no "Continue installation anyway? [y/N]" n; then
            say "Installation cancelled."
            exit 1
        fi
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        say
        say "Dry run complete: no system files were modified."
        exit 0
    fi

    do_install "$arch"

    say
    say "Cleaning temporary build files, package caches and build-only dependencies ..."
    if [ -x "$ROOT/system/cleanup.sh" ]; then
        "$ROOT/system/cleanup.sh" "$ROOT" "$arch" || warn "Cleanup finished with warnings"
    fi
}

case "$ACTION" in
    install) install_flow ;;
    uninstall) do_uninstall ;;
    status) show_status ;;
    check) check_only ;;
esac
