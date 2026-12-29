# Apps and app control protocol

## 1. Launching apps

Home tiles call `VixenSystem.launchApp(id, commandLine)`. It:

- Resumes a matching backgrounded process if present: promotes it to foreground
  and sends `ShowUi()` via D-Bus (`org.vixen.App.<id>`), avoiding a second
  instance.
- Otherwise stops any foreground app and starts a `QProcess` with:
  - `QT_QPA_PLATFORM=wayland`, `WAYLAND_DISPLAY=wayland-vixen`,
    `QT_WAYLAND_DISABLE_WINDOWDECORATION=1`,
    `QSG_RHI_BACKEND=opengl`
  - `LD_LIBRARY_PATH=/opt/mali/lib:/usr/lib:/lib`
  - `HYBRIS_LINKER_DIR=/opt/mali/lib/libhybris/linker`
  - `HYBRIS_LD_LIBRARY_PATH=/system/lib64:/vendor/lib64:/vendor/lib64/egl:/system/lib64/egl:/odm/lib64`
  - `HYBRIS_ANDROID_SDK_VERSION=30`, `HYBRIS_EGLPLATFORM=wayland`
  - `XDG_RUNTIME_DIR=/run/user/0`, inherited session D-Bus address
  - strips compositor-only env (`QT_QPA_EGLFS_*`, `QT_IM_MODULE`,
    `QML_IMPORT_PATH`, `QT_VIRTUALKEYBOARD_STYLE`, `QT_QUICK_BACKEND`,
    `HYBRIS_EGLPLATFORM` inherited from shell, etc.)
- Logs stdout/stderr to `/var/log/vixen-app-<id>.log` (truncated at launch).
- Connect `finished` → `VixenSystem::onAppFinished`, update active state.

Clients render with Qt Quick OpenGL RHI on Mali-T860 via libhybris Wayland EGL;
their gralloc buffers are shared with the compositor through `android_wlegl`.
Any Qt Quick QML app can be launched with `/usr/lib/qt6/bin/qml file.qml` or a
compiled Qt app.

### Dynamic scaling rules

Each bundled QML app wraps its UI in a uniformly scaled `appCanvas` driven by
the shared `qml/VixenViewport.qml` (authored design space 720x1214 below the
shell status bar) and the shared `VixenDisplay` context object
(`src/vixen-display.{h,cpp}`), which tracks the active screen's live
resolution, physical/logical DPI and device pixel ratio (env
`VIXEN_SCREEN_DPI`, active-screen Qt metrics, EDID, Android
`ro.sf.lcd_density`; no fixed panel resolution or reference DPI). Automatic
density scaling uses the active screen's physical/logical DPI ratio capped at
the fitted viewport scale, plus user `uiScalePercent` (75–125) persisted in
`Vixen/vixen-settings` (`autoDpiScaling`, `uiScalePercent`).
`vixenHorizontalSpan` is the per-app override: `"allow"` permits horizontal
content spanning on near-square and portrait high-DPI displays, `"block"`
keeps the centred content column (Music and Settings use `block`; Files,
Notes, Terminal and Browser allow spanning). App windows receive the full
physical viewport size via Wayland xdg configure and rescale live on
compositor resize or scaling changes. Scaling updates are applied directly and
image `sourceSize` / layered-effect `textureSize` values use the quantized
`assetScale`/`layerScale` from `VixenViewport`; images enable mipmaps,
scaled canvases enable antialiasing, and app entry points use Qt curve glyph
rendering so text and icons stay smooth at fractional UI scales.

## 2. Universal app control D-Bus interface

Optional interface implemented by apps that want back-override, backgrounding
or explicit show/hide behaviour. Generic shell logic:

- Bus name: `org.vixen.App.<appId>` (Music: `org.vixen.App.music`)
- Object path: `/org/vixen/App`
- Interface: `org.vixen.App`

Methods:

| Method | Signature | Meaning |
| --- | --- | --- |
| `BackMode` | `() -> int` | `0`: system default (back exits/home at first screen). `1`: app handles back internally. `2`: ignore back gesture completely. If method missing, shell falls back to `CanGoBack ? 1 : 0`. |
| `CanGoBack` | `() -> bool` | Whether app can navigate back from current screen (used by `appGoBack()`). |
| `GoBack` | `() -> bool` | Perform in-app back; returns whether handled. Reply is sent before navigation so gesture animation is not blocked; navigation is queued via `QTimer::singleShot(0)`. |
| `CloseApp` | `() -> bool` | Called when user exits app (home gesture/back at first screen). Return `true` to stay alive in background (shell parks process in `m_backgroundApps`); return `false` or omit interface for default terminate. |
| `ShowUi` | `() -> void` | Recreate/unhide UI when a background app is resumed. |

Global internal context-menu motion (shared `/opt/vixen-qt/qml/VixenMotion.js` and
`VixenContextTransition.qml`): forward context-menu opens slide the new page in
from the right (240 ms OutCubic) while the previous page snapshot fades out
(200 ms OutCubic); back gestures inside context menus (BackMode 1) get a slight
app-surface fade (to 0.72 over 240 px drag, restore 140 ms) from the shell;
BackMode 0 main app menus keep the solid card slide with no fade. Settings
Debug, Files folder/preview navigation and Music folder navigation use the
shared forward rule.

