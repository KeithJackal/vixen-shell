/* SPDX-License-Identifier: MIT */
#pragma once

/*
 * VixenSystem — Qt/QML backend for the Vixen shell.
 *
 * Owns system polling (battery, PipeWire volume, ACCDET headphones, WiFi/BT,
 * backlight), app process lifecycle and the generic org.vixen.App D-Bus control
 * protocol, hardware key handling (volume/media/power), and power/idle state.
 *
 * Exposed to QML as the context property `VixenSystem`. The shell is designed
 * to run both on the Meizu/YMP-A1 target (MTK backlight, ACCDET, BlueZ,
 * NetworkManager, WirePlumber, libhybris/Mali app environment) and on generic
 * Linux systems where unavailable hardware/tools degrade to neutral values.
 *
 * Paths and environment adaptation are centralised in vixen-paths.h; hardware
 * sysfs lookups prefer the YMP-A1 nodes and fall back to standard Linux
 * backlight/power-supply interfaces when present.
 *
 * See docs/ARCHITECTURE.md and docs/APPS.md for the higher-level model.
 */

#include <QObject>
#include <QHash>
#include <QStringList>
#include <QVariantList>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVariant>
#include "vixen-theme.h"
#include "vixen-paths.h"

class QDBusVirtualObject;
class QFileSystemWatcher;

struct VixenHostApp
{
    QString appId;
    QString desktopId;
    QString title;
    QString description;
    QString iconSource;
    QString desktopFile;
    QString program;
    QStringList arguments;
    bool mobile = false;
    bool gtk = false;
};

class VixenSystem : public QObject
{
    Q_OBJECT
    // Polled system state + app/power state, bound by shell.qml.
    Q_PROPERTY(int batteryPercent READ batteryPercent NOTIFY batteryChanged)
    Q_PROPERTY(QString batteryStatus READ batteryStatus NOTIFY batteryChanged)
    Q_PROPERTY(int volumePercent READ volumePercent NOTIFY volumeChanged)
    Q_PROPERTY(bool muted READ muted NOTIFY volumeChanged)
    Q_PROPERTY(bool headphonesConnected READ headphonesConnected NOTIFY audioRouteChanged)
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled NOTIFY wirelessChanged)
    Q_PROPERTY(bool bluetoothEnabled READ bluetoothEnabled NOTIFY wirelessChanged)
    Q_PROPERTY(bool usbDataEnabled READ usbDataEnabled NOTIFY usbDataChanged)
    Q_PROPERTY(QString powerSource READ powerSource NOTIFY batteryChanged)
    Q_PROPERTY(int brightnessPercent READ brightnessPercent NOTIFY brightnessChanged)
    Q_PROPERTY(int screenBrightnessPercent READ screenBrightnessPercent NOTIFY screenBrightnessChanged)
    Q_PROPERTY(QString hostname READ hostname CONSTANT)
    Q_PROPERTY(QString buildVersion READ buildVersion CONSTANT)
    // Underlying OS brand from /etc/os-release NAME (fallback PRETTY_NAME /
    // QSysInfo); the shell displays this in "Powered by ..." and must not
    // hardcode its own name over the OS brand.
    Q_PROPERTY(QString osBrandName READ osBrandName CONSTANT)
    // Resolved runtime asset directory (shell.qml, icons, wallpapers, apps)
    // and its file:// URL form for QML Image sources. See vixen-paths.h.
    Q_PROPERTY(QString dataDir READ dataDir CONSTANT)
    Q_PROPERTY(QString dataDirUrl READ dataDirUrl CONSTANT)
    Q_PROPERTY(bool appRunning READ appRunning NOTIFY appStateChanged)
    Q_PROPERTY(QString currentAppId READ currentAppId NOTIFY appStateChanged)
    Q_PROPERTY(bool screenOn READ screenOn NOTIFY screenOnChanged)
    Q_PROPERTY(int idleTimeoutSeconds READ idleTimeoutSeconds WRITE setIdleTimeoutSeconds NOTIFY idleTimeoutSecondsChanged)
    // Home / All Apps screen layout and launcher debug state.
    Q_PROPERTY(int homeShortcutCount READ homeShortcutCount NOTIFY homeLayoutChanged)
    Q_PROPERTY(QStringList pinnedAppIds READ pinnedAppIds NOTIFY homeLayoutChanged)
    Q_PROPERTY(bool dummyAppsEnabled READ dummyAppsEnabled NOTIFY debugChanged)
    Q_PROPERTY(bool appsScreenDisabled READ appsScreenDisabled NOTIFY debugChanged)
    Q_PROPERTY(QVariantList hostApps READ hostApps NOTIFY hostAppsChanged)
    Q_PROPERTY(QStringList addedHostAppIds READ addedHostAppIds NOTIFY hostAppsChanged)
    Q_PROPERTY(QString accentName READ accentName NOTIFY themeChanged)
    Q_PROPERTY(QString accentColor READ accentColor NOTIFY themeChanged)
    Q_PROPERTY(QString backgroundColor READ backgroundColor NOTIFY themeChanged)
    Q_PROPERTY(bool isLight READ isLight NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceColor READ surfaceColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceAltColor READ surfaceAltColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceSelectedColor READ surfaceSelectedColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceOffColor READ surfaceOffColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceLowColor READ surfaceLowColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderColor READ borderColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderStrongColor READ borderStrongColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderHighlightColor READ borderHighlightColor NOTIFY themeChanged)
    Q_PROPERTY(QString textPrimaryColor READ textPrimaryColor NOTIFY themeChanged)
    Q_PROPERTY(QString textSecondaryColor READ textSecondaryColor NOTIFY themeChanged)
    Q_PROPERTY(QString textMutedColor READ textMutedColor NOTIFY themeChanged)
    Q_PROPERTY(QString textFaintColor READ textFaintColor NOTIFY themeChanged)
    Q_PROPERTY(QString knobColor READ knobColor NOTIFY themeChanged)
    Q_PROPERTY(QString wallpaper READ wallpaper NOTIFY themeChanged)
    Q_PROPERTY(QString wallpaperSource READ wallpaperSource NOTIFY themeChanged)
    Q_PROPERTY(bool wallpaperLight READ wallpaperLight NOTIFY themeChanged)
    Q_PROPERTY(bool nowPlayingVisible READ nowPlayingVisible NOTIFY nowPlayingChanged)
    Q_PROPERTY(QString nowPlayingTitle READ nowPlayingTitle NOTIFY nowPlayingChanged)
    Q_PROPERTY(QString nowPlayingAlbum READ nowPlayingAlbum NOTIFY nowPlayingChanged)
    Q_PROPERTY(bool bootLogs READ bootLogs NOTIFY bootLogsChanged)
    Q_PROPERTY(bool statusBarBatteryPercentage READ statusBarBatteryPercentage NOTIFY statusBarSettingsChanged)
    Q_PROPERTY(bool statusBarVolumeIndicator READ statusBarVolumeIndicator NOTIFY statusBarSettingsChanged)

