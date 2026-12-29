# Session, daemons, power and debugging

## Startup scripts

### `/usr/local/sbin/start-vixen-qt`
- Sets PATH, `XDG_RUNTIME_DIR` default `/run/user/0`.
- If `/run/vixen-qt-session-stop` exists (poweroff/reboot requested), sleeps 60
  and exits instead of respawning Qt during shutdown.
- Rotates `/var/log/{vixen-qt-session,pipewire,wireplumber,pipewire-pulse,pulseaudio,headphone-daemon}.log`
  to `.1` if non-empty.
- `exec /usr/sbin/dbus-run-session -- /usr/local/sbin/start-vixen-qt-session >
  /var/log/vixen-qt-session.log 2>&1`.

### `/usr/local/sbin/start-vixen-qt-session`
- Sets PATH/`GLYCIN_DISABLE_SANDBOX`, runtime dir `/run/user/0`; unbinds
  fbcon (`vtcon1/bind=0`) and disables the cursor so hardware-key console echo
  cannot draw over the compositor.
- Unless persistent `bootLogs=true`, runs `/opt/vixen-qt/boot/update-splash-links.sh`
  (selects the dark/light × accent variant from `vixen-settings.conf`), then
  paints `/opt/vixen-qt/boot/boot-splash.raw` to `/dev/fb0` before each shell
  start/restart (restoring backlight if off) so soft reboots/restarts show the
  logo immediately.
- Exits if stop marker present. Acquires atomic lock dir
  `/run/vixen-qt-session.lock/pid`; stale locks are replaced.
- Defines `restore_backlight()`: unblanks the framebuffer through a single
  `write("0")` to `/sys/class/graphics/fb0/blank` (so the FB notifier chain
  resumes LCM/touch/vcorefs), then if `/run/vixen-qt-backlight-saved` exists
  and current brightness is 0, restores saved raw value to both LED/backlight
  sysfs nodes and removes file; otherwise syncs a mismatched backlight node.
  `set_backlight_raw()`/`sync_backlight_classes()` keep both MTK nodes aligned.
- Removes stale Wayland socket/lock and kills orphaned `vixen-music`/`vixen-files`/`vixen-settings`/`vixen-terminal`/QML apps.
- Reaps stale session daemons/sockets from unclean previous sessions
  (`pipewire`, `wireplumber`, `pipewire-pulse`, `headphone-daemon`,
  `/run/user/0/pipewire-0*`); the PulseAudio socket is preserved when an
  external PulseAudio server is used.
- Configures ALSA mixer routes with `amixer` (speaker + built-in mic).
- Starts a watchdog subshell that runs `/usr/local/sbin/vixen-session-supervisor`,
  restarts it with 1 s delay if it exits while session active, cleaning orphan
  daemons/sockets first.
- Waits up to ~20 s for a session audio socket (`/run/user/0/pipewire-0` or
  `/run/user/0/pulse/native`), whichever backend is present.
- Exports Mali/Qt compositor environment (see ARCHITECTURE §2).
- Applies runtime-only CPU policy (no boot/kernel image change):
  - uses all available cores: re-enables stock HICA algorithm
    (`/proc/ppm/policy/hica_power_state=-1` when present), keeps HPS disabled
    (`/proc/hps/enabled=0`) so hotplug does not offline cores, and onlines
    every present CPU; on MTK hardware dynamic interactive cpufreq is tuned
    (`scaling_min/max=cpuinfo_min/max_freq`, `target_loads=30`,
    `hispeed_freq` = big max). Non-MTK target hardware keeps its stock
    scheduler/governor;
  - once per boot (marker `/run/vixen-mipi-clk-217`), writes
    `clk_change:217` to `/sys/kernel/debug/mtkfb`, retuning the DSI MIPI PLL
    from 210 (~58.1 Hz) to 217 (~60.1 Hz scanout); the live LCM params retain
    this across display sleep/wake.
- Shell loop:
  - Removes stale `wayland-vixen` socket, starts `/opt/vixen-qt/vixen-shell`
    in background, `wait`s for it.
  - On exit: logs rc/elapsed, restores backlight, kills orphan Music/Files/Settings/Terminal/QML apps.
  - If stop marker/signal → break; otherwise restart with exponential backoff
    (1 s base, doubles on runs <15 s, capped 8 s).