`VixenSystem::appBackMode()/appCanGoBack()/appGoBack()/exitApp()` implement
synchronous D-Bus calls (800–1500 ms timeouts) and default-kill policy.
`BackGestureProgress` was removed when the back chevron animation moved to the
compositor.

## 3. Music app (`vixen-music` / `music.qml`)

### Backend (`musicbackend.h/.cpp`)

- Background playback: while the screen is locked/off and any ALSA playback
  PCM substream is `RUNNING`/`DRAINING`, `vixen-suspend` defers suspend-to-RAM
  so Music keeps playing on battery (the CPU4 screen-off policy stays active);
  normal suspend resumes once playback pauses/stops.
- GStreamer: `playbin` with `pipewiresink` (falls back to `autoaudiosink`);
  audio flag only; EOS advances queue respecting loop mode; 200 ms poll timer
  updates position/duration/playing state.
- MPRIS service `org.mpris.MediaPlayer2.vixen` at `/org/mpris/MediaPlayer2`:
  implements `org.mpris.MediaPlayer2.Player` (PlayPause/Play/Pause/Stop/Next/
  Previous/Seek/SetPosition methods; Properties Get/GetAll; PlaybackStatus,
  Metadata, Position, capabilities, etc.) and MediaPlayer2 Identity/Quit.
  Metadata includes `xesam:title`, `xesam:artist`, `xesam:album` (also exposed
  as `currentAlbum`) and `xesam:url`.
- App control `org.vixen.App.music`: `BackMode` (2 when full-screen player,
  1 in folder menus, 0 at library root), `CanGoBack`/`GoBack` only navigate
  folders (`canGoUp()`), `CloseApp` returns `true` (background) unless
  `killOnExit`, `ShowUi` emits `showUiRequested`.
- Library scan: if `VIXEN_MUSIC_DIRS` (colon-separated directories) is set, only
  those roots are used (host/AppImage wrapper sets this to `$HOME/Music`).
  Otherwise roots are found under `/root/Music`, `/home`, `/run/media`, `/media`,
  `/mnt` by searching directories named `Music` (depth ≤4; skips hidden and
  `stock-vendor`); audio extensions mp3/flac/ogg/oga/opus/wav. Folder counts and
  art paths are cached; `rescan()` clears count cache. SD card library currently
  at `/run/media/root/6A71-3479/Music`.
- Launch/default view: Files opens directly into the mounted external SD card
  storage (`/run/media/root/<volume>`) when present; otherwise it falls back
  to the Storage root list (Internal storage + SD card). Breadcrumb `Storage`
  still switches to internal storage; back at SD root goes to Storage then
  exits Home.
- Tags/art: TagLib reads title/artist/album (album falls back to the album
  folder name, then `Unknown album`); CP1251 mojibake repair heuristic handles
  legacy Russian tags. Folder cover search prefers cover/folder/front/album/
  AlbumArt large; otherwise embedded picture extracted to
  `/root/.cache/vixen-music/art/<md5>.<ext>`.
- Queue/state: `m_tracks` = direct audio files of selected folder (filename
  sorted so `NN - title` order preserved); `startTrack(index, direction)` emits
  `trackChanged` with `trackChangeDirection` (+1 next/right-to-left flick, -1
  previous, 0 loop-one no flick). Shuffle chooses random different track and
  keeps history for Previous; loopMode 0 off / 1 all / 2 one. QSettings
  `Vixen/vixen-music`: `killOnExit`, `shuffleEnabled`, `loopMode`.
- UI lifecycle: `main.cpp` creates `QQmlEngine`/QML component on demand
  (`showUiRequested`) and deletes root window + engine on `hideUiRequested`
  (background playback keeps GStreamer/MPRIS alive); sets
  `quitOnLastWindowClosed(false)`. `CloseApp` with `killOnExit` quits via
  `quitRequested`.

### QML (`music.qml`)

- Two root views toggled by `Music.libraryOpen`: full-screen player and library.
- Player: hamburger (72x72 visual, 96x96 hit), "Now Playing" title 32px white;
  album art 544x544; title/artist block with directional flick animation on
  track changes; 616 px wide squared-off seek bar (22 px high, 4 px corners)
  with original 36x36 white/orange circular seek knob; transport row with
  rounded-square 4px radius buttons: shuffle 96, previous 112, play/pause 140,
  next 112, loop 96 (icons shuffle/loop/loop-one with active orange variants).
- Library: hamburger, Refresh, Kill-on-exit toggle, Shuffle row styled like a
  track row, folder/track ListView (92 px rows, 60 px art, 12 px spacing).
- Player ignores back gesture; library folders use shell-global chevron back
  animation; library root exits to Home via back.

## 4. Files app (`vixen-files` / `files.qml`)

Practical touch-oriented file manager (minimal browsing/preview plus
list/grid, sorting, search, multi-select and file operations).

### Backend (`filesbackend.h/.cpp`)

- Storage roots: internal storage `/root` plus non-hidden directories under
  `/run/media/root` and `/media/root` (currently the FAT32 SD card at
  `/run/media/root/6A71-3479`). Traversal is confined to the selected storage
  root via canonical paths; hidden entries and symlinks are skipped.
