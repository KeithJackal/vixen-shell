# Optional apps directory

The Vixen shell launches apps from `<data-dir>/apps/<id>` (for example
`nura-music`, `nura-files`, `nura-settings`, `nura-terminal`, `nura-notes`,
`nura-browser`). The shell itself runs without these binaries; tapping a tile
whose executable is absent reports "Could not start ...".

Apps implement the `org.nura.App.<id>` session D-Bus control protocol and
create a Qt Wayland client surface on the `wayland-nura` compositor socket.
See [../docs/APPS.md](../docs/APPS.md) for the protocol and app contracts.
When building for the YMP-A1 device these binaries live in `/opt/nura-qt/apps`
and are deployed from the images/app packages as before.
