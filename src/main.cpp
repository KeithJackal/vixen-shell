/* SPDX-License-Identifier: MIT */
/*
 * Vixen shell — compositor host entry point.
 *
 * Vixen is a Qt 6 Quick / Qt Wayland Compositor mobile desktop. This binary
 * provides the native host around the declarative UI in qml/shell.qml:
 *
 *  - Configures QQuickWindow for an RGBA8888 default alpha buffer (needed by
 *    the EGLFS/libhybris fbdev pipeline on the Meizu/YMP-A1) and selects the
 *    jitter-friendly basic render loop unless QSG_RENDER_LOOP is overridden.
 *  - Creates the single QML context object VixenSystem (system polling, app
 *    processes, power/idle state, theme palette and D-Bus controls).
 *  - Loads shell.qml from the resolved data directory (see vixen-paths.h;
 *    defaults to /opt/vixen-qt on the device, or ../share/vixen next to a
 *    standalone executable).
 *  - Keeps the raw boot splash painted on /dev/fb0 until the first QML frame
 *    swaps, removing the black gap between the initramfs splash and QML on
 *    the device. On desktop systems without /dev/fb0 or boot splash raw this
 *    step is skipped automatically.
 */

#include <QFile>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>

#include <fcntl.h>
#include <unistd.h>

#include "vixen-paths.h"
#include "vixensystem.h"

namespace {

/*
 * Write the full RGBA framebuffer image to an already-open fb device.
 * Returns false as soon as a short write/failure occurs; the splash timer
 * simply retries on the next tick while QML is still initialising.
 */
bool paintSplash(int fd, const QByteArray &image)
{
    if (fd < 0 || image.isEmpty())
        return false;
    qint64 off = 0;
    const char *p = image.constData();
    const qint64 total = image.size();
    while (off < total) {
        const ssize_t n = ::pwrite(fd, p + off, size_t(total - off), off);
        if (n <= 0)
            return false;
        off += n;
    }
    return true;
}

} // namespace

int main(int argc, char *argv[])
{
    // Must be set before QML creates QQuickWindow so EGLFS chooses an RGBA8
    // config matching the Mali fbdev window buffers.
    QQuickWindow::setDefaultAlphaBuffer(true);

    // The basic render loop avoids threaded-render-loop frame jitter on the
    // fbdev/libhybris pipeline. Users/tests can still override QSG_RENDER_LOOP.
    if (qEnvironmentVariableIsEmpty("QSG_RENDER_LOOP"))
        qputenv("QSG_RENDER_LOOP", "basic");

    QGuiApplication app(argc, argv);
    app.setApplicationName(QStringLiteral("vixen-shell"));
    app.setOrganizationName(QStringLiteral("Vixen"));

    // qml/QtQuick/VirtualKeyboard/Styles/vixen implements the Vixen keyboard
    // style; QT_QPA_PLATFORM / input env remain caller-controlled.
    if (qEnvironmentVariableIsEmpty("QT_VIRTUALKEYBOARD_STYLE"))
        qputenv("QT_VIRTUALKEYBOARD_STYLE", "vixen");

    VixenSystem system;
    app.installEventFilter(&system);

    // Optional raw-splash hold: device initramfs paints boot-splash.raw to
    // both framebuffer pages, and we keep it visible until QML's first frame.
    QTimer splashTimer;
    QFile splashFile(VixenPaths::dataPath(QStringLiteral("boot/boot-splash.raw")));
    int splashFd = -1;
    QByteArray splashImage;
    if (!system.bootLogs() && splashFile.open(QIODevice::ReadOnly)) {
        splashImage = splashFile.readAll();
        splashFile.close();
        splashFd = ::open("/dev/fb0", O_WRONLY | O_CLOEXEC);
        if (splashFd >= 0 && !splashImage.isEmpty()) {
            splashTimer.setInterval(33);
            QObject::connect(&splashTimer, &QTimer::timeout, [&splashFd, &splashImage]() {
                paintSplash(splashFd, splashImage);
            });
            paintSplash(splashFd, splashImage);
            splashTimer.start();
        } else if (splashFd >= 0) {
            ::close(splashFd);
            splashFd = -1;
        }
    }

    QQmlApplicationEngine engine;
    // Bundled QML helpers and the custom Virtual Keyboard style live under
    // <data-dir>/qml; system Qt QML modules remain on the default import path.
    engine.addImportPath(VixenPaths::dataPath(QStringLiteral("qml")));
    engine.rootContext()->setContextProperty(QStringLiteral("VixenSystem"), &system);

    // VIXEN_SHELL_QML allows development overrides; normal resolution comes
    // from the data directory (see vixen-paths.h).
    const QString shellPath = qEnvironmentVariable(
        "VIXEN_SHELL_QML", VixenPaths::dataPath(QStringLiteral("shell.qml")));
    engine.load(QUrl::fromLocalFile(shellPath));
    if (engine.rootObjects().isEmpty()) {
        if (splashFd >= 0)
            ::close(splashFd);
        return 1;
    }

    auto stopSplash = [&splashTimer, &splashFd]() {
        if (splashTimer.isActive())
            splashTimer.stop();
        if (splashFd >= 0) {
            ::close(splashFd);
            splashFd = -1;
        }
    };
    if (qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()))
        QObject::connect(qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()),
                         &QQuickWindow::frameSwapped, &app, stopSplash);
    for (QWindow *w : QGuiApplication::allWindows()) {
        if (QQuickWindow *qw = qobject_cast<QQuickWindow *>(w))
            QObject::connect(qw, &QQuickWindow::frameSwapped, &app, stopSplash);
    }
    QObject::connect(&system, &VixenSystem::firstFrameRendered, &app, stopSplash);

    const int rc = app.exec();
    if (splashFd >= 0)
        ::close(splashFd);
    return rc;
}
