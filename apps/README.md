# Bundled Vixen apps

The Vixen applications live in this repository and are built automatically by
`build.sh` for both x86_64 and aarch64:

| Tile | Binary | Source | QML |
| --- | --- | --- | --- |
| Music | `vixen-music` | `apps-src/music/` | `qml/apps/music.qml` |
| Files | `vixen-files` | `apps-src/files/` | `qml/apps/files.qml` |
| Settings | `vixen-settings` | `apps-src/settings/` | `qml/apps/settings.qml` |
| Terminal | `vixen-terminal` | `apps-src/terminal/` | `qml/apps/terminal.qml` |
| Notes | `vixen-notes` | `apps-src/notes/` | `qml/apps/notes.qml` |
| Browser | `vixen-browser` + `vixen-browser.py` | `apps-src/browser/` | Python/GTK/WebKit2GTK |

Build output is staged into `dist/<arch>/share/vixen/apps/` next to the
shell binary's runtime data directory. On the YMP-A1 device the same files are
installed under `/opt/vixen-qt/apps/`; `VixenSystem::launchApp()` rewrites the
historical `/opt/vixen-qt/apps/...` tile commands to the resolved data prefix.

All apps implement the `org.vixen.App.<id>` session D-Bus control protocol and
create Qt Wayland client surfaces on the `wayland-vixen` compositor socket. See
[../docs/APPS.md](../docs/APPS.md) for the protocol and app contracts. You can
still drop additional compatible executables into `<data-dir>/apps/`.
