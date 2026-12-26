/* SPDX-License-Identifier: MIT */
/*
 * Terminal app entry point: exposes TerminalBackend as context property
 * `Terminal`, registers the painted TerminalView item and loads terminal.qml
 * (NURA_TERMINAL_QML override).
 */
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "nura-paths.h"
#include <qqml.h>

#include "terminalbackend.h"
#include "terminalview.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("nura-terminal"));
    app.setOrganizationName(QStringLiteral("Nura"));

    qmlRegisterType<TerminalView>("NuraTerminal", 1, 0, "TerminalView");

    TerminalBackend terminal;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Terminal"), &terminal);

    const QString qmlPath = qEnvironmentVariable(
        "NURA_TERMINAL_QML", NuraPaths::dataPath(QStringLiteral("apps/terminal.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
