/* SPDX-License-Identifier: MIT */
/*
 * Files app entry point: Qt Quick Wayland client (GPU-rendered through the
 * shell's libhybris/Mali environment) exposing FilesBackend as `Files`.
 */
#include <QGuiApplication>
#include <QQuickWindow>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "vixen-display.h"
#include "vixen-paths.h"

#include "filesbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    // Vector glyph outlines stay anti-aliased/crisp at fractional UI scales.
    QQuickWindow::setTextRenderType(QQuickWindow::CurveTextRendering);

    app.setApplicationName(QStringLiteral("vixen-files"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    FilesBackend files;
    VixenDisplay display;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Files"), &files);
    engine.rootContext()->setContextProperty(QStringLiteral("VixenDisplay"), &display);

    const QString qmlPath = qEnvironmentVariable(
        "VIXEN_FILES_QML", VixenPaths::dataPath(QStringLiteral("apps/files.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
