/* SPDX-License-Identifier: MIT */
#include "vixensystem.h"

/*
 * VixenSystem implementation notes
 * ===============================
 *
 *  - Polls sysfs/wpctl/nmcli/rfkill on timers; properties emit change signals.
 *    All external commands are asynchronous or short-timeout QProcess calls so
 *    the compositor GUI thread never blocks.
 *  - launchApp() starts foreground Qt Wayland clients; on the YMP-A1 target it
 *    injects the libhybris/Mali environment, while generic Linux inherits the
 *    caller's environment (Wayland socket + Qt platform only).
 *  - exitApp() asks the app CloseApp() whether it should stay in background;
 *    apps without the interface (or returning false) are terminated.
 *  - screenOff/screenWake save/restore raw backlight and track the runtime
 *    marker used by the device session scripts for crash recovery; idle
 *    timeout is reset by input events in eventFilter().
 *  - Paths are resolved through vixen-paths.h so the same source runs from
 *    /opt/vixen-qt on the device or from a standalone staged prefix.
 */


#include <QDBusArgument>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusPendingCallWatcher>
#include <QDBusServiceWatcher>
#include <QDBusVariant>
#include <QDBusVirtualObject>
#include <QDir>
#include <QDirIterator>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonValue>
#include <QKeyEvent>
#include <QProcess>
#include <QRegularExpression>
#include <QSettings>
#include <QStandardPaths>
#include <QStringList>
#include <QSysInfo>
#include <QThread>
#include <QUrl>

#include <functional>
#include <memory>

#include <fcntl.h>
#include <sys/ioctl.h>
#include <unistd.h>

namespace {
constexpr unsigned long kEvIocGSw = 0x8008451bUL;
constexpr unsigned long kAccdetPresenceMask = (1UL << 2) | (1UL << 4) | (1UL << 7);

// Debug markers are read by Settings > Debug and vixen-debugctl. On the device
// they live under /run/vixen-debug (see vixen-paths.h for desktop fallback).
inline QString debugDir() { return VixenPaths::debugDir(); }
inline QString debugMaxBrightnessFile() { return QDir(debugDir()).filePath(QStringLiteral("max-brightness")); }
inline QString debugBrightnessSavedFile() { return QDir(debugDir()).filePath(QStringLiteral("brightness-saved")); }

QStringList defaultPinnedAppIds()
{
    return { QStringLiteral("music"), QStringLiteral("files"), QStringLiteral("browser"),
             QStringLiteral("notes"), QStringLiteral("settings"), QStringLiteral("terminal") };
}

QString readSysText(const QString &path)
{
    if (path.isEmpty())
        return QString();
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(f.readAll()).trimmed();
}

bool computeWallpaperLight(const QString &source)
{
    if (source.isEmpty())
        return false;
    const QUrl url(source);
    const QString path = url.isLocalFile() ? url.toLocalFile() : source;
    const QFileInfo info(path);
    if (!info.exists() || !info.isFile())
        return false;
    if (info.suffix().compare(QStringLiteral("svg"), Qt::CaseInsensitive) == 0) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly))
            return false;
        const QString text = QString::fromUtf8(f.readAll());
        static const QRegularExpression re(QStringLiteral("#([0-9a-fA-F]{6})"));
        auto it = re.globalMatch(text);
        double sum = 0.0;
        int count = 0;
        while (it.hasNext()) {
            const QString hex = it.next().captured(1);
            const int r = hex.mid(0, 2).toInt(nullptr, 16);
            const int g = hex.mid(2, 2).toInt(nullptr, 16);
            const int b = hex.mid(4, 2).toInt(nullptr, 16);
            sum += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
            ++count;
        }
        return count > 0 && (sum / count) >= 0.62;
    }
    QImage img(path);
    if (img.isNull())
        return false;
    img = img.scaled(64, 64, Qt::IgnoreAspectRatio, Qt::SmoothTransformation)
              .convertToFormat(QImage::Format_RGBA8888);
    double sum = 0.0;
    int count = 0;
    for (int y = 0; y < img.height(); ++y) {
        const uchar *line = img.constScanLine(y);
        for (int x = 0; x < img.width(); ++x) {
            const uchar *px = line + x * 4;
            const double alpha = px[3] / 255.0;
            if (alpha < 0.06)
                continue;
            sum += (0.2126 * px[0] + 0.7152 * px[1] + 0.0722 * px[2]) / 255.0;
            ++count;
        }
    }
    return count > 0 && (sum / count) >= 0.62;
}

QHash<QString, QString> readDesktopEntry(const QString &path)
{
    QHash<QString, QString> values;
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return values;
    const QStringList lines = QString::fromUtf8(f.readAll()).split(QLatin1Char('\n'));
    bool inEntry = false;
    for (QString line : lines) {
        line.remove(QLatin1Char('\r'));
        const QString trimmed = line.trimmed();
        if (trimmed.startsWith(QLatin1Char('['))) {
            inEntry = (trimmed == QStringLiteral("[Desktop Entry]"));
            continue;
        }
        if (!inEntry || trimmed.isEmpty() || trimmed.startsWith(QLatin1Char('#')))
            continue;
        const int eq = trimmed.indexOf(QLatin1Char('='));
        if (eq <= 0)
            continue;
        const QString key = trimmed.left(eq).trimmed();
        const QString value = trimmed.mid(eq + 1).trimmed();
        if (!values.contains(key))
            values.insert(key, value);
    }
    return values;
}

QStringList parseDesktopExec(const QString &raw)
{
    QString cleaned = raw;
    cleaned.replace(QStringLiteral("%%"), QStringLiteral("%__VIXEN_PCT__"));
    static const QRegularExpression fieldCode(QStringLiteral("%[fFuUdDnNickvm]"));
    cleaned.remove(fieldCode);
    cleaned.replace(QStringLiteral("%__VIXEN_PCT__"), QStringLiteral("%"));
    return QProcess::splitCommand(cleaned);
}

QString checkExecutableFromParts(const QStringList &parts)
{
    int i = 0;
    while (i < parts.size()) {
        const QString token = parts.at(i);
        if (token == QLatin1String("env")) {
            ++i;
            while (i < parts.size() && (parts.at(i).startsWith(QLatin1Char('-'))
                                       || parts.at(i).contains(QLatin1Char('=')))) {
                ++i;
            }
            continue;
        }
        if (token.contains(QLatin1Char('='))) {
            ++i;
            continue;
        }
        return token.startsWith(QLatin1Char('/')) ? token
                                                    : QStandardPaths::findExecutable(token);
    }
    return QString();
}

bool hasQtWaylandPlatformPlugin()
{
    static int cached = -1;
    if (cached >= 0)
        return cached != 0;
    bool found = false;
    const QStringList dirs = {
        QStringLiteral("/usr/lib/qt6/plugins/platforms"),
        QStringLiteral("/usr/lib/qt5/plugins/platforms"),
        QStringLiteral("/usr/lib64/qt6/plugins/platforms"),
        QStringLiteral("/usr/lib64/qt5/plugins/platforms")
    };
    for (const QString &dirPath : dirs) {
        QDir dir(dirPath);
        if (dir.exists() && !dir.entryList(QStringList() << QStringLiteral("libqwayland*.so"),
                                           QDir::Files).isEmpty()) {
            found = true;
            break;
        }
    }
    cached = found ? 1 : 0;
    return found;
}

struct HostExecutableInfo
{
    bool wayland = false;
    bool gtk = false;
};

HostExecutableInfo detectHostExecutable(const QStringList &parts)
{
    HostExecutableInfo info;
    const QString path = checkExecutableFromParts(parts);
    if (path.isEmpty())
        return info;
    static QHash<QString, HostExecutableInfo> cache;
    auto it = cache.find(path);
    if (it != cache.end())
        return it.value();
    const QFileInfo fi(path);
    if (fi.exists() && fi.isFile()) {
        QString ldd = QStandardPaths::findExecutable(QStringLiteral("ldd"));
        if (ldd.isEmpty() && QFileInfo::exists(QStringLiteral("/usr/sbin/ldd")))
            ldd = QStringLiteral("/usr/sbin/ldd");
        if (!ldd.isEmpty()) {
            QProcess p;
            p.start(ldd, QStringList() << path);
            if (p.waitForStarted(300) && p.waitForFinished(1800)) {
                const QString out = QString::fromUtf8(p.readAllStandardOutput()
                                                      + p.readAllStandardError());
                info.gtk = out.contains(QStringLiteral("libgtk-3"))
                        || out.contains(QStringLiteral("libgtk-4"));
                if (out.contains(QStringLiteral("libwayland-client"))
                        || out.contains(QStringLiteral("libwayland-egl"))
                        || out.contains(QStringLiteral("libwayland-cursor"))
                        || info.gtk
                        || out.contains(QStringLiteral("libSDL2"))) {
                    info.wayland = true;
                } else if ((out.contains(QStringLiteral("libQt6Gui"))
                            || out.contains(QStringLiteral("libQt5Gui")))
                           && hasQtWaylandPlatformPlugin()) {
                    info.wayland = true;
                }
            } else if (p.state() != QProcess::NotRunning) {
                p.kill();
                p.waitForFinished(200);
            }
        }
    }
    cache.insert(path, info);
    return info;
}

QString findHostIconFile(const QString &iconName)
{
    if (iconName.isEmpty())
        return QString();
    if (iconName.startsWith(QLatin1Char('/'))) {
        const QFileInfo fi(iconName);
        if (fi.exists() && fi.isFile())
            return QUrl::fromLocalFile(fi.absoluteFilePath()).toString();
        return QString();
    }
    static bool built = false;
    static QHash<QString, QString> index;
    if (!built) {
        built = true;
        const QString home = QDir::homePath();
        const QStringList roots = {
            QStringLiteral("/usr/share/icons"),
            QStringLiteral("/usr/local/share/icons"),
            home + QStringLiteral("/.local/share/icons"),
            QStringLiteral("/usr/share/pixmaps"),
            QStringLiteral("/var/lib/flatpak/exports/share/icons"),
            home + QStringLiteral("/.local/share/flatpak/exports/share/icons")
        };
        for (const QString &root : roots) {
            if (!QDir(root).exists())
                continue;
            QDirIterator it(root, QStringList() << QStringLiteral("*.svg")
                                                << QStringLiteral("*.png"),
                            QDir::Files, QDirIterator::Subdirectories);
            while (it.hasNext()) {
                const QString file = it.next();
                const QFileInfo fi(file);
                const QString key = fi.completeBaseName();
                if (key.isEmpty())
                    continue;
                int score = 0;
                if (fi.suffix().compare(QStringLiteral("svg"), Qt::CaseInsensitive) == 0)
                    score += 20;
                if (file.contains(QStringLiteral("/scalable/")))
                    score += 10;
                if (file.contains(QStringLiteral("/hicolor/")))
                    score += 5;
                if (file.contains(QStringLiteral("/apps/")))
                    score += 3;
                auto existing = index.find(key);
                if (existing == index.end()) {
                    index.insert(key, file);
                } else {
                    const QString old = existing.value();
                    int oldScore = 0;
                    if (old.endsWith(QStringLiteral(".svg"), Qt::CaseInsensitive)) oldScore += 20;
                    if (old.contains(QStringLiteral("/scalable/"))) oldScore += 10;
                    if (old.contains(QStringLiteral("/hicolor/"))) oldScore += 5;
                    if (old.contains(QStringLiteral("/apps/"))) oldScore += 3;
                    if (score > oldScore)
                        existing.value() = file;
                }
            }
        }
    }
    const QString path = index.value(iconName);
    return path.isEmpty() ? QString() : QUrl::fromLocalFile(path).toString();
}

QHash<QString, VixenHostApp> scanHostApplications()
{
    QHash<QString, VixenHostApp> scanned;
    const QString home = QDir::homePath();
    const QStringList appDirs = {
        home + QStringLiteral("/.local/share/applications"),
        QStringLiteral("/usr/local/share/applications"),
        QStringLiteral("/usr/share/applications"),
        QStringLiteral("/var/lib/flatpak/exports/share/applications"),
        home + QStringLiteral("/.local/share/flatpak/exports/share/applications"),
        QStringLiteral("/var/lib/snapd/desktop/applications")
    };
    QStringList seenDesktopIds;
    for (const QString &dirPath : appDirs) {
        QDir dir(dirPath);
        if (!dir.exists())
            continue;
        const QStringList files = dir.entryList(QStringList() << QStringLiteral("*.desktop"),
                                                QDir::Files, QDir::Name);
        for (const QString &fileName : files) {
            const QString desktopId = fileName.left(fileName.size() - 8);
            if (desktopId.isEmpty() || seenDesktopIds.contains(desktopId))
                continue;
            const QString fullPath = dir.absoluteFilePath(fileName);
            const QHash<QString, QString> values = readDesktopEntry(fullPath);
            if (values.isEmpty())
                continue;
            seenDesktopIds.append(desktopId);
            if (values.value(QStringLiteral("Type")) != QStringLiteral("Application"))
                continue;
            auto isTrue = [&values](const QString &key) {
                const QString v = values.value(key).trimmed().toLower();
                return v == QLatin1String("true") || v == QLatin1String("1");
            };
            if (isTrue(QStringLiteral("NoDisplay")) || isTrue(QStringLiteral("Hidden"))
                    || isTrue(QStringLiteral("Terminal")))
                continue;
            const QString execRaw = values.value(QStringLiteral("Exec")).trimmed();
            if (execRaw.isEmpty())
                continue;
            const QString tryExec = values.value(QStringLiteral("TryExec")).trimmed();
            if (!tryExec.isEmpty() && QStandardPaths::findExecutable(tryExec).isEmpty()
                    && !QFileInfo::exists(tryExec))
                continue;
            const QStringList originalParts = parseDesktopExec(execRaw);
            if (originalParts.isEmpty())
                continue;
            const HostExecutableInfo execInfo = detectHostExecutable(originalParts);
            if (!execInfo.wayland)
                continue;
            QStringList launchParts = originalParts;
            QString program = launchParts.takeFirst();
            QString resolvedProgram = program.startsWith(QLatin1Char('/'))
                    ? program : QStandardPaths::findExecutable(program);
            if (resolvedProgram.isEmpty() && program == QLatin1String("env"))
                resolvedProgram = QStandardPaths::findExecutable(QStringLiteral("env"));
            if (resolvedProgram.isEmpty() || !QFileInfo::exists(resolvedProgram))
                continue;
            VixenHostApp app;
            app.appId = QStringLiteral("host:") + desktopId;
            app.desktopId = desktopId;
            app.desktopFile = fullPath;
            app.title = values.value(QStringLiteral("Name")).trimmed();
            if (app.title.isEmpty())
                app.title = desktopId;
            app.description = values.value(QStringLiteral("Comment")).trimmed();
            app.iconSource = findHostIconFile(values.value(QStringLiteral("Icon")).trimmed());
            app.program = resolvedProgram;
            app.arguments = launchParts;
            const QString formFactor = (values.value(QStringLiteral("X-Purism-FormFactor")) + QLatin1Char(';')
                                        + values.value(QStringLiteral("X-KDE-FormFactor"))).toLower();
            app.mobile = formFactor.contains(QStringLiteral("mobile"))
                    || formFactor.contains(QStringLiteral("phone"))
                    || isTrue(QStringLiteral("X-KDE-Mobile"))
                    || isTrue(QStringLiteral("X-Vixen-Mobile"));
            app.gtk = execInfo.gtk;
            scanned.insert(app.appId, app);
        }
    }
    return scanned;
}

