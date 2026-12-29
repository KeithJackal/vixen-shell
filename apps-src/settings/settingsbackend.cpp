/* SPDX-License-Identifier: MIT */
#include "settingsbackend.h"
#include "shell-identity.h"

#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusConnectionInterface>
#include <QDBusError>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusPendingCallWatcher>
#include <QDBusVariant>
#include <QDBusVirtualObject>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QHash>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QGuiApplication>
#include <QScreen>
#include <QSysInfo>
#include <QDateTime>
#include <QImage>
#include <QImageReader>
#include <QMetaType>
#include <QProcess>
#include <QSaveFile>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QThreadPool>
#include <QTimer>
#include <QPointer>
#include <QUrl>
#include <QVariantMap>

#include <algorithm>
#include <memory>
#include <cmath>
#include <time.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/ioctl.h>

namespace {

namespace {
QString vixenConfigDir()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
           + QStringLiteral("/Vixen");
}
QString vixenDebugDir()
{
    return VixenPaths::debugDir();
}
QString vixenDebugPath(const QString &name)
{
    return QDir(vixenDebugDir()).filePath(name);
}
QStringList defaultPinnedAppIds()
{
    return { QStringLiteral("music"), QStringLiteral("files"), QStringLiteral("browser"),
             QStringLiteral("notes"), QStringLiteral("settings"), QStringLiteral("terminal") };
}
} // namespace

QString readTextFileSimple(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(f.readAll()).trimmed();
}

QString runCmdOutput(const QString &program, const QStringList &args, int timeoutMs = 500)
{
    if (QStandardPaths::findExecutable(program).isEmpty())
        return QString();
    QProcess proc;
    proc.start(program, args);
    if (!proc.waitForStarted(250))
        return QString();
    if (!proc.waitForFinished(timeoutMs)) {
        proc.kill();
        proc.waitForFinished(100);
        return QString();
    }
    if (proc.exitStatus() != QProcess::NormalExit || proc.exitCode() != 0)
        return QString();
    return QString::fromUtf8(proc.readAllStandardOutput()).trimmed();
}

bool powerSupplyHasBatteryData(const QString &base)
{
    if (!QFileInfo(base).isDir())
        return false;
    return QFileInfo::exists(base + QStringLiteral("/capacity")) ||
           (QFileInfo::exists(base + QStringLiteral("/charge_now")) &&
            QFileInfo::exists(base + QStringLiteral("/charge_full"))) ||
           (QFileInfo::exists(base + QStringLiteral("/energy_now")) &&
            QFileInfo::exists(base + QStringLiteral("/energy_full"))) ||
           (QFileInfo::exists(base + QStringLiteral("/charge_counter")) &&
            QFileInfo::exists(base + QStringLiteral("/charge_full")));
}

QString batterySupplyDir()
{
    const QString env = qEnvironmentVariable("VIXEN_BATTERY_DIR").trimmed();
    if (!env.isEmpty())
        return QDir::cleanPath(env);
    if (QFileInfo::exists(QStringLiteral("/sys/class/power_supply/battery/capacity")))
        return QStringLiteral("/sys/class/power_supply/battery");
    const QDir dir(QStringLiteral("/sys/class/power_supply"));
    const QStringList entries = dir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
    QString fallback;
    for (const QString &entry : entries) {
        const QString base = dir.filePath(entry);
        if (!QFileInfo(base).isDir())
            continue;
        if (readTextFileSimple(base + QStringLiteral("/type")).compare(QStringLiteral("Battery"), Qt::CaseInsensitive) != 0)
            continue;
        if (powerSupplyHasBatteryData(base))
            return base;
        if (fallback.isEmpty())
            fallback = base;
    }
    return fallback;
}

int batteryPercentFromDir(const QString &base)
{
    if (base.isEmpty())
        return -1;
    const QString capPath = base + QStringLiteral("/capacity");
    if (QFileInfo::exists(capPath)) {
        bool ok = false;
        const int cap = readTextFileSimple(capPath).toInt(&ok);
        if (ok && cap >= 0 && cap <= 100)
            return cap;
    }
    auto fromPair = [&base](const QString &nowLeaf, const QString &fullLeaf) -> int {
        const QString nowPath = base + QLatin1Char('/') + nowLeaf;
        const QString fullPath = base + QLatin1Char('/') + fullLeaf;
        if (!QFileInfo::exists(nowPath) || !QFileInfo::exists(fullPath))
            return -1;
        bool okNow = false, okFull = false;
        const double now = readTextFileSimple(nowPath).toDouble(&okNow);
        const double full = readTextFileSimple(fullPath).toDouble(&okFull);
        if (okNow && okFull && full > 0.0)
            return qBound(0, qRound(100.0 * now / full), 100);
        return -1;
    };
    int pct = fromPair(QStringLiteral("charge_now"), QStringLiteral("charge_full"));
    if (pct >= 0)
        return pct;
    pct = fromPair(QStringLiteral("energy_now"), QStringLiteral("energy_full"));
    if (pct >= 0)
        return pct;
    return fromPair(QStringLiteral("charge_counter"), QStringLiteral("charge_full"));
}

QString powerSourceName()
{
    if (readTextFileSimple(QStringLiteral("/sys/class/power_supply/ac/online")) == QStringLiteral("1"))
        return QStringLiteral("AC");
    if (readTextFileSimple(QStringLiteral("/sys/class/power_supply/usb/online")) == QStringLiteral("1"))
        return QStringLiteral("USB");
    const QDir dir(QStringLiteral("/sys/class/power_supply"));
    const QStringList entries = dir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &entry : entries) {
        const QString base = dir.filePath(entry);
        if (!QFileInfo(base).isDir())
            continue;
        if (readTextFileSimple(base + QStringLiteral("/online")) != QStringLiteral("1"))
            continue;
        const QString type = readTextFileSimple(base + QStringLiteral("/type"));
        if (type.compare(QStringLiteral("Mains"), Qt::CaseInsensitive) == 0)
            return QStringLiteral("AC");
        if (type.compare(QStringLiteral("USB"), Qt::CaseInsensitive) == 0)
            return QStringLiteral("USB");
    }
    return QStringLiteral("Battery");
}

QString cleanGpuName(QString name)
{
    name = name.trimmed();
    // Drop driver/detail parentheticals, e.g. "AMD Radeon RX 6600 XT (radeonsi, ...)".
    const int paren = name.indexOf(QStringLiteral(" ("));
    if (paren > 0)
        name = name.left(paren).trimmed();
    // Drop PCI revision suffixes.
    static const QRegularExpression revRe(QStringLiteral("\\s*\\(rev [^)]*\\)$"));
    name.remove(revRe);
    if (name.contains(QStringLiteral("llvmpipe"), Qt::CaseInsensitive) ||
        name.contains(QStringLiteral("softpipe"), Qt::CaseInsensitive) ||
        name.contains(QStringLiteral("swrast"), Qt::CaseInsensitive))
        return name + QStringLiteral(" (software)");
    return name;
}

QString gpuFromPciIds(const QString &vendorHex, const QString &deviceHex)
{
    const QString vendorId = vendorHex.trimmed().toLower().remove(QStringLiteral("0x")).rightJustified(4, QLatin1Char('0'));
    const QString deviceId = deviceHex.trimmed().toLower().remove(QStringLiteral("0x")).rightJustified(4, QLatin1Char('0'));
    const QStringList candidates = {
        QStringLiteral("/usr/share/hwdata/pci.ids"),
        QStringLiteral("/usr/share/misc/pci.ids"),
        QStringLiteral("/usr/share/pci.ids"),
    };
    for (const QString &path : candidates) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
            continue;
        bool inVendor = false;
        QString vendorName;
        QString deviceName;
        while (!f.atEnd()) {
            const QString line = QString::fromUtf8(f.readLine()).trimmed();
            if (line.isEmpty() || line.startsWith(QLatin1Char('#')))
                continue;
            if (!line.startsWith(QLatin1Char('\t'))) {
                // Vendor line: "1002  Advanced Micro Devices, Inc. [AMD/ATI]"
                if (line.startsWith(vendorId, Qt::CaseInsensitive) &&
                    line.size() > 4 && line.at(4).isSpace()) {
                    inVendor = true;
                    vendorName = line.mid(4).trimmed();
                } else if (inVendor) {
                    break;
                }
            } else if (inVendor && line.startsWith(deviceId, Qt::CaseInsensitive) &&
                       line.size() > 4 && line.at(4).isSpace()) {
                deviceName = line.mid(4).trimmed();
                break;
            }
        }
        if (!deviceName.isEmpty())
            return vendorName.isEmpty() ? deviceName : (vendorName + QLatin1Char(' ') + deviceName);
        if (!vendorName.isEmpty())
            return vendorName;
    }
    return QString();
}

QString gpuFromDrmSysfs()
{
    const QRegularExpression cardRe(QStringLiteral("^card(\\d+)$"));
    QStringList cards;
    for (const QString &entry : QDir(QStringLiteral("/sys/class/drm")).entryList(
             QDir::Dirs | QDir::NoDotAndDotDot | QDir::System)) {
        if (cardRe.match(entry).hasMatch())
            cards.append(entry);
    }
    std::sort(cards.begin(), cards.end(), [&cardRe](const QString &a, const QString &b) {
        return cardRe.match(a).captured(1).toInt() < cardRe.match(b).captured(1).toInt();
    });
    for (const QString &card : cards) {
        const QString base = QStringLiteral("/sys/class/drm/") + card + QStringLiteral("/device/");
        const QString vendor = readTextFileSimple(base + QStringLiteral("vendor"));
        const QString device = readTextFileSimple(base + QStringLiteral("device"));
        const QString uevent = readTextFileSimple(base + QStringLiteral("uevent"));
        QString name = gpuFromPciIds(vendor, device);
        if (!name.isEmpty())
            return name;
        static const QRegularExpression vendorRe(QStringLiteral("^0x([0-9a-fA-F]{4})$"));
        const QString v = vendorRe.match(vendor).captured(1).toLower();
        QString driver;
        for (const QString &line : uevent.split(QLatin1Char('\n'))) {
            if (line.startsWith(QStringLiteral("DRIVER="))) {
                driver = line.mid(7).trimmed();
                break;
            }
        }
        static const QHash<QString, QString> vendors = {
            { QStringLiteral("1002"), QStringLiteral("AMD/ATI") },
            { QStringLiteral("10de"), QStringLiteral("NVIDIA") },
            { QStringLiteral("8086"), QStringLiteral("Intel") },
            { QStringLiteral("13b5"), QStringLiteral("ARM") },
            { QStringLiteral("5143"), QStringLiteral("Qualcomm") },
            { QStringLiteral("1ae0"), QStringLiteral("Google") },
            { QStringLiteral("14e4"), QStringLiteral("Broadcom") },
            { QStringLiteral("15ad"), QStringLiteral("VMware") },
        };
        if (vendors.contains(v)) {
            QString label = vendors.value(v);
            if (!driver.isEmpty())
                label += QStringLiteral(" (") + driver + QLatin1Char(')');
            return label + QStringLiteral(" GPU");
        }
    }
    return QString();
}

constexpr int kMaxWifiNetworks = 20;
const QString kBluezService = QStringLiteral("org.bluez");
const QString kBluezAgentPath = QStringLiteral("/org/vixen/bluezagent");

bool networkManagerWirelessEnabled(bool *ok)
{
    if (ok)
        *ok = false;
    QDBusConnection bus = QDBusConnection::systemBus();
    if (!bus.isConnected())
        return false;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.NetworkManager"),
        QStringLiteral("/org/freedesktop/NetworkManager"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    msg << QStringLiteral("org.freedesktop.NetworkManager")
        << QStringLiteral("WirelessEnabled");
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 250);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return false;
    QVariant v = reply.arguments().at(0);
    if (v.metaType() == QMetaType::fromType<QDBusVariant>())
        v = v.value<QDBusVariant>().variant();
    else if (v.canConvert<QDBusVariant>())
        v = v.value<QDBusVariant>().variant();
    if (ok)
        *ok = true;
    return v.toBool();
}

QString resolveWallpaperSource(const QString &value)
{
    const QString v = value.trimmed();
    if (v.isEmpty() || v == QLatin1String("none"))
        return QString();
    QString path;
    if (v.startsWith(QLatin1String("file://"))) {
        path = QUrl(v).toLocalFile();
    } else if (v.startsWith(QLatin1Char('/'))) {
        path = v;
    } else {
        static const QRegularExpression safeName(QStringLiteral("^[A-Za-z0-9_-]+$"));
        if (!safeName.match(v).hasMatch())
            return QString();
        path = VixenPaths::dataPath(QStringLiteral("wallpapers/") + v + QStringLiteral(".svg"));
    }
    const QFileInfo info(path);
    if (!info.exists() || !info.isFile())
        return QString();
    return QUrl::fromLocalFile(info.absoluteFilePath()).toString();
}

bool isWallpaperImage(const QFileInfo &info)
{
    static const QStringList exts = {
        QStringLiteral("png"), QStringLiteral("jpg"), QStringLiteral("jpeg"),
        QStringLiteral("webp"), QStringLiteral("bmp"), QStringLiteral("gif"),
        QStringLiteral("svg"),
    };
    return info.isFile() && exts.contains(info.suffix().toLower());
}

