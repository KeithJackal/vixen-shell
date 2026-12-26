#!/usr/bin/python3
# SPDX-License-Identifier: MIT
"""Vixen Browser — lightweight GTK3 + WebKit2GTK (4.1) Wayland browser.

Uses the already-installed WebKitGTK stack (no Chromium/QtWebEngine), follows
the shared Vixen palette (live from vixen-settings.conf),
supports URL/search entry with the compositor Virtual Keyboard, back/forward/
reload/home navigation, and exposes org.vixen.App.browser so the shell's Back
gesture walks browser history before exiting to Home.
"""
import os
import re
import sys
import urllib.parse
import warnings

warnings.filterwarnings("ignore", category=DeprecationWarning)

import gi
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
gi.require_version("WebKit2", "4.1")
from gi.repository import Gtk, Gdk, GLib, WebKit2

try:
    import dbus
    import dbus.service
    from dbus.mainloop.glib import DBusGMainLoop
    DBusGMainLoop(set_as_default=True)
    HAVE_DBUS = True
except Exception as exc:  # pragma: no cover
    print("browser: D-Bus unavailable:", exc, flush=True)
    HAVE_DBUS = False

XDG_CONFIG_HOME = os.environ.get("XDG_CONFIG_HOME") or os.path.join(
    os.path.expanduser("~"), ".config")
SETTINGS_FILE = os.environ.get(
    "VIXEN_SETTINGS_CONF",
    os.path.join(XDG_CONFIG_HOME, "Vixen", "vixen-settings.conf"))
DAEMON_MODE = "--no-dbus" in sys.argv
_RUNTIME_DIR = os.environ.get("XDG_RUNTIME_DIR") or os.environ.get("VIXEN_RUN_DIR")
if not _RUNTIME_DIR:
    _RUNTIME_DIR = "/run/user/0" if os.path.isdir("/run/user/0") and os.access("/run/user/0", os.W_OK) else "/tmp"
HOME_PATH = os.path.join(_RUNTIME_DIR, "vixen-browser-home.html")
HOME_URI = "file://" + HOME_PATH
WEB_ZOOM = 1.6
DISABLE_GPU = os.environ.get("VIXEN_DISABLE_GPU", "0").lower() not in ("", "0", "false", "no")
# Shared VixenViewport design space (see qml/VixenViewport.qml).
BASE_WIDTH = 720
BASE_HEIGHT = 1214
STATUS_BAR_HEIGHT = 66
NEAR_SQUARE_MIN = 0.75
NEAR_SQUARE_MAX = 1.35
# App override: allow horizontal content spanning on near-square displays.
ALLOW_HORIZONTAL_SPAN = True

ACCENT_COLORS = {
    "orange": "#e07030",
    "blue": "#3f8fd2",
    "green": "#3daa78",
    "violet": "#9a7ad6",
    "pink": "#e05a9a",
    "red": "#e05a5a",
}
ACCENT_BACKGROUNDS = {
    "orange": "#17110c",
    "blue": "#081724",
    "green": "#091a13",
    "violet": "#130f21",
    "pink": "#1b0f1b",
    "red": "#1c0e10",
}


def mix_hex(a, b, weight):
    ca = [int(a[i:i + 2], 16) for i in (1, 3, 5)]
    cb = [int(b[i:i + 2], 16) for i in (1, 3, 5)]
    t = max(0.0, min(1.0, weight))
    vals = [int(x * (1.0 - t) + y * t + 0.5) for x, y in zip(ca, cb)]
    return "#%02x%02x%02x" % tuple(max(0, min(255, v)) for v in vals)


def normalize_accent(value):
    a = (value or "").strip().lower()
    return a if a in ACCENT_COLORS else "orange"


def normalize_background(value):
    b = (value or "").strip().lower()
    if b == "black":
        return "black"
    if b in ("light", "slate"):
        return "light"
    return "accent"


