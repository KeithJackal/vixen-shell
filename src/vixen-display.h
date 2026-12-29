/* SPDX-License-Identifier: MIT */
#pragma once

#include <QObject>
#include <QPointer>
#include <QSize>
#include <QString>

class QFileSystemWatcher;
class QScreen;
class QSettings;
class QWindow;

/*
 * VixenDisplay — shared active-display metrics and UI scaling configuration.
 *
 * Exposed to QML as the context property `VixenDisplay` in the shell and all
 * bundled apps. It tracks the currently active screen (the screen of the
 * focused/active window, falling back to the primary screen), reporting its
 * live pixel resolution, physical DPI, Qt logical DPI and device pixel ratio.
 * DPI is detected from VIXEN_SCREEN_DPI, Qt screen metrics, EDID, or Android
 * density properties; no panel resolution or reference DPI is hard-coded.
 *
 * The user's UI scaling preferences are persisted in QSettings
 * Vixen/vixen-settings:
 *   autoDpiScaling  bool  (default true)
 *   uiScalePercent  int   (75..125, default 100)
 *
 * VixenViewport combines the fitted authored layout scale with the active
 * display's physical/logical density ratio and the user multiplier. All
 * processes reload the settings live via the shared config directory watcher
 * and update display metrics when the active screen changes.
 */
class VixenDisplay : public QObject
{
    Q_OBJECT
    Q_PROPERTY(int screenWidth READ screenWidth NOTIFY displayChanged)
    Q_PROPERTY(int screenHeight READ screenHeight NOTIFY displayChanged)
    Q_PROPERTY(double screenDpi READ screenDpi NOTIFY screenDpiChanged)
    Q_PROPERTY(QString dpiSource READ dpiSource NOTIFY screenDpiChanged)
    Q_PROPERTY(double logicalDpi READ logicalDpi NOTIFY displayChanged)
    Q_PROPERTY(double devicePixelRatio READ devicePixelRatio NOTIFY displayChanged)
    Q_PROPERTY(QString screenName READ screenName NOTIFY displayChanged)
    Q_PROPERTY(bool autoDpiScaling READ autoDpiScaling WRITE setAutoDpiScaling NOTIFY scalingChanged)
    Q_PROPERTY(int uiScalePercent READ uiScalePercent WRITE setUiScalePercent NOTIFY scalingChanged)
    Q_PROPERTY(double userScale READ userScale NOTIFY scalingChanged)

public:
    explicit VixenDisplay(QObject *parent = nullptr);
    ~VixenDisplay() override;

    int screenWidth() const { return m_screenWidth; }
    int screenHeight() const { return m_screenHeight; }
    double screenDpi() const { return m_screenDpi; }
    QString dpiSource() const { return m_dpiSource; }
    double logicalDpi() const { return m_logicalDpi; }
    double devicePixelRatio() const { return m_devicePixelRatio; }
    QString screenName() const { return m_screenName; }
    bool autoDpiScaling() const { return m_autoDpiScaling; }
    int uiScalePercent() const { return m_uiScalePercent; }
    double userScale() const { return m_uiScalePercent / 100.0; }

    Q_INVOKABLE void setAutoDpiScaling(bool enabled);
    Q_INVOKABLE void setUiScalePercent(int percent);
    Q_INVOKABLE void refresh();

signals:
    void screenDpiChanged();
    void displayChanged();
    void scalingChanged();

private slots:
    void reload();

private:
    void refreshDisplay();
    void watchScreen(QScreen *screen);
    void watchWindow(QWindow *window);
    static QWindow *activeWindow();
    static QScreen *activeScreen();
    static double detectDpiFromEnvironment(QString *source);
    static double detectDpiFromQt(QScreen *screen, QString *source);
    static double detectDpiFromEdid(const QSize &px, const QString &screenName, QString *source);
    static double detectDpiFromAndroidProps(QString *source);

    QSettings *m_settings = nullptr;
    QFileSystemWatcher *m_watcher = nullptr;
    QPointer<QScreen> m_screen;
    QPointer<QWindow> m_window;
    int m_screenWidth = 0;
    int m_screenHeight = 0;
    double m_screenDpi = 0.0;
    double m_logicalDpi = 0.0;
    double m_devicePixelRatio = 1.0;
    QString m_screenName;
    QString m_dpiSource = QStringLiteral("unknown");
    bool m_autoDpiScaling = true;
    int m_uiScalePercent = 100;
};