QStringList parseTerseLine(const QString &line)
{
    QStringList fields;
    QString current;
    bool escaped = false;
    for (const QChar ch : line) {
        if (escaped) {
            current.append(ch);
            escaped = false;
        } else if (ch == QLatin1Char('\\')) {
            escaped = true;
        } else if (ch == QLatin1Char(':')) {
            fields.append(current);
            current.clear();
        } else {
            current.append(ch);
        }
    }
    if (escaped)
        current.append(QLatin1Char('\\'));
    fields.append(current);
    return fields;
}

QString bluetoothKind(const QString &icon)
{
    if (icon.contains(QStringLiteral("headset"), Qt::CaseInsensitive))
        return QStringLiteral("Headset");
    if (icon.contains(QStringLiteral("headphone"), Qt::CaseInsensitive))
        return QStringLiteral("Headphones");
    if (icon.contains(QStringLiteral("phone"), Qt::CaseInsensitive))
        return QStringLiteral("Phone");
    if (icon.contains(QStringLiteral("keyboard"), Qt::CaseInsensitive))
        return QStringLiteral("Keyboard");
    if (icon.contains(QStringLiteral("mouse"), Qt::CaseInsensitive))
        return QStringLiteral("Mouse");
    if (icon.contains(QStringLiteral("computer"), Qt::CaseInsensitive))
        return QStringLiteral("Computer");
    if (icon.contains(QStringLiteral("audio"), Qt::CaseInsensitive))
        return QStringLiteral("Audio");
    return QStringLiteral("Device");
}

class VixenBtAgent : public QDBusVirtualObject
{
public:
    explicit VixenBtAgent(QObject *parent = nullptr) : QDBusVirtualObject(parent) {}

    QString introspect(const QString &) const override
    {
        return QStringLiteral(
            "<!DOCTYPE node PUBLIC \"-//freedesktop//DTD D-BUS Object Introspection 1.0//EN\" "
            "\"http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd\">"
            "<node><interface name=\"org.bluez.Agent1\">"
            "<method name=\"Release\"/>"
            "<method name=\"RequestPinCode\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"s\" direction=\"out\"/></method>"
            "<method name=\"DisplayPinCode\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"s\" direction=\"in\"/></method>"
            "<method name=\"RequestPasskey\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"u\" direction=\"out\"/></method>"
            "<method name=\"DisplayPasskey\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"u\" direction=\"in\"/><arg type=\"q\" direction=\"in\"/></method>"
            "<method name=\"RequestConfirmation\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"u\" direction=\"in\"/></method>"
            "<method name=\"RequestAuthorization\"><arg type=\"o\" direction=\"in\"/></method>"
            "<method name=\"AuthorizeService\"><arg type=\"o\" direction=\"in\"/>"
            "<arg type=\"s\" direction=\"in\"/></method>"
            "<method name=\"Cancel\"/>"
            "</interface></node>");
    }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        if (message.interface() != QStringLiteral("org.bluez.Agent1"))
            return false;
        const QString member = message.member();
        QDBusMessage reply = message.createReply();
        if (member == QStringLiteral("RequestPinCode")) {
            reply << QStringLiteral("0000");
        } else if (member == QStringLiteral("RequestPasskey")) {
            reply << uint(0);
        } else if (member == QStringLiteral("RequestConfirmation") ||
                   member == QStringLiteral("RequestAuthorization") ||
                   member == QStringLiteral("AuthorizeService")) {
            // NoInputNoOutput: accept pairing confirmations automatically.
        } else if (member == QStringLiteral("DisplayPinCode") ||
                   member == QStringLiteral("DisplayPasskey") ||
                   member == QStringLiteral("Release") ||
                   member == QStringLiteral("Cancel")) {
            // No reply payload.
        } else {
            return false;
        }
        connection.send(reply);
        return true;
    }
};

} // namespace

/*
 * Per-app control endpoint (org.vixen.App.settings at /org/vixen/App) so the
 * shell back gesture/status-bar Back closes the Debug submenu before leaving
 * the Settings app. Mirrors the Files/Music control pattern.
 */
class SettingsControlObject : public QDBusVirtualObject
{
public:
    explicit SettingsControlObject(SettingsBackend *backend, QObject *parent = nullptr)
        : QDBusVirtualObject(parent), m_backend(backend) {}

    QString introspect(const QString &) const override { return QString(); }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        const QString iface = message.interface();
        const QString member = message.member();
        QDBusMessage reply = message.createReply();
        if (iface == QStringLiteral("org.vixen.App")) {
            if (member == QStringLiteral("BackMode")) {
                reply.setArguments(QVariantList() << m_backend->backMode());
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("CanGoBack")) {
                reply.setArguments(QVariantList() << m_backend->canGoBack());
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("GoBack")) {
                const bool handled = m_backend->canGoBack();
                reply.setArguments(QVariantList() << handled);
                connection.send(reply);
                if (handled)
                    QTimer::singleShot(0, m_backend, [this]() { m_backend->goBack(); });
                return true;
            }
            if (member == QStringLiteral("CloseApp")) {
                reply.setArguments(QVariantList() << false);
                connection.send(reply);
                return true;
            }
            connection.send(reply);
            return true;
        }
        return false;
    }

private:
    SettingsBackend *m_backend;
};

SettingsBackend::SettingsBackend(QObject *parent)
    : QObject(parent)
{
    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString dir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(dir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(dir);
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, &SettingsBackend::loadTheme);
    loadTheme();
    refreshSavedWallpapers();

    m_btScanTimer = new QTimer(this);
    m_btScanTimer->setSingleShot(true);
    connect(m_btScanTimer, &QTimer::timeout, this, &SettingsBackend::stopBluetoothScan);

    refreshWifiProfiles();

    loadAboutInfo();
    {
        QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
        shellSettings.sync();
        m_homeShortcutCount = qBound(1, shellSettings.value(QStringLiteral("homeShortcutCount"), 6).toInt(), 7);
        m_statusBarBatteryPercentage = shellSettings.value(QStringLiteral("statusBarBatteryPercentage"), true).toBool();
        m_statusBarVolumeIndicator = shellSettings.value(QStringLiteral("statusBarVolumeIndicator"), true).toBool();
    }
    QDir().mkpath(vixenDebugDir());
    m_appControl = new SettingsControlObject(this, this);
    QDBusConnection sessionBus = QDBusConnection::sessionBus();
    if (sessionBus.isConnected()) {
        sessionBus.registerService(QStringLiteral("org.vixen.App.settings"));
        sessionBus.registerVirtualObject(QStringLiteral("/org/vixen/App"),
                                         m_appControl, QDBusConnection::SingleNode);
    }
    refreshDebugState();

    m_timer = new QTimer(this);
    connect(m_timer, &QTimer::timeout, this, &SettingsBackend::poll);
    m_timer->start(1500);
    poll();
}

SettingsBackend::~SettingsBackend()
{
    if (m_appControl) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected()) {
            bus.unregisterObject(QStringLiteral("/org/vixen/App"));
            bus.unregisterService(QStringLiteral("org.vixen.App.settings"));
        }
    }
    cleanupWallpaperCropPreview();
}

QString SettingsBackend::readTextFile(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(f.readAll()).trimmed();
}

void SettingsBackend::pollBatteryAsync()
{
    if (m_batteryPollInFlight)
        return;
    m_batteryPollInFlight = true;
    QPointer<SettingsBackend> self(this);
    QThreadPool::globalInstance()->start([self]() {
        const QString bat = batterySupplyDir();
        auto batRead = [&bat](const QString &leaf) {
            return bat.isEmpty() ? QString() : readTextFileSimple(bat + QLatin1Char('/') + leaf);
        };
        const int pct = batteryPercentFromDir(bat);
        const QString status = batRead(QStringLiteral("status"));
        const QString health = batRead(QStringLiteral("health"));
        const QString tech = batRead(QStringLiteral("technology"));
        const double temp = batRead(QStringLiteral("temp")).toDouble() / 10.0;
        const double volt = batRead(QStringLiteral("voltage_now")).toDouble() / 1000000.0;
        const double curr = batRead(QStringLiteral("current_now")).toDouble() / 1000.0;
        const QString source = powerSourceName();
        if (!self)
            return;
        QMetaObject::invokeMethod(self.data(),
            [self, pct, status, source, health, tech, temp, volt, curr]() {
                if (self)
                    self->applyBatteryValues(pct, status, source, health, tech, temp, volt, curr);
            }, Qt::QueuedConnection);
    });
}

void SettingsBackend::applyBatteryValues(int percent, const QString &status,
                                         const QString &source, const QString &health,
                                         const QString &technology, double tempC,
                                         double voltageV, double currentMa)
{
    m_batteryPollInFlight = false;
    if (percent != m_batteryPercent || status != m_batteryStatus || source != m_powerSource ||
        health != m_batteryHealth || technology != m_batteryTechnology ||
        std::fabs(tempC - m_batteryTempC) > 0.01 ||
        std::fabs(voltageV - m_batteryVoltageV) > 0.001 ||
        std::fabs(currentMa - m_batteryCurrentMa) > 0.05) {
        m_batteryPercent = percent;
        m_batteryStatus = status;
        m_powerSource = source;
        m_batteryHealth = health;
        m_batteryTechnology = technology;
        m_batteryTempC = tempC;
        m_batteryVoltageV = voltageV;
        m_batteryCurrentMa = currentMa;
        emit batteryChanged();
    }
}

void SettingsBackend::loadTheme()
{
    m_themeSettings->sync();
    const QString rawAccent = m_themeSettings->value(QStringLiteral("accent"), QStringLiteral("orange")).toString();
    const QString rawBackground = m_themeSettings->value(QStringLiteral("background"), QStringLiteral("accent")).toString();
    const QString rawWallpaper = m_themeSettings->value(QStringLiteral("wallpaper"), QStringLiteral("none")).toString().trimmed();
    const QString wallpaper = rawWallpaper.isEmpty() ? QStringLiteral("none") : rawWallpaper;
    const QString wallpaperSource = resolveWallpaperSource(wallpaper);
    const VixenTheme theme = vixenMakeTheme(rawAccent, rawBackground);
    const QString accentBackground = vixenAccentBackgroundColorFor(theme.accentName);
    const QString lightBackground = vixenLightBackgroundColorFor(theme.accentName);
    if (theme.accentName != m_theme.accentName ||
        theme.backgroundName != m_theme.backgroundName ||
        theme.accentColor != m_theme.accentColor ||
        accentBackground != m_accentBackgroundColor ||
        lightBackground != m_lightBackgroundColor ||
        wallpaper != m_wallpaper ||
        wallpaperSource != m_wallpaperSource) {
        m_theme = theme;
        m_accentBackgroundColor = accentBackground;
        m_lightBackgroundColor = lightBackground;
        m_wallpaper = wallpaper;
        m_wallpaperSource = wallpaperSource;
        emit themeChanged();
    }
}

bool SettingsBackend::callShell(const QString &method, const QVariantList &args, QString *error) const
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        if (error) *error = QStringLiteral("Session bus is not available");
        return false;
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.Shell"),
        QStringLiteral("/org/vixen/Shell"),
        QStringLiteral("org.vixen.Shell"),
        method);
    msg.setArguments(args);
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 1500);
    if (reply.type() != QDBusMessage::ReplyMessage ||
        (!reply.arguments().isEmpty() && !reply.arguments().value(0).toBool())) {
        if (error) *error = QStringLiteral("Shell rejected the request");
        return false;
    }
    return true;
}

QVariant SettingsBackend::callShellData(const QString &method, const QVariantList &args,
                                        QString *error) const
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        if (error) *error = QStringLiteral("Session bus is not available");
        return QVariant();
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.Shell"),
        QStringLiteral("/org/vixen/Shell"),
        QStringLiteral("org.vixen.Shell"),
        method);
    msg.setArguments(args);
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 4000);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty()) {
        if (error) *error = QStringLiteral("Shell did not reply");
        return QVariant();
    }
    return reply.arguments().value(0);
}

void SettingsBackend::showNotice(const QString &text)
{
    m_notice = text;
    emit noticeChanged();
}

void SettingsBackend::clearNotice()
{
    if (m_notice.isEmpty())
        return;
    m_notice.clear();
    emit noticeChanged();
}

bool SettingsBackend::runDebugCtl(const QStringList &args, QString *error)
{
    QProcess p;
    p.start(QStringLiteral("/usr/local/sbin/vixen-debugctl"), args);
    if (!p.waitForStarted(1200)) {
        if (error)
            *error = QStringLiteral("helper failed to start");
        return false;
    }
    if (!p.waitForFinished(4000)) {
        p.kill();
        p.waitForFinished(500);
        if (error)
            *error = QStringLiteral("helper timed out");
        return false;
    }
    if (p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) {
        if (error) {
            const QString stderrText = QString::fromUtf8(p.readAllStandardError()).trimmed();
            *error = stderrText.isEmpty()
                         ? QStringLiteral("helper failed (%1)").arg(p.exitCode())
                         : stderrText;
        }
        return false;
    }
    return true;
}

