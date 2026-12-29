/* SPDX-License-Identifier: MIT */
#pragma once

#include <QObject>
#include <QString>

class QFileSystemWatcher;
class QSettings;

/*
 * VixenDisplay — shared display-density and UI scaling configuration.
 *
 * Exposed to QML as the context property `VixenDisplay` in the shell and all
 * bundled apps. It detects the physical screen DPI (Qt screen metrics, EDID,
 * Android density properties or VIXEN_SCREEN_DPI) and persists the user's UI
 * scaling preferences in QSettings Vixen/vixen-settings:
 *   autoDpiScaling  bool  (default true)
 *   uiScalePercent  int   (75..125, default 100)
 *
 * VixenViewport combines the fitted 720x1280 design scale with the detected
 * DPI relative to the YMP-A1 330 DPI test-hardware baseline and the user
 * multiplier. All processes reload the settings live via the shared config
 * directory watcher.
 */
class VixenDisplay : public QObject
{
    Q_OBJECT
    Q_PROPERTY(double screenDpi READ screenDpi NOTIFY screenDpiChanged)
    Q_PROPERTY(QString dpiSource READ dpiSource NOTIFY screenDpiChanged)
    Q_PROPERTY(double baselineDpi READ baselineDpi CONSTANT)
    Q_PROPERTY(bool autoDpiScaling READ autoDpiScaling WRITE setAutoDpiScaling NOTIFY scalingChanged)
    Q_PROPERTY(int uiScalePercent READ uiScalePercent WRITE setUiScalePercent NOTIFY scalingChanged)
    Q_PROPERTY(double userScale READ userScale NOTIFY scalingChanged)

public:
    explicit VixenDisplay(QObject *parent = nullptr);
    ~VixenDisplay() override;

    double screenDpi() const { return m_screenDpi; }
    QString dpiSource() const { return m_dpiSource; }
    double baselineDpi() const { return 330.0; }
    bool autoDpiScaling() const { return m_autoDpiScaling; }
    int uiScalePercent() const { return m_uiScalePercent; }
    double userScale() const { return m_uiScalePercent / 100.0; }

    Q_INVOKABLE void setAutoDpiScaling(bool enabled);
    Q_INVOKABLE void setUiScalePercent(int percent);
    Q_INVOKABLE void refresh();

signals:
    void screenDpiChanged();
    void scalingChanged();

private slots:
    void reload();

private:
    void detectScreenDpi();
    static double detectDpiFromEnvironment(QString *source);
    static double detectDpiFromQt(QString *source);
    static double detectDpiFromEdid(QString *source);
    static double detectDpiFromAndroidProps(QString *source);

    QSettings *m_settings = nullptr;
    QFileSystemWatcher *m_watcher = nullptr;
    double m_screenDpi = 0.0;
    QString m_dpiSource = QStringLiteral("unknown");
    bool m_autoDpiScaling = true;
    int m_uiScalePercent = 100;
};