public:
    explicit VixenSystem(QObject *parent = nullptr);
    ~VixenSystem() override;

    int batteryPercent() const { return m_batteryPercent; }
    QString batteryStatus() const { return m_batteryStatus; }
    int volumePercent() const { return m_volumePercent; }
    bool muted() const { return m_muted; }
    bool headphonesConnected() const { return m_headphonesConnected; }
    bool wifiEnabled() const { return m_wifiEnabled; }
    bool bluetoothEnabled() const { return m_bluetoothEnabled; }
    bool usbDataEnabled() const { return m_usbDataEnabled; }
    QString powerSource() const { return m_powerSource; }
    int brightnessPercent() const { return m_brightnessPercent; }
    int screenBrightnessPercent() const { return m_screenBrightnessPercent; }
    QString hostname() const { return m_hostname; }
    QString buildVersion() const { return m_buildVersion; }
    QString osBrandName() const { return m_osBrandName; }
    QString dataDir() const { return VixenPaths::dataDir(); }
    QString dataDirUrl() const { return VixenPaths::dataDirUrl(); }
    bool appRunning() const;
    QString currentAppId() const { return m_currentAppId; }
    bool screenOn() const { return m_screenOn; }
    int idleTimeoutSeconds() const { return m_idleTimeoutSeconds; }
    QString accentName() const { return m_theme.accentName; }
    QString accentColor() const { return m_theme.accentColor; }
    QString backgroundColor() const { return m_theme.backgroundColor; }
    bool isLight() const { return m_theme.light; }
    QString surfaceColor() const { return m_theme.surfaceColor; }
    QString surfaceAltColor() const { return m_theme.surfaceAltColor; }
    QString surfaceSelectedColor() const { return m_theme.surfaceSelectedColor; }
    QString surfaceOffColor() const { return m_theme.surfaceOffColor; }
    QString surfaceLowColor() const { return m_theme.surfaceLowColor; }
    QString borderColor() const { return m_theme.borderColor; }
    QString borderStrongColor() const { return m_theme.borderStrongColor; }
    QString borderHighlightColor() const { return m_theme.borderHighlightColor; }
    QString textPrimaryColor() const { return m_theme.textPrimaryColor; }
    QString textSecondaryColor() const { return m_theme.textSecondaryColor; }
    QString textMutedColor() const { return m_theme.textMutedColor; }
    QString textFaintColor() const { return m_theme.textFaintColor; }
    QString knobColor() const { return m_theme.knobColor; }
    QString wallpaper() const { return m_wallpaper; }
    QString wallpaperSource() const { return m_wallpaperSource; }
    bool wallpaperLight() const { return m_wallpaperLight; }
    bool nowPlayingVisible() const { return m_nowPlayingVisible; }
    QString nowPlayingTitle() const { return m_nowPlayingTitle; }
    QString nowPlayingAlbum() const { return m_nowPlayingAlbum; }
    bool bootLogs() const { return m_bootLogs; }
    bool statusBarBatteryPercentage() const { return m_statusBarBatteryPercentage; }
    bool statusBarVolumeIndicator() const { return m_statusBarVolumeIndicator; }
    int homeShortcutCount() const { return m_homeShortcutCount; }
    QStringList pinnedAppIds() const { return m_pinnedAppIds; }
    bool dummyAppsEnabled() const { return m_dummyAppsEnabled; }
    bool appsScreenDisabled() const { return m_appsScreenDisabled; }
    QVariantList hostApps() const { return m_hostAppsVariant; }
    QStringList addedHostAppIds() const { return m_addedHostAppIds; }
    void setIdleTimeoutSeconds(int seconds);
    void refreshDebugState();
    void reloadHomeLayout();
    void refreshHostApps();
    void reloadAddedHostApps();
    void reloadStatusBarSettings();
    QString hostAppsJson();

    // --- System polling / controls callable from QML ---------------------
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void volumeUp();
    Q_INVOKABLE void volumeDown();
    Q_INVOKABLE void toggleMute();
    Q_INVOKABLE void toggleWifi();
    Q_INVOKABLE void toggleBluetooth();
    Q_INVOKABLE void toggleUsbData();
    Q_INVOKABLE void setBrightness(int percent);
    Q_INVOKABLE bool isAppPinned(const QString &appId) const;
    Q_INVOKABLE void togglePinnedApp(const QString &appId);
    Q_INVOKABLE void setPinnedAppOrder(const QStringList &appIds);
    Q_INVOKABLE bool addHostApp(const QString &appId);
    Q_INVOKABLE bool removeHostApp(const QString &appId);
    Q_INVOKABLE void rescanHostApps();
    // Media hardware keys -> first org.mpris.MediaPlayer2.* service.
    Q_INVOKABLE void mediaPrevious();
    Q_INVOKABLE void mediaPlayPause();
    Q_INVOKABLE void mediaNext();

    // --- Foreground app lifecycle (org.vixen.App.<id> protocol) -----------
    // commandLine may contain "/opt/vixen-qt/..." paths; launchApp() rewrites
    // that prefix to the resolved dataDir so standalone installs work too.
    Q_INVOKABLE bool launchApp(const QString &id, const QString &commandLine);
    void playMusicFolder(const QString &folder);
    Q_INVOKABLE void stopApp();
    Q_INVOKABLE void exitApp();
    Q_INVOKABLE int appBackMode();
    Q_INVOKABLE bool appCanGoBack();
    Q_INVOKABLE bool appGoBack();

    // --- Screen, power and boot handshake --------------------------------
    Q_INVOKABLE void screenOff();
    Q_INVOKABLE void screenWake();
    Q_INVOKABLE void toggleScreen();
    Q_INVOKABLE void reboot();
    Q_INVOKABLE void powerOff();
    Q_INVOKABLE void notifyFirstFrame();
    Q_INVOKABLE void notifyBootComplete();

    // Raw Qt key events from eglfs/libinput: volume/media/power keys, plus
    // touch/key activity resets the idle timer.
    bool eventFilter(QObject *watched, QEvent *event) override;

