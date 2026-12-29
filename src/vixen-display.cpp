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
#include <QWindow>

#include <cmath>

namespace {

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

QSize screenPixelSize(QScreen *screen)
{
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
    m_settings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString dir = configDirPath();
    QDir().mkpath(dir);
    m_watcher = new QFileSystemWatcher(this);
    m_watcher->addPath(dir);
    if (QFileInfo::exists(m_settings->fileName()))
        m_watcher->addPath(m_settings->fileName());
    connect(m_watcher, &QFileSystemWatcher::directoryChanged, this, &VixenDisplay::reload);
    connect(m_watcher, &QFileSystemWatcher::fileChanged, this, &VixenDisplay::reload);

    // Follow the active screen and any window/top-level screen changes so
    // scaling tracks the current resolution/DPI live instead of startup state.
    connect(qApp, &QGuiApplication::primaryScreenChanged, this, [this](QScreen *) {
        refreshDisplay();
    });
    connect(qApp, &QGuiApplication::screenAdded, this, [this](QScreen *) {
        refreshDisplay();
    });
    connect(qApp, &QGuiApplication::screenRemoved, this, [this](QScreen *) {
        refreshDisplay();
    });
    connect(qApp, &QGuiApplication::focusWindowChanged, this, [this](QWindow *) {
        refreshDisplay();
    });

    refreshDisplay();
    reload();

    qInfo().noquote() << QStringLiteral("VixenDisplay: screen %1x%2 (%3), DPI %4 (%5), logical DPI %6, ratio %7, auto=%8, uiScale=%9%")
                             .arg(m_screenWidth)
                             .arg(m_screenHeight)
                             .arg(m_screenName.isEmpty() ? QStringLiteral("unknown") : m_screenName)
                             .arg(QString::number(m_screenDpi, 'f', 1))
                             .arg(m_dpiSource)
                             .arg(QString::number(m_logicalDpi, 'f', 1))
                             .arg(m_logicalDpi > 0.0
                                      ? QString::number(m_screenDpi / m_logicalDpi, 'f', 3)
                                      : QStringLiteral("n/a"))
                             .arg(m_autoDpiScaling ? QStringLiteral("on") : QStringLiteral("off"))
                             .arg(m_uiScalePercent);
}

VixenDisplay::~VixenDisplay() = default;

QWindow *VixenDisplay::activeWindow()
{
    if (QWindow *window = QGuiApplication::focusWindow())
        return window;
    for (QWindow *window : QGuiApplication::allWindows()) {
        if (window && (window->isActive() || window->isVisible()))
            return window;
    }
    return nullptr;
}

QScreen *VixenDisplay::activeScreen()
{
    if (QWindow *window = activeWindow()) {
        if (QScreen *screen = window->screen())
            return screen;
    }
    return QGuiApplication::primaryScreen();
}

void VixenDisplay::watchScreen(QScreen *screen)
{
    if (m_screen == screen)
        return;
    if (m_screen)
        QObject::disconnect(m_screen, nullptr, this, nullptr);
    m_screen = screen;
    if (!screen)
        return;
    connect(screen, &QScreen::geometryChanged, this, [this](const QRect &) {
        refreshDisplay();
    });
    connect(screen, &QScreen::physicalSizeChanged, this, [this](const QSizeF &) {
        refreshDisplay();
    });
    connect(screen, &QScreen::logicalDotsPerInchChanged, this, [this](qreal) {
        refreshDisplay();
    });
    connect(screen, &QScreen::physicalDotsPerInchChanged, this, [this](qreal) {
        refreshDisplay();
    });
}

void VixenDisplay::watchWindow(QWindow *window)
{
    if (m_window == window)
        return;
    if (m_window)
        QObject::disconnect(m_window, nullptr, this, nullptr);
    m_window = window;
    if (window) {
        connect(window, &QWindow::screenChanged, this, [this](QScreen *) {
            refreshDisplay();
        });
    }
}

void VixenDisplay::refreshDisplay()
{
    watchWindow(activeWindow());
    QScreen *screen = activeScreen();
    watchScreen(screen);

    int width = 0;
    int height = 0;
    double dpr = 1.0;
    double logicalDpi = 0.0;
    QString name;
    QSize px;
    if (screen) {
        px = screenPixelSize(screen);
        width = px.width();
        height = px.height();
        dpr = screen->devicePixelRatio() > 0.0 ? screen->devicePixelRatio() : 1.0;
        const double screenLogicalDpi = screen->logicalDotsPerInch();
        if (std::isfinite(screenLogicalDpi) && screenLogicalDpi > 0.0)
            logicalDpi = screenLogicalDpi;
        name = screen->name();
    }

    QString source = QStringLiteral("unknown");
    double dpi = 0.0;
    if (Q_UNLIKELY(!qEnvironmentVariable("VIXEN_SCREEN_DPI").trimmed().isEmpty()))
        dpi = detectDpiFromEnvironment(&source);

    if (!plausibleDpi(dpi) && screen) {
        QString qtSource = QStringLiteral("qt-screen");
        const double qtDpi = detectDpiFromQt(screen, &qtSource);
        // Qt may synthesize physicalDotsPerInch from logical DPI when no real
        // panel size is exposed (common on fbdev/EGLFS). Treat that generic
        // value as a last-resort fallback and prefer EDID/Android density data.
        const bool qtGeneric = plausibleDpi(qtDpi) && logicalDpi > 0.0
                               && std::abs(qtDpi - logicalDpi) <= 0.5;
        if (plausibleDpi(qtDpi) && !qtGeneric) {
            dpi = qtDpi;
            source = qtSource;
        } else {
            QString edidSource = QStringLiteral("edid");
            const double edidDpi = detectDpiFromEdid(px, name, &edidSource);
            if (plausibleDpi(edidDpi)) {
                dpi = edidDpi;
                source = edidSource;
            } else {
                QString androidSource = QStringLiteral("android-props");
                const double androidDpi = detectDpiFromAndroidProps(&androidSource);
                if (plausibleDpi(androidDpi)) {
                    dpi = androidDpi;
                    source = androidSource;
                } else if (plausibleDpi(qtDpi)) {
                    dpi = qtDpi;
                    source = qtSource;
                }
            }
        }
    }

    if (!plausibleDpi(dpi)) {
        dpi = 0.0;
        source = QStringLiteral("unreported");
    }

    const bool dpiChanged = !qFuzzyCompare(m_screenDpi + 1.0, dpi + 1.0)
                            || source != m_dpiSource;
    const bool metricsChanged = width != m_screenWidth
                                || height != m_screenHeight
                                || !qFuzzyCompare(m_logicalDpi + 1.0, logicalDpi + 1.0)
                                || !qFuzzyCompare(m_devicePixelRatio + 1.0, dpr + 1.0)
                                || name != m_screenName;

    m_screenWidth = width;
    m_screenHeight = height;
    m_screenDpi = dpi;
    m_dpiSource = source;
    m_logicalDpi = logicalDpi;
    m_devicePixelRatio = dpr;
    m_screenName = name;

    if (dpiChanged)
        emit screenDpiChanged();
    if (metricsChanged || dpiChanged)
        emit displayChanged();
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

double VixenDisplay::detectDpiFromQt(QScreen *screen, QString *source)
{
    if (!screen)
        return 0.0;
    const QSize px = screenPixelSize(screen);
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

double VixenDisplay::detectDpiFromEdid(const QSize &px, const QString &screenName, QString *source)
{
    if (px.width() <= 0 || px.height() <= 0)
        return 0.0;
    QStringList paths;
    bool matchedScreen = false;
    const QDir drm(QStringLiteral("/sys/class/drm"));
    const QStringList entries = drm.entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    // Prefer the DRM connector matching the active screen name.
    if (!screenName.isEmpty()) {
        for (const QString &entry : entries) {
            if (entry == screenName || entry.endsWith(QLatin1Char('-') + screenName)) {
                const QString path = drm.filePath(entry + QStringLiteral("/edid"));
                if (QFileInfo::exists(path) && !paths.contains(path)) {
                    paths.append(path);
                    matchedScreen = true;
                }
            }
        }
    }
    for (const QString &candidate : { QStringLiteral("/sys/class/graphics/fb0/edid"),
                                      QStringLiteral("/sys/class/graphics/fb1/edid") }) {
        if (QFileInfo::exists(candidate) && !paths.contains(candidate))
            paths.append(candidate);
    }
    if (!matchedScreen) {
        for (const QString &entry : entries) {
            const QString path = drm.filePath(entry + QStringLiteral("/edid"));
            if (QFileInfo::exists(path) && !paths.contains(path))
                paths.append(path);
        }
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
    refreshDisplay();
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
