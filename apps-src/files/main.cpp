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
    // Distance-field text (default) is fast on mobile GPUs and remains crisp
    // at fractional scales; curve outlines can be selected for benchmarking.
    const QString vixenTextMode = qEnvironmentVariable("VIXEN_TEXT_RENDERING").trimmed().toLower();
    if (vixenTextMode == QLatin1String("curve"))
        QQuickWindow::setTextRenderType(QQuickWindow::CurveTextRendering);
    else
        QQuickWindow::setTextRenderType(QQuickWindow::QtTextRendering);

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