void SettingsBackend::loadAboutInfo()
{
    m_aboutShellName = QString::fromLatin1(VIXEN_SHELL_NAME);
    m_aboutShellVersion = QString::fromLatin1(VIXEN_SHELL_VERSION);

    // OS name/version from /etc/os-release plus running kernel release/build.
    const QString osRelease = readTextFile(QStringLiteral("/etc/os-release"));
    QString prettyName, fieldName, fieldVersion;
    for (const QString &line : osRelease.split(QLatin1Char('\n'))) {
        const int eq = line.indexOf(QLatin1Char('='));
        if (eq <= 0)
            continue;
        const QString key = line.left(eq).trimmed();
        QString value = line.mid(eq + 1).trimmed();
        if (value.size() >= 2 && value.startsWith(QLatin1Char('"')) && value.endsWith(QLatin1Char('"')))
            value = value.mid(1, value.size() - 2);
        if (key == QLatin1String("PRETTY_NAME"))
            prettyName = value;
        else if (key == QLatin1String("NAME"))
            fieldName = value;
        else if (key == QLatin1String("VERSION"))
            fieldVersion = value;
    }
    m_aboutOsName = !prettyName.isEmpty()
                        ? prettyName
                        : (fieldName + QLatin1Char(' ') + fieldVersion).trimmed();
    if (m_aboutOsName.isEmpty())
        m_aboutOsName = QStringLiteral("Unknown");
    const QString kernelRelease = readTextFile(QStringLiteral("/proc/sys/kernel/osrelease"));
    const QString procVersion = readTextFile(QStringLiteral("/proc/version"));
    int buildNum = 0;
    const QRegularExpression buildRe(QStringLiteral("#([0-9]+)"));
    const auto buildMatch = buildRe.match(procVersion);
    if (buildMatch.hasMatch())
        buildNum = buildMatch.captured(1).toInt();
    m_aboutOsVersion = kernelRelease.isEmpty() ? QStringLiteral("Unknown")
                                               : kernelRelease;
    if (buildNum > 0)
        m_aboutOsVersion += QStringLiteral(" #") + QString::number(buildNum);

    // Display mode + measured vsync refresh rate. Target hardware uses fb0
    // + MTK vsync ioctl; generic desktops use QScreen/xrandr/wlr-randr.
    const bool mtkDisplay = QFileInfo::exists(QStringLiteral("/dev/mtk_disp_mgr"))
                            || QFileInfo::exists(QStringLiteral("/sys/class/misc/mali0/device/gpuinfo"));
    QScreen *primaryScreen = QGuiApplication::primaryScreen();
    const QString fbModes = readTextFile(QStringLiteral("/sys/class/graphics/fb0/modes"));
    const QRegularExpression modeRe(QStringLiteral("(\\d+)x(\\d+)p"));
    const auto modeMatch = modeRe.match(fbModes);
    if (!mtkDisplay && primaryScreen) {
        const QSize logical = primaryScreen->geometry().size();
        const qreal dpr = primaryScreen->devicePixelRatio();
        const int w = qRound(logical.width() * dpr);
        const int h = qRound(logical.height() * dpr);
        m_aboutResolution = QString::number(w) + QStringLiteral(" × ") + QString::number(h);
    } else if (modeMatch.hasMatch()) {
        m_aboutResolution = modeMatch.captured(1) + QStringLiteral(" × ") + modeMatch.captured(2);
    } else if (primaryScreen) {
        const QSize logical = primaryScreen->geometry().size();
        const qreal dpr = primaryScreen->devicePixelRatio();
        m_aboutResolution = QString::number(qRound(logical.width() * dpr)) +
                            QStringLiteral(" × ") +
                            QString::number(qRound(logical.height() * dpr));
    } else {
        m_aboutResolution = QStringLiteral("Unknown");
    }

    double refreshHz = 0.0;
    {
        struct DispVsyncConfig {
            unsigned int session_id;
            unsigned int vsync_cnt;
            unsigned long long vsync_ts;
            int lcm_fps;
        };
        const int fd = ::open("/dev/mtk_disp_mgr", O_RDONLY | O_CLOEXEC);
        if (fd >= 0) {
            DispVsyncConfig cfg = { 1u << 16, 0, 0, 0 };
            constexpr unsigned long kWaitForVsync = 0x40184FD5UL;
            struct timespec prev = { 0, 0 };
            QList<double> intervals;
            for (int i = 0; i < 5; ++i) {
                if (::ioctl(fd, kWaitForVsync, &cfg) != 0)
                    break;
                struct timespec cur = { 0, 0 };
                ::clock_gettime(CLOCK_MONOTONIC, &cur);
                if (i > 0) {
                    const double ms = (cur.tv_sec - prev.tv_sec) * 1000.0 +
                                      (cur.tv_nsec - prev.tv_nsec) / 1000000.0;
                    if (ms > 5.0 && ms < 100.0)
                        intervals.append(ms);
                }
                prev = cur;
            }
            ::close(fd);
            if (!intervals.isEmpty()) {
                std::sort(intervals.begin(), intervals.end());
                const double median = intervals.at(intervals.size() / 2);
                if (median > 0.0)
                    refreshHz = 1000.0 / median;
            }
        }
    }
    if (refreshHz <= 0.0 && primaryScreen) {
        const double r = primaryScreen->refreshRate();
        if (r > 0.0 && r < 1000.0)
            refreshHz = r;
    }
    if (refreshHz <= 0.0) {
        // X11/XWayland fallback: active mode marked with '*' in xrandr output.
        const QString xr = runCmdOutput(QStringLiteral("xrandr"),
                                        { QStringLiteral("--current") }, 600);
        static const QRegularExpression starMode(
            QStringLiteral("\\b\\d+x\\d+(?:i)?\\s+([0-9]+(?:\\.[0-9]+)?)\\*"));
        const auto m = starMode.match(xr);
        if (m.hasMatch()) {
            const double r = m.captured(1).toDouble();
            if (r > 0.0 && r < 1000.0)
                refreshHz = r;
        }
    }
    if (refreshHz <= 0.0) {
        // wlroots-based Wayland compositors (wlr-randr prints "60.000000 Hz").
        const QString wr = runCmdOutput(QStringLiteral("wlr-randr"), {}, 600);
        static const QRegularExpression hzRe(QStringLiteral("([0-9]+(?:\\.[0-9]+)?)\\s*Hz"));
        const auto m = hzRe.match(wr);
        if (m.hasMatch()) {
            const double r = m.captured(1).toDouble();
            if (r > 0.0 && r < 1000.0)
                refreshHz = r;
        }
    }
    m_aboutRefreshRate = refreshHz > 0.0
                             ? QString::number(refreshHz, 'f', 1) + QStringLiteral(" Hz")
                             : QStringLiteral("Unknown");

    // Storage capacities from block devices (mmcblk0 internal, mmcblk1 SD).
    auto blockGiB = [this](const QString &name) -> double {
        const QString sectors = readTextFile(QStringLiteral("/sys/block/") + name +
                                             QStringLiteral("/size"));
        bool ok = false;
        const double count = sectors.toDouble(&ok);
        if (!ok || count <= 0.0)
            return 0.0;
        return count * 512.0 / (1024.0 * 1024.0 * 1024.0);
    };
    QStringList mmcBlocks;
    const QRegularExpression mmcRe(QStringLiteral("^mmcblk(\\d+)$"));
    for (const QString &entry : QDir(QStringLiteral("/sys/block")).entryList(
             QDir::Dirs | QDir::NoDotAndDotDot | QDir::System)) {
        if (mmcRe.match(entry).hasMatch())
            mmcBlocks.append(entry);
    }
    std::sort(mmcBlocks.begin(), mmcBlocks.end(), [&mmcRe](const QString &a, const QString &b) {
        return mmcRe.match(a).captured(1).toInt() < mmcRe.match(b).captured(1).toInt();
    });
    auto formatGiB = [](double gib) {
        return QString::number(gib, 'f', 1) + QStringLiteral(" GB");
    };
    const double internalGiB = mmcBlocks.size() > 0 ? blockGiB(mmcBlocks.at(0)) : 0.0;
    const double externalGiB = mmcBlocks.size() > 1 ? blockGiB(mmcBlocks.at(1)) : 0.0;
    m_aboutInternalStorage = internalGiB > 0.0 ? formatGiB(internalGiB)
                                               : QStringLiteral("Unknown");
    m_aboutExternalStorage = externalGiB > 0.0 ? formatGiB(externalGiB)
                                               : QStringLiteral("Not inserted");

    // CPU model: FDT on the target, /proc/cpuinfo on generic hosts (x86
    // "model name", ARM "Hardware"/"Processor"), with architecture fallback.
    QFile dtModel(QStringLiteral("/proc/device-tree/model"));
    QString cpuModel;
    if (dtModel.open(QIODevice::ReadOnly)) {
        cpuModel = QString::fromUtf8(dtModel.readAll());
        cpuModel.remove(QChar::Null);
        cpuModel = cpuModel.trimmed();
    }
    const QString cpuInfo = readTextFile(QStringLiteral("/proc/cpuinfo"));
    QString cpuPart;
    QString procModelName;
    QString procHardware;
    QString procProcessor;
    for (const QString &line : cpuInfo.split(QLatin1Char('\n'))) {
        const int colon = line.indexOf(QLatin1Char(':'));
        if (colon <= 0)
            continue;
        const QString key = line.left(colon).trimmed();
        const QString value = line.mid(colon + 1).trimmed();
        if (key == QLatin1String("CPU part") && cpuPart.isEmpty())
            cpuPart = value.toLower();
        else if (key == QLatin1String("model name") && procModelName.isEmpty())
            procModelName = value;
        else if (key == QLatin1String("Hardware") && procHardware.isEmpty())
            procHardware = value;
        else if (key == QLatin1String("Processor") && procProcessor.isEmpty())
            procProcessor = value;
    }
    if (cpuModel.isEmpty()) {
        if (!procModelName.isEmpty())
            cpuModel = procModelName;
        else if (!procHardware.isEmpty())
            cpuModel = procHardware;
        else if (!procProcessor.isEmpty())
            cpuModel = procProcessor;
        else
            cpuModel = QSysInfo::currentCpuArchitecture().toUpper();
    } else if (cpuModel.startsWith(QStringLiteral("MT"))) {
        cpuModel = QStringLiteral("MediaTek ") + cpuModel;
    }
    QString coreName;
    if (cpuPart == QLatin1String("0xd03"))
        coreName = QStringLiteral("ARM Cortex-A53");
    else if (cpuPart == QLatin1String("0xd07"))
        coreName = QStringLiteral("ARM Cortex-A57");
    else if (cpuPart == QLatin1String("0xd05"))
        coreName = QStringLiteral("ARM Cortex-A55");
    else if (cpuPart == QLatin1String("0xd08"))
        coreName = QStringLiteral("ARM Cortex-A72");
    m_aboutCpu = coreName.isEmpty() ? cpuModel
                                    : cpuModel + QStringLiteral(" (") + coreName + QLatin1Char(')');

    // GPU: Mali kernel gpuinfo on target; desktop hosts use glxinfo renderer,
    // lspci VGA/3D controller, or DRM sysfs + pci.ids, then DRM driver vendor.
    const QString gpuInfo = readTextFile(QStringLiteral("/sys/class/misc/mali0/device/gpuinfo"));
    if (gpuInfo.contains(QStringLiteral("Mali-T86"), Qt::CaseInsensitive)) {
        if (gpuInfo.contains(QStringLiteral("2 cores"), Qt::CaseInsensitive))
            m_aboutGpu = QStringLiteral("ARM Mali-T860 MP2");
        else
            m_aboutGpu = QStringLiteral("ARM Mali-T86x");
    } else if (!gpuInfo.isEmpty()) {
        m_aboutGpu = gpuInfo.contains(QStringLiteral("Mali"), Qt::CaseInsensitive)
                         ? QStringLiteral("ARM ") + gpuInfo.section(QLatin1Char(' '), 0, 0)
                         : gpuInfo;
    } else {
        QString gpuName;
        const QString glx = runCmdOutput(QStringLiteral("glxinfo"),
                                         { QStringLiteral("-B") }, 600);
        if (!glx.isEmpty()) {
            static const QRegularExpression rendererRe(
                QStringLiteral("OpenGL renderer string:\\s*(.+)"));
            static const QRegularExpression deviceRe(
                QStringLiteral("^\\s*Device:\\s*(.+)$"), QRegularExpression::MultilineOption);
            auto gm = rendererRe.match(glx);
            if (!gm.hasMatch())
                gm = deviceRe.match(glx);
            if (gm.hasMatch())
                gpuName = cleanGpuName(gm.captured(1));
        }
        if (gpuName.isEmpty()) {
            const QString lspci = runCmdOutput(
                QStringLiteral("lspci"),
                { QStringLiteral("-nn") }, 600);
            for (const QString &line : lspci.split(QLatin1Char('\n'))) {
                if (!line.contains(QStringLiteral("VGA compatible controller"), Qt::CaseInsensitive) &&
                    !line.contains(QStringLiteral("3D controller"), Qt::CaseInsensitive) &&
                    !line.contains(QStringLiteral("Display controller"), Qt::CaseInsensitive))
                    continue;
                const int colon = line.indexOf(QStringLiteral(": "));
                if (colon < 0)
                    continue;
                QString name = line.mid(colon + 2).trimmed();
                static const QRegularExpression pciIdRe(
                    QStringLiteral("\\s*\\[[0-9a-fA-F]{4}:[0-9a-fA-F]{4}\\]"));
                name.remove(pciIdRe);
                name.remove(QRegularExpression(QStringLiteral("\\s*\\(rev [^)]*\\)$")));
                gpuName = cleanGpuName(name);
                if (!gpuName.isEmpty())
                    break;
            }
        }
        if (gpuName.isEmpty())
            gpuName = gpuFromDrmSysfs();
        m_aboutGpu = gpuName.isEmpty() ? QStringLiteral("Unknown") : gpuName;
    }
}

