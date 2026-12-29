/* SPDX-License-Identifier: MIT */
#include "vixen-display.h"

#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QGuiApplication>
#include <QRegularExpression>
#include <QScreen>
#include <QSettings>
#include <QStandardPaths>

#include <cmath>

namespace {

constexpr double kBaselineDpi = 330.0;
constexpr int kMinUiScalePercent = 75;
constexpr int kMaxUiScalePercent = 125;

QString configDirPath()
{
    return QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
           + QStringLiteral("/Vixen");
}

bool plausibleDpi(double dpi)
{
    return std::isfinite(dpi) && dpi >= 50.0 && dpi <= 1500.0;
}

QSize screenPixelSize()
{
    QScreen *screen = QGuiApplication::primaryScreen();
    if (!screen)
        return QSize();
    QSize logical = screen->geometry().size();
    const qreal dpr = screen->devicePixelRatio() > 0.0 ? screen->devicePixelRatio() : 1.0;
    return QSize(qRound(logical.width() * dpr), qRound(logical.height() * dpr));
}

} // namespace

VixenDisplay::VixenDisplay(QObject *parent)
    : QObject(parent)
{
    detectScreenDpi();

    m_settings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString dir = configDirPath();
    QDir().mkpath(dir);
    m_watcher = new QFileSystemWatcher(this);
    m_watcher->addPath(dir);
    if (QFileInfo::exists(m_settings->fileName()))
        m_watcher->addPath(m_settings->fileName());
    connect(m_watcher, &QFileSystemWatcher::directoryChanged, this, &VixenDisplay::reload);
    connect(m_watcher, &QFileSystemWatcher::fileChanged, this, &VixenDisplay::reload);
    reload();

    qInfo().noquote() << QStringLiteral("VixenDisplay: screen DPI %1 (%2), baseline %3, auto=%4, uiScale=%5%")
                             .arg(QString::number(m_screenDpi, 'f', 1))
                             .arg(m_dpiSource)
                             .arg(QString::number(kBaselineDpi, 'f', 0))
                             .arg(m_autoDpiScaling ? QStringLiteral("on") : QStringLiteral("off"))
                             .arg(m_uiScalePercent);
}

VixenDisplay::~VixenDisplay() = default;

void VixenDisplay::detectScreenDpi()
{
    QString source = QStringLiteral("unknown");
    double dpi = 0.0;
    if (Q_UNLIKELY(!qEnvironmentVariable("VIXEN_SCREEN_DPI").trimmed().isEmpty())) {
        dpi = detectDpiFromEnvironment(&source);
    }
    if (!plausibleDpi(dpi)) {
        // Qt often falls back to a generic 100 DPI on fbdev/EGLFS panels with
        // no EDID; only trust Qt-reported screen metrics when they look like a
        // real high-DPI mobile panel. EDID/Android density props are checked
        // next, then the Qt value is kept as a last-resort desktop fallback.
        QString qtSource = QStringLiteral("qt-screen");
        const double qtDpi = detectDpiFromQt(&qtSource);
        if (plausibleDpi(qtDpi) && qtDpi >= 200.0) {
            dpi = qtDpi;
            source = qtSource;
        } else {
            dpi = detectDpiFromEdid(&source);
            if (!plausibleDpi(dpi))
                dpi = detectDpiFromAndroidProps(&source);
            if (!plausibleDpi(dpi) && plausibleDpi(qtDpi)) {
                dpi = qtDpi;
                source = qtSource;
            }
        }
    }
    if (!plausibleDpi(dpi)) {
        dpi = 0.0;
        source = QStringLiteral("unreported");
    }
    m_screenDpi = dpi;
    m_dpiSource = source;
    emit screenDpiChanged();
}

double VixenDisplay::detectDpiFromEnvironment(QString *source)
{
    const QString raw = qEnvironmentVariable("VIXEN_SCREEN_DPI").trimmed();
    bool ok = false;
    const double dpi = raw.toDouble(&ok);
    if (ok && plausibleDpi(dpi)) {
        if (source)
            *source = QStringLiteral("env");
        return dpi;
    }
    return 0.0;
}

double VixenDisplay::detectDpiFromQt(QString *source)
{
    QScreen *screen = QGuiApplication::primaryScreen();
    if (!screen)
        return 0.0;
    const QSize px = screenPixelSize();
    const QSizeF mm = screen->physicalSize();
    if (mm.width() >= 20.0 && mm.height() >= 20.0 && px.width() > 0 && px.height() > 0) {
        const double diagInch = std::hypot(mm.width(), mm.height()) / 25.4;
        if (diagInch > 0.5) {
            const double dpi = std::hypot(double(px.width()), double(px.height())) / diagInch;
            if (plausibleDpi(dpi)) {
                if (source)
                    *source = QStringLiteral("qt-screen");
                return dpi;
            }
        }
    }
    const double direct = screen->physicalDotsPerInch();
    if (plausibleDpi(direct)) {
        if (source)
            *source = QStringLiteral("qt-dpi");
        return direct;
    }
    return 0.0;
}

