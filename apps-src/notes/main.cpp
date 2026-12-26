/* SPDX-License-Identifier: MIT */
/*
 * Notes app entry point: exposes NotesBackend as QML context property `Notes`
 * and loads notes.qml (VIXEN_NOTES_QML override).
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "vixen-paths.h"

#include "notesbackend.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("vixen-notes"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    NotesBackend notes;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Notes"), &notes);

    const QString qmlPath = qEnvironmentVariable(
        "VIXEN_NOTES_QML", VixenPaths::dataPath(QStringLiteral("apps/notes.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