void SettingsBackend::refreshDebugState()
{
    const bool maxBright = QFile::exists(vixenDebugPath(QStringLiteral("max-brightness")));
    const bool usbData = readTextFile(QStringLiteral("/sys/class/android_usb/android0/enable")) == QStringLiteral("0");
    const bool usbCharging = QFile::exists(vixenDebugPath(QStringLiteral("usb-charging-disabled")));
    const bool usbNetOff = QFile::exists(vixenDebugPath(QStringLiteral("usb-network-disabled")));
    const bool disableGpu = QFile::exists(vixenDebugPath(QStringLiteral("disable-gpu-acceleration")));
    const bool dummyApps = QFile::exists(vixenDebugPath(QStringLiteral("dummy-apps")));
    const bool disableApps = QFile::exists(vixenDebugPath(QStringLiteral("disable-apps-screen")));
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    shellSettings.sync();
    const bool bootLogs = shellSettings.value(QStringLiteral("bootLogs"), false).toBool();
    if (maxBright == m_debugForceMaxBrightness &&
        usbData == m_debugUsbDataDisabled &&
        usbCharging == m_debugUsbChargingDisabled &&
        bootLogs == m_debugBootLogs &&
        usbNetOff == m_debugUsbNetworkingDisabled &&
        disableGpu == m_debugDisableGpuAcceleration &&
        dummyApps == m_debugDummyApps &&
        disableApps == m_debugDisableAppsScreen)
        return;
    m_debugForceMaxBrightness = maxBright;
    m_debugUsbDataDisabled = usbData;
    m_debugUsbChargingDisabled = usbCharging;
    m_debugBootLogs = bootLogs;
    m_debugUsbNetworkingDisabled = usbNetOff;
    m_debugDisableGpuAcceleration = disableGpu;
    m_debugDummyApps = dummyApps;
    m_debugDisableAppsScreen = disableApps;
    emit debugChanged();
}

void SettingsBackend::setDebugForceMaxBrightness(bool enabled)
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("maxbrightness")
                                   << (enabled ? QStringLiteral("on") : QStringLiteral("off")),
                     &err)) {
        showNotice(QStringLiteral("Max brightness: ") + err);
        return;
    }
    // The shell owns backlight control; notify it (the directory watcher is
    // a fallback) so the change applies immediately.
    QString shellErr;
    callShell(QStringLiteral("RefreshDebug"), QVariantList(), &shellErr);
    refreshDebugState();
    QTimer::singleShot(250, this, &SettingsBackend::poll);
}

void SettingsBackend::setDebugUsbMode(const QString &mode)
{
    QString cmd;
    if (mode == QLatin1String("normal"))
        cmd = QStringLiteral("normal");
    else if (mode == QLatin1String("data"))
        cmd = QStringLiteral("data-off");
    else if (mode == QLatin1String("alloff"))
        cmd = QStringLiteral("data-charging-off");
    else
        return;
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("usb") << cmd, &err)) {
        showNotice(QStringLiteral("USB: ") + err);
    }
    refreshDebugState();
}

void SettingsBackend::setDebugBootLogs(bool enabled)
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("bootlogs")
                                   << (enabled ? QStringLiteral("on") : QStringLiteral("off")),
                     &err)) {
        showNotice(QStringLiteral("Boot logs: ") + err);
        return;
    }
    refreshDebugState();
}

void SettingsBackend::setDebugUsbNetworkingDisabled(bool disabled)
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("usb-network")
                                   << (disabled ? QStringLiteral("off") : QStringLiteral("on")),
                     &err)) {
        showNotice(QStringLiteral("USB networking: ") + err);
        return;
    }
    refreshDebugState();
}

void SettingsBackend::setDebugDisableGpuAcceleration(bool enabled)
{
    // Runtime marker read by VixenSystem when launching apps and by the
    // browser wrapper. Written directly so the toggle also works on host
    // desktop builds without the device-only vixen-debugctl helper.
    QDir().mkpath(vixenDebugDir());
    const QString marker = vixenDebugPath(QStringLiteral("disable-gpu-acceleration"));
    bool ok = true;
    if (enabled) {
        QFile f(marker);
        ok = f.open(QIODevice::WriteOnly);
        if (ok) {
            f.write("1\n");
            f.close();
        }
    } else if (QFile::exists(marker)) {
        ok = QFile::remove(marker);
    }
    if (!ok)
        showNotice(QStringLiteral("GPU acceleration: could not update debug marker"));
    refreshDebugState();
}

void SettingsBackend::setDebugDummyApps(bool enabled)
{
    QDir().mkpath(vixenDebugDir());
    const QString marker = vixenDebugPath(QStringLiteral("dummy-apps"));
    bool ok = true;
    if (enabled) {
        QFile f(marker);
        ok = f.open(QIODevice::WriteOnly);
        if (ok) {
            f.write("1\n");
            f.close();
        }
    } else if (QFile::exists(marker)) {
        ok = QFile::remove(marker);
    }
    if (!ok)
        showNotice(QStringLiteral("Dummy apps: could not update debug marker"));
    QString shellErr;
    callShell(QStringLiteral("RefreshDebug"), QVariantList(), &shellErr);
    refreshDebugState();
}

void SettingsBackend::setDebugDisableAppsScreen(bool enabled)
{
    QDir().mkpath(vixenDebugDir());
    const QString marker = vixenDebugPath(QStringLiteral("disable-apps-screen"));
    bool ok = true;
    if (enabled) {
        QFile f(marker);
        ok = f.open(QIODevice::WriteOnly);
        if (ok) {
            f.write("1\n");
            f.close();
        }
    } else if (QFile::exists(marker)) {
        ok = QFile::remove(marker);
    }
    if (!ok)
        showNotice(QStringLiteral("Apps screen: could not update debug marker"));
    QString shellErr;
    callShell(QStringLiteral("RefreshDebug"), QVariantList(), &shellErr);
    refreshDebugState();
}

void SettingsBackend::debugExitToXfce()
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("xfce"), &err))
        showNotice(QStringLiteral("XFCE: ") + err);
}

void SettingsBackend::debugRestoreDefaultDesktop()
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("restore-desktop"), &err))
        showNotice(QStringLiteral("Restore desktop: ") + err);
}

void SettingsBackend::debugSoftReboot()
{
    QString err;
    if (!runDebugCtl(QStringList() << QStringLiteral("softreboot"), &err))
        showNotice(QStringLiteral("Soft reboot: ") + err);
}

void SettingsBackend::debugReboot()
{
    QString err;
    if (callShell(QStringLiteral("Reboot"), QVariantList(), &err))
        return;
    if (!runDebugCtl(QStringList() << QStringLiteral("reboot"), &err))
        showNotice(QStringLiteral("Reboot: ") + err);
}

void SettingsBackend::setDebugPageOpen(bool open)
{
    m_debugPageOpen = open;
}

int SettingsBackend::backMode() const
{
    return m_debugPageOpen ? 1 : 0;
}

bool SettingsBackend::canGoBack() const
{
    return m_debugPageOpen;
}

bool SettingsBackend::goBack()
{
    if (!m_debugPageOpen)
        return false;
    emit debugPageBackRequested();
    return true;
}

void SettingsBackend::refresh()
{
    poll();
}

// ---------------------------------------------------------------------------
// Wi-Fi management (NetworkManager via nmcli)
// ---------------------------------------------------------------------------

void SettingsBackend::setWifiScanning(bool scanning)
{
    if (m_wifiScanning == scanning)
        return;
    m_wifiScanning = scanning;
    emit wifiScanningChanged();
}

void SettingsBackend::setWifiBusy(bool busy)
{
    if (m_wifiBusy == busy)
        return;
    m_wifiBusy = busy;
    emit wifiBusyChanged();
}

void SettingsBackend::scheduleWifiScan()
{
    QTimer::singleShot(900, this, [this]() {
        if (!m_wifiAvailable || !m_wifiEnabled)
            return;
        if (m_wifiListInFlight) {
            if (m_wifiAutoScanTries++ < 4)
                scheduleWifiScan();
            return;
        }
        startWifiListRequest(true);
    });
}

void SettingsBackend::refreshWifiProfiles()
{
    QProcess nm;
    nm.start(QStringLiteral("nmcli"),
             {QStringLiteral("-t"), QStringLiteral("-f"),
              QStringLiteral("UUID,NAME,TYPE"), QStringLiteral("connection"),
              QStringLiteral("show")});
    if (!nm.waitForFinished(700) || nm.exitStatus() != QProcess::NormalExit ||
        nm.exitCode() != 0) {
        nm.kill();
        return;
    }
    QHash<QString, QString> profiles;
    const QString out = QString::fromUtf8(nm.readAllStandardOutput());
    for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
        const QStringList f = parseTerseLine(line);
        if (f.size() < 3)
            continue;
        if (f.at(2) != QStringLiteral("802-11-wireless"))
            continue;
        const QString name = f.at(1);
        if (name.isEmpty() || name == QStringLiteral("--"))
            continue;
        profiles.insert(name, f.at(0));
    }
    m_wifiProfiles = profiles;
}

void SettingsBackend::startWifiListRequest(bool rescan)
{
    if (!m_wifiAvailable || !m_wifiEnabled || m_wifiListInFlight)
        return;
    m_wifiListInFlight = true;
    if (rescan)
        setWifiScanning(true);

    QProcess *p = new QProcess(this);
    QStringList args = {QStringLiteral("-w"), QStringLiteral("12"),
                        QStringLiteral("-t"), QStringLiteral("-f"),
                        QStringLiteral("IN-USE,SSID,SIGNAL,SECURITY"),
                        QStringLiteral("device"), QStringLiteral("wifi"),
                        QStringLiteral("list")};
    if (rescan)
        args << QStringLiteral("--rescan") << QStringLiteral("yes");
    p->start(QStringLiteral("nmcli"), args);
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, p, rescan](int code, QProcess::ExitStatus status) {
                const QString out = QString::fromUtf8(p->readAllStandardOutput());
                const QString err = QString::fromUtf8(p->readAllStandardError()).trimmed();
                p->deleteLater();
                m_wifiListInFlight = false;
                const bool ok = status == QProcess::NormalExit && code == 0;
                if (ok && m_wifiAvailable && m_wifiEnabled) {
                    refreshWifiProfiles();
                    applyWifiNetworks(out);
                    refreshWifiStatus();
                    m_wifiAutoScanTries = 0;
                } else if (rescan && m_wifiEnabled) {
                    if (err.contains(QStringLiteral("Scanning not allowed"), Qt::CaseInsensitive))
                        showNotice(QStringLiteral("Wi-Fi scan already in progress"));
                    else
                        showNotice(QStringLiteral("Wi-Fi scan failed"));
                }
                if (rescan)
                    setWifiScanning(false);
            });
}

void SettingsBackend::applyWifiNetworks(const QString &output)
{
    QHash<QString, QVariantMap> bySsid;
    for (const QString &line : output.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
        const QStringList f = parseTerseLine(line);
        if (f.size() < 4)
            continue;
        const bool inUse = f.at(0).trimmed() == QStringLiteral("*");
        const QString ssid = f.at(1);
        if (ssid.isEmpty() || ssid == QStringLiteral("--"))
            continue;
        const int signal = qBound(0, f.at(2).toInt(), 100);
        QString security = f.at(3).trimmed();
        if (security == QStringLiteral("--"))
            security.clear();
        QVariantMap row;
        row.insert(QStringLiteral("ssid"), ssid);
        row.insert(QStringLiteral("signal"), signal);
        row.insert(QStringLiteral("security"), security);
        row.insert(QStringLiteral("saved"), m_wifiProfiles.contains(ssid));
        row.insert(QStringLiteral("inUse"), inUse);
        row.insert(QStringLiteral("connected"),
                   (m_wifiConnected && ssid == m_wifiConnectedSsid) || inUse);
        auto it = bySsid.find(ssid);
        if (it == bySsid.end() || signal > it.value().value(QStringLiteral("signal")).toInt() || inUse)
            bySsid.insert(ssid, row);
    }

    QList<QVariantMap> rows = bySsid.values();
    std::sort(rows.begin(), rows.end(), [](const QVariantMap &a, const QVariantMap &b) {
        const bool ac = a.value(QStringLiteral("connected")).toBool();
        const bool bc = b.value(QStringLiteral("connected")).toBool();
        if (ac != bc)
            return ac;
        const int as = a.value(QStringLiteral("signal")).toInt();
        const int bs = b.value(QStringLiteral("signal")).toInt();
        if (as != bs)
            return as > bs;
        return a.value(QStringLiteral("ssid")).toString().compare(
                   b.value(QStringLiteral("ssid")).toString(), Qt::CaseInsensitive) < 0;
    });
    if (rows.size() > kMaxWifiNetworks)
        rows = rows.mid(0, kMaxWifiNetworks);

    QVariantList result;
    result.reserve(rows.size());
    for (const QVariantMap &row : rows)
        result.append(row);
    if (result != m_wifiNetworks) {
        m_wifiNetworks = result;
        emit wifiNetworksChanged();
    }
}

