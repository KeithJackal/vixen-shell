# Architecture

## 1. Boot to desktop

### Boot chain and eMMC layout

| Partition | Node | Size | Contents / role |
|---|---|---|---|
| `recovery` | `/dev/mmcblk0p1` | 16 MiB | **Vixen OS boot image**: kernel #25 + initramfs with subpartition-scan/udev timeout fixes (`vixen-recovery-splash.img`, identical to `vixen-recovery-splash-subpartfix.img`, 14,956,544 bytes, sha256 `615f8a1d30c5f7a936817dc073c6c24771774456dda2d10b294818ad71e7e1ed`). Pre-initramfs-fix kernel #25 image retained as `vixen-recovery-splash-gpuclkfix.img`. This is the slot flashed for normal boot and the same slot TWRP would occupy. |
| `para` | `/dev/mmcblk0p2` | 512 KiB | Contains `boot-recovery`; directs LK to boot `p1`. Never wiped by the flash kits. |
| `lk` / `lk2` | `/dev/mmcblk0p18` / `p19` | 1 MiB each | Little Kernel bootloader, identical copies. **Never flash.** |
| `boot` | `/dev/mmcblk0p20` | 16 MiB | Stock Android boot image; unused by Vixen. **Never flash.** |
| `vendor` / `system` | `/dev/mmcblk0p27` / `p28` | ~1.5 GiB / ~1.8 GiB | Stock read-only firmware/Mali partitions mounted by `70-mali.start`. |
| `cache` | `/dev/mmcblk0p29` | 432 MiB | Unused by Vixen. |
| `userdata` | `/dev/mmcblk0p30` | ~10.6 GiB | Nested GPT: `pmOS_boot` (487 MiB ext2, `/boot`) + `pmOS_root` (~10.2 GiB ext4, `/`, auto-grown by initramfs to fill `userdata`). |

