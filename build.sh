#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Vixen shell and application build script.
#
# Builds the Qt 6 Quick / Qt Wayland Compositor host, the bundled Vixen apps
# (Music, Files, Settings, Terminal, Notes) and stages the QML/UI runtime tree
# (including the optional Browser wrapper/script) for either:
#
#   x86_64   Generic Linux desktop/workstation build using host Qt 6 dev
#            packages (pkg-config), host g++ and GStreamer/TagLib for Music.
#            Hardware polling falls back gracefully when YMP-A1 sysfs/tools are
#            absent; assets resolve relative to the staged prefix
#            (dist/x86_64/bin/nura-shell -> ../share/nura-vixen).
#
#   aarch64  Meizu/YMP-A1 target build (AArch64). Uses the project's
#            `mali-build` Docker container when present (aarch64-alpine musl
#            cross compiler + Qt 6.12.1/GStreamer/TagLib sysroot under /build),
#            or an explicit cross toolchain/sysroot via AARCH64_* variables.
#            Runtime automatically uses the target's /opt/nura-qt layout, MTK
#            dual backlight nodes, ACCDET input, BlueZ/NetworkManager/
#            WirePlumber and libhybris/Mali client env when present.
#
# Usage:
#   ./build.sh --arch x86_64
#   ./build.sh --arch aarch64
#   ./build.sh --arch host          # auto-detect x86_64/aarch64
#   ./build.sh --arch x86_64 --clean
#
# Output:
#   build/<arch>/...                         intermediate moc files
#   dist/<arch>/bin/nura-shell               compositor shell executable
#   dist/<arch>/share/nura-vixen/apps/       nura-music, nura-files, nura-settings,
#                                            nura-terminal, nura-notes, QML, browser
#   dist/<arch>/share/nura-vixen/            runtime QML/icons/wallpapers/boot
#
# Run the staged build with:
#   dist/<arch>/bin/nura-shell
# (main.cpp resolves ../share/nura-vixen automatically; NURA_DATA_DIR can
# override the asset directory.)

set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
ARCH=""
CLEAN=0
CONTAINER="${NURA_BUILD_CONTAINER:-mali-build}"

usage() {
    cat <<'USAGE'
Usage: ./build.sh [--arch x86_64|aarch64|host] [--clean]

  --arch, -a ARCH   Target architecture (default: host auto-detect).
  --clean           Remove build/<arch> and dist/<arch> before building.
  -h, --help        Show this help.

Environment overrides:
  MOC=x86_64-moc             Qt 6 moc (default: auto-detected Qt 6 moc)
  CXX=g++                     x86_64 C++ compiler
  NURA_BUILD_CONTAINER=name   Docker container for aarch64 build (default: mali-build;
                              set to a non-existent name to force host cross toolchain)
  AARCH64_CXX=...             aarch64 cross compiler
  AARCH64_QT_INCLUDE=...      aarch64 Qt 6 headers root
  AARCH64_QT_LIBDIR=...       aarch64 Qt 6 libraries
  AARCH64_GST_INCLUDE=...     GStreamer headers root (Music)
  AARCH64_GLIB_INCLUDE=...    glib-2.0 include dir (Music)
  AARCH64_TAGLIB_INCLUDE=...  TagLib headers root (Music)
  AARCH64_GST_LIBDIR=...      GStreamer/TagLib libraries (Music)
USAGE
    exit "${1:-0}"
}

while [ $# -gt 0 ]; do
    case "$1" in
        --arch|-a) ARCH="${2:-}"; shift 2 ;;
        --arch=*) ARCH="${1#--arch=}"; shift ;;
        --clean) CLEAN=1; shift ;;
        -h|--help) usage 0 ;;
        *) echo "Unknown argument: $1" >&2; usage 2 ;;
    esac
done

[ -n "$ARCH" ] || ARCH="host"
case "$ARCH" in
    host)
        case "$(uname -m)" in
            x86_64|amd64) ARCH=x86_64 ;;
            aarch64|arm64) ARCH=aarch64 ;;
            *) echo "Unsupported host architecture: $(uname -m)" >&2; exit 2 ;;
        esac
        ;;
    x86_64|amd64) ARCH=x86_64 ;;
    aarch64|arm64) ARCH=aarch64 ;;
    *) echo "Unsupported --arch '$ARCH' (use x86_64 or aarch64)" >&2; exit 2 ;;