void SettingsBackend::refreshWifiStatus()
{
    if (!m_wifiAvailable) {
        if (m_wifiConnected || !m_wifiConnectedSsid.isEmpty()) {
            m_wifiConnected = false;
            m_wifiConnectedSsid.clear();
            emit wifiNetworksChanged();
        }
        return;
    }
    if (m_wifiStatusInFlight)
        return;
    m_wifiStatusInFlight = true;
    QProcess *nm = new QProcess(this);
    auto done = std::make_shared<bool>(false);
    auto finish = [this, nm, done]() {
        if (*done)
            return;
        *done = true;
        if (nm->state() != QProcess::NotRunning)
            nm->kill();
        const bool normalExit = nm->exitStatus() == QProcess::NormalExit;
        const int exitCode = nm->exitCode();
        const QString out = QString::fromUtf8(nm->readAllStandardOutput());
        nm->deleteLater();
        m_wifiStatusInFlight = false;
        if (!normalExit)
            return;
        if (exitCode != 0) {
            if (m_wifiConnected || !m_wifiConnectedSsid.isEmpty()) {
                m_wifiConnected = false;
                m_wifiConnectedSsid.clear();
                emit wifiNetworksChanged();
            }
            return;
        }
        QString state;
        QString connection;
        for (const QString &line : out.split(QLatin1Char('\n'), Qt::SkipEmptyParts)) {
            const int idx = line.indexOf(QLatin1Char(':'));
            if (idx <= 0)
                continue;
            const QString key = line.left(idx);
            const QString value = line.mid(idx + 1).trimmed();
            if (key == QStringLiteral("GENERAL.STATE"))
                state = value;
            else if (key == QStringLiteral("GENERAL.CONNECTION"))
                connection = value;
        }
        bool connected = state.contains(QStringLiteral("(connected)"));
        if (connection == QStringLiteral("--"))
            connection.clear();
        if (!connected)
            connection.clear();
        if (connected != m_wifiConnected || connection != m_wifiConnectedSsid) {
            m_wifiConnected = connected;
            m_wifiConnectedSsid = connection;
            if (!m_wifiNetworks.isEmpty()) {
                for (QVariant &value : m_wifiNetworks) {
                    QVariantMap row = value.toMap();
                    const bool rowConnected =
                        connected && row.value(QStringLiteral("ssid")).toString() == connection;
                    if (row.value(QStringLiteral("connected")).toBool() != rowConnected) {
                        row.insert(QStringLiteral("connected"), rowConnected);
                        value = row;
                    }
                }
            }
            emit wifiNetworksChanged();
        }
    };
    connect(nm, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, [finish](int, QProcess::ExitStatus) { finish(); });
    connect(nm, &QProcess::errorOccurred, this, [finish](QProcess::ProcessError err) {
        if (err == QProcess::FailedToStart)
            finish();
    });
    QTimer::singleShot(800, nm, [nm]() {
        if (nm->state() != QProcess::NotRunning)
            nm->kill();
    });
    nm->start(QStringLiteral("nmcli"),
              {QStringLiteral("-t"), QStringLiteral("-f"),
               QStringLiteral("GENERAL.STATE,GENERAL.CONNECTION"),
               QStringLiteral("device"), QStringLiteral("show"),
               QStringLiteral("wlan0")});
}

void SettingsBackend::scanWifi()
{
    if (!m_wifiAvailable) {
        showNotice(QStringLiteral("No Wi-Fi hardware detected"));
        return;
    }
    if (!m_wifiEnabled) {
        showNotice(QStringLiteral("Turn Wi-Fi on first"));
        return;
    }
    if (m_wifiListInFlight) {
        if (m_wifiScanning)
            return;
        QTimer::singleShot(350, this, &SettingsBackend::scanWifi);
        return;
    }
    startWifiListRequest(true);
}

void SettingsBackend::connectWifi(const QString &ssid, const QString &password)
{
    if (!m_wifiAvailable || !m_wifiEnabled) {
        showNotice(QStringLiteral("Wi-Fi is off"));
        return;
    }
    if (ssid.isEmpty()) {
        showNotice(QStringLiteral("No network selected"));
        return;
    }
    if (m_wifiBusy)
        return;
    setWifiBusy(true);
    showNotice(QStringLiteral("Connecting to ") + ssid + QStringLiteral("…"));

    QStringList args = {QStringLiteral("-w"), QStringLiteral("25"),
                        QStringLiteral("device"), QStringLiteral("wifi"),
                        QStringLiteral("connect"), ssid};
    if (!password.isEmpty())
        args << QStringLiteral("password") << password;
    args << QStringLiteral("ifname") << QStringLiteral("wlan0");

    QProcess *p = new QProcess(this);
    p->start(QStringLiteral("nmcli"), args);
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, p, ssid](int code, QProcess::ExitStatus status) {
                QString err = QString::fromUtf8(p->readAllStandardError()).trimmed();
                if (err.isEmpty())
                    err = QString::fromUtf8(p->readAllStandardOutput()).trimmed();
                p->deleteLater();
                if (status == QProcess::NormalExit && code == 0) {
                    showNotice(QStringLiteral("Connected to ") + ssid);
                } else if (err.contains(QStringLiteral("Secrets were required"), Qt::CaseInsensitive) ||
                           err.contains(QStringLiteral("password"), Qt::CaseInsensitive)) {
                    showNotice(QStringLiteral("Wrong password for ") + ssid);
                } else {
                    showNotice(QStringLiteral("Could not connect to ") + ssid);
                }
                setWifiBusy(false);
                refreshWifiProfiles();
                refreshWifiStatus();
                startWifiListRequest(false);
            });
}

void SettingsBackend::disconnectWifi()
{
    if (!m_wifiAvailable || !m_wifiEnabled || m_wifiBusy)
        return;
    setWifiBusy(true);
    showNotice(QStringLiteral("Disconnecting Wi-Fi…"));
    QProcess *p = new QProcess(this);
    p->start(QStringLiteral("nmcli"),
             {QStringLiteral("device"), QStringLiteral("disconnect"), QStringLiteral("wlan0")});
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, p](int code, QProcess::ExitStatus status) {
                p->deleteLater();
                if (status == QProcess::NormalExit && code == 0)
                    showNotice(QStringLiteral("Disconnected from Wi-Fi"));
                else
                    showNotice(QStringLiteral("Wi-Fi disconnect failed"));
                setWifiBusy(false);
                refreshWifiStatus();
                startWifiListRequest(false);
            });
}

void SettingsBackend::forgetWifi(const QString &ssid)
{
    if (!m_wifiAvailable || m_wifiBusy || ssid.isEmpty())
        return;
    QString uuid = m_wifiProfiles.value(ssid);
    if (uuid.isEmpty()) {
        refreshWifiProfiles();
        uuid = m_wifiProfiles.value(ssid);
    }
    if (uuid.isEmpty()) {
        showNotice(QStringLiteral("No saved profile for ") + ssid);
        return;
    }
    setWifiBusy(true);
    QProcess *p = new QProcess(this);
    p->start(QStringLiteral("nmcli"),
             {QStringLiteral("connection"), QStringLiteral("delete"),
              QStringLiteral("uuid"), uuid});
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [this, p, ssid](int code, QProcess::ExitStatus status) {
                p->deleteLater();
                if (status == QProcess::NormalExit && code == 0)
                    showNotice(QStringLiteral("Forgot ") + ssid);
                else
                    showNotice(QStringLiteral("Could not forget ") + ssid);
                setWifiBusy(false);
                refreshWifiProfiles();
                refreshWifiStatus();
                startWifiListRequest(false);
            });
}

void SettingsBackend::setWifiEnabled(bool enabled)
{
    if (!m_wifiAvailable) {
        showNotice(QStringLiteral("No Wi-Fi hardware detected"));
        return;
    }
    if (enabled == m_wifiEnabled)
        return;
    QString err;
    if (!callShell(QStringLiteral("SetWifiEnabled"), QVariantList() << enabled, &err)) {
        showNotice(QStringLiteral("Wi-Fi: ") + err);
        return;
    }
    m_wifiEnabled = enabled;
    emit wirelessChanged();
    if (enabled) {
        m_wifiAutoScanTries = 0;
        scheduleWifiScan();
    } else {
        setWifiScanning(false);
        m_wifiConnected = false;
        m_wifiConnectedSsid.clear();
        if (!m_wifiNetworks.isEmpty()) {
            m_wifiNetworks.clear();
            emit wifiNetworksChanged();
        }
    }
}

// ---------------------------------------------------------------------------
// Bluetooth management (BlueZ over the system D-Bus)
// ---------------------------------------------------------------------------

bool SettingsBackend::bluezAvailable() const
{
    QDBusConnection bus = QDBusConnection::systemBus();
    return bus.isConnected() && bus.interface() &&
           bus.interface()->isServiceRegistered(kBluezService);
}

QString SettingsBackend::bluetoothAdapterPath() const
{
    QDir dir(QStringLiteral("/sys/class/bluetooth"));
    const QStringList hcis = dir.entryList(QStringList() << QStringLiteral("hci*"),
                                           QDir::AllEntries | QDir::NoDotAndDotDot,
                                           QDir::Name);
    if (hcis.isEmpty())
        return QString();
    return QStringLiteral("/org/bluez/") + hcis.first();
}

bool SettingsBackend::bluetoothPowered(bool *known) const
{
    if (known)
        *known = false;
    if (!bluezAvailable())
        return false;
    const QString adapter = bluetoothAdapterPath();
    if (adapter.isEmpty())
        return false;
    QDBusConnection bus = QDBusConnection::systemBus();
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, adapter, QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    msg << QStringLiteral("org.bluez.Adapter1") << QStringLiteral("Powered");
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 500);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return false;
    QVariant v = reply.arguments().at(0);
    if (v.metaType() == QMetaType::fromType<QDBusVariant>())
        v = v.value<QDBusVariant>().variant();
    else if (v.canConvert<QDBusVariant>())
        v = v.value<QDBusVariant>().variant();
    if (known)
        *known = true;
    return v.toBool();
}

void SettingsBackend::setBluetoothScanning(bool scanning)
{
    if (m_bluetoothScanning == scanning)
        return;
    m_bluetoothScanning = scanning;
    emit bluetoothScanningChanged();
}

void SettingsBackend::setBluetoothBusy(bool busy)
{
    if (m_bluetoothBusy == busy)
        return;
    m_bluetoothBusy = busy;
    emit bluetoothBusyChanged();
}

void SettingsBackend::ensureBluetoothAgent()
{
    if (m_btAgentRegistered || !bluezAvailable())
        return;
    QDBusConnection bus = QDBusConnection::systemBus();
    if (!m_btAgent) {
        m_btAgent = new VixenBtAgent(this);
        if (!bus.registerVirtualObject(kBluezAgentPath, m_btAgent,
                                       QDBusConnection::SingleNode)) {
            qWarning("Settings: could not register BlueZ agent object");
        }
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, QStringLiteral("/org/bluez"),
        QStringLiteral("org.bluez.AgentManager1"), QStringLiteral("RegisterAgent"));
    msg << QVariant::fromValue(QDBusObjectPath(kBluezAgentPath))
        << QStringLiteral("NoInputNoOutput");
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 1500);
    if (reply.type() == QDBusMessage::ReplyMessage ||
        reply.errorName() == QStringLiteral("org.bluez.Error.AlreadyExists")) {
        m_btAgentRegistered = true;
        QDBusMessage def = QDBusMessage::createMethodCall(
            kBluezService, QStringLiteral("/org/bluez"),
            QStringLiteral("org.bluez.AgentManager1"), QStringLiteral("RequestDefaultAgent"));
        def << QVariant::fromValue(QDBusObjectPath(kBluezAgentPath));
        bus.call(def, QDBus::Block, 1000);
    } else {
        qWarning("Settings: BlueZ RegisterAgent failed: %s %s",
                 qPrintable(reply.errorName()), qPrintable(reply.errorMessage()));
    }
}