Normal boot: **LK (`p18`/`p19`)** → reads `para` (`boot-recovery`) → loads
`recovery` (`p1`) Android boot image (kernel #25 + tailored initramfs) →
initramfs maps `userdata` (`p30`) as `/dev/loop0` with nested `loop0p1`
(`pmOS_boot`) and `loop0p2` (`pmOS_root`) → mounts root and starts OpenRC/Qt.
`p1` is not the bootloader; the bootloader (`lk`/`lk2`) and `boot` (`p20`) are
never touched by Vixen flashing. TWRP is deliberately not used because it also
lives in `p1`, so flashing Vixen over TWRP always removes TWRP.

`p1` was rebuilt by replacing `init_2nd.sh` in the original root-owned cpio
with CRC32 XZ (`cu`) and cmdline appended
`quiet loglevel=0 logo.nologo vt.global_cursor_default=0`. The initramfs also
carries the boot-reliability fix: `mount_subpartitions` retries
`blockdev --rereadpt` on the loop device when the kernel's initial loop
partition scan fails silently (the 3.18 kernel ignores `BLKRRPART` errors), and
`setup_udev` waits for udevd readiness while capping `udevadm settle` at 2 s
instead of the 120 s default. This prevents intermittent black-screen boots
into the postmarketOS debug shell and the 120 s udev settle stall. With default
`bootLogs=false`, `init_2nd.sh` unbinds fbcon, sets backlight raw 128 and
paints the active theme/accent Vixen splash (`boot-splash.raw` symlink) to
both fb pages after mounting root, hiding kernel/console output. With
persistent `bootLogs=true` it skips the splash, leaves fbcon bound, raises
printk and dumps early dmesg, showing OpenRC/session console logs.
- `start-vixen-qt-session` unbinds fbcon before running shells (preventing
  hardware volume/media key console echo over the compositor) and paints the
  raw splash before each shell start/restart unless boot logs are enabled.
  `vixen-shell` `main.cpp` keeps repainting the raw logo until QML's first
  `frameSwapped` calls `VixenSystem::notifyFirstFrame`; the QML `bootSplash`
  overlay shows logo, fades in "Powered by Vixen", runs a three-dot loader and
  simultaneously crossfades to Home/shell over 450 ms. Soft reboot restarts
  shell/session loop and replays this animation. The MTK LED driver exposes
  two backlight sysfs nodes with separate caches (`/sys/class/leds/lcd-backlight`
  and `/sys/class/backlight/lcd-backlight`); `VixenSystem::writeBacklightRaw()`
  and the session/local scripts write both, and the OpenRC `backlight` service
  is disabled (removed from `default` runlevel and cache) because its stale
  saved `0` turned the panel PWM off after initramfs set the splash. The idle
  screen timer is not
  armed during boot: QML calls `VixenSystem::notifyBootComplete()` when
  `bootRevealAnim` finishes (or on the first swapped frame when `bootLogs=true`
  skips the splash), and only then does `restartIdleTimer()` start the timeout,
  so the display cannot sleep mid-boot and the timeout begins at Home.
### Flashing a clean install

A clean install writes only `recovery` (`p1`) and `userdata` (`p30`). LK
fastboot is exposed with `unlocked: yes`, `secure: no`, `slot-count: 0` and
`max-download-size: 0x8000000` (128 MiB). The primary ROM package is
`fastboot/` inside each snapshot: the 15 MiB recovery image flashes directly;
the ~3.5 GiB raw GPT root image is compressed as `vixen-root.img.zst` and
flashed to `userdata` with the fastboot host's sparse/chunk splitting
(`fastboot -S 120M flash userdata …`) after decompression and checksum
verification. The fallback kit `reflash/` uses mtkclient in BROM/preloader
mode with the boot0 preloader only as the handshake argument. Neither kit ever
writes `boot`, `lk`/`lk2`, preloader, `para`, `vendor` or `system`; user
configs under `/root/.config/Vixen/` are excluded so first boot is clean.

The device can also be rebooted into LK fastboot from the running system by
making Linux issue the `reboot(LINUX_REBOOT_CMD_RESTART2, "bootloader")`
syscall: the MTK watchdog restart handler calls `rtc_mark_fast()`, so LK
selects fastboot on the next boot. From the LK boot menu, volume keys select
Recovery/Fastboot and confirm.

### Session startup

1. OpenRC boots `getty` on tty1; `/usr/local/sbin/autologin-root` runs
   `/bin/login -f root`.
2. `/etc/profile.d/99-vixen-qt-tty1.sh` detects tty1 without `DISPLAY` and runs
   `/usr/local/sbin/start-vixen-qt`. `99-xfce-tty1.sh.disabled` and
   `start-xfce` remain only as a manual XFCE fallback (Xorg/XFCE are disabled
   by default).
3. `start-vixen-qt` rotates session/daemon logs to `.1` and `exec`s
   `dbus-run-session -- /usr/local/sbin/start-vixen-qt-session` with output at
   `/var/log/vixen-qt-session.log`.
4. `start-vixen-qt-session` configures ALSA mixer routes, acquires
   `/run/vixen-qt-session.lock`, cleans stale sockets/daemons, starts
   `vixen-session-supervisor`, waits for `/run/user/0/pipewire-0`, exports the
   Mali/Qt environment, and runs `/opt/vixen-qt/vixen-shell` in a restart loop.

Process tree:

```
login -> dbus-run-session -> start-vixen-qt-session
  |- vixen-session-supervisor
  |    |- pipewire
  |    |- wireplumber
  |    |- pipewire-pulse
  |    |- headphone-daemon (Python, ACCDET polling -> amixer)
  |- vixen-shell (Qt EGLFS compositor + QML shell)
       |- vixen-music (Wayland GPU client, may survive in background)
       |- vixen-files (Wayland GPU client, foreground only)
       |- vixen-settings / vixen-terminal (Wayland GPU clients, foreground only)
       |- qml notes.qml / other Wayland clients while foreground
```

`/etc/local.d/70-mali.start` mounts stock `/system` (p28) and `/vendor` (p27)
read-only at boot; `/etc/local.d/65-vixen-media-keys.start` loads the media key
module.

## 2. Display and GPU stack

- Framebuffer: `/dev/fb0`, 720x1280 visible, 32bpp, stride 2944, virtual height
  2560 (two pages). Mtkfb metadata says BGRA8888, while Mali EGL window buffers
  are RGBA8888.
- libhybris runtime `/opt/mali/lib`:
  - `HYBRIS_EGLPLATFORM=fbdev` for the compositor; `libhybris/eglplatform_fbdev.so`
    (source `mali/fbdev_window.cpp`) wraps the fbdev window as an
    `ANativeWindow`.
  - gralloc1 allocations strip `GRALLOC_USAGE_HW_FB` (avoid fb0 aliasing) and
    use cached CPU mappings (`SW_READ_OFTEN|SW_WRITE_OFTEN`).
  - `eglSwapBuffers` copies rows into a back fb page and calls
    `FBIOPAN_DISPLAY` with a `var` whose blue offset makes mtkfb select
    RGBX8888 scanout (no channel swap). This gives double-buffered page flips.
  - `HYBRIS_EGLPLATFORM=wayland` for Wayland clients:
    `libhybris/eglplatform_wayland.so` + `libEGL.so` Wayland platform support +
    `android_wlegl` protocol. The compositor's libhybris EGL exposes
    `EGL_WL_bind_wayland_display` and creates the `android_wlegl` server global
    via `libhybris-platformcommon` (`server_wlegl*`). Qt Wayland's default
    `wayland-egl` client-buffer integration turns client wl_buffers into EGL
    images/textures using gralloc native handles, so client Qt Quick scenes are
    rasterized by Mali GPU and composited by the shell's GPU scene graph.
- WebKitGTK browser acceleration: `vixen-browser` runs with
  `LD_LIBRARY_PATH=/opt/mali/lib:...`, `HYBRIS_EGLPLATFORM=wayland`,
  `LIBGLESV2=/vendor/lib64/egl/libGLES_mali.so`, `GDK_GL=gles` and
  `HardwareAccelerationPolicy.ALWAYS`. The patched libhybris `libEGL.so`
  advertises/creates a surfaceless EGL platform and aliases extension GL
  names to the musl wrapper / direct Mali driver, so WebKitGTK's Skia GPU
  compositing/rasterization runs on Mali; CSS transform/compositor test pages
  run at ~59 fps vs ~30 fps with the previous software workaround. WebGL
  (ANGLE) remains disabled.
- Compositor Qt environment (in `start-vixen-qt-session`):
  `QT_QPA_PLATFORM=eglfs`, `QT_QPA_EGLFS_FB=/dev/fb0`,
  `QT_QPA_EGLFS_INTEGRATION=none`, `QT_QPA_EGLFS_FORCE888=1`,
  `QT_WAYLAND_SERVER_BUFFER_INTEGRATION=shm-emulation-server`,
  `QT_IM_MODULE=qtvirtualkeyboard`, `LD_LIBRARY_PATH=/opt/mali/lib:/usr/lib:/lib`.
  `main.cpp` calls `QQuickWindow::setDefaultAlphaBuffer(true)` (no LD_PRELOAD
  shim needed) and adds `/opt/vixen-qt/qml` to QML import path.
- Display timing: the stock LCM driver's `PLL_CLOCK=210` runs the panel at a
  measured 58.1 Hz scanout (~17.2 ms vsync). `start-vixen-qt-session` retunes
  the live DSI MIPI PLL to 217 through `/sys/kernel/debug/mtkfb`
  (`clk_change:217`), yielding ~60.1 Hz (~16.64 ms vsync) with no boot/kernel
  image change. The debugfs call mutates the live LCM params, so the 60 Hz
  timing persists across display sleep/wake; `/run/vixen-mipi-clk-217` avoids
  repeating it on same-boot session restarts, and it is reapplied on boot.
- CPU scheduling: the system now uses all available cores while awake. On
  MT6755 `start-vixen-qt-session` re-enables the stock HICA algorithm
  (`/proc/ppm/policy/hica_power_state=-1`), disables HPS hotplug
  (`/proc/hps/enabled=0`) and onlines every present CPU (0–7), leaving dynamic
  `interactive` cpufreq in place with `target_loads=30`/`hispeed_freq` only
  when the MTK interactive governor directory exists; other target hardware
  leaves its stock scheduler/governor untouched. While locked/screen-off,
  `vixen-power-policy` parks performance-cluster cores (higher
  `cpuinfo_max_freq`) and keeps the efficiency cluster online if the hardware
  exposes heterogeneous clusters (MT6755: CPUs 0–3 LITTLE stay online, CPUs
  4–7 big are offlined); single-cluster/non-big.LITTLE systems are left to the
  kernel scheduler. `screen-on` touches `/run/vixen-suspend.stop`, onlines all
  CPUs again and restores the interactive tuning where present. The DSI MIPI
  PLL is retuned from stock 210 (~58.1 Hz) to 217 (~60.1 Hz scanout) via
  `clk_change:217` in `/sys/kernel/debug/mtkfb`; `/run/vixen-mipi-clk-217`
  avoids repeating it on same-boot restarts. All CPU changes are runtime
  `/proc`/sysfs only; no kernel or bootloader changes.
### Dynamic scaling / aspect policies

All shell UI and bundled apps use `qml/VixenViewport.qml` with an authored
720-wide layout design space (shell base 720x1280; app viewport 720x1214 below
the 66 px status bar). These are layout coordinates, not a fixed target display
resolution. Scaling is always a single uniform factor fitted to the current
active window/viewport: `fitScale = min(width/baseWidth, height/baseHeight)`.
`VixenDisplay` (shared context property in shell/apps) tracks the currently
active screen's live pixel resolution, physical DPI, Qt logical DPI and device
pixel ratio; DPI detection uses `VIXEN_SCREEN_DPI`, active-screen Qt metrics,
EDID (preferring the active connector), or Android `ro.sf.lcd_density`, with
no hard-coded panel resolution or reference DPI. Automatic DPI scaling compares
that screen's reported physical DPI with its own Qt logical DPI and caps the
ratio at `fitScale` (when unreported/equal, the fitted scale is used).
`VixenDisplay` persists `autoDpiScaling` + `uiScalePercent` (75–125) in
`Vixen/vixen-settings`; Settings → Display → **UI scaling** edits them live
and shows the active resolution/DPI. Content is never stretched.

- High-DPI/density-scaled panels: `scale = min(fitScale, physicalDpi /
  logicalDpi) * userScale` (only when the active screen reports a distinct
  physical/logical density); logical width/height grow so elements keep a
  consistent physical density and portrait shell/app layouts can span the
  extra logical width.
- Narrow/tall displays (e.g. 9:21): width scale wins, logical height grows and
  lists/viewports expand vertically (home spacing, Music player spacing,
  Settings/Files/Terminal lists, etc.).
- Wide displays (e.g. 16:9): height scale wins and the 720-wide content column
  is anchored in the centre for the shell and block-policy apps.
- Near-square displays (aspect ~0.75–1.35): logical width also grows; apps can
  allow horizontal content spanning (Files grid adds columns, Terminal/Notes/
  Browser use the extra width) or block it (Music, Settings stay as a centred
  column). Each app exposes `vixenHorizontalSpan: "allow" | "block"`.
- The status bar lives in a full-viewable-width layer (uniformly scaled, never
  stretched): left/right groups anchor to the display edges and the clock stays
  centred. Its app backdrop remains behind it.
- The compositor sends Wayland `xdg_toplevel` configure sizes to every app on
  surface creation and on shell window resize (`surfaceToplevels`); apps sync
  their `VixenViewport` dimensions from the resulting window resize.
- External host Wayland clients are launched with mobile form-factor reporting
  (`QT_QUICK_CONTROLS_MOBILE=true`, `PLASMA_PLATFORM=phone:handset`) and
  `QT_SCALE_FACTOR=2.0`, giving them a 360-wide phone logical viewport and
  enabling mobile layouts in Kirigami/Plasma apps (e.g. Discover bottom
  navigation). `QT_QUICK_CONTROLS_STYLE=org.kde.breeze` is also set when the
  Breeze Qt Quick Controls style is installed. Bundled Vixen apps keep their
  native 720-wide VixenViewport scaling.
- Browser (GTK/WebKit) mirrors the same scale/aspect/span logic in
  `apps-src/browser/vixen-browser.py` (scaled CSS toolbar and zoom, centred
  content column, full-window background).
- Scaling/layout changes apply immediately without animated intermediate
  transforms (avoiding continuous layout/resampling churn). `VixenViewport`
  exposes a quantized `assetScale`/`layerScale`: image `sourceSize` values and
  `layer.textureSize` for layered effects are supersampled in 25% steps at the
  active scale so SVG/raster icons and textured effects stay crisp without
  reloading on every intermediate fractional scale. Images enable mipmapping
  and scaled canvases enable inherited antialiasing; shell/app entry points
  select Qt curve glyph rendering so text outlines stay smooth at fractional
  scales. Opaque full-window backdrop rectangles keep shell/app backgrounds
  solid on desktop compositors.
- Settings → About detects host CPU/GPU/display dynamically: CPU from
  `/proc/cpuinfo` (`model name`/`Hardware`/`Processor`) when no device-tree
  model exists; refresh from `QScreen::refreshRate()` with `xrandr`/`wlr-randr`
  fallbacks (MTK vsync ioctl stays primary on target); GPU from `glxinfo -B`,
  `lspci -nn`, then DRM sysfs + `pci.ids` when Mali `gpuinfo` is absent;
  resolution from `QScreen` on host.
- Settings → Debug → **Disable GPU acceleration** writes the runtime marker
  `disable-gpu-acceleration` in the debug dir. `VixenSystem` launches new apps
  with the Qt Quick software renderer (`QT_QUICK_BACKEND=software`), and the
  browser wrapper disables WebKit compositing/GPU paths; the toggle also works
  on host builds without `vixen-debugctl`.

The shell window follows the active screen's current resolution by default;
host/test window geometry can be overridden with `VIXEN_WINDOW_SIZE=WxH`,
`VIXEN_WINDOW_WIDTH`, `VIXEN_WINDOW_HEIGHT` and `VIXEN_FULLSCREEN=1`.

## 3. Shell QML structure (`shell.qml`)

The custom shell is **Vixen**; its name/version live in
`shell-identity.h` (`VIXEN_SHELL_NAME "Vixen"`, `VIXEN_SHELL_VERSION "1.5.2"`,
bumped with each shell iteration) and are surfaced in Settings → About. The
old Home version/build text was removed.

`WaylandCompositor { socketName: "wayland-vixen" }` contains one `WaylandOutput`
whose `Window` (id `root`, sized to the active screen by default with a
720x1280 authored design space) holds everything. Z-order:

| z | Element |
| --- | --- |
| 0 (declaration order) | home screen, global back reveal chevron, placeholder app view, `ShellSurfaceItem` repeater |
| 10 | `appBackdrop` — theme-background strip stretched behind the status bar (fades in with an app, follows back gestures in x, stays in place and fades out on home-gesture completion) |
| 20 | status bar (66 px, transparent; icons/text overlay wallpaper on Home and `appBackdrop` in apps) |
| 45 | left-edge back gesture `DragHandler` zone (width 60 px + 5 px slop/axis lock; taps pass through to app controls) |
| 46 | bottom-edge home gesture `DragHandler` zone (height 56 px + peak/velocity tolerance; taps pass through to app bottom bars) |
| 70 | Quick Settings shade |
| 99 | Virtual Keyboard `InputPanel` |
| 110 | media/volume OSD cards (hidden when `activeApp === "Music"`) |
| 150 | lock screen |
| 160 | power menu |

Key root state:

- `activeApp`/`activeAppId` — foreground app title/id; `appHasSurface` drives the
  starting placeholder; surfaces are visible only while `activeApp !== ""`.
- `backDragX`, `backGestureActive`, `backInternal`, `backIgnored` — exit gesture
  state. `backInternalDragX` — shell-global internal-back slide offset.
- `homeDragY`, `homeGestureActive`, `homeAnimating` — bottom home gesture.
- `lockDragY`, `locked`, `powerMenuOpen` — lock/power UI state.
- `quickSettingsOpen`, `volumeOsdVisible`, `mediaOsdVisible`, `keyboardOpen`.

Shell helper functions:

- `launchAppFromTile(title, appId, command)` → `VixenSystem.launchApp`; marks
  active app, clears `appHasSurface` until XDG toplevel arrives.
- `goHome()` → clears active state/animations, then `VixenSystem.exitApp()`
  (app decides background vs exit via `CloseApp`).
- `handleBack()` → universal back from status bar tap: mode 2 ignores; mode 1
  invokes `appGoBack()`; otherwise `goHome()`.
- `lockAndSleep()`, `handlePowerShortPress()`, `handlePowerLongPress()` — lock
  screen/backlight power flow (see §6).

Status bar: left Back label (when app open) + audio icon + volume; centered clock
only when an app is open; right WiFi/Bluetooth/battery (battery ≤15% red). Pull
down >40 px on status bar opens Quick Settings. Status icons crossfade on state
changes (WiFi/Bluetooth on/off); the audio icon crossfades across the same
volume levels as Quick Settings (mute/low ≤33/medium ≤66/high speaker, muted
reduced opacity), and the Back label and center clock fade (Back also slides
horizontally) when an app opens or closes. App
launches fade out Home, fade in the placeholder until the Wayland surface
arrives, then crossfade the surface in (200 ms OutCubic); Home fades back in
when no app is active. Gesture slides remain solid card translations.

Quick Settings: greeting, large clock/date, vertical battery/charge status,
borderless WiFi/Bluetooth/Volume/USB-data toggles, brightness slider
(5–100% via sysfs `/sys/class/leds/lcd-backlight/brightness`), and a Settings
shortcut. The shade is progress-driven: pulling the status bar tracks the
gesture, pulling past fully open stretches the card downwards, and swiping up
on the outside area or the pill closes it.

Virtual keyboard: Qt Virtual Keyboard custom `vixen` style in
`/opt/vixen-qt/qml/.../Styles/vixen/style.qml`; `InputPanel` slides up/down
(230 ms OutCubic) and compositor exposes `TextInputManager`,
`TextInputManagerV3`, `QtTextInputMethodManager`. GPU clients receive focus
through normal Wayland text-input protocols. The `vixen` style is bound live to
`VixenSystem` palette properties (guarded by `typeof VixenSystem` with the
original Material colors as fallback): keyboard background uses
`surfaceAltColor`, normal keys `surfaceLowColor`, highlighted/active keys
`surfaceSelectedColor`, popup/selection surfaces `surfaceColor`, borders
`borderColor`/`borderHighlightColor`, text `textPrimaryColor`/
`textSecondaryColor`, and active indicators/caps-lock/mode accents
`accentColor`/`knobColor`. In light mode the style switches `resourcePrefix`
to `file:///opt/vixen-qt/qml/.../Styles/vixen/images/` containing dark
`#17212b` icon variants for light keys (white built-in qrc icons remain for
dark themes; caps-lock active uses the white icon on the accent background and
shift-active highlights the key background). Theme changes update the open
keyboard live without restart; sources mirrored in `/opt/vixen-qt/src/keyboard/`.

## 4. Gestures and universal back animation

### Back gesture (left edge, 60 px)

On press, shell calls `VixenSystem.appBackMode()`:

- **Mode 2 (ignore)** — used by Music full-screen player: gesture tracks finger
  but nothing moves and release does nothing.
- **Mode 1 (app handles back internally / context menu)** — shell translates
  the entire `ShellSurfaceItem` right by `progress * 260` (`progress = dx/width`),
  applies the global slight fade-out (app-surface opacity 1 → 0.72 over the first
  240 px of drag, `VixenMotion.contextBackFadeMinOpacity` /
  `contextBackFadeMaxDistance`), and shows `globalBackReveal`: dark backing with
  the circular `back-chevron.svg` icon centered at `backInternalDragX / 2` (so
  it slides with the blank strip). The `appBackdrop` strip behind the status bar
  translates by the same `backInternalDragX` so it follows the app card. The
  Home screen stays hidden. Release beyond threshold (`width*0.22` or fast
  flick >60 px) calls `VixenSystem.appGoBack()`, then animates the surface back to
  x=0 and opacity back to 1 over 140 ms (`contextBackFadeDuration`); cancel/short
  swipe animates both back. Mode 0 (main app menu screen) never fades.
- **Mode 0 (system default / first menu)** — app slides right following finger
  (`backDragX`) over the fully visible Home screen (no fade/scale, solid
  object). `appBackdrop` follows the same `backDragX` so the app background
  behind the status bar moves with the card; on completion it is hidden
  immediately with the app (no top-left reappearance). Release past threshold
  animates to `width` and then `goHome(true)`; cancel snaps back.
  Threshold/timing match the bottom home gesture (260 ms OutCubic, complete
  timer 280 ms).

Status-bar Back tap uses the same mode logic without slide animation.

### Global internal context-menu transitions

All apps share `/opt/vixen-qt/qml/VixenMotion.js` (timings/easing) and
`/opt/vixen-qt/qml/VixenContextTransition.qml` (snapshot-based forward page
transition):

- **Forward (tapping an icon/item that opens a new context menu)**: the new
  page card slides in from the right (`x = width → 0`, 240 ms OutCubic) while
  the previous page snapshot simultaneously fades out (`opacity 1 → 0`, 200 ms
  OutCubic). The old page is captured before navigation; a full-screen blocker
  ignores taps during the 240 ms transition.
- **Back gesture inside a context menu (BackMode 1, not the main app menu
  BackMode 0)**: the shell fades the app surface slightly while dragging
  (opacity 1 → 0.72 across 240 px of drag) and restores to 1 over 140 ms on
  release/cancel. This is compositor-wide, so every app gets it; the main app
  menu screen (Mode 0) remains a solid card slide.
- Applied forward transitions: Settings Debug submenu card, Files folder and
  image/text preview pages, Music folder pages. Apps without internal context
  menus (Notes, Terminal) need nothing; Browser history back gestures inherit
  the shell Mode-1 fade automatically.

### Header filter dropdown standard

All header-based filters and sort menus use the shared
`/opt/vixen-qt/qml/VixenHeaderFilter.qml` component (the Apps screen sort
filter is the reference implementation):

- The component renders a large section header with the filter trigger on the
  right (`Sort · <current option>`). Tapping the trigger expands the header
  downwards in place; filter options sit directly inside the expanded header
  with no card/panel background, and the accent divider extends down to the
  bottom of the expanded header.
- Option rows are large touch targets (`66 px`) with an accent side marker and
  accent text for the selected value. Selecting an option emits
  `optionSelected(key)` and collapses the menu; host screens supply a
  below-header outside-tap backdrop that calls `close()`.
- Expansion/collapse and chevron rotation follow the shared `VixenMotion`
  overlay timings (`overlayOpenDuration` / `overlayCloseDuration`, OutCubic),
  so every header-based filter has the same motion and visual contract.
- Hosts supply `title`, `options` (`{ key, label }` entries), `currentKey`,
  `prefix`, theme colours and `chevronSource`; content anchors below the
  component's `bottom` so the list/viewport moves smoothly as the header
  expands.

### Home organize mode and Apps screen

Long-pressing a Home shortcut enters organize mode: each row shakes with a
per-row randomized phase, drag handles reorder pinned shortcuts, the pin icon
opens an inline unpin confirmation, and swipe-right removes a shortcut with a
staggered lift. Tapping outside locks the new order. Settings → Home / Apps
sets the Home shortcut count (1–7) and resets the layout.

All Apps uses the same `VixenHeaderFilter.qml` header filter for sorting
(Name, Pinned, Recently added). Settings → Home / Apps → **Install apps**
scans `.desktop` entries in a background thread for Wayland-capable host apps,
persists selected IDs in `addedHostApps`, and launches them in All Apps.
External host apps run Wayland-only; GTK apps use `GSK_RENDERER=cairo` and a
fullscreen configure to avoid CSD titlebars, oversized desktop surfaces get
the pan joystick unless the entry is marked mobile, and host back/home
gestures require a second gesture within 3 seconds.

### Home gesture (bottom edge, 56 px)

Tracks upward drag into `homeDragY`; app surface translates up by
`-homeDragY` and slightly crushes vertically (`yScale 1 → 0.95` anchored at
the surface bottom) while Home is revealed beneath. `appBackdrop` does not
translate or scale during the home gesture: it stays fixed behind the status
bar, and on completion `goHome()` fades it out over 180 ms (`appBackdropAnim`,
matching the previous status-bar color fade). Peak upward travel is tracked
for forgiving threshold release: `height*0.16` or velocity > 0.35 with peak >
35 px animates to full height and calls `goHome()`; otherwise snaps back.
Same exit policy as back at first menu.

### Music library back-in-menu

Music historically rendered its own back slide/chevron; this is now shell-global.
Music simply reports `BackMode`/handles `GoBack`; no app-specific gesture
animation code remains (the old `BackGestureProgress` D-Bus property was
removed).

## 5. App surfaces and lifecycle

- `XdgShell { onToplevelCreated }` appends `{shellSurface: xdgSurface}` to
  `shellSurfaces` ListModel and sets `appHasSurface=true` if an app is active.
- `Repeater` creates `ShellSurfaceItem` (x=0, y=statusBar.height=66, width=720,
  height=1214, `visible: activeApp !== ""`, transform x/y for gestures).
  `onSurfaceDestroyed` calls `root.removeAppSurface(index)`.
- Only one foreground app is tracked; VixenSystem can keep multiple backgrounded
  apps in `m_backgroundApps` (currently Music uses this via `CloseApp` returning
  true unless Kill-on-exit is on; Files/Settings/Terminal terminate).
- Shell D-Bus service `org.vixen.Shell` at `/org/vixen/Shell`
  (`ShellControlObject` in vixensystem.cpp): `PlayMusicFolder(folder)` lets a
  foreground app switch to Music. `VixenSystem::playMusicFolder()` emits
  `appSwitchRequested(id,title)` so shell QML updates `activeApp`/`activeAppId`,
  terminates the requesting app, then resumes backgrounded Music with
  `PlayFolder(folder)` + `ShowUi` or spawns `vixen-music --folder <folder>` via
  `startAppProcess()` (shared GPU Wayland launch environment). On spawn failure
  `appSwitchFailed(message)` resets shell active state. Settings methods:
  `SetBrightness(5..100)`, `SetIdleTimeout(0..3600; 0=Never)`,
  `SetWifiEnabled(bool)`, `SetBluetoothEnabled(bool)` (queued radio toggles).
- Theme: shell VixenSystem, SettingsBackend, FilesBackend and MusicBackend load
  accent/background/wallpaper from QSettings `Vixen/vixen-settings` and watch
  `/root/.config/Vixen` for changes (live `themeChanged`). `wallpaper` may be
  `none`, a built-in id in `/opt/vixen-qt/wallpapers/<id>.svg` (aurora, sunset,
  forest, ocean, ember, lavender) or an absolute image path; VixenSystem exposes
  resolved `wallpaperSource` (`file://…`). Home/status-bar and lock screen draw
  the image full-bleed with a `backgroundColor` scrim (0.42 dark / 0.55 light);
  lock screen keeps its own copy so it covers Home widgets while visible and
  slides with unlock. The Home/status-bar wallpaper layer is hidden while an
  opaque app is foregrounded normally (shown again during back/home gestures)
  and while the full-screen lock screen is static (shown during unlock drag)
  to avoid full-screen overdraw. Shell clock/date/greeting update on a
  minute-aligned one-shot timer (plus screen wake) instead of a 1 s timer.
  Accent values
  orange/blue/green/violet/pink/red; background shade `accent`/`black`/`light`
  (legacy `midnight`→`accent`, `slate`→`light`). Shared `vixen-theme.h` derives
  the palette: `accent` dark background is tinted by accent (orange `#17110c`,
  blue `#081724`, green `#091a13`, violet `#130f21`, pink `#1b0f1b`, red
  `#1c0e10`); `light` uses accent-tinted light background (accent mixed 10%
  with white), white surfaces, accent-tinted alt/selected/border colors and
  dark text, with accent-colored icon variants. VixenSystem exposes
  `accentName`/`accentColor`/`isLight` + palette; shell applies accent
  system-wide: homescreen app icons/date/
  chevrons, status-bar Back label, Quick Settings active toggle tint/border/
  label/battery fill/brightness slider, lock/power-menu highlights and back
  chevron, volume OSD fill. Files/Music/Settings use accent/background
  properties and accent-specific active icons.
- Placeholder splash view is visible while `activeApp !== ""` and
  `!appHasSurface`; shows the launching app's accent icon (instead of text)
  with the existing fade animations, and keeps fade-out when the surface
  arrives. Home list icons/text were enlarged slightly, list top padding
  increased, and the old build-version footer was removed.
- Home now-playing ticker: the Music shortcut row integrates now-playing
  directly in its text slot (between the accent `app-music-<accent>.svg` icon
  and chevron), with no card background. While `VixenSystem.nowPlayingVisible`
  is true (MPRIS `PlaybackStatus == Playing` with a non-empty `xesam:title`),
  `title · album` replaces the `Music` label (tap still launches Music). Text
  that fits the slot renders statically inline and crisp; wider text scrolls
  left in a seamless loop (two copies separated by a 72 px gap at ~44 px/s)
  with both ends alpha-faded by a horizontal gradient mask applied as a
  layer `MultiEffect` (`maskEnabled` only when overflow, disabled for fitting
  text). Paused, stopped, or no Music player restores the `Music` label.
  `VixenSystem` watches MPRIS service ownership with `QDBusServiceWatcher` and
  polls `PlaybackStatus` then `Metadata` asynchronously every 1 s (in-flight
  guard, timer paused while screen off, refreshed on wake), exposing
  `nowPlayingVisible`/`nowPlayingTitle`/`nowPlayingAlbum`. Music advertises
  `xesam:album` from the track's album tag (falling back to its folder name /
  `Unknown album`).
