# Vixen Qt Wayland desktop — Vixen shell developer documentation

This directory documents the Qt 6 Quick / Qt Wayland Compositor mobile desktop
running on the Vixen/YMP-A1 (MT6755, 720x1280 fbdev, Mali-T860 via libhybris).
The custom Qt shell is **Vixen** (current version **1.5.1**, defined in
`/opt/vixen-qt/src/shell-identity.h` and bumped with each shell iteration),
including the apps, session scripts, power/lock handling, GPU client
rendering, build environment and snapshot procedure.

**Vixen 1.5.1** adds automated multi-distro dependency installation for
builds and bundled apps, the full target-hardware installer with Wayland/GPU
checks, desktop reversion and complete uninstall cleanup, and Settings UI
customization (Status bar toggles, flat cardless rows/dividers, and the
Interface label).

**Vixen 1.5** adds Home organize mode (long-press reorder, randomized shake,
inline unpin confirmation, swipe-right removal), the shared header filter/sort
standard (`VixenHeaderFilter.qml`) used by the Apps screen, Quick Settings
interactive gesture/overscroll/borderless toggles with USB data and Settings
shortcut, wallpaper-luminance-aware light theming, and external Wayland host
app discovery/launching (Settings → Install apps, mobile form-factor env,
GTK fullscreen, oversized-app pan joystick and second-gesture exit
confirmation). It also includes the complete 1.4.x feature set (dynamic
aspect-aware scaling, lockscreen/Quick Settings status polish, global overlay
motion and device power/connectivity integration).

## Documents

- [ARCHITECTURE.md](ARCHITECTURE.md) — boot chain/eMMC partition layout,
  boot/session flow, display and GPU stack, compositor UI layers,
  gesture/animation state, Wayland surfaces, lock screen and power/session
  model.
- [APPS.md](APPS.md) — app launch lifecycle, universal `org.vixen.App` D-Bus
  control protocol, app checklist, Music/Files/Settings/Terminal backend and UI.
- [SESSION.md](SESSION.md) — startup scripts, daemon supervisor, log handling,
  crash/backoff recovery, backlight restoration, power/idle behaviour, useful
  debugging commands.
- [BUILD.md](BUILD.md) — cross-build environment, shell/music/files/settings/terminal builds, media-key
  kernel module, libhybris Wayland rebuild, deploy and test commands.
- [SNAPSHOT.md](SNAPSHOT.md) — snapshot layout, fastboot/mtkclient flash kits,
  verification, restore notes and the mandatory documentation update checklist
  for every new snapshot.

## Quick directory map on device