void SettingsBackend::refreshBluetoothDevices()
{
    if (!m_bluetoothAvailable || !m_bluetoothEnabled) {
        if (!m_bluetoothDevices.isEmpty()) {
            m_bluetoothDevices.clear();
            emit bluetoothDevicesChanged();
        }
        return;
    }
    const QString adapterPath = bluetoothAdapterPath();
    if (adapterPath.isEmpty() || !bluezAvailable())
        return;

    QDBusConnection bus = QDBusConnection::systemBus();
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, QStringLiteral("/"),
        QStringLiteral("org.freedesktop.DBus.ObjectManager"),
        QStringLiteral("GetManagedObjects"));
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 1500);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return;

    QString adapterName;
    QString adapterAddress;
    QList<QVariantMap> devices;
    const QDBusArgument arg = reply.arguments().at(0).value<QDBusArgument>();
    arg.beginMap();
    while (!arg.atEnd()) {
        arg.beginMapEntry();
        QDBusObjectPath path;
        arg >> path;
        const QString objPath = path.path();
        arg.beginMap();
        while (!arg.atEnd()) {
            arg.beginMapEntry();
            QString iface;
            QVariantMap props;
            arg >> iface >> props;
            if (iface == QStringLiteral("org.bluez.Adapter1") && objPath == adapterPath) {
                adapterName = props.value(QStringLiteral("Alias")).toString();
                if (adapterName.isEmpty())
                    adapterName = props.value(QStringLiteral("Name")).toString();
                adapterAddress = props.value(QStringLiteral("Address")).toString();
            } else if (iface == QStringLiteral("org.bluez.Device1") &&
                       objPath.startsWith(adapterPath + QStringLiteral("/dev_"))) {
                const QString address = props.value(QStringLiteral("Address")).toString();
                QString name = props.value(QStringLiteral("Alias")).toString();
                if (name.isEmpty())
                    name = props.value(QStringLiteral("Name")).toString();
                const bool paired = props.value(QStringLiteral("Paired")).toBool();
                const bool connected = props.value(QStringLiteral("Connected")).toBool();
                const bool trusted = props.value(QStringLiteral("Trusted")).toBool();
                const QString icon = props.value(QStringLiteral("Icon")).toString();
                QString macLike = address;
                macLike.replace(QLatin1Char(':'), QLatin1Char('-'));
                if (name.isEmpty())
                    name = address;
                if (!paired && !connected &&
                    (name.compare(address, Qt::CaseInsensitive) == 0 ||
                     name.compare(macLike, Qt::CaseInsensitive) == 0)) {
                    arg.endMapEntry();
                    continue;
                }
                QVariantMap row;
                row.insert(QStringLiteral("address"), address);
                row.insert(QStringLiteral("name"), name);
                row.insert(QStringLiteral("paired"), paired);
                row.insert(QStringLiteral("connected"), connected);
                row.insert(QStringLiteral("trusted"), trusted);
                row.insert(QStringLiteral("icon"), icon);
                row.insert(QStringLiteral("kind"), bluetoothKind(icon));
                row.insert(QStringLiteral("hasRssi"), props.contains(QStringLiteral("RSSI")));
                row.insert(QStringLiteral("rssi"), props.value(QStringLiteral("RSSI")).toInt());
                devices.append(row);
            }
            arg.endMapEntry();
        }
        arg.endMap();
        arg.endMapEntry();
    }
    arg.endMap();

    std::sort(devices.begin(), devices.end(), [](const QVariantMap &a, const QVariantMap &b) {
        const bool ac = a.value(QStringLiteral("connected")).toBool();
        const bool bc = b.value(QStringLiteral("connected")).toBool();
        if (ac != bc)
            return ac;
        const bool ap = a.value(QStringLiteral("paired")).toBool();
        const bool bp = b.value(QStringLiteral("paired")).toBool();
        if (ap != bp)
            return ap;
        const int ar = a.value(QStringLiteral("hasRssi")).toBool()
                           ? a.value(QStringLiteral("rssi")).toInt() : -999;
        const int br = b.value(QStringLiteral("hasRssi")).toBool()
                           ? b.value(QStringLiteral("rssi")).toInt() : -999;
        if (ar != br)
            return ar > br;
        return a.value(QStringLiteral("name")).toString().compare(
                   b.value(QStringLiteral("name")).toString(), Qt::CaseInsensitive) < 0;
    });

    QVariantList result;
    result.reserve(devices.size());
    for (const QVariantMap &row : devices)
        result.append(row);
    bool changed = result != m_bluetoothDevices;

    if (adapterName != m_bluetoothAdapterName) {
        m_bluetoothAdapterName = adapterName;
        changed = true;
    }
    if (adapterAddress != m_bluetoothAdapterAddress) {
        m_bluetoothAdapterAddress = adapterAddress;
        changed = true;
    }
    if (changed) {
        m_bluetoothDevices = result;
        emit bluetoothDevicesChanged();
    }
}

void SettingsBackend::scanBluetooth()
{
    if (!m_bluetoothAvailable) {
        showNotice(QStringLiteral("No Bluetooth hardware detected"));
        return;
    }
    if (!m_bluetoothEnabled) {
        showNotice(QStringLiteral("Turn Bluetooth on first"));
        return;
    }
    const QString adapterPath = bluetoothAdapterPath();
    if (adapterPath.isEmpty() || !bluezAvailable()) {
        showNotice(QStringLiteral("Bluetooth service unavailable"));
        return;
    }
    ensureBluetoothAgent();
    QDBusConnection bus = QDBusConnection::systemBus();
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, adapterPath, QStringLiteral("org.bluez.Adapter1"),
        QStringLiteral("StartDiscovery"));
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 2000);
    if (reply.type() != QDBusMessage::ReplyMessage &&
        reply.errorName() != QStringLiteral("org.bluez.Error.InProgress")) {
        showNotice(QStringLiteral("Bluetooth scan failed"));
        return;
    }
    setBluetoothScanning(true);
    m_btScanTimer->start(20000);
    refreshBluetoothDevices();
}

void SettingsBackend::stopBluetoothScan()
{
    if (!m_bluetoothScanning)
        return;
    const QString adapterPath = bluetoothAdapterPath();
    if (!adapterPath.isEmpty() && bluezAvailable()) {
        QDBusMessage msg = QDBusMessage::createMethodCall(
            kBluezService, adapterPath, QStringLiteral("org.bluez.Adapter1"),
            QStringLiteral("StopDiscovery"));
        QDBusConnection::systemBus().call(msg, QDBus::Block, 1500);
    }
    if (m_btScanTimer)
        m_btScanTimer->stop();
    setBluetoothScanning(false);
    refreshBluetoothDevices();
}

void SettingsBackend::setBluetoothTrusted(const QString &devicePath)
{
    if (!bluezAvailable())
        return;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, devicePath, QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Set"));
    msg << QStringLiteral("org.bluez.Device1") << QStringLiteral("Trusted")
        << QVariant::fromValue(QDBusVariant(true));
    QDBusConnection::systemBus().call(msg, QDBus::Block, 1000);
}

QString SettingsBackend::dbusErrorText(const QDBusError &error)
{
    if (!error.message().isEmpty())
        return error.message();
    return error.name();
}

void SettingsBackend::openBluetoothConnection(const QString &devicePath, const QString &name)
{
    setBluetoothTrusted(devicePath);
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, devicePath, QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Connect"));
    QDBusPendingCallWatcher *watcher = new QDBusPendingCallWatcher(
        QDBusConnection::systemBus().asyncCall(msg, 30000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
            [this, watcher, name](QDBusPendingCallWatcher *w) {
                watcher->deleteLater();
                if (w->isError()) {
                    const QString errName = w->error().name();
                    const QString errMsg = w->error().message();
                    if (errName == QStringLiteral("org.bluez.Error.AlreadyConnected")) {
                        showNotice(QStringLiteral("Connected to ") + name);
                    } else if (errMsg.contains(QStringLiteral("profile"), Qt::CaseInsensitive)) {
                        showNotice(QStringLiteral("Paired with ") + name +
                                   QStringLiteral(" (no supported profile)"));
                    } else {
                        showNotice(QStringLiteral("Connection to ") + name + QStringLiteral(" failed"));
                    }
                } else {
                    showNotice(QStringLiteral("Connected to ") + name);
                }
                setBluetoothBusy(false);
                refreshBluetoothDevices();
            });
}

void SettingsBackend::connectBluetooth(const QString &address)
{
    if (!m_bluetoothAvailable || !m_bluetoothEnabled) {
        showNotice(QStringLiteral("Bluetooth is off"));
        return;
    }
    if (address.isEmpty() || m_bluetoothBusy)
        return;
    const QString adapterPath = bluetoothAdapterPath();
    if (adapterPath.isEmpty() || !bluezAvailable()) {
        showNotice(QStringLiteral("Bluetooth service unavailable"));
        return;
    }
    ensureBluetoothAgent();
    const QString devicePath = adapterPath + QStringLiteral("/dev_") +
                               QString(address).replace(QLatin1Char(':'), QLatin1Char('_'));
    bool paired = false;
    QString name = address;
    for (const QVariant &value : m_bluetoothDevices) {
        const QVariantMap row = value.toMap();
        if (row.value(QStringLiteral("address")).toString().compare(
                address, Qt::CaseInsensitive) == 0) {
            paired = row.value(QStringLiteral("paired")).toBool();
            name = row.value(QStringLiteral("name")).toString();
            break;
        }
    }
    setBluetoothBusy(true);
    if (paired) {
        showNotice(QStringLiteral("Connecting to ") + name + QStringLiteral("…"));
        openBluetoothConnection(devicePath, name);
        return;
    }
    showNotice(QStringLiteral("Pairing with ") + name + QStringLiteral("…"));
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, devicePath, QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Pair"));
    QDBusPendingCallWatcher *watcher = new QDBusPendingCallWatcher(
        QDBusConnection::systemBus().asyncCall(msg, 60000), this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this,
            [this, watcher, devicePath, name](QDBusPendingCallWatcher *w) {
                watcher->deleteLater();
                if (w->isError()) {
                    const QString errName = w->error().name();
                    if (errName != QStringLiteral("org.bluez.Error.AlreadyExists") &&
                        errName != QStringLiteral("org.bluez.Error.AlreadyConnected") &&
                        errName != QStringLiteral("org.bluez.Error.InProgress")) {
                        showNotice(QStringLiteral("Pairing with ") + name + QStringLiteral(" failed"));
                        setBluetoothBusy(false);
                        refreshBluetoothDevices();
                        return;
                    }
                }
                showNotice(QStringLiteral("Paired with ") + name + QStringLiteral("; connecting…"));
                openBluetoothConnection(devicePath, name);
            });
}

void SettingsBackend::disconnectBluetooth(const QString &address)
{
    if (!m_bluetoothAvailable || !m_bluetoothEnabled || m_bluetoothBusy || address.isEmpty())
        return;
    const QString adapterPath = bluetoothAdapterPath();
    if (adapterPath.isEmpty() || !bluezAvailable())
        return;
    const QString devicePath = adapterPath + QStringLiteral("/dev_") +
                               QString(address).replace(QLatin1Char(':'), QLatin1Char('_'));
    setBluetoothBusy(true);
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, devicePath, QStringLiteral("org.bluez.Device1"),
        QStringLiteral("Disconnect"));
    const QDBusMessage reply = QDBusConnection::systemBus().call(msg, QDBus::Block, 5000);
    if (reply.type() == QDBusMessage::ReplyMessage)
        showNotice(QStringLiteral("Disconnected Bluetooth device"));
    else
        showNotice(QStringLiteral("Bluetooth disconnect failed"));
    setBluetoothBusy(false);
    refreshBluetoothDevices();
}

void SettingsBackend::forgetBluetooth(const QString &address)
{
    if (!m_bluetoothAvailable || m_bluetoothBusy || address.isEmpty())
        return;
    const QString adapterPath = bluetoothAdapterPath();
    if (adapterPath.isEmpty() || !bluezAvailable())
        return;
    const QString devicePath = adapterPath + QStringLiteral("/dev_") +
                               QString(address).replace(QLatin1Char(':'), QLatin1Char('_'));
    setBluetoothBusy(true);
    QDBusMessage msg = QDBusMessage::createMethodCall(
        kBluezService, adapterPath, QStringLiteral("org.bluez.Adapter1"),
        QStringLiteral("RemoveDevice"));
    msg << QVariant::fromValue(QDBusObjectPath(devicePath));
    const QDBusMessage reply = QDBusConnection::systemBus().call(msg, QDBus::Block, 3000);
    if (reply.type() == QDBusMessage::ReplyMessage)
        showNotice(QStringLiteral("Forgot Bluetooth device"));
    else
        showNotice(QStringLiteral("Could not remove Bluetooth device"));
    setBluetoothBusy(false);
    refreshBluetoothDevices();
}

void SettingsBackend::setBluetoothEnabled(bool enabled)
{
    if (!m_bluetoothAvailable) {
        showNotice(QStringLiteral("No Bluetooth hardware detected"));
        return;
    }
    if (enabled == m_bluetoothEnabled)
        return;
    QString err;
    if (!callShell(QStringLiteral("SetBluetoothEnabled"), QVariantList() << enabled, &err)) {
        showNotice(QStringLiteral("Bluetooth: ") + err);
        return;
    }
    m_bluetoothEnabled = enabled;
    emit wirelessChanged();
    if (enabled) {
        QTimer::singleShot(1200, this, [this]() {
            if (!m_bluetoothEnabled)
                return;
            ensureBluetoothAgent();
            refreshBluetoothDevices();
            scanBluetooth();
        });
    } else {
        setBluetoothScanning(false);
        if (m_btScanTimer)
            m_btScanTimer->stop();
        if (!m_bluetoothDevices.isEmpty()) {
            m_bluetoothDevices.clear();
            emit bluetoothDevicesChanged();
        }
    }
}

// ---------------------------------------------------------------------------
// Periodic system poll
// ---------------------------------------------------------------------------