- Home gesture (bottom-edge swipe up) translates the active surface and adds a
  slight vertical crush (`yScale 1 → 0.95`, pivot at the surface bottom) as
  `homeProgress` grows. Scrollables (Files ListView/GridView and text preview,
  Music library list, Settings Flickable) use `DragAndOvershootBounds` plus a
  consistent subtle vertical stretch (max 6%) driven by the overscroll amount,
  clipped to their viewport so overscroll content never spills into headers.
  Global anchored-stretch rule (Settings contentColumn, Files list/grid/text,
  Music trackList): the pulled edge stays anchored at the viewport edge and
  only the content stretches away from it (`bottomOverscroll`/`topOverscroll`
  -> `stretchScale`, `Scale` around the content edge + compensating
  `Translate` inside the scroller; no viewport wrapper translation and no
  blank overlay). ListView/GridView wrappers install the `Scale`/`Translate`
  pair on `contentItem.transform` in `Component.onCompleted`; they also set
  `cacheBuffer`, `displayMarginBeginning` and `displayMarginEnd` (320 px) so
  list delegates just outside the logical viewport stay instantiated and
  visible when the transform pulls them into the anchored view. Settings and
  Files text preview transform the content item directly. All five overscroll
  views (Settings flick, Files list/grid/text, Music trackList) override
  Flickable `rebound` with a 200 ms `OutCubic` `NumberAnimation` on
  `x,y` (the Flickable contentItem properties) — half Qt's default 400 ms fixup — so the stretch/recoil
  feel is identical and twice as fast everywhere.
