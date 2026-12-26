/* SPDX-License-Identifier: MIT */
#pragma once

#include <QObject>
#include <QString>
#include "vixen-theme.h"

class QFileSystemWatcher;
class QSettings;

/*
 * NotesBackend — Qt/QML backend for the Notes app.
 *
 * Exposes the shared Vixen palette (live-reloaded from QSettings
 * Vixen/vixen-settings) and persists the single note as UTF-8 text to
 * /root/.config/Vixen/notes.txt (override with VIXEN_NOTES_FILE for tests).
 */
class NotesBackend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString initialText READ initialText CONSTANT)
    Q_PROPERTY(bool isLight READ isLight NOTIFY themeChanged)
    Q_PROPERTY(QString accent READ accent NOTIFY themeChanged)
    Q_PROPERTY(QString accentColor READ accentColor NOTIFY themeChanged)
    Q_PROPERTY(QString background READ background NOTIFY themeChanged)
    Q_PROPERTY(QString backgroundColor READ backgroundColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceColor READ surfaceColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceAltColor READ surfaceAltColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceSelectedColor READ surfaceSelectedColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceOffColor READ surfaceOffColor NOTIFY themeChanged)
    Q_PROPERTY(QString surfaceLowColor READ surfaceLowColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderColor READ borderColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderStrongColor READ borderStrongColor NOTIFY themeChanged)
    Q_PROPERTY(QString borderHighlightColor READ borderHighlightColor NOTIFY themeChanged)
    Q_PROPERTY(QString textPrimaryColor READ textPrimaryColor NOTIFY themeChanged)
    Q_PROPERTY(QString textSecondaryColor READ textSecondaryColor NOTIFY themeChanged)
    Q_PROPERTY(QString textMutedColor READ textMutedColor NOTIFY themeChanged)
    Q_PROPERTY(QString textFaintColor READ textFaintColor NOTIFY themeChanged)
    Q_PROPERTY(QString knobColor READ knobColor NOTIFY themeChanged)

public:
    explicit NotesBackend(QObject *parent = nullptr);
    ~NotesBackend() override;

    QString initialText() const { return m_initialText; }
    bool isLight() const { return m_theme.light; }
    QString accent() const { return m_theme.accentName; }
    QString accentColor() const { return m_theme.accentColor; }
    QString background() const { return m_theme.backgroundName; }
    QString backgroundColor() const { return m_theme.backgroundColor; }
    QString surfaceColor() const { return m_theme.surfaceColor; }
    QString surfaceAltColor() const { return m_theme.surfaceAltColor; }
    QString surfaceSelectedColor() const { return m_theme.surfaceSelectedColor; }
    QString surfaceOffColor() const { return m_theme.surfaceOffColor; }
    QString surfaceLowColor() const { return m_theme.surfaceLowColor; }
    QString borderColor() const { return m_theme.borderColor; }
    QString borderStrongColor() const { return m_theme.borderStrongColor; }
    QString borderHighlightColor() const { return m_theme.borderHighlightColor; }
    QString textPrimaryColor() const { return m_theme.textPrimaryColor; }
    QString textSecondaryColor() const { return m_theme.textSecondaryColor; }
    QString textMutedColor() const { return m_theme.textMutedColor; }
    QString textFaintColor() const { return m_theme.textFaintColor; }
    QString knobColor() const { return m_theme.knobColor; }

    Q_INVOKABLE void saveText(const QString &text);

signals:
    void themeChanged();

private slots:
    void loadTheme();

private:
    QString notesFilePath() const;
    void loadText();

    VixenTheme m_theme;
    QString m_initialText;
    QString m_savedText;
    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
};