def make_palette(accent_raw, background_raw):
    accent_name = normalize_accent(accent_raw)
    background_name = normalize_background(background_raw)
    accent = ACCENT_COLORS[accent_name]
    if background_name == "light":
        bg = mix_hex(accent, "#ffffff", 0.90)
        return {
            "accent": accent,
            "background": bg,
            "surface": mix_hex(accent, "#ffffff", 0.97),
            "surface_alt": mix_hex(accent, "#ffffff", 0.84),
            "surface_selected": mix_hex(accent, "#ffffff", 0.72),
            "surface_low": mix_hex(accent, "#ffffff", 0.94),
            "border": mix_hex(accent, "#c8d1d9", 0.84),
            "border_strong": mix_hex(accent, "#9aa8b5", 0.76),
            "text": "#17212b",
            "text_secondary": "#243445",
            "text_muted": "#5f7284",
            "knob": "#ffffff",
            "light": True,
        }
    if background_name == "black":
        return {
            "accent": accent,
            "background": "#05080b",
            "surface": "#0f1216",
            "surface_alt": "#171c22",
            "surface_selected": "#222a32",
            "surface_low": "#0b0e12",
            "border": "#242b33",
            "border_strong": "#333d47",
            "text": "#edf2f7",
            "text_secondary": "#cbd6e1",
            "text_muted": "#8d9aa8",
            "knob": "#edf2f7",
            "light": False,
        }
    return {
        "accent": accent,
        "background": ACCENT_BACKGROUNDS[accent_name],
        "surface": mix_hex(accent, "#12151a", 0.86),
        "surface_alt": mix_hex(accent, "#171b21", 0.78),
        "surface_selected": mix_hex(accent, "#1c2128", 0.68),
        "surface_low": mix_hex(accent, "#0d1014", 0.92),
        "border": mix_hex(accent, "#2b3138", 0.82),
        "border_strong": mix_hex(accent, "#3a434d", 0.72),
        "text": "#f1f5f9",
        "text_secondary": "#d4dee8",
        "text_muted": "#9aa7b4",
        "knob": "#f1f5f9",
        "light": False,
    }


def read_settings():
    accent = "orange"
    background = "accent"
    try:
        with open(SETTINGS_FILE, "r", encoding="utf-8", errors="replace") as fh:
            section = None
            for raw in fh:
                line = raw.strip()
                if line.startswith("[") and line.endswith("]"):
                    section = line[1:-1]
                    continue
                if section == "General" and "=" in line:
                    key, value = line.split("=", 1)
                    key = key.strip()
                    value = value.strip()
                    if key == "accent":
                        accent = value
                    elif key == "background":
                        background = value
    except OSError:
        pass
    return make_palette(accent, background)


