/* SPDX-License-Identifier: MIT */
/*
 * Settings app entry point: exposes SettingsBackend as context property
 * `Settings` and loads settings.qml (VIXEN_SETTINGS_QML override).
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "vixen-paths.h"
#include <QDebug>

#include "settingsbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("vixen-settings"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    SettingsBackend settings;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Settings"), &settings);

    const QString qmlPath = qEnvironmentVariable(
        "VIXEN_SETTINGS_QML", VixenPaths::dataPath(QStringLiteral("apps/settings.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