| Path | Purpose |
| --- | --- |
| `/opt/vixen-qt/vixen-shell` | C++ Qt EGLFS/Wayland compositor host; loads `shell.qml` |
| `/opt/vixen-qt/shell.qml` | Entire shell UI/gestures/lock screen/power menu |
| `/opt/vixen-qt/apps/vixen-music` | Music app binary (Qt Quick Wayland + GStreamer) |
| `/opt/vixen-qt/apps/music.qml` | Music player and library UI |
| `/opt/vixen-qt/apps/vixen-files` | Files app binary (Qt Quick Wayland + C++ backend) |
| `/opt/vixen-qt/apps/files.qml` | Files browser and preview UI |
| `/opt/vixen-qt/apps/vixen-settings` | Settings app binary (Qt Quick Wayland + C++ backend) |
| `/opt/vixen-qt/apps/settings.qml` | Wireless/display/battery/theme settings UI |
| `/opt/vixen-qt/apps/vixen-terminal` | Terminal app binary (Qt Quick Wayland + PTY backend) |
| `/opt/vixen-qt/apps/terminal.qml` | Terminal emulator view, touch key row and scrollback UI |
| `/opt/vixen-qt/apps/vixen-notes` | Notes app binary (Qt Quick Wayland + persistence/theme backend) |
| `/opt/vixen-qt/apps/notes.qml` | Single persistent note editor UI |
| `/opt/vixen-qt/apps/vixen-browser` | Browser app launcher wrapper (GTK3/WebKit2GTK 4.1) |
| `/opt/vixen-qt/apps/vixen-browser.py` | Browser UI, theme, URL/search, touch scroll, D-Bus control |
| `/opt/vixen-qt/src/` | Deployed C++ sources + generated moc files; `shell-identity.h` holds Vixen name/version |
| `/opt/vixen-qt/icons/` | SVG icon set (`apps/` homescreen list + accent active variants) |
| `/opt/vixen-qt/wallpapers/` | Built-in SVG wallpapers (`aurora`, `sunset`, `forest`, `ocean`, `ember`, `lavender`) |
| `/opt/vixen-qt/boot/` | Vixen boot-splash assets: per-accent/dark-light `splash-*.png`/`.raw`, `boot-splash.{png,raw}` symlinks, `update-splash-links.sh` |
| `/opt/vixen-qt/vixen_media_keys.ko` | Out-of-tree media-button kernel module |
| `/usr/local/bin/vixen-mtp` | Userspace MTP responder for the Android f_mtp gadget (`/dev/mtp_usb`; external/SD media only) |
| `/opt/vixen-qt/qml/QtQuick/VirtualKeyboard/Styles/vixen/` | Custom virtual keyboard style (themed live; dark icon variants in `images/`) |
| `/opt/mali/` | libhybris/Mali runtime, tests and backup libs (`wl-backup/`) |
| `/usr/local/sbin/start-vixen-qt` | tty1 entry point; rotates logs, starts session |
| `/usr/local/sbin/start-vixen-qt-session` | Daemon/shell session manager |
| `/usr/local/sbin/vixen-session-supervisor` | Python daemon supervisor |
| `/usr/local/sbin/vixen-debugctl` | Runtime debug controls (small cores, max clock/brightness, USB data/charging, XFCE exit, reboot) |
| `/usr/local/bin/headphone-daemon` | ACCDET jack → ALSA routing daemon |
| `/usr/local/sbin/vixen-connectivity` | On-demand CONNSYS/WiFi/BT daemon and power control (preference-gated) |
| `/opt/vixen-qt/apps/vixen-settings` | Settings backend detects `/dev/wmtdetect` so WiFi/BT toggles work while CONNSYS is powered down |
| `/usr/local/bin/vixen-wmt-daemon` | MT6755 CONNSYS/WMT init, ROM patch loader, WiFi power (only when requested) |
| `/usr/local/bin/vixen-bt-daemon` | `/dev/vhci` ↔ `/dev/stpbt` HCI bridge + `hci0` rfkill power follower |
| `/usr/local/sbin/vixen-power-policy` | Screen-off/on CPU+HPS policy and suspend-loop control |
| `/usr/local/sbin/vixen-suspend` | Battery-only screen-off suspend-to-RAM loop |
| `/etc/local.d/80-connectivity.start` | Calls `vixen-connectivity boot` after `/vendor` mount |
| `/etc/local.d/81-vixen-bt.start` | Calls `vixen-connectivity bt-on-if-enabled` at boot |
| `/etc/local.d/82-bluez.start` | Starts BlueZ `bluetoothd` (device pairing/connections) at boot |
| `/etc/profile.d/99-vixen-qt-tty1.sh` | Starts `start-vixen-qt` on tty1 login |

## Boot chain, partitions and flashing

- **Bootloader:** Little Kernel (LK) lives in `lk`/`lk2`
  (`/dev/mmcblk0p18` and `/dev/mmcblk0p19`, 1 MiB each, identical). Never
  flash, erase or overwrite either copy (nor preloader/boot0).
- **Normal boot:** `para` (`/dev/mmcblk0p2`, 512 KiB) contains
  `boot-recovery`, so LK loads the OS boot image from `recovery`
  (`/dev/mmcblk0p1`, 16 MiB): kernel #25 + tailored initramfs with the
  subpartition-rescan/udev-settle boot fix (`vixen-recovery-splash.img`,
  identical to `vixen-recovery-splash-subpartfix.img`, 14,956,544 bytes,
  sha256 `615f8a1d…`; pre-fix kernel #25 image retained as
  `vixen-recovery-splash-gpuclkfix.img`, sha256 `d195e349…`). `recovery` is
  therefore Vixen's boot partition, not the bootloader; it is also the slot
  TWRP would occupy, which is why TWRP is not used.