- Quick Settings toggles are borderless icon+label columns (no per-toggle card
  backgrounds) inside the single grouped panel with scaled icons: WiFi,
  Bluetooth, Volume and USB data. The drag handle pill sits below the bottom
  hint text, and the Settings shortcut opens the Settings app from the panel.

## 5.1 Connectivity (Wi-Fi / Bluetooth)

Wi-Fi and Bluetooth toggles persist their last state in
`/root/.config/Vixen/vixen-shell.conf` under `[General]` as `wifiEnabled` and
`bluetoothEnabled` (written by `VixenSystem::toggleWifi`/`toggleBluetooth` after
a successful radio change). `VixenSystem::notifyBootComplete()` schedules
`applySavedWirelessStates()`, which applies persisted Wi-Fi via
`nmcli radio wifi on|off` and Bluetooth via `bluetoothctl power on|off` with
short retries until services are ready; user toggles cancel pending apply
generations. `vixen-wmt-daemon` reads `wifiEnabled` directly so it does not
force Wi-Fi on at boot when the saved preference is off.

- Kernel (image `#25`) builds the full MT6755 connectivity tree in-tree:
  `CONFIG_MTK_COMBO`, `CONFIG_MTK_COMBO_CHIP_CONSYS_6755`,
  `CONFIG_MTK_COMBO_WIFI`, `CONFIG_MTK_COMBO_BT`, `CONFIG_BT`,
  `CONFIG_BT_HCIVHCI`, `CONFIG_RFKILL`, `CONFIG_RD_XZ`. Recovery p1 carries
  the kernel + patched battery DTB + XZ initramfs (`vixen-recovery-splash.img`,
  sha256 `615f8a1d…` with the subpartition/udev boot fixes; earlier snapshots
  used `vixen-recovery-conn5.img`).
