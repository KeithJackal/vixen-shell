if [ -t 0 ] && [ -t 1 ] && [ -z "${DISPLAY:-}" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -x /usr/local/sbin/start-vixen-qt ]; then
    /usr/local/sbin/start-vixen-qt
fi
