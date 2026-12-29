#!/usr/bin/env bash
# Check and automatically install missing Vixen build/runtime dependencies on
# Linux target hardware, using the host distribution's package manager.
#
# Supported package managers: apk (Alpine/postmarketOS), apt-get
# (Debian/Ubuntu), pacman (Arch/EndeavourOS/Manjaro), dnf (Fedora/RHEL),
# zypper (openSUSE), xbps-install (Void).
#
# Usage: system/deps.sh [build|runtime|all]
# Environment: VIXEN_DEPS_DRY_RUN=1 reports missing packages without installing.
set -euo pipefail

MODE="${1:-all}"

# Package specs may list alternatives with '|' (e.g. Debian t64 renames).
BUILD_PKGS_apk=(
    g++ pkgconf qt6-qtbase-dev qt6-qtdeclarative-dev
    gstreamer-dev gst-plugins-base-dev glib-dev taglib-dev
)
RUNTIME_PKGS_apk=(
    qt6-qtbase qt6-qtbase-wayland qt6-qtdeclarative qt6-qtwayland
    qt6-qtvirtualkeyboard qt6-qtsvg qt6-qtshadertools qt6-qtimageformats
    gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad
    gst-plugins-ugly gstreamer-tools libtag
    python3 py3-gobject3 gtk+3.0 webkit2gtk-4.1
    alsa-utils bluez bluez-tools dbus elogind networkmanager
)

BUILD_PKGS_apt=(
    g++ 'pkg-config|pkgconf' qt6-base-dev qt6-base-dev-tools qt6-declarative-dev
    libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev libglib2.0-dev
    libtag1-dev
)
RUNTIME_PKGS_apt=(
    'libqt6core6t64|libqt6core6' libqt6gui6 libqt6dbus6 libqt6network6
    libqt6opengl6 libqt6qml6 libqt6quick6 libqt6quickcontrols2-6
    libqt6svg6 libqt6shadertools6 libqt6waylandcompositor6 libqt6waylandclient6
    qml6-module-qtquick qml6-module-qtquick-controls
    qml6-module-qtquick-layouts qml6-module-qtquick-window
    qml6-module-qtquick-effects qml6-module-qtquick-templates
    qml6-module-qtquick-shapes qml6-module-qtquick-dialogs
    qml6-module-qtwayland-compositor qml6-module-qtquick-virtualkeyboard
    qt6-svg-plugins qt6-image-formats-plugins
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good
    gstreamer1.0-plugins-bad gstreamer1.0-plugins-ugly gstreamer1.0-tools
    'libtag2|libtag1v5'
    python3 python3-gi gir1.2-gtk-3.0 gir1.2-webkit2-4.1
    'libgtk-3-0t64|libgtk-3-0'
    alsa-utils bluez bluez-tools dbus elogind network-manager
)

BUILD_PKGS_pacman=(
    gcc pkgconf qt6-base qt6-declarative gstreamer gst-plugins-base glib2 taglib
)
RUNTIME_PKGS_pacman=(
    qt6-base qt6-declarative qt6-wayland qt6-virtualkeyboard
    qt6-svg qt6-shadertools qt6-imageformats
    gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad
    gst-plugins-ugly taglib
    python python-gobject gtk3 webkit2gtk-4.1
    alsa-utils bluez bluez-tools dbus networkmanager
)

BUILD_PKGS_dnf=(
    gcc-c++ pkgconf-pkg-config qt6-qtbase-devel qt6-qtdeclarative-devel
    gstreamer1-devel gstreamer1-plugins-base-devel glib2-devel taglib-devel
)
RUNTIME_PKGS_dnf=(
    qt6-qtbase qt6-qtdeclarative qt6-qtwayland qt6-qtvirtualkeyboard
    qt6-qtsvg qt6-qtshadertools
    gstreamer1 gstreamer1-plugins-base gstreamer1-plugins-good
    gstreamer1-plugins-bad-free gstreamer1-plugins-ugly-free taglib
    python3 python3-gobject gtk3 webkit2gtk4.1
    alsa-utils bluez bluez-tools dbus NetworkManager
)