esac

BUILD="$ROOT/build/$ARCH"
DIST="$ROOT/dist/$ARCH"
SHARE="$DIST/share/nura-vixen"
APPS_DIR="$SHARE/apps"
if [ "$CLEAN" -eq 1 ]; then
    rm -rf "$BUILD" "$DIST"
fi
mkdir -p "$BUILD" "$DIST/bin"

find_moc() {
    local cand qmake_libexec=""
    if command -v qmake6 >/dev/null 2>&1; then
        qmake_libexec="$(qmake6 -query QT_INSTALL_LIBEXECS 2>/dev/null || true)"
    fi
    # Prefer Qt 6 moc explicitly: some distros expose Qt 5's `moc` first in PATH.
    for cand in "${MOC:-}" ${qmake_libexec:+"$qmake_libexec/moc"} \
                /usr/lib/qt6/moc /usr/lib/qt6/libexec/moc \
                /usr/lib64/qt6/moc /usr/lib64/qt6/libexec/moc \
                moc-qt6 moc; do
        [ -n "$cand" ] || continue
        if [ -x "$cand" ]; then
            echo "$cand"
            return 0
        elif command -v "$cand" >/dev/null 2>&1; then
            command -v "$cand"
            return 0
        fi
    done
    return 1
}

stage_runtime() {
    rm -rf "$SHARE"
    mkdir -p "$SHARE/qml" "$SHARE/apps"
    cp -a "$ROOT/qml/shell.qml" "$SHARE/shell.qml"
    cp -a "$ROOT/qml/NuraMotion.js" "$ROOT/qml/NuraContextTransition.qml" "$SHARE/qml/"
    if [ -d "$ROOT/qml/QtQuick" ]; then
        cp -a "$ROOT/qml/QtQuick" "$SHARE/qml/"
    fi
    cp -a "$ROOT/qml/apps"/*.qml "$SHARE/apps/"
    cp -a "$ROOT/apps-src/browser/nura-browser" "$SHARE/apps/nura-browser"
    cp -a "$ROOT/apps-src/browser/nura-browser.py" "$SHARE/apps/nura-browser.py"
    chmod 755 "$SHARE/apps/nura-browser" "$SHARE/apps/nura-browser.py"
    cp -a "$ROOT/assets/icons" "$SHARE/icons"
    cp -a "$ROOT/assets/wallpapers" "$SHARE/wallpapers"
    cp -a "$ROOT/assets/boot" "$SHARE/boot"
    echo "== staged runtime at $SHARE =="
}

gen_app_moc() {
    local app="$1" header="$2"
    mkdir -p "$BUILD/$app"
    ( cd "$ROOT/apps-src/$app" && "$MOC_BIN" -I"$ROOT/src" -I. -f "$header" "$header" \
        -o "$BUILD/$app/moc_${header%.h}.cpp" )
}

MOC_BIN="$(find_moc)" || { echo "Qt6 moc not found (set MOC=/path/to/moc)" >&2; exit 1; }
# Force #include "nurasystem.h" in generated output so the moc file is portable
# across standalone builds and the device /opt/nura-qt/src layout.
( cd "$ROOT/src" && "$MOC_BIN" -I. -f nurasystem.h nurasystem.h -o "$BUILD/moc_nurasystem.cpp" )
gen_app_moc music musicbackend.h
gen_app_moc files filesbackend.h
gen_app_moc settings settingsbackend.h
gen_app_moc terminal terminalbackend.h
gen_app_moc terminal terminalview.h
gen_app_moc notes notesbackend.h

stage_runtime

build_x86_64() {
    command -v pkg-config >/dev/null || { echo "pkg-config not found" >&2; exit 1; }
    local cxx="${CXX:-g++}"
    command -v "$cxx" >/dev/null || { echo "C++ compiler not found: $cxx" >&2; exit 1; }
    if ! pkg-config --exists Qt6Quick Qt6Qml Qt6Gui Qt6DBus; then
        echo "Qt 6 development packages not found via pkg-config (Qt6Quick/Qt6Qml/Qt6Gui/Qt6DBus)." >&2
        echo "Install Qt 6 base + declarative + wayland + virtualkeyboard dev packages." >&2
        exit 1
    fi
    local cflags libs
    cflags="$(pkg-config --cflags Qt6Quick Qt6Qml Qt6Gui Qt6DBus Qt6Core)"
    libs="$(pkg-config --libs Qt6Quick Qt6Qml Qt6Gui Qt6DBus Qt6Core)"
    echo "== building x86_64 nura-shell with $cxx =="
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" $cflags \
        "$ROOT/src/main.cpp" "$ROOT/src/nurasystem.cpp" "$BUILD/moc_nurasystem.cpp" \
        $libs -o "$DIST/bin/nura-shell"

    echo "== building x86_64 Vixen apps =="
    # Files
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" -I"$ROOT/apps-src/files" $cflags \
        "$ROOT/apps-src/files/main.cpp" "$ROOT/apps-src/files/filesbackend.cpp" \
        "$BUILD/files/moc_filesbackend.cpp" $libs -o "$APPS_DIR/nura-files"
    # Settings
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" -I"$ROOT/apps-src/settings" $cflags \
        "$ROOT/apps-src/settings/main.cpp" "$ROOT/apps-src/settings/settingsbackend.cpp" \
        "$BUILD/settings/moc_settingsbackend.cpp" $libs -o "$APPS_DIR/nura-settings"
    # Terminal
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" -I"$ROOT/apps-src/terminal" $cflags \
        "$ROOT/apps-src/terminal/main.cpp" "$ROOT/apps-src/terminal/terminalbackend.cpp" \
        "$ROOT/apps-src/terminal/terminalview.cpp" \
        "$BUILD/terminal/moc_terminalbackend.cpp" "$BUILD/terminal/moc_terminalview.cpp" \
        $libs -o "$APPS_DIR/nura-terminal"
    # Notes
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" -I"$ROOT/apps-src/notes" $cflags \
        "$ROOT/apps-src/notes/main.cpp" "$ROOT/apps-src/notes/notesbackend.cpp" \
        "$BUILD/notes/moc_notesbackend.cpp" $libs -o "$APPS_DIR/nura-notes"
    # Music (GStreamer + TagLib)
    if ! pkg-config --exists gstreamer-1.0 gobject-2.0 glib-2.0 taglib; then
        echo "Music build needs GStreamer and TagLib development packages (pkg-config: gstreamer-1.0 gobject-2.0 glib-2.0 taglib)." >&2
        exit 1
    fi
    local gst_cflags gst_libs
    gst_cflags="$(pkg-config --cflags gstreamer-1.0 gobject-2.0 glib-2.0 taglib)"
    gst_libs="$(pkg-config --libs gstreamer-1.0 gobject-2.0 glib-2.0 taglib) -lz"
    # shellcheck disable=SC2086
    "$cxx" -std=c++17 -O2 -fPIC -I"$ROOT/src" -I"$ROOT/apps-src/music" $cflags $gst_cflags \
        "$ROOT/apps-src/music/main.cpp" "$ROOT/apps-src/music/musicbackend.cpp" \
        "$BUILD/music/moc_musicbackend.cpp" $libs $gst_libs -o "$APPS_DIR/nura-music"
}

build_aarch64() {
    local use_container=0
    if command -v docker >/dev/null 2>&1 && \
       docker inspect "$CONTAINER" >/dev/null 2>&1; then
        use_container=1
    fi

    if [ "$use_container" -eq 1 ]; then
        echo "== building aarch64 shell + Vixen apps in container '$CONTAINER' (YMP-A1 sysroot) =="
        if ! docker exec -u "$(id -u):$(id -g)" "$CONTAINER" sh -c \
            "test -d /build/qtinclude/qt6 && test -f /build/qtlibs/libQt6Quick.so && \
             test -d /build/gstroot/usr/include/gstreamer-1.0 && test -d /build/tagroot/usr/include && \
             command -v aarch64-alpine-linux-musl-g++ >/dev/null" ; then
            echo "Container '$CONTAINER' does not provide the expected aarch64 Qt/GStreamer/TagLib sysroot." >&2
            echo "Set AARCH64_* overrides and NURA_BUILD_CONTAINER=none to use another toolchain." >&2
            exit 1
        fi
        local qinc=/build/qtinclude/qt6
        local qlib=/build/qtlibs
        local ginc=/build/gstroot/usr/include
        local glibinc=/build/gstroot/usr/lib/glib-2.0/include
        local tinc=/build/tagroot/usr/include
        local glib=/build/gstlibs
        docker exec -u "$(id -u):$(id -g)" "$CONTAINER" sh -c \
            "cd '$ROOT' && set -e
             CXX=aarch64-alpine-linux-musl-g++
             QI=\"-I$ROOT/src -I$qinc -I$qinc/QtCore -I$qinc/QtGui -I$qinc/QtQml -I$qinc/QtQuick -I$qinc/QtDBus\"
             QL=\"-L$qlib -Wl,-rpath-link,$qlib -Wl,--allow-shlib-undefined -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core\"
             \$CXX -std=c++17 -O2 -fPIC \$QI src/main.cpp src/nurasystem.cpp '$BUILD/moc_nurasystem.cpp' \$QL -o '$DIST/bin/nura-shell'
             \$CXX -std=c++17 -O2 -fPIC \$QI -I'$ROOT/apps-src/files' apps-src/files/main.cpp apps-src/files/filesbackend.cpp '$BUILD/files/moc_filesbackend.cpp' \$QL -o '$APPS_DIR/nura-files'
             \$CXX -std=c++17 -O2 -fPIC \$QI -I'$ROOT/apps-src/settings' apps-src/settings/main.cpp apps-src/settings/settingsbackend.cpp '$BUILD/settings/moc_settingsbackend.cpp' \$QL -o '$APPS_DIR/nura-settings'
             \$CXX -std=c++17 -O2 -fPIC \$QI -I'$ROOT/apps-src/terminal' apps-src/terminal/main.cpp apps-src/terminal/terminalbackend.cpp apps-src/terminal/terminalview.cpp '$BUILD/terminal/moc_terminalbackend.cpp' '$BUILD/terminal/moc_terminalview.cpp' \$QL -o '$APPS_DIR/nura-terminal'
             \$CXX -std=c++17 -O2 -fPIC \$QI -I'$ROOT/apps-src/notes' apps-src/notes/main.cpp apps-src/notes/notesbackend.cpp '$BUILD/notes/moc_notesbackend.cpp' \$QL -o '$APPS_DIR/nura-notes'
             \$CXX -std=c++17 -O2 -fPIC \$QI -I'$ROOT/apps-src/music' -I$ginc/gstreamer-1.0 -I$ginc/glib-2.0 -I$glibinc -I$tinc -I$tinc/taglib apps-src/music/main.cpp apps-src/music/musicbackend.cpp '$BUILD/music/moc_musicbackend.cpp' \$QL -L$glib -Wl,-rpath-link,$qlib:$glib -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0 -ltag -lz -o '$APPS_DIR/nura-music'"
    else
        local cxx="${AARCH64_CXX:-aarch64-linux-gnu-g++}"
        local qinc="${AARCH64_QT_INCLUDE:-}"
        local qlib="${AARCH64_QT_LIBDIR:-}"
        local ginc="${AARCH64_GST_INCLUDE:-/build/gstroot/usr/include}"
        local glibinc="${AARCH64_GLIB_INCLUDE:-/build/gstroot/usr/lib/glib-2.0/include}"
        local tinc="${AARCH64_TAGLIB_INCLUDE:-/build/tagroot/usr/include}"
        local glib="${AARCH64_GST_LIBDIR:-/build/gstlibs}"
        command -v "$cxx" >/dev/null || {
            echo "aarch64 cross compiler not found: $cxx" >&2
            echo "Provide AARCH64_CXX, or run where the project's 'mali-build' container is available." >&2
            exit 1
        }
        if [ -z "$qinc" ] || [ -z "$qlib" ]; then
            echo "Set AARCH64_QT_INCLUDE and AARCH64_QT_LIBDIR for aarch64 cross-builds." >&2
            echo "Example (YMP-A1 build container): AARCH64_QT_INCLUDE=/build/qtinclude/qt6 AARCH64_QT_LIBDIR=/build/qtlibs" >&2
            exit 1
        fi
        if [ ! -d "$ginc/gstreamer-1.0" ] || [ ! -d "$tinc/taglib" ]; then
            echo "Set AARCH64_GST_INCLUDE/AARCH64_GLIB_INCLUDE/AARCH64_TAGLIB_INCLUDE/AARCH64_GST_LIBDIR for Music cross-builds." >&2
            exit 1
        fi
        echo "== building aarch64 nura-shell + Vixen apps with $cxx =="
        local qidx=(-I"$ROOT/src" -I"$qinc" -I"$qinc/QtCore" -I"$qinc/QtGui" -I"$qinc/QtQml" -I"$qinc/QtQuick" -I"$qinc/QtDBus")
        local qlink=(-L"$qlib" -Wl,-rpath-link,"$qlib" -Wl,--allow-shlib-undefined -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core)
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" \
            "$ROOT/src/main.cpp" "$ROOT/src/nurasystem.cpp" "$BUILD/moc_nurasystem.cpp" \
            "${qlink[@]}" -o "$DIST/bin/nura-shell"
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" -I"$ROOT/apps-src/files" \
            "$ROOT/apps-src/files/main.cpp" "$ROOT/apps-src/files/filesbackend.cpp" \
            "$BUILD/files/moc_filesbackend.cpp" "${qlink[@]}" -o "$APPS_DIR/nura-files"
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" -I"$ROOT/apps-src/settings" \
            "$ROOT/apps-src/settings/main.cpp" "$ROOT/apps-src/settings/settingsbackend.cpp" \
            "$BUILD/settings/moc_settingsbackend.cpp" "${qlink[@]}" -o "$APPS_DIR/nura-settings"
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" -I"$ROOT/apps-src/terminal" \
            "$ROOT/apps-src/terminal/main.cpp" "$ROOT/apps-src/terminal/terminalbackend.cpp" \
            "$ROOT/apps-src/terminal/terminalview.cpp" \
            "$BUILD/terminal/moc_terminalbackend.cpp" "$BUILD/terminal/moc_terminalview.cpp" \
            "${qlink[@]}" -o "$APPS_DIR/nura-terminal"
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" -I"$ROOT/apps-src/notes" \
            "$ROOT/apps-src/notes/main.cpp" "$ROOT/apps-src/notes/notesbackend.cpp" \
            "$BUILD/notes/moc_notesbackend.cpp" "${qlink[@]}" -o "$APPS_DIR/nura-notes"
        "$cxx" -std=c++17 -O2 -fPIC "${qidx[@]}" -I"$ROOT/apps-src/music" \
            -I"$ginc/gstreamer-1.0" -I"$ginc/glib-2.0" -I"$glibinc" -I"$tinc" -I"$tinc/taglib" \
            "$ROOT/apps-src/music/main.cpp" "$ROOT/apps-src/music/musicbackend.cpp" \
            "$BUILD/music/moc_musicbackend.cpp" "${qlink[@]}" \
            -L"$glib" -Wl,-rpath-link,"$qlib:$glib" -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0 -ltag -lz \
            -o "$APPS_DIR/nura-music"
    fi
}

case "$ARCH" in
    x86_64) build_x86_64 ;;
    aarch64) build_aarch64 ;;
esac

if command -v file >/dev/null 2>&1; then
    file "$DIST/bin/nura-shell" "$APPS_DIR"/nura-{music,files,settings,terminal,notes}
fi
echo "== build OK: $DIST/bin/nura-shell + apps =="
echo "   runtime assets: $SHARE"
echo "   apps: $APPS_DIR"
echo "   run: $DIST/bin/nura-shell"
