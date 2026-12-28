/* SPDX-License-Identifier: MIT */
#pragma once

#include <QObject>
#include <QHash>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include "vixen-theme.h"
#include "vixen-paths.h"

class QFileSystemWatcher;
class QImage;
class QSettings;
class QTimer;
class QDBusVirtualObject;
class QDBusError;

/*
 * SettingsBackend — Qt/QML backend for the Settings app.
 *
 * Controls existing hardware/software through the shell's org.vixen.Shell
 * D-Bus service (single owner for brightness, idle timeout and radios), polls
 * battery/display/radio state for display, persists theme choices in
 * QSettings Vixen/vixen-settings, and manages WiFi (NetworkManager) and
 * Bluetooth (BlueZ over the system bus) connections.
 */
class SettingsBackend : public QObject
{
    Q_OBJECT
    // Resolved shell data prefix as file:// URL for QML asset lookups.
    Q_PROPERTY(QString dataDirUrl READ dataDirUrl CONSTANT)
    Q_PROPERTY(bool wifiAvailable READ wifiAvailable NOTIFY wirelessChanged)
    Q_PROPERTY(bool wifiEnabled READ wifiEnabled NOTIFY wirelessChanged)
    Q_PROPERTY(bool bluetoothAvailable READ bluetoothAvailable NOTIFY wirelessChanged)
    Q_PROPERTY(bool bluetoothEnabled READ bluetoothEnabled NOTIFY wirelessChanged)
    Q_PROPERTY(QVariantList wifiNetworks READ wifiNetworks NOTIFY wifiNetworksChanged)
    Q_PROPERTY(QString wifiConnectedSsid READ wifiConnectedSsid NOTIFY wifiNetworksChanged)
    Q_PROPERTY(bool wifiConnected READ wifiConnected NOTIFY wifiNetworksChanged)
    Q_PROPERTY(bool wifiScanning READ wifiScanning NOTIFY wifiScanningChanged)
    Q_PROPERTY(bool wifiBusy READ wifiBusy NOTIFY wifiBusyChanged)
    Q_PROPERTY(QVariantList bluetoothDevices READ bluetoothDevices NOTIFY bluetoothDevicesChanged)
    Q_PROPERTY(bool bluetoothScanning READ bluetoothScanning NOTIFY bluetoothScanningChanged)
    Q_PROPERTY(bool bluetoothBusy READ bluetoothBusy NOTIFY bluetoothBusyChanged)
    Q_PROPERTY(QString bluetoothAdapterAddress READ bluetoothAdapterAddress NOTIFY bluetoothDevicesChanged)
    Q_PROPERTY(QString bluetoothAdapterName READ bluetoothAdapterName NOTIFY bluetoothDevicesChanged)
    Q_PROPERTY(int brightness READ brightness NOTIFY brightnessChanged)
    Q_PROPERTY(int idleTimeoutSeconds READ idleTimeoutSeconds NOTIFY idleTimeoutChanged)
    Q_PROPERTY(int homeShortcutCount READ homeShortcutCount NOTIFY homeLayoutChanged)
    Q_PROPERTY(bool statusBarBatteryPercentage READ statusBarBatteryPercentage NOTIFY statusBarSettingsChanged)
    Q_PROPERTY(bool statusBarVolumeIndicator READ statusBarVolumeIndicator NOTIFY statusBarSettingsChanged)
    Q_PROPERTY(QVariantList hostApps READ hostApps NOTIFY hostAppsChanged)
    Q_PROPERTY(int batteryPercent READ batteryPercent NOTIFY batteryChanged)
    Q_PROPERTY(QString batteryStatus READ batteryStatus NOTIFY batteryChanged)
    Q_PROPERTY(QString powerSource READ powerSource NOTIFY batteryChanged)
    Q_PROPERTY(QString batteryHealth READ batteryHealth NOTIFY batteryChanged)
    Q_PROPERTY(QString batteryTechnology READ batteryTechnology NOTIFY batteryChanged)
    Q_PROPERTY(double batteryTempC READ batteryTempC NOTIFY batteryChanged)
    Q_PROPERTY(double batteryVoltageV READ batteryVoltageV NOTIFY batteryChanged)
    Q_PROPERTY(double batteryCurrentMa READ batteryCurrentMa NOTIFY batteryChanged)
    Q_PROPERTY(QString accent READ accent NOTIFY themeChanged)
    Q_PROPERTY(QString accentColor READ accentColor NOTIFY themeChanged)
    Q_PROPERTY(QString background READ background NOTIFY themeChanged)
    Q_PROPERTY(QString backgroundColor READ backgroundColor NOTIFY themeChanged)
    Q_PROPERTY(QString accentBackgroundColor READ accentBackgroundColor NOTIFY themeChanged)
    Q_PROPERTY(QString lightBackgroundColor READ lightBackgroundColor NOTIFY themeChanged)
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
    Q_PROPERTY(bool wallpaperIsCustom READ wallpaperIsCustom NOTIFY themeChanged)
    Q_PROPERTY(QString wallpaperBrowserPath READ wallpaperBrowserPath NOTIFY wallpaperBrowserChanged)
    Q_PROPERTY(QString wallpaperBrowserParent READ wallpaperBrowserParent NOTIFY wallpaperBrowserChanged)
    Q_PROPERTY(QVariantList wallpaperBrowserEntries READ wallpaperBrowserEntries NOTIFY wallpaperBrowserChanged)
    Q_PROPERTY(bool wallpaperCropActive READ wallpaperCropActive NOTIFY wallpaperCropChanged)
    Q_PROPERTY(QString wallpaperCropPreview READ wallpaperCropPreview NOTIFY wallpaperCropChanged)
    Q_PROPERTY(int wallpaperCropWidth READ wallpaperCropWidth NOTIFY wallpaperCropChanged)
    Q_PROPERTY(int wallpaperCropHeight READ wallpaperCropHeight NOTIFY wallpaperCropChanged)
    Q_PROPERTY(QVariantList savedWallpapers READ savedWallpapers NOTIFY savedWallpapersChanged)
    Q_PROPERTY(QString notice READ notice NOTIFY noticeChanged)
    Q_PROPERTY(bool debugSmallCores READ debugSmallCores NOTIFY debugChanged)
    Q_PROPERTY(bool debugForceMaxBrightness READ debugForceMaxBrightness NOTIFY debugChanged)
    Q_PROPERTY(bool debugForceMaxClock READ debugForceMaxClock NOTIFY debugChanged)
    Q_PROPERTY(bool debugUsbDataDisabled READ debugUsbDataDisabled NOTIFY debugChanged)
    Q_PROPERTY(bool debugUsbChargingDisabled READ debugUsbChargingDisabled NOTIFY debugChanged)
    Q_PROPERTY(bool debugBootLogs READ debugBootLogs NOTIFY debugChanged)
    Q_PROPERTY(bool debugUsbNetworkingDisabled READ debugUsbNetworkingDisabled NOTIFY debugChanged)
    Q_PROPERTY(bool debugDisableGpuAcceleration READ debugDisableGpuAcceleration NOTIFY debugChanged)
    Q_PROPERTY(bool debugDummyApps READ debugDummyApps NOTIFY debugChanged)
    Q_PROPERTY(bool debugDisableAppsScreen READ debugDisableAppsScreen NOTIFY debugChanged)
    Q_PROPERTY(QString aboutOsName READ aboutOsName CONSTANT)
    Q_PROPERTY(QString aboutOsVersion READ aboutOsVersion CONSTANT)
    Q_PROPERTY(QString aboutShellName READ aboutShellName CONSTANT)
    Q_PROPERTY(QString aboutShellVersion READ aboutShellVersion CONSTANT)
    Q_PROPERTY(QString aboutResolution READ aboutResolution CONSTANT)
    Q_PROPERTY(QString aboutRefreshRate READ aboutRefreshRate CONSTANT)
    Q_PROPERTY(QString aboutInternalStorage READ aboutInternalStorage CONSTANT)
    Q_PROPERTY(QString aboutExternalStorage READ aboutExternalStorage CONSTANT)
    Q_PROPERTY(QString aboutCpu READ aboutCpu CONSTANT)
    Q_PROPERTY(QString aboutGpu READ aboutGpu CONSTANT)

public:
    explicit SettingsBackend(QObject *parent = nullptr);
    ~SettingsBackend() override;