void SettingsBackend::poll()
{
    m_pollCount++;
    refreshDebugState();

    // Battery telemetry is read off the UI thread: some target kernels'
    // fuel-gauge SRAM accessors can block for seconds on individual sysfs
    // attributes (e.g. temp), which must never stall the Settings UI.
    pollBatteryAsync();

    // Display brightness (generic backlight sysfs or YMP-A1 LED node).
    QString brightnessPath = QStringLiteral("/sys/class/leds/lcd-backlight/brightness");
    QString maxBrightnessPath = QStringLiteral("/sys/class/leds/lcd-backlight/max_brightness");
    if (!QFileInfo::exists(brightnessPath)) {
        const QDir bl(QStringLiteral("/sys/class/backlight"));
        const QStringList entries = bl.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
        for (const QString &entry : entries) {
            const QString b = bl.filePath(entry);
            if (QFileInfo::exists(b + QStringLiteral("/brightness"))) {
                brightnessPath = b + QStringLiteral("/brightness");
                maxBrightnessPath = b + QStringLiteral("/max_brightness");
                break;
            }
        }
    }
    const int raw = readTextFile(brightnessPath).toInt();
    const int maxv = readTextFile(maxBrightnessPath).toInt();
    if (maxv > 0) {
        const int b = qBound(5, qRound(raw * 100.0 / maxv), 100);
        if (b != m_brightness) {
            m_brightness = b;
            emit brightnessChanged();
        }
    }

    // Idle timeout and Home/Apps layout persisted by VixenSystem in Vixen/vixen-shell.
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    const int timeout = qBound(0, shellSettings.value(QStringLiteral("idleTimeoutSeconds"), 60).toInt(), 3600);
    if (timeout != m_idleTimeoutSeconds) {
        m_idleTimeoutSeconds = timeout;
        emit idleTimeoutChanged();
    }
    const int homeShortcuts = qBound(1, shellSettings.value(QStringLiteral("homeShortcutCount"), 6).toInt(), 7);
    if (homeShortcuts != m_homeShortcutCount) {
        m_homeShortcutCount = homeShortcuts;
        emit homeLayoutChanged();
    }
    const bool statusBattery = shellSettings.value(QStringLiteral("statusBarBatteryPercentage"), true).toBool();
    const bool statusVolume = shellSettings.value(QStringLiteral("statusBarVolumeIndicator"), true).toBool();
    if (statusBattery != m_statusBarBatteryPercentage || statusVolume != m_statusBarVolumeIndicator) {
        m_statusBarBatteryPercentage = statusBattery;
        m_statusBarVolumeIndicator = statusVolume;
        emit statusBarSettingsChanged();
    }

    // Wi-Fi hardware presence and radio state. The WMT kernel device exists
    // even when the radio is powered down (CONNSYS on-demand model), so use it
    // as the hardware-present signal and the persisted shell preference while
    // wlan0 is absent; otherwise the toggle would be disabled before it can
    // power the radio up.
    bool wifiAvail = false;
    const QStringList netEntries = QDir(QStringLiteral("/sys/class/net")).entryList(
        QStringList() << QStringLiteral("wlan*"), QDir::AllEntries | QDir::NoDotAndDotDot);
    const bool wlanPresent = !netEntries.isEmpty();
    const bool wifiHw = wlanPresent ||
                        QFile::exists(QStringLiteral("/dev/wmtWifi")) ||
                        QFile::exists(QStringLiteral("/dev/wmtdetect"));
    wifiAvail = wifiHw;
    bool wifiOn = false;
    if (wifiAvail) {
        if (wlanPresent) {
            bool enabledKnown = false;
            const bool nmOn = networkManagerWirelessEnabled(&enabledKnown);
            wifiOn = enabledKnown ? nmOn : true;
        } else {
            shellSettings.sync();
            wifiOn = shellSettings.value(QStringLiteral("wifiEnabled"), false).toBool();
        }
    }
    if (wifiAvail != m_wifiAvailable || wifiOn != m_wifiEnabled) {
        const bool becameOn = wifiOn && !m_wifiEnabled;
        m_wifiAvailable = wifiAvail;
        m_wifiEnabled = wifiOn;
        emit wirelessChanged();
        if (becameOn) {
            m_wifiAutoScanTries = 0;
            scheduleWifiScan();
        }
    }
    if (m_wifiAvailable && m_wifiEnabled) {
        refreshWifiStatus();
        m_wifiPollCount++;
        if (m_wifiNetworks.isEmpty() && !m_wifiListInFlight) {
            scheduleWifiScan();
        } else if (!m_wifiListInFlight && !m_wifiScanning && m_wifiPollCount % 4 == 0) {
            startWifiListRequest(false);
        }
    } else if (!m_wifiNetworks.isEmpty() || m_wifiConnected || !m_wifiConnectedSsid.isEmpty()) {
        m_wifiConnected = false;
        m_wifiConnectedSsid.clear();
        m_wifiNetworks.clear();
        setWifiScanning(false);
        emit wifiNetworksChanged();
    }

    // Bluetooth hardware presence and power state (BlueZ is authoritative).
    // As with Wi-Fi, the CONNSYS STP BT node exists while the on-demand
    // Bluetooth daemon is stopped, so keep the toggle available and fall back
    // to the persisted shell preference until hci0/rfkill appears.
    bool btAvail = false;
    const QStringList hci = QDir(QStringLiteral("/sys/class/bluetooth")).entryList(
        QStringList() << QStringLiteral("hci*"), QDir::AllEntries | QDir::NoDotAndDotDot);
    if (!hci.isEmpty()) {
        btAvail = true;
    }
    const QDir rfkillDir(QStringLiteral("/sys/class/rfkill"));
    const QStringList rfkillEntries = rfkillDir.entryList(
        QStringList() << QStringLiteral("rfkill*"), QDir::AllEntries | QDir::NoDotAndDotDot);
    bool rfkillBtFound = false;
    bool rfkillBtOn = false;
    for (const QString &entry : rfkillEntries) {
        const QString base = QStringLiteral("/sys/class/rfkill/") + entry;
        if (readTextFile(base + QStringLiteral("/type")).compare(QStringLiteral("bluetooth"), Qt::CaseInsensitive) != 0)
            continue;
        rfkillBtFound = true;
        btAvail = true;
        if (readTextFile(base + QStringLiteral("/soft")) == QStringLiteral("0") &&
            readTextFile(base + QStringLiteral("/hard")) == QStringLiteral("0"))
            rfkillBtOn = true;
    }
    const bool btHw = !hci.isEmpty() || rfkillBtFound ||
                      QFile::exists(QStringLiteral("/dev/stpbt")) ||
                      QFile::exists(QStringLiteral("/dev/wmtdetect"));
    btAvail = btAvail || btHw;
    bool btOn = false;
    if (btAvail) {
        bool poweredKnown = false;
        const bool powered = bluetoothPowered(&poweredKnown);
        if (poweredKnown)
            btOn = powered;
        else if (rfkillBtFound)
            btOn = rfkillBtOn;
        else if (!hci.isEmpty())
            btOn = true;
        else {
            shellSettings.sync();
            btOn = shellSettings.value(QStringLiteral("bluetoothEnabled"), false).toBool();
        }
    }
    if (btAvail != m_bluetoothAvailable || btOn != m_bluetoothEnabled) {
        const bool becameOn = btOn && !m_bluetoothEnabled;
        m_bluetoothAvailable = btAvail;
        m_bluetoothEnabled = btOn;
        emit wirelessChanged();
        if (becameOn && m_btAgentRegistered == false)
            ensureBluetoothAgent();
    }
    if (m_bluetoothAvailable && m_bluetoothEnabled) {
        if (!m_btAgentRegistered)
            ensureBluetoothAgent();
        m_btPollCount++;
        if (m_bluetoothScanning || m_btPollCount % 2 == 0)
            refreshBluetoothDevices();
    } else if (!m_bluetoothDevices.isEmpty() || m_bluetoothScanning) {
        if (m_bluetoothScanning) {
            if (m_btScanTimer)
                m_btScanTimer->stop();
            setBluetoothScanning(false);
        }
        m_bluetoothDevices.clear();
        emit bluetoothDevicesChanged();
    }
    if (!m_bluetoothAvailable) {
        m_bluetoothAdapterName.clear();
        m_bluetoothAdapterAddress.clear();
    }
}

void SettingsBackend::setBrightness(int percent)
{
    percent = qBound(5, percent, 100);
    QString err;
    if (!callShell(QStringLiteral("SetBrightness"), QVariantList() << percent, &err)) {
        showNotice(QStringLiteral("Brightness: ") + err);
        return;
    }
    if (percent != m_brightness) {
        m_brightness = percent;
        emit brightnessChanged();
    }
}

void SettingsBackend::setIdleTimeout(int seconds)
{
    seconds = qBound(0, seconds, 3600);
    QString err;
    if (!callShell(QStringLiteral("SetIdleTimeout"), QVariantList() << seconds, &err)) {
        showNotice(QStringLiteral("Screen timeout: ") + err);
        return;
    }
    if (seconds != m_idleTimeoutSeconds) {
        m_idleTimeoutSeconds = seconds;
        emit idleTimeoutChanged();
    }
}

void SettingsBackend::setHomeShortcutCount(int count)
{
    count = qBound(1, count, 7);
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    shellSettings.sync();
    QStringList pinned = shellSettings.contains(QStringLiteral("pinnedApps"))
            ? shellSettings.value(QStringLiteral("pinnedApps")).toStringList()
            : defaultPinnedAppIds();
    if (pinned.size() > count)
        pinned = pinned.mid(0, count);
    shellSettings.setValue(QStringLiteral("homeShortcutCount"), count);
    shellSettings.setValue(QStringLiteral("pinnedApps"), pinned);
    shellSettings.sync();
    m_homeShortcutCount = count;
    emit homeLayoutChanged();
    QString err;
    callShell(QStringLiteral("RefreshHomeLayout"), QVariantList(), &err);
}

void SettingsBackend::resetHomeLayout()
{
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    shellSettings.setValue(QStringLiteral("homeShortcutCount"), 6);
    shellSettings.setValue(QStringLiteral("pinnedApps"), defaultPinnedAppIds());
    shellSettings.sync();
    m_homeShortcutCount = 6;
    emit homeLayoutChanged();
    QString err;
    callShell(QStringLiteral("RefreshHomeLayout"), QVariantList(), &err);
    showNotice(QStringLiteral("Home layout reset to default"));
}

void SettingsBackend::setStatusBarBatteryPercentage(bool enabled)
{
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    shellSettings.setValue(QStringLiteral("statusBarBatteryPercentage"), enabled);
    shellSettings.sync();
    if (enabled != m_statusBarBatteryPercentage) {
        m_statusBarBatteryPercentage = enabled;
        emit statusBarSettingsChanged();
    }
    QString err;
    callShell(QStringLiteral("RefreshStatusBar"), QVariantList(), &err);
}

void SettingsBackend::setStatusBarVolumeIndicator(bool enabled)
{
    QSettings shellSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"));
    shellSettings.setValue(QStringLiteral("statusBarVolumeIndicator"), enabled);
    shellSettings.sync();
    if (enabled != m_statusBarVolumeIndicator) {
        m_statusBarVolumeIndicator = enabled;
        emit statusBarSettingsChanged();
    }
    QString err;
    callShell(QStringLiteral("RefreshStatusBar"), QVariantList(), &err);
}

void SettingsBackend::showManageAppsPlaceholder()
{
    showNotice(QStringLiteral("Manage apps is a placeholder for now"));
}

void SettingsBackend::showInstallAppsPlaceholder()
{
    showNotice(QStringLiteral("Install apps is a placeholder for now"));
}

void SettingsBackend::refreshHostApps()
{
    QString err;
    const QVariant data = callShellData(QStringLiteral("GetHostApps"), QVariantList(), &err);
    QVariantList list;
    if (data.isValid()) {
        const QJsonDocument doc = QJsonDocument::fromJson(data.toString().toUtf8());
        if (doc.isObject()) {
            const QJsonArray apps = doc.object().value(QStringLiteral("apps")).toArray();
            for (const QJsonValue &v : apps) {
                const QJsonObject o = v.toObject();
                QVariantMap m;
                m.insert(QStringLiteral("appId"), o.value(QStringLiteral("appId")).toString());
                m.insert(QStringLiteral("desktopId"), o.value(QStringLiteral("desktopId")).toString());
                m.insert(QStringLiteral("title"), o.value(QStringLiteral("title")).toString());
                m.insert(QStringLiteral("description"), o.value(QStringLiteral("description")).toString());
                m.insert(QStringLiteral("iconSource"), o.value(QStringLiteral("iconSource")).toString());
                m.insert(QStringLiteral("added"), o.value(QStringLiteral("added")).toBool());
                list.append(m);
            }
        }
    }
    if (list != m_hostApps) {
        m_hostApps = list;
        emit hostAppsChanged();
    }
}

void SettingsBackend::addHostApp(const QString &appId)
{
    QString err;
    if (!callShell(QStringLiteral("AddHostApp"), QVariantList() << appId, &err)) {
        showNotice(QStringLiteral("Add app: ") + err);
        return;
    }
    refreshHostApps();
    showNotice(QStringLiteral("App added to the app list"));
}

