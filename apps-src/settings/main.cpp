/* SPDX-License-Identifier: MIT */
/*
 * Settings app entry point: exposes SettingsBackend as context property
 * `Settings` and loads settings.qml (NURA_SETTINGS_QML override).
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "nura-paths.h"
#include <QDebug>

#include "settingsbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nura-settings"));
    app.setOrganizationName(QStringLiteral("Nura"));

    SettingsBackend settings;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Settings"), &settings);

    const QString qmlPath = qEnvironmentVariable(
        "NURA_SETTINGS_QML", NuraPaths::dataPath(QStringLiteral("apps/settings.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
