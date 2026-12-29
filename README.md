# Vixen 

Vixen is a mobile Qt 6 Quick / Qt Wayland Compositor shell that was originally
made for a Chinese android based media player (YMP-A1). This repository 
distributes the **shell and its bundled applications** - compositor host, QML
desktop UI, Music, Files, Settings, Terminal, Notes, Browser, themes, icons,
wallpapers and virtual-keyboard style - as a standalone, fully open-source
project.

## Reporting bugs, test results etc
We've got a discord channel set up for this, you can grab the invite [here](https://discord.gg/FuuCAXWj9P).

### **HUGE DISCLAIMER**
This project was co-developed using DeepSeek V4.1 Flash 1214!!!
If you are not interested in AI generated work then you are welcome to look away!

Current version: **Vixen 1.5.2** (`src/shell-identity.h`; hotfix release `v1.5.2-hotfix`).

## Socials and external contact

Wish to support me? [Ko-fi](https://ko-fi.com/keithjackal) \
<img width="42.8" height="46.4" alt="keithblobby" src="https://github.com/user-attachments/assets/534ddf07-f616-4576-b97e-756882927019" />

Interested in my other socials? [Linktree](https://linktr.ee/keithjackal) \
<img width="51.2" height="51.2" alt="Keith" src="https://github.com/user-attachments/assets/e656c001-9c01-4c36-ab86-030a8615ca6b" />

## Release notes

New in 1.5.2-hotfix:
- **UI scaling hotfix:** `VixenDisplay` now tracks the active screen's live
  resolution and DPI without hard-coded panel resolutions or a reference DPI,
  and Settings shows the active display metrics. `VixenViewport` applies
  scaling immediately; SVG/raster assets, layered effects, and curve text
  glyphs use quantized supersampling, mipmaps and anti-aliasing so text and
  icons stay sharp and smooth at fractional UI scales.
- **Background music playback:** the screen-off suspend loop now defers
  suspend-to-RAM while an ALSA playback stream is active, so Music keeps
  playing with the screen locked/off on battery (normal suspend resumes after
  playback pauses/stops). Root cause of the previous silent playback was the
  MT6755 PCM suspend/resume failure (`snd_pcm_drop: File descriptor in bad
  state`).
- **All-core CPU policy and Debug cleanup:** removed the **Enable small cores**
  and **Force max clockspeed** Debug options (max-clock caused minor screen
  corruption on target hardware). All available cores are used while awake
  (stock HICA re-enabled, HPS hotplug off, CPUs 0–7 online, MTK interactive
  scaling only where available); on lock/screen-off, performance cores are
  parked while efficiency cores stay online (MT6755 CPUs 0–3), and
  single-cluster/non-big.LITTLE systems are left to the kernel scheduler.
- **Portable battery gauge:** battery percentage/status and Settings battery
  telemetry now auto-detect any `/sys/class/power_supply` battery
  (`BAT0`/`BAT1`/`battery`) with fallbacks to charge/energy counters, and
  mains/USB power-source scanning works across target hardware.
- **Installer dependency hardening:** runtime checks now include `bluez` and
  `bluez-tools`; audio dependencies are subsystem-agnostic (PipeWire or
  PulseAudio selected from the active/installed stack, even on PulseAudio
  systems without a PipeWire conflict; `VIXEN_AUDIO_BACKEND` override). Shell
  volume control, volume OSD/step helpers, and the session supervisor work
  with PipeWire (`wpctl`), PulseAudio (`pactl`), and ALSA (`amixer`).
- **On-device build logger:** `build.sh` now saves a complete text log to
  `/var/log/vixen-build.log` on target hardware (host builds use
  `build/vixen-build.log`; override with `VIXEN_BUILD_LOG`), including
  dependency installs, compile/link output, and install-phase output for
  diagnostics/export.
- **Dynamic resolution/DPI scaling and UI scaling option:** the shared
  `VixenDisplay` tracks the currently active screen's resolution and DPI live
  (env/Qt/EDID/Android density props; no fixed panel resolution or reference
  DPI) and `VixenViewport` fits the authored design to the active viewport
  using that screen's physical/logical density ratio. Settings → Display →
  **UI scaling** adds an Automatic DPI scaling toggle and live 75–125% UI
  scale slider persisted in `Vixen/vixen-settings`; portrait high-DPI layouts
  span extra logical width, while landscape/wide displays keep the centred
  phone column.
- **Version/assets:** `VIXEN_SHELL_VERSION` and Settings → About report
  **1.5.2**; all 12 boot-splash PNG/raw variants show `Version 1.5.2`; README
  now keeps only current-version release notes; docs updated.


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
**AArch64** Linux systems. The same source files and build script are used
across platforms, so debugging and feature development stay in one tree.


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

Build and stage:

```sh
./build.sh 
```

Build clean:
```sh
./build.sh --clean
```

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
3. Fallback relative `<exe-dir>/../share/vixen`.

Choose an appropriate `QT_QPA_PLATFORM` for your session (for example
`wayland`, `xcb`, `eglfs`, or `offscreen` for a headless smoke test). The shell
creates the nested Wayland socket `wayland-vixen` for its client apps, and the
bundled apps are found automatically in `<data-dir>/apps/`.


## Features

- Qt Quick + Qt Wayland Compositor home screen, status bar, app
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
- Hardware-aware `VixenSystem` backend: auto-detects standard Linux
  `/sys/class/backlight/*`, `/sys/class/power_supply/*` and input devices, with
  optional platform integrations for GPU/display, boot splash, power and
  connectivity helpers. Desktop/other Linux systems resolve assets relative to
  the executable and keep runtime/log/debug files in user-writable locations;
  unavailable hardware or desktop services degrade gracefully.
- **Dynamic resolution/DPI/aspect-aware scaling:** shell UI and every bundled
  Qt Quick app share `qml/VixenViewport.qml` + `VixenDisplay` — one uniform
  scale per active display, never stretched. `VixenDisplay` tracks the active
  screen's current resolution, physical DPI and Qt logical DPI (Qt
  metrics/EDID/Android density props, with `VIXEN_SCREEN_DPI` override), and
  `VixenViewport` combines the fitted design scale with that screen's
  physical/logical density ratio without hard-coded panel resolutions or
  reference DPI. Settings → Display → **UI scaling** configures automatic DPI
  scaling and a 75–125% scale multiplier live; tall displays expand layouts
  vertically, wide displays centre the phone-width content column, and
  near-square/high-DPI portrait displays expand horizontally when the app
  allows spanning (override per app with
  `vixenHorizontalSpan: "allow" | "block"`). Scaling/layout updates are
  applied directly (no animated intermediate transforms), while SVG/raster
  assets and layered effects use quantized supersampling, mipmapped/AA
  filtering and vector curve glyphs so text and icons remain crisp and
  anti-aliased at fractional scales. The compositor sends live Wayland xdg
  configure sizes so apps rescale when the shell window resizes. The status
  bar always spans the full viewable width with left/right groups anchored to
  the edges and a centred clock. Settings → Debug → “Disable GPU acceleration” switches
  bundled apps to the Qt Quick software renderer on their next launch (runtime
  marker; useful on host GPUs).
- Bundled apps are built together with the shell and staged into
  `<data-dir>/apps/`: Music (GStreamer + TagLib), Files, Settings, Terminal,
  Notes (Qt 6 Quick + Wayland), and Browser (Python/GTK3/WebKit2GTK wrapper
  and script). App QML and shared helpers resolve from the same data directory;
  Settings wallpaper/theme assets and Browser settings follow the same
  portable fallback paths as the shell.
- Additional compatible app binaries dropped into `<data-dir>/apps/` are
  launched from the resolved data directory automatically.
  























## Repository layout

| Path | Purpose |
| --- | --- |
| `src/main.cpp` | Native entry point: QQuickWindow setup, VixenSystem context object, QML loading, optional raw framebuffer splash hold. |
| `src/vixensystem.{h,cpp}` | Qt/QML backend: pollers, theme loading, app processes, D-Bus controls, power/idle/screen state, hardware adaptation. |
| `src/vixen-paths.h` | Documented runtime path resolution (standalone prefix, overrides and fallbacks). |
| `src/vixen-theme.h` | Shared Vixen color/theme derivation functions. |
| `src/shell-identity.h` | Shell name/version (`Vixen 1.5.2`). |
| `qml/shell.qml` | Complete declarative shell UI and Wayland compositor surface. |
| `qml/VixenViewport.qml` | Shared aspect/DPI-aware viewport metrics (uniform scale, content centring, horizontal-span policy) for shell and apps. |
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
| `docs/` | Architectural, app-protocol, session and build documentation. |
| `build.sh` | Architecture-aware build/stage script for `x86_64` and `aarch64`. |



Optional environment overrides (useful for tests and desktop setups):

| Variable | Effect |
| --- | --- |
| `VIXEN_DATA_DIR` | Explicit runtime asset directory. |
| `VIXEN_SHELL_QML` | Load a specific `shell.qml` path during development. |
| `VIXEN_DEBUG_DIR` | Debug marker directory. |
| `VIXEN_RUN_DIR` | State file directory for `vixen-qt-backlight-saved`/`vixen-qt-session-stop`. |
| `VIXEN_LOG_DIR` | Per-app log directory (`/var/log` when root, runtime logs dir otherwise). |
| `VIXEN_BACKLIGHT_DIR` | Explicit backlight/LED sysfs directory. |
| `VIXEN_BATTERY_DIR` | Explicit battery power-supply sysfs directory. |
| `VIXEN_SETTINGS_CONF` | Config file used by `assets/boot/update-splash-links.sh`. |
| `QSG_RENDER_LOOP` | Override the default `basic` render loop. |
| `VIXEN_IDLE_TIMEOUT` | Override default idle timeout seconds on first run. |
| `VIXEN_WINDOW_SIZE` | Host/test window size as `WxH` (e.g. `1280x720`, `1000x1000`, `540x1260`); the shell is also resizable live. |
| `VIXEN_WINDOW_WIDTH`, `VIXEN_WINDOW_HEIGHT` | Individual host window dimensions (alternative to `VIXEN_WINDOW_SIZE`). |
| `VIXEN_FULLSCREEN` | Set to `1` to start the host shell fullscreen. |

Settings are stored through `QSettings("Vixen", "vixen-shell")` and
`QSettings("Vixen", "vixen-settings")` (user config location:
`$XDG_CONFIG_HOME/Vixen/`).

## Platform notes

- **Linux compatibility:** standard `/sys/class/backlight/*` and
  `/sys/class/power_supply/*` discovery with fallbacks for battery charge/energy
  counters; skips unavailable GPU/device environment injection; keeps
  debug/runtime/log files in user-writable XDG locations; starts without
  `/dev/fb0` or raw boot splash. Bundled apps use the same data-dir resolution
  and run without special hardware (Music library roots include the user's
  home, Files starts at the user's home, Browser inherits the system GL stack).
- **App compatibility:** the bundled apps (Music, Files, Settings, Terminal,
  Notes, Browser) are built/staged into `<data-dir>/apps/` and use the same
  portable data-dir resolution for QML and assets. The
  `org.vixen.App.<id>` D-Bus/`org.vixen.Shell` contracts are described in
  `docs/APPS.md` and `apps/README.md`.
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
  controls and boot splash.
- [`docs/BUILD.md`](docs/BUILD.md) — build environment and developer notes.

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