/*
 * Backlight hardware abstraction.
 * YMP-A1 exposes the same panel PWM through both an LED-class and a
 * backlight-class sysfs node with separate driver caches, so writes go to
 * both nodes and reads prefer LED-class to match the original device behavior.
 * Generic Linux desktops expose /sys/class/backlight/<device>/{brightness,max_brightness};
 * the first such device is used as a fallback when lcd-backlight is absent.
 * VIXEN_BACKLIGHT_DIR can point at an explicit backlight/leds directory.
 */
QString backlightDir()
{
    const QString env = qEnvironmentVariable("VIXEN_BACKLIGHT_DIR").trimmed();
    if (!env.isEmpty())
        return QDir::cleanPath(env);
    if (QFileInfo::exists(QStringLiteral("/sys/class/leds/lcd-backlight/brightness")))
        return QStringLiteral("/sys/class/leds/lcd-backlight");
    const QDir dir(QStringLiteral("/sys/class/backlight"));
    const QStringList entries = dir.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &entry : entries) {
        const QString base = dir.filePath(entry);
        if (QFileInfo::exists(base + QStringLiteral("/brightness")))
            return base;
    }
    return QString();
}

QString backlightPath(const QString &leaf)
{
    const QString dir = backlightDir();
    return dir.isEmpty() ? QString() : dir + QLatin1Char('/') + leaf;
}

int readBacklightValue(const QString &leaf)
{
    return readSysText(backlightPath(leaf)).toInt();
}

void writeBacklightValue(int raw)
{
    raw = qMax(0, raw);
    QStringList nodes;
    for (const QString &path : { QStringLiteral("/sys/class/leds/lcd-backlight/brightness"),
                                 QStringLiteral("/sys/class/backlight/lcd-backlight/brightness") }) {
        if (QFileInfo::exists(path) && !nodes.contains(path))
            nodes << path;
    }
    const QString generic = backlightPath(QStringLiteral("brightness"));
    if (!generic.isEmpty() && !nodes.contains(generic))
        nodes << generic;
    for (const QString &path : nodes) {
        QFile f(path);
        if (f.open(QIODevice::WriteOnly)) {
            f.write(QByteArray::number(raw));
            f.close();
        }
    }
}

/*
 * Battery/power-source abstraction. The YMP-A1 nodes are /sys/class/power_supply/battery,
 * /ac and /usb; generic Linux systems may name batteries BAT0/BAT1 and mains
 * supplies ADP1/AC, so fall back to scanning by "type" when the device nodes
 * are absent.
 */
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

QString batteryDir()
{
    const QString env = qEnvironmentVariable("VIXEN_BATTERY_DIR").trimmed();
    if (!env.isEmpty())
        return QDir::cleanPath(env);
    if (QFileInfo::exists(QStringLiteral("/sys/class/power_supply/battery/capacity")))
        return QStringLiteral("/sys/class/power_supply/battery");
    const QDir dir(QStringLiteral("/sys/class/power_supply"));
    // /sys/class/power_supply entries are symlinks; AllEntries includes them.
    const QStringList entries = dir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
    QString fallback;
    for (const QString &entry : entries) {
        const QString base = dir.filePath(entry);
        if (!QFileInfo(base).isDir())
            continue;
        if (readSysText(base + QStringLiteral("/type")).compare(QStringLiteral("Battery"), Qt::CaseInsensitive) != 0)
            continue;
        if (powerSupplyHasBatteryData(base))
            return base;
        if (fallback.isEmpty())
            fallback = base;
    }
    return fallback;
}