void SettingsBackend::removeHostApp(const QString &appId)
{
    QString err;
    if (!callShell(QStringLiteral("RemoveHostApp"), QVariantList() << appId, &err)) {
        showNotice(QStringLiteral("Remove app: ") + err);
        return;
    }
    refreshHostApps();
    showNotice(QStringLiteral("App removed from the app list"));
}

void SettingsBackend::setAccent(const QString &name)
{
    applyTheme(name, m_theme.backgroundName);
}

void SettingsBackend::setBackground(const QString &name)
{
    applyTheme(m_theme.accentName, name);
}

void SettingsBackend::applyTheme(const QString &accent, const QString &background)
{
    const QString cleanAccent = vixenNormalizeAccent(accent);
    const QString cleanBackground = vixenNormalizeBackground(background);
    const QString storedAccent = vixenNormalizeAccent(
        m_themeSettings->value(QStringLiteral("accent"), QStringLiteral("orange")).toString());
    const QString storedBackground = vixenNormalizeBackground(
        m_themeSettings->value(QStringLiteral("background"), QStringLiteral("accent")).toString());
    const bool changed = cleanAccent != storedAccent || cleanBackground != storedBackground ||
                         cleanAccent != m_theme.accentName || cleanBackground != m_theme.backgroundName;
    if (!changed)
        return;
    m_themeSettings->setValue(QStringLiteral("accent"), cleanAccent);
    m_themeSettings->setValue(QStringLiteral("background"), cleanBackground);
    m_themeSettings->sync();
    m_theme = vixenMakeTheme(cleanAccent, cleanBackground);
    m_accentBackgroundColor = vixenAccentBackgroundColorFor(cleanAccent);
    m_lightBackgroundColor = vixenLightBackgroundColorFor(cleanAccent);
    emit themeChanged();
}

void SettingsBackend::setWallpaper(const QString &value)
{
    applyWallpaper(value);
}

void SettingsBackend::applyWallpaper(const QString &value)
{
    QString clean = value.trimmed();
    if (clean.isEmpty())
        clean = QStringLiteral("none");
    if (clean.startsWith(QLatin1String("file://")))
        clean = QUrl(clean).toLocalFile();
    if (clean.startsWith(QLatin1Char('/')))
        clean = QFileInfo(clean).absoluteFilePath();
    const QString source = resolveWallpaperSource(clean);
    if (clean != QLatin1String("none") && source.isEmpty()) {
        showNotice(QStringLiteral("Wallpaper not found"));
        return;
    }
    if (clean == m_wallpaper) {
        if (source != m_wallpaperSource) {
            m_wallpaperSource = source;
            emit themeChanged();
        }
        return;
    }
    m_wallpaper = clean;
    m_wallpaperSource = source;
    m_themeSettings->setValue(QStringLiteral("wallpaper"), clean);
    m_themeSettings->sync();
    emit themeChanged();
}

QString SettingsBackend::defaultWallpaperBrowsePath() const
{
    QStringList mediaBases = {
        QStringLiteral("/run/media/root"),
        QStringLiteral("/media/root")
    };
    const QString user = qEnvironmentVariable("USER");
    if (!user.isEmpty()) {
        mediaBases.append(QStringLiteral("/run/media/") + user);
        mediaBases.append(QStringLiteral("/media/") + user);
    }
    for (const QString &base : mediaBases) {
        QDir dir(base);
        if (!dir.exists())
            continue;
        const QFileInfoList vols = dir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
        for (const QFileInfo &fi : vols) {
            const QString canonical = fi.canonicalFilePath();
            if (!canonical.isEmpty())
                return canonical;
        }
    }
    const QString pictures = QDir::homePath() + QStringLiteral("/Pictures");
    if (QDir(pictures).exists())
        return pictures;
    return QDir::homePath();
}

void SettingsBackend::refreshSavedWallpapers()
{
    const QString dirPath = vixenConfigDir() + QStringLiteral("/wallpapers");
    QVariantList list;
    const QFileInfoList files = QDir(dirPath).entryInfoList(
        QStringList() << QStringLiteral("wallpaper-*.png"),
        QDir::Files, QDir::Name | QDir::Reversed);
    for (int i = 0; i < files.size() && i < 2; ++i) {
        const QFileInfo &fi = files.at(i);
        QVariantMap entry;
        entry.insert(QStringLiteral("path"), fi.absoluteFilePath());
        entry.insert(QStringLiteral("name"), fi.fileName());
        entry.insert(QStringLiteral("url"), QUrl::fromLocalFile(fi.absoluteFilePath()).toString());
        entry.insert(QStringLiteral("label"), QStringLiteral("Recent %1").arg(i + 1));
        list.append(entry);
    }
    if (list != m_savedWallpapers) {
        m_savedWallpapers = list;
        emit savedWallpapersChanged();
    }
}

QString SettingsBackend::saveCustomWallpaper(const QImage &image)
{
    if (image.isNull())
        return QString();
    const QImage output = image.scaled(720, 1280, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
                               .convertToFormat(QImage::Format_RGB32);
    const QString dirPath = vixenConfigDir() + QStringLiteral("/wallpapers");
    if (!QDir().mkpath(dirPath))
        return QString();
    const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyyMMdd-HHmmss-zzz"));
    QString outPath = dirPath + QStringLiteral("/wallpaper-") + stamp + QStringLiteral(".png");
    int suffix = 1;
    while (QFile::exists(outPath)) {
        outPath = dirPath + QStringLiteral("/wallpaper-") + stamp +
                  QStringLiteral("-%1.png").arg(suffix++);
    }
    QSaveFile file(outPath);
    if (!file.open(QIODevice::WriteOnly) || !output.save(&file, "PNG") || !file.commit()) {
        file.cancelWriting();
        return QString();
    }
    // Keep the last two custom wallpapers (newest first by timestamp name).
    const QFileInfoList oldFiles = QDir(dirPath).entryInfoList(
        QStringList() << QStringLiteral("wallpaper-*.png"),
        QDir::Files, QDir::Name | QDir::Reversed);
    for (int i = 2; i < oldFiles.size(); ++i)
        QFile::remove(oldFiles.at(i).absoluteFilePath());
    refreshSavedWallpapers();
    return outPath;
}

void SettingsBackend::browseWallpaper(const QString &path)
{
    const QString defaultTarget = defaultWallpaperBrowsePath();
    QString target = path.trimmed();
    if (target.isEmpty()) {
        if (!m_wallpaperBrowserPath.isEmpty())
            target = m_wallpaperBrowserPath;
        else
            target = defaultTarget;
    }
    if (!target.startsWith(QLatin1String("file://")) && !target.startsWith(QLatin1Char('/')))
        target = defaultTarget + QLatin1Char('/') + target;
    if (target.startsWith(QLatin1String("file://")))
        target = QUrl(target).toLocalFile();
    QFileInfo targetInfo(target);
    if (!targetInfo.exists() || !targetInfo.isDir())
        target = defaultTarget;
    const QDir dir(QFileInfo(target).absoluteFilePath());
    const QString absolute = dir.absolutePath();
    const QString parent = (absolute == QLatin1String("/"))
                               ? QString()
                               : QDir::cleanPath(absolute + QStringLiteral("/.."));
    QVariantList entries;
    const QFileInfoList infos = dir.entryInfoList(
        QDir::Dirs | QDir::Files | QDir::NoDotAndDotDot,
        QDir::DirsFirst | QDir::Name | QDir::IgnoreCase);
    for (const QFileInfo &fi : infos) {
        if (fi.fileName().startsWith(QLatin1Char('.')))
            continue;
        if (!fi.isDir() && !isWallpaperImage(fi))
            continue;
        QVariantMap entry;
        entry.insert(QStringLiteral("name"), fi.fileName());
        entry.insert(QStringLiteral("path"), fi.absoluteFilePath());
        entry.insert(QStringLiteral("isDir"), fi.isDir());
        entry.insert(QStringLiteral("url"), fi.isDir() ? QString() : QUrl::fromLocalFile(fi.absoluteFilePath()).toString());
        entries.append(entry);
    }
    m_wallpaperBrowserPath = absolute;
    m_wallpaperBrowserParent = parent;
    m_wallpaperBrowserEntries = entries;
    emit wallpaperBrowserChanged();
}

void SettingsBackend::cleanupWallpaperCropPreview()
{
    if (!m_wallpaperCropPreviewPath.isEmpty()) {
        QFile::remove(m_wallpaperCropPreviewPath);
        m_wallpaperCropPreviewPath.clear();
    }
    const QFileInfoList stale = QDir(QDir::tempPath()).entryInfoList(
        QStringList() << QStringLiteral("vixen-wallpaper-crop-*.png"), QDir::Files);
    for (const QFileInfo &fi : stale)
        QFile::remove(fi.absoluteFilePath());
}

bool SettingsBackend::startWallpaperCrop(const QString &path)
{
    QString clean = path.trimmed();
    if (clean.startsWith(QLatin1String("file://")))
        clean = QUrl(clean).toLocalFile();
    const QFileInfo info(clean);
    if (!info.exists() || !info.isFile() || !isWallpaperImage(info)) {
        showNotice(QStringLiteral("Image not found"));
        return false;
    }
    const QString absolute = info.absoluteFilePath();
    QImageReader reader(absolute);
    reader.setAutoTransform(true);
    const QImage image = reader.read();
    if (image.isNull() || image.width() < 1 || image.height() < 1) {
        showNotice(QStringLiteral("Cannot read this image"));
        return false;
    }
    const int srcW = image.width();
    const int srcH = image.height();
    const double targetAspect = 720.0 / 1280.0;
    const double aspect = double(srcW) / double(srcH);
    if (qAbs(aspect - targetAspect) <= targetAspect * 0.015) {
        cancelWallpaperCrop();
        const QString saved = saveCustomWallpaper(image);
        if (saved.isEmpty()) {
            showNotice(QStringLiteral("Cannot save wallpaper"));
            return false;
        }
        emit wallpaperPicked(saved);
        return false;
    }

    cleanupWallpaperCropPreview();
    QImage preview = image;
    const int maxSide = 1280;
    if (preview.width() > maxSide || preview.height() > maxSide)
        preview = preview.scaled(maxSide, maxSide, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    const QString previewPath = QStringLiteral("/tmp/vixen-wallpaper-crop-%1.png")
                                    .arg(QDateTime::currentMSecsSinceEpoch());
    if (!preview.save(previewPath, "PNG")) {
        showNotice(QStringLiteral("Cannot prepare image crop"));
        return false;
    }
    m_wallpaperCropPreviewPath = previewPath;
    m_wallpaperCropSourcePath = absolute;
    m_wallpaperCropPreview = QUrl::fromLocalFile(previewPath).toString();
    m_wallpaperCropWidth = srcW;
    m_wallpaperCropHeight = srcH;
    m_wallpaperCropActive = true;
    emit wallpaperCropChanged();
    return true;
}

void SettingsBackend::cancelWallpaperCrop()
{
    cleanupWallpaperCropPreview();
    const bool wasActive = m_wallpaperCropActive;
    m_wallpaperCropActive = false;
    m_wallpaperCropPreview.clear();
    m_wallpaperCropSourcePath.clear();
    m_wallpaperCropWidth = 0;
    m_wallpaperCropHeight = 0;
    if (wasActive)
        emit wallpaperCropChanged();
}

bool SettingsBackend::applyWallpaperCrop(qreal x, qreal y, qreal w, qreal h)
{
    if (!m_wallpaperCropActive || m_wallpaperCropSourcePath.isEmpty()) {
        showNotice(QStringLiteral("No wallpaper crop in progress"));
        return false;
    }
    QImageReader reader(m_wallpaperCropSourcePath);
    reader.setAutoTransform(true);
    const QImage image = reader.read();
    if (image.isNull() || image.width() < 1 || image.height() < 1) {
        showNotice(QStringLiteral("Cannot read this image"));
        cancelWallpaperCrop();
        return false;
    }
    x = qBound(0.0, x, 1.0);
    y = qBound(0.0, y, 1.0);
    w = qBound(0.0, w, 1.0 - x);
    h = qBound(0.0, h, 1.0 - y);
    const int px = qBound(0, qRound(x * image.width()), image.width() - 1);
    const int py = qBound(0, qRound(y * image.height()), image.height() - 1);
    const int pw = qBound(1, qRound(w * image.width()), image.width() - px);
    const int ph = qBound(1, qRound(h * image.height()), image.height() - py);
    QImage cropped = image.copy(px, py, pw, ph);
    if (cropped.isNull()) {
        showNotice(QStringLiteral("Cannot crop this image"));
        return false;
    }
    const QImage output = cropped.scaled(720, 1280, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    const QString saved = saveCustomWallpaper(output);
    if (saved.isEmpty()) {
        showNotice(QStringLiteral("Cannot save cropped wallpaper"));
        return false;
    }

    cleanupWallpaperCropPreview();
    m_wallpaperCropActive = false;
    m_wallpaperCropPreview.clear();
    m_wallpaperCropSourcePath.clear();
    m_wallpaperCropWidth = 0;
    m_wallpaperCropHeight = 0;
    emit wallpaperCropChanged();
    emit wallpaperPicked(saved);
    return true;
}