- **Stock partitions:** `boot` (`/dev/mmcblk0p20`, 16 MiB) remains the stock
  Android boot image and is unused by Vixen. `vendor` (`p27`) and `system`
  (`p28`) are mounted read-only for firmware/Mali; `cache` (`p29`) is unused.
- **Root filesystem:** `userdata` (`/dev/mmcblk0p30`, ~10.6 GiB) contains a
  nested GPT: `pmOS_boot` (487 MiB ext2, mounted `/boot`) and `pmOS_root`
  (ext4, mounted `/`). On first boot after flashing, the initramfs grows the
  nested GPT and root filesystem to fill `userdata`.
- **Flashing a clean install writes only two targets:** `recovery` (`p1`) and
  `userdata` (`p30`). Fastboot is the primary path (`unlocked: yes`,
  `secure: no`, `max-download-size` 128 MiB; the root image is sent as sparse
  chunks via `fastboot -S`). The mtkclient/BROM kit remains the fallback. Both
  kits are documented in [SNAPSHOT.md](SNAPSHOT.md) and live in each
  snapshot's `fastboot/` and `reflash/` directories.

## Current status at a glance

- Qt 6.12.1 Quick + Qt Wayland Compositor + Qt Virtual Keyboard (`vixen` style,
  themed live from the Vixen palette/accent, including light-mode dark icons).
- Compositor renders through Mali-T860 EGL/GLES via libhybris fbdev with
  double-buffered `FBIOPAN_DISPLAY`; Wayland clients also render via Mali GPU
  (libhybris Wayland EGL + `android_wlegl` gralloc buffer sharing).
- Reliable boot: recovery p1 initramfs retries the loop partition rescan and
  caps initramfs `udevadm settle` at 2 s after waiting for udevd readiness, so
  intermittent loop/udev races cannot leave the display black in the
  postmarketOS debug shell or stall boot for 120 s. Verified over repeated
  normal reboots and the XFCE → reboot path.
- Seamless boot splash: recovery p1 initramfs hides kernel/console logs,
  unbinds fbcon and paints the Vixen boot splash (white new fox logo,
  Playfair Display Bold Italic "Vixen" wordmark in the active accent, white
  `Version 1.5.1` line right-aligned below it) to both framebuffer pages; the
  shell keeps that splash painted while QML loads, fades in "Powered by Vixen"
  and a small accent-colored loader, then crossfades the splash out while
  fading Home in. Splash variants cover all six accents in dark (pure black
  background, white logo/version) and light (pure white background, black
  inverted logo/version) themes; `update-splash-links.sh` keeps
  `boot-splash.{png,raw}` linked to the active theme/accent. Persistent
  Debug → Show boot/kernel logs disables the splash and shows boot logs;
  Debug → Soft reboot shell replays the splash without rebooting the OS.
  The screen idle timeout is held off until the shell boot sequence completes
  (splash crossfade finished, or first frame in boot-logs mode); the configured
  timeout starts counting only once Home is fully visible.
  Backlight writes now synchronize both MTK LED/backlight sysfs nodes, and the
  conflicting OpenRC `backlight` save/restore service is removed from the
  default runlevel so its stale saved `0` cannot extinguish the panel PWM after
  the splash; cold boots stay visibly lit from the logo through Home until the
  configured timeout. The Settings brightness level persists in
  `Vixen/vixen-shell.conf` (`brightnessPercent`) and is applied once the shell
  boots; with an idle timeout above 10 s the screen dims to 25% for the final
  10 seconds and restores immediately on input/wake.
  fbcon stays unbound while the shell runs, so hardware volume/media keys no
  longer briefly bleed console glyphs over the UI.