int readBatteryPercent(const QString &base)
{
    if (base.isEmpty())
        return -1;
    const QString capPath = base + QStringLiteral("/capacity");
    if (QFileInfo::exists(capPath)) {
        bool ok = false;
        const int cap = readSysText(capPath).toInt(&ok);
        if (ok && cap >= 0 && cap <= 100)
            return cap;
    }
    auto fromPair = [&base](const QString &nowLeaf, const QString &fullLeaf) -> int {
        const QString nowPath = base + QLatin1Char('/') + nowLeaf;
        const QString fullPath = base + QLatin1Char('/') + fullLeaf;
        if (!QFileInfo::exists(nowPath) || !QFileInfo::exists(fullPath))
            return -1;
        bool okNow = false, okFull = false;
        const double now = readSysText(nowPath).toDouble(&okNow);
        const double full = readSysText(fullPath).toDouble(&okFull);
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

QString powerSource()
{
    if (readSysText(QStringLiteral("/sys/class/power_supply/ac/online")) == QStringLiteral("1"))
        return QStringLiteral("AC");
    if (readSysText(QStringLiteral("/sys/class/power_supply/usb/online")) == QStringLiteral("1"))
        return QStringLiteral("USB");
    const QDir dir(QStringLiteral("/sys/class/power_supply"));
    const QStringList entries = dir.entryList(QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &entry : entries) {
        const QString base = dir.filePath(entry);
        if (!QFileInfo(base).isDir())
            continue;
        if (readSysText(base + QStringLiteral("/online")) != QStringLiteral("1"))
            continue;
        const QString type = readSysText(base + QStringLiteral("/type"));
        if (type.compare(QStringLiteral("Mains"), Qt::CaseInsensitive) == 0)
            return QStringLiteral("AC");
        if (type.compare(QStringLiteral("USB"), Qt::CaseInsensitive) == 0)
            return QStringLiteral("USB");
    }
    return QStringLiteral("Battery");
}

void updateSplashLinks()
{
    const QString script = VixenPaths::dataPath(QStringLiteral("boot/update-splash-links.sh"));
    if (QFileInfo::exists(script))
        QProcess::execute(QStringLiteral("/bin/sh"), QStringList() << script);
}

// Power the MTK display down/up through the framebuffer blank sysfs node.
// Write a single byte in one syscall: this drives mtkfb_blank (gating the
// DISP0/DISP_PWM clocks and stopping LCM scanout) and must also fire the
// FB_EARLY/EVENT_BLANK notifier chain so vcorefs switches to the screen-off
// OPP, PPM lcmoff activates, memory-lowpower and WMT/connectivity enter their
// screen-off states. (Writing an extra newline in a second write would call
// store_blank again with value 0 and immediately unblank.) Fall back to the
// MTKFB_POWERON/POWEROFF ioctls if the sysfs node is unavailable.
void setDisplayPower(bool on)
{
    int fd = ::open("/sys/class/graphics/fb0/blank", O_WRONLY | O_CLOEXEC);
    if (fd >= 0) {
        const char value = on ? '0' : '4';
        (void)::write(fd, &value, 1);
        ::close(fd);
        return;
    }
    fd = ::open("/dev/fb0", O_RDWR | O_CLOEXEC);
    if (fd < 0)
        return;
    ::ioctl(fd, on ? 0x4f0cUL : 0x4f0dUL, 0);
    ::close(fd);
}

// Screen off/on CPU power policy: switch HPS hotplug so SPM deep idle can run
// on a single idle core while the screen is off. No-op on hosts that do not
// ship the device helper.
void applyScreenPowerPolicy(const QString &action)
{
    const QString helper = QStringLiteral("/usr/local/sbin/vixen-power-policy");
    if (QFileInfo::exists(helper))
        QProcess::execute(QStringLiteral("/bin/sh"), QStringList() << helper << action);
}

// Start/stop the MT6755 WMT/WiFi/BT daemons on demand so CONNSYS stays
// powered down while both radios are disabled. No-op on other systems.
void runConnectivityHelper(const QString &action, const QString &arg = QString())
{
    const QString helper = QStringLiteral("/usr/local/sbin/vixen-connectivity");
    if (!QFileInfo::exists(helper))
        return;
    QStringList args;
    args << helper << action;
    if (!arg.isEmpty())
        args << arg;
    QProcess p;
    p.start(QStringLiteral("/bin/sh"), args);
    if (!p.waitForFinished(12000))
        p.kill();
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
}

/*
 * D-Bus shell control service (org.vixen.Shell at /org/vixen/Shell).
 * Allows foreground apps (e.g. Files) to ask the shell to switch to Music and
 * play a folder; shell QML is notified via appSwitchRequested() so its active
 * app state stays synchronized.
 */
class ShellControlObject : public QDBusVirtualObject
{
public:
    explicit ShellControlObject(VixenSystem *system, QObject *parent = nullptr)
        : QDBusVirtualObject(parent), m_system(system) {}

    QString introspect(const QString &) const override { return QString(); }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        const QString iface = message.interface();
        const QString member = message.member();
        QDBusMessage reply = message.createReply();
        if (iface == QStringLiteral("org.vixen.Shell")) {
            if (member == QStringLiteral("PlayMusicFolder")) {
                const QString folder = message.arguments().value(0).toString();
                const bool ok = !folder.isEmpty() && QDir(folder).exists();
                reply.setArguments(QVariantList() << ok);
                connection.send(reply);
                if (ok) {
                    QTimer::singleShot(0, m_system, [this, folder]() {
                        m_system->playMusicFolder(folder);
                    });
                }
                return true;
            }
            if (member == QStringLiteral("Reboot")) {
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                QTimer::singleShot(0, m_system, [this]() { m_system->reboot(); });
                return true;
            }
            if (member == QStringLiteral("RefreshDebug")) {
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                QTimer::singleShot(0, m_system, [this]() { m_system->refreshDebugState(); });
                return true;
            }
            if (member == QStringLiteral("RefreshHomeLayout")) {
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                QTimer::singleShot(0, m_system, [this]() { m_system->reloadHomeLayout(); });
                return true;
            }
            if (member == QStringLiteral("RefreshStatusBar")) {
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                QTimer::singleShot(0, m_system, [this]() { m_system->reloadStatusBarSettings(); });
                return true;
            }
            if (member == QStringLiteral("SetBrightness")) {
                const int pct = message.arguments().value(0).toInt();
                const bool ok = pct >= 5 && pct <= 100;
                reply.setArguments(QVariantList() << ok);
                connection.send(reply);
                if (ok)
                    m_system->setBrightness(pct);
                return true;
            }
            if (member == QStringLiteral("SetIdleTimeout")) {
                const int seconds = message.arguments().value(0).toInt();
                const bool ok = seconds >= 0 && seconds <= 3600;
                reply.setArguments(QVariantList() << ok);
                connection.send(reply);
                if (ok)
                    m_system->setIdleTimeoutSeconds(seconds);
                return true;
            }
            if (member == QStringLiteral("SetWifiEnabled")) {
                const bool want = message.arguments().value(0).toBool();
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                if (m_system->wifiEnabled() != want) {
                    QTimer::singleShot(0, m_system, [this, want]() {
                        if (m_system->wifiEnabled() != want)
                            m_system->toggleWifi();
                    });
                }
                return true;
            }
            if (member == QStringLiteral("SetBluetoothEnabled")) {
                const bool want = message.arguments().value(0).toBool();
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                if (m_system->bluetoothEnabled() != want) {
                    QTimer::singleShot(0, m_system, [this, want]() {
                        if (m_system->bluetoothEnabled() != want)
                            m_system->toggleBluetooth();
                    });
                }
                return true;
            }
            if (member == QStringLiteral("GetHostApps")) {
                reply.setArguments(QVariantList() << m_system->hostAppsJson());
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("RefreshHostApps")) {
                QTimer::singleShot(0, m_system, [this]() { m_system->refreshHostApps(); });
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("AddHostApp")) {
                const bool ok = m_system->addHostApp(message.arguments().value(0).toString());
                reply.setArguments(QVariantList() << ok);
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("RemoveHostApp")) {
                const bool ok = m_system->removeHostApp(message.arguments().value(0).toString());
                reply.setArguments(QVariantList() << ok);
                connection.send(reply);
                return true;
            }
        }
        connection.send(reply);
        return true;
    }

private:
    VixenSystem *m_system;
};

VixenSystem::VixenSystem(QObject *parent)
    : QObject(parent)
{
    m_hostname = QSysInfo::machineHostName();
    {
        // OS identity comes from the underlying system's /etc/os-release. The
        // shell must reflect this (About screen, boot-splash "Powered by ...")
        // rather than overriding it with the shell's own brand.
        QString pretty;
        QString osName;
        QFile osFile(QStringLiteral("/etc/os-release"));
        if (osFile.open(QIODevice::ReadOnly)) {
            const QStringList lines = QString::fromUtf8(osFile.readAll()).split('\n');
            for (const QString &line : lines) {
                const int eq = line.indexOf(QLatin1Char('='));
                if (eq <= 0)
                    continue;
                const QString key = line.left(eq).trimmed();
                QString value = line.mid(eq + 1).trimmed();
                if (value.size() >= 2 && value.startsWith(QLatin1Char('"')) &&
                    value.endsWith(QLatin1Char('"')))
                    value = value.mid(1, value.size() - 2);
                if (key == QLatin1String("PRETTY_NAME"))
                    pretty = value;
                else if (key == QLatin1String("NAME"))
                    osName = value;
            }
        }
        int buildNum = 0;
        QFile procVersion(QStringLiteral("/proc/version"));
        if (procVersion.open(QIODevice::ReadOnly)) {
            const QString text = QString::fromUtf8(procVersion.readAll());
            const QRegularExpression re(QStringLiteral("#([0-9]+)"));
            const auto match = re.match(text);
            if (match.hasMatch())
                buildNum = match.captured(1).toInt();
        }
        if (osName.isEmpty())
            osName = pretty;
        if (osName.isEmpty())
            osName = QSysInfo::prettyProductName();
        if (osName.isEmpty())
            osName = QStringLiteral("Linux");
        m_osBrandName = osName;
        if (pretty.isEmpty())
            pretty = osName;
        m_buildVersion = buildNum > 0
                             ? pretty + QStringLiteral(" · Build #") + QString::number(buildNum)
                             : pretty;
    }

    m_backlightAnimTimer = new QTimer(this);
    m_backlightAnimTimer->setInterval(16);
    connect(m_backlightAnimTimer, &QTimer::timeout, this, [this]() {
        if (!m_backlightAnimTimer)
            return;
        m_backlightAnimElapsed += m_backlightAnimTimer->interval();
        const double t = qMin(1.0, double(m_backlightAnimElapsed) / qMax(1, m_backlightAnimDuration));
        const double eased = t * t * (3.0 - 2.0 * t);
        const int value = qRound(m_backlightAnimStart + (m_backlightAnimTarget - m_backlightAnimStart) * eased);
        writeBacklightRaw(value);
        if (t >= 1.0) {
            m_backlightAnimTimer->stop();
            writeBacklightRaw(m_backlightAnimTarget);
            QTimer::singleShot(40, this, &VixenSystem::pollBrightness);
        }
    });

    pollBattery();
    pollVolume();
    pollHeadphones();
    pollWireless();
    pollUsbData();
    pollBrightness();
    syncBacklightInterfaces();

    connect(&m_timer, &QTimer::timeout, this, &VixenSystem::refresh);
    m_timer.start(3000);

    connect(&m_headphoneTimer, &QTimer::timeout, this, &VixenSystem::pollHeadphones);
    m_headphoneTimer.start(500);

    connect(&m_wirelessTimer, &QTimer::timeout, this, &VixenSystem::pollWireless);
    m_wirelessTimer.start(8000);

    m_settings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-shell"), this);
    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString themeDir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(themeDir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(themeDir);
    if (QFileInfo::exists(m_themeSettings->fileName()))
        m_themeWatcher->addPath(m_themeSettings->fileName());
    if (QFileInfo::exists(m_settings->fileName()))
        m_themeWatcher->addPath(m_settings->fileName());
    reloadAddedHostApps();
    QTimer::singleShot(400, this, &VixenSystem::refreshHostApps);
    auto rewatchConfigFiles = [this]() {
        for (const QString &path : { m_themeSettings->fileName(), m_settings->fileName() }) {
            if (!m_themeWatcher->files().contains(path) && QFileInfo::exists(path))
                m_themeWatcher->addPath(path);
        }
    };
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, [this, rewatchConfigFiles]() {
        loadTheme();
        loadBootLogs();
        reloadStatusBarSettings();
        reloadHomeLayout();
        reloadAddedHostApps();
        rewatchConfigFiles();
    });
    connect(m_themeWatcher, &QFileSystemWatcher::fileChanged,
            this, [this, rewatchConfigFiles]() {
        loadTheme();
        loadBootLogs();
        reloadStatusBarSettings();
        reloadHomeLayout();
        reloadAddedHostApps();
        rewatchConfigFiles();
    });
    loadTheme();
    loadBootLogs();
    reloadStatusBarSettings();
    reloadHomeLayout();
    QDir().mkpath(debugDir());
    m_debugWatcher = new QFileSystemWatcher(this);
    m_debugWatcher->addPath(debugDir());
    connect(m_debugWatcher, &QFileSystemWatcher::directoryChanged,
            this, &VixenSystem::refreshDebugState);
    refreshDebugState();
    m_shellControl = new ShellControlObject(this, this);
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (bus.isConnected()) {
        bus.registerService(QStringLiteral("org.vixen.Shell"));
        bus.registerVirtualObject(QStringLiteral("/org/vixen/Shell"),
                                  m_shellControl, QDBusConnection::SingleNode);
    }
    int defaultTimeout = 60;
    bool envOk = false;
    const int envTimeout = qEnvironmentVariableIntValue("VIXEN_IDLE_TIMEOUT", &envOk);
    if (envOk && envTimeout >= 5)
        defaultTimeout = envTimeout;
    m_idleTimeoutSeconds = qBound(0, m_settings->value(QStringLiteral("idleTimeoutSeconds"), defaultTimeout).toInt(), 3600);

    m_powerLongTimer.setSingleShot(true);
    m_powerLongTimer.setInterval(650);
    connect(&m_powerLongTimer, &QTimer::timeout, this, [this]() {
        if (m_powerKeyDown) {
            m_powerLongFired = true;
            emit powerLongPressed();
        }
    });

    m_idleTimer.setSingleShot(true);
    connect(&m_idleTimer, &QTimer::timeout, this, [this]() {
        if (m_screenOn)
            emit idleTimeout();
    });
    m_dimTimer.setSingleShot(true);
    connect(&m_dimTimer, &QTimer::timeout, this, &VixenSystem::dimBeforeSleep);
    restartIdleTimer();

    // MPRIS now-playing indicator (Home card): async, paused while screen off.
    if (bus.isConnected()) {
        m_mprisWatcher = new QDBusServiceWatcher(
            QStringLiteral("org.mpris.MediaPlayer2.vixen"), bus,
            QDBusServiceWatcher::WatchForOwnerChange, this);
        connect(m_mprisWatcher, &QDBusServiceWatcher::serviceOwnerChanged, this,
                [this](const QString &, const QString &, const QString &newOwner) {
            m_mprisServicePresent = !newOwner.isEmpty();
            if (!m_mprisServicePresent) {
                m_nowPlayingInFlight = false;
                setNowPlaying(false, QString(), QString());
            } else {
                refreshNowPlaying();
            }
        });
    }
    m_nowPlayingTimer = new QTimer(this);
    m_nowPlayingTimer->setInterval(1000);
    connect(m_nowPlayingTimer, &QTimer::timeout, this, &VixenSystem::refreshNowPlaying);
    m_nowPlayingTimer->start();
    refreshNowPlaying();
}

VixenSystem::~VixenSystem()
{
    if (m_accdetFd >= 0) {
        ::close(m_accdetFd);
        m_accdetFd = -1;
    }
    if (m_backlightAnimTimer)
        m_backlightAnimTimer->stop();
    if (m_shellControl) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected()) {
            bus.unregisterObject(QStringLiteral("/org/vixen/Shell"));
            bus.unregisterService(QStringLiteral("org.vixen.Shell"));
        }
    }
    if (!m_screenOn) {
        int raw = m_backlightRawBeforeOff;
        if (raw <= 0) {
            int maxv = readBacklightValue(QStringLiteral("max_brightness"));
            if (maxv <= 0)
                maxv = 255;
            raw = qRound(maxv * qBound(5, m_brightnessPercent, 100) / 100.0);
        }
        writeBacklightRaw(raw);
    }
    QFile::remove(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-backlight-saved")));
    stopApp();
    const QList<QProcess *> bg = m_backgroundApps.values();
    m_backgroundApps.clear();
    for (QProcess *p : bg) {
        if (!p)
            continue;
        if (p->state() != QProcess::NotRunning) {
            p->terminate();
            if (!p->waitForFinished(600))
                p->kill();
        }
        p->deleteLater();
    }
}

QString VixenSystem::readTextFile(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly))
        return QString();
    return QString::fromUtf8(f.readAll()).trimmed();
}

QString VixenSystem::findAccdetEvent()
{
    QDir dir(QStringLiteral("/sys/class/input"));
    const QStringList entries = dir.entryList(
        QStringList() << QStringLiteral("event*"),
        QDir::AllEntries | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString &name : entries) {
        QFile f(QStringLiteral("/sys/class/input/") + name + QStringLiteral("/device/name"));
        if (f.open(QIODevice::ReadOnly) &&
            QString::fromUtf8(f.readAll()).trimmed() == QStringLiteral("ACCDET")) {
            return QStringLiteral("/dev/input/") + name;
        }
    }
    return QString();
}

void VixenSystem::refresh()
{
    pollBattery();
    pollBrightness();
    pollUsbData();
    if ((m_refreshTick++ % 2) == 0)
        pollVolume();
}

void VixenSystem::pollBattery()
{
    const QString bat = batteryDir();
    const int pct = readBatteryPercent(bat);
    const QString status = bat.isEmpty() ? QString() : readSysText(bat + QStringLiteral("/status"));

    const QString source = ::powerSource();

    if (pct != m_batteryPercent || status != m_batteryStatus || source != m_powerSource) {
        m_batteryPercent = pct;
        m_batteryStatus = status;
        m_powerSource = source;
        emit batteryChanged();
    }
}

QString audioRuntimeDir()
{
    const QString env = qEnvironmentVariable("XDG_RUNTIME_DIR").trimmed();
    if (!env.isEmpty())
        return env;
    return QStringLiteral("/run/user/%1").arg(getuid());
}

QString volumeBackend()
{
    const QString wpctl = QStandardPaths::findExecutable(QStringLiteral("wpctl"));
    const QString pactl = QStandardPaths::findExecutable(QStringLiteral("pactl"));
    const QString amixer = QStandardPaths::findExecutable(QStringLiteral("amixer"));
    const QString runtime = audioRuntimeDir();
    const bool pipewireSocket = QFileInfo::exists(runtime + QStringLiteral("/pipewire-0")) ||
                                QFileInfo::exists(QStringLiteral("/run/user/0/pipewire-0"));
    if (!wpctl.isEmpty() && (pipewireSocket || pactl.isEmpty()))
        return QStringLiteral("wpctl");
    if (!pactl.isEmpty())
        return QStringLiteral("pactl");
    if (!wpctl.isEmpty())
        return QStringLiteral("wpctl");
    if (!amixer.isEmpty())
        return QStringLiteral("amixer");
    return QString();
}

void runAsyncCapture(QObject *parent, const QString &program, const QStringList &args,
                     int timeoutMs, std::function<void(const QString &, bool)> callback)
{
    QProcess *p = new QProcess(parent);
    auto done = std::make_shared<bool>(false);
    auto finish = [p, done, callback]() {
        if (*done)
            return;
        *done = true;
        if (p->state() != QProcess::NotRunning)
            p->kill();
        const QString out = QString::fromUtf8(p->readAllStandardOutput());
        const bool ok = p->exitStatus() == QProcess::NormalExit && p->exitCode() == 0;
        p->deleteLater();
        callback(out, ok);
    };
    QObject::connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
                     parent, [finish](int, QProcess::ExitStatus) { finish(); });
    QObject::connect(p, &QProcess::errorOccurred, parent, [finish](QProcess::ProcessError err) {
        if (err == QProcess::FailedToStart)
            finish();
    });
    QTimer::singleShot(timeoutMs, p, [p]() {
        if (p->state() != QProcess::NotRunning)
            p->kill();
    });
    p->start(program, args);
}

