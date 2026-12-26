# Session, daemons, power and debugging

## Startup scripts

### `/usr/local/sbin/start-vixen-qt`
- Sets PATH, `XDG_RUNTIME_DIR` default `/run/user/0`.
- If `/run/vixen-qt-session-stop` exists (poweroff/reboot requested), sleeps 60
  and exits instead of respawning Qt during shutdown.
- Rotates `/var/log/{vixen-qt-session,pipewire,wireplumber,pipewire-pulse,headphone-daemon}.log`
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
- Defines `restore_backlight()`: if `/run/vixen-qt-backlight-saved` exists and
  current brightness is 0, restores saved raw value to both LED/backlight
  sysfs nodes and removes file; otherwise syncs a mismatched backlight node.
  `set_backlight_raw()`/`sync_backlight_classes()` keep both MTK nodes aligned.
- Removes stale Wayland socket/lock and kills orphaned `vixen-music`/`vixen-files`/`vixen-settings`/`vixen-terminal`/QML apps.
- Reaps stale session daemons/sockets from unclean previous sessions
  (`pipewire`, `wireplumber`, `pipewire-pulse`, `headphone-daemon`,
  `/run/user/0/pipewire-0*`, `/run/user/0/pulse/native`).
- Configures ALSA mixer routes with `amixer` (speaker + built-in mic).
- Starts a watchdog subshell that runs `/usr/local/sbin/vixen-session-supervisor`,
  restarts it with 1 s delay if it exits while session active, cleaning orphan
  daemons/sockets first.
- Waits up to ~20 s for `/run/user/0/pipewire-0`.
- Exports Mali/Qt compositor environment (see ARCHITECTURE §2).
- Applies runtime-only UI responsiveness tuning (no boot/kernel image change):
  - forces `/proc/ppm/policy/hica_power_state=1` (`L_ONLY`, 4x big cluster,
    small CPU0–3 offline), waits for CPUs 4–7 online / CPU0 offline, sets
    `/proc/hps/enabled=0`, onlines CPUs 5–7 if needed; keeps dynamic cpufreq
    with `interactive` governor, `scaling_min_freq=cpuinfo_min_freq` (286 MHz
    policy min, 871 MHz PPM `L_ONLY` floor), `scaling_max_freq=cpuinfo_max_freq`
    (1508 MHz), `target_loads=30` (ramps/holds 1508 MHz during scrolling instead
    of oscillating 871↔1508) and `hispeed_freq=1508`; avoids 30–45 fps drops
    from HICA/HPS cluster migration and core offlining while saving idle power;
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
- `smallcores on|off`: online/offline CPUs 0–3 (HPS stays off, HICA stays
  `L_ONLY`), configure little-cluster interactive cpufreq (or max pins when
  max-clock is active).
- `maxclock on|off`: touch/remove `/run/vixen-debug/max-clock`; pin online
  cores to `cpuinfo_max_freq`, or restore interactive dynamic scaling
  (`target_loads=30`, hispeed = big max) when off.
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
- `xfce`: writes `/run/vixen-qt-session-stop`, starts a detached `setsid`
  launcher that waits for `/run/vixen-qt-session.lock` to disappear and then
  runs `/usr/local/sbin/start-xfce` (log `/var/log/vixen-xfce-launch.log`), and
  TERMs the current `start-vixen-qt-session` for clean Qt teardown. Reboot to
  return to Vixen.
- `reboot`: stop marker + detached `/usr/sbin/reboot` fallback (Settings uses
  shell D-Bus `Reboot` / `VixenSystem::reboot()`).

### Boot splash / initramfs (`/dev/mmcblk0p1` recovery image)
- Current recovery image: `vixen-recovery-vixen-splash.img` (14,958,592 bytes,
  sha256 `311a6cd6...e614df1b`), kernel #22 + original initramfs with only
  `init_2nd.sh` replaced (CRC32 XZ, root-owned cpio) and cmdline appended
  `quiet loglevel=0 logo.nologo vt.global_cursor_default=0`.
