# Build and deployment notes

## Cross-build container

Docker container `mali-build` (Alpine, x86_64 host, aarch64 musl cross
toolchain `aarch64-alpine-linux-musl-g++`) contains:

- `/build/libhybris-wl` — Wayland-enabled libhybris source/build tree (current)
- `/build/libhybris` — baseline patched build tree (pre-Wayland)
- `/build/qtinclude`, `/build/qtlibs` — Qt 6.12.1 headers/libs
- `/build/gstroot`, `/build/gstlibs` — GStreamer 1.28.10 + glib 2.90.2 + TagLib 2.2.1 + zlib
- `/build/tagroot` — TagLib headers
- `/build/vixen-shell`, `/build/vixen-music`, `/build/vixen-files`, `/build/vixen-settings`, `/build/vixen-terminal` — app build directories
  (each has a copy of shared `vixen-theme.h`; source copy in `/opt/vixen-qt/src/` and per-app src dirs)
- `/build/android-headers`, `/build/stage`, `/build/wayland-pc*`, cross sysroot
  `/usr/aarch64-alpine-linux-musl/usr/{include,lib}` (Wayland headers/libs/pc added)

`mali/` and `qt/build-env.tar.zst` in snapshots preserve this environment.

## Shell (`vixen-shell`)

Source: `/opt/vixen-qt/src/{main.cpp,vixensystem.h,vixensystem.cpp,moc_vixensystem.cpp}`
(host source copy in `/tmp/opencode/vixen-shell`). Generate moc on device:

```sh
/usr/lib/qt6/libexec/moc vixensystem.h -o moc_vixensystem.cpp
```

Build in container:

```sh
cd /build/vixen-shell
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  main.cpp vixensystem.cpp moc_vixensystem.cpp \
  -L/build/qtlibs -Wl,-rpath-link,/build/qtlibs -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core -o vixen-shell
```

Deploy binary to `/opt/vixen-qt/vixen-shell`; `shell.qml` to
`/opt/vixen-qt/shell.qml` and `/opt/vixen-qt/src/`. Restart shell with
`kill -9 $(pgrep -x vixen-shell)` (session loop restarts it). Comment/source-only
changes need no rebuild, but deploying source to `/opt/vixen-qt/src` keeps
device source in sync.

## Music (`vixen-music`)

Source: `/opt/vixen-qt/src/music/{main.cpp,musicbackend.h,musicbackend.cpp,moc_musicbackend.cpp}`;
QML `/opt/vixen-qt/apps/music.qml`. Generate moc on device with `/usr/lib/qt6/libexec/moc`.
Build command (in `/build/vixen-music`):

```sh
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  -I/build/gstroot/usr/include/gstreamer-1.0 \
  -I/build/gstroot/usr/include/glib-2.0 \
  -I/build/gstroot/usr/lib/glib-2.0/include \
  -I/build/tagroot/usr/include -I/build/tagroot/usr/include/taglib \
  main.cpp musicbackend.cpp moc_musicbackend.cpp \
  -L/build/qtlibs -L/build/gstlibs \
  -Wl,-rpath-link,/build/qtlibs:/build/gstlibs -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core \
  -lgstreamer-1.0 -lgobject-2.0 -lglib-2.0 -ltag -lz -o vixen-music
```

Deploy binary `/opt/vixen-qt/apps/vixen-music`, QML `/opt/vixen-qt/apps/music.qml`,
sources to `/opt/vixen-qt/src/music/`. Reopen Music from tile after deploy.
Music also accepts `--folder <path>` and D-Bus `org.vixen.App.music`
`PlayFolder(s path)` for the Files "Music" action (used with the shell
`org.vixen.Shell` `PlayMusicFolder` service).

## Files (`vixen-files`)

Source: `/opt/vixen-qt/src/files/{main.cpp,filesbackend.h,filesbackend.cpp,moc_filesbackend.cpp}`;
QML `/opt/vixen-qt/apps/files.qml`. Generate moc with `/usr/lib/qt6/moc` (host
Qt 6.12.1 matches device Qt and outputs the same MOC revision 69) or
`/usr/lib/qt6/libexec/moc` on device. Build command (in `/build/vixen-files`):