void VixenSystem::pollVolume()
{
    if (m_volumePollInFlight)
        return;
    m_volumePollInFlight = true;
    const QString backend = volumeBackend();
    auto apply = [this](int pct, bool mut) {
        m_volumePollInFlight = false;
        pct = qBound(0, pct, 100);
        if (pct != m_volumePercent || mut != m_muted) {
            m_volumePercent = pct;
            m_muted = mut;
            emit volumeChanged();
        }
    };
    if (backend == QLatin1String("wpctl")) {
        runAsyncCapture(this, QStringLiteral("wpctl"),
                        { QStringLiteral("get-volume"), QStringLiteral("@DEFAULT_AUDIO_SINK@") }, 500,
                        [this, apply](const QString &out, bool ok) {
            if (!ok) {
                m_volumePollInFlight = false;
                return;
            }
            auto applyWpctl = [apply](const QString &text) {
                static const QRegularExpression re(QStringLiteral("Volume:\\s*([0-9.]+)"));
                const auto m = re.match(text);
                if (!m.hasMatch())
                    return false;
                apply(qRound(m.captured(1).toDouble() * 100.0),
                      text.contains(QStringLiteral("[MUTED]"), Qt::CaseInsensitive));
                return true;
            };
            if (!applyWpctl(out)) {
                // wpctl may exist without an active PipeWire session; try pactl.
                if (!QStandardPaths::findExecutable(QStringLiteral("pactl")).isEmpty()) {
                    runAsyncCapture(this, QStringLiteral("pactl"),
                                    { QStringLiteral("get-sink-volume"), QStringLiteral("@DEFAULT_SINK@") }, 500,
                                    [this, apply](const QString &vout, bool vok) {
                        static const QRegularExpression vr(QStringLiteral("(\\d+)%"));
                        const auto vm = vr.match(vout);
                        if (!vok || !vm.hasMatch()) {
                            m_volumePollInFlight = false;
                            return;
                        }
                        const int pct = vm.captured(1).toInt();
                        runAsyncCapture(this, QStringLiteral("pactl"),
                                        { QStringLiteral("get-sink-mute"), QStringLiteral("@DEFAULT_SINK@") }, 500,
                                        [this, apply, pct](const QString &mout, bool mok) {
                            if (!mok) {
                                m_volumePollInFlight = false;
                                return;
                            }
                            apply(pct, mout.contains(QStringLiteral("yes"), Qt::CaseInsensitive));
                        });
                    });
                    return;
                }
                m_volumePollInFlight = false;
            }
        });
        return;
    }
    if (backend == QLatin1String("pactl")) {
        runAsyncCapture(this, QStringLiteral("pactl"),
                        { QStringLiteral("get-sink-volume"), QStringLiteral("@DEFAULT_SINK@") }, 500,
                        [this, apply](const QString &vout, bool vok) {
            static const QRegularExpression vr(QStringLiteral("(\\d+)%"));
            const auto vm = vr.match(vout);
            if (!vok || !vm.hasMatch()) {
                m_volumePollInFlight = false;
                return;
            }
            const int pct = vm.captured(1).toInt();
            runAsyncCapture(this, QStringLiteral("pactl"),
                            { QStringLiteral("get-sink-mute"), QStringLiteral("@DEFAULT_SINK@") }, 500,
                            [this, apply, pct](const QString &mout, bool mok) {
                if (!mok) {
                    m_volumePollInFlight = false;
                    return;
                }
                apply(pct, mout.contains(QStringLiteral("yes"), Qt::CaseInsensitive));
            });
        });
        return;
    }
    if (backend == QLatin1String("amixer")) {
        runAsyncCapture(this, QStringLiteral("amixer"),
                        { QStringLiteral("-c"), QStringLiteral("0"), QStringLiteral("sget"),
                          QStringLiteral("Master") }, 500,
                        [this, apply](const QString &out, bool ok) {
            if (!ok) {
                m_volumePollInFlight = false;
                return;
            }
            static const QRegularExpression re(QStringLiteral("\\[(\\d{1,3})%\\]"));
            const auto m = re.match(out);
            if (!m.hasMatch()) {
                m_volumePollInFlight = false;
                return;
            }
            apply(m.captured(1).toInt(),
                  out.contains(QStringLiteral("[off]"), Qt::CaseInsensitive));
        });
        return;
    }
    m_volumePollInFlight = false;
}

void VixenSystem::pollHeadphones()
{
    if (m_accdetFd < 0) {
        if (m_accdetPath.isEmpty() || !QFile::exists(m_accdetPath))
            m_accdetPath = findAccdetEvent();
        if (m_accdetPath.isEmpty()) {
            if (m_headphonesConnected) {
                m_headphonesConnected = false;
                emit audioRouteChanged();
            }
            return;
        }
        m_accdetFd = ::open(m_accdetPath.toLocal8Bit().constData(), O_RDONLY | O_CLOEXEC);
        if (m_accdetFd < 0) {
            m_accdetPath.clear();
            return;
        }
    }
    unsigned long sw = 0;
    const int ret = ::ioctl(m_accdetFd, kEvIocGSw, &sw);
    if (ret < 0) {
        ::close(m_accdetFd);
        m_accdetFd = -1;
        m_accdetPath.clear();
        return;
    }

    const bool present = (sw & kAccdetPresenceMask) != 0;
    if (present != m_headphonesConnected) {
        m_headphonesConnected = present;
        emit audioRouteChanged();
    }
}

bool VixenSystem::networkManagerWirelessEnabled(bool *ok) const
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
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 200);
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

void VixenSystem::pollWireless()
{
    if (m_wirelessPollInFlight || !m_screenOn)
        return;
    m_wirelessPollInFlight = true;

    bool nmKnown = false;
    const bool nmWifi = networkManagerWirelessEnabled(&nmKnown);
    const bool wlanPresent = !QDir(QStringLiteral("/sys/class/net"))
                                  .entryList(QStringList() << QStringLiteral("wlan*"),
                                             QDir::AllEntries | QDir::NoDotAndDotDot)
                                  .isEmpty();
    const bool wifi = nmKnown ? nmWifi : wlanPresent;
    startWirelessBluetoothProbe(wifi);
}

void VixenSystem::startWirelessBluetoothProbe(bool wifi)
{
    bool btAvail = false;
    bool rfkillFound = false;
    bool rfkillOn = false;
    const QDir rfkillDir(QStringLiteral("/sys/class/rfkill"));
    const QStringList rfkillEntries = rfkillDir.entryList(
        QStringList() << QStringLiteral("rfkill*"),
        QDir::AllEntries | QDir::NoDotAndDotDot);
    for (const QString &entry : rfkillEntries) {
        const QString base = QStringLiteral("/sys/class/rfkill/") + entry;
        if (readTextFile(base + QStringLiteral("/type"))
                .compare(QStringLiteral("bluetooth"), Qt::CaseInsensitive) == 0) {
            rfkillFound = true;
            btAvail = true;
            if (readTextFile(base + QStringLiteral("/soft")) == QStringLiteral("0") &&
                readTextFile(base + QStringLiteral("/hard")) == QStringLiteral("0")) {
                rfkillOn = true;
            }
        }
    }
    const QDir btDir(QStringLiteral("/sys/class/bluetooth"));
    const bool hciPresent = btDir.exists() &&
                            !btDir.entryList(QStringList() << QStringLiteral("hci*"),
                                             QDir::AllEntries | QDir::NoDotAndDotDot).isEmpty();
    if (hciPresent)
        btAvail = true;
    const bool fallbackBluetooth = rfkillFound ? rfkillOn : hciPresent;
    if (!btAvail) {
        finishWirelessProbe(wifi, false);
        return;
    }
    const QString btctl = QStandardPaths::findExecutable(QStringLiteral("bluetoothctl"));
    if (btctl.isEmpty()) {
        finishWirelessProbe(wifi, fallbackBluetooth);
        return;
    }

    QProcess *bt = new QProcess(this);
    auto done = std::make_shared<bool>(false);
    auto finish = [this, bt, done, wifi, fallbackBluetooth]() {
        if (*done)
            return;
        *done = true;
        if (bt->state() != QProcess::NotRunning)
            bt->kill();
        bool bluetooth = fallbackBluetooth;
        if (bt->exitStatus() == QProcess::NormalExit && bt->exitCode() == 0) {
            const QString out = QString::fromUtf8(bt->readAllStandardOutput());
            for (const QString &line : out.split(QLatin1Char('\n'))) {
                if (line.trimmed().startsWith(QStringLiteral("Powered:"))) {
                    bluetooth = line.contains(QStringLiteral("yes"), Qt::CaseInsensitive);
                    break;
                }
            }
        }
        bt->deleteLater();
        finishWirelessProbe(wifi, bluetooth);
    };
    connect(bt, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, [finish](int, QProcess::ExitStatus) { finish(); });
    connect(bt, &QProcess::errorOccurred, this, [finish](QProcess::ProcessError err) {
        if (err == QProcess::FailedToStart)
            finish();
    });
    QTimer::singleShot(900, bt, [bt]() {
        if (bt->state() != QProcess::NotRunning)
            bt->kill();
    });
    bt->start(btctl, {QStringLiteral("show")});
}

void VixenSystem::finishWirelessProbe(bool wifi, bool bluetooth)
{
    m_wirelessPollInFlight = false;
    if (wifi != m_wifiEnabled || bluetooth != m_bluetoothEnabled) {
        m_wifiEnabled = wifi;
        m_bluetoothEnabled = bluetooth;
        emit wirelessChanged();
    }
}

void VixenSystem::setVolumeStep(const QString &step)
{
    const QString backend = volumeBackend();
    QProcess p;
    if (backend == QLatin1String("wpctl")) {
        p.start(QStringLiteral("wpctl"),
                {QStringLiteral("set-volume"), QStringLiteral("@DEFAULT_AUDIO_SINK@"), step});
    } else if (backend == QLatin1String("pactl")) {
        const bool up = step.endsWith(QLatin1Char('+'));
        p.start(QStringLiteral("pactl"),
                {QStringLiteral("set-sink-volume"), QStringLiteral("@DEFAULT_SINK@"),
                 up ? QStringLiteral("+5%") : QStringLiteral("-5%")});
    } else if (backend == QLatin1String("amixer")) {
        p.start(QStringLiteral("amixer"),
                {QStringLiteral("-q"), QStringLiteral("-c"), QStringLiteral("0"),
                 QStringLiteral("sset"), QStringLiteral("Master"), step});
    } else {
        return;
    }
    if (!p.waitForFinished(400)) {
        p.kill();
        return;
    }
    QTimer::singleShot(80, this, &VixenSystem::pollVolume);
}

void VixenSystem::volumeUp()
{
    setVolumeStep(QStringLiteral("5%+"));
}

void VixenSystem::volumeDown()
{
    setVolumeStep(QStringLiteral("5%-"));
}

void VixenSystem::toggleMute()
{
    const QString backend = volumeBackend();
    QProcess p;
    if (backend == QLatin1String("wpctl")) {
        p.start(QStringLiteral("wpctl"),
                {QStringLiteral("set-mute"), QStringLiteral("@DEFAULT_AUDIO_SINK@"), QStringLiteral("toggle")});
    } else if (backend == QLatin1String("pactl")) {
        p.start(QStringLiteral("pactl"),
                {QStringLiteral("set-sink-mute"), QStringLiteral("@DEFAULT_SINK@"), QStringLiteral("toggle")});
    } else if (backend == QLatin1String("amixer")) {
        p.start(QStringLiteral("amixer"),
                {QStringLiteral("-q"), QStringLiteral("-c"), QStringLiteral("0"),
                 QStringLiteral("sset"), QStringLiteral("Master"), QStringLiteral("toggle")});
    } else {
        return;
    }
    if (!p.waitForFinished(400)) {
        p.kill();
        return;
    }
    QTimer::singleShot(80, this, &VixenSystem::pollVolume);
}
void VixenSystem::toggleWifi()
{
    ++m_wirelessApplyGeneration;
    const bool target = !m_wifiEnabled;
    if (target)
        saveWirelessPreference(QStringLiteral("wifiEnabled"), true);
    runConnectivityHelper(QStringLiteral("wifi"),
                          target ? QStringLiteral("on") : QStringLiteral("off"));
    QProcess p;
    p.start(QStringLiteral("nmcli"),
            {QStringLiteral("radio"), QStringLiteral("wifi"),
             target ? QStringLiteral("on") : QStringLiteral("off")});
    bool ok = false;
    if (p.waitForFinished(1500) &&
        p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0) {
        ok = true;
    } else {
        p.kill();
    }
    if (ok) {
        if (target != m_wifiEnabled) {
            m_wifiEnabled = target;
            emit wirelessChanged();
        }
        saveWirelessPreference(QStringLiteral("wifiEnabled"), target);
    } else {
        saveWirelessPreference(QStringLiteral("wifiEnabled"), !target);
        runConnectivityHelper(QStringLiteral("wifi"),
                              !target ? QStringLiteral("on") : QStringLiteral("off"));
    }
    QTimer::singleShot(300, this, &VixenSystem::pollWireless);
}

void VixenSystem::pollUsbData()
{
    const QString path = QStringLiteral("/sys/class/android_usb/android0/enable");
    const bool enabled = QFileInfo::exists(path) && readSysText(path) == QStringLiteral("1");
    if (enabled != m_usbDataEnabled) {
        m_usbDataEnabled = enabled;
        emit usbDataChanged();
    }
}

void VixenSystem::toggleUsbData()
{
    const QString helper = QStringLiteral("/usr/local/sbin/vixen-debugctl");
    if (!QFileInfo::exists(helper)) {
        pollUsbData();
        return;
    }
    const bool target = !m_usbDataEnabled;
    QProcess p;
    p.start(helper, { QStringLiteral("usb"),
                      target ? QStringLiteral("normal") : QStringLiteral("data-off") });
    if (!p.waitForFinished(6000) ||
        p.exitStatus() != QProcess::NormalExit || p.exitCode() != 0) {
        if (p.state() != QProcess::NotRunning) {
            p.kill();
            p.waitForFinished(300);
        }
    }
    pollUsbData();
    QTimer::singleShot(350, this, &VixenSystem::pollUsbData);
}