- Home screen with accent list icons/larger text and no version footer; the
  Music shortcut row integrates **now-playing** directly (song title + album
  in place of the Music label, no card background) while Music reports
  `PlaybackStatus=Playing`: short text fits statically inline, wider text
  scrolls seamlessly in a loop with both ends alpha-faded, and paused/stopped/
  no-player state restores the Music label; internal app context-menu
  navigation follows global motion rules: tapping into a submenu cards the new
  page in from the right while fading out the previous page, and back gestures
  inside context menus (not main app menus) add a slight fade-out (shared
  `VixenMotion.js` + `VixenContextTransition.qml` across Settings/Files/Music and
  compositor-wide for BackMode 1); the lock screen mirrors the Home
  clock/greeting/date anchoring and shows the same now-playing ticker below the
  date. The lock-screen bottom slot starts with "Swipe up to unlock", which
  stays visible through the unlock-chevron jump animation plus 2 seconds, then
  simultaneously fades/slides upward while the battery/charge status fades in
  from the bottom and stays there until screen timeout or lock reset; transparent
  status bar with an app-background
  backdrop stretched behind it
  (follows the app during back gestures; stays fixed and fades out after a home
  gesture, so wallpaper never peeks through while an app is open), optional
  full-bleed Home + lock-screen wallpaper
  (built-in SVGs or custom images selected in Settings, with theme-tinted
  readability scrim; lock screen keeps its own copy so it covers Home while
  visible), Quick Settings (4 borderless icon toggles + dummy
  Flashlight), universal back gesture with shell-drawn chevron reveal, bottom
  home gesture with slight vertical crush, virtual keyboard, backlight fade on
  time-out/wake, and a global anchored list overscroll stretch (Settings,
  Files list/grid/text preview, Music track list: pulled edge stays anchored,
  only content stretches, no blank overlay, shared 200 ms rebound animation).
- Music app with folder library, album art/tags (title/artist/album, album
  exposed as MPRIS `xesam:album`), shuffle/loop, MPRIS, media hardware keys,
  background playback (Kill-on-exit toggle).
- Files app (practical): opens the mounted SD card by default when present
  (falling back to the Storage root), internal storage and SD card browsing, clickable
  breadcrumbs, list/grid view, sort (name/date/size), current-folder search,
  multi-select, new folder/rename/delete/copy/move with conflict-safe names,
  image/text previews, and "Music" action to play an audio file/folder in
  Music.
- Settings app: live Wireless switches plus connection management — Wi-Fi
  network scan/list, connect with password dialog + Virtual Keyboard,
  disconnect/forget; Bluetooth device scan/list, Pair/Connect, Disconnect/
  Forget via BlueZ; Display brightness + screen timeout, battery telemetry, Theme accent color (orange/blue/green/violet/pink/red) +
  background shade (Accent/Black/Light) applied live as the system-wide accent
  across shell, Files, Music, Settings and Terminal; Accent adapts to the
  chosen colour as a tinted dark background, and Light provides a bright
  accent-tinted mode with subtly accent-tinted surfaces, dark text and
  accent-colored icons/elements. A separate Wallpaper section (Home and lock
  screen) has a live preview, built-in gallery (None/Aurora/Sunset/Forest/
  Ocean/Ember/Lavender) and Images folder picker for custom PNG/JPG/WebP/BMP/
  GIF/SVG files with a touch crop screen (9:16 frame, drag-to-position, 1–4×
  zoom slider, saves a 720x1280 PNG under `/root/.config/Vixen/wallpapers/`) for
  wide/tall images; 9:16 images apply directly. Theme and Wallpaper selections
  are staged until their **Apply** buttons are tapped. Gallery thumbnails are
  enlarged (176×238) and the last two custom picks are saved as 720×1280 PNGs
  in `/root/.config/Vixen/wallpapers/` and shown as Recent tiles, remaining
  valid if external media is removed. Stored as absolute paths, applied live,
  persists across restarts. An **About** section above Debug
  lists OS name/version (`Nura edge · 3.18.119+ #25`), interface (`Vixen
  1.5`), display resolution/measured refresh rate (720 × 1280 · 60.1 Hz),
  internal/SD storage capacities (14.6 GB / 29.8 GB), and CPU/GPU names
  (MediaTek MT6755V/CM ARM Cortex-A53 · ARM Mali-T860 MP2). A separate **Debug** submenu
  (Settings → Debug tools) provides runtime-only test toggles: enable/disable
  small cores (CPUs 0–3), force max brightness (shell-held override with saved
  brightness restore), force max clockspeed (pin online cores to max),
  disable USB data (RNDIS gadget off, charging kept), disable USB data and
  charging, **Show boot/kernel logs** (persistent in `Vixen/vixen-shell.conf`,
  disables boot splash), **Disable USB networking** (switches the Android
  gadget to MTP-only and runs `/usr/local/bin/vixen-mtp`, retaining host MTP
  access), plus confirmed actions for **Soft reboot shell** (restart shell and
  replay splash without an OS reboot), exit the custom shell into the XFCE
  desktop (reboot returns to Vixen) and reboot the device. Non-persistent
  markers live in `/run/vixen-debug` and reset on reboot; hardware Back closes
  the submenu before leaving Settings. The shared palette is the mandatory baseline
  for all shell panels, app cards/rows, buttons, toggles and sliders.