BUILD_PKGS_zypper=(
    gcc-c++ pkgconf-pkg-config qt6-base-devel qt6-declarative-devel
    gstreamer-devel gstreamer-plugins-base-devel glib2-devel taglib-devel
)
RUNTIME_PKGS_zypper=(
    libqt6core6 libqt6gui6 libqt6dbus6 libqt6qml6 libqt6quick6
    libqt6waylandcompositor6 libqt6svg6 libqt6shadertools6
    qml6-module-qtquick qml6-module-qtquick-controls
    qml6-module-qtquick-layouts qml6-module-qtquick-window
    qml6-module-qtquick-effects qml6-module-qtwayland-compositor
    qml6-module-qtquick-virtualkeyboard
    gstreamer gstreamer-plugins-base gstreamer-plugins-good
    gstreamer-plugins-bad gstreamer-plugins-ugly taglib
    python3 python3-gobject python3-gobject-Gdk gtk3 webkit2gtk-4.1
    alsa-utils bluez bluez-tools dbus NetworkManager
)

BUILD_PKGS_xbps=(
    gcc pkgconf qt6-base-devel qt6-declarative-devel
    gstreamer1-devel gst-plugins-base1-devel glib-devel taglib-devel
)
RUNTIME_PKGS_xbps=(
    qt6-base qt6-declarative qt6-wayland qt6-virtualkeyboard
    qt6-svg qt6-shadertools qt6-imageformats
    gstreamer1 gst-plugins-base1 gst-plugins-good1 gst-plugins-bad1
    gst-plugins-ugly1 taglib
    python3 python3-gobject gtk+3 webkit2gtk webkit2gtk4.1
    alsa-utils bluez bluez-tools dbus elogind NetworkManager
)

# Audio server packages are selected dynamically so PipeWire and PulseAudio
# installations never conflict (e.g. pipewire-pulse vs pulseaudio packages).
AUDIO_PIPEWIRE_apk=(pipewire wireplumber pipewire-pulse gst-plugin-pipewire)
AUDIO_PULSE_apk=(pulseaudio pulseaudio-utils)
AUDIO_PIPEWIRE_apt=(pipewire wireplumber pipewire-pulse gstreamer1.0-pipewire)
AUDIO_PULSE_apt=(pulseaudio pulseaudio-utils)
AUDIO_PIPEWIRE_pacman=(pipewire wireplumber pipewire-pulse)
AUDIO_PULSE_pacman=(pulseaudio)
AUDIO_PIPEWIRE_dnf=(pipewire wireplumber pipewire-pulseaudio)
AUDIO_PULSE_dnf=(pulseaudio pulseaudio-utils)
AUDIO_PIPEWIRE_zypper=(pipewire wireplumber pipewire-pulseaudio)
AUDIO_PULSE_zypper=(pulseaudio pulseaudio-utils)
AUDIO_PIPEWIRE_xbps=(pipewire wireplumber pipewire-pulse)
AUDIO_PULSE_xbps=(pulseaudio)

