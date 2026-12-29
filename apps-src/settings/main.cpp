/* SPDX-License-Identifier: MIT */
/*
 * Settings app entry point: exposes SettingsBackend as context property
 * `Settings` and loads settings.qml (VIXEN_SETTINGS_QML override).
 */
#include <QGuiApplication>
#include <QQuickWindow>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "vixen-display.h"
#include "vixen-paths.h"
#include <QDebug>

#include "settingsbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    // Distance-field text (default) is fast on mobile GPUs and remains crisp
    // at fractional scales; curve outlines can be selected for benchmarking.
    const QString vixenTextMode = qEnvironmentVariable("VIXEN_TEXT_RENDERING").trimmed().toLower();
    if (vixenTextMode == QLatin1String("curve"))
        QQuickWindow::setTextRenderType(QQuickWindow::CurveTextRendering);
    else
        QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering);

    app.setApplicationName(QStringLiteral("vixen-settings"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    SettingsBackend settings;
    VixenDisplay display;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Settings"), &settings);
    engine.rootContext()->setContextProperty(QStringLiteral("VixenDisplay"), &display);

    const QString qmlPath = qEnvironmentVariable(
        "VIXEN_SETTINGS_QML", VixenPaths::dataPath(QStringLiteral("apps/settings.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