- Wireless: integrated MT6755 CONNSYS over BTIF driven by `vixen-wmt-daemon`
  (module init, `srh_patch` ROMv2_lm patch download, `/dev/wmtWifi` station
  power -> `wlan0`/`p2p0`, NetworkManager managed); Bluetooth uses
  `vixen-bt-daemon` (kernel `vhci` BR/EDR controller bridged to `/dev/stpbt`,
  HCI setup completes as `MTK MT0326 #1`; BlueZ 5.88 `bluetoothd` runs from
  `/etc/local.d/82-bluez.start` and manages pairing/connections over system
  D-Bus; `bluetoothctl power on|off` powers the adapter (rfkill fallback)).
  Kernel #25 has `CONFIG_BT`, `CONFIG_BT_HCIVHCI`, `CONFIG_RFKILL` enabled and
  an out-of-tree `rfcomm.ko` (`CONFIG_BT_RFCOMM=m`, RFCOMM TTY) is loaded by
  `/etc/local.d/82-bluez.start` so BlueZ registers HFP/HSP headset
  microphone profiles in addition to A2DP;
  WiFi and Bluetooth toggles persist their last state (`wifiEnabled`,
  `bluetoothEnabled` in `/root/.config/Vixen/vixen-shell.conf`): the shell applies
  the saved states on boot and `vixen-wmt-daemon` respects an explicitly saved
  Wi-Fi off instead of forcing `nmcli radio wifi on`.
  WiFi scans work alongside active BT. Bluetooth A2DP audio routing works via
  WirePlumber/BlueZ: MTK ALSA sink priority is 900 so Bluetooth sinks (1010)
  become the default sink automatically when connected (verified with AirPods
  Pro / AAC, including reconnect, plus HFP/HSP voice profiles via RFCOMM).
- Notes app: single persistent note editor, follows theme/accent live, saves
  every edit immediately to `/root/.config/Vixen/notes.txt` (atomic write),
  reloads on launch/reboot.
- Browser app: GTK3 + WebKit2GTK 4.1 Wayland browser (`vixen-browser`) with
  GPU-accelerated WebKit rendering (Mali via libhybris EGL/Wayland; see
  BUILD/APPS), themed live from the Vixen palette, URL/search entry with
  Virtual Keyboard, Go/Back/Forward/Reload/Home toolbar, touch link tapping
  and swipe scrolling, mobile user agent + 1.6 page zoom
  (≈450 CSS px phone layout), two-row toolbar with full-width 28 px URL bar,
  92 px Go button and large 30 px Back/Forward/Reload/Home row, themed start
  page, `org.vixen.App.browser` BackMode/GoBack history integration.
- Terminal app: interactive bash PTY session with persistent Virtual Keyboard,
  terminal view padded above the keyboard, live raw character/backspace/Enter
  input captured via a hidden key sink (tap terminal to focus), full VT100/
  xterm-256color cell-grid emulator (`vixen-terminal` backend + painted
  `TerminalView`): primary/alternate screen, ANSI/256/truecolor + attributes,
  cursor addressing, scroll regions, 1000-line scrollback with touch/wheel
  drag, `TERM=xterm-256color`, Esc/arrows/Tab/Ctrl+C/Clear touch keys, and
  theme-palette styling. Full-screen TUIs (`vi`, `top`, `less`) work.