- Cleanup trap kills shell, TERM supervisor (wait up to ~4 s then KILL), pkill
  fallback for daemons/apps, restores backlight, removes Wayland socket/lock.
- Signal traps TERM/INT/HUP forward to shell/supervisor for clean shutdown.

### Debug controls (`/usr/local/sbin/vixen-debugctl`)

Settings → Debug tools calls this helper; it can also be used from diagnostics.
All state is runtime-only in `/run/vixen-debug` (reset on reboot) and never
writes user QSettings:

- `bootlogs on|off`: persistent `[General] bootLogs=true|false` in
  `/root/.config/Vixen/vixen-shell.conf`; read by initramfs/session/shell to
  disable boot splash and show boot/console logs on the next boot.
- `softreboot`: touches `/run/vixen-soft-reboot` and kills `vixen-shell` after
  150 ms; the session loop kills foreground apps and restarts the shell with
  the boot splash without rebooting the OS.
- `maxbrightness on|off`: touch/remove `/run/vixen-debug/max-brightness`;
  shell VixenSystem watches the directory, saves/restores
  `/run/vixen-debug/brightness-saved`, holds backlight max while screen on,
  and ignores brightness slider changes.
- `usb-network off|on`: off sets the Android gadget to `mtp` (keep charging),
  starts `/usr/local/bin/vixen-mtp` and marks
  `/run/vixen-debug/usb-network-disabled`; on stops MTP, restores `rndis`, waits
  for `rndis0` and restores `172.16.42.1/16`. The MTP responder exposes only
  the mounted external SD card over `/dev/mtp_usb` (no internal storage), so
  host libmtp relative upload paths such as `/Music` target external media.
- `usb normal|data-off|data-charging-off`: gadget data via
  `/sys/class/android_usb/android0/enable`; charging via
  `printf '0 0'|'0 1' > /proc/mtk_battery_cmd/current_cmd` (cmd_discharging
  0=enabled, 1=disabled; the proc write applies but returns nonzero, so the
  helper verifies via `/proc/mtk_battery_cmd/battery_cmd`). **Never read
  `/proc/mtk_battery_cmd/current_cmd`** — its read path stops charging.
  `usb normal` re-attaches the gadget, waits for `rndis0`, sets it UP and
  restores `172.16.42.1/16`; marker `/run/vixen-debug/usb-charging-disabled`
  tracks charging-disabled UI state. Disabling data drops USB SSH by design.
- `restore-desktop`: Settings shows a two-step confirmation (second warning:
  all Vixen settings, wallpapers, notes, logs, caches and residual files are
  permanently deleted), then launches `/usr/local/sbin/vixen-uninstall --reboot`
  detached (log `/var/log/vixen-uninstall.log`). The uninstaller removes
  Vixen's boot/session integration and helper scripts/local.d hooks (including
  legacy leftovers), restores the recorded default desktop tty1 profile(s)
  and platform helper backups, removes all Vixen configs/caches/logs and
  auto-installed packages, and reboots into the default desktop environment.
- `xfce`: writes `/run/vixen-qt-session-stop`, starts a detached `setsid`
  launcher that waits for `/run/vixen-qt-session.lock` to disappear and then
  runs `/usr/local/sbin/start-xfce` (log `/var/log/vixen-xfce-launch.log`), and
  TERMs the current `start-vixen-qt-session` for clean Qt teardown. Reboot to
  return to Vixen.
- `reboot`: stop marker + detached `/usr/sbin/reboot` fallback (Settings uses
  shell D-Bus `Reboot` / `VixenSystem::reboot()`).

