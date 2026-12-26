/* SPDX-License-Identifier: MIT */
#pragma once

/*
 * NuraPaths — runtime path resolution for standalone and device builds.
 *
 * The shell must run unchanged in two layouts:
 *
 *   1. Nura/YMP-A1 device image: binary and assets live together under
 *      /opt/nura-qt (the historical layout used by the session scripts,
 *      updater and boot-splash helpers).
 *   2. Standalone install/build tree: binary in <prefix>/bin/nura-shell and
 *      data in <prefix>/share/nura-vixen, i.e. ../share/nura-vixen relative to
 *      the executable.
 *
 * Resolution order for the data directory:
 *   1. NURA_DATA_DIR environment variable (absolute path)
 *   2. <exe-dir> when it contains shell.qml (device /opt/nura-qt layout)
 *   3. <exe-dir>/.. when it contains shell.qml (app binaries inside
 *      <data-dir>/apps/, e.g. dist/<arch>/share/nura-vixen/apps/nura-files)
 *   4. <exe-dir>/../share/nura-vixen when it contains shell.qml
 *      (standalone dist/<arch>/bin/nura-shell layout)
 *   5. /opt/nura-qt when it contains shell.qml (device/default install)
 *   6. <exe-dir>/../share/nura-vixen (last-resort relative path)
 *
 * Runtime state/log locations similarly keep the device's /run, /var/log and
 * /root/.config behavior when writable (running as root on the device), while
 * falling back to XDG runtime/temp directories for unprivileged desktop users.
 */

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QString>
#include <QUrl>

namespace NuraPaths {

/** Absolute path to the directory containing shell.qml, icons/, apps/, etc. */
inline QString dataDir()
{
    static const QString resolved = []() {
        const QString env = qEnvironmentVariable("NURA_DATA_DIR").trimmed();
        if (!env.isEmpty())
            return QDir::cleanPath(env);

        const QString appDir = QCoreApplication::instance()
                                   ? QCoreApplication::applicationDirPath()
                                   : QDir::currentPath();
        const QString staged = QDir::cleanPath(appDir + QStringLiteral("/../share/nura-vixen"));
        const QString candidates[] = {
            QDir::cleanPath(appDir),
            QDir::cleanPath(appDir + QStringLiteral("/..")),
            staged,
            QStringLiteral("/opt/nura-qt"),
        };
        for (const QString &candidate : candidates) {
            if (QFileInfo::exists(candidate + QStringLiteral("/shell.qml")))
                return candidate;
        }
        return staged;
    }();
    return resolved;
}

/** dataDir() as a file:// URL (no trailing slash) for QML Image.source. */
inline QString dataDirUrl()
{
    return QUrl::fromLocalFile(dataDir()).toString();
}

/** Resolve a path relative to the shell data directory. */
inline QString dataPath(const QString &relative)
{
    return QDir(dataDir()).filePath(relative);
}

/** True when path exists, is a directory and is writable by this process. */
inline bool isWritableDir(const QString &path)
{
    const QFileInfo info(path);
    return info.exists() && info.isDir() && info.isWritable();
}

/** Writable per-user runtime directory (XDG_RUNTIME_DIR fallback to tmp). */
inline QString runtimeDir()
{
    const QString xdg = qEnvironmentVariable("XDG_RUNTIME_DIR").trimmed();
    if (!xdg.isEmpty() && isWritableDir(xdg))
        return xdg;
    return QDir::tempPath();
}

/**
 * Debug marker directory used by Settings > Debug and nura-debugctl.
 * On the device (root, writable /run) this is /run/nura-debug; on a desktop
 * user session it falls back to $XDG_RUNTIME_DIR/nura-debug.
 * NURA_DEBUG_DIR overrides both.
 */
inline QString debugDir()
{
    const QString env = qEnvironmentVariable("NURA_DEBUG_DIR").trimmed();
    if (!env.isEmpty()) {
        QDir().mkpath(env);
        return QDir::cleanPath(env);
    }
    if (isWritableDir(QStringLiteral("/run")))
        return QStringLiteral("/run/nura-debug");
    return QDir(runtimeDir()).filePath(QStringLiteral("nura-debug"));
}

/**
 * State files shared with the device session scripts (for example
 * nura-qt-backlight-saved and nura-qt-session-stop). On the device root
 * filesystem /run is writable, preserving /run/<name>; desktop builds use
 * the user runtime directory. NURA_RUN_DIR overrides both.
 */
inline QString runtimeStatePath(const QString &fileName)
{
    const QString env = qEnvironmentVariable("NURA_RUN_DIR").trimmed();
    if (!env.isEmpty()) {
        QDir().mkpath(env);
        return QDir(env).filePath(fileName);
    }
    if (isWritableDir(QStringLiteral("/run")))
        return QDir(QStringLiteral("/run")).filePath(fileName);
    return QDir(runtimeDir()).filePath(fileName);
}

/**
 * Per-app stdout/stderr log path. Device root sessions keep
 * /var/log/nura-app-<id>.log; desktop sessions use
 * $XDG_RUNTIME_DIR/nura-logs/. NURA_LOG_DIR overrides both.
 */
inline QString appLogPath(const QString &fileName)
{
    QString dir = qEnvironmentVariable("NURA_LOG_DIR").trimmed();
    if (dir.isEmpty()) {
        if (isWritableDir(QStringLiteral("/var/log"))) {
            dir = QStringLiteral("/var/log");
        } else {
            dir = QDir(runtimeDir()).filePath(QStringLiteral("nura-logs"));
            QDir().mkpath(dir);
        }
    }
    return QDir(dir).filePath(fileName);
}

} // namespace NuraPaths