```sh
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  main.cpp filesbackend.cpp moc_filesbackend.cpp \
  -L/build/qtlibs -Wl,-rpath-link,/build/qtlibs:/build/gstlibs \
  -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core -o vixen-files
```

Deploy binary `/opt/vixen-qt/apps/vixen-files`, QML `/opt/vixen-qt/apps/files.qml`,
sources to `/opt/vixen-qt/src/files/`. The shell tile already points to
`/opt/vixen-qt/apps/vixen-files`; reopening from Home picks it up.

## Settings (`vixen-settings`)

Source: `/opt/vixen-qt/src/settings/{main.cpp,settingsbackend.h,settingsbackend.cpp,moc_settingsbackend.cpp,shell-identity.h}`;
QML `/opt/vixen-qt/apps/settings.qml`. Generate moc with `/usr/lib/qt6/moc` or
on-device `/usr/lib/qt6/libexec/moc`. Build command (in `/build/vixen-settings`):

```sh
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  main.cpp settingsbackend.cpp moc_settingsbackend.cpp \
  -L/build/qtlibs -Wl,-rpath-link,/build/qtlibs:/build/gstlibs \
  -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core -o vixen-settings
```

Deploy binary `/opt/vixen-qt/apps/vixen-settings`, QML
`/opt/vixen-qt/apps/settings.qml`, sources to `/opt/vixen-qt/src/settings/`.
`shell-identity.h` (copy in `/opt/vixen-qt/src/` and per-app source dirs)
defines `VIXEN_SHELL_NAME "Vixen"` and `VIXEN_SHELL_VERSION "1.5.2"`; bump the
version when changing the shell and redeploy both shell/Settings copies. The
Debug submenu backend also registers `org.vixen.App.settings` on the session
bus (via `SettingsControlObject` in `settingsbackend.cpp`), so the existing
build command/link line (Qt6DBus) is unchanged. Shell changes for Debug/now-
playing require the normal `vixen-shell` rebuild/deploy above.
Runtime debug helper: source `/opt/vixen-qt/src/debug/vixen-debugctl` (host
working copy `/tmp/opencode/debugsettings/vixen-debugctl`), deploy executable
to `/usr/local/sbin/vixen-debugctl` (plain POSIX shell, no build step). It is
used by Settings → Debug tools; see `SESSION.md`.
Shell tile points to `/opt/vixen-qt/apps/vixen-settings`. Theme accent icon
variants `shuffle-active-*.svg`, `loop-active-*.svg`, `loop-one-active-*.svg`
for orange/blue/green/violet/pink/red live in `/opt/vixen-qt/icons/`.

## Terminal (`vixen-terminal`)

Source: `/opt/vixen-qt/src/terminal/{main.cpp,terminalbackend.h,terminalbackend.cpp,terminalview.h,terminalview.cpp,moc_terminalbackend.cpp,moc_terminalview.cpp,vixen-theme.h}`;
QML `/opt/vixen-qt/apps/terminal.qml`. Generate both mocs (Qt 6.12 `moc`; host
`/usr/lib/qt6/moc` or on-device `/usr/lib/qt6/libexec/moc`). Build command (in
`/build/vixen-terminal`):

```sh
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  main.cpp terminalbackend.cpp terminalview.cpp \
  moc_terminalbackend.cpp moc_terminalview.cpp \
  -L/build/qtlibs -Wl,-rpath-link,/build/qtlibs:/build/gstlibs \
  -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core -o vixen-terminal
```

Deploy binary `/opt/vixen-qt/apps/vixen-terminal`, QML
`/opt/vixen-qt/apps/terminal.qml`, sources to `/opt/vixen-qt/src/terminal/`.
Shell tile points to `/opt/vixen-qt/apps/vixen-terminal`.

## Notes (`vixen-notes`)

Source: `/opt/vixen-qt/src/notes/{main.cpp,notesbackend.h,notesbackend.cpp,moc_notesbackend.cpp,vixen-theme.h}`;
QML `/opt/vixen-qt/apps/notes.qml` (source copy in `/opt/vixen-qt/src/notes/`).
Generate moc with `/usr/lib/qt6/moc` or on-device `/usr/lib/qt6/libexec/moc`.
Build command (in `/build/vixen-notes`):