void VixenSystem::toggleBluetooth()
{
    ++m_wirelessApplyGeneration;
    const bool target = !m_bluetoothEnabled;
    if (target) {
        saveWirelessPreference(QStringLiteral("bluetoothEnabled"), true);
        runConnectivityHelper(QStringLiteral("bt"), QStringLiteral("on"));
    }
    bool ok = false;
    const QString btctl = QStandardPaths::findExecutable(QStringLiteral("bluetoothctl"));
    if (!btctl.isEmpty()) {
        QProcess p;
        p.start(btctl, {QStringLiteral("power"), target ? QStringLiteral("on") : QStringLiteral("off")});
        if (p.waitForFinished(4000) &&
            p.exitStatus() == QProcess::NormalExit && p.exitCode() == 0) {
            ok = true;
        } else {
            p.kill();
        }
    }
    if (!ok) {
        QDir rfkillDir(QStringLiteral("/sys/class/rfkill"));
        const QStringList entries = rfkillDir.entryList(
            QStringList() << QStringLiteral("rfkill*"),
            QDir::AllEntries | QDir::NoDotAndDotDot);
        for (const QString &entry : entries) {
            const QString base = QStringLiteral("/sys/class/rfkill/") + entry;
            if (readTextFile(base + QStringLiteral("/type")).compare(QStringLiteral("bluetooth"), Qt::CaseInsensitive) != 0)
                continue;
            QFile f(base + QStringLiteral("/soft"));
            if (f.open(QIODevice::WriteOnly)) {
                f.write(target ? "0" : "1");
                f.close();
                ok = true;
            }
        }
    }
    if (ok) {
        if (!target)
            saveWirelessPreference(QStringLiteral("bluetoothEnabled"), false);
        if (target != m_bluetoothEnabled) {
            m_bluetoothEnabled = target;
            emit wirelessChanged();
        }
        saveWirelessPreference(QStringLiteral("bluetoothEnabled"), target);
        if (!target)
            runConnectivityHelper(QStringLiteral("bt"), QStringLiteral("off"));
    } else if (target) {
        saveWirelessPreference(QStringLiteral("bluetoothEnabled"), false);
        runConnectivityHelper(QStringLiteral("bt"), QStringLiteral("off"));
    }
    QTimer::singleShot(target ? 900 : 350, this, &VixenSystem::pollWireless);
}
void VixenSystem::refreshDebugState()
{
    const QString maxBrightnessFile = debugMaxBrightnessFile();
    const QString savedBrightnessFile = debugBrightnessSavedFile();
    const bool force = QFile::exists(maxBrightnessFile);
    if (force != m_debugForceMaxBrightness) {
        int maxv = readBacklightValue(QStringLiteral("max_brightness"));
        if (maxv <= 0)
            maxv = 255;
        if (force) {
            m_debugForceMaxBrightness = true;
            if (!QFile::exists(savedBrightnessFile)) {
                int raw = readBacklightValue(QStringLiteral("brightness"));
                if (raw <= 0)
                    raw = qRound(maxv * qBound(5, m_brightnessPercent, 100) / 100.0);
                if (raw > 0) {
                    QFile f(savedBrightnessFile);
                    if (f.open(QIODevice::WriteOnly)) {
                        f.write(QByteArray::number(raw));
                        f.close();
                    }
                }
            }
            if (m_screenOn) {
                if (m_backlightAnimTimer)
                    m_backlightAnimTimer->stop();
                m_dimTimer.stop();
                m_dimmed = false;
                m_brightnessRawBeforeDim = -1;
                writeBacklightRaw(maxv);
                if (m_brightnessPercent != 100) {
                    m_brightnessPercent = 100;
                    emit brightnessChanged();
                }
                if (m_screenBrightnessPercent != 100) {
                    m_screenBrightnessPercent = 100;
                    emit screenBrightnessChanged();
                }
            }
        } else {
            m_debugForceMaxBrightness = false;
            const int saved = readSysText(savedBrightnessFile).toInt();
            QFile::remove(savedBrightnessFile);
            if (saved > 0) {
                if (m_screenOn) {
                    if (m_backlightAnimTimer)
                        m_backlightAnimTimer->stop();
                    writeBacklightRaw(saved);
                    QTimer::singleShot(60, this, &VixenSystem::pollBrightness);
                    restartIdleTimer();
                } else {
                    m_backlightRawBeforeOff = saved;
                    QFile f(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-backlight-saved")));
                    if (f.open(QIODevice::WriteOnly)) {
                        f.write(QByteArray::number(saved));
                        f.close();
                    }
                }
            }
        }
    }

    // Launcher debug markers (runtime-only, under /run/vixen-debug).
    const bool dummyApps = QFile::exists(QDir(debugDir()).filePath(QStringLiteral("dummy-apps")));
    const bool disableApps = QFile::exists(QDir(debugDir()).filePath(QStringLiteral("disable-apps-screen")));
    if (dummyApps != m_dummyAppsEnabled || disableApps != m_appsScreenDisabled) {
        m_dummyAppsEnabled = dummyApps;
        m_appsScreenDisabled = disableApps;
        emit debugChanged();
    }
}

void VixenSystem::pollBrightness()
{
    if (!m_screenOn)
        return;
    if (m_debugForceMaxBrightness) {
        if (m_backlightAnimTimer && m_backlightAnimTimer->isActive())
            return;
        int maxv = readBacklightValue(QStringLiteral("max_brightness"));
        if (maxv <= 0)
            maxv = 255;
        const int raw = readBacklightValue(QStringLiteral("brightness"));
        if (raw != maxv)
            writeBacklightRaw(maxv);
        if (m_brightnessPercent != 100) {
            m_brightnessPercent = 100;
            emit brightnessChanged();
        }
        if (m_screenBrightnessPercent != 100) {
            m_screenBrightnessPercent = 100;
            emit screenBrightnessChanged();
        }
        return;
    }
    if (m_backlightAnimTimer && m_backlightAnimTimer->isActive())
        return;
    const int raw = readBacklightValue(QStringLiteral("brightness"));
    const int maxv = readBacklightValue(QStringLiteral("max_brightness"));
    if (maxv <= 0)
        return;
    const int pct = qBound(0, qRound(raw * 100.0 / maxv), 100);
    if (pct != m_screenBrightnessPercent) {
        m_screenBrightnessPercent = pct;
        emit screenBrightnessChanged();
    }
    if (!m_dimmed && pct != m_brightnessPercent) {
        m_brightnessPercent = pct;
        emit brightnessChanged();
    }
}

void VixenSystem::writeBacklightRaw(int raw)
{
    // On YMP-A1 the MTK LED driver exposes both a LED-class and a
    // backlight-class brightness node backed by separate software caches.
    // writeBacklightValue() writes both (plus the generic backlight node on
    // desktop systems) so a write to either interface cannot leave the
    // hardware PWM off/cached out of sync.
    writeBacklightValue(raw);
}

void VixenSystem::syncBacklightInterfaces()
{
    const int raw = readBacklightValue(QStringLiteral("brightness"));
    if (raw <= 0)
        return;
    const int bl = readSysText(QStringLiteral("/sys/class/backlight/lcd-backlight/brightness")).toInt();
    if (bl > 0 && bl != raw)
        writeBacklightRaw(raw);
}

void VixenSystem::fadeBacklightTo(int targetRaw, int durationMs)
{
    targetRaw = qMax(0, targetRaw);
    if (!m_backlightAnimTimer) {
        writeBacklightRaw(targetRaw);
        return;
    }
    m_backlightAnimTimer->stop();
    const int current = readBacklightValue(QStringLiteral("brightness"));
    if (current == targetRaw || durationMs <= 0) {
        writeBacklightRaw(targetRaw);
        return;
    }
    m_backlightAnimStart = current;
    m_backlightAnimTarget = targetRaw;
    m_backlightAnimElapsed = 0;
    m_backlightAnimDuration = qMax(1, durationMs);
    m_backlightAnimTimer->start();
}

void VixenSystem::setBrightness(int percent)
{
    if (!m_screenOn || m_debugForceMaxBrightness)
        return;
    int maxv = readBacklightValue(QStringLiteral("max_brightness"));
    if (maxv <= 0)
        maxv = 255;
    const int clamped = qBound(5, percent, 100);
    const int raw = qRound(maxv * clamped / 100.0);

    m_dimTimer.stop();
    m_dimmed = false;
    m_brightnessRawBeforeDim = -1;
    if (m_backlightAnimTimer)
        m_backlightAnimTimer->stop();
    writeBacklightRaw(raw);

    if (m_settings) {
        m_settings->setValue(QStringLiteral("brightnessPercent"), clamped);
        m_settings->sync();
    }
    if (clamped != m_brightnessPercent) {
        m_brightnessPercent = clamped;
        emit brightnessChanged();
    }
    if (clamped != m_screenBrightnessPercent) {
        m_screenBrightnessPercent = clamped;
        emit screenBrightnessChanged();
    }
    restartIdleTimer();
    QTimer::singleShot(80, this, &VixenSystem::pollBrightness);
}
void VixenSystem::loadTheme()
{
    if (!m_themeSettings)
        return;
    m_themeSettings->sync();
    const QString rawAccent = m_themeSettings->value(QStringLiteral("accent"), QStringLiteral("orange")).toString();
    const QString rawBackground = m_themeSettings->value(QStringLiteral("background"), QStringLiteral("accent")).toString();
    const QString rawWallpaper = m_themeSettings->value(QStringLiteral("wallpaper"), QStringLiteral("none")).toString().trimmed();
    const QString wallpaper = rawWallpaper.isEmpty() ? QStringLiteral("none") : rawWallpaper;
    const QString wallpaperSource = resolveWallpaperSource(wallpaper);
    const bool wallpaperLight = (wallpaperSource == m_wallpaperSource)
            ? m_wallpaperLight : computeWallpaperLight(wallpaperSource);
    const VixenTheme theme = vixenMakeTheme(rawAccent, rawBackground);
    // Keep the early boot-splash raw/PNG selector in sync with the saved theme.
    updateSplashLinks();
    if (theme.accentName != m_theme.accentName ||
        theme.backgroundName != m_theme.backgroundName ||
        theme.light != m_theme.light ||
        theme.backgroundColor != m_theme.backgroundColor ||
        wallpaper != m_wallpaper ||
        wallpaperSource != m_wallpaperSource ||
        wallpaperLight != m_wallpaperLight) {
        m_theme = theme;
        m_wallpaper = wallpaper;
        m_wallpaperSource = wallpaperSource;
        m_wallpaperLight = wallpaperLight;
        emit themeChanged();
    }
}

void VixenSystem::notifyFirstFrame()
{
    if (m_firstFrameNotified)
        return;
    m_firstFrameNotified = true;
    emit firstFrameRendered();
}

void VixenSystem::notifyBootComplete()
{
    if (m_bootComplete)
        return;
    m_bootComplete = true;
    // Restore the user's persisted brightness before starting the idle/dim
    // timers; the idle timeout itself starts only after the shell has booted.
    applySavedBrightness();
    restartIdleTimer();
    // Apply persisted Wi-Fi/Bluetooth radio preferences after boot services
    // are up, without blocking the UI thread.
    QTimer::singleShot(150, this, &VixenSystem::applySavedWirelessStates);
}

void VixenSystem::saveWirelessPreference(const QString &key, bool value)
{
    if (!m_settings)
        return;
    m_settings->setValue(key, value);
    m_settings->sync();
}

void VixenSystem::applySavedWirelessStates()
{
    if (!m_settings)
        return;
    ++m_wirelessApplyGeneration;
    const quint64 generation = m_wirelessApplyGeneration;
    m_settings->sync();
    const bool wantWifi = m_settings->value(QStringLiteral("wifiEnabled"), true).toBool();
    const bool wantBluetooth = m_settings->value(QStringLiteral("bluetoothEnabled"), true).toBool();
    runConnectivityHelper(QStringLiteral("boot"));
    applyWirelessPreference(true, wantWifi, generation, 0);
    applyWirelessPreference(false, wantBluetooth, generation, 0);
}

void VixenSystem::applyWirelessPreference(bool wifi, bool want, quint64 generation, int attempt)
{
    if (generation != m_wirelessApplyGeneration)
        return;
    QString program;
    QStringList args;
    if (wifi) {
        program = QStandardPaths::findExecutable(QStringLiteral("nmcli"));
        if (program.isEmpty())
            program = QStringLiteral("nmcli");
        args << QStringLiteral("radio") << QStringLiteral("wifi")
             << (want ? QStringLiteral("on") : QStringLiteral("off"));
    } else {
        program = QStandardPaths::findExecutable(QStringLiteral("bluetoothctl"));
        if (program.isEmpty()) {
            QDir rfkillDir(QStringLiteral("/sys/class/rfkill"));
            const QStringList entries = rfkillDir.entryList(
                QStringList() << QStringLiteral("rfkill*"),
                QDir::AllEntries | QDir::NoDotAndDotDot);
            for (const QString &entry : entries) {
                const QString base = QStringLiteral("/sys/class/rfkill/") + entry;
                if (readTextFile(base + QStringLiteral("/type"))
                        .compare(QStringLiteral("bluetooth"), Qt::CaseInsensitive) != 0)
                    continue;
                QFile f(base + QStringLiteral("/soft"));
                if (f.open(QIODevice::WriteOnly)) {
                    f.write(want ? "0" : "1");
                    f.close();
                }
            }
            return;
        }
        args << QStringLiteral("power") << (want ? QStringLiteral("on") : QStringLiteral("off"));
    }

    QProcess *p = new QProcess(this);
    auto done = std::make_shared<bool>(false);
    auto finish = [this, p, done, wifi, want, generation, attempt](bool ok) {
        if (*done)
            return;
        *done = true;
        if (p->state() != QProcess::NotRunning)
            p->kill();
        p->deleteLater();
        if (generation != m_wirelessApplyGeneration)
            return;
        if (ok) {
            if (wifi) {
                if (want != m_wifiEnabled) {
                    m_wifiEnabled = want;
                    emit wirelessChanged();
                }
            } else {
                if (want != m_bluetoothEnabled) {
                    m_bluetoothEnabled = want;
                    emit wirelessChanged();
                }
            }
            QTimer::singleShot(350, this, &VixenSystem::pollWireless);
        } else if (attempt < 20) {
            QTimer::singleShot(500, this, [this, wifi, want, generation, attempt]() {
                applyWirelessPreference(wifi, want, generation, attempt + 1);
            });
        }
    };
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
            [finish](int code, QProcess::ExitStatus status) {
                finish(status == QProcess::NormalExit && code == 0);
            });
    connect(p, &QProcess::errorOccurred, this, [finish](QProcess::ProcessError err) {
        if (err == QProcess::FailedToStart)
            finish(false);
    });
    QTimer::singleShot(2500, p, [p]() {
        if (p->state() != QProcess::NotRunning)
            p->kill();
    });
    p->start(program, args);
}

