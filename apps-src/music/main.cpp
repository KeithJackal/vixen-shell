/* SPDX-License-Identifier: MIT */
/*
 * Music app entry point.
 *
 * QGuiApplication keeps running with no windows (background playback). The QML
 * engine + root Window are created on showUiRequested and destroyed on
 * hideUiRequested, freeing UI resources while MusicBackend (GStreamer/MPRIS)
 * stays alive. closeEvent/quit path is controlled by Backend requestExit().
 */
#include <QGuiApplication>
#include <QQuickWindow>
#include <QQmlComponent>
#include <QQmlContext>
#include <QQmlEngine>
#include <QUrl>
#include "vixen-display.h"
#include "vixen-paths.h"
#include <QDebug>
#include <QTimer>

#include "musicbackend.h"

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

    app.setQuitOnLastWindowClosed(false);
    app.setApplicationName(QStringLiteral("vixen-music"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    MusicBackend music;
    VixenDisplay display;

    const QUrl qmlUrl = QUrl::fromLocalFile(qEnvironmentVariable(
        "VIXEN_MUSIC_QML", VixenPaths::dataPath(QStringLiteral("apps/music.qml"))));

    QQmlEngine *engine = nullptr;
    QObject *rootObject = nullptr;

    auto destroyUi = [&]() {
        if (rootObject) {
            delete rootObject;
            rootObject = nullptr;
        }
        if (engine) {
            delete engine;
            engine = nullptr;
        }
    };

    auto createUi = [&]() {
        if (rootObject)
            return;
        engine = new QQmlEngine;
        engine->rootContext()->setContextProperty(QStringLiteral("Music"), &music);
        engine->rootContext()->setContextProperty(QStringLiteral("VixenDisplay"), &display);
        QQmlComponent component(engine);
        component.loadUrl(qmlUrl);
        if (component.isError()) {
            qWarning() << "Failed to load music UI:" << component.errorString();
            delete engine;
            engine = nullptr;
            return;
        }
        rootObject = component.create(engine->rootContext());
        if (!rootObject) {
            qWarning() << "Failed to create music UI:" << component.errorString();
            delete engine;
            engine = nullptr;
            return;
        }
    };

    QObject::connect(&music, &MusicBackend::showUiRequested, &app, [&]() {
        createUi();
    }, Qt::QueuedConnection);
    QObject::connect(&music, &MusicBackend::hideUiRequested, &app, [&]() {
        destroyUi();
    }, Qt::QueuedConnection);
    QObject::connect(&music, &MusicBackend::quitRequested, &app, &QCoreApplication::quit,
                     Qt::QueuedConnection);

    createUi();
    const QStringList args = app.arguments();
    for (int i = 1; i < args.size(); ++i) {
        if ((args.at(i) == QStringLiteral("--folder") || args.at(i) == QStringLiteral("-f")) &&
            i + 1 < args.size()) {
            const QString folder = args.at(i + 1);
            QTimer::singleShot(0, &music, [&music, folder]() { music.playFolder(folder); });
            break;
        }
    }
    const int rc = app.exec();
    destroyUi();
    return rc;
}