```sh
aarch64-alpine-linux-musl-g++ -std=c++17 -O2 -fPIC \
  -I/build/qtinclude/qt6 -I/build/qtinclude/qt6/QtCore \
  -I/build/qtinclude/qt6/QtGui -I/build/qtinclude/qt6/QtQml \
  -I/build/qtinclude/qt6/QtQuick -I/build/qtinclude/qt6/QtDBus \
  main.cpp notesbackend.cpp moc_notesbackend.cpp \
  -L/build/qtlibs -Wl,-rpath-link,/build/qtlibs:/build/gstlibs \
  -Wl,--allow-shlib-undefined \
  -lQt6Quick -lQt6Qml -lQt6Gui -lQt6DBus -lQt6Core -o vixen-notes
```

Deploy binary `/opt/vixen-qt/apps/vixen-notes`, QML `/opt/vixen-qt/apps/notes.qml`,
sources to `/opt/vixen-qt/src/notes/`. Shell Notes tile command is
`/opt/vixen-qt/apps/vixen-notes` (mirrored in `/opt/vixen-qt/shell.qml` and
`/opt/vixen-qt/src/shell.qml`). Note text persists at
`/root/.config/Vixen/notes.txt`; `VIXEN_NOTES_FILE` / `VIXEN_NOTES_QML` override
paths for tests.

## Browser (`vixen-browser`)

Source: `/opt/vixen-qt/src/browser/{vixen-browser,vixen-browser.py}`; QML not used.
The browser is a Python 3 + PyGObject GTK3 + WebKit2GTK 4.1 app using the
packages already present (`webkit2gtk-4.1` 2.54.4, `gtk+3.0`, `py3-gobject3`,
`dbus`); no compilation step is needed. Deploy:
- `/opt/vixen-qt/apps/vixen-browser` (shell wrapper setting
  `LD_LIBRARY_PATH=/opt/mali/lib:/usr/lib:/lib`, HYBRIS Wayland linker paths,
  `LIBGLESV2=/vendor/lib64/egl/libGLES_mali.so`, `GDK_GL=gles`,
  `GDK_BACKEND=wayland`, `GTK_IM_MODULE=wayland`, `NO_AT_BRIDGE=1`,
  `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`, exec python script)
- `/opt/vixen-qt/apps/vixen-browser.py` (main app; WebKit
  `HardwareAccelerationPolicy.ALWAYS`; WebGL/ANGLE still disabled)
- Sources to `/opt/vixen-qt/src/browser/`
- Required libhybris EGL support: `/opt/mali/lib/libEGL.so.1.0.0` (original
  backup at `libEGL.so.1.0.0.orig`) is rebuilt from `/build/libhybris-wl` with
  client extensions `EGL_EXT_platform_base EGL_MESA_platform_surfaceless`,
  `eglBindAPI(EGL_OPENGL_API)` mapped to GLES for GTK's GDK GLES context,
  platform `EGL_PLATFORM_SURFACELESS_MESA` mapped to the configured Wayland
  platform, extension-suffixed GL names (`*KHR`/`*EXT`/...) aliased to the
  musl libhybris GLESv2 wrapper, and `eglGetProcAddress` resolving unknown
  entry points directly from `LIBGLESV2` (Mali) when set. This lets WebKitGTK
  enter its GPU/Skia compositing path without touching Android
  `libGLESv2.so`'s bionic-TLS wrappers on musl threads.

Shell Browser tile command is `/opt/vixen-qt/apps/vixen-browser` (in
`shell.qml` + `src/shell.qml`); session cleanup also kills
`/opt/vixen-qt/apps/vixen-browser.py` on shell restart. Browser state/theme uses
`/root/.config/Vixen/vixen-settings.conf`, start page written to
`/run/user/0/vixen-browser-home.html`.

## Virtual Keyboard style