void VixenSystem::loadBootLogs()
{
    if (!m_settings)
        return;
    m_settings->sync();
    const bool enabled = m_settings->value(QStringLiteral("bootLogs"), false).toBool();
    if (enabled == m_bootLogs)
        return;
    m_bootLogs = enabled;
    emit bootLogsChanged();
}

void VixenSystem::reloadStatusBarSettings()
{
    if (!m_settings)
        return;
    m_settings->sync();
    const bool battery = m_settings->value(QStringLiteral("statusBarBatteryPercentage"), true).toBool();
    const bool volume = m_settings->value(QStringLiteral("statusBarVolumeIndicator"), true).toBool();
    if (battery == m_statusBarBatteryPercentage && volume == m_statusBarVolumeIndicator)
        return;
    m_statusBarBatteryPercentage = battery;
    m_statusBarVolumeIndicator = volume;
    emit statusBarSettingsChanged();
}

void VixenSystem::reloadHomeLayout()
{
    if (!m_settings)
        return;
    m_settings->sync();
    const int count = qBound(1, m_settings->value(QStringLiteral("homeShortcutCount"), 6).toInt(), 7);
    QStringList pinned = m_settings->contains(QStringLiteral("pinnedApps"))
            ? m_settings->value(QStringLiteral("pinnedApps")).toStringList()
            : defaultPinnedAppIds();
    QStringList clean;
    for (const QString &id : pinned) {
        if (!id.isEmpty() && !clean.contains(id))
            clean.append(id);
    }
    while (clean.size() > count)
        clean.removeLast();
    if (count != m_homeShortcutCount || clean != m_pinnedAppIds) {
        m_homeShortcutCount = count;
        m_pinnedAppIds = clean;
        emit homeLayoutChanged();
    }
}

void VixenSystem::reloadAddedHostApps()
{
    if (!m_settings)
        return;
    m_settings->sync();
    QStringList clean;
    const QStringList stored = m_settings->value(QStringLiteral("addedHostApps")).toStringList();
    for (const QString &id : stored) {
        if (!id.isEmpty() && !clean.contains(id))
            clean.append(id);
    }
    if (clean != m_addedHostAppIds) {
        m_addedHostAppIds = clean;
        emit hostAppsChanged();
    }
}

void VixenSystem::refreshHostApps()
{
    if (m_hostScanThread)
        return;
    m_hostScanThread = QThread::create([this]() {
        const QHash<QString, VixenHostApp> scanned = scanHostApplications();
        QVariantList list;
        QStringList keys = scanned.keys();
        keys.sort(Qt::CaseInsensitive);
        for (const QString &id : keys) {
            const VixenHostApp &app = scanned.value(id);
            QVariantMap m;
            m.insert(QStringLiteral("appId"), app.appId);
            m.insert(QStringLiteral("desktopId"), app.desktopId);
            m.insert(QStringLiteral("title"), app.title);
            m.insert(QStringLiteral("description"), app.description);
            m.insert(QStringLiteral("iconSource"), app.iconSource);
            m.insert(QStringLiteral("mobile"), app.mobile);
            m.insert(QStringLiteral("gtk"), app.gtk);
            list.append(m);
        }
        QMetaObject::invokeMethod(this, [this, scanned, list]() {
            QThread *thread = m_hostScanThread;
            m_hostScanThread = nullptr;
            m_hostApps = scanned;
            m_hostAppsVariant = list;
            m_hostAppsScanned = true;
            emit hostAppsChanged();
            if (thread) {
                thread->wait(200);
                thread->deleteLater();
            }
        }, Qt::QueuedConnection);
    });
    m_hostScanThread->start();
}

void VixenSystem::rescanHostApps()
{
    refreshHostApps();
}

QString VixenSystem::hostAppsJson()
{
    if (!m_hostAppsScanned)
        refreshHostApps();
    QJsonArray apps;
    for (const QVariant &v : m_hostAppsVariant) {
        const QVariantMap m = v.toMap();
        QJsonObject o;
        o.insert(QStringLiteral("appId"), m.value(QStringLiteral("appId")).toString());
        o.insert(QStringLiteral("desktopId"), m.value(QStringLiteral("desktopId")).toString());
        o.insert(QStringLiteral("title"), m.value(QStringLiteral("title")).toString());
        o.insert(QStringLiteral("description"), m.value(QStringLiteral("description")).toString());
        o.insert(QStringLiteral("iconSource"), m.value(QStringLiteral("iconSource")).toString());
        o.insert(QStringLiteral("mobile"), m.value(QStringLiteral("mobile")).toBool());
        o.insert(QStringLiteral("gtk"), m.value(QStringLiteral("gtk")).toBool());
        o.insert(QStringLiteral("added"),
                 m_addedHostAppIds.contains(m.value(QStringLiteral("appId")).toString()));
        apps.append(o);
    }
    QJsonArray added;
    for (const QString &id : m_addedHostAppIds)
        added.append(id);
    QJsonObject root;
    root.insert(QStringLiteral("apps"), apps);
    root.insert(QStringLiteral("added"), added);
    return QString::fromUtf8(QJsonDocument(root).toJson(QJsonDocument::Compact));
}

bool VixenSystem::addHostApp(const QString &appId)
{
    if (!m_hostAppsScanned)
        refreshHostApps();
    if (!m_hostApps.contains(appId))
        return false;
    if (m_addedHostAppIds.contains(appId))
        return true;
    m_addedHostAppIds.append(appId);
    if (m_settings) {
        m_settings->sync();
        m_settings->setValue(QStringLiteral("addedHostApps"), m_addedHostAppIds);
        m_settings->sync();
    }
    emit hostAppsChanged();
    return true;
}

bool VixenSystem::removeHostApp(const QString &appId)
{
    if (!m_hostAppsScanned)
        refreshHostApps();
    bool changed = m_addedHostAppIds.removeAll(appId) > 0;
    bool pinnedChanged = false;
    if (m_settings) {
        m_settings->sync();
        QStringList pinned = m_pinnedAppIds;
        if (pinned.removeAll(appId) > 0) {
            m_pinnedAppIds = pinned;
            m_settings->setValue(QStringLiteral("pinnedApps"), pinned);
            pinnedChanged = true;
        }
        if (changed) {
            m_settings->setValue(QStringLiteral("addedHostApps"), m_addedHostAppIds);
        }
        m_settings->sync();
    }
    if (changed)
        emit hostAppsChanged();
    if (pinnedChanged)
        emit homeLayoutChanged();
    return changed || pinnedChanged;
}

bool VixenSystem::isAppPinned(const QString &appId) const
{
    return m_pinnedAppIds.contains(appId);
}

void VixenSystem::togglePinnedApp(const QString &appId)
{
    if (!m_settings || appId.isEmpty())
        return;
    m_settings->sync();
    const int count = qBound(1, m_settings->value(QStringLiteral("homeShortcutCount"), 6).toInt(), 7);
    QStringList pinned = m_pinnedAppIds;
    const int existing = pinned.indexOf(appId);
    if (existing >= 0) {
        pinned.removeAt(existing);
    } else {
        // Never override an existing shortcut: when the list is full the
        // shell shakes the target row and cancels the pin request.
        if (pinned.size() >= count)
            return;
        pinned.append(appId);
    }
    m_settings->setValue(QStringLiteral("homeShortcutCount"), count);
    m_settings->setValue(QStringLiteral("pinnedApps"), pinned);
    m_settings->sync();
    m_homeShortcutCount = count;
    m_pinnedAppIds = pinned;
    emit homeLayoutChanged();
}

void VixenSystem::setPinnedAppOrder(const QStringList &appIds)
{
    if (!m_settings)
        return;
    m_settings->sync();
    const int count = qBound(1, m_settings->value(QStringLiteral("homeShortcutCount"), 6).toInt(), 7);
    QStringList clean;
    for (const QString &id : appIds) {
        if (id.isEmpty() || clean.contains(id) || !m_pinnedAppIds.contains(id))
            continue;
        clean.append(id);
        if (clean.size() >= count)
            break;
    }
    if (clean == m_pinnedAppIds)
        return;
    m_settings->setValue(QStringLiteral("homeShortcutCount"), count);
    m_settings->setValue(QStringLiteral("pinnedApps"), clean);
    m_settings->sync();
    m_homeShortcutCount = count;
    m_pinnedAppIds = clean;
    emit homeLayoutChanged();
}

void VixenSystem::setNowPlaying(bool visible, const QString &title, const QString &album)
{
    if (visible == m_nowPlayingVisible &&
        title == m_nowPlayingTitle &&
        album == m_nowPlayingAlbum)
        return;
    m_nowPlayingVisible = visible;
    m_nowPlayingTitle = title;
    m_nowPlayingAlbum = album;
    emit nowPlayingChanged();
}

void VixenSystem::refreshNowPlaying()
{
    if (!m_screenOn || m_nowPlayingInFlight)
        return;
    if (!m_mprisServicePresent) {
        setNowPlaying(false, QString(), QString());
        return;
    }
    m_nowPlayingInFlight = true;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.mpris.MediaPlayer2.vixen"),
        QStringLiteral("/org/mpris/MediaPlayer2"),
        QStringLiteral("org.freedesktop.DBus.Properties"),
        QStringLiteral("Get"));
    msg << QStringLiteral("org.mpris.MediaPlayer2.Player")
        << QStringLiteral("PlaybackStatus");
    QDBusPendingCallWatcher *statusWatcher =
        new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(msg), this);
    connect(statusWatcher, &QDBusPendingCallWatcher::finished, this,
            [this](QDBusPendingCallWatcher *w) {
        w->deleteLater();
        const QDBusMessage reply = w->reply();
        if (reply.type() != QDBusMessage::ReplyMessage) {
            m_nowPlayingInFlight = false;
            m_mprisServicePresent = false;
            setNowPlaying(false, QString(), QString());
            return;
        }
        QVariant value = reply.arguments().value(0);
        if (value.metaType() == QMetaType::fromType<QDBusVariant>())
            value = value.value<QDBusVariant>().variant();
        const QString status = value.toString();
        if (status != QLatin1String("Playing")) {
            m_nowPlayingInFlight = false;
            setNowPlaying(false, QString(), QString());
            return;
        }
        QDBusMessage metaMsg = QDBusMessage::createMethodCall(
            QStringLiteral("org.mpris.MediaPlayer2.vixen"),
            QStringLiteral("/org/mpris/MediaPlayer2"),
            QStringLiteral("org.freedesktop.DBus.Properties"),
            QStringLiteral("Get"));
        metaMsg << QStringLiteral("org.mpris.MediaPlayer2.Player")
                << QStringLiteral("Metadata");
        QDBusPendingCallWatcher *metaWatcher =
            new QDBusPendingCallWatcher(QDBusConnection::sessionBus().asyncCall(metaMsg), this);
        connect(metaWatcher, &QDBusPendingCallWatcher::finished, this,
                [this](QDBusPendingCallWatcher *mw) {
            m_nowPlayingInFlight = false;
            mw->deleteLater();
            const QDBusMessage mreply = mw->reply();
            if (mreply.type() != QDBusMessage::ReplyMessage) {
                setNowPlaying(false, QString(), QString());
                return;
            }
            QVariant mvalue = mreply.arguments().value(0);
            if (mvalue.metaType() == QMetaType::fromType<QDBusVariant>())
                mvalue = mvalue.value<QDBusVariant>().variant();
            QVariantMap metadata;
            if (mvalue.metaType() == QMetaType::fromType<QVariantMap>()) {
                metadata = mvalue.toMap();
            } else if (mvalue.metaType() == QMetaType::fromType<QDBusArgument>()) {
                const QDBusArgument arg = mvalue.value<QDBusArgument>();
                arg >> metadata;
            }
            const QString title = metadata.value(QStringLiteral("xesam:title")).toString().trimmed();
            QString album = metadata.value(QStringLiteral("xesam:album")).toString().trimmed();
            if (title.isEmpty()) {
                setNowPlaying(false, QString(), QString());
                return;
            }
            if (album.isEmpty())
                album = QStringLiteral("Unknown album");
            setNowPlaying(true, title, album);
        });
    });
}

void VixenSystem::restartIdleTimer()
{
    if (m_dimmed && m_screenOn)
        restoreBrightnessFromDim();
    if (m_screenOn && m_bootComplete && m_idleTimeoutSeconds > 0) {
        m_idleTimer.start(m_idleTimeoutSeconds * 1000);
        if (m_idleTimeoutSeconds > 10 && !m_debugForceMaxBrightness)
            m_dimTimer.start((m_idleTimeoutSeconds - 10) * 1000);
        else
            m_dimTimer.stop();
    } else {
        m_idleTimer.stop();
        m_dimTimer.stop();
    }
}

void VixenSystem::dimBeforeSleep()
{
    if (!m_screenOn || m_dimmed || m_debugForceMaxBrightness)
        return;
    if (m_idleTimeoutSeconds <= 10 || !m_idleTimer.isActive())
        return;
    const int raw = readBacklightValue(QStringLiteral("brightness"));
    if (raw <= 0)
        return;
    m_brightnessRawBeforeDim = raw;
    m_dimmed = true;
    if (m_backlightAnimTimer)
        m_backlightAnimTimer->stop();
    const int dimRaw = qMax(1, qRound(raw * 0.25));
    fadeBacklightTo(dimRaw, 450);
}