- Sort/view preferences persist in QSettings `Vixen/vixen-files` (`sortMode` =
  name/date/size, `sortAscending`, `viewMode` = list/grid). Folders are always
  listed before files, then locale-aware sort with direction; size/date tie
  breaks by name. Root storage entries honor search/order.
- Search (`searchQuery`) filters the current folder (or storage root) by
  case-insensitive filename substring; changing or clearing search refreshes
  the listing. Breadcrumbs are built relative to the selected storage root
  (`Storage` → storage root → folder segments); `openPath()` validates that
  targets remain within the root.
- Selection: `startSelection`/`clearSelection`/`toggleSelection`/`selectAll`
  hold canonical child paths of the current folder; `selectedName`,
  `selectedCount`, `selectionRevision` and `selectedPlayableInMusic` support
  the QML action bar. Navigation/search clears selection. Selection is only
  available inside folders.
- File operations: `createFolder(name)`, `renameSelection(newName)`,
  `deleteSelection()`, `copySelection()`/`moveSelection()` (fills an in-app
  clipboard of paths + mode), `clearClipboard()`, `pasteHere()`. Names reject
  empty/`.`/`..`, `/`, `\`, control characters and >255 bytes. Destinations
  never overwrite: collisions get `name (1).ext` (files keep extension, dirs
  append ` (n)`). Copy and cross-filesystem move fallback recurse directories;
  moving within the same folder is skipped; copying/moving a directory into
  itself is refused; delete removes directories recursively. Clipboard survives
  navigation but clears after paste/cancel or if its source is deleted/renamed.
- Previews unchanged: images (`PreserveAspectFit`, common raster/SVG formats)
  and UTF-8 text up to 512 KiB; audio files prompt to use the Music action.
- App control `org.vixen.App.files`: `BackMode` = 1 when a modal/selection/search
  /preview/folder state exists, 0 only at the Storage root. `GoBack` is queued
  via `QTimer::singleShot(0)` and processes: modal open → emits
  `transientDismissRequested` for QML to close dialogs; selection active → clear
  selection; search non-empty → clear search and refresh listing; preview →
  return to folder; folder → parent; storage root → false (shell exits Home).
  `CloseApp` returns `false` so Files terminates when leaving.
- `main.cpp` exposes `FilesBackend` as context property `Files` and loads
  `VIXEN_FILES_QML` or `/opt/vixen-qt/apps/files.qml`.

### QML (`files.qml`)

- Header shows title/preview filename, path for preview/root, Refresh; folder
  view has horizontally scrollable clickable breadcrumb chips.
- Toolbar: Search, List/Grid toggle, Sort (dialog: Name/Date/Size +
  Ascending/Descending), New folder, Select. Search opens an inline
  `TextField` (Virtual Keyboard via Wayland text-input) with clear button;
  typing filters live. New folder/Select are disabled at Storage root.
- List view: 92 px rows, 60 px thumbnails/type glyphs, size/folder subtitles,
  selected check circle. Grid view: 3 columns of 212 px cells with 120 px
  thumbnails, two-line wrapped names and corner check circles.
- Long press or Select enters multi-select; bottom action bar shows
  Rename (1 item), Copy, Move, Music (single audio file or folder), Delete,
  Cancel. Copy/Move show a clipboard bar with Paste here (enabled inside
  folders) and Cancel. Dialogs: new folder/rename (TextField + inline notice,
  VKB), delete confirmation, sort options; modal overlay blocks background
  touches and shell back dismisses it.
- Read-only preview layers for text (wrapped, scrollable Flickable) and images
  (`PreserveAspectFit`); transient bottom toast for errors/notices.
- Back gesture ladder: dismiss dialog → exit selection → clear search → preview
  to folder → parent folder → storage root (exits Home). Bottom home gesture
  exits immediately.

### "Music" action integration

- Selecting exactly one audio file or folder enables Music in the selection
  bar (`selectedPlayableInMusic`). `playSelectedInMusic()` calls shell D-Bus
  `org.vixen.Shell` at `/org/vixen/Shell`, method
  `PlayMusicFolder(s folder) -> b`.
- `VixenSystem::playMusicFolder()` updates shell active app through
  `appSwitchRequested("music", "Music")`, stops Files, then either sends
  `PlayFolder(folder)` + `ShowUi` to a backgrounded Music instance (D-Bus
  `org.vixen.App.music`) or launches `/opt/vixen-qt/apps/vixen-music --folder
  <folder>`.
- Music `playFolder()` opens the folder, starts the first direct audio track if
  present (full-screen player), otherwise shows the folder library; `--folder`
  in `main.cpp` schedules the same after startup.

## 5. Settings app (`vixen-settings` / `settings.qml`)

Sections: Wireless, Display, Status bar, Battery, Theme (with Wallpaper), About
and a separate Debug submenu.

Status bar settings: **Show battery percentage** and **Show volume indicator**
toggles persist in QSettings `Vixen/vixen-shell` keys
`statusBarBatteryPercentage` and `statusBarVolumeIndicator` (both default true)
and call shell D-Bus `RefreshStatusBar`; `VixenSystem` reloads the keys on config
changes and exposes them to `shell.qml`. Hiding battery percentage keeps the
battery icon/fill and charging bolt; hiding the volume indicator removes both
the volume icon and level from the left status group.

Visual style: Settings buttons and action rows are flat (no card background);
wireless scan entries are flat rows with thin grey dividers (dark grey in light
theme), and the Wi-Fi/Bluetooth toggle boundary uses a thin accent divider.
Background shade swatches and screen-timeout buttons intentionally keep their
card backgrounds.

### Backend (`settingsbackend.h/.cpp`)

- Hardware/software control goes through shell D-Bus `org.vixen.Shell`
  (`/org/vixen/Shell`): `SetBrightness(i 5..100)`, `SetIdleTimeout(i 0..3600,
  0=Never)`, `SetWifiEnabled(b)`, `SetBluetoothEnabled(b)`, plus `RefreshDebug`
  and `Reboot` for the Debug submenu. Shell's VixenSystem remains the single
  owner of brightness, idle timer, radio and reboot state. `RefreshStatusBar`
  reloads status-bar visibility preferences.
- App control D-Bus `org.vixen.App.settings` at `/org/vixen/App`:
  `BackMode`/`CanGoBack` return 1/true while the Debug submenu page is open,
  and `GoBack` emits `debugPageBackRequested` (queued) so hardware/status-bar
  Back closes the submenu instead of exiting Settings; `CloseApp` returns
  false. With the submenu closed, back uses normal system exit behavior.
- Debug submenu backend: polls runtime hardware/tmpfs state into
  `debugForceMaxBrightness` (marker `/run/vixen-debug/max-brightness`),
  `debugUsbDataDisabled` (`/sys/class/android_usb/android0/enable == 0`) and
  `debugUsbChargingDisabled` (`/run/vixen-debug/usb-charging-disabled`).
  Actions call `/usr/local/sbin/vixen-debugctl` through `runDebugCtl()`:
  `setDebugForceMaxBrightness` (`maxbrightness on|off` + shell `RefreshDebug`),
  `setDebugUsbMode("normal"|"data"|"alloff")` (`usb
  normal|data-off|data-charging-off`), `setDebugBootLogs(enabled)` (`bootlogs
  on|off`, persistent), `setDebugUsbNetworkingDisabled(disabled)` (`usb-network
  off|on`, MTP-only gadget), `debugSoftReboot()` (`softreboot`),
  `debugExitToXfce()` (`xfce`) and `debugReboot()` (shell `Reboot`, helper
  `reboot` fallback). The small-cores and force-max-clockspeed debug options
  were removed (all cores are used by default; max-clock caused screen
  corruption on target hardware). Except `bootLogs`, debug state is
  runtime-only (tmpfs `/run/vixen-debug`, cleared on reboot) and never touches
  user theme data.
- About info (`loadAboutInfo()` at construction, `about*` CONSTANT or
  properties): OS from `/etc/os-release` (`PRETTY_NAME`) plus
  `/proc/sys/kernel/osrelease` and kernel build number from `/proc/version`
  (`Vixen edge · 3.18.119+ #22`); custom shell name/version from
  `shell-identity.h` (`Vixen 1.5.2`). Target hardware uses
  `/sys/class/graphics/fb0/modes` for resolution and measures refresh once with
  `DISP_IOCTL_WAIT_FOR_VSYNC` on `/dev/mtk_disp_mgr` (60.1 Hz); generic
  desktops fall back to `QScreen` geometry × devicePixelRatio, then
  `QScreen::refreshRate()`, `xrandr --current` active-mode and `wlr-randr`
  (e.g. `2560 × 1440`, `165.0 Hz`). Storage capacities come from
  `/sys/block/mmcblk0/size` (internal) and `/sys/block/mmcblk1/size` (SD card).
  CPU uses `/proc/device-tree/model` + CPU-part mapping on target, otherwise
  `/proc/cpuinfo` (`model name`, `Hardware`, `Processor`) with architecture
  fallback (host e.g. `12th Gen Intel(R) Core(TM) i5-12400F`). GPU uses
  `/sys/class/misc/mali0/device/gpuinfo` (`ARM Mali-T860 MP2`) on target,
  otherwise `glxinfo -B` renderer/Device, `lspci -nn` VGA/3D/Display controller,
  DRM sysfs `/sys/class/drm/card*/device` + `pci.ids`, and vendor/driver
  fallback (host e.g. `AMD Radeon RX 6600 XT`).