    QString dataDirUrl() const { return VixenPaths::dataDirUrl(); }
    bool wifiAvailable() const { return m_wifiAvailable; }
    bool wifiEnabled() const { return m_wifiEnabled; }
    bool bluetoothAvailable() const { return m_bluetoothAvailable; }
    bool bluetoothEnabled() const { return m_bluetoothEnabled; }
    QVariantList wifiNetworks() const { return m_wifiNetworks; }
    QString wifiConnectedSsid() const { return m_wifiConnectedSsid; }
    bool wifiConnected() const { return m_wifiConnected; }
    bool wifiScanning() const { return m_wifiScanning; }
    bool wifiBusy() const { return m_wifiBusy; }
    QVariantList bluetoothDevices() const { return m_bluetoothDevices; }
    bool bluetoothScanning() const { return m_bluetoothScanning; }
    bool bluetoothBusy() const { return m_bluetoothBusy; }
    QString bluetoothAdapterAddress() const { return m_bluetoothAdapterAddress; }
    QString bluetoothAdapterName() const { return m_bluetoothAdapterName; }
    int brightness() const { return m_brightness; }
    int idleTimeoutSeconds() const { return m_idleTimeoutSeconds; }
    int homeShortcutCount() const { return m_homeShortcutCount; }
    bool statusBarBatteryPercentage() const { return m_statusBarBatteryPercentage; }
    bool statusBarVolumeIndicator() const { return m_statusBarVolumeIndicator; }
    QVariantList hostApps() const { return m_hostApps; }
    int batteryPercent() const { return m_batteryPercent; }
    QString batteryStatus() const { return m_batteryStatus; }
    QString powerSource() const { return m_powerSource; }
    QString batteryHealth() const { return m_batteryHealth; }
    QString batteryTechnology() const { return m_batteryTechnology; }
    double batteryTempC() const { return m_batteryTempC; }
    double batteryVoltageV() const { return m_batteryVoltageV; }
    double batteryCurrentMa() const { return m_batteryCurrentMa; }
    QString accent() const { return m_theme.accentName; }
    QString accentColor() const { return m_theme.accentColor; }
    QString background() const { return m_theme.backgroundName; }
    QString backgroundColor() const { return m_theme.backgroundColor; }
    QString accentBackgroundColor() const { return m_accentBackgroundColor; }
    QString lightBackgroundColor() const { return m_lightBackgroundColor; }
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
    bool wallpaperIsCustom() const { return m_wallpaper.startsWith(QLatin1Char('/')); }
    QString wallpaperBrowserPath() const { return m_wallpaperBrowserPath; }
    QString wallpaperBrowserParent() const { return m_wallpaperBrowserParent; }
    QVariantList wallpaperBrowserEntries() const { return m_wallpaperBrowserEntries; }
    bool wallpaperCropActive() const { return m_wallpaperCropActive; }
    QString wallpaperCropPreview() const { return m_wallpaperCropPreview; }
    int wallpaperCropWidth() const { return m_wallpaperCropWidth; }
    int wallpaperCropHeight() const { return m_wallpaperCropHeight; }
    QVariantList savedWallpapers() const { return m_savedWallpapers; }
    QString notice() const { return m_notice; }
    bool debugSmallCores() const { return m_debugSmallCores; }
    bool debugForceMaxBrightness() const { return m_debugForceMaxBrightness; }
    bool debugForceMaxClock() const { return m_debugForceMaxClock; }
    bool debugUsbDataDisabled() const { return m_debugUsbDataDisabled; }
    bool debugUsbChargingDisabled() const { return m_debugUsbChargingDisabled; }
    bool debugBootLogs() const { return m_debugBootLogs; }
    bool debugUsbNetworkingDisabled() const { return m_debugUsbNetworkingDisabled; }
    bool debugDisableGpuAcceleration() const { return m_debugDisableGpuAcceleration; }
    bool debugDummyApps() const { return m_debugDummyApps; }
    bool debugDisableAppsScreen() const { return m_debugDisableAppsScreen; }
    QString aboutOsName() const { return m_aboutOsName; }
    QString aboutOsVersion() const { return m_aboutOsVersion; }
    QString aboutShellName() const { return m_aboutShellName; }
    QString aboutShellVersion() const { return m_aboutShellVersion; }
    QString aboutResolution() const { return m_aboutResolution; }
    QString aboutRefreshRate() const { return m_aboutRefreshRate; }
    QString aboutInternalStorage() const { return m_aboutInternalStorage; }
    QString aboutExternalStorage() const { return m_aboutExternalStorage; }
    QString aboutCpu() const { return m_aboutCpu; }
    QString aboutGpu() const { return m_aboutGpu; }