- `/usr/local/sbin/vixen-connectivity` gates CONNSYS power from the persisted
  radio preferences; `/etc/local.d/80-connectivity.start` and
  `81-vixen-bt.start` call it at boot, and shell WLAN/BT toggles call it on
  demand. With both radios disabled neither daemon starts and `pg_conn` stays
  unpowered. Settings detects radio hardware through the always-present
  `/dev/wmtdetect` node (plus wlan/hci/rfkill when powered) and uses the
  persisted preference while the interface is down, so the Settings toggles
  stay usable to power CONNSYS back up.
- `/usr/local/bin/vixen-wmt-daemon` (started by `vixen-connectivity` after
  `/vendor` is mounted) opens `/dev/wmtdetect`, queries the SoC chip id
  (`0x6755`), issues `SET_CHIP_ID` and `DO_MODULE_INIT`, opens `/dev/stpwmt`,
  sets BTIF full mode (`SET_STP_MODE 0x23`), and serves the kernel WMT command
  channel: it answers `srh_patch` by scanning `/vendor/firmware` for
  `ROMv2_lm_patch*`, matching the firmware version, programming
  `WMT_IOCTL_SET_PATCH_NUM`/`WMT_IOCTL_SET_PATCH_INFO` (absolute patch paths,
  sequence/address from header bytes 24..27), and writing `"ok"`. It then
  writes `"S"` to `/dev/wmtWifi` to power the station interface, waits for
  `wlan0`, and runs `nmcli radio wifi on` so NetworkManager manages the radio.
  If persistent `[General] wifiEnabled=false` is set in
  `/root/.config/Vixen/vixen-shell.conf`, it instead runs `nmcli radio wifi off`
  and skips the enable/wait loop so a user-disabled Wi-Fi stays off at boot.
  Log: `/var/log/vixen-wmt.log`.