- Polls every 1.5 s: battery capacity/status/health/technology/temp/voltage/
  current/power source from the system battery gauge under
  `/sys/class/power_supply` (auto-detects `BAT0`/`BAT1`/`battery` by `type ==
  Battery`; falls back to `charge_now/charge_full`, `energy_now/energy_full` or
  `charge_counter/charge_full` when `capacity` is absent); brightness from
  backlight sysfs; idle timeout from QSettings `Vixen/vixen-shell`; Wi-Fi/Bluetooth
  availability from `/sys/class/net/wlan*`, `/sys/class/bluetooth/hci*` and
  `/sys/class/rfkill/*`. Wi-Fi radio state is read via NetworkManager system
  D-Bus `WirelessEnabled` (no `nmcli` subprocess per poll) and the connected
  Wi-Fi status `nmcli device show wlan0` query is asynchronous/coalesced
  (`m_wifiStatusInFlight`) so the Settings UI thread does not block.
- Wireless hardware is present and live: Wi-Fi availability is derived from
  `/sys/class/net/wlan*` and state from `nmcli radio wifi`; Bluetooth
  availability is derived from `/sys/class/bluetooth/hci*` and
  `/sys/class/rfkill/*`, with powered state from BlueZ `Adapter1.Powered`
  (falling back to rfkill `soft`/`hard` when BlueZ is absent). Shell
  `VixenSystem::toggleWifi` runs `nmcli radio wifi on|off`; `toggleBluetooth`
  runs `bluetoothctl power on|off` when BlueZ is installed (rfkill fallback
  otherwise). Successful toggles persist `wifiEnabled`/`bluetoothEnabled` in
  `Vixen/vixen-shell.conf`; after boot `VixenSystem` applies the saved preferences
  (with retries) so Quick Settings/Settings toggles keep their last state across
  reboots, and `vixen-wmt-daemon` respects saved Wi-Fi off. Its poller reads
  `bluetoothctl show` `Powered:` so shell/icons
  stay in sync with BlueZ. If hardware/daemon is absent the backend still
  reports unavailable and the UI shows the disabled fallback.
