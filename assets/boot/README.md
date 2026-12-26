# Boot splash assets

Pre-rendered 720x1280 PNG variants for all six accents in dark and light
themes (`splash-{dark|light}-{orange|blue|green|violet|pink|red}.png`).
The shell QML selects the matching PNG from the active theme/accent.

On the YMP-A1 device the early boot initramfs and `main.cpp` additionally use
framebuffer raw images (`splash-*.raw`, 736x1280 dual-page RGBA) stored next
to these PNGs under `/opt/vixen-qt/boot/`; those large raw files are omitted
from the source repository. A standalone desktop build without raw files
simply skips the framebuffer splash hold and animates the QML splash overlay.
`update-splash-links.sh` keeps `boot-splash.{png,raw}` symlinks aligned with
`vixen-settings.conf`.