void VixenSystem::restoreBrightnessFromDim()
{
    if (!m_dimmed)
        return;
    m_dimmed = false;
    const int raw = m_brightnessRawBeforeDim;
    m_brightnessRawBeforeDim = -1;
    if (raw > 0 && m_screenOn && !m_debugForceMaxBrightness) {
        if (m_backlightAnimTimer)
            m_backlightAnimTimer->stop();
        fadeBacklightTo(raw, 180);
        QTimer::singleShot(220, this, &VixenSystem::pollBrightness);
    }
}

void VixenSystem::applySavedBrightness()
{
    if (!m_settings || !m_screenOn || m_debugForceMaxBrightness || m_dimmed)
        return;
    const QVariant value = m_settings->value(QStringLiteral("brightnessPercent"));
    if (!value.isValid())
        return;
    bool ok = false;
    const int pct = qBound(5, value.toInt(&ok), 100);
    if (!ok)
        return;
    int maxv = readBacklightValue(QStringLiteral("max_brightness"));
    if (maxv <= 0)
        maxv = 255;
    if (m_backlightAnimTimer)
        m_backlightAnimTimer->stop();
    writeBacklightRaw(qRound(maxv * pct / 100.0));
    if (pct != m_brightnessPercent) {
        m_brightnessPercent = pct;
        emit brightnessChanged();
    }
    if (pct != m_screenBrightnessPercent) {
        m_screenBrightnessPercent = pct;
        emit screenBrightnessChanged();
    }
    QTimer::singleShot(80, this, &VixenSystem::pollBrightness);
}

void VixenSystem::setIdleTimeoutSeconds(int seconds)
{
    seconds = qBound(0, seconds, 3600);
    if (seconds == m_idleTimeoutSeconds)
        return;
    m_idleTimeoutSeconds = seconds;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("idleTimeoutSeconds"), seconds);
        m_settings->sync();
    }
    restartIdleTimer();
    emit idleTimeoutSecondsChanged();
}

/*
 * Power/backlight: save exact raw brightness to /run/vixen-qt-backlight-saved,
 * write 0, stop the idle timer. screenWake() reverses this. The session scripts
 * also check that saved file to recover after a shell crash.
 */
void VixenSystem::screenOff()
{
    if (!m_screenOn)
        return;
    if (m_dimmed && m_brightnessRawBeforeDim > 0) {
        m_backlightRawBeforeOff = m_brightnessRawBeforeDim;
    } else {
        m_backlightRawBeforeOff = readBacklightValue(QStringLiteral("brightness"));
    }
    if (m_backlightRawBeforeOff <= 0) {
        int maxv = readBacklightValue(QStringLiteral("max_brightness"));
        if (maxv <= 0)
            maxv = 255;
        m_backlightRawBeforeOff = qRound(maxv * qBound(5, m_brightnessPercent, 100) / 100.0);
    }
    {
        QFile f(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-backlight-saved")));
        if (f.open(QIODevice::WriteOnly)) {
            f.write(QByteArray::number(m_backlightRawBeforeOff));
            f.close();
        }
    }
    m_screenOn = false;
    m_idleTimer.stop();
    m_dimTimer.stop();
    m_dimmed = false;
    m_brightnessRawBeforeDim = -1;
    m_timer.stop();
    m_headphoneTimer.stop();
    m_wirelessTimer.stop();
    if (m_nowPlayingTimer)
        m_nowPlayingTimer->stop();
    emit screenOnChanged();
    fadeBacklightTo(0, 200);
    // Power down the display only after the backlight fade so sleep looks smooth.
    QTimer::singleShot(260, this, [this]() {
        if (!m_screenOn) {
            setDisplayPower(false);
            applyScreenPowerPolicy(QStringLiteral("screen-off"));
        }
    });
}

void VixenSystem::screenWake()
{
    if (m_screenOn) {
        restartIdleTimer();
        return;
    }
    // Stop the screen-off suspend loop and restore the all-big-core UI policy
    // BEFORE resuming the display: the fb0/blank unblank call blocks for the
    // ~660 ms LCM init sequence, which previously let vixen-suspend re-suspend
    // mid-wake (screen flashes/fails to wake).
    applyScreenPowerPolicy(QStringLiteral("screen-on"));
    setDisplayPower(true);
    int raw = m_backlightRawBeforeOff;
    if (m_debugForceMaxBrightness || raw <= 0) {
        int maxv = readBacklightValue(QStringLiteral("max_brightness"));
        if (maxv <= 0)
            maxv = 255;
        raw = m_debugForceMaxBrightness
                  ? maxv
                  : qRound(maxv * qBound(5, m_brightnessPercent, 100) / 100.0);
    }
    QFile::remove(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-backlight-saved")));
    m_backlightRawBeforeOff = -1;
    m_dimmed = false;
    m_brightnessRawBeforeDim = -1;
    m_dimTimer.stop();
    m_screenOn = true;
    emit screenOnChanged();
    fadeBacklightTo(raw, 220);
    m_timer.start(3000);
    m_headphoneTimer.start(500);
    m_wirelessTimer.start(8000);
    if (m_nowPlayingTimer)
        m_nowPlayingTimer->start(1000);
    m_refreshTick = 0;
    refresh();
    refreshNowPlaying();
    pollHeadphones();
    pollWireless();
    QTimer::singleShot(80, this, &VixenSystem::pollBrightness);
    restartIdleTimer();
}

void VixenSystem::toggleScreen()
{
    if (m_screenOn)
        screenOff();
    else
        screenWake();
}

void VixenSystem::reboot()
{
    if (!m_screenOn)
        screenWake();
    updateSplashLinks();
    {
        QFile f(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-session-stop")));
        if (f.open(QIODevice::WriteOnly))
            f.close();
    }
    QString rebootBin = QFileInfo::exists(QStringLiteral("/usr/sbin/reboot"))
                            ? QStringLiteral("/usr/sbin/reboot")
                            : QStandardPaths::findExecutable(QStringLiteral("reboot"));
    if (rebootBin.isEmpty())
        rebootBin = QStringLiteral("reboot");
    if (!QProcess::startDetached(rebootBin, QStringList()))
        QFile::remove(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-session-stop")));
}

void VixenSystem::powerOff()
{
    if (!m_screenOn)
        screenWake();
    updateSplashLinks();
    {
        QFile f(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-session-stop")));
        if (f.open(QIODevice::WriteOnly))
            f.close();
    }
    QString poweroffBin = QFileInfo::exists(QStringLiteral("/usr/sbin/poweroff"))
                              ? QStringLiteral("/usr/sbin/poweroff")
                              : QStandardPaths::findExecutable(QStringLiteral("poweroff"));
    if (poweroffBin.isEmpty())
        poweroffBin = QStringLiteral("poweroff");
    if (!QProcess::startDetached(poweroffBin, QStringList()))
        QFile::remove(VixenPaths::runtimeStatePath(QStringLiteral("vixen-qt-session-stop")));
}

/*
 * Input/event filter:
 *  - Power key press starts a 650 ms long-press timer; release before timeout
 *    emits powerKey(), timeout emits powerLongPressed(). Auto-repeat ignored.
 *  - Volume/media keys map to wpctl/MPRIS commands and shell OSD signals.
 *  - Mouse/touch/key activity resets the idle timeout while screen is on.
 */
bool VixenSystem::eventFilter(QObject *watched, QEvent *event)
{
    const QEvent::Type type = event->type();
    if (type == QEvent::MouseButtonPress || type == QEvent::TouchBegin) {
        if (m_screenOn)
            restartIdleTimer();
        return QObject::eventFilter(watched, event);
    }

    if (type == QEvent::KeyPress) {
        QKeyEvent *ke = static_cast<QKeyEvent *>(event);
        const int key = ke->key();
        if (key == Qt::Key_PowerOff || key == Qt::Key_PowerDown ||
            key == Qt::Key_WakeUp || key == Qt::Key_Sleep ||
            key == Qt::Key_Standby) {
            if (!ke->isAutoRepeat()) {
                m_powerKeyDown = true;
                m_powerLongFired = false;
                m_powerLongTimer.start();
                if (m_screenOn)
                    restartIdleTimer();
            }
            return true;
        }
        if (!ke->isAutoRepeat()) {
            switch (key) {
            case Qt::Key_VolumeUp:
                volumeUp();
                emit volumeKey();
                return true;
            case Qt::Key_VolumeDown:
                volumeDown();
                emit volumeKey();
                return true;
            case Qt::Key_VolumeMute:
                toggleMute();
                emit volumeKey();
                return true;
            case Qt::Key_MediaPrevious:
            case Qt::Key_AudioRewind:
                mediaPrevious();
                emit mediaKey(QStringLiteral("previous"));
                return true;
            case Qt::Key_MediaTogglePlayPause:
            case Qt::Key_MediaPlay:
            case Qt::Key_MediaPause:
                mediaPlayPause();
                emit mediaKey(QStringLiteral("playpause"));
                return true;
            case Qt::Key_MediaNext:
            case Qt::Key_AudioForward:
                mediaNext();
                emit mediaKey(QStringLiteral("next"));
                return true;
            default:
                break;
            }
        }
        if (m_screenOn)
            restartIdleTimer();
    } else if (type == QEvent::KeyRelease) {
        QKeyEvent *ke = static_cast<QKeyEvent *>(event);
        const int key = ke->key();
        if (key == Qt::Key_PowerOff || key == Qt::Key_PowerDown ||
            key == Qt::Key_WakeUp || key == Qt::Key_Sleep ||
            key == Qt::Key_Standby) {
            if (!ke->isAutoRepeat() && m_powerKeyDown) {
                m_powerLongTimer.stop();
                const bool wasLong = m_powerLongFired;
                m_powerKeyDown = false;
                m_powerLongFired = false;
                if (!wasLong)
                    emit powerKey();
            }
            return true;
        }
    }
    return QObject::eventFilter(watched, event);
}

void VixenSystem::sendMprisCommand(const QString &method)
{
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return;

    QDBusMessage listMsg = QDBusMessage::createMethodCall(
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("/org/freedesktop/DBus"),
        QStringLiteral("org.freedesktop.DBus"),
        QStringLiteral("ListNames"));
    QDBusMessage reply = bus.call(listMsg, QDBus::Block, 300);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return;

    const QStringList names = reply.arguments().first().toStringList();
    for (const QString &name : names) {
        if (!name.startsWith(QStringLiteral("org.mpris.MediaPlayer2.")))
            continue;
        QDBusMessage msg = QDBusMessage::createMethodCall(
            name,
            QStringLiteral("/org/mpris/MediaPlayer2"),
            QStringLiteral("org.mpris.MediaPlayer2.Player"),
            method);
        bus.send(msg);
        return;
    }
}

/*
 * Generic app control D-Bus calls (synchronous for predicates; async send for
 * ShowUi/exit). Service org.vixen.App.<id>, path /org/vixen/App, interface
 * org.vixen.App. See docs/APPS.md for method semantics.
 */
bool VixenSystem::callAppControl(const QString &id, const QString &method, QVariant *result)
{
    if (id.isEmpty())
        return false;
    if (id.startsWith(QStringLiteral("host:")))
        return false;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return false;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.App.") + id,
        QStringLiteral("/org/vixen/App"),
        QStringLiteral("org.vixen.App"),
        method);
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 800);
    if (reply.type() != QDBusMessage::ReplyMessage)
        return false;
    if (result)
        *result = reply.arguments().value(0);
    return true;
}

void VixenSystem::sendAppControl(const QString &id, const QString &method)
{
    if (id.isEmpty())
        return;
    if (id.startsWith(QStringLiteral("host:")))
        return;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.App.") + id,
        QStringLiteral("/org/vixen/App"),
        QStringLiteral("org.vixen.App"),
        method);
    bus.send(msg);
}

void VixenSystem::sendAppControlArg(const QString &id, const QString &method, const QVariant &arg)
{
    if (id.isEmpty())
        return;
    if (id.startsWith(QStringLiteral("host:")))
        return;
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected())
        return;
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.App.") + id,
        QStringLiteral("/org/vixen/App"),
        QStringLiteral("org.vixen.App"),
        method);
    msg.setArguments(QVariantList() << arg);
    bus.send(msg);
}

void VixenSystem::mediaPrevious()
{
    sendMprisCommand(QStringLiteral("Previous"));
}

void VixenSystem::mediaPlayPause()
{
    sendMprisCommand(QStringLiteral("PlayPause"));
}

void VixenSystem::mediaNext()
{
    sendMprisCommand(QStringLiteral("Next"));
}
bool VixenSystem::appRunning() const
{
    return m_appProcess && m_appProcess->state() != QProcess::NotRunning;
}

/*
 * Launch or resume an app. Backgrounded processes (e.g. Music) are promoted
 * with ShowUi() instead of spawning a second instance. Qt Wayland clients are
 * configured for GPU rendering through Mali/libhybris Wayland EGL.
 */
bool VixenSystem::launchHostApp(const QString &appId)
{
    if (!m_hostAppsScanned)
        refreshHostApps();
    const auto it = m_hostApps.constFind(appId);
    if (it == m_hostApps.constEnd())
        return false;
    return startAppProcess(appId, it->program, it->arguments, true);
}