- Wi-Fi connection management (SettingsBackend, NetworkManager via async
  `nmcli`): `wifiNetworks` model from `nmcli -t -f
  IN-USE,SSID,SIGNAL,SECURITY device wifi list` (connected first, signal
  desc, max 20; saved profile detection from `nmcli connection show`),
  `scanWifi()` (`--rescan yes`, auto-scan when enabled/list empty, periodic
  cached refresh), `connectWifi(ssid,password)` (`nmcli device wifi connect
  ... ifname wlan0`, error notices for missing/wrong secrets),
  `disconnectWifi()`, `forgetWifi(ssid)` (deletes saved profile UUID), plus
  `wifiConnected`/`wifiConnectedSsid`/`wifiScanning`/`wifiBusy`.
- Bluetooth connection management (SettingsBackend, BlueZ 5.88 over system
  D-Bus `org.bluez`): registers a `QDBusVirtualObject` `org.bluez.Agent1`
  at `/org/vixen/bluezagent` with capability `NoInputNoOutput` (auto-confirms
  SSP/authorization, legacy PIN fallback `0000`) and sets it as default agent;
  polls `ObjectManager.GetManagedObjects` for `Adapter1`/`Device1`
  properties (name, address, paired/trusted/connected, RSSI, icon/kind), sorts
  connected/paired/RSSI, filters unnamed MAC-like entries, and exposes
  `bluetoothDevices`, `bluetoothScanning` (Adapter1.StartDiscovery/StopDiscovery
  with 20 s auto-stop), `bluetoothBusy`, adapter name/address.
  `connectBluetooth(address)` calls Device1.Pair when needed, sets Trusted,
  then Device1.Connect (async QDBusPendingCallWatcher); `disconnectBluetooth`
  and `forgetBluetooth` call Device1.Disconnect / Adapter1.RemoveDevice.
- Theme persistence: QSettings `Vixen/vixen-settings` keys `accent`
  (`orange` `#e07030`, `blue` `#3f8fd2`, `green` `#3daa78`, `violet` `#9a7ad6`,
  `pink` `#e05a9a`, `red` `#e05a5a`), `background` (`accent`, `black`
  `#05080b`, `light`) and `wallpaper` (`none`, built-in id such as `aurora`, or
  an absolute image path). Legacy values normalize: `midnight` → `accent`,
  `slate` → `light`.
- Theme/Wallpaper apply staging: UI selections stay pending until the Theme or
  Wallpaper **Apply** button is tapped; `applyTheme(accent, background)` writes
  both keys atomically and `applyWallpaper(value)` commits the selection.
  Custom 9:16 picks and crop results are saved as 720×1280 PNGs in
  `/root/.config/Vixen/wallpapers/` (last two retained and exposed as
  `savedWallpapers` Recent tiles) before Apply so they survive removal of
  external media. Wallpaper thumbnails are 176×238; `browseWallpaper()`
  defaults to the mounted SD card volume.
- Wallpaper: `applyWallpaper(value)` validates the built-in SVG in
  `/opt/vixen-qt/wallpapers/<id>.svg` or existing custom image file, normalizes
  `file://` URLs to local absolute paths, persists `wallpaper` and emits
  `themeChanged`. `browseWallpaper(path)` lists subfolders and supported image
  files (`png/jpg/jpeg/webp/bmp/gif/svg`) in the chosen directory, exposing
  `wallpaperBrowserPath`, `wallpaperBrowserParent` and
  `wallpaperBrowserEntries` for the touch image picker. VixenSystem resolves
  the same value to `wallpaperSource` (`file://…`) and `wallpaper`; shell Home
  and lock screen render it full-bleed (`PreserveAspectCrop`) with a
  background-color scrim (42% dark / 55% light) for text readability.
  Custom images with an aspect ratio different from 9:16 (1.5% tolerance) open
  the crop flow: `startWallpaperCrop(path)` reads the image (auto EXIF
  orientation), creates a ≤1280 px preview in `/tmp/vixen-wallpaper-crop-*.png`
  and exposes `wallpaperCropActive`/`wallpaperCropPreview`/
  `wallpaperCropWidth`/`wallpaperCropHeight`; `cancelWallpaperCrop()` cleans
  up; `applyWallpaperCrop(x,y,w,h)` takes a normalized crop rectangle, crops
  the full-resolution image, scales to 720x1280 PNG and atomically saves to
  `/root/.config/Vixen/wallpapers/wallpaper-<timestamp>.png` (removing older
  `wallpaper-*.png` copies and updating `wallpaper` in QSettings). Images
  already 9:16 are applied directly.
