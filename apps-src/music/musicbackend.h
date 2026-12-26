/* SPDX-License-Identifier: MIT */
#pragma once

/*
 * MusicBackend — Music app backend exposed to QML as `Music`.
 *
 * Responsibilities:
 *  - Folder-based library scan + cached folder/track counts and cover art URLs.
 *  - GStreamer playbin/pipewiresink playback queue (folder queue, shuffle,
 *    loop off/all/one, seek, directional track-change notifications).
 *  - MPRIS service org.mpris.MediaPlayer2.vixen (media hardware keys/desktop).
 *  - App control service org.vixen.App.music (BackMode/GoBack/CloseApp/ShowUi)
 *    matching the universal protocol documented in /opt/vixen-qt/docs/APPS.md.
 *
 * UI lifecycle is managed by main.cpp: showUiRequested creates the QML engine,
 * hideUiRequested destroys it while playback/MPRIS continue in this object.
 */

#include <QFileInfo>
#include <QHash>
#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QString>
#include <QTimer>
#include <QList>
#include "vixen-theme.h"
#include <gst/gst.h>

class QDBusVirtualObject;
class QSettings;
class QFileSystemWatcher;

class MusicBackend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QVariantList folderItems READ folderItems NOTIFY folderChanged)
    Q_PROPERTY(QString currentFolder READ currentFolder NOTIFY folderChanged)
    Q_PROPERTY(QString currentFolderTitle READ currentFolderTitle NOTIFY folderChanged)
    Q_PROPERTY(bool canGoUp READ canGoUp NOTIFY folderChanged)
    Q_PROPERTY(int currentIndex READ currentIndex NOTIFY trackChanged)
    Q_PROPERTY(QString currentPath READ currentPath NOTIFY trackChanged)
    Q_PROPERTY(QString currentArtUrl READ currentArtUrl NOTIFY trackChanged)
    Q_PROPERTY(QString currentTitle READ currentTitle NOTIFY trackChanged)
    Q_PROPERTY(QString currentArtist READ currentArtist NOTIFY trackChanged)
    Q_PROPERTY(QString currentAlbum READ currentAlbum NOTIFY trackChanged)
    Q_PROPERTY(bool playing READ playing NOTIFY playingChanged)
    Q_PROPERTY(int positionMs READ positionMs NOTIFY positionChanged)
    Q_PROPERTY(int durationMs READ durationMs NOTIFY durationChanged)
    Q_PROPERTY(QString errorString READ errorString NOTIFY errorChanged)
    Q_PROPERTY(bool killOnExit READ killOnExit WRITE setKillOnExit NOTIFY killOnExitChanged)
    Q_PROPERTY(bool libraryOpen READ libraryOpen WRITE setLibraryOpen NOTIFY libraryChanged)
    Q_PROPERTY(bool shuffleEnabled READ shuffleEnabled WRITE setShuffleEnabled NOTIFY shuffleChanged)
    Q_PROPERTY(int loopMode READ loopMode WRITE setLoopMode NOTIFY loopModeChanged)
    Q_PROPERTY(int trackChangeDirection READ trackChangeDirection NOTIFY trackChanged)
    Q_PROPERTY(QString accentName READ accentName NOTIFY themeChanged)
    Q_PROPERTY(QString accentColor READ accentColor NOTIFY themeChanged)
    Q_PROPERTY(QString backgroundColor READ backgroundColor NOTIFY themeChanged)
    Q_PROPERTY(bool isLight READ isLight NOTIFY themeChanged)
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
    explicit MusicBackend(QObject *parent = nullptr);
    ~MusicBackend() override;

    QVariantList folderItems() const { return m_folderItems; }
    QString currentFolder() const { return m_currentFolder; }
    QString currentFolderTitle() const { return m_currentFolderTitle; }
    bool canGoUp() const { return !m_currentFolder.isEmpty(); }
    int currentIndex() const { return m_currentIndex; }
    QString currentPath() const;
    QString currentArtUrl() const { return m_currentArtUrl; }
    QString currentTitle() const { return m_currentTitle; }
    QString currentArtist() const { return m_currentArtist; }
    QString currentAlbum() const { return m_currentAlbum; }
    bool playing() const { return m_playing; }
    int positionMs() const { return m_positionMs; }
    int durationMs() const { return m_durationMs; }
    QString errorString() const { return m_errorString; }
    bool killOnExit() const { return m_killOnExit; }
    void setKillOnExit(bool value);
    bool libraryOpen() const { return m_libraryOpen; }
    void setLibraryOpen(bool value);
    bool shuffleEnabled() const { return m_shuffleEnabled; }
    void setShuffleEnabled(bool value);
    int loopMode() const { return m_loopMode; }
    void setLoopMode(int mode);
    int trackChangeDirection() const { return m_trackChangeDirection; }
    QString accentName() const { return m_theme.accentName; }
    QString accentColor() const { return m_theme.accentColor; }
    QString backgroundColor() const { return m_theme.backgroundColor; }
    bool isLight() const { return m_theme.light; }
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

    Q_INVOKABLE void rescan();
    Q_INVOKABLE void openFolder(const QString &path);
    Q_INVOKABLE void playFolder(const QString &path);
    Q_INVOKABLE void goUp();
    Q_INVOKABLE void playTrack(const QString &path);
    Q_INVOKABLE void playIndex(int index);
    Q_INVOKABLE void togglePlayPause();
    Q_INVOKABLE void play();
    Q_INVOKABLE void pause();
    Q_INVOKABLE void stop();
    Q_INVOKABLE void next();
    Q_INVOKABLE void previous();
    Q_INVOKABLE void seekToMs(int ms);
    Q_INVOKABLE QString formatTime(int ms) const;
    Q_INVOKABLE bool goBack();
    Q_INVOKABLE void toggleShuffle();
    Q_INVOKABLE void cycleLoop();

    // MPRIS property helpers used by MusicMprisObject (D-Bus virtual object).
    QString playbackStatus() const;
    QVariantMap mprisMetadata() const;
    QVariant mprisProperty(const QString &iface, const QString &name) const;
    QVariantMap mprisAllProperties(const QString &iface) const;
    void seekRelativeMs(qint64 deltaMs);
    void requestShowUi();
    bool requestExit();
    void requestQuit();

