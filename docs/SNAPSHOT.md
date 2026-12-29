# Snapshots, backups and documentation updates

## Layout and naming

- Local root: `/home/keith/ymp-snapshots/<name>/`
- External mirror (SN570): `/mnt/sn570/BACKUPS/vixen-ymp-a1/<milestone>/`
  (directory name without the `vixen-ymp-a1-` prefix, matching earlier mirrors)
- `latest` symlink in `/home/keith/ymp-snapshots/` points to the newest snapshot.
- Naming convention: `vixen-ymp-a1-YYYY-MM-DD-<milestone>`; never modify old
  snapshots; create a new directory each time.
- **Temporary snapshots** (explicitly requested rollback points, named
  `*-temp-*`) may temporarily exceed the normal 3-snapshot retention limit
  while a risky change is being evaluated. Delete the temporary snapshot once
  the change is confirmed working and pushed (or when it is no longer needed).
  Temporary snapshots are **never** given `fastboot/` or `reflash/` flashable
  kits unless explicitly promoted to a milestone snapshot.
- Current newest snapshot: `vixen-ymp-a1-2026-12-28-vixen-1.5.1` (runtime
  updated to Vixen 1.5.2 on device; next snapshot pending). The 1.5 snapshot
  was retired locally and from SN570; 1.4.0 fallback snapshots remain as the
  fastboot fallback.

Each snapshot contains:

- `device/rootfs.tar.zst` — live `/` archive from `/dev/loop0p2` (excludes
  `/proc/* /sys/* /dev/* /run/* /tmp/* /boot/* /mnt/* /media/* /lost+found/*`
  and mounted `/system/* /vendor/* /linkerconfig/*` contents; also excludes
  `/root/tone_test.wav`, `/var/log/vixen-app-*.log`,
  `/var/log/vixen-qt-session.log`, and transient Vixen user configs under
  `/root/.config/Vixen/` so the snapshot boots clean while live settings stay
  untouched).