- `accent` background is an accent-tinted dark shade: orange `#17110c`, blue
  `#081724`, green `#091a13`, violet `#130f21`, pink `#1b0f1b`, red `#1c0e10`;
  changing accent immediately retints the whole system background.
- `light` is a bright accent-tinted mode derived from the chosen accent:
  accent-tinted light page background (`mix(accent, white, 0.90)`, e.g. orange
  `#fcf1e8`), white surfaces, accent-tinted alt/selected/off/low surfaces and
  borders, dark primary/secondary text (`#17212b`/`#243445`), muted text
  (`#5f7284`), white knobs, and accent-colored icon variants. Shared palette
  logic lives in `vixen-theme.h` and is copied into all four component sources
  (shell, settings, files, music); QML binds to palette properties from
  VixenSystem/Settings/Files/Music (`isLight`, `surfaceColor`,
  `surfaceAltColor`, `surfaceSelectedColor`, `surfaceOffColor`,
  `surfaceLowColor`, `borderColor`, `borderStrongColor`,
  `borderHighlightColor`, `textPrimaryColor`, `textSecondaryColor`,
  `textMutedColor`, `textFaintColor`, `knobColor`).
  Settings writes/syncs immediately. Shell VixenSystem, FilesBackend and
  MusicBackend watch the config directory and reload live (`themeChanged`).
  Accent drives the system-wide highlight palette (including with `midnight`
  background): homescreen list icons/date/chevrons, status-bar Back label,
  lock/power-menu highlights and back chevron, Quick Settings date/active
  toggle tint+border+label/battery fill/brightness slider, volume OSD fill, and
  Files/Music/Settings active controls and highlights. VixenSystem exposes
  `accentName`/`accentColor`; accent-specific SVG variants live in
  `/opt/vixen-qt/icons/` (`app icons apps/app-<name>-<accent>.svg`,
  `back-chevron-<accent>.svg`, Music `shuffle/loop/loop-one-active-<accent>.svg`).
  Shell/Files/Music/Settings/Quick Settings panels, cards, rows, buttons,
  toggles and sliders must consume the palette baseline tokens (`surface*`,
  `border*`, `text*`, `knobColor`, `accentColor`); raw hardcoded surface colours
  are prohibited. OSD backgrounds use translucent `surfaceColor`. Root
  backgrounds follow `backgroundColor`.

### QML (`settings.qml`)

- Scrollable layout without section card backgrounds: each section has a left-
  anchored 30 px title with a 2 px accent-colour divider line beneath it;
  controls/swatches/chips keep their 4 px corners and enlarged touch targets
  (720x1214):
  - Wireless: Wi-Fi/Bluetooth rows with icons, live On/Off state, status
    subtitle (connected SSID / adapter address / scanning), and 4 px-corner
    toggle switches (92x60 hit area, 76x44 visual). Under enabled Wi-Fi: Scan
    button + scrollable list of available networks (signal bars, SSID,
    security/Open, Saved/Connected, row tap to connect; secured unsaved
    networks open a palette-styled password dialog with Virtual Keyboard,
    Cancel/Connect buttons; connected rows offer Disconnect + Forget). Under
    enabled Bluetooth: Scan/Stop button + list of devices (name, address,
    Connected/Paired/kind, RSSI-sorted) with Pair/Connect or Disconnect/Forget
    buttons. All new rows/cards/buttons use shared palette tokens and 4 px
    corners; explanatory unavailable note only when neither radio is present.
  - Display: brightness percentage + larger Slider (5–100, accent fill/knob,
    44 px handle), screen timeout chips (30 s / 1 min / 2 min / 5 min /
    10 min / Never; 72 px tall), and **UI scaling** controls: **Automatic DPI
    scaling** toggle (shows the active display resolution and DPI when
    available) + **UI scale** slider (75–125%) bound live to `VixenDisplay`
    (`autoDpiScaling`, `uiScalePercent` in `Vixen/vixen-settings`).
  - Battery: vertical battery icon on the left (134 px wide, body 262 px
    tall, 10 px left/right padding around the icon, percentage centered inside
    the accent fill that rises from the bottom) and a 2-column stats grid to
    its right (Charging status, Technology, Temperature, Voltage, Current,
    Power source). Battery Health is no longer displayed.
  - Theme: 3x2 accent swatches (Orange/Blue/Green/Violet/Pink/Red with whole-cell
    hitboxes) and larger background shade swatches (Accent/Black/Light with
    live accent-tinted previews), applied live across apps. The Accent swatch
    always shows a visible dark hue of the active accent even when another
    background is selected; the Light swatch uses fixed dark text so its label
    stays readable in every mode. Light mode switches all apps to bright
    accented backgrounds/elements with dark text.
  - About: section header (30 px title + accent divider) above Debug with
    InfoCell rows: OS (`aboutOsName · aboutOsVersion`), Interface
    (`Vixen 1.5.2`), Resolution, Refresh rate, Internal storage, External
    storage (SD card), CPU, GPU.
  - Debug: a separate full-page submenu opened from the bottom "Debug"
    section ("Debug tools" card). The submenu has its own header (title + Back
    button) and palette-styled 4 px cards: Restore default desktop (two-step
    confirmed; uninstalls Vixen and deletes all data, rebooting into the
    recorded default desktop), Show boot/kernel logs (persistent),
    Force max brightness, Disable USB data, Disable USB data and charging,
    Disable USB networking (MTP only),
    plus action rows for Soft reboot shell, Exit custom shell and enter XFCE
    desktop and Reboot device. Soft reboot/Exit/Reboot require confirmation in
    a dialog. The main Display brightness slider is disabled while
    force-max-brightness is active. Hardware/status-bar Back closes the submenu
    first through `org.vixen.App.settings`.
  - Wallpaper: its own section with the same 30 px title + 2 px accent divider
    line as the other sections, caption "Home and lock screen", live preview
    banner (current label: Theme background / Built-in · name / Custom ·
    filename), horizontally scrollable thumbnail row (None, Aurora, Sunset,
    Forest, Ocean, Ember, Lavender, Images) with accent selection
    border/check, and an Images touch folder picker overlay (Up + path bar +
    folder/image rows with thumbnails; Cancel/backdrop dismiss). Selecting a
    custom image opens the full-screen Crop wallpaper overlay when needed:
    themed background, 30 px title + hint, 450x800 (9:16) clipped preview frame
    with accent border, drag-to-pan MouseArea, Zoom slider (1–4×, 44 px handle,
    margins kept clear of the back edge), zoom readout, Cancel and Use crop
    buttons. Use crop writes the 720x1280 PNG and updates the preview/home/lock
    wallpaper live. Custom images are stored as absolute paths and persist
    across shell/app restarts. All Settings controls use enlarged padding,
    spacing, text and touch targets.