The compositor Virtual Keyboard style lives at
`/opt/vixen-qt/qml/QtQuick/VirtualKeyboard/Styles/vixen/style.qml` (source copy
`/opt/vixen-qt/src/keyboard/style.qml` + `images/`). Its color properties bind
to `VixenSystem` palette tokens live; do not hardcode surface/text colors there
except as fallback. `images/` holds dark (`#17212b`) variants of the built-in
white key icons, selected automatically when `VixenSystem.isLight` is true; the
original white icons from the Qt built-in qrc are used for dark themes.

## libhybris Wayland build

`/build/libhybris-wl` was cloned from patched `/build/libhybris` and configured
with `--enable-wayland --enable-wayland_serverside_buffers` (needs Wayland
headers/libs in cross sysroot; `wayland-android-*.{c,h}` generated with host
`wayland-scanner`). Build output files are copied to `/opt/mali/lib/`:

- `hybris/egl/.libs/libEGL.so.1.0.0`
- `platforms/common/.libs/libhybris-platformcommon.so.1.0.0`
- `egl/platforms/common/.libs/libhybris-eglplatformcommon.so.1.0.0`
- `egl/platforms/wayland/.libs/eglplatform_wayland.so` → `/opt/mali/lib/libhybris/`

`egl/platforms/wayland` is not in parent `SUBDIRS`; build it explicitly:
`make -C /build/libhybris-wl/hybris/egl/platforms/wayland`. Note full `make`
fails in `tests/` (unrelated android header `strdup` warning/error) after core
libs are built. Pre-Wayland device libs backup: `/opt/mali/wl-backup/`.

The fbdev window direct-post source is mirrored in snapshot
`mali/fbdev_window.cpp` = `/build/libhybris-wl/hybris/egl/platforms/fbdev/fbdev_window.cpp`.

## Media-key kernel module

Source `/opt/vixen-qt/src/media-keys/vixen_media_keys.c` + Makefile; built on host
against kernel tree:

```sh
make -C /home/keith/ymp-vixen/vgdn O=/home/keith/ymp-vixen/out-ymp ARCH=arm64 \
  CROSS_COMPILE=/home/keith/ymp-vixen/gcc49/bin/aarch64-linux-android- \
  M=/tmp/opencode/media-keys modules
```

Deploy `vixen_media_keys.ko` to `/opt/vixen-qt/`; loaded at boot by
`/etc/local.d/65-vixen-media-keys.start`.

## Connectivity kernel and boot scripts