    Q_INVOKABLE void setBrightness(int percent);
    Q_INVOKABLE void setIdleTimeout(int seconds);
    Q_INVOKABLE void setHomeShortcutCount(int count);
    Q_INVOKABLE void resetHomeLayout();
    Q_INVOKABLE void setStatusBarBatteryPercentage(bool enabled);
    Q_INVOKABLE void setStatusBarVolumeIndicator(bool enabled);
    Q_INVOKABLE void showManageAppsPlaceholder();
    Q_INVOKABLE void showInstallAppsPlaceholder();
    Q_INVOKABLE void refreshHostApps();
    Q_INVOKABLE void addHostApp(const QString &appId);
    Q_INVOKABLE void removeHostApp(const QString &appId);
    Q_INVOKABLE void setWifiEnabled(bool enabled);
    Q_INVOKABLE void setBluetoothEnabled(bool enabled);
    Q_INVOKABLE void scanWifi();
    Q_INVOKABLE void connectWifi(const QString &ssid, const QString &password);
    Q_INVOKABLE void disconnectWifi();
    Q_INVOKABLE void forgetWifi(const QString &ssid);
    Q_INVOKABLE void scanBluetooth();
    Q_INVOKABLE void stopBluetoothScan();
    Q_INVOKABLE void connectBluetooth(const QString &address);
    Q_INVOKABLE void disconnectBluetooth(const QString &address);
    Q_INVOKABLE void forgetBluetooth(const QString &address);
    Q_INVOKABLE void setAccent(const QString &name);
    Q_INVOKABLE void setBackground(const QString &name);
    Q_INVOKABLE void applyTheme(const QString &accent, const QString &background);
    Q_INVOKABLE void setWallpaper(const QString &value);
    Q_INVOKABLE void applyWallpaper(const QString &value);
    Q_INVOKABLE void browseWallpaper(const QString &path);
    Q_INVOKABLE bool startWallpaperCrop(const QString &path);
    Q_INVOKABLE void cancelWallpaperCrop();
    Q_INVOKABLE bool applyWallpaperCrop(qreal x, qreal y, qreal w, qreal h);
    Q_INVOKABLE void refresh();
    Q_INVOKABLE void clearNotice();
    Q_INVOKABLE void setDebugSmallCores(bool enabled);
    Q_INVOKABLE void setDebugForceMaxBrightness(bool enabled);
    Q_INVOKABLE void setDebugForceMaxClock(bool enabled);
    Q_INVOKABLE void setDebugUsbMode(const QString &mode);
    Q_INVOKABLE void setDebugBootLogs(bool enabled);
    Q_INVOKABLE void setDebugUsbNetworkingDisabled(bool disabled);
    Q_INVOKABLE void setDebugDisableGpuAcceleration(bool enabled);
    Q_INVOKABLE void setDebugDummyApps(bool enabled);
    Q_INVOKABLE void setDebugDisableAppsScreen(bool enabled);
    Q_INVOKABLE void debugExitToXfce();
    Q_INVOKABLE void debugRestoreDefaultDesktop();
    Q_INVOKABLE void debugSoftReboot();
    Q_INVOKABLE void debugReboot();
    Q_INVOKABLE void setDebugPageOpen(bool open);
    int backMode() const;
    bool canGoBack() const;
    bool goBack();

signals:
    void wirelessChanged();
    void wifiNetworksChanged();
    void wifiScanningChanged();
    void wifiBusyChanged();
    void bluetoothDevicesChanged();
    void bluetoothScanningChanged();
    void bluetoothBusyChanged();
    void brightnessChanged();
    void idleTimeoutChanged();
    void homeLayoutChanged();
    void statusBarSettingsChanged();
    void hostAppsChanged();
    void batteryChanged();
    void themeChanged();
    void wallpaperBrowserChanged();
    void wallpaperCropChanged();
    void savedWallpapersChanged();
    void wallpaperPicked(const QString &path);
    void noticeChanged();
    void debugChanged();
    void debugPageBackRequested();

private slots:
    void poll();
    void loadTheme();

private:
    bool callShell(const QString &method, const QVariantList &args, QString *error) const;
    QVariant callShellData(const QString &method, const QVariantList &args, QString *error) const;
    bool runDebugCtl(const QStringList &args, QString *error);
    void refreshDebugState();
    void loadAboutInfo();
    void showNotice(const QString &text);
    static QString readTextFile(const QString &path);