bool VixenSystem::launchApp(const QString &id, const QString &commandLine)
{
    if (id.startsWith(QStringLiteral("host:"))) {
        if (!m_hostAppsScanned)
            refreshHostApps();
        return launchHostApp(id);
    }
    // Resume a backgrounded instance of this app (if it kept itself alive).
    if (m_backgroundApps.contains(id)) {
        QProcess *existing = m_backgroundApps.take(id);
        if (existing && existing->state() != QProcess::NotRunning) {
            if (m_appProcess)
                stopApp();
            m_appProcess = existing;
            m_currentAppId = id;
            sendAppControl(id, QStringLiteral("ShowUi"));
            emit appStateChanged();
            return true;
        }
        if (existing)
            existing->deleteLater();
    }

    // QML tiles historically reference /opt/vixen-qt/apps/...; rewrite that
    // prefix to the resolved data directory so standalone installed shells
    // can drop optional apps into <data-dir>/apps/ without QML changes.
    QString resolvedCommand = commandLine;
    static const QString kLegacyPrefix = QStringLiteral("/opt/vixen-qt/");
    if (resolvedCommand.startsWith(kLegacyPrefix))
        resolvedCommand.replace(0, kLegacyPrefix.size(), VixenPaths::dataDir() + QLatin1Char('/'));

    QStringList parts = QProcess::splitCommand(resolvedCommand);
    if (parts.isEmpty())
        return false;

    const QString program = parts.takeFirst();
    return startAppProcess(id, program, parts);
}

/*
 * Spawn a GPU Wayland client process with the standard launch environment.
 * Used by launchApp() and playMusicFolder() (which passes an explicit argv
 * without going through shell command-line splitting).
 */
bool VixenSystem::startAppProcess(const QString &id, const QString &program,
                                  const QStringList &args, bool hostApp)
{
    if (m_appProcess)
        stopApp();

    QProcess *p = new QProcess(this);
    QProcessEnvironment env = QProcessEnvironment::systemEnvironment();
    const QString inheritedLdLibraryPath = env.value(QStringLiteral("LD_LIBRARY_PATH"));
    const char *stripEnv[] = {
        "LD_PRELOAD", "LD_LIBRARY_PATH", "QML_IMPORT_PATH",
        "QT_VIRTUALKEYBOARD_STYLE", "QT_QPA_EGLFS_FB",
        "QT_QPA_EGLFS_INTEGRATION", "QT_QPA_EGLFS_FORCE888",
        "QT_QPA_EGLFS_DISABLE_INPUT", "QT_WAYLAND_SERVER_BUFFER_INTEGRATION",
        "QT_WAYLAND_CLIENT_BUFFER_INTEGRATION", "QT_WAYLAND_HARDWARE_INTEGRATION",
        "QT_WAYLAND_HARDWARE_LAYER_INTEGRATION",
        "QT_IM_MODULE", "HYBRIS_LINKER_DIR", "HYBRIS_LD_LIBRARY_PATH",
        "HYBRIS_ANDROID_SDK_VERSION", "HYBRIS_EGLPLATFORM",
        "QT_QUICK_BACKEND", "QSG_RHI_BACKEND"
    };
    for (const char *key : stripEnv)
        env.remove(QString::fromLatin1(key));
    env.insert(QStringLiteral("QT_QPA_PLATFORM"), QStringLiteral("wayland"));
    // Settings > Debug: disable GPU acceleration for bundled apps using the
    // Qt Quick software renderer (runtime marker; applies to new launches).
    const bool disableGpu = QFile::exists(
        QDir(debugDir()).filePath(QStringLiteral("disable-gpu-acceleration")));
    if (disableGpu)
        env.insert(QStringLiteral("QT_QUICK_BACKEND"), QStringLiteral("software"));
    else
        env.insert(QStringLiteral("QSG_RHI_BACKEND"), QStringLiteral("opengl"));
    if (disableGpu) {
        env.insert(QStringLiteral("VIXEN_DISABLE_GPU"), QStringLiteral("1"));
        env.insert(QStringLiteral("LIBGL_ALWAYS_SOFTWARE"), QStringLiteral("1"));
    }
    env.insert(QStringLiteral("QT_WAYLAND_DISABLE_WINDOWDECORATION"), QStringLiteral("1"));
    env.insert(QStringLiteral("WAYLAND_DISPLAY"), QStringLiteral("wayland-vixen"));
    if (hostApp) {
        // External host applications are Wayland-only clients inside Vixen.
        env.remove(QStringLiteral("DISPLAY"));
        env.remove(QStringLiteral("WAYLAND_SOCKET"));
        env.insert(QStringLiteral("GDK_BACKEND"), QStringLiteral("wayland"));
        env.insert(QStringLiteral("SDL_VIDEODRIVER"), QStringLiteral("wayland"));
        env.insert(QStringLiteral("MOZ_ENABLE_WAYLAND"), QStringLiteral("1"));
        env.insert(QStringLiteral("ELECTRON_OZONE_PLATFORM_HINT"), QStringLiteral("wayland"));
        env.insert(QStringLiteral("XDG_SESSION_TYPE"), QStringLiteral("wayland"));
        env.insert(QStringLiteral("XDG_CURRENT_DESKTOP"), QStringLiteral("Vixen"));
        // Report the handset form factor to KDE/Qt applications. Kirigami
        // only treats Linux as mobile when QT_QUICK_CONTROLS_MOBILE is set,
        // and Plasma/KDE apps also check PLASMA_PLATFORM. The 2x scale gives
        // host clients the same phone-like logical width as the Vixen shell
        // design (360dp) so adaptive apps choose their mobile layouts.
        env.insert(QStringLiteral("QT_QUICK_CONTROLS_MOBILE"), QStringLiteral("true"));
        env.insert(QStringLiteral("PLASMA_PLATFORM"), QStringLiteral("phone:handset"));
        env.insert(QStringLiteral("QT_SCALE_FACTOR"), QStringLiteral("2.0"));
        if (QFileInfo::exists(QStringLiteral("/usr/lib/qt6/qml/org/kde/breeze"))
                && QFileInfo::exists(QStringLiteral("/usr/lib/qt6/plugins/kf6/kirigami/platform/org.kde.breeze.so"))) {
            if (!env.contains(QStringLiteral("QT_QUICK_CONTROLS_STYLE")))
                env.insert(QStringLiteral("QT_QUICK_CONTROLS_STYLE"), QStringLiteral("org.kde.breeze"));
        }
        // GTK4's default GL renderer is not compatible with the device's
        // libhybris EGL stack; the cairo renderer works over Wayland shm.
        if (!env.contains(QStringLiteral("GSK_RENDERER")))
            env.insert(QStringLiteral("GSK_RENDERER"), QStringLiteral("cairo"));
    }
    // Apps live in <data-dir>/apps/; pass the resolved prefix explicitly so
    // child binaries and the browser wrapper use the same asset/QML root even
    // when the shell was launched without VIXEN_DATA_DIR.
    env.insert(QStringLiteral("VIXEN_DATA_DIR"), VixenPaths::dataDir());
    // Target hardware (YMP-A1) runs Wayland clients through libhybris Mali.
    // On generic Linux inherit the user's environment and let Qt use the
    // system Mesa/EGL stack instead.
    if (QFileInfo::exists(QStringLiteral("/opt/mali/lib"))) {
        env.insert(QStringLiteral("LD_LIBRARY_PATH"), QStringLiteral("/opt/mali/lib:/usr/lib:/lib"));
        env.insert(QStringLiteral("HYBRIS_LINKER_DIR"), QStringLiteral("/opt/mali/lib/libhybris/linker"));
        env.insert(QStringLiteral("HYBRIS_LD_LIBRARY_PATH"), QStringLiteral("/system/lib64:/vendor/lib64:/vendor/lib64/egl:/system/lib64/egl:/odm/lib64"));
        env.insert(QStringLiteral("HYBRIS_ANDROID_SDK_VERSION"), QStringLiteral("30"));
        env.insert(QStringLiteral("HYBRIS_EGLPLATFORM"), QStringLiteral("wayland"));
    } else if (!inheritedLdLibraryPath.isEmpty()) {
        env.insert(QStringLiteral("LD_LIBRARY_PATH"), inheritedLdLibraryPath);
    }
    if (!env.contains(QStringLiteral("XDG_RUNTIME_DIR")))
        env.insert(QStringLiteral("XDG_RUNTIME_DIR"), VixenPaths::runtimeDir());
    p->setProcessEnvironment(env);

    QString safeId = id;
    safeId.replace(QRegularExpression(QStringLiteral("[^A-Za-z0-9_.-]")), QStringLiteral("_"));
    if (safeId.isEmpty())
        safeId = QStringLiteral("app");
    const QString appLog = VixenPaths::appLogPath(QStringLiteral("vixen-app-") + safeId + QStringLiteral(".log"));
    p->setStandardOutputFile(appLog, QIODevice::Truncate);
    p->setStandardErrorFile(appLog, QIODevice::Append);

    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, &VixenSystem::onAppFinished);

    m_appProcess = p;
    m_currentAppId = id;

    p->start(program, args);
    if (!p->waitForStarted(1200)) {
        if (m_appProcess == p) {
            m_appProcess = nullptr;
            m_currentAppId.clear();
            p->deleteLater();
            emit appStateChanged();
        }
        return false;
    }

    emit appStateChanged();
    return true;
}

/*
 * Switch the foreground app to Music and ask it to play a folder. If Music is
 * already backgrounded, send PlayFolder+ShowUi; otherwise spawn it with
 * --folder so it can starting playing as soon as its UI is ready.
 */
void VixenSystem::playMusicFolder(const QString &folder)
{
    QDir dir(folder);
    if (!dir.exists())
        return;
    const QString canonical = dir.canonicalPath();
    if (canonical.isEmpty())
        return;

    emit appSwitchRequested(QStringLiteral("music"), QStringLiteral("Music"));

    if (m_backgroundApps.contains(QStringLiteral("music"))) {
        QProcess *existing = m_backgroundApps.take(QStringLiteral("music"));
        if (existing && existing->state() != QProcess::NotRunning) {
            if (m_appProcess)
                stopApp();
            m_appProcess = existing;
            m_currentAppId = QStringLiteral("music");
            sendAppControlArg(QStringLiteral("music"), QStringLiteral("PlayFolder"), canonical);
            sendAppControl(QStringLiteral("music"), QStringLiteral("ShowUi"));
            emit appStateChanged();
            return;
        }
        if (existing)
            existing->deleteLater();
    }

    if (!startAppProcess(QStringLiteral("music"),
                         VixenPaths::dataPath(QStringLiteral("apps/vixen-music")),
                         QStringList() << QStringLiteral("--folder") << canonical)) {
        emit appSwitchFailed(QStringLiteral("Could not start Music"));
    }
}

void VixenSystem::stopApp()
{
    QProcess *p = m_appProcess;
    if (!p)
        return;

    if (p->state() != QProcess::NotRunning) {
        p->terminate();
        if (!p->waitForFinished(800)) {
            p->kill();
            p->waitForFinished(400);
        }
    }

    if (m_appProcess == p) {
        const QString id = m_currentAppId;
        m_appProcess = nullptr;
        m_currentAppId.clear();
        p->deleteLater();
        emit appStateChanged();
        emit appFinished(id, p->exitCode());
    }
}

int VixenSystem::appBackMode()
{
    QProcess *p = m_appProcess;
    if (!p || p->state() == QProcess::NotRunning || m_currentAppId.isEmpty())
        return 0;
    QVariant result;
    if (callAppControl(m_currentAppId, QStringLiteral("BackMode"), &result))
        return result.toInt();
    if (callAppControl(m_currentAppId, QStringLiteral("CanGoBack"), &result))
        return result.toBool() ? 1 : 0;
    return 0;
}

bool VixenSystem::appCanGoBack()
{
    return appBackMode() == 1;
}

bool VixenSystem::appGoBack()
{
    if (!appCanGoBack())
        return false;
    QVariant result;
    if (!callAppControl(m_currentAppId, QStringLiteral("GoBack"), &result))
        return false;
    return result.toBool();
}

void VixenSystem::exitApp()
{
    QProcess *p = m_appProcess;
    if (!p)
        return;

    const QString id = m_currentAppId;
    bool stayAlive = false;
    if (!id.isEmpty()) {
        QVariant result;
        if (callAppControl(id, QStringLiteral("CloseApp"), &result))
            stayAlive = result.toBool();
    }

    if (stayAlive && p->state() != QProcess::NotRunning) {
        // The app opted to keep running in the background (e.g. Music).
        auto it = m_backgroundApps.find(id);
        if (it != m_backgroundApps.end()) {
            QProcess *old = it.value();
            if (old && old != p) {
                if (old->state() != QProcess::NotRunning) {
                    old->terminate();
                    if (!old->waitForFinished(500))
                        old->kill();
                }
                old->deleteLater();
            }
            *it = p;
        } else {
            m_backgroundApps.insert(id, p);
        }
        m_appProcess = nullptr;
        m_currentAppId.clear();
        emit appStateChanged();
        return;
    }

    // Default exit policy: terminate the app process.
    stopApp();
}

void VixenSystem::onAppFinished(int exitCode, QProcess::ExitStatus exitStatus)
{
    Q_UNUSED(exitStatus);
    QProcess *p = qobject_cast<QProcess *>(sender());
    if (!p)
        return;

    if (p == m_appProcess) {
        const QString id = m_currentAppId;
        m_appProcess = nullptr;
        m_currentAppId.clear();
        p->deleteLater();
        emit appStateChanged();
        emit appFinished(id, exitCode);
        return;
    }

    for (auto it = m_backgroundApps.begin(); it != m_backgroundApps.end(); ++it) {
        if (it.value() == p) {
            m_backgroundApps.erase(it);
            p->deleteLater();
            emit appStateChanged();
            return;
        }
    }

    p->deleteLater();
}