- `/usr/local/bin/vixen-bt-daemon` (started by `/etc/local.d/81-vixen-bt.start`)
  opens `/dev/stpbt` (H4 stream over STP BT channel, triggers WMT BT power on)
  and `/dev/vhci`, creates a virtual BR/EDR HCI device, reassembles H4 packets
  from `/dev/stpbt` and forwards them to `/dev/vhci`, and forwards host HCI
  packets back to `/dev/stpbt`. It follows `/sys/class/rfkill/rfkill*/soft` for
  type `bluetooth`: unblocked (`0`) calls `HCIDEVUP` (keeping `HCI_AUTO_OFF`
  cleared and `hci0` up), blocked (`1`) clears its state while kernel rfkill
  closes the device. Kernel HCI setup completes as `MTK MT0326 #1`
  (`00:00:46:03:26:01`); `Settings`/`VixenSystem` toggle the same rfkill switch.
  Log: `/var/log/vixen-bt.log`. `vixen-bt-daemon` only waits for `wlan0`
  when `wifiEnabled=true`; BT-only startup works with Wi-Fi powered down.
- WiFi is managed by NetworkManager + `wpa_supplicant`; `wlan0`/`p2p0` are
  created by the WLAN-GEN2 driver during WMT WiFi power-up. WiFi scan and BT
  HCI run concurrently over the shared BTIF/CONSYS transport.
- BlueZ 5.88 (`bluez-5.88-r0` package: `bluetoothd`, `bluetoothctl`) runs as a
  system service started by `/etc/local.d/82-bluez.start` (pidfile
  `/run/bluetoothd.pid`, log `/var/log/bluetoothd.log`), after the vhci bridge
  creates `hci0`; adapter name is set in `/etc/bluetooth/main.conf`
  (`Name = Vixen YMP-A1`). `bluetoothd` registers PipeWire/BlueZ audio endpoints
  (A2DP sink/source). Shell `VixenSystem` and SettingsBackend treat BlueZ
  `Adapter1.Powered` as the Bluetooth on/off truth when available; toggles go
  through `bluetoothctl power on|off` (rfkill fallback). Settings uses the
  BlueZ D-Bus API directly (agent registration, ObjectManager device poll,
  StartDiscovery/StopDiscovery, Pair, Trusted, Connect, Disconnect,
  RemoveDevice) while Wi-Fi uses NetworkManager `nmcli` (scan/list, connect
  with password, disconnect, forget). The Wi-Fi password dialog uses a
  `TextField` that triggers the compositor's Wayland Virtual Keyboard.