Kernel config additions for WiFi/Bluetooth (`out-ymp/.config`):
`CONFIG_MTK_COMBO=y`, `CONFIG_MTK_COMBO_CHIP_CONSYS_6755=y`,
`CONFIG_MTK_COMBO_WIFI=y`, `CONFIG_MTK_COMBO_BT=y`, `CONFIG_BT=y`,
`CONFIG_BT_HCIVHCI=y`, `CONFIG_RFKILL=y` (RFKILL_INPUT off), `CONFIG_RD_XZ=y`;
GPS/FM disabled to save recovery image space. Build with the normal kernel
`Image.gz` command, concatenate `stock-hw-batt.dtb`, and repack the recovery
image with the XZ initramfs (`/tmp/opencode/ramdisk_conn.cpio.xz`).
Bluetooth HFP/HSP support is built out-of-tree against the same kernel tree
without replacing the boot kernel: `CONFIG_BT_RFCOMM=m` +
`CONFIG_BT_RFCOMM_TTY=y` in `out-ymp/.config`, then
`make -C /home/keith/ymp-vixen/vgdn O=/home/keith/ymp-vixen/out-ymp ARCH=arm64 CROSS_COMPILE=/home/keith/ymp-vixen/gcc49/bin/aarch64-linux-android- M=net/bluetooth/rfcomm modules`.
Strip/copy `rfcomm.ko` to `/opt/vixen-qt/rfcomm.ko` and
`/opt/vixen-qt/src/connectivity/rfcomm.ko`; `/etc/local.d/82-bluez.start`
insmods it before starting `bluetoothd`.
Earlier connectivity recovery image: `/home/keith/ymp-nura/vixen-recovery-conn5.img`
(14,958,592 bytes, sha256
`825a020c3ee4001393da4282378d7182c68a8b6e6a2e680c0970ffa3152cc6f9`).
Current Vixen boot-splash recovery image:
`/home/keith/ymp-nura/vixen-recovery-splash.img` (identical to
`vixen-recovery-splash-subpartfix.img`, 14,956,544 bytes, sha256
`615f8a1d30c5f7a936817dc073c6c24771774456dda2d10b294818ad71e7e1ed`), kernel #25
(`3.18.119+ #25`; fixes SPM PCM firmware loading in `mt_spm.c` by retrying when
`!dyna_load_pcm_done` and using `spm_fw_count = -1` when missing, adds
display-blank suspend/resume power cycling to the CST3xx touch driver, and
skips the generic kbase first-clock grab on `CONFIG_ARCH_MT6755` so
`mfg_bg3d`/MMPLL is not left enabled across idle/suspend) with the Vixen
boot-splash `init_2nd.sh` plus the boot-reliability initramfs patches in the
original root-owned cpio, XZ CRC32 with `cu` block flags
(`xz -C crc32 -9 -T0`), cmdline appended
`quiet loglevel=0 logo.nologo vt.global_cursor_default=0`; flashed to
`/dev/mmcblk0p1` only (never boot/bootloader). The pre-initramfs-fix kernel #25
image is retained as `vixen-recovery-splash-gpuclkfix.img` (14,950,400 bytes,
sha256 `d195e349…`); the previous 1.4.0 image is kept as
`vixen-recovery-splash-1.4.0.img`. The boot fix in p1 and `/boot/initramfs`:
- `mount_subpartitions` retries `/bin/busybox blockdev --rereadpt` on the
  loop device (30 × 100 ms) before detaching when the root UUID is not yet
  visible. On this 3.18 kernel `losetup`'s initial `BLKRRPART` can fail
  silently when udev holds the loop block device, which previously stranded
  boot in the initramfs debug shell with a black display.
- `setup_udev` waits for udevd `--ready-notify` and the `/run/udev/control`
  socket before triggering coldplug, and caps `udevadm settle` at 2 s instead
  of the 120 s default. Rootfs udev coldplugs again after switch_root.
- `/boot/initramfs` on `pmOS_boot` (p30p1) was regenerated with the same
  script fixes (8,871,085 bytes, sha256 `bec0fbc2…`). Patched script sources
  are saved under `/home/keith/ymp-nura/initramfs-subpartfix/` (`p1-*` and
  `boot-*` copies) and the pre-fix live p1/`/boot/initramfs` backups under
  `/home/keith/vixen-backups/p1-pre-subpartfix/`.
- Verified across repeated normal reboots and an XFCE → reboot cycle:
  `/dev/loop0p2` mounts reliably, boot takes ~38–41 s, Vixen shell starts, and
  no debug-shell fallback occurs.

Because pmOS overrides
`firmware_class.path`, vendor `/vendor/firmware/pcm_*.bin` must be copied to
`/lib/firmware/postmarketos/` on the device; `/etc/local.d/71-vixen-spm-firmware.start`
opens `/dev/spm` after `/vendor` mounts so cold boot logs `spm_fw_count = 6,
done = 1`. **Never use CRC64 XZ** — the
3.18 kernel decoder only supports none/CRC32 and will panic on initramfs unpack.
Vixen boot splash assets live in `/opt/vixen-qt/boot/`: 12 pre-rendered
variants `splash-{dark|light}-{orange|blue|green|violet|pink|red}.{png,raw}`
(720x1280 PNG + 736x1280 RGBA dual-page framebuffer raw), a generator
`/opt/vixen-qt/src/boot/gen_boot_splash.py`, and
`/opt/vixen-qt/boot/update-splash-links.sh` which reads
`/root/.config/Vixen/vixen-settings.conf` and points the stable
`boot-splash.{png,raw}` symlinks at the active variant. Dark variants use pure
black background with white logo/version and accent-colored Vixen wordmark;
light variants use pure white background with inverted black logo/version and
the same accent wordmark. QML chooses the matching PNG directly and selects
theme-aware Powered-by-Vixen/dot colors; `VixenSystem` and the session script
keep the symlink current. The recovery p1 initramfs script still reads
`boot-splash.raw`, so no recovery-image change is needed for splash variants.
Design source assets: `/home/keith/Pictures/bootlogo.svg` and exported
transparent logos `/home/keith/vixen-logo-dark.svg` /
`/home/keith/vixen-logo-light.svg` (Playfair Display typography outlined).