### Boot splash / initramfs (`/dev/mmcblk0p1` recovery image)
- Current recovery image (p1): `/home/keith/ymp-nura/vixen-recovery-splash.img`
  (identical to `vixen-recovery-splash-subpartfix.img`, 14,956,544 bytes,
  sha256 `615f8a1d30c5f7a936817dc073c6c24771774456dda2d10b294818ad71e7e1ed`),
  kernel #25 (`3.18.119+ #25`, SPM PCM firmware load retry fix + CST3xx touch
  suspend/resume fix + Mali mfg clock leak fix) + Vixen
  initramfs (`init_2nd.sh` boot splash, CRC32 XZ, root-owned cpio) with the
  boot-reliability fixes below, cmdline appended
  `quiet loglevel=0 logo.nologo vt.global_cursor_default=0`.
  The pre-initramfs-fix kernel #25 image remains as
  `vixen-recovery-splash-gpuclkfix.img`; earlier
  `vixen-recovery-splash-1.4.0.img` and `vixen-recovery-splash-spmfix.img`
  remain in `/home/keith/ymp-nura`.
- **Boot-reliability fix (black screen on reboot):** `mount_subpartitions`
  now retries `/bin/busybox blockdev --rereadpt` on the loop device (30 ×
  100 ms) before detaching when root UUID is not yet visible; kernel 3.18
  ignores `BLKRRPART` errors, so a udev race could leave `/dev/mmcblk0p30p2`
  undiscovered and drop to the initramfs debug shell with a black display.
  `setup_udev` now waits for udevd readiness (`--ready-notify` and
  `/run/udev/control`) and caps `udevadm settle --timeout=2` instead of the
  120 s default. `/boot/initramfs` (p30p1) was regenerated with the same
  fixes (sha256 `bec0fbc26515b2083cef1848e9d8a91863caac13500363d87b313c819a0c18c2`).
  Patched script sources: `/home/keith/ymp-nura/initramfs-subpartfix/`;
  backups: `/home/keith/vixen-backups/p1-pre-subpartfix/`. Verified over
  repeated normal reboots and an XFCE → reboot cycle (boots to
  `/dev/loop0p2` in ~38–41 s, Vixen shell restarts).
- After mounting root `init_2nd.sh` reads persistent `bootLogs`: default
  unbinds fbcon, sets backlight raw 128 and writes
  `/opt/vixen-qt/boot/boot-splash.raw` (symlink to the active
  `splash-{dark|light}-{accent}.raw`) to both fb pages; `bootLogs=true` leaves
  fbcon bound, raises printk and dumps early dmesg, skipping the splash.
  `vixen-shell` `main.cpp` repaints the raw splash until QML's first
  `frameSwapped` calls `VixenSystem::notifyFirstFrame`; QML `bootSplash` selects
  `splash-{dark|light}-{accent}.png` from live theme tokens, uses pure black /
  pure white background, theme-aware "Powered by Vixen" color, accent-colored
  three-dot loader (moved down 5 px, y=744), and the existing 550 ms fade-in
  (650 ms) + loader fade-in + 1700 ms crossfade to Home. `VixenSystem::loadTheme`
  and reboot/power-off also run `update-splash-links.sh` so theme changes keep
  the early boot raw splash in sync. **Never recompress initramfs with CRC64**
  (3.18 kernel supports only none/CRC32) and keep cpio entries root-owned.

### `/usr/local/sbin/vixen-session-supervisor` (Python)
- Audio subsystem agnostic: detects the active/installed server and supervises
  the matching stack:
  - PipeWire backend: `pipewire` → `/var/log/pipewire.log`, `wireplumber`
    (waits for pipewire socket) → `/var/log/wireplumber.log`, `pipewire-pulse`
    (waits for pipewire socket) → `/var/log/pipewire-pulse.log`;
  - PulseAudio backend (when no PipeWire server is active): starts
    `pulseaudio --exit-idle-time=-1 --disallow-exit` → `/var/log/pulseaudio.log`
    if no existing server answers `pactl info`;
  - `/usr/bin/python3 /usr/local/bin/headphone-daemon` →
    `/var/log/headphone-daemon.log` always.
- Writes timestamped "starting" header per start (logs `audio=<backend>`);
  rotates logs >512 KiB to `.1`.
- Restart backoff: 0.5 s base doubling to 10 s on short-lived exits, reset to
  0.5 s for runs >20 s. On pipewire exit, terminates/reaps dependent
  wireplumber/pipewire-pulse, then restarts them after socket returns.
