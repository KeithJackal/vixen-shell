# Vixen 

Vixen is a mobile Qt 6 Quick / Qt Wayland Compositor shell that was originally
made for a Chinese android based media player (YMP-A1). This repository 
distributes the **shell and its bundled applications** - compositor host, QML
desktop UI, Music, Files, Settings, Terminal, Notes, Browser, themes, icons,
wallpapers and virtual-keyboard style - as a standalone, fully open-source
project.

### **HUGE DISCLAIMER**
This project was co-developed using DeepSeek V4.1 Flash 1214!!!
If you are not interested in AI generated work then you are welcome to look away!

Current version: **Vixen 1.5.1** (`src/shell-identity.h`).

## Socials and external contact

Wish to support me? [Ko-fi](https://ko-fi.com/keithjackal) \
<img width="42.8" height="46.4" alt="keithblobby" src="https://github.com/user-attachments/assets/534ddf07-f616-4576-b97e-756882927019" />

Interested in my other socials? [Linktree](https://linktr.ee/keithjackal) \
<img width="51.2" height="51.2" alt="Keith" src="https://github.com/user-attachments/assets/e656c001-9c01-4c36-ab86-030a8615ca6b" />

## Release notes

New in 1.5.1:
- **Target-hardware installation and reversion:** `install.sh` provides a
  full installation flow with a disclaimer, Wayland/GPU compatibility checks,
  boot-splash PNG/raw asset installation, tty1 desktop profile relocation and
  backup state under `/var/lib/vixen-install`. Settings → Debug → **Restore
  default desktop** (or `install.sh --uninstall`) restores the chosen desktop
  environment; the Debug action now uses a second confirmation warning and
  removes all Vixen runtime files, helper scripts/hooks, auto-installed
  packages, configs, caches, logs, wallpapers, notes and residual files while
  preserving pre-existing platform helpers and the restored desktop profile.
- **Automatic dependency installation:** `system/deps.sh` detects
  apk/apt/pacman/dnf/zypper/xbps package managers and installs missing build,
  runtime and bundled-app dependencies with retries (and `sudo` when needed).
  `build.sh` checks build dependencies before compiling and app runtime
  dependencies afterwards; Music GStreamer elements, Browser PyGObject/GTK3/
  WebKit2GTK 4.1, settings/audio helpers and Qt/QML modules are verified.
- **Space cleanup:** after a full installation, `system/cleanup.sh` removes
  no-longer-needed residual build outputs, package-manager caches and
  auto-installed build-only dependencies while keeping runtime/app packages,
  kernel modules/extras and live user settings.
- **Status bar customisation:** new Settings → **Status bar** category with
  independent **Show battery percentage** and **Show volume indicator**
  toggle switches. Both default to on, persist in `Vixen/vixen-shell`, and
  update the shell status bar live.
- **Settings UI polish:** flat button/shortcut and wireless scan rows without
  card backgrounds, thin grey dividers between scan entries (dark grey in the
  white/light theme), and a thin accent divider between the Wi-Fi and
  Bluetooth toggles; card backgrounds remain only for Background shade and
  Screen timeout choices. About now labels the shell version as **Interface**.

New in 1.5:
- **Home organize mode:** long-press a Home shortcut to enter reorder mode with
  a per-row randomized shake, drag reordering, inline unpin confirmation,
  swipe-right removal with staggered lift animation, and tap-outside to lock
  the new order. Pin/unpin prompts handle a full Home screen, and Settings →
  Home / Apps can change the number of Home shortcuts (1–7) or reset the layout.
- **Apps screen and shared header filter:** new `VixenHeaderFilter.qml`
  standard provides the inline expanding header/filter dropdown used by the
  Apps screen sort menu (Name, Pinned, Recently added); App list, pin badges
  and scroll position stay aligned while sorting.
- **Quick Settings gestures and controls:** progress-driven pull-down sheet,
  swipe up outside the card or on its pill to close, downward overscroll
  stretch, borderless toggles, USB data toggle and a Settings shortcut. Cached
  layers keep the shade and battery/charge animations smooth.
- **External Wayland host apps:** Settings → Home / Apps → **Install apps**
  discovers compatible external Wayland `.desktop` entries in a background
  thread, looks up their icons and persists selections in `addedHostApps`.
  Host apps launch Wayland-only with GTK fullscreen/no-titlebar handling,
  oversized desktop app pan joystick (skipped for mobile apps), second-gesture
  back/home exit confirmation, and mobile form-factor reporting
  (`QT_QUICK_CONTROLS_MOBILE=true`, `PLASMA_PLATFORM=phone:handset`,
  `QT_SCALE_FACTOR=2.0`, Breeze Qt Quick Controls style when available) so
  adaptive apps such as KDE Discover use their phone layout.
- **Theme and lockscreen polish:** wallpaper luminance detection in C++
  (`wallpaperLight`) adapts Home/lock-screen text, icons and status-bar shades
  for light wallpapers, removes the white-theme overlay, and adds accent icon
  shadows only where light wallpaper needs them.
- **Gesture input fix:** left-edge back and bottom-edge home gestures now use
  `DragHandler` zones so normal taps pass through to app controls (such as
  Discover’s hamburger menu and bottom navigation), while edge swipes still
  work as before.
- **Settings controls:** new Home / Apps screen with shortcut count, manage-apps
  and install-apps entries, plus Debug toggles for the Apps screen and dummy
  apps (both off by default). A **Status bar** category toggles the status-bar
  battery percentage and volume indicator independently (both on by default,
  persisted in `Vixen/vixen-shell`). Settings buttons/shortcuts use flat rows
  and list entries with thin grey dividers and an accent divider between the
  Wi-Fi and Bluetooth toggles; only the Background shade and Screen timeout
  choices keep card backgrounds.

Included from 1.4.4:
- Lockscreen status row under the date (left-aligned): Wi-Fi, Bluetooth and an
  icon-only battery (disabled radios stay grey; the charging bolt slides/fades
  in from the left). The bottom charge row shows only the percentage while
  discharging and keeps `· Charging` while charging.
- Quick Settings battery redesign: percentage is vertically centred against
  the battery icon; when plugged in, the current connection mode (`USB` or
  `AC`) appears underneath, right-aligned, with both lines animating their
  recentering as connection state changes.
- Global overlay scale+fade motion rule in `VixenMotion.js` shared through
  `VixenOverlay.qml` / `VixenPopupCard.qml`: scale `0.92 → 1` + fade in over
  170 ms `OutCubic`, scale `1 → 0.94` + fade out over 130 ms `InCubic`,
  applied to the power menu, Files/Settings dialogs and overlays, and OSDs
  (media/volume) instead of their old vertical slide.
- Fixed USB/AC power-source detection in `VixenSystem::pollBattery()` (the
  unqualified call resolved to the member getter instead of the sysfs detector).


## Screenshots

<p float="left">
  <img src="https://github.com/user-attachments/assets/2bdd07d8-b939-4728-9a7f-f958b91fe4bb" width="24%" />
  <img src="https://github.com/user-attachments/assets/2e09f464-66a2-4b2f-b103-b0755db39037" width="24%" />
  <img src="https://github.com/user-attachments/assets/d0b7c14c-6007-4266-9985-abf39bc8743b" width="24%" />
  <img src="https://github.com/user-attachments/assets/7288b6d1-f2ca-43e7-811c-b202101468a0" width="24%" />
</p>

<p float="left">
  <img src="https://github.com/user-attachments/assets/26abde0c-1ada-48fe-aaf5-a7d106e8fe81" width="24%" />
  <img src="https://github.com/user-attachments/assets/64cef418-d7dd-45c2-bb36-0c02a94ef4cd" width="24%" />
  <img src="https://github.com/user-attachments/assets/bec3268a-a018-4ce8-a3d5-5da1d26c73b6" width="24%" />
  <img src="https://github.com/user-attachments/assets/b959bc98-89d2-4ad4-9163-034536528d67" width="24%" />
</p>

<p float="left">
  <img src="https://github.com/user-attachments/assets/f572621e-5b11-4290-84ce-27e87e1ced71" width="24%" />
  <img src="https://github.com/user-attachments/assets/15fb0ca0-9f00-4e0c-9829-d99f29fd7fc6" width="24%" />
  <img src="https://github.com/user-attachments/assets/7a3ba402-eb9c-4041-a999-e2e59c42df6a" width="24%" />
  <img src="https://github.com/user-attachments/assets/7f04323f-7e35-4880-adef-9a81a20e8ea8" width="24%" />
</p>

<p float="left">
  <img src="https://github.com/user-attachments/assets/d949f348-6926-4b1b-850e-66a1a3edfeb6" width="24%" />
  <img src="https://github.com/user-attachments/assets/1f3cec4f-2350-430c-84aa-5c47ce659505" width="24%" />
  <img src="https://github.com/user-attachments/assets/55ba315b-5abb-4b37-bfe9-08cde2d7f325" width="24%" />
</p>


The shell can be built and run on ordinary Linux desktops (**x86_64**) and on
the **AArch64** target hardware. The device build uses the exact same source
files and build script as desktop builds, so debugging and feature development
stay in one tree with no device-only fork.

## Features

- Qt Quick + Qt Wayland Compositor home screen at 720×1280: status bar, app
  tiles, optional full-bleed wallpaper, now-playing integration, lock screen,
  power menu, Quick Settings, virtual keyboard, volume/media OSDs and
  gesture-driven app switching.
- Theme engine with six accents (orange, blue, green, violet, pink, red) and
  accent/black/light background modes; shared `VixenTheme` palette consumed by
  every shell surface.
- **Lockscreen and Quick Settings status:** the lockscreen shows a left-anchored
  Wi-Fi/Bluetooth/icon-only battery row below the date, with a slide/fade
  charging bolt and charging-only text in the bottom row. Quick Settings centres
  the battery percentage against the icon and shows `USB`/`AC` underneath when
  plugged in, animating both lines back to vertical centre when unplugged.
- **Global overlay motion:** shared scale-and-fade popup transitions
  (`VixenOverlay` / `VixenPopupCard`) drive the power menu, OSDs and bundled
  app dialogs/overlays consistently.
- **Status bar and brightness polish:** while charging, a themed bolt icon
  slides in from the right of the battery with a fade while the battery and
  radio icons shift smoothly to make room (and slides/fades back out when
  charging stops). The Quick Settings and Settings brightness sliders animate
  automatic brightness changes (idle dim/restore and external updates) while
  user drags remain immediate.
- Foreground Wayland app lifecycle with the `org.vixen.App.<id>` D-Bus control
  protocol and `org.vixen.Shell` service (documented in `docs/APPS.md`).
  External host apps can be discovered, added and launched from Settings →
  Home / Apps → Install apps; they receive mobile form-factor environment
  (`QT_QUICK_CONTROLS_MOBILE=true`, `PLASMA_PLATFORM=phone:handset`,
  `QT_SCALE_FACTOR=2.0`) so adaptive phone interfaces pick their mobile layout.
- Hardware-aware `VixenSystem` backend:
  - **YMP-A1 target:** MTK LED/backlight dual-node sync, ACCDET headphone
    detection, sysfs battery/charging, libhybris/Mali client environment,
    Boot splash raw framebuffer hold and `update-splash-links.sh`, BlueZ,
    NetworkManager and WirePlumber integrations. Screen-off blanks the
    framebuffer through `/sys/class/graphics/fb0/blank` and invokes the
    optional `vixen-power-policy`, `vixen-suspend` and on-demand
    `vixen-connectivity` helpers when present (no-ops on other systems);
    Settings detects CONNSYS hardware while radios are powered down so
    Wi-Fi/Bluetooth toggles remain usable.
  - **Generic Linux (x86_64/AArch64):** asset directory resolved relative to
    the executable, standard `/sys/class/backlight/*` and
    `/sys/class/power_supply/*` fallbacks, user runtime/log paths, and
    graceful no-ops when device hardware or desktop services are absent.
- **Dynamic aspect-aware scaling:** shell UI and every bundled Qt Quick app
  share `qml/VixenViewport.qml` — one uniform scale factor fits the 720-wide
  design space, so content is never stretched. Tall displays expand layouts
  vertically, wide displays centre the phone-width content column, and
  near-square displays expand horizontally when the app allows spanning
  (override per app with `vixenHorizontalSpan: "allow" | "block"`). The
  compositor sends live Wayland xdg configure sizes so apps rescale when the
  shell window resizes, with a slight OutCubic transition when scaling
  changes. The status bar always spans the full viewable width with left/right
  groups anchored to the edges and a centred clock. Settings → Debug →
  “Disable GPU acceleration” switches bundled apps to the Qt Quick software
  renderer on their next launch (runtime marker; useful on host GPUs).
- Bundled apps are built together with the shell and staged into
  `<data-dir>/apps/`: Music (GStreamer + TagLib), Files, Settings, Terminal,
  Notes (Qt 6 Quick + Wayland), and Browser (Python/GTK3/WebKit2GTK wrapper
  and script). App QML and shared helpers resolve from the same data directory;
  Settings wallpaper/theme assets and Browser settings follow the same
  portable fallback paths as the shell.
- Additional compatible app binaries dropped into `<data-dir>/apps/` are
  launched with the historical `/opt/vixen-qt/apps/...` command lines rewritten
  to the resolved data directory automatically.























## Repository layout

| Path | Purpose |
| --- | --- |
| `src/main.cpp` | Native entry point: QQuickWindow setup, VixenSystem context object, QML loading, optional raw framebuffer splash hold. |
| `src/vixensystem.{h,cpp}` | Qt/QML backend: pollers, theme loading, app processes, D-Bus controls, power/idle/screen state, hardware adaptation. |
| `src/vixen-paths.h` | Documented runtime path resolution (device `/opt/vixen-qt` or standalone prefix; runtime/log/debug fallbacks). |
| `src/vixen-theme.h` | Shared Vixen color/theme derivation functions. |
| `src/shell-identity.h` | Shell name/version (`Vixen 1.5.1`). |
| `qml/shell.qml` | Complete declarative shell UI and Wayland compositor surface. |
| `qml/VixenViewport.qml` | Shared aspect-aware viewport metrics (uniform scale, content centring, horizontal-span policy) for shell and apps. |
| `qml/VixenMotion.js`, `qml/VixenOverlay.qml`, `qml/VixenPopupCard.qml` | Shared motion contract, global overlay backdrop and animated popup-card components. |
| `qml/VixenHeaderFilter.qml` | System-standard header with inline expanding filter/sort dropdown (no card background, extending accent divider). |
| `qml/VixenContextTransition.qml` | Shared forward context-menu transition helper. |
| `qml/apps/` | QML UI for the bundled Music, Files, Settings, Terminal and Notes apps. |
| `apps-src/` | C++ sources for the bundled apps plus Browser launcher/script. |
| `qml/QtQuick/VirtualKeyboard/Styles/vixen/` | Custom Vixen virtual-keyboard style (themed live). |
| `assets/icons/` | SVG icon set, including light-theme accent variants. |
| `assets/wallpapers/` | Built-in SVG wallpapers. |
| `assets/boot/` | Pre-rendered 12-variant boot splash PNGs and `update-splash-links.sh`. |
| `apps/` | Note about the bundled apps and optional additional drop-ins. |
| `docs/` | Full architectural, app-protocol, session, build and snapshot documentation. |
| `system/` | Target session/helper scripts, boot-splash raw generator and uninstall helper installed by `install.sh`. |
| `build.sh` | Architecture-aware build/stage script for `x86_64` and `aarch64`; on target hardware prompts to run manually or install as primary interface. |
| `install.sh` | Full installation / revert / status / Wayland+GPU check script for target hardware. |

## Building

Requirements on the build host:

- Linux with a C++17 compiler, `pkg-config`, and Qt 6 `moc` (no CMake/make
  needed; `build.sh` invokes the compiler directly).
- Qt 6 development modules: `Qt6Core`, `Qt6Gui`, `Qt6Qml`, `Qt6Quick`,
  `Qt6DBus`, and runtime QML modules `QtQuick.Controls`, `QtQuick.Effects`,
  `QtWayland.Compositor` (+ `XdgShell`), `QtQuick.VirtualKeyboard`.
- Music additionally needs GStreamer 1.0, GLib/GObject and TagLib development
  packages (`pkg-config`: `gstreamer-1.0 gobject-2.0 glib-2.0 taglib`).
- Browser needs runtime Python 3 + PyGObject + GTK3 + WebKit2GTK 4.1 (no
  compile step; included as a launcher + Python script).
- On Arch Linux for example: `qt6-base qt6-declarative qt6-wayland
  qt6-virtualkeyboard qt6-svg qt6-shadertools gstreamer taglib` (plus base dev
  tools).
- On Debian/Ubuntu: Qt 6 development packages for base, declarative, wayland,
  virtualkeyboard and shaders, `libgstreamer1.0-dev`,
  `libgstreamer-plugins-base1.0-dev`, `libglib2.0-dev`, `libtag1-dev`,
  `pkg-config` and `g++`; Browser runtime packages `python3-gi`,
  `gir1.2-gtk-3.0`, `gir1.2-webkit2-4.1`.

Build and stage for the host architecture:

```sh
./build.sh --arch x86_64
```

Build for the Meizu/YMP-A1 target (AArch64):

```sh
./build.sh --arch aarch64
```

The script produces:

```text
build/<arch>/moc_vixensystem.cpp      generated Qt meta-object source
dist/<arch>/bin/vixen-shell           shell executable
dist/<arch>/share/vixen/apps/   bundled app binaries + QML + Browser scripts
dist/<arch>/share/vixen/        staged runtime assets (shell.qml, qml/, icons/, wallpapers/, boot/)
```

`--clean` removes previous `build/<arch>` and `dist/<arch>` first;
`--arch host` selects `x86_64` or `aarch64` from `uname -m`.

### On-device build and primary-interface install

On target hardware the same repository can be cloned and built natively:

```sh
git clone <repository-url> vixen-shell
cd vixen-shell
./build.sh
```

On a Linux device `./build.sh` builds natively with the system Qt 6
libraries. `system/deps.sh` detects the distribution package manager
(`apk` on Alpine/postmarketOS, `apt-get` on Debian/Ubuntu, `pacman` on
Arch/EndeavourOS/Manjaro, plus `dnf`/`zypper`/`xbps-install`) and maps the
required build and runtime packages for that distro. Missing packages
(`g++`, Qt 6 base/declarative, GStreamer, TagLib, Qt 6 runtime/QML modules,
PipeWire, ALSA, BlueZ, GTK/WebKit/Python helpers) are installed automatically
with retries (using `sudo` when not root). After a successful device build it
asks:

```text
What would you like to do next?
  1) Compile and run manually (no system changes)
  2) Install Vixen as the primary interface (full installation)
```

Option 1 leaves `dist/<arch>/` ready to run inside an active Wayland session
with `dist/aarch64/bin/vixen-shell`. Option 2 runs `./install.sh --install`,
shows the full-installation disclaimer and asks for confirmation, then:

- checks runtime dependencies and automatically installs any missing packages
  using the detected distro package manager;
- checks Wayland compatibility and GPU acceleration (Qt Wayland platform
  plugin + QtWayland Compositor QML + active Wayland session, Mali/libhybris
  EGL or DRM render node with EGL/GLES); if nothing is detected it warns and
  asks whether to continue anyway;
- installs the runtime to `/opt/vixen-qt`, the session/helper scripts under
  `/usr/local` and `/etc/local.d`, the Vixen tty1 startup hook, and the boot
  splash/logo assets under `/opt/vixen-qt/boot` (raw framebuffer variants are
  generated from the PNGs);
- detects and disables the current desktop's tty1 autostart profile
  (XFCE/Plasma/GNOME/Sway/Hyprland/Weston/etc., any `/etc/profile.d` script
  launching a desktop on `/dev/tty1`), recording disabled/dormant profiles so
  the exact default desktop environment can be restored;
- backs up replaced system files and profile scripts under
  `/var/lib/vixen-install`;
- after installation, cleans up residual files that are no longer needed to
  free space: `build/<arch>` / `dist/<arch>` build outputs from the source
  tree, package-manager caches, and build-only dependencies that were
  auto-installed for compilation (runtime and bundled-app packages are kept).

The bootloader, boot partition images and preloader are never modified. After
installation, reboot to start Vixen. Existing Vixen user settings under
`/root/.config/Vixen` are preserved.

`./install.sh --install` can also be run directly (it builds first if needed);
`./install.sh --from-build` installs an existing `dist/` tree; `--dry-run`
runs checks/prompts without changing files; `--check` prints only the
Wayland/GPU compatibility result; `--status` shows install/default-desktop
state.

To reverse the installation and return to the default desktop environment:

- Settings → Debug → **Restore default desktop** (two-step confirmation: the
  second warning explains that all Vixen data will be permanently deleted),
  or
- `./install.sh --uninstall --reboot` / `/usr/local/sbin/vixen-uninstall --reboot`.

The uninstaller re-enables the recorded default desktop tty1 profile (including
dormant `*.sh.disabled` profiles), restores replaced platform files from
backup, and removes everything Vixen added: `/opt/vixen-qt`, Vixen helper
scripts and local.d hooks (including any legacy/pre-existing Vixen copies that
are no longer needed), auto-installed packages, and all Vixen configs, caches,
wallpapers, notes, logs, runtime markers and temporary files. Pre-existing
system helpers such as tty1 autologin and platform local.d scripts (backlight,
console blanking, SD automount, Mali mounts) are kept.

### AArch64 / YMP-A1 cross build

`build.sh --arch aarch64` uses the project's existing `mali-build` Docker
container when available (Alpine AArch64 musl cross compiler + Qt 6.12.1
headers/libs and Wayland sysroot under `/build`). Override the container name
with `VIXEN_BUILD_CONTAINER`. To use another cross toolchain without Docker:

```sh
AARCH64_CXX=aarch64-linux-gnu-g++ \
AARCH64_QT_INCLUDE=/path/to/aarch64/qt6/include \
AARCH64_QT_LIBDIR=/path/to/aarch64/qt6/lib \
VIXEN_BUILD_CONTAINER=none ./build.sh --arch aarch64 --clean
```

The script links the same Qt 6 modules as the device build
(`Qt6Quick`, `Qt6Qml`, `Qt6Gui`, `Qt6DBus`, `Qt6Core`) and targets the YMP-A1
Qt 6.12.1 ABI. The output binary includes all target hardware hooks at
runtime; no separate device-only source tree is required.

### Deploying to the YMP-A1 device (existing workflow)

The standalone tree is drop-in compatible with the device's current
`/opt/vixen-qt` layout: no session-script changes, version bump, or separate
device fork are needed. For a normal update:

```sh
./build.sh --arch aarch64
# copy shell + bundled app binaries and QML/scripts to the device
scp dist/aarch64/bin/vixen-shell root@<device>:/opt/vixen-qt/vixen-shell.new
scp dist/aarch64/share/vixen/apps/vixen-* root@<device>:/opt/vixen-qt/apps/
scp dist/aarch64/share/vixen/apps/*.qml root@<device>:/opt/vixen-qt/apps/
scp src/main.cpp src/vixensystem.cpp src/vixensystem.h src/vixen-paths.h \
    src/vixen-theme.h src/shell-identity.h root@<device>:/opt/vixen-qt/src/
scp qml/shell.qml root@<device>:/opt/vixen-qt/shell.qml
# then on device: chmod +x /opt/vixen-qt/vixen-shell.new &&
#   mv /opt/vixen-qt/vixen-shell.new /opt/vixen-qt/vixen-shell
```

Copy `qml/QtQuick/VirtualKeyboard/Styles/vixen/style.qml` and any changed
icons/boot assets to the same relative paths under `/opt/vixen-qt/` when those
files are updated. The existing manual device compile command in
`docs/BUILD.md` continues to work after adding `vixen-paths.h` to
`/opt/vixen-qt/src/`; `VixenPaths` resolves `/opt/vixen-qt` automatically.

## Running

From the staged build tree:

```sh
./dist/x86_64/bin/vixen-shell
# or on target:
./dist/aarch64/bin/vixen-shell
```

`main.cpp` resolves the runtime data directory in this order (see
`src/vixen-paths.h`):

1. `VIXEN_DATA_DIR` environment variable if set.
2. `<exe-dir>/../share/vixen` when it contains `shell.qml` (staged
   standalone layout above).
3. `/opt/vixen-qt` when it contains `shell.qml` (YMP-A1 device layout; all
   existing session scripts and paths remain unchanged).
4. Fallback relative `<exe-dir>/../share/vixen`.

On the device the session script starts `/opt/vixen-qt/vixen-shell` with the
existing Qt EGLFS/libhybris environment, so deploying the AArch64 binary to
`/opt/vixen-qt/vixen-shell` is identical to the existing workflow. On a desktop
choose an appropriate `QT_QPA_PLATFORM` for your session (for example
`wayland`, `xcb`, `eglfs`, or `offscreen` for a headless smoke test). The shell
creates the nested Wayland socket `wayland-vixen` for its client apps, and the
bundled apps are found automatically in `<data-dir>/apps/`.

Optional environment overrides (useful for tests and desktop setups):

| Variable | Effect |
| --- | --- |
| `VIXEN_DATA_DIR` | Explicit runtime asset directory. |
| `VIXEN_SHELL_QML` | Load a specific `shell.qml` path during development. |
| `VIXEN_DEBUG_DIR` | Debug marker directory (defaults to `/run/vixen-debug` on device/root, runtime dir otherwise). |
| `VIXEN_RUN_DIR` | State file directory for `vixen-qt-backlight-saved`/`vixen-qt-session-stop`. |
| `VIXEN_LOG_DIR` | Per-app log directory (default `/var/log` on device, runtime logs dir otherwise). |
| `VIXEN_BACKLIGHT_DIR` | Explicit backlight/LED sysfs directory. |
| `VIXEN_BATTERY_DIR` | Explicit battery power-supply sysfs directory. |
| `VIXEN_SETTINGS_CONF` | Config file used by `assets/boot/update-splash-links.sh`. |
| `QSG_RENDER_LOOP` | Override the default `basic` render loop. |
| `VIXEN_IDLE_TIMEOUT` | Override default idle timeout seconds on first run. |
| `VIXEN_WINDOW_SIZE` | Host/test window size as `WxH` (e.g. `1280x720`, `1000x1000`, `540x1260`); the shell is also resizable live. |
| `VIXEN_WINDOW_WIDTH`, `VIXEN_WINDOW_HEIGHT` | Individual host window dimensions (alternative to `VIXEN_WINDOW_SIZE`). |
| `VIXEN_FULLSCREEN` | Set to `1` to start the host shell fullscreen. |

Settings are stored through `QSettings("Vixen", "vixen-shell")` and
`QSettings("Vixen", "vixen-settings")` (on the device: `/root/.config/Vixen/`;
on a desktop user session: `$XDG_CONFIG_HOME/Vixen/`).

## Hardware adaptation notes

- **YMP-A1 target:** writes both `/sys/class/leds/lcd-backlight/brightness`
  and `/sys/class/backlight/lcd-backlight/brightness`; prefers
  `/sys/class/power_supply/{battery,ac,usb}`; scans `/sys/class/input` for
  `ACCDET`; launches apps with `/opt/mali/lib` libhybris variables when that
  directory exists; paints `boot/boot-splash.raw` to `/dev/fb0` until the
  first QML frame when present; invokes `boot/update-splash-links.sh` on theme
  changes for initramfs theme matching.
- **Generic Linux:** falls back to the first `/sys/class/backlight/*` device
  and scans `/sys/class/power_supply` for Battery/Mains/USB entries; skips
  Mali/libhybris environment injection; keeps debug/runtime/log files in
  user-writable XDG runtime locations; starts without `/dev/fb0` or raw boot
  splash; bundled apps use the same data-dir resolution and run without device
  hardware (Music library roots include the user's home, Files starts at the
  user's home, Browser inherits the system GL stack).
- **App compatibility:** the bundled apps (Music, Files, Settings, Terminal,
  Notes, Browser) are built/staged into `<data-dir>/apps/` (on device
  `/opt/vixen-qt/apps/`) and use the same portable data-dir resolution for QML
  and assets. The `org.vixen.App.<id>` D-Bus/`org.vixen.Shell` contracts are
  unchanged; see `docs/APPS.md` and `apps/README.md`.
- **OS branding:** the shell reads the underlying system's `/etc/os-release`
  (`NAME`/`PRETTY_NAME`) for the Settings About OS line and the boot-splash
  “Powered by …” label; it does not hardcode Vixen over the OS brand.

## Documentation and code comments

- [`docs/README.md`](docs/README.md) — documentation index.
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — boot/session flow, display
  and GPU stack, shell layers, gestures, connectivity, power model.
- [`docs/APPS.md`](docs/APPS.md) — app launch lifecycle, D-Bus protocols, app
  contracts.
- [`docs/SESSION.md`](docs/SESSION.md) — startup scripts, supervisor, debug
  controls, boot splash, hardware paths.
- [`docs/BUILD.md`](docs/BUILD.md) — cross-build environment and device deploy
  workflow (for the full Vixen OS image).
- [`docs/SNAPSHOT.md`](docs/SNAPSHOT.md) — snapshot and flashable ROM workflow.

Code is documented in-file for human readers: `src/vixen-paths.h` explains
path resolution; `src/vixensystem.h` documents the QML backend contract;
`src/vixensystem.cpp` documents each poller, hardware abstraction, D-Bus
protocol and app lifecycle; `src/main.cpp` documents the host startup and
splash handshake; `qml/shell.qml` documents the compositor layering and state
machine. License identifiers are included at the top of source files.

## License

Vixen shell code, QML, artwork and documentation are MIT-licensed; see
[LICENSE](LICENSE) and [NOTICE.md](NOTICE.md) for the Qt-derived virtual
keyboard style header and runtime dependency notes.