signals:
    void folderChanged();
    void trackChanged();
    void playingChanged();
    void positionChanged();
    void durationChanged();
    void errorChanged();
    void killOnExitChanged();
    void libraryChanged();
    void shuffleChanged();
    void loopModeChanged();
    void showUiRequested();
    void hideUiRequested();
    void quitRequested();
    void themeChanged();

private slots:
    void poll();

private:
    struct Track {
        QString title;
        QString artist;
        QString album;
        QString path;
    };

    static bool isAudioFile(const QFileInfo &fi);
    static Track trackFromFile(const QFileInfo &fi);
    static QList<Track> directTracks(const QString &dirPath);
    static int countAudio(const QString &dirPath, int depth = 0);
    static bool containsAudio(const QString &dirPath);
    static QString cleanTitle(const QString &baseName);
    static void findMusicRoots(const QString &base, int depth, QStringList &roots);
    static QString rootDisplayName(const QString &path);
    static QString findFolderImage(const QString &dirPath);
    static QString firstAudioFile(const QString &dirPath, int depth = 0);
    static QString extractEmbeddedArt(const QString &filePath);
    QString artUrlForFolder(const QString &dirPath);
    int audioCountFor(const QString &dirPath);

    void collectRoots();
    void refreshFolder();
    void updateState(bool force = false);
    void startTrack(int index, int direction);
    void loadTheme();

    GstElement *m_playbin = nullptr;
    GstBus *m_bus = nullptr;
    QTimer m_timer;
    QStringList m_roots;
    QString m_currentFolder;
    QString m_currentFolderTitle;
    QVariantList m_folderItems;
    QList<Track> m_tracks;
    int m_currentIndex = -1;
    QString m_currentArtUrl;
    QHash<QString, QString> m_artCache;
    QHash<QString, int> m_audioCountCache;
    QString m_currentTitle;
    QString m_currentArtist;
    QString m_currentAlbum;
    bool m_playing = false;
    GstState m_gstState = GST_STATE_NULL;
    int m_positionMs = 0;
    int m_durationMs = 0;
    QString m_errorString;
    bool m_killOnExit = false;
    bool m_libraryOpen = true;
    bool m_shuffleEnabled = false;
    int m_loopMode = 0;
    int m_trackChangeDirection = 0;
    QList<int> m_shuffleHistory;
    QSettings *m_settings = nullptr;
    QDBusVirtualObject *m_mpris = nullptr;
    QDBusVirtualObject *m_control = nullptr;
    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
    VixenTheme m_theme;
};