verify_apps() {
    local failed=0 qml_ok=0 base
    echo "[vixen-deps] checking bundled app runtime dependencies ..."
    for base in /usr/lib/qt6/qml /usr/lib64/qt6/qml /usr/lib/qt5/qml /usr/lib64/qt5/qml; do
        if [ -d "$base/QtQuick" ] && [ -d "$base/QtQuick/Controls" ] && \
           [ -d "$base/QtQuick/Effects" ] && [ -d "$base/QtQuick/Window" ] && \
           [ -d "$base/QtWayland/Compositor" ] && [ -d "$base/QtWayland/Compositor/XdgShell" ] && \
           [ -d "$base/QtQuick/VirtualKeyboard" ]; then
            qml_ok=1
            break
        fi
    done
    if [ "$qml_ok" -eq 1 ]; then
        echo "[vixen-deps] app check Qt/QML apps (Files, Settings, Terminal, Notes): OK"
    else
        echo "[vixen-deps] app check Qt/QML apps: MISSING Qt Quick / QtWayland QML modules" >&2
        failed=1
    fi

    if command -v gst-inspect-1.0 >/dev/null 2>&1; then
        local -a GST_ELEMS=()
        local -A GST_SET=()
        mapfile -t GST_ELEMS < <(gst-inspect-1.0 2>/dev/null | awk -F: 'NF >= 3 { e = $2; gsub(/^[[:space:]]+/, "", e); if (e ~ /^[A-Za-z0-9_-]+$/) print e }' | sort -u)
        local ge
        for ge in "${GST_ELEMS[@]}"; do GST_SET["$ge"]=1; done
        gst_has() { [ -n "${GST_SET[$1]:-}" ]; }
        local -a music_missing=()
        gst_has playbin || music_missing+=("playbin")
        if ! { gst_has pipewiresink || gst_has autoaudiosink || gst_has alsasink; }; then
            music_missing+=("audio sink (pipewiresink/autoaudiosink/alsasink)")
        fi
        if ! { gst_has mpg123audiodec || gst_has avdec_mp3 || gst_has mad; }; then music_missing+=("MP3 decoder"); fi
        if ! { gst_has flacdec || gst_has avdec_flac; }; then music_missing+=("FLAC decoder"); fi
        if ! { gst_has vorbisdec || gst_has avdec_vorbis; }; then music_missing+=("Vorbis decoder"); fi
        if ! { gst_has opusdec || gst_has avdec_opus; }; then music_missing+=("Opus decoder"); fi
        gst_has wavparse || music_missing+=("WAV demuxer (wavparse)")
        if [ "${#music_missing[@]}" -eq 0 ]; then
            echo "[vixen-deps] app check Music (GStreamer): OK"
        else
            echo "[vixen-deps] app check Music (GStreamer): MISSING ${music_missing[*]}" >&2
            failed=1
        fi
    else
        echo "[vixen-deps] app check Music (GStreamer): MISSING gst-inspect-1.0 (GStreamer tools package)" >&2
        failed=1
    fi

    if command -v python3 >/dev/null 2>&1 && \
       python3 -c 'import gi; gi.require_version("Gtk","3.0"); gi.require_version("Gdk","3.0"); gi.require_version("WebKit2","4.1"); from gi.repository import Gtk, Gdk, GLib, WebKit2' >/dev/null 2>&1; then
        echo "[vixen-deps] app check Browser (GTK3 + WebKit2GTK 4.1): OK"
    else
        echo "[vixen-deps] app check Browser (GTK3 + WebKit2GTK 4.1): MISSING python3 PyGObject Gtk3/WebKit2 4.1 typelibs" >&2
        failed=1
    fi

    local -a helpers_missing=()
    local c
    for c in nmcli bluetoothctl amixer; do
        command -v "$c" >/dev/null 2>&1 || helpers_missing+=("$c")
    done
    local audio_client=""
    if command -v wpctl >/dev/null 2>&1; then
        audio_client="wpctl"
    elif command -v pactl >/dev/null 2>&1; then
        audio_client="pactl"
    else
        helpers_missing+=("wpctl or pactl")
    fi
    if [ "${#helpers_missing[@]}" -eq 0 ]; then
        echo "[vixen-deps] app check Settings/audio helpers (nmcli, bluetoothctl, $audio_client, amixer): OK"
    else
        echo "[vixen-deps] app check Settings/audio helpers: MISSING ${helpers_missing[*]}" >&2
        failed=1
    fi
    return "$failed"
}

detect_pm() {
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        . /etc/os-release
    fi
    local ids=" ${ID:-} ${ID_LIKE:-} "
    case "$ids" in
        *" alpine "*|*" postmarketos "*)
            if command -v apk >/dev/null 2>&1; then echo apk; return; fi ;;
        *" debian "*|*" ubuntu "*|*" linuxmint "*|*" raspbian "*)
            if command -v apt-get >/dev/null 2>&1; then echo apt; return; fi ;;
        *" arch "*|*" endeavouros "*|*" manjaro "*|*" cachyos "*)
            if command -v pacman >/dev/null 2>&1; then echo pacman; return; fi ;;
        *" fedora "*|*" rhel "*|*" centos "*)
            if command -v dnf >/dev/null 2>&1; then echo dnf; return; fi ;;
        *" opensuse "*|*" suse "*|*" sles "*)
            if command -v zypper >/dev/null 2>&1; then echo zypper; return; fi ;;
        *" void "*)
            if command -v xbps-install >/dev/null 2>&1; then echo xbps; return; fi ;;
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
declare -a BUILD_PKGS=() RUNTIME_PKGS=()
case "$PM" in
    apk)    BUILD_PKGS=("${BUILD_PKGS_apk[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_apk[@]}") ;;
    apt)    BUILD_PKGS=("${BUILD_PKGS_apt[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_apt[@]}") ;;
    pacman) BUILD_PKGS=("${BUILD_PKGS_pacman[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_pacman[@]}") ;;
    dnf)    BUILD_PKGS=("${BUILD_PKGS_dnf[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_dnf[@]}") ;;
    zypper) BUILD_PKGS=("${BUILD_PKGS_zypper[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_zypper[@]}") ;;
    xbps)   BUILD_PKGS=("${BUILD_PKGS_xbps[@]}"); RUNTIME_PKGS=("${RUNTIME_PKGS_xbps[@]}") ;;
    *)      echo "[vixen-deps] no supported package manager found; skipping $MODE dependency check" >&2; exit 0 ;;