    // Wi-Fi helpers.
    void refreshWifiProfiles();
    void refreshWifiStatus();
    void startWifiListRequest(bool rescan);
    void applyWifiNetworks(const QString &output);
    void setWifiScanning(bool scanning);
    void setWifiBusy(bool busy);
    void scheduleWifiScan();

    // Bluetooth helpers.
    bool bluezAvailable() const;
    bool bluetoothPowered(bool *known) const;
    QString bluetoothAdapterPath() const;
    void ensureBluetoothAgent();
    void refreshBluetoothDevices();
    void setBluetoothScanning(bool scanning);
    void setBluetoothBusy(bool busy);
    void cleanupWallpaperCropPreview();
    void refreshSavedWallpapers();
    QString saveCustomWallpaper(const QImage &image);
    QString defaultWallpaperBrowsePath() const;
    void openBluetoothConnection(const QString &devicePath, const QString &name);
    void setBluetoothTrusted(const QString &devicePath);
    static QString dbusErrorText(const QDBusError &error);

    bool m_wifiAvailable = false;
    bool m_wifiEnabled = false;
    bool m_bluetoothAvailable = false;
    bool m_bluetoothEnabled = false;
    QVariantList m_wifiNetworks;
    QString m_wifiConnectedSsid;
    bool m_wifiConnected = false;
    bool m_wifiScanning = false;
    bool m_wifiBusy = false;
    bool m_wifiListInFlight = false;
    bool m_wifiStatusInFlight = false;
    bool m_wifiProfileRefreshPending = false;
    int m_wifiAutoScanTries = 0;
    QHash<QString, QString> m_wifiProfiles; // SSID/profile name -> UUID
    QVariantList m_bluetoothDevices;
    bool m_bluetoothScanning = false;
    bool m_bluetoothBusy = false;
    QString m_bluetoothAdapterAddress;
    QString m_bluetoothAdapterName;
    QTimer *m_btScanTimer = nullptr;
    QDBusVirtualObject *m_btAgent = nullptr;
    bool m_btAgentRegistered = false;
    int m_btPollCount = 0;
    int m_wifiPollCount = 0;
    int m_pollCount = 0;