- After mounting root `init_2nd.sh` reads persistent `bootLogs`: default
  unbinds fbcon, sets backlight raw 128 and writes
  `/opt/vixen-qt/boot/boot-splash.raw` (symlink to the active
  `splash-{dark|light}-{accent}.raw`) to both fb pages; `bootLogs=true` leaves
  fbcon bound, raises printk and dumps early dmesg, skipping the splash.
  `vixen-shell` `main.cpp` repaints the raw splash until QML's first
  `frameSwapped` calls `VixenSystem::notifyFirstFrame`; QML `bootSplash` selects
  `splash-{dark|light}-{accent}.png` from live theme tokens, uses pure black /
  pure white background, theme-aware OS "Powered by …" color (name from `/etc/os-release`), accent-colored
  three-dot loader (moved down 5 px, y=744), and the existing 550 ms fade-in
  (650 ms) + loader fade-in + 1700 ms crossfade to Home. `VixenSystem::loadTheme`
  and reboot/power-off also run `update-splash-links.sh` so theme changes keep
  the early boot raw splash in sync. **Never recompress initramfs with CRC64**
  (3.18 kernel supports only none/CRC32) and keep cpio entries root-owned.

### `/usr/local/sbin/vixen-session-supervisor` (Python)
- Supervises:
  - `pipewire` → `/var/log/pipewire.log`
  - `wireplumber` (waits for pipewire socket) → `/var/log/wireplumber.log`
  - `pipewire-pulse` (waits for pipewire socket) → `/var/log/pipewire-pulse.log`
  - `/usr/bin/python3 /usr/local/bin/headphone-daemon` →
    `/var/log/headphone-daemon.log`
- Writes timestamped "starting" header per start; rotates logs >512 KiB to `.1`.
- Restart backoff: 0.5 s base doubling to 10 s on short-lived exits, reset to
  0.5 s for runs >20 s. On pipewire exit, terminates/reaps dependent
  wireplumber/pipewire-pulse, then restarts them after socket returns.
- SIGTERM/INT/HUP cleanly stops children (terminate, 3 s deadline, kill, wait).

## Connectivity daemons (boot, local.d)

- `/etc/local.d/80-connectivity.start` runs after `/etc/local.d/70-mali.start`
  mounts `/vendor`; starts `/usr/local/bin/vixen-wmt-daemon` (pidfile
  `/run/vixen-wmt.pid`, log `/var/log/vixen-wmt.log`). It initialises the built-in
  MT6755 WMT module, supplies ROM patch metadata on the `srh_patch` command
  channel, powers Wi-Fi (`/dev/wmtWifi` `"S"`) and enables NetworkManager Wi-Fi;
  if `wifiEnabled=false` is saved in `/root/.config/Vixen/vixen-shell.conf`, it
  runs `nmcli radio wifi off` instead and leaves the radio disabled.
- `/etc/local.d/81-vixen-bt.start` starts `/usr/local/bin/vixen-bt-daemon`
  (pidfile `/run/vixen-bt.pid`, log `/var/log/vixen-bt.log`) which bridges
  `/dev/vhci` to `/dev/stpbt` and follows the Bluetooth rfkill soft state to
  power `hci0` up/down.
- `/etc/local.d/82-bluez.start` loads `/opt/vixen-qt/rfcomm.ko` (out-of-tree
  RFCOMM/HFP module built with `CONFIG_BT_RFCOMM=m`) and starts
  `/usr/lib/bluetooth/bluetoothd -n` (pidfile `/run/bluetoothd.pid`, log
  `/var/log/bluetoothd.log`) for BlueZ BR/EDR device management;
  `82-bluez.stop` stops it.
- `*.stop` scripts stop the daemons via `start-stop-daemon`.
- The daemons are outside the per-session supervisor (they run from boot until
  shutdown); session restarts do not disturb WiFi/Bluetooth.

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