- SIGTERM/INT/HUP cleanly stops children (terminate, 3 s deadline, kill, wait).

## Connectivity daemons (on-demand, power-gated)

- `/usr/local/sbin/vixen-connectivity` owns MT6755 CONNSYS/WMT power and is
  invoked by both the init scripts and `VixenSystem` toggles. It reads
  `wifiEnabled`/`bluetoothEnabled` from `/root/.config/Vixen/vixen-shell.conf`
  and only starts the daemons needed; when both radios are off CONNSYS stays
  unpowered (`pg_conn` clock count 0, no `/dev/stpwmt` or `/dev/stpbt` held).
  Commands: `boot`, `bt-on-if-enabled`, `wifi on|off`, `bt on|off`, `stop`,
  `status`.
- `/etc/local.d/80-connectivity.start` runs after `/etc/local.d/70-mali.start`
  mounts `/vendor` and calls `vixen-connectivity boot`; `81-vixen-bt.start`
  calls `bt-on-if-enabled`. Both `*.stop` scripts call
  `vixen-connectivity stop`, which stops both daemons and powers off
  `/dev/wmtWifi`.
- `/usr/local/bin/vixen-wmt-daemon` (pidfile `/run/vixen-wmt.pid`, log
  `/var/log/vixen-wmt.log`) initialises the built-in MT6755 WMT module,
  supplies ROM patch metadata on the `srh_patch` command channel, and powers
  Wi-Fi (`/dev/wmtWifi` `"S"`) only when the saved Wi-Fi preference is enabled
  (or after a `SIGUSR1` request from `vixen-connectivity wifi on`). When
  `wifiEnabled=false` it skips `/dev/wmtWifi` entirely so a BT-only boot does
  not power the Wi-Fi function.
- `/usr/local/bin/vixen-bt-daemon` (pidfile `/run/vixen-bt.pid`, log
  `/var/log/vixen-bt.log`) bridges `/dev/vhci` to `/dev/stpbt` and follows
  the Bluetooth rfkill soft state to power `hci0` up/down. It waits for
  `wlan0` only when Wi-Fi is also enabled; BT-only startup proceeds after
  0.3 s so Wi-Fi need not be powered first.
- `/etc/local.d/82-bluez.start` loads `/opt/vixen-qt/rfcomm.ko` (out-of-tree
  RFCOMM/HFP module built with `CONFIG_BT_RFCOMM=m`) and starts
  `/usr/lib/bluetooth/bluetoothd -n` (pidfile `/run/bluetoothd.pid`, log
  `/var/log/bluetoothd.log`) for BlueZ BR/EDR device management;
  `82-bluez.stop` stops it.
- The daemons are outside the per-session supervisor; `VixenSystem` toggles
  call `vixen-connectivity wifi|bt on|off` (saving the preference before
  enabling) so radios start/stop without reboot.
- Settings hardware availability (`settingsbackend.cpp`): since CONNSYS is
  powered down on demand, `wlan0`, `hci0` and Bluetooth rfkill do not exist
  while the radios are off. The Settings backend now treats `/dev/wmtdetect`
  (plus `/dev/wmtWifi`, `/dev/stpbt`, hci/rfkill/wlan when present) as
  hardware-present and, while `wlan0`/`hci0` are absent, shows the persisted
  `wifiEnabled`/`bluetoothEnabled` shell preference. This keeps the toggles
  enabled before power-up so they can start the daemons; previously they were
  disabled as "no Wi-Fi/Bluetooth hardware". Verified via shell D-Bus
  `SetWifiEnabled`/`SetBluetoothEnabled`: WiFi starts `wmt` → `wlan0` →
  `nmcli radio wifi on`, BT starts `wmt`+`bt` → `hci0` powered, and both stop
  back to `pg_conn=0`.

## Power / backlight / lock