- `device/boot.tar.zst` — `/boot` mount.
- `images/` — recovery images/kernels/DTBs/DTS, fresh `p1-readback.txt`
  (current recovery `vixen-recovery-splash.img`, kernel #25
  `Image.gz-dtb-gpuclkfix`; `vixen-recovery-splash-gpuclkfix.img` is the
  pre-initramfs-fix kernel #25 image).
- `kernel/` — updated vgdn source/toolchain/config/patches/running-config and
  build logs for the flashed kernel (#25; SPM PCM retry, CST3xx touch
  suspend/resume, Mali kbase mfg clock leak fix, plus connectivity config).
- `research/` — audio/hardware research baseline.
- `configs/device/` — live `etc/fstab`, `inittab`, `local.d`, `bluetooth`,
  `NetworkManager`, `pipewire`, `wireplumber`, `profile.d`, `usr/local`,
  `root/.config`, `root/.local/state/wireplumber`, `apex`.
- `qt/opt/vixen-qt/` — exact deployed `/opt/vixen-qt` (including docs).
- `qt/sources/` — canonical sources copied from live `/opt/vixen-qt` and session
  scripts (shell, music, files/settings/terminal, notes, browser,
  connectivity daemons/scripts, keyboard style+icons, media-keys, icons, start
  scripts, supervisor, `fbdev_window.cpp`, plus full `vixen-src/`).
- `qt/build-env.tar.zst` — Docker `mali-build` `/build` tree + Wayland sysroot.
- `docs/` — copy of `/opt/vixen-qt/README` and `/opt/vixen-qt/docs/*` so docs are
  readable from the snapshot without extracting rootfs.
- `mali/` — fresh `/opt/mali` tar, libhybris build tree tar, tests, README,
  `fbdev_window.cpp`.
- `metadata/` — uname, installed apk list, storage, memory, processes, device
  binary checksums/state, snapshot info.
- `fastboot/` — **primary fastboot ROM package** built from the snapshot's
  rootfs/boot archives: `vixen-root.img.zst` (clean GPT subpartition
  image with `pmOS_boot` ext2 + `pmOS_root` ext4, same UUIDs/labels so the pmOS
  initramfs finds and auto-grows root to fill `userdata`), the matching
  `vixen-recovery-splash.img` (boot-fixed p1 image), and `flash-vixen-fastboot.sh`.
  The script verifies `SHA256SUMS`, decompresses/checks the root image in a
  local ext4 temp directory, checks LK fastboot (`unlocked: yes`), then flashes
  only `recovery` (`p1`) and `userdata` (`p30`) via `fastboot flash recovery`
  and `fastboot -S 120M flash userdata` (sparse chunking for LK's 128 MiB
  max-download limit), after explicit confirmation (`--yes`/`--dry-run`).
  Never touches boot/bootloader/preloader/para/vendor/system. TWRP is not
  used (it occupies `p1` and would be overwritten by Vixen).
- `reflash/` — **fallback mtkclient/BROM on-demand reflash kit**: the same
  `vixen-root.img.zst` + `vixen-recovery-splash.img` layout (built
  independently for this kit), a copy of the BROM handshake preloader
  `preloader_boot0.img` (passed only as `--preloader`, never written),
  `reflash-vixen.sh`, `README.md`, `MANIFEST.txt`, and `SHA256SUMS`.
  The script verifies checksums and writes only recovery + userdata via
  mtkclient after explicit confirmation; it never writes
  boot/bootloader/preloader.
- `README.md` — snapshot-specific state, changes since previous snapshot,
  limitations, contents, recovery notes.
- `SHA256SUMS` — all files except itself.

## Restore notes

- **Partition map:** LK/bootloader is `lk`/`lk2` (`p18`/`p19`); `para` (`p2`)
  holds `boot-recovery`; `recovery` (`p1`, 16 MiB) is Vixen's OS boot image;
  `boot` (`p20`) is the unused stock Android boot image; `userdata` (`p30`)
  contains nested `pmOS_boot` + `pmOS_root`; `vendor`/`system` (`p27`/`p28`)
  are stock read-only. Never flash `boot`, `lk`/`lk2`, preloader, `para`,
  `vendor` or `system`.
- **Primary flash (fastboot):** reboot into LK fastboot (from the LK boot
  menu, or from Vixen using the kernel `RESTART2 "bootloader"` syscall), then
  run `fastboot/flash-vixen-fastboot.sh --yes` from the snapshot or SN570
  mirror (copy to local ext4 for decompression; ~4 GiB free). It verifies
  checksums, writes `recovery` (`vixen-recovery-splash.img`, 14,956,544
  bytes, sha256 `615f8a1d30c5f7a936817dc073c6c24771774456dda2d10b294818ad71e7e1ed`)
  and `userdata` via `fastboot -S 120M flash userdata …` sparse chunks. LK
  reports `unlocked: yes`, `secure: no`, `max-download-size` 128 MiB. Reboot
  and let initramfs grow the nested GPT/rootfs to fill `userdata` on first
  boot. User Vixen configs (`accent/background/wallpaper/notes`) are excluded
  from the clean root image; live device settings are untouched.
- **Fallback flash (mtkclient/BROM):** connect the device in BROM/preloader
  mode and run `reflash/reflash-vixen.sh --yes`. It verifies checksums,
  decompresses the root image, and invokes mtkclient `w recovery` + `w
  userdata` with `preloader_boot0.img` only as the handshake argument. Use
  this if fastboot is unavailable; it never writes boot/bootloader/preloader.
- **TWRP:** not used. TWRP lives in `p1` alongside Vixen's boot image, so a
  TWRP ROM would erase TWRP itself and requires reflashing TWRP for every
  update; fastboot/mtkclient write the same two targets directly.
- Manual rootfs restore: boot recovery kernel/environment, extract
  `device/rootfs.tar.zst` onto the rootfs partition (`/dev/loop0p2` inside
  pmOS boot image). `/system` and `/vendor` are stock partitions mmcblk0p28/p27
  mounted by `/etc/local.d/70-mali.start`; rootfs archive intentionally excludes
  their mounted contents.
- `/opt/vixen-qt` is also available directly in `qt/opt/vixen-qt`; current libs
  and build sources in `mali/`/`qt/build-env.tar.zst`.
- Verify recovery image readback with exact byte count and sha256 before relying
  on it. The current p1 recovery image and `/boot/initramfs` both include the
  subpartition-rescan retry (`blockdev --rereadpt` on the loop device) and
  udevd readiness/2 s settle cap fixes that prevent the black-screen debug
  shell and 120 s initramfs stall on reboot.

## Procedure for every new snapshot

1. **Update docs first** in `/opt/vixen-qt/docs` and `/opt/vixen-qt/README` on the
   device (and host working copy `/home/keith/vixen-docs/docs`):
   - Document any new feature/protocol/config/env/script/behaviour in the
     relevant doc (`ARCHITECTURE.md`, `APPS.md`, `SESSION.md`, `BUILD.md`).
   - Update the status/known-unfinished list in `README.md`.
2. **Restore a clean user state** before archiving if practical: Home screen,
   Music stopped, screen unlocked with backlight restored, volume unmuted,
   preserve live user settings; transient configs under `/root/.config/Vixen/`
   are excluded from both rootfs and `configs/device` archives so the snapshot
   boots clean while the live device keeps its settings.
3. **Prepare snapshot-specific README**: copy previous snapshot README and update
   date/state, "New in this snapshot", verified facts, sizes, contents and known
   issues. Write it to `/tmp/opencode/snapshot-README.md`.
4. **Run the snapshot helper** (or perform the equivalent commands):
   ```sh
   /home/keith/ymp-snapshots/take-vixen-snapshot.sh \
       --name vixen-ymp-a1-YYYY-MM-DD-<milestone> \
       --readme /tmp/opencode/snapshot-README.md \
       --prev vixen-ymp-a1-2026-12-25-qt-gpu-working
   ```
   The script captures live rootfs/boot/configs/opt/mali/qt sources/docs/meta,
   copies unchanged baseline images/kernel/research, verifies `/dev/mmcblk0p1`
   readback matches recovery image, writes SHA256SUMS, verifies local checksums,
   updates `latest`, mirrors to SN570, and verifies external checksums.
   Then build the fastboot ROM package into `<snapshot>/fastboot/` with
   `/home/keith/ymp-snapshots/make-fastboot-image.sh --snapshot <snapshot>`
   (adds `fastboot/` files, updates `SHA256SUMS`, mirrors to SN570 and verifies
   both copies), and build/refresh the mtkclient fallback kit into
   `<snapshot>/reflash/` with
   `/home/keith/ymp-snapshots/make-reflash-image.sh --snapshot <snapshot>`
   (same verification/mirroring).
5. **Verify**:
   - `cd <snapshot> && sha256sum -c SHA256SUMS`
   - Same on `/mnt/sn570/BACKUPS/vixen-ymp-a1/<name>`
   - Rootfs archive is readable (`zstd -t`, `tar --zstd -tf | head`) and docs/
     sources inside snapshot match live device.
   - Fastboot and reflash kit checksums match and each root image decompresses
     to a valid GPT (`sfdisk -l` / `zstd -t`) with expected filesystem UUIDs.
6. Tell the user the new local/external paths and verification result.

## Snapshot helper script

`/home/keith/ymp-snapshots/take-vixen-snapshot.sh` automates the archival,
checksum/verification and mirroring steps. It requires an explicit `--name` and
`--readme` (documentation update check) and refuses to overwrite an existing
snapshot directory.
