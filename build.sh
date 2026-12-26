#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Vixen shell build script.
#
# Builds the Qt 6 Quick / Qt Wayland Compositor host and stages the QML/UI
# runtime tree for either:
#
#   x86_64   Generic Linux desktop/workstation build using the host Qt 6 dev
#            packages (pkg-config Qt6Quick Qt6Qml Qt6Gui Qt6DBus) and host g++.
#            Hardware polling falls back gracefully when YMP-A1 sysfs/tools are
#            absent, and assets are resolved relative to the staged prefix
#            (dist/x86_64/bin/nura-shell -> ../share/nura-vixen).
#
#   aarch64  Meizu/YMP-A1 target build (AArch64). Uses the project's
#            `mali-build` Docker container when present (aarch64-alpine musl
#            cross compiler + Qt 6.12.1 sysroot under /build), or an explicit
#            cross toolchain/sysroot via AARCH64_CXX/AARCH64_QT_INCLUDE/
#            AARCH64_QT_LIBDIR. Runtime automatically uses the target's
#            /opt/nura-qt layout, MTK dual backlight nodes, ACCDET input,
#            BlueZ/NetworkManager/WirePlumber and libhybris/Mali client env
#            when those device paths exist.
#
# Usage:
#   ./build.sh --arch x86_64
#   ./build.sh --arch aarch64
#   ./build.sh --arch host          # auto-detect x86_64/aarch64
#   ./build.sh --arch x86_64 --clean
#
# Output:
#   build/<arch>/...                intermediate objects/moc
#   dist/<arch>/bin/nura-shell      executable
#   dist/<arch>/share/nura-vixen/   runtime QML/icons/wallpapers/boot/apps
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
    sed -n '2,47p' "$0" | sed 's/^# \{0,1\}//'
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

if [ -z "$ARCH" ]; then
    ARCH="host"
fi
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
    local share="$DIST/share/nura-vixen"
    rm -rf "$share"
    mkdir -p "$share/qml"
    cp -a "$ROOT/qml/shell.qml" "$share/shell.qml"
    cp -a "$ROOT/qml/NuraMotion.js" "$ROOT/qml/NuraContextTransition.qml" "$share/qml/"
    if [ -d "$ROOT/qml/QtQuick" ]; then
        cp -a "$ROOT/qml/QtQuick" "$share/qml/"
    fi
    cp -a "$ROOT/assets/icons" "$share/icons"
    cp -a "$ROOT/assets/wallpapers" "$share/wallpapers"
    cp -a "$ROOT/assets/boot" "$share/boot"
    cp -a "$ROOT/apps" "$share/apps"
    echo "== staged runtime at $share =="
}

MOC_BIN="$(find_moc)" || { echo "Qt6 moc not found (set MOC=/path/to/moc)" >&2; exit 1; }
# Force #include "nurasystem.h" in the generated file instead of a path
# relative to the build directory, keeping the moc output portable across
# standalone builds and the device /opt/nura-qt/src layout.
( cd "$ROOT/src" && "$MOC_BIN" -I. -f nurasystem.h nurasystem.h -o "$BUILD/moc_nurasystem.cpp" )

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
}

build_aarch64() {
    local use_container=0
    if command -v docker >/dev/null 2>&1 && \
       docker inspect "$CONTAINER" >/dev/null 2>&1; then
        use_container=1
    fi

    if [ "$use_container" -eq 1 ]; then
        echo "== building aarch64 nura-shell in container '$CONTAINER' (YMP-A1 Qt sysroot) =="
        if ! docker exec -u "$(id -u):$(id -g)" "$CONTAINER" sh -c \
            "test -d /build/qtinclude/qt6 && test -f /build/qtlibs/libQt6Quick.so && command -v aarch64-alpine-linux-musl-g++ >/dev/null" ; then
            echo "Container '$CONTAINER' does not provide the expected aarch64 Qt toolchain/sysroot." >&2
            echo "Set AARCH64_CXX / AARCH64_QT_INCLUDE / AARCH64_QT_LIBDIR and unset NURA_BUILD_CONTAINER to use another toolchain." >&2
            exit 1
        fi
        local qinc=/build/qtinclude/qt6
        local qlib=/build/qtlibs
        docker exec -u "$(id -u):$(id -g)" "$CONTAINER" sh -c \
            "cd '$ROOT' && aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
                -I'$ROOT/src' -I$qinc -I$qinc/QtCore -I$qinc/QtGui -I$qinc/QtQml \
                -I$qinc/QtQuick -I$qinc/QtDBus \
                src/main.cpp src/nurasystem.cpp '$BUILD/moc_nurasystem.cpp' \
                -L$qlib -Wl,-rpath-link,$qlib -Wl,--allow-shlib-undefined \
                -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core \
                -o '$DIST/bin/nura-shell'"
    else
        local cxx="${AARCH64_CXX:-aarch64-linux-gnu-g++}"
        local qinc="${AARCH64_QT_INCLUDE:-}"
        local qlib="${AARCH64_QT_LIBDIR:-}"
        command -v "$cxx" >/dev/null || {
            echo "aarch64 cross compiler not found: $cxx" >&2
            echo "Provide AARCH64_CXX, or run where the project's 'mali-build' container is available." >&2
            exit 1
        }
        if [ -z "$qinc" ] || [ -z "$qlib" ]; then
            echo "Set AARCH64_QT_INCLUDE (Qt6 headers root) and AARCH64_QT_LIBDIR (aarch64 Qt6 libs) for aarch64 cross-builds." >&2
            echo "Example (YMP-A1 build container): AARCH64_QT_INCLUDE=/build/qtinclude/qt6 AARCH64_QT_LIBDIR=/build/qtlibs" >&2
            exit 1
        fi
        echo "== building aarch64 nura-shell with $cxx =="
        "$cxx" -std=c++17 -O2 -fPIC \
            -I"$ROOT/src" -I"$qinc" -I"$qinc/QtCore" -I"$qinc/QtGui" \
            -I"$qinc/QtQml" -I"$qinc/QtQuick" -I"$qinc/QtDBus" \
            "$ROOT/src/main.cpp" "$ROOT/src/nurasystem.cpp" "$BUILD/moc_nurasystem.cpp" \
            -L"$qlib" -Wl,-rpath-link,"$qlib" -Wl,--allow-shlib-undefined \
            -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core \
            -o "$DIST/bin/nura-shell"
    fi
}

case "$ARCH" in
    x86_64) build_x86_64 ;;
    aarch64) build_aarch64 ;;
esac

if command -v file >/dev/null 2>&1; then
    file "$DIST/bin/nura-shell"
fi
echo "== build OK: $DIST/bin/nura-shell =="
echo "   runtime assets: $DIST/share/nura-vixen"
echo "   run: $DIST/bin/nura-shell"
