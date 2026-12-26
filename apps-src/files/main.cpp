/* SPDX-License-Identifier: MIT */
/*
 * Files app entry point: Qt Quick Wayland client (GPU-rendered through the
 * shell's libhybris/Mali environment) exposing FilesBackend as `Files`.
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "nura-paths.h"

#include "filesbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nura-files"));
    app.setOrganizationName(QStringLiteral("Nura"));

    FilesBackend files;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Files"), &files);

    const QString qmlPath = qEnvironmentVariable(
        "NURA_FILES_QML", NuraPaths::dataPath(QStringLiteral("apps/files.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