    int m_brightness = 0;
    int m_idleTimeoutSeconds = 60;
    int m_batteryPercent = -1;
    QString m_batteryStatus;
    QString m_powerSource = QStringLiteral("Battery");
    QString m_batteryHealth;
    QString m_batteryTechnology;
    double m_batteryTempC = 0.0;
    double m_batteryVoltageV = 0.0;
    double m_batteryCurrentMa = 0.0;
    VixenTheme m_theme;
    QString m_accentBackgroundColor = QStringLiteral("#17110c");
    QString m_lightBackgroundColor = QStringLiteral("#fcf1e8");
    QString m_wallpaper = QStringLiteral("none");
    QString m_wallpaperSource;
    QString m_wallpaperBrowserPath;
    QString m_wallpaperBrowserParent;
    QVariantList m_wallpaperBrowserEntries;
    QVariantList m_savedWallpapers;
    bool m_wallpaperCropActive = false;
    QString m_wallpaperCropPreview;
    QString m_wallpaperCropPreviewPath;
    QString m_wallpaperCropSourcePath;
    int m_wallpaperCropWidth = 0;
    int m_wallpaperCropHeight = 0;
    QString m_notice;
    bool m_debugSmallCores = false;
    bool m_debugForceMaxBrightness = false;
    bool m_debugForceMaxClock = false;
    bool m_debugUsbDataDisabled = false;
    bool m_debugUsbChargingDisabled = false;
    bool m_debugBootLogs = false;
    bool m_debugUsbNetworkingDisabled = false;
    bool m_debugDisableGpuAcceleration = false;
    bool m_debugDummyApps = false;
    bool m_debugDisableAppsScreen = false;
    int m_homeShortcutCount = 6;
    bool m_statusBarBatteryPercentage = true;
    bool m_statusBarVolumeIndicator = true;
    QVariantList m_hostApps;
    bool m_debugPageOpen = false;
    QDBusVirtualObject *m_appControl = nullptr;
    QString m_aboutOsName;
    QString m_aboutOsVersion;
    QString m_aboutShellName;
    QString m_aboutShellVersion;
    QString m_aboutResolution;
    QString m_aboutRefreshRate;
    QString m_aboutInternalStorage;
    QString m_aboutExternalStorage;
    QString m_aboutCpu;
    QString m_aboutGpu;

    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
    class QTimer *m_timer = nullptr;
};