- Bottom toast for errors/notices; Home/Settings tile command is
  `/opt/vixen-qt/apps/vixen-settings`.

## 6. Terminal app (`vixen-terminal` / `terminal.qml`)

### Backend (`terminalbackend.h/.cpp`)

- Spawns `/bin/bash --noprofile --norc -i` on a POSIX PTY (`posix_openpt`,
  `grantpt`, `unlockpt`, `setsid`, `TIOCSCTTY`), cwd `/root`,
  `TERM=xterm-256color`, `COLORTERM=truecolor`, `TERM_PROGRAM=VixenTerminal`,
  `LANG/LC_ALL=C.UTF-8`; child sets `PR_SET_PDEATHSIG=SIGHUP` so closing the app
  kills its shell.
- Non-blocking `QSocketNotifier` reads master output and decodes incremental
  UTF-8 (`QStringDecoder`) into a real cell-grid VT100/ANSI/xterm-256color
  emulator: primary + alternate screen (`?47/?1047/?1049`), 1000-line primary
  scrollback, cursor addressing/movement, deferred wrap, tabs, scrolling
  regions (`DECSTBM`, IL/DL/ICH/DCH/ECH, SU/SD), erase line/display, SGR
  16/256/truecolor foreground/background plus bold/dim/italic/underline/
  reverse/strike/hidden attributes, DEC special-graphics charset mapping,
  DEC private modes (cursor visibility, application cursor keys, auto-wrap),
  DSR/DA replies and save/restore cursor. Resize updates `TIOCSWINSZ` and the
  grid (`setSize`).
- `sendRaw()`, `sendKey()` (`up/down/left/right/home/end/pageup/pagedown/insert/
  delete/escape/tab/enter/backspace/ctrl-c/d/z/l`, honoring application cursor
  keys), `clearOutput()` (clears grid + scrollback); shell EOF appends
  `[Session ended]` and marks `running=false`. Back gesture at root exits and
  terminates the app/session (no background mode/org.vixen.App interface).
- Public grid API for the view: `lineAt(viewRow, scrollOffset)`, columns/rows,
  cursor position/visibility, scrollback count, alternate-screen state.
- Shared `vixen-theme.h` palette with live theme watcher; QML colors animate
  with the same 280 ms Behaviors as other apps.

### View (`terminalview.h/.cpp`)

- `QQuickPaintedItem` registered as `VixenTerminal 1.0 TerminalView`; sizes the
  PTY grid automatically from its pixel geometry (`DejaVu Sans Mono` 18 px,
  ~59x26 cells in the phone viewport) and paints runs of cells with theme
  default colors, ANSI/xterm palette/truecolor colors, attributes, a blinking
  accent block cursor and reverse/highlighted UI.
- Handles touch drag scrollback (`scrollByPixels`) and wheel scrolling; when
  scrolled back the header shows `scrollback N/M`, and alt-screen apps stay
  fixed to the application screen.

### QML (`terminal.qml`)

- The Qt Virtual Keyboard is kept focused/visible for the whole session via a
  hidden key-sink `TextInput`; a small focus-keeper timer reasserts focus if it
  is dismissed. Typed characters, backspace and Enter (`\r`) are diffed from
  the key sink and forwarded live to the PTY (no separate command input box).
- The terminal card is padded above the keyboard (`keyboardPad = 474 px`) and
  sits directly above the 461 px VKB plus a small gap; tapping/dragging the
  card focuses the key sink and scrolls scrollback; focused border uses accent.
