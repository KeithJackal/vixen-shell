/* SPDX-License-Identifier: MIT */
/*
 * Terminal app entry point: exposes TerminalBackend as context property
 * `Terminal`, registers the painted TerminalView item and loads terminal.qml
 * (VIXEN_TERMINAL_QML override).
 */
#include <QGuiApplication>
#include <QQuickWindow>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QUrl>
#include "vixen-display.h"
#include "vixen-paths.h"
#include <qqml.h>

#include "terminalbackend.h"
#include "terminalview.h"

int main(int argc, char *argv[])
{
    QGuiApplication app(argc, argv);
    // Vector glyph outlines stay anti-aliased/crisp at fractional UI scales.
    QQuickWindow::setTextRenderType(QQuickWindow::CurveTextRendering);

    app.setApplicationName(QStringLiteral("vixen-terminal"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    qmlRegisterType<TerminalView>("VixenTerminal", 1, 0, "TerminalView");

    TerminalBackend terminal;
    VixenDisplay display;
    QQmlApplicationEngine engine;
    engine.rootContext()->setContextProperty(QStringLiteral("Terminal"), &terminal);
    engine.rootContext()->setContextProperty(QStringLiteral("VixenDisplay"), &display);

    const QString qmlPath = qEnvironmentVariable(
        "VIXEN_TERMINAL_QML", VixenPaths::dataPath(QStringLiteral("apps/terminal.qml")));
    engine.load(QUrl::fromLocalFile(qmlPath));
    if (engine.rootObjects().isEmpty())
        return 1;
    return app.exec();
}
