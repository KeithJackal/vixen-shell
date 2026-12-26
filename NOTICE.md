# Third-party notices

Vixen shell's own source, QML, artwork and documentation are released under
the MIT license in [LICENSE](LICENSE).

- `qml/QtQuick/VirtualKeyboard/Styles/vixen/style.qml` is derived from the
  Qt Virtual Keyboard style implementation and retains the original Qt
  Company copyright header (`LicenseRef-Qt-Commercial OR GPL-3.0-only`).
  The Vixen/Vixen theme hooks and portable icon-prefix lookup are the only
  project-specific additions.
- Runtime dependencies are separate works under their own licenses: Qt 6
  (LGPLv3/GPLv3/commercial depending on module), Qt Wayland Compositor, Qt
  Virtual Keyboard, GStreamer, TagLib, GTK3/WebKit2GTK/PyGObject for Browser,
  and — on the Meizu/YMP-A1 target — libhybris, Wayland, PipeWire,
  WirePlumber, BlueZ, NetworkManager and the device firmware/Mali drivers. No
  proprietary vendor binaries are included in this repository.