esac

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

is_available() {
    local pkg="$1"
    case "$PM" in
        apk)    apk search -x "$pkg" >/dev/null 2>&1 ;;
        apt)    apt-cache show "$pkg" >/dev/null 2>&1 ;;
        pacman) pacman -Si "$pkg" >/dev/null 2>&1 ;;
        dnf)    dnf info "$pkg" >/dev/null 2>&1 ;;
        zypper) zypper info "$pkg" >/dev/null 2>&1 ;;
        xbps)   xbps-query -R "$pkg" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}


detect_audio_backend() {
    local forced="${VIXEN_AUDIO_BACKEND:-auto}"
    case "$forced" in
        pipewire|pulseaudio|alsa) echo "$forced"; return ;;
    esac
    local info=""
    if command -v pactl >/dev/null 2>&1; then
        info="$(pactl info 2>/dev/null || true)"
        if printf '%s\n' "$info" | grep -qiE '^Server Name:.*PipeWire'; then
            echo pipewire; return
        fi
        if printf '%s\n' "$info" | grep -qiE '^Server Name:.*pulseaudio'; then
            echo pulseaudio; return
        fi
    fi
    if pgrep -x pipewire >/dev/null 2>&1; then echo pipewire; return; fi
    if pgrep -x pulseaudio >/dev/null 2>&1; then echo pulseaudio; return; fi
    local runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    if [ -S "$runtime/pipewire-0" ]; then echo pipewire; return; fi
    if [ -S "$runtime/pulse/native" ] && ! is_installed pipewire; then
        echo pulseaudio; return
    fi
    if is_installed pipewire || is_installed pipewire-pulse || is_installed pipewire-pulseaudio; then
        echo pipewire; return
    fi
    if is_installed pulseaudio; then echo pulseaudio; return; fi
    echo pipewire
}

AUDIO_BACKEND="$(detect_audio_backend)"
AUDIO_PKGS=()
if [ "$AUDIO_BACKEND" = "pulseaudio" ]; then
    case "$PM" in
        apk)    AUDIO_PKGS=("${AUDIO_PULSE_apk[@]}") ;;
        apt)    AUDIO_PKGS=("${AUDIO_PULSE_apt[@]}") ;;
        pacman) AUDIO_PKGS=("${AUDIO_PULSE_pacman[@]}") ;;
        dnf)    AUDIO_PKGS=("${AUDIO_PULSE_dnf[@]}") ;;
        zypper) AUDIO_PKGS=("${AUDIO_PULSE_zypper[@]}") ;;
        xbps)   AUDIO_PKGS=("${AUDIO_PULSE_xbps[@]}") ;;
    esac
elif [ "$AUDIO_BACKEND" = "pipewire" ]; then
    case "$PM" in
        apk)    AUDIO_PKGS=("${AUDIO_PIPEWIRE_apk[@]}") ;;
        apt)    AUDIO_PKGS=("${AUDIO_PIPEWIRE_apt[@]}") ;;
        pacman) AUDIO_PKGS=("${AUDIO_PIPEWIRE_pacman[@]}") ;;
        dnf)    AUDIO_PKGS=("${AUDIO_PIPEWIRE_dnf[@]}") ;;
        zypper) AUDIO_PKGS=("${AUDIO_PIPEWIRE_zypper[@]}") ;;
        xbps)   AUDIO_PKGS=("${AUDIO_PIPEWIRE_xbps[@]}") ;;
    esac
fi
if [ "${#AUDIO_PKGS[@]}" -gt 0 ]; then
    echo "[vixen-deps] audio subsystem: $AUDIO_BACKEND (${AUDIO_PKGS[*]})"
else
    echo "[vixen-deps] audio subsystem: $AUDIO_BACKEND (alsa-utils only)"
fi

declare -a WANT=()
VERIFY_APPS=0
case "$MODE" in
    build) WANT=("${BUILD_PKGS[@]}") ;;
    runtime) WANT=("${RUNTIME_PKGS[@]}" "${AUDIO_PKGS[@]}") ;;
    apps) WANT=("${RUNTIME_PKGS[@]}" "${AUDIO_PKGS[@]}"); VERIFY_APPS=1 ;;
    all) WANT=("${BUILD_PKGS[@]}" "${RUNTIME_PKGS[@]}" "${AUDIO_PKGS[@]}"); VERIFY_APPS=1 ;;
    *) echo "usage: $0 [build|runtime|apps|all]" >&2; exit 2 ;;