- Bluetooth A2DP audio routing: WirePlumber exposes BlueZ audio devices as
  `bluez_card.*` / `bluez_output.<addr>.*` sinks (A2DP profile priority
  `1010`). The custom MTK AFE PCM sink in
  `/etc/pipewire/pipewire.conf.d/10-mtk-alsa-sink.conf` uses
  `priority.session = 900` / `priority.driver = 900` (previously 2000) so
  MTK Internal Audio remains the default/fallback when no Bluetooth audio
  sink exists, but a connected A2DP headset automatically becomes the default
  sink and new playback streams (e.g. Music, `pw-play`) link to it (verified
  with AirPods Pro over AAC, including reconnect restoring Bluetooth audio
  routing). Internal MTK sink volume stays 0.30; Bluetooth
  sink volume is independent. BT HFP/HSP headset/microphone profiles are
  enabled by the out-of-tree `rfcomm.ko` module loaded by
  `/etc/local.d/82-bluez.start` (kernel #25 itself is unchanged); BlueZ
  advertises Handsfree Audio Gateway/Handsfree profiles without RFCOMM errors.

## 6. Power, lock screen and session state

- `VixenSystem` owns hardware/power state:
  - `screenOn`, `idleTimeoutSeconds` (default 60 s, bounds 0–3600 where 0 =
    Never, QSettings `Vixen/vixen-shell` `idleTimeoutSeconds`, env
    `VIXEN_IDLE_TIMEOUT` override).
  - `screenOff()` saves raw backlight to `/run/vixen-qt-backlight-saved`, stops
    idle timer, emits `screenOnChanged` and fades the backlight to 0 over
    200 ms (16 ms smoothstep steps); after the fade it writes one byte `"4"`
    to `/sys/class/graphics/fb0/blank` (single syscall; fires the full FB
    notifier chain to suspend LCM/DISP clocks, PPM lcmoff, vcorefs, WMT,
    touch) and calls `/usr/local/sbin/vixen-power-policy screen-off`
    (HPS off, collapse to CPU4, start battery-only suspend loop). `screenWake()`
    writes `"0"` to `/sys/class/graphics/fb0/blank`, calls
    `vixen-power-policy screen-on` (touch `/run/vixen-suspend.stop`, restore
    CPUs 4–7 + interactive tuning), fades 0→saved raw over 220 ms, removes
    the saved file and restarts the idle timer.
  - `/usr/local/sbin/vixen-suspend` issues `echo mem > /sys/power/state`
    when screen is off and USB is disconnected (skips/polls while charging);
    this moves the device from DPIDLE/WFI to full suspend-to-RAM, with
    `/run/vixen-suspend.stop` and the cleared backlight-saved marker as stop
    signals on wake. Power key (PMIC EINT, `enable_irq_wake`) and RTC wake
    the system. On battery this is the key endurance fix; USB-attached
    screen-off stays awake for charging/RNDIS debugging.
  - CST3xx touchscreen (kernel #25) follows the same display blank events:
    `FB_EARLY_EVENT_BLANK`/powerdown disables the IRQ, asserts reset and
    disables `vtouch`; `FB_EVENT_BLANK`/unblank queues resume work that
    re-enables the regulator, re-runs the controller reset/start sequence and
    re-enables the IRQ, preventing I2C storms while the LCM is off and keeping
    touch responsive after every screen wake.
  - Kernel #25 also fixes the leaked generic kbase first clock
    (`CONFIG_ARCH_MT6755` skips the `of_clk_get()`/permanent enable): MT6755
    platform callbacks already own the GPU clocks, so `mfg_bg3d`/`MMPLL` now
    gate off when the GPU is idle and suspend no longer prints
    `suspend warning: MMPLL is on!!!`.
  - Backlight PWM sync (fixes black-screen-after-splash): the MTK driver has
    separate LED-class and backlight-class caches for the same PWM.
    `writeBacklightRaw()` writes raw brightness to both
    `/sys/class/leds/lcd-backlight/brightness` and
    `/sys/class/backlight/lcd-backlight/brightness`; startup calls
    `syncBacklightInterfaces()` to repair any mismatch. The OpenRC `backlight`
    service is removed from the `default` runlevel and its cached value
    `/var/cache/rc/backlight` deleted, so it can no longer restore a stale `0`
    over the initramfs splash; `start-vixen-qt-session` and
    `/etc/local.d/45-backlight.start` likewise write/sync both nodes.
    `~VixenSystem()`/`~` stops any fade and restores if off.
  - `reboot()`/`powerOff()` restore brightness, create
    `/run/vixen-qt-session-stop`, then launch `/usr/sbin/{reboot,poweroff}`. The
    session loop/start script sees the stop marker and does not respawn.
- Power key (mtk-kpd `KEY_POWER`, Qt `Key_PowerOff/PowerDown/...`):
  - short press: if screen off → lock screen + `screenWake`; if screen on →
    `lockAndSleep()`.
  - held ≥650 ms: `powerLongPressed` → wake if needed + show Power menu
    (Restart / Power off / Cancel).
- Lock screen (`lockScreen`, z 150, visible: `locked && (screenOn ||
  lockSleepHideTimer.running)`): full-screen surface (theme color or selected
  wallpaper + scrim) with greeting, large clock, date and an upward accent
  chevron. The bottom text slot is stateful: on lock/wake `startLockIntro()`
  resets and restarts the chevron jump (150 + 280 ms) and shows
  "Swipe up to unlock" for that animation plus 2 s (`lockHintTimer` 2430 ms).
  The timer then runs `lockHintSwapAnim` (380 ms): the hint fades and slides
  upward (y 0→-28) while the battery/charge row simultaneously fades in from
  below (y +28→0), and the charge row remains visible until `screenOn` becomes
  false or `locked` clears (`resetLockHint()` restores the hint state for the
  next wake). On sleep/time-out
  `lockAndSleep()` records whether the lock screen was already in front:
  - from an awake lock screen it stays visible during the 200 ms backlight
    fade and is hidden after `lockSleepHideTimer` (260 ms), once the display is
    already black;
  - from Home/an app it stays `locked=false` during fade-out (Home/app fades
    to black without a lock-screen flash); the lock screen appears on the next
    `screenWake()` (power key sets `locked=true`), and waking again during the
    fade cancels the hide timer so no Home flash occurs.
  Swipe up anywhere drags `lockDragY` with peak tracking; release past 10%
  height or velocity > 0.30 with peak > 30 px animates to `height`, then clears
  `locked` (underlying home/app preserved). Touch is ignored while
  `screenOn == false` (dark backlight), so only power key wakes.
- Idle timer (`QTimer` in VixenSystem): gated by `m_bootComplete`; it is not
  armed during shell startup/splash. QML `bootRevealAnim.onFinished` (normal
  boot) or `onFrameSwapped` (boot-logs mode, no splash) calls
  `notifyBootComplete()`, which arms the configured timeout from that moment.
  Once booted the timer is reset on `MouseButtonPress`, `TouchBegin`, any key
  press, and `screenWake()`; timeout emits `idleTimeout` when screen on → QML
  `lockAndSleep()`. While screen off the idle timer and the periodic
  battery/volume/headphones/wireless poll timers are paused; `screenWake()`
  restarts them (still gated until boot complete) and immediately refreshes
  battery/volume/headphones/brightness/wireless state.
- Shell pollers never block the GUI thread on external processes: `wpctl
  get-volume` (`pollVolume`) and `bluetoothctl show` (`pollWireless`) run as
  asynchronous `QProcess` jobs with in-flight guards and kill timeouts;
  Wi-Fi radio state is read from NetworkManager system D-Bus
  `WirelessEnabled`; rfkill/sysfs remain the fallback. Periodic refresh is 3 s
  (battery/brightness every tick, volume every other tick = 6 s; volume-key
  actions poll immediately) and wireless polling is 8 s; all timers pause
  while the screen is off. The session loop launches `vixen-shell` with
  `nice -n -5`, so foreground apps inherit the modest priority boost for
  smoother interaction. The shell sets `QSG_RENDER_LOOP=basic` before
  constructing QGuiApplication (unless overridden); Qt child apps inherit it,
  avoiding threaded-render-loop frame jitter on the fbdev/libhybris pipeline.
  VixenSystem also keeps its ACCDET `/dev/input/event0` fd open across the
  500 ms headphone polls instead of open/ioctl/close each tick (opening evdev
  here costs ~40 ms and caused periodic half-second frame stalls). The session
  startup CPU policy (above) keeps all available cores online while awake
  with dynamic interactive scaling and raises the panel scanout from 58.1 to
  ~60.1 Hz; screen-off parks performance cores and keeps efficiency cores. Clean-app Settings drag with a
  lightweight pan sampler and frequency sampler measures 60.07 fps, 16.7 ms
  median, 17.3 ms p90, 18.0 ms max and zero gaps >19 ms during the drag,
  with frequency holding 1508 MHz while scrolling and returning to 871 MHz
  when idle; before the CPU tuning HPS could drop the same scroll to
  ~30–45 fps with 33 ms gaps, and the stock panel timing was 58.1 Hz.
- Lock screen/power menu overlays block touch to apps underneath (z 150/160).
- Debug runtime controls (Settings > Debug; `/usr/local/sbin/vixen-debugctl`,
  state markers in `/run/vixen-debug`, all reset on reboot):
  - Brightness persistence: Settings brightness is saved as `brightnessPercent`
    in `Vixen/vixen-shell.conf` and reapplied after boot; when the idle timeout
    exceeds 10 s the shell dims to 25% for the last 10 s and restores on
    input/wake.
  - `maxbrightness on|off`: VixenSystem watches `/run/vixen-debug` with a
    `QFileSystemWatcher` (and shell D-Bus `RefreshDebug` applies immediately).
    Enabling saves the current raw backlight to
    `/run/vixen-debug/brightness-saved`, forces max raw while screen is on,
    ignores `SetBrightness`, and reports 100%; disabling restores the saved
    raw brightness. Wake while forced uses max; screen-off still turns the
    backlight off.
  - `usb normal|data-off|data-charging-off`: data is controlled by writing
    `/sys/class/android_usb/android0/enable` (0 detaches the Android RNDIS
    gadget; 1 re-attaches it, then the helper waits for `rndis0` and restores
    `ip link up` + `172.16.42.1/16`). Charging is controlled via
    `/proc/mtk_battery_cmd/current_cmd` (`0 0` enable, `0 1` disable; the
    proc write applies the change but returns nonzero to shell redirection on
    this kernel, so the helper verifies via read-only
    `/proc/mtk_battery_cmd/battery_cmd` `cmd_discharging` 0/1). Never `cat`
    `current_cmd` itself: its read/open path has the side effect of disabling
    charging. `/run/vixen-debug/usb-charging-disabled` tracks the UI state.
  - `xfce`: creates `/run/vixen-qt-session-stop`, spawns a detached `setsid`
    launcher that waits for `/run/vixen-qt-session.lock` to disappear and runs
    `/usr/local/sbin/start-xfce` (Xorg fbdev + xfce4-session), then sends TERM
    to `start-vixen-qt-session` for clean Qt session teardown. The stop marker
    prevents the tty profile from restarting Qt before shutdown; reboot clears
    `/run` and returns to the Vixen Qt shell.
  - `bootlogs on|off`: persistent setting in
    `/root/.config/Vixen/vixen-shell.conf` `[General] bootLogs=true|false`;
    read by initramfs, session script and `VixenSystem` to disable the boot
    splash and show kernel/console logs.
  - `softreboot`: touches `/run/vixen-soft-reboot` and kills `vixen-shell`
    after a short delay; the session loop kills foreground apps and restarts
    the shell with the boot animation (no OS reboot).
  - `usb-network off|on`: off switches the Android gadget from `rndis` to
    `mtp` (keeping charging), starts `/usr/local/bin/vixen-mtp` and marks
    `/run/vixen-debug/usb-network-disabled`; on stops MTP, restores `rndis0`
    and its static `172.16.42.1/16` address. The MTP responder speaks
    MTP/PTP on `/dev/mtp_usb` (process comm `MtpServer`), exposing only the
    mounted external SD card for host listing/download/upload/delete
    (`mtp-files`, `mtp-getfile`, `mtp-sendfile <local> /Music` verified to
    land on the SD card with matching SHA-256; internal `/root` is not
    exposed).
  - Reboot action calls shell D-Bus `Reboot` → `VixenSystem::reboot()` (wake,
    write stop marker, detached `/usr/sbin/reboot`); helper `reboot` is a
    fallback.

## 7. Audio and media keys

- PipeWire/pipewiresink are the audio path; `headphone-daemon` polls ACCDET
  switches at `/dev/input/event0` and runs `amixer` routes for speaker vs wired
  headphone (safe headphone PGA settings). The daemon is supervised.
- Media keys module `/opt/vixen-qt/vixen_media_keys.ko` creates an input device
  `vixen-media-keys` (`/dev/input/event3`) using orphan DT EINT nodes:
  - `mediatek,contactskey` → `KEY_NEXTSONG` (physical Seek button)
  - `mediatek,nextsongkey` → `KEY_PLAYPAUSE`
  - `mediatek,previoussongkey` → `KEY_PREVIOUSSONG`
- VixenSystem event filter catches Qt volume/media keys; volume uses `wpctl` in
  5% steps, media keys call `sendMprisCommand()` to the first
  `org.mpris.MediaPlayer2.*` service and emit OSD signals; shell shows
  1.4 s volume/media OSDs (hidden for active Music).