**Never flash the bootloader (`lk`/`lk2`, `p18`/`p19`), preloader, `boot`
(`p20`) or `para` (`p2`).** The eMMC layout is detailed in
[ARCHITECTURE.md](ARCHITECTURE.md#boot-chain-and-emmc-layout).

## On-device build and full installation (`install.sh`)

The repository is self-contained for target installation. On an AArch64
device clone the repository and run `./build.sh` (or `./install.sh`):

- Native builds use the device's Qt 6 / GStreamer / TagLib development
  packages. `system/deps.sh` detects the Linux distro package manager (`apk`
  on Alpine/postmarketOS, `apt-get` on Debian/Ubuntu, `pacman` on
  Arch/EndeavourOS/Manjaro, plus `dnf`/`zypper`/`xbps-install`), maps build and
  runtime package names for that manager (including Debian t64/alternate
  package names), and automatically installs any missing packages with retries
  (using `sudo` when not root). Packages checked include `g++`, `pkgconf`,
  Qt base/declarative dev + runtime/QML modules, GStreamer + plugins,
  TagLib/libtag, ALSA, BlueZ + `bluez-tools`, D-Bus/elogind,
  Python/PyGObject, GTK3 and WebKit2GTK. Audio packages are selected
  dynamically so installations never conflict: when PipeWire is active/installed
  it installs PipeWire/WirePlumber/pipewire-pulse; when PulseAudio is active,
  it installs the PulseAudio stack instead (override with
  `VIXEN_AUDIO_BACKEND=pipewire|pulseaudio|alsa`). After compiling the bundled
  apps, `build.sh` runs `system/deps.sh apps` to verify real app runtime
  pieces:
  - Music: `gst-inspect-1.0` confirms `playbin`, an audio sink
    (`pipewiresink`/`autoaudiosink`/`alsasink`) and MP3/FLAC/Vorbis/Opus/WAV
    decoder/demuxer elements (`gstreamer-tools`, `gst-plugins-good`, etc.);
  - Browser: `python3` imports PyGObject Gtk 3.0 + WebKit2 4.1;
  - Settings/audio helpers: `nmcli`, `bluetoothctl` (bluez), `amixer`, and
    `wpctl` or `pactl` depending on the audio server;
  - Files/Settings/Terminal/Notes: Qt Quick controls/effects/window,
    QtVirtualKeyboard, QtWayland Compositor/XdgShell QML modules.
  Missing packages are installed automatically; `install.sh` uses the same
  `apps` check (or reports missing packages with `VIXEN_DEPS_DRY_RUN=1` during
  `--dry-run`).
- Every build writes a persistent text log: on target hardware (root) it is
  saved as `/var/log/vixen-build.log`; host builds write
  `build/vixen-build.log`. Override with `VIXEN_BUILD_LOG=/path/file.log`.
  The log includes argument/date/host headers, dependency installation,
  moc/compile/link output and the install-phase output when launched through
  the post-build prompt, so it can be copied off-device for diagnostics.
- After compiling on device, `build.sh` prompts:
  `1) Compile and run manually (no system changes)` or
  `2) Install Vixen as the primary interface (full installation)`.
- Full installation is performed by `install.sh --install`:
  - prints a disclaimer and asks for confirmation;
  - checks Wayland/GPU compatibility (Qt Wayland platform plugin + QtWayland
    Compositor QML + active Wayland session, Mali/libhybris EGL or DRM render
    node; GPU via Mali/libhybris EGL/GLES or DRM + EGL/GLES) and warns/asks
    before continuing if missing;
  - as root installs the runtime to `/opt/vixen-qt`, copies `system/` helper
    and session scripts to `/usr/local`; on OpenRC installs `/etc/local.d`
    hooks, `/etc/profile.d/99-vixen-qt-tty1.sh`, disables existing default
    desktop tty1 profile scripts (recording them so XFCE/Plasma/GNOME/Sway/
    Hyprland/Weston/etc. can be restored), and ensures tty1 autologin; on
    systemd installs `vixen-qt.service` (alias `display-manager.service`),
    disables the previous display-manager service (for example
    `plasma-mobile.service`) and records it for restore; generates
    `/opt/vixen-qt/boot/splash-*.raw` from the PNGs (YMP-A1 fbdev splash only;
    generic DRM/EGLFS target hardware uses the distro boot splash + QML
    splash);
  - backs up replaced files and profile scripts under
    `/var/lib/vixen-install`;
  - runs `system/cleanup.sh` after installation to remove residual files that
    are no longer needed: `build/<arch>` / `dist/<arch>`, package-manager
    caches, and auto-installed build-only dependencies (runtime/app packages
    and live user configs are kept);
  - never touches the bootloader, kernel, preloader or boot partition images.
- `system/usr/local/sbin/vixen-uninstall [--reboot]` (or
  `./install.sh --uninstall [--reboot]`) restores relocated/dormant desktop
  profiles and backed-up platform helpers, removes Vixen runtime files,
  Vixen helper scripts/local.d hooks (including legacy leftover copies),
  auto-installed packages, and all Vixen configs/caches/wallpapers/notes/logs
  and residual runtime files, then optionally reboots. Settings → Debug →
  **Restore default desktop** runs the same path with reboot after a two-step
  confirmation whose second warning states that all Vixen data is permanently
  deleted.
- `./install.sh --check` reports Wayland/GPU status; `./install.sh --status`
  shows install and default-desktop profile state; `--dry-run` runs prompts
  and checks without modifying files.

### Flashable ROM packages (`fastboot/` primary, `reflash/` fallback)

Each snapshot gets two self-contained clean-install kits built from its
`device/rootfs.tar.zst` + `device/boot.tar.zst`:

```sh
# primary LK-fastboot ROM package -> <snapshot>/fastboot/
/home/keith/ymp-snapshots/make-fastboot-image.sh --snapshot <snapshot> [--force]

# fallback mtkclient/BROM kit -> <snapshot>/reflash/
/home/keith/ymp-snapshots/make-reflash-image.sh --snapshot <snapshot> [--force]
```

Both build the same compact nested GPT root image (`pmOS_boot` 487 MiB ext2 at
sector 2048 + `pmOS_root` 3 GiB ext4 at sector 999424, fixed filesystem/disk
UUIDs, `zstd -6` compressed) and include the matching recovery partition image
(`vixen-recovery-splash.img`, sha256 `615f8a1d…`). The fastboot kit flashes `recovery` (p1)
and `userdata` (p30) with `fastboot -S 120M` sparse chunking for LK's 128 MiB
max-download limit; the fallback kit writes the same two targets via
`mtkclient` BROM with `preloader_boot0.img` only for the handshake. Both refuse
other partitions and exclude transient `/root/.config/Vixen/` user configs so
first boot is clean.

To enter LK fastboot from running Vixen, issue Linux
`reboot(LINUX_REBOOT_CMD_RESTART2, "bootloader")`; the MTK watchdog restart
handler calls `rtc_mark_fast()` and LK boots into fastboot. The LK boot menu
also offers Recovery/Fastboot selection via volume keys. TWRP is not used:
`recovery` (p1) holds Vixen's own kernel+initramfs, so a TWRP ROM would
overwrite TWRP itself and provide no advantage over fastboot.

BROM fallback uses host mtkclient with
`/home/keith/ymp-backup2/mmcblk0boot0.img` as the preloader handshake argument
(never written).
Modified initramfs script source `/opt/vixen-qt/src/boot/init_2nd.sh`
(`/tmp/opencode/ramdisk_conn/init_2nd.sh`; original backup
`/tmp/opencode/splash-build/init_2nd.sh.orig`). The p1 and `/boot/initramfs`
boot-fix script sources are saved under
`/home/keith/ymp-nura/initramfs-subpartfix/` (`p1-init_functions.sh`,
`p1-init_functions_2nd.sh`, `boot-init_functions.sh`,
`boot-init_functions_2nd.sh`). MTP userspace responder source
`/tmp/opencode/mtp/vixen-mtp`, deployed to `/usr/local/bin/vixen-mtp` and
`/opt/vixen-qt/src/mtp/vixen-mtp`.

Daemon scripts live in `/tmp/opencode/conn/` on the host and are deployed to:
- `/usr/local/bin/vixen-wmt-daemon`
- `/usr/local/bin/vixen-bt-daemon`
- `/etc/local.d/80-connectivity.start` + `.stop`, `81-vixen-bt.start` + `.stop`,
  `/usr/local/sbin/vixen-connectivity` (preference-gated daemon/power control)
- `/etc/local.d/81-vixen-bt.start` + `.stop`
- `/etc/local.d/82-bluez.start` + `.stop`

`vixen-wmt-daemon` handles the kernel `srh_patch` command channel with the stock
`/vendor/firmware/ROMv2_lm_patch_1_{0,1}_hdr.bin` headers (patch num 2, seq 1
addr `00 00 0a f0`, seq 2 addr `00 00 06 00`) and powers WiFi via
`/dev/wmtWifi`; `vixen-bt-daemon` presents a BR/EDR controller via
`CONFIG_BT_HCIVHCI` and bridges H4 packets to `/dev/stpbt` (MTK BTIF STP).

BlueZ 5.88 userland is installed from the Alpine package
`bluez-5.88-r0.apk` (host copy `/tmp/opencode/pkgs/bluez-5.88-r0.apk`, installed
offline with `apk add --no-network --allow-untrusted /tmp/bluez.apk`) providing
`/usr/lib/bluetooth/bluetoothd` and `/usr/bin/bluetoothctl`; its dependencies
(dbus/glib/json-c/readline/udev) are already present. Start/stop scripts live
at `/etc/local.d/82-bluez.{start,stop}` (source in
`/opt/vixen-qt/src/connectivity/`); `/etc/bluetooth/main.conf` sets
`Name = Vixen YMP-A1`. Rebuild Settings/shell after changing the connection
management sources with the normal Settings/Shell build commands above
(`settingsbackend.*` uses Qt6DBus for BlueZ; `vixensystem.cpp` polls
`bluetoothctl show` `Powered:` for the radio indicator).

## Packages installed on device (current)

Qt6: `qt6-qtbase`, `qt6-qtbase-wayland`, `qt6-qtbase-x11`,
`qt6-qtdeclarative`, `qt6-qtwayland`, `qt6-qtvirtualkeyboard`, `qt6-qtsvg`,
`qt6-qtimageformats`. GStreamer: `gst-plugins-good`, `gst-plugins-ugly`.
TagLib (`libtag`, `libtag-dev` headers extracted into build env) and
`ffmpegthumbnailer` present. qml runtime extracted manually to
`/usr/lib/qt6/bin/qml`.


## Host x86_64 AppImage

A standalone host build of the Music app can be produced with host Qt 6.12.1,
GStreamer 1.28.10 and TagLib (same versions as the device):

- Source: `/tmp/opencode/music` (QML icons resolved relative: `apps/music.qml`
  expects `../icons/`).
- Build: `g++ -std=c++17 -O2 -fPIC src/main.cpp src/musicbackend.cpp
  src/moc_musicbackend.cpp $(pkg-config --cflags --libs Qt6Quick Qt6Qml Qt6DBus
  gstreamer-1.0 taglib) -lz -o vixen-music` (MOC with `/usr/lib/qt6/moc`).
- AppDir layout: `usr/bin/vixen-music`,
  `usr/share/vixen-music/{apps/music.qml,icons/}`, AppRun sets
  `VIXEN_MUSIC_QML` and defaults `VIXEN_MUSIC_DIRS=$HOME/Music`, Qt libs/plugins
  and QML modules are bundled; host GStreamer plugins/PipeWire and
  graphics/Wayland/X11 system libs are used.
- Packaging used `linuxdeploy`/`linuxdeploy-plugin-qt` (Qt deployment) plus
  `appimagetool --no-appstream`; output
  `/home/keith/Applications/VixenMusic-x86_64.AppImage`.