esac

declare -a MISSING=()
for spec in "${WANT[@]}"; do
    IFS='|' read -r -a cands <<< "$spec"
    installed=0
    for c in "${cands[@]}"; do
        if is_installed "$c"; then
            installed=1
            break
        fi
    done
    [ "$installed" -eq 1 ] && continue
    chosen=""
    for c in "${cands[@]}"; do
        if is_available "$c"; then
            chosen="$c"
            break
        fi
    done
    if [ -z "$chosen" ]; then
        chosen="${cands[0]}"
    fi
    MISSING+=("$chosen")
done
# Deduplicate while preserving order
mapfile -t MISSING < <(printf '%s\n' "${MISSING[@]}" | awk 'NF && !seen[$0]++')

if [ "${#MISSING[@]}" -eq 0 ]; then
    if [ "$MODE" = "all" ]; then
        echo "[vixen-deps] all build and runtime dependencies are installed ($PM)"
    elif [ "$MODE" = "apps" ]; then
        echo "[vixen-deps] all app/runtime dependencies are installed ($PM)"
    else
        echo "[vixen-deps] all $MODE dependencies are installed ($PM)"
    fi
else
    if [ "$MODE" = "all" ]; then
        echo "[vixen-deps] missing build and runtime dependencies ($PM): ${MISSING[*]}"
    elif [ "$MODE" = "apps" ]; then
        echo "[vixen-deps] missing app/runtime dependencies ($PM): ${MISSING[*]}"
    else
        echo "[vixen-deps] missing $MODE dependencies ($PM): ${MISSING[*]}"
    fi
    if [ "${VIXEN_DEPS_DRY_RUN:-0}" = "1" ]; then
        echo "[vixen-deps] dry run: would install via $PM: ${MISSING[*]}"
        exit 0
    fi

    SUDO_CMD=""
    if [ "$(id -u)" -ne 0 ]; then
        if command -v sudo >/dev/null 2>&1; then
            SUDO_CMD="sudo"
        else
            echo "[vixen-deps] root privileges or sudo are required to install: ${MISSING[*]}" >&2
            exit 1
        fi
    fi

    run_root() {
        if [ -n "$SUDO_CMD" ]; then
            "$SUDO_CMD" "$@"
        else
            "$@"
        fi
    }

    run_install() {
        case "$PM" in
            apk)
                run_root apk add --no-progress "${MISSING[@]}"
                ;;
            apt)
                run_root env DEBIAN_FRONTEND=noninteractive apt-get update -qq || true
                run_root env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${MISSING[@]}"
                ;;
            pacman)
                run_root pacman -S --needed --noconfirm "${MISSING[@]}"
                ;;
            dnf)
                run_root dnf install -y "${MISSING[@]}"
                ;;
            zypper)
                run_root zypper --non-interactive install "${MISSING[@]}"
                ;;
            xbps)
                run_root xbps-install -y "${MISSING[@]}"
                ;;
        esac
    }

    for attempt in 1 2 3; do
        if run_install; then
            break
        fi
        if [ "$attempt" -lt 3 ]; then
            echo "[vixen-deps] $PM install failed (attempt $attempt/3); retrying in 3s ..." >&2
            sleep 3
        else
            echo "[vixen-deps] $PM install failed after 3 attempts" >&2
            exit 1
        fi
    done

    for pkg in "${MISSING[@]}"; do
        if ! is_installed "$pkg"; then
            echo "[vixen-deps] dependency still missing after install: $pkg" >&2
            exit 1
        fi
    done
    echo "[vixen-deps] installed missing $MODE dependencies ($PM): ${MISSING[*]}"
    tmp_record="/tmp/vixen-deps-record.$$"
    : > "$tmp_record"
    for pkg in "${MISSING[@]}"; do
        printf '%s|%s|%s\n' "$PM" "$MODE" "$pkg" >> "$tmp_record"
    done
    run_root mkdir -p /var/lib/vixen-install
    run_root tee -a /var/lib/vixen-install/auto-installed-packages.list < "$tmp_record" >/dev/null
    rm -f "$tmp_record"
fi

if [ "$VERIFY_APPS" -eq 1 ]; then
    if ! verify_apps; then
        exit 1
    fi
fi