signals:
    void batteryChanged();
    void volumeChanged();
    void audioRouteChanged();
    void wirelessChanged();
    void usbDataChanged();
    void brightnessChanged();
    void screenBrightnessChanged();
    void volumeKey();
    void mediaKey(const QString &action);
    void appStateChanged();
    void appFinished(const QString &id, int exitCode);
    void appSwitchRequested(const QString &id, const QString &title);
    void appSwitchFailed(const QString &message);
    void powerKey();
    void powerLongPressed();
    void idleTimeout();
    void screenOnChanged();
    void idleTimeoutSecondsChanged();
    void themeChanged();
    void nowPlayingChanged();
    void bootLogsChanged();
    void statusBarSettingsChanged();
    void homeLayoutChanged();
    void hostAppsChanged();
    void debugChanged();
    void firstFrameRendered();

private:
    // Device pollers (2 s refresh; headphones 500 ms; wireless 5 s).
    void pollBattery();
    void pollVolume();
    void pollHeadphones();
    void pollWireless();
    void pollUsbData();
    void startWirelessBluetoothProbe(bool wifi);
    void finishWirelessProbe(bool wifi, bool bluetooth);
    bool networkManagerWirelessEnabled(bool *ok) const;
    void pollBrightness();
    // Media hardware buttons -> first org.mpris.MediaPlayer2.* service.
    void sendMprisCommand(const QString &method);
    // Generic per-app D-Bus control: org.vixen.App.<id> at /org/vixen/App.
    bool callAppControl(const QString &id, const QString &method, QVariant *result = nullptr);
    void sendAppControl(const QString &id, const QString &method);
    void sendAppControlArg(const QString &id, const QString &method, const QVariant &arg);
    bool startAppProcess(const QString &id, const QString &program, const QStringList &args,
                         bool hostApp = false);
    bool launchHostApp(const QString &appId);
    void onAppFinished(int exitCode, QProcess::ExitStatus exitStatus);
    void setVolumeStep(const QString &step);
    // Power/session helpers.
    void restartIdleTimer();
    void dimBeforeSleep();
    void restoreBrightnessFromDim();
    void applySavedBrightness();
    void syncBacklightInterfaces();
    void applySavedWirelessStates();
    void applyWirelessPreference(bool wifi, bool want, quint64 generation, int attempt);
    void saveWirelessPreference(const QString &key, bool value);
    void fadeBacklightTo(int targetRaw, int durationMs);
    void refreshNowPlaying();
    void setNowPlaying(bool visible, const QString &title, const QString &album);
    void loadTheme();
    void loadBootLogs();
    void writeBacklightRaw(int raw);
    static QString findAccdetEvent();
    static QString readTextFile(const QString &path);

    int m_batteryPercent = -1;
    QString m_batteryStatus;
    int m_volumePercent = 0;
    bool m_muted = false;
    bool m_headphonesConnected = false;
    bool m_wifiEnabled = false;
    bool m_bluetoothEnabled = false;
    bool m_usbDataEnabled = false;
    bool m_volumePollInFlight = false;
    bool m_wirelessPollInFlight = false;
    QString m_powerSource = QStringLiteral("Battery");
    int m_brightnessPercent = 0;
    int m_screenBrightnessPercent = 0;
    int m_refreshTick = 0;
    QString m_hostname;
    QString m_buildVersion;
    QString m_osBrandName;
    QString m_accdetPath;
    int m_accdetFd = -1;
    QProcess *m_appProcess = nullptr;
    QHash<QString, QProcess *> m_backgroundApps;
    QString m_currentAppId;
    QTimer m_timer;
    QTimer m_headphoneTimer;
    QTimer m_wirelessTimer;
    QTimer m_powerLongTimer;
    QTimer m_idleTimer;
    QTimer m_dimTimer;
    bool m_powerKeyDown = false;
    bool m_powerLongFired = false;
    bool m_screenOn = true;
    int m_idleTimeoutSeconds = 60;
    int m_backlightRawBeforeOff = -1;
    int m_brightnessRawBeforeDim = -1;
    bool m_dimmed = false;
    QTimer *m_backlightAnimTimer = nullptr;
    int m_backlightAnimStart = 0;
    int m_backlightAnimTarget = 0;
    int m_backlightAnimElapsed = 0;
    int m_backlightAnimDuration = 200;
    class QSettings *m_settings = nullptr;
    QDBusVirtualObject *m_shellControl = nullptr;
    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
    QFileSystemWatcher *m_debugWatcher = nullptr;
    bool m_debugForceMaxBrightness = false;
    bool m_nowPlayingVisible = false;
    QString m_nowPlayingTitle;
    QString m_nowPlayingAlbum;
    bool m_nowPlayingInFlight = false;
    bool m_mprisServicePresent = true;
    QTimer *m_nowPlayingTimer = nullptr;
    class QDBusServiceWatcher *m_mprisWatcher = nullptr;
    VixenTheme m_theme;
    QString m_wallpaper = QStringLiteral("none");
    QString m_wallpaperSource;
    bool m_wallpaperLight = false;
    bool m_bootLogs = false;
    bool m_statusBarBatteryPercentage = true;
    bool m_statusBarVolumeIndicator = true;
    int m_homeShortcutCount = 6;
    QStringList m_pinnedAppIds;
    bool m_dummyAppsEnabled = false;
    bool m_appsScreenDisabled = false;
    QHash<QString, VixenHostApp> m_hostApps;
    QVariantList m_hostAppsVariant;
    QStringList m_addedHostAppIds;
    bool m_hostAppsScanned = false;
    class QThread *m_hostScanThread = nullptr;
    bool m_firstFrameNotified = false;
    bool m_bootComplete = false;
    quint64 m_wirelessApplyGeneration = 0;
};