- Header: `Terminal` + `bash · xterm-256color · /root` (plus scrollback
  indicator); touch key row (50 px) with `Esc`, `←`, `↑`, `↓`, `→`, `Tab`,
  `Ctrl+C`, `Clear`.
- Viewport uses the painted terminal grid; in light mode the card stays a dark
  cutout (`#05080b` background, light `#f1f5f9` text) while header/actions
  follow the light theme, preserving normal light-on-dark CLI compatibility.
  Full-screen curses TUIs (`vi`, `top`, `less`) work with colors, cursor and
  alternate screen.

## 7. Notes and Browser

- Notes (`vixen-notes`; `apps/notes.qml` + `NotesBackend`): compiled Qt Quick
  Wayland app launched directly as `/opt/vixen-qt/apps/vixen-notes` from the
  shell tile. It consumes the shared `vixen-theme.h` palette and watches
  `QSettings Vixen/vixen-settings` to follow accent/background changes live
  (4 px card radius, `surfaceColor`/`borderColor`/text palette tokens, 280 ms
  color transitions). A single full-area `TextArea` uses the compositor
  Virtual Keyboard; every edit is saved immediately as UTF-8 via atomic
  `QSaveFile` to `/root/.config/Vixen/notes.txt` (override with
  `VIXEN_NOTES_FILE` for tests) and reloaded on launch, so closing/reopening
  and reboot preserve the note. Deliberately minimal: one note, no folders or
  database.
- Browser (`vixen-browser` wrapper + `vixen-browser.py`): lightweight GTK3 +
  WebKit2GTK 4.1 (already-installed `webkit2gtk-4.1`, `gtk+3.0`,
  `py3-gobject3`) Wayland app launched from the Browser tile
  (`/opt/vixen-qt/apps/vixen-browser`). The wrapper uses the Mali/libhybris
  EGL stack (`LD_LIBRARY_PATH=/opt/mali/lib:/usr/lib:/lib`, HYBRIS Wayland
  linker vars, `LIBGLESV2=/vendor/lib64/egl/libGLES_mali.so`,
  `HYBRIS_EGLPLATFORM=wayland`, `GDK_GL=gles`), `GDK_BACKEND=wayland`,
  `GTK_IM_MODULE=wayland`, `NO_AT_BRIDGE=1`, and
  `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`; WebKitGTK hardware
  acceleration is enabled (`HardwareAccelerationPolicy.ALWAYS`) and renders
  through Skia/Mali GPU compositing (no Chromium/QtWebEngine install needed;
  WebGL/ANGLE stays disabled). Palette and accent follow
  `/root/.config/Vixen/vixen-settings.conf` live (palette math replicated from
  `vixen-theme.h`, applied via GTK CSS; themed in-memory start page written to
  `/run/user/0/vixen-browser-home.html`). Toolbar is two rows: a full-width 64 px URL entry (28 px font) + 92 px Go
  button on top, and a second row of four large equal-width Back / Forward /
  Reload–Stop / Home buttons (30 px glyphs) below; all controls use 4 px
  corners and palette tokens. URL entry
  accepts `http(s)/file/about/data` URIs, bare domains/IPs (prepends
  `https://`), and treats other text as a DuckDuckGo Lite search; GTK
  `GTK_IM_MODULE=wayland` registers `zwp_text_input_v3` so tapping the entry
  opens the compositor's Vixen Virtual Keyboard (`Qt Virtual Keyboard` Return
  emits U+21B5, stripped/intercepted to navigate). Touch links work natively;
  touch scrolling is provided by a capture-phase `Gtk.GestureDrag` feeding
  `window.scrollBy` via WebKit JS; drag deltas are accumulated and flushed at
  most once per 16 ms with one JS evaluation in flight at a time, coalescing
  pending motion so touch scroll cannot build a backlog
  (with a Go button and Back/Forward/Home actions). WebKit settings enable
  page cache/DNS prefetch and disable hyperlink auditing/fullscreen/media
  stream/WebRTC/offline app cache to trim overhead; theme polling stays at
  1 s. Registers session D-Bus `org.vixen.App.browser` at `/org/vixen/App`:
  `BackMode`/`CanGoBack`/`GoBack` walk WebKit history before shell Back exits
  to Home (home start page is a real file URL in history); `CloseApp=false`.
  WebKit uses a mobile Android-style user agent and `WebKitWebView` zoom level
  `1.6` (≈450 CSS px phone viewport), so responsive sites serve their mobile
  layouts with comfortably larger text/touch targets. Sources in
  `/opt/vixen-qt/src/browser/`.

## 8. Adding a new app

1. Add executable/QML under `/opt/vixen-qt/apps/` (build with Qt6 Quick + Wayland
   client; GPU env comes from shell launcher).
2. Add a `ListElement` tile in `shell.qml` with `appId` and command.
3. If the app needs back override/backgrounding, implement
   `org.vixen.App.<appId>` at `/org/vixen/App` (see musicbackend.cpp
   `MusicMprisObject` handler for a `QDBusVirtualObject` example).
4. Ensure it creates an XDG toplevel (Qt Wayland platform does) and handles
   touch/pointer; compositor auto-focuses new surfaces.
5. Update `docs/APPS.md`/snapshot README as needed.
