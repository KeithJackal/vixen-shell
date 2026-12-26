/* SPDX-License-Identifier: MIT */
#include "notesbackend.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QSaveFile>
#include <QSettings>
#include <QStandardPaths>

NotesBackend::NotesBackend(QObject *parent)
    : QObject(parent)
{
    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString dir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(dir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(dir);
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, &NotesBackend::loadTheme);
    loadTheme();
    loadText();
}

NotesBackend::~NotesBackend() = default;

QString NotesBackend::notesFilePath() const
{
    const QString overridePath = qEnvironmentVariable("VIXEN_NOTES_FILE");
    if (!overridePath.isEmpty())
        return overridePath;
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation)
                        + QStringLiteral("/Vixen");
    QDir().mkpath(dir);
    return dir + QStringLiteral("/notes.txt");
}

void NotesBackend::loadText()
{
    QFile f(notesFilePath());
    if (f.open(QIODevice::ReadOnly))
        m_initialText = QString::fromUtf8(f.readAll());
    else
        m_initialText.clear();
    m_savedText = m_initialText;
}

void NotesBackend::saveText(const QString &text)
{
    if (text == m_savedText && QFile::exists(notesFilePath()))
        return;
    const QString path = notesFilePath();
    const QString parent = QFileInfo(path).absolutePath();
    if (!parent.isEmpty())
        QDir().mkpath(parent);
    QSaveFile f(path);
    if (!f.open(QIODevice::WriteOnly))
        return;
    const QByteArray data = text.toUtf8();
    if (f.write(data) != data.size()) {
        f.cancelWriting();
        return;
    }
    if (f.commit())
        m_savedText = text;
}

void NotesBackend::loadTheme()
{
    m_themeSettings->sync();
    const QString rawAccent = m_themeSettings->value(QStringLiteral("accent"), QStringLiteral("orange")).toString();
    const QString rawBackground = m_themeSettings->value(QStringLiteral("background"), QStringLiteral("accent")).toString();
    const VixenTheme theme = vixenMakeTheme(rawAccent, rawBackground);
    if (theme.accentName != m_theme.accentName ||
        theme.backgroundName != m_theme.backgroundName ||
        theme.accentColor != m_theme.accentColor ||
        theme.backgroundColor != m_theme.backgroundColor ||
        theme.surfaceColor != m_theme.surfaceColor ||
        theme.textPrimaryColor != m_theme.textPrimaryColor) {
        m_theme = theme;
        emit themeChanged();
    }
}