double VixenDisplay::detectDpiFromEdid(QString *source)
{
    const QSize px = screenPixelSize();
    if (px.width() <= 0 || px.height() <= 0)
        return 0.0;
    QStringList paths;
    const QDir drm(QStringLiteral("/sys/class/drm"));
    for (const QString &entry : drm.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        const QString path = drm.filePath(entry + QStringLiteral("/edid"));
        if (QFileInfo::exists(path))
            paths.append(path);
    }
    for (const QString &candidate : { QStringLiteral("/sys/class/graphics/fb0/edid"),
                                      QStringLiteral("/sys/class/graphics/fb1/edid") }) {
        if (QFileInfo::exists(candidate) && !paths.contains(candidate))
            paths.append(candidate);
    }
    for (const QString &path : paths) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly))
            continue;
        const QByteArray edid = f.read(128);
        if (edid.size() < 128)
            continue;
        const auto *b = reinterpret_cast<const unsigned char *>(edid.constData());
        if (b[0] != 0x00 || b[1] != 0xff || b[7] != 0x00)
            continue;
        const int widthCm = int(b[21]) | (int(b[22]) << 8);
        const int heightCm = int(b[23]) | (int(b[24]) << 8);
        if (widthCm >= 10 && heightCm >= 10) {
            const double diagInch = std::hypot(double(widthCm), double(heightCm)) / 2.54;
            if (diagInch > 0.5) {
                const double dpi = std::hypot(double(px.width()), double(px.height())) / diagInch;
                if (plausibleDpi(dpi)) {
                    if (source)
                        *source = QStringLiteral("edid");
                    return dpi;
                }
            }
        }
    }
    return 0.0;
}

double VixenDisplay::detectDpiFromAndroidProps(QString *source)
{
    static const QRegularExpression densityRe(QStringLiteral("^\\s*(ro\\.sf\\.lcd_density|qemu\\.sf\\.lcd_density)\\s*=\\s*([0-9]+)\\s*$"));
    for (const QString &path : { QStringLiteral("/system/build.prop"),
                                 QStringLiteral("/system/system/build.prop"),
                                 QStringLiteral("/vendor/build.prop"),
                                 QStringLiteral("/odm/etc/build.prop"),
                                 QStringLiteral("/product/build.prop") }) {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly | QIODevice::Text))
            continue;
        while (!f.atEnd()) {
            const QString line = QString::fromUtf8(f.readLine());
            const auto m = densityRe.match(line);
            if (!m.hasMatch())
                continue;
            const int density = m.captured(2).toInt();
            if (density >= 100 && density <= 1000) {
                if (source)
                    *source = QStringLiteral("android-props");
                return density;
            }
        }
    }
    return 0.0;
}

void VixenDisplay::reload()
{
    if (!m_settings)
        return;
    m_settings->sync();
    const bool autoScale = m_settings->value(QStringLiteral("autoDpiScaling"), true).toBool();
    const int percent = qBound(kMinUiScalePercent,
                               m_settings->value(QStringLiteral("uiScalePercent"), 100).toInt(),
                               kMaxUiScalePercent);
    if (autoScale != m_autoDpiScaling || percent != m_uiScalePercent) {
        m_autoDpiScaling = autoScale;
        m_uiScalePercent = percent;
        emit scalingChanged();
    }
    if (m_watcher) {
        const QString file = m_settings->fileName();
        if (QFileInfo::exists(file) && !m_watcher->files().contains(file))
            m_watcher->addPath(file);
    }
}

void VixenDisplay::refresh()
{
    reload();
}

void VixenDisplay::setAutoDpiScaling(bool enabled)
{
    if (enabled == m_autoDpiScaling)
        return;
    m_autoDpiScaling = enabled;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("autoDpiScaling"), enabled);
        m_settings->sync();
    }
    emit scalingChanged();
}

void VixenDisplay::setUiScalePercent(int percent)
{
    percent = qBound(kMinUiScalePercent, percent, kMaxUiScalePercent);
    if (percent == m_uiScalePercent)
        return;
    m_uiScalePercent = percent;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("uiScalePercent"), percent);
        m_settings->sync();
    }
    emit scalingChanged();
}