- Backlight sysfs: `/sys/class/leds/lcd-backlight/brightness` **and**
  `/sys/class/backlight/lcd-backlight/brightness` (both max 255) refer to the
  same MTK PWM hardware but have separate software caches. All writers
  (`VixenSystem::writeBacklightRaw`, session `set_backlight_raw`/
  `sync_backlight_classes`, `/etc/local.d/45-backlight.start`) update both;
  `VixenSystem` also syncs a mismatched backlight node on startup. The OpenRC
  `backlight` service is removed from the `default` runlevel and
  `/var/cache/rc/backlight/` deleted: restoring its stale cached `0` after the
  initramfs splash was what turned the panel PWM off and caused a black screen
  until a power-key fade briefly re-enabled the PWM. Keep the service disabled.
- `/run/vixen-qt-backlight-saved` stores exact raw value while screen off;
  `restore_backlight()` in session script recovers after shell crash.
- Screen-off display/power path (`VixenSystem::screenOff/screenWake`):
  - `setDisplayPower(false)` writes a single byte `"4"` in one `write()` to
    `/sys/class/graphics/fb0/blank`; this runs `mtkfb_blank` and fires the
    FB_EARLY/EVENT_BLANK notifier chain (LCM suspend, DISP/LCM clock gating,
    PPM `lcmoff`, vcorefs screen-off OPP, WMT early powerdown, touch off).
    Writing `"4\n"` as two writes previously made sysfs store `4` then `0` and
    immediately unblanked. `screenWake()` writes `"0"` the same way (fallback
    is the old MTKFB_POWEROFF/POWERON ioctl only if the sysfs node is absent).
  - `/usr/local/sbin/vixen-power-policy screen-off` parks performance-cluster
    cores while locked/off: it detects heterogeneous cpuinfo max frequencies
    and offlines the higher-frequency cluster while keeping the efficiency
    cluster online (MT6755: CPUs 0–3 LITTLE online, CPUs 4–7 big offlined);
    single-cluster/non-big.LITTLE systems are left to the kernel scheduler. It
    then starts `/usr/local/sbin/vixen-suspend`. `screen-on` touches
    `/run/vixen-suspend.stop`, onlines all present CPUs and restores the MTK
    interactive tuning where present.
  - `/usr/local/sbin/vixen-suspend` runs only while the screen is off and USB
    is not attached. On battery it writes `mem` to `/sys/power/state` for
    suspend-to-RAM (instead of staying in DPIDLE/WFI all night), waits 1.5 s
    after each resume for the shell to process a power-key wake/write the stop
    marker, and otherwise re-suspends. While USB/charging is connected it polls
    and stays awake so charging/RNDIS debugging works. `screen-on` stops the
    loop via `/run/vixen-suspend.stop`; power key/PMIC EINT and RTC are wake
    sources. `screenWake()` calls `vixen-power-policy screen-on` **before**
    unblanking `fb0`, because unblank blocks ~660 ms in LCM init; writing the
    stop marker first prevents the suspend loop from re-suspending mid-wake
    (the wake-from-sleep regression fixed in shell commit `091d20a`).
  - **Background audio / wake lock:** `vixen-suspend` also checks ALSA playback
    PCM status under `/proc/asound/card*/pcm*p/sub*/status` and defers
    suspend-to-RAM while any playback stream is `RUNNING` or `DRAINING`. This
    keeps music playing with the screen locked/off on battery (the CPU collapse
    to CPU4 stays in effect; playback was verified working there) and avoids
    the MT6755 PCM suspend/resume failure (`snd_pcm_drop: File descriptor in
    bad state`) that left audio silent until the player was paused and resumed.
    Suspension automatically resumes once playback pauses/stops.
- SPM PCM firmware: kernel #25 changes `mt_spm.c` to retry PCM firmware load
  until `dyna_load_pcm_done` and expose `spm_fw_count = -1` when files are
  missing. Because pmOS overrides `firmware_class.path`, the vendor files
  (`/vendor/firmware/pcm_*.bin`) are copied to `/lib/firmware/postmarketos/`
  and `/etc/local.d/71-vixen-spm-firmware.start` opens `/dev/spm` after
  `/vendor` is mounted; cold boot logs `[SPM] spm_fw_count = 6, done = 1`.