class VixenBrowser:
    def __init__(self):
        self.palette = read_settings()
        self.palette_key = self._palette_key()
        self.at_home = True
        self.loading = False
        self.fixing_entry = False
        self.css_provider = None
        self.write_home_file()

        self.ui_scale = 1.0
        self.content_width = BASE_WIDTH
        self._resize_guard = False
        self.win = Gtk.Window(title="Browser")
        self.win.set_default_size(720, 1214)
        self.win.set_decorated(False)
        self.win.set_name("vixen-window")
        self.win.connect("destroy", self.on_destroy)
        self.win.connect("size-allocate", self.on_size_allocate)

        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.win.add(root)
        # Full-window background plus a centred content column. On wide displays
        # the phone-width column is anchored in the centre; near-square displays
        # may span horizontally per ALLOW_HORIZONTAL_SPAN (no stretch ever).
        self.content = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        self.content.set_halign(Gtk.Align.CENTER)
        self.content.set_size_request(BASE_WIDTH, -1)
        root.pack_start(self.content, True, True, 0)

        toolbar = Gtk.EventBox()
        toolbar.set_name("vixen-toolbar")
        self.toolbar_col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        self.toolbar_col.set_border_width(8)
        toolbar.add(self.toolbar_col)
        self.content.pack_start(toolbar, False, False, 0)

        self.url_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8)
        self.toolbar_col.pack_start(self.url_row, False, False, 0)

        self.entry = Gtk.Entry()
        self.entry.set_placeholder_text("Search or enter address")
        self.entry.set_hexpand(True)
        self.entry.get_style_context().add_class("vixen-url")
        try:
            self.entry.set_input_purpose(Gtk.InputPurpose.URL)
        except Exception:
            pass
        self.entry.connect("activate", self.on_entry_activate)
        self.entry.connect("changed", self.on_entry_changed)
        self.entry.connect("focus-in-event", self.on_entry_focus)
        self.url_row.pack_start(self.entry, True, True, 0)

        self.go_btn = Gtk.Button(label="Go")
        self.go_btn.get_style_context().add_class("vixen-go")
        self.go_btn.set_size_request(92, 64)
        self.go_btn.set_can_focus(False)
        self.go_btn.connect("clicked", lambda *_args: self.navigate_current())
        self.url_row.pack_start(self.go_btn, False, False, 0)

        self.nav_row = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=8,
                               homogeneous=True)
        self.toolbar_col.pack_start(self.nav_row, False, False, 0)
        self.back_btn = self._nav_button("←", self.go_back)
        self.fwd_btn = self._nav_button("→", self.go_forward)
        self.reload_btn = self._nav_button("↻", self.reload_or_stop)
        self.home_btn = self._nav_button("⌂", self.show_home)
        self.nav_buttons = [self.back_btn, self.fwd_btn, self.reload_btn, self.home_btn]
        for btn in self.nav_buttons:
            self.nav_row.pack_start(btn, True, True, 0)

        self.view = WebKit2.WebView()
        self.view.set_hexpand(True)
        self.view.set_vexpand(True)
        self.view.connect("load-changed", self.on_load_changed)
        self.view.connect("load-failed", self.on_load_failed)
        self.view.connect("button-press-event", self.on_view_pointer)
        try:
            self.view.connect("touch-event", self.on_view_pointer)
        except Exception:
            pass
        self.drag_total_y = 0.0
        self.drag_total_x = 0.0
        self.scroll_pending_x = 0.0
        self.scroll_pending_y = 0.0
        self.scroll_scheduled = False
        self.scroll_in_flight = False
        self.drag_gesture = Gtk.GestureDrag.new(self.view)
        self.drag_gesture.set_propagation_phase(Gtk.PropagationPhase.CAPTURE)
        self.drag_gesture.connect("drag-begin", self.on_drag_begin)
        self.drag_gesture.connect("drag-update", self.on_drag_update)
        self.drag_gesture.connect("drag-end", self.on_drag_end)
        settings = self.view.get_settings()
        try:
            settings.set_enable_javascript(True)
            settings.set_enable_html5_local_storage(True)
            settings.set_enable_html5_database(True)
            settings.set_enable_smooth_scrolling(False)
            settings.set_enable_webgl(False)
            settings.set_user_agent(
                "Mozilla/5.0 (Linux; Android 13; Vixen YMP-A1) "
                "AppleWebKit/537.36 (KHTML, like Gecko) "
                "Chrome/120.0.0.0 Mobile Safari/537.36"
            )
        except Exception as exc:
            print("browser: settings warn:", exc, flush=True)
        try:
            settings.set_hardware_acceleration_policy(
                WebKit2.HardwareAccelerationPolicy.NEVER
                if DISABLE_GPU else WebKit2.HardwareAccelerationPolicy.ALWAYS
            )
        except Exception:
            pass
        for setting_name, setting_value in (
            ("enable_page_cache", True),
            ("enable_dns_prefetching", True),
            ("enable_hyperlink_auditing", False),
            ("enable_fullscreen", False),
            ("enable_media_stream", False),
            ("enable_webrtc", False),
            ("enable_offline_web_application_cache", False),
        ):
            try:
                getattr(settings, "set_" + setting_name)(setting_value)
            except Exception:
                pass
        try:
            self.view.set_zoom_level(WEB_ZOOM)
        except Exception as exc:
            print("browser: zoom warn:", exc, flush=True)
        self.content.pack_start(self.view, True, True, 0)

        self._css_scale = 1.0
        self.apply_css()
        self.update_nav()
        self.win.show_all()
        self.view.grab_focus()

        self.bus = None
        self.bus_name = None
        self.control = None
        if HAVE_DBUS and not DAEMON_MODE:
            try:
                bus = dbus.SessionBus()
                self.bus_name = dbus.service.BusName("org.vixen.App.browser", bus)
                self.bus = bus
                self.control = BrowserControl(self, bus)
            except Exception as exc:
                print("browser: D-Bus register failed:", exc, flush=True)

        GLib.timeout_add(1500, self.check_theme)
        self.show_home()

    def _nav_button(self, label, callback):
        btn = Gtk.Button(label=label)
        btn.get_style_context().add_class("vixen-nav")
        btn.set_size_request(72, 58)
        btn.set_can_focus(False)
        btn.connect("clicked", lambda *_args: callback())
        return btn

    def _palette_key(self):
        return tuple(sorted(self.palette.items()))

    def css(self):
        p = self.palette
        s = self.ui_scale
        def sz(v):
            return max(1, int(round(v * s)))
        return f"""
        #vixen-window {{
            background-color: {p['background']};
            color: {p['text']};
        }}
        #vixen-toolbar {{
            background-color: {p['surface']};
            border-bottom: 1px solid {p['border']};
        }}
        button.vixen-nav {{
            background-image: none;
            background-color: {p['surface_low']};
            color: {p['text']};
            border: 1px solid {p['border']};
            border-radius: {sz(4)}px;
            min-width: {sz(60)}px;
            min-height: {sz(54)}px;
            padding: 0;
            margin: 0;
            box-shadow: none;
            text-shadow: none;
            -gtk-icon-shadow: none;
            font-size: {sz(30)}px;
            font-weight: normal;
        }}
        button.vixen-nav:hover {{
            background-color: {p['surface_alt']};
        }}
        button.vixen-nav:active, button.vixen-nav:checked {{
            background-color: {p['surface_selected']};
            border-color: {p['accent']};
            color: {p['accent']};
        }}
        button.vixen-nav:disabled {{
            opacity: 0.35;
        }}
        button.vixen-go {{
            background-image: none;
            background-color: {p['accent']};
            color: {p['knob']};
            border: 1px solid {p['accent']};
            border-radius: {sz(4)}px;
            min-width: {sz(84)}px;
            min-height: {sz(60)}px;
            padding: 0 {sz(10)}px;
            margin: 0;
            box-shadow: none;
            text-shadow: none;
            -gtk-icon-shadow: none;
            font-size: {sz(26)}px;
            font-weight: bold;
        }}
        button.vixen-go:active {{
            background-color: {p['surface_selected']};
            color: {p['accent']};
        }}
        entry.vixen-url {{
            background-image: none;
            background-color: {p['background']};
            color: {p['text']};
            border: 1px solid {p['border']};
            border-radius: {sz(4)}px;
            min-height: {sz(60)}px;
            padding: 0 {sz(18)}px;
            font-size: {sz(28)}px;
            box-shadow: none;
            caret-color: {p['accent']};
        }}
        entry.vixen-url:focus {{
            border-color: {p['accent']};
        }}
        entry.vixen-url selection {{
            background-color: {p['accent']};
            color: {p['knob']};
        }}
        webkitwebview {{
            background-color: {p['background']};
        }}
        """

    def on_size_allocate(self, _widget, allocation):
        w = max(1, allocation.width)
        h = max(1, allocation.height)
        scale = max(0.01, min(w / BASE_WIDTH, h / BASE_HEIGHT))
        aspect = w / max(1.0, h + STATUS_BAR_HEIGHT * scale)
        near_square = NEAR_SQUARE_MIN <= aspect <= NEAR_SQUARE_MAX
        wider_than_base = (w / scale) > BASE_WIDTH + 0.5
        allow_span = (ALLOW_HORIZONTAL_SPAN and near_square and wider_than_base)
        logical_w = w / scale
        content_logical_w = logical_w if allow_span else min(logical_w, BASE_WIDTH)
        content_w = max(1, int(round(content_logical_w * scale)))
        changed = (abs(scale - self.ui_scale) > 0.01 or content_w != self.content_width)
        self.ui_scale = scale
        self.content_width = content_w
        self.content.set_size_request(content_w, -1)
        if abs(scale - getattr(self, "_css_scale", 1.0)) > 0.01:
            self._css_scale = scale
            self.toolbar_col.set_border_width(max(1, int(round(8 * scale))))
            self.toolbar_col.set_spacing(max(1, int(round(6 * scale))))
            self.url_row.set_spacing(max(1, int(round(8 * scale))))
            self.nav_row.set_spacing(max(1, int(round(8 * scale))))
            self.go_btn.set_size_request(max(1, int(round(92 * scale))),
                                         max(1, int(round(64 * scale))))
            for btn in self.nav_buttons:
                btn.set_size_request(max(1, int(round(72 * scale))),
                                     max(1, int(round(58 * scale))))
            try:
                self.view.set_zoom_level(WEB_ZOOM * scale)
            except Exception:
                pass
            self.apply_css()
        elif changed:
            self.content.queue_resize()
        return False

    def apply_css(self):
        screen = Gdk.Screen.get_default()
        if screen is None:
            return
        if self.css_provider is not None:
            Gtk.StyleContext.remove_provider_for_screen(screen, self.css_provider)
        provider = Gtk.CssProvider()
        provider.load_from_data(self.css().encode("utf-8"))
        Gtk.StyleContext.add_provider_for_screen(
            screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )
        self.css_provider = provider
        try:
            rgba = Gdk.RGBA()
            rgba.parse(self.palette["background"])
            self.view.set_background_color(rgba)
        except Exception:
            pass

    def check_theme(self):
        palette = read_settings()
        key = tuple(sorted(palette.items()))
        if key != self.palette_key:
            self.palette = palette
            self.palette_key = key
            self.apply_css()
            self.write_home_file()
            if self.at_home:
                self.view.reload()
        return True

    def home_html(self):
        p = self.palette
        return f"""<!DOCTYPE html>
<html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html, body {{ margin:0; height:100%; background:{p['background']}; color:{p['text']};
  font-family: sans-serif; }}
body {{ display:flex; align-items:center; justify-content:center; }}
.card {{ box-sizing:border-box; width:86%; max-width:560px; padding:28px;
  border:1px solid {p['border']}; border-radius:4px; background:{p['surface']}; }}
h1 {{ margin:0 0 14px; font-size:32px; font-weight:600; color:{p['text']}; }}
.accent {{ color:{p['accent']}; }}
p {{ margin:0; font-size:20px; line-height:1.5; color:{p['text_muted']}; }}
</style></head>
<body><div class="card">
<h1>Vixen <span class="accent">Browser</span></h1>
<p>Enter a website or search query in the address bar above.</p>
</div></body></html>"""

    def write_home_file(self):
        try:
            os.makedirs(os.path.dirname(HOME_PATH), exist_ok=True)
            with open(HOME_PATH, "w", encoding="utf-8") as fh:
                fh.write(self.home_html())
        except OSError as exc:
            print("browser: home write failed:", exc, flush=True)

    def show_home(self):
        self.at_home = True
        self.write_home_file()
        if not self.entry.has_focus():
            self.entry.set_text("")
        self.view.load_uri(HOME_URI)
        self.view.grab_focus()

    def on_destroy(self, *_args):
        Gtk.main_quit()

    def on_entry_focus(self, entry, _event):
        GLib.idle_add(lambda: (entry.select_region(0, -1), False)[1])
        return False

    def normalize_url(self, text):
        s = (text or "").strip()
        if not s:
            return None
        lower = s.lower()
        if lower.startswith(("http://", "https://", "file://", "about:", "data:", "ftp://")):
            return s
        is_ipv4 = re.match(r"^\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?$", s) is not None
        is_ipv6 = (":" in s and re.match(r"^\[?[0-9a-fA-F:]+\]?(?::\d+)?$", s) is not None)
        is_local = lower == "localhost" or lower.startswith("localhost:")
        if " " not in s and ("." in s or is_ipv4 or is_ipv6 or is_local):
            return "https://" + s
        return "https://lite.duckduckgo.com/lite/?q=" + urllib.parse.quote_plus(s)

    def on_entry_changed(self, entry):
        if self.fixing_entry:
            return
        text = entry.get_text()
        if "\u21b5" in text or "\n" in text or "\r" in text:
            cleaned = text.replace("\u21b5", "").replace("\n", "").replace("\r", "")
            self.fixing_entry = True
            entry.set_text(cleaned)
            entry.set_position(-1)
            self.fixing_entry = False
            self.navigate_current()

    def on_entry_activate(self, entry):
        self.navigate_current()

    def navigate_current(self):
        text = self.entry.get_text().replace("\u21b5", "").strip()
        url = self.normalize_url(text)
        if not url:
            return
        self.at_home = False
        self.fixing_entry = True
        self.entry.set_text(url)
        self.entry.set_position(-1)
        self.fixing_entry = False
        self.view.grab_focus()
        self.view.load_uri(url)

    def on_view_pointer(self, _widget, _event):
        self.view.grab_focus()
        return False

    def on_drag_begin(self, _gesture, _start_x, _start_y):
        self.drag_total_y = 0.0
        self.drag_total_x = 0.0
        self.scroll_pending_x = 0.0
        self.scroll_pending_y = 0.0

    def on_drag_update(self, _gesture, offset_x, offset_y):
        dy = offset_y - self.drag_total_y
        dx = offset_x - self.drag_total_x
        self.drag_total_y = offset_y
        self.drag_total_x = offset_x
        if abs(dy) < 0.01 and abs(dx) < 0.01:
            return
        self.scroll_pending_x += -dx
        self.scroll_pending_y += -dy
        if (abs(self.scroll_pending_x) >= 1.0
                or abs(self.scroll_pending_y) >= 1.0):
            self.schedule_scroll_flush()

    def schedule_scroll_flush(self):
        if self.scroll_scheduled or self.scroll_in_flight:
            return
        self.scroll_scheduled = True
        GLib.timeout_add(16, self.flush_scroll)

    def flush_scroll(self):
        self.scroll_scheduled = False
        if self.scroll_in_flight:
            return False
        px = int(round(self.scroll_pending_x))
        py = int(round(self.scroll_pending_y))
        if px == 0 and py == 0:
            return False
        self.scroll_pending_x -= px
        self.scroll_pending_y -= py
        self.scroll_in_flight = True
        try:
            self.view.run_javascript(
                "window.scrollBy(%d, %d);" % (px, py),
                None, self.on_scroll_js_done, None
            )
        except Exception:
            self.scroll_in_flight = False
        return False

    def on_scroll_js_done(self, view, result, _user_data):
        try:
            view.run_javascript_finish(result)
        except Exception:
            pass
        self.scroll_in_flight = False
        if (abs(self.scroll_pending_x) >= 1.0
                or abs(self.scroll_pending_y) >= 1.0):
            self.schedule_scroll_flush()

    def on_drag_end(self, _gesture, _offset_x, _offset_y):
        self.drag_total_y = 0.0
        self.drag_total_x = 0.0
        if (abs(self.scroll_pending_x) >= 1.0
                or abs(self.scroll_pending_y) >= 1.0):
            self.schedule_scroll_flush()

    def go_back(self):
        if self.view.can_go_back():
            self.view.go_back()
            return True
        return False

    def go_forward(self):
        if self.view.can_go_forward():
            self.view.go_forward()
            return True
        return False

    def reload_or_stop(self):
        if self.loading:
            self.view.stop_loading()
        elif not self.at_home:
            self.view.reload()
        else:
            self.show_home()

    def update_nav(self):
        self.back_btn.set_sensitive(self.view.can_go_back())
        self.fwd_btn.set_sensitive(self.view.can_go_forward())
        self.reload_btn.set_label("×" if self.loading else "↻")

    def on_load_changed(self, view, event):
        if event == WebKit2.LoadEvent.STARTED:
            self.loading = True
            self.update_nav()
        elif event == WebKit2.LoadEvent.COMMITTED:
            uri = view.get_uri() or ""
            if uri == HOME_URI:
                self.at_home = True
                if not self.entry.has_focus():
                    self.entry.set_text("")
            else:
                self.at_home = False
                if not self.entry.has_focus():
                    self.entry.set_text(uri)
            self.update_nav()
        elif event == WebKit2.LoadEvent.FINISHED:
            self.loading = False
            uri = view.get_uri() or ""
            if uri == HOME_URI:
                self.at_home = True
                if not self.entry.has_focus():
                    self.entry.set_text("")
            elif uri and not self.entry.has_focus():
                self.at_home = False
                self.entry.set_text(uri)
            self.update_nav()

    def on_load_failed(self, view, event, failing_uri, error):
        print("browser: load failed", failing_uri, error.message, flush=True)
        self.loading = False
        self.update_nav()
        return False


if HAVE_DBUS:
    class BrowserControl(dbus.service.Object):
        def __init__(self, app, bus):
            self.app = app
            super().__init__(bus, "/org/vixen/App")

        @dbus.service.method("org.vixen.App", in_signature="", out_signature="i")
        def BackMode(self):
            return 1 if self.app.view.can_go_back() else 0

        @dbus.service.method("org.vixen.App", in_signature="", out_signature="b")
        def CanGoBack(self):
            return bool(self.app.view.can_go_back())

        @dbus.service.method("org.vixen.App", in_signature="", out_signature="b")
        def GoBack(self):
            if not self.app.view.can_go_back():
                return False
            GLib.idle_add(self._go_back)
            return True

        def _go_back(self):
            self.app.go_back()
            return False

        @dbus.service.method("org.vixen.App", in_signature="", out_signature="b")
        def CloseApp(self):
            return False


def main():
    app = VixenBrowser()
    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
