#!/bin/sh
# SPDX-License-Identifier: MIT
# Select the current Vixen boot-splash variant (theme background + accent)
# and point the stable boot-splash.{png,raw} names at it.
# Works from any install location (device /opt/vixen-qt/boot or standalone
# data dir). VIXEN_SETTINGS_CONF overrides the settings file path.
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -n "${VIXEN_SETTINGS_CONF:-}" ]; then
    CONF="$VIXEN_SETTINGS_CONF"
elif [ -f /root/.config/Vixen/vixen-settings.conf ] || [ "$(id -u)" -eq 0 ]; then
    CONF=/root/.config/Vixen/vixen-settings.conf
else
    CONF="${XDG_CONFIG_HOME:-$HOME/.config}/Vixen/vixen-settings.conf"
fi
accent=orange
background=accent
if [ -f "$CONF" ]; then
    vals=$(awk -F= '
        /^\[/ { sec=$1 }
        sec=="[General]" && $1 ~ /^[[:space:]]*accent[[:space:]]*$/ {
            gsub(/[[:space:]]/, "", $2); accent=$2
        }
        sec=="[General]" && $1 ~ /^[[:space:]]*background[[:space:]]*$/ {
            gsub(/[[:space:]]/, "", $2); background=$2
        }
        END { print accent "|" background }
    ' "$CONF" 2>/dev/null)
    accent=${vals%%|*}
    background=${vals#*|}
fi
case "$accent" in
    orange|blue|green|violet|pink|red) ;;
    *) accent=orange ;;
esac
case "$background" in
    light) mode=light ;;
    *) mode=dark ;;
esac
PNG="splash-$mode-$accent.png"
RAW="splash-$mode-$accent.raw"
if [ ! -f "$DIR/$PNG" ] || [ ! -f "$DIR/$RAW" ]; then
    mode=dark
    accent=red
    PNG="splash-$mode-$accent.png"
    RAW="splash-$mode-$accent.raw"
fi
[ -f "$DIR/$PNG" ] || exit 0
rm -f "$DIR/boot-splash.png" "$DIR/boot-splash.raw"
ln -s "$PNG" "$DIR/boot-splash.png"
if [ -f "$DIR/$RAW" ]; then
    ln -s "$RAW" "$DIR/boot-splash.raw"
fi
exit 0