- Power button: short press sleep/wake, long press power menu; swipe-up lock
  screen; configurable idle timeout (default 60 s, Never via Settings); idle
  sleep is gated until the shell boot sequence finishes, then the timeout
  starts.
- Session hardening: supervised audio daemons, shell crash restart with backoff,
  single-instance lock, log rotation, backlight restore.
- Performance pass applied: shell pollers are asynchronous, staggered and
  paused while the screen is off; the shell clock updates minute-aligned;
  the home wallpaper is not drawn under foreground apps or a static lock
  screen; shell + foreground apps run at `nice -n -5`; Settings Wi-Fi status
  refresh is async; Browser scroll gestures are coalesced/throttled with one
  JS scroll in flight and theme polling is 1.5 s; Qt shell/apps run the
  `QSG_RENDER_LOOP=basic` render loop for much lower frame jitter on the
  fbdev/libhybris pipeline, and the shell reuses one ACCDET evdev fd instead
  of reopening it every 500 ms. Session startup also applies runtime-only
  tuning: HICA/PPM is fixed to the big cluster with small/LITTLE cores (0–3)
  offline, HPS core hotplug disabled and all four big cores kept online with
  dynamic `interactive` scaling (871 MHz idle floor under PPM `L_ONLY`, up to
  1508 MHz under UI load; `target_loads=30` prevents 871↔1508 oscillation),
  and the DSI MIPI PLL is retuned from stock 210 (~58.1 Hz) to 217
  (~60.1 Hz scanout) via the mtkfb debugfs hook (persists across display
  sleep/wake, reapplied on boot, no kernel/bootloader change). Clean Settings
  drag measures 60.07 fps, 16.7 ms median, 17.3 ms p90, 18.0 ms max, zero
  gaps >19 ms during the drag, holding 1508 MHz while scrolling and idling at
  871 MHz (vs ~30–45 fps/33 ms gaps when HPS offlined cores, and ~44 fps /
  34 ms p90 before the earlier render-loop/ACCDET fixes). Stock USB boost can
  still request max frequency while USB-connected. Screen-off power now does
  real display blanking through `/sys/class/graphics/fb0/blank`, leaves only
  CPU4 online (HPS disabled), keeps CONNSYS unpowered when WiFi/BT are off,
  loads the SPM PCM firmware (kernel #25), and on battery runs
  `vixen-suspend` (`echo mem > /sys/power/state`) so the SoC enters
  suspend-to-RAM instead of staying in DPIDLE; charging/USB keeps the suspend
  loop idle for debugging. Kernel #25 also power-cycles the CST3xx touch
  controller with display blank/unblank so touch is quiet while the panel is
  off and re-initialises on wake, and releases the leaked generic kbase
  `mfg_bg3d` clock so `MMPLL` is gated off during idle/suspend. Browser pages use Mali GPU
  WebKit compositing/rasterization (59 fps on the compositor/transform test vs
  the previous 30 fps software cap); WebGL/ANGLE remains disabled.

## Quick operation reference

```sh
# live session process tree
ps -eo pid,ppid,comm,args | grep -E 'vixen|pipewire|wireplumber|headphone'

# logs
tail -f /var/log/vixen-qt-session.log
tail -f /var/log/vixen-app-<id>.log
tail -f /var/log/vixen-wmt.log /var/log/vixen-bt.log /var/log/bluetoothd.log

# cleanly restart the whole tty session (getty respawns it)
pid=$(ps -eo pid,args | awk '$2=="/bin/sh" && $3=="/usr/local/sbin/start-vixen-qt-session" {print $1; exit}')
kill -TERM "$pid"
```

## Documentation source / GitHub

The documentation set is maintained as a small standalone repository at
`/home/keith/vixen-docs` (root landing page plus `docs/` copied from this
directory, ready for GitHub Pages with source `main` / `/docs`). Publishing to
GitHub still needs the remote repository/Pages setup; the snapshot docs remain
the canonical device copy.