- Touchscreen power cycle (`hynitron_cst3xx.c`, kernel #25): registers an FB
  notifier. On `FB_EARLY_EVENT_BLANK`/`FB_BLANK_POWERDOWN` it disables the
  touch IRQ, drives reset low and disables the `vtouch` regulator
  (`touchscreen suspended`); on `FB_EVENT_BLANK`/`FB_BLANK_UNBLANK` it queues a
  resume work item that re-powers the regulator, runs the reset/controller
  start sequence, drains stale data and re-enables the IRQ (`touchscreen
  resumed`). Without this, proper LCM blanking left the touch IRQ firing at a
  powered-down controller (`I2C_ACKERR`/timeouts) and touch could stay dead
  after wake. Verified: no I2C errors while off and touch resumes after wake.
- Mali GPU clock leak (kernel #25): the generic kbase `power_control_init()`
  took the first DT clock (`mfg-main` / `mfg_bg3d`) and kept it
  `clk_prepare_enable()`d for the module lifetime, even though the MT6755
  platform power callbacks in `mtk_config_platform.c` manage all four GPU/
  display clocks per power-on/off. That kept `MMPLL` enabled permanently and
  produced `suspend warning: MMPLL is on!!!` on every suspend. Skip the generic
  first-clock grab on `CONFIG_ARCH_MT6755`; after boot `mmpll`, `mfg_sel`,
  `mfg_bg3d` and `pg_mfg` all read 0 while idle, and suspends enter without
  the MMPLL warning.
- UI brightness/status animations (QML + `VixenSystem`):
  - `VixenSystem.screenBrightnessPercent` tracks the actual backlight level
    (including the 10 s idle dim fade and restore) separately from the saved
    `brightnessPercent` preference. The Quick Settings slider animates
    non-drag changes of `screenBrightnessPercent` with a 320 ms OutCubic
    transition (fill and handle use the animated ratio); user drags follow
    directly while pressed.
  - Settings `Display > Brightness` slider applies the same animated
    `shownValue`/`shownRatio` behavior to automatic updates of
    `Settings.brightness` (idle dim/restore, external changes), while drags
    remain immediate.
  - Status bar: when battery status is `Charging`, a themed `bolt.svg` icon
    slides in from the right offscreen edge into its slot right of the battery
    while fading in (260 ms OutCubic); the battery cluster width animates so
    the battery and radio icons shift smoothly left/right with it. The icon
    slides back out to the right with a fade when charging stops.
- Brightness persistence: `QSettings("Vixen","vixen-shell")` key
  `brightnessPercent` (5–100, saved by `SetBrightness`/Settings slider) is
  applied on shell boot via `applySavedBrightness()`. When the idle timeout is
  above 10 s, `dimBeforeSleep()` fades the backlight to 25% 10 s before
  timeout and activity/wake restores it; `screenOff()` saves the undimmed raw
  value for wake recovery.
- Idle timeout: `QSettings("Vixen","vixen-shell")` key `idleTimeoutSeconds`
  default 60 (bounds 0–3600; 0 = Never); `VIXEN_IDLE_TIMEOUT` env overrides
  default for tests (min 5). The timer is not armed while the shell boots: QML
  calls `VixenSystem::notifyBootComplete()` when the splash crossfade finishes
  (or the first frame is swapped with `bootLogs=true`), and the timeout starts
  counting from that point so the screen cannot sleep mid-boot. After boot any
  touch/mouse press, touch begin, key press and screen wake reset the timer;
  timeout emits `idleTimeout` only when `screenOn`.
- Power key: short press toggles sleep/wake; long ≥650 ms open Power menu.
- Power menu Restart/Poweroff create `/run/vixen-qt-session-stop`, restore
  brightness, `QProcess::startDetached("/usr/sbin/reboot"|"/usr/sbin/poweroff")`;
  removes marker if start fails. `start-vixen-qt` avoids respawn while marker
  exists (marker is in tmpfs `/run`, cleared on reboot).
- Lock screen is QML overlay z150; power menu z160. Bottom slot intro: chevron
  jump (430 ms) + "Swipe up to unlock" held 2 s, then simultaneous 380 ms
  upward fade/slide of the hint and fade-in-from-bottom of the battery/charge
  row, which stays shown until screen timeout/lock reset.

## Logs and debugging

```sh
# session / supervisor log (includes daemon start/restart lines)
tail -n 80 /var/log/vixen-qt-session.log

# individual daemon logs
tail -f /var/log/pipewire.log /var/log/wireplumber.log \
        /var/log/pipewire-pulse.log /var/log/headphone-daemon.log

# wireless daemons and state
/usr/local/sbin/vixen-connectivity status
tail -f /var/log/vixen-wmt.log /var/log/vixen-bt.log /var/log/bluetoothd.log
nmcli radio; nmcli device status; nmcli device wifi list --rescan yes
bluetoothctl show; bluetoothctl devices
ls -l /sys/class/bluetooth /sys/class/rfkill
for r in /sys/class/rfkill/rfkill*; do echo "$r $(cat $r/type) soft=$(cat $r/soft) hard=$(cat $r/hard)"; done

# app logs
tail -f /var/log/vixen-app-music.log
tail -f /var/log/vixen-app-notes.log

# runtime state files
ls -l /run/vixen-qt* /run/user/0
cat /run/vixen-qt-backlight-saved 2>/dev/null
cat /sys/class/leds/lcd-backlight/brightness
cat /sys/class/backlight/lcd-backlight/brightness
dmesg | grep '\[PWM\]' | tail -5   # verify non-zero panel PWM is active

# check GPU client renderer (run a client manually with QSG_INFO=1)

# CPU scheduling / display timing tuning state
cat /proc/ppm/policy/hica_power_state
cat /proc/hps/enabled
cat /sys/devices/system/cpu/online
for f in min max cur; do cat /sys/devices/system/cpu/cpu4/cpufreq/scaling_${f}_freq; done
cat /sys/devices/system/cpu/cpu4/cpufreq/scaling_governor
cat /sys/devices/system/cpu/cpufreq/interactive/target_loads
cat /sys/devices/system/cpu/cpufreq/interactive/hispeed_freq
ls -l /run/vixen-mipi-clk-217
# DSI vsync interval (~16.64 ms at 60.1 Hz; stock PLL 210 is ~17.2 ms):
# ioctl(/dev/mtk_disp_mgr, 0x40184FD5, struct disp_session_vsync_config)

# screen-off suspend / idle verification
tail -f /var/log/vixen-suspend.log
cat /sys/kernel/debug/suspend_stats | head -5
cat /sys/kernel/debug/wakeup_sources | head -25
cat /sys/devices/system/cpu/online /proc/hps/enabled
cat /sys/kernel/debug/cpuidle/reg_dump | grep -E 'DISP_CG_CON'

# Debug submenu runtime state
ls -la /run/vixen-debug
cat /sys/devices/system/cpu/cpu0/online
cat /sys/class/android_usb/android0/enable
grep cmd_discharging /proc/mtk_battery_cmd/battery_cmd
# never cat /proc/mtk_battery_cmd/current_cmd (read disables charging)

# XFCE fallback launch log (after Debug → Exit to XFCE desktop)
tail -n 40 /var/log/vixen-xfce-launch.log /var/log/xfce-session.log
```

Testing tips:
- To safely restart shell without tearing down session: `kill -9 $(pgrep -x
  vixen-shell)`; session loop restarts in 1 s (restores backlight if sleeping).
- To restart whole tty session: send TERM to
  `/bin/sh /usr/local/sbin/start-vixen-qt-session`; getty respawns via autologin
  (`profile.d`).
- Input injection during tests: writing `struct input_event` to
  `/dev/input/event2` (touchscreen 0..719 x 0..1279), `/dev/input/event1`
  (KEY_POWER=116, KEY_VOLUMEUP=115, KEY_VOLUMEDOWN=114). Use
  `evtest --query` to inspect.
- Muted audio test pattern: `wpctl set-mute @DEFAULT_AUDIO_SINK@ 1`, run test,
  then `wpctl set-mute 0` and restore `wpctl set-volume ... 0.30`.
- Framebuffer capture: read `/dev/fb0` mmap offset
  `var.yoffset * fix.line_length` (page flips 0/1280) and decode 4 bytes/pixel
  as RGB.
- Session lock test: running a second `start-vixen-qt-session` while active
  should print "already running (pid ...)" and exit 1.
