/* SPDX-License-Identifier: MIT */
#pragma once

#include <QObject>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>
#include <QList>
#include "vixen-theme.h"

class QDBusVirtualObject;
class QSettings;
class QFileSystemWatcher;

/*
 * FilesBackend — Qt/QML backend for the Files app (org.vixen.App.files).
 *
 * Practical touch-oriented file browser:
 *  - virtual storage root (internal /root + mounted SD card volumes)
 *  - folder listing with dirs first, sort by name/date/size, list/grid mode
 *  - current-folder search filter and clickable breadcrumbs
 *  - image/text preview (read-only)
 *  - multi-select + new folder/rename/delete/copy/move operations
 *  - universal back mode: 1 while a modal/selection/search/folder/preview can
 *    be dismissed or navigated, 0 at storage root (shell exits to Home);
 *    CloseApp returns false so the app terminates on exit.
 */
class FilesBackend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString view READ view NOTIFY viewChanged)
    Q_PROPERTY(QString currentTitle READ currentTitle NOTIFY viewChanged)
    Q_PROPERTY(QString currentPath READ currentPath NOTIFY viewChanged)
    Q_PROPERTY(QVariantList breadcrumbs READ breadcrumbs NOTIFY viewChanged)
    Q_PROPERTY(QVariantList items READ items NOTIFY viewChanged)
    Q_PROPERTY(QString previewTitle READ previewTitle NOTIFY previewChanged)
    Q_PROPERTY(QString previewPath READ previewPath NOTIFY previewChanged)
    Q_PROPERTY(QString previewText READ previewText NOTIFY previewChanged)
    Q_PROPERTY(QString imageUrl READ imageUrl NOTIFY previewChanged)
    Q_PROPERTY(QString notice READ notice NOTIFY noticeChanged)
    Q_PROPERTY(QString sortMode READ sortMode WRITE setSortMode NOTIFY sortChanged)
    Q_PROPERTY(bool sortAscending READ sortAscending WRITE setSortAscending NOTIFY sortChanged)
    Q_PROPERTY(QString viewMode READ viewMode WRITE setViewMode NOTIFY viewModeChanged)
    Q_PROPERTY(QString searchQuery READ searchQuery WRITE setSearchQuery NOTIFY searchChanged)
    Q_PROPERTY(bool selectionActive READ selectionActive NOTIFY selectionChanged)
    Q_PROPERTY(int selectedCount READ selectedCount NOTIFY selectionChanged)
    Q_PROPERTY(QString selectedName READ selectedName NOTIFY selectionChanged)
    Q_PROPERTY(bool selectedPlayableInMusic READ selectedPlayableInMusic NOTIFY selectionChanged)
    Q_PROPERTY(int selectionRevision READ selectionRevision NOTIFY selectionChanged)
    Q_PROPERTY(QString clipboardMode READ clipboardMode NOTIFY clipboardChanged)
    Q_PROPERTY(int clipboardCount READ clipboardCount NOTIFY clipboardChanged)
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
    explicit FilesBackend(QObject *parent = nullptr);
    ~FilesBackend() override;

    QString view() const { return m_view; }
    QString currentTitle() const { return m_currentTitle; }
    QString currentPath() const { return m_currentPath; }
    QVariantList breadcrumbs() const { return m_breadcrumbs; }
    QVariantList items() const { return m_items; }
    QString previewTitle() const { return m_previewTitle; }
    QString previewPath() const { return m_previewPath; }
    QString previewText() const { return m_previewText; }
    QString imageUrl() const { return m_imageUrl; }
    QString notice() const { return m_notice; }
    QString sortMode() const { return m_sortMode; }
    bool sortAscending() const { return m_sortAscending; }
    QString viewMode() const { return m_viewMode; }
    QString searchQuery() const { return m_searchQuery; }
    bool selectionActive() const { return m_selectionActive; }
    int selectedCount() const { return m_selectedPaths.size(); }
    QString selectedName() const;
    bool selectedPlayableInMusic() const;
    int selectionRevision() const { return m_selectionRevision; }
    QString clipboardMode() const { return m_clipboardMode; }
    int clipboardCount() const { return m_clipboardPaths.size(); }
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

    Q_INVOKABLE void refresh();
    Q_INVOKABLE void openItem(const QString &path);
    Q_INVOKABLE void openPath(const QString &path);
    Q_INVOKABLE bool goBack();
    Q_INVOKABLE void clearNotice();

    Q_INVOKABLE void setSortMode(const QString &mode);
    Q_INVOKABLE void setSortAscending(bool ascending);
    Q_INVOKABLE void setViewMode(const QString &mode);
    Q_INVOKABLE void setSearchQuery(const QString &query);

    Q_INVOKABLE void startSelection();
    Q_INVOKABLE void clearSelection();
    Q_INVOKABLE void toggleSelection(const QString &path);
    Q_INVOKABLE void selectAll();
    Q_INVOKABLE bool isSelected(const QString &path) const;

    Q_INVOKABLE bool createFolder(const QString &name);
    Q_INVOKABLE bool renameSelection(const QString &newName);
    Q_INVOKABLE void copySelection();
    Q_INVOKABLE void moveSelection();
    Q_INVOKABLE void pasteHere();
    Q_INVOKABLE void clearClipboard();
    Q_INVOKABLE void deleteSelection();
    Q_INVOKABLE void playSelectedInMusic();
    Q_INVOKABLE void setModalOpen(bool open);

    // Control protocol helpers (also used by FilesControlObject).
    int backMode() const;
    bool canGoBack() const;
    void showRoot();

signals:
    void viewChanged();
    void previewChanged();
    void noticeChanged();
    void sortChanged();
    void viewModeChanged();
    void searchChanged();
    void selectionChanged();
    void clipboardChanged();
    void themeChanged();
    void transientDismissRequested();

private:
    struct StorageRoot {
        QString title;
        QString path;
    };

    QList<StorageRoot> storageRoots() const;
    bool openDefaultStorage();
    void openStorage(const StorageRoot &root);
    void openFolder(const QString &path, const QString &title);
    void refreshFolder();
    void updateBreadcrumbs();
    void rebuildRootItems();
    void previewTextFile(const QString &path);
    void previewImageFile(const QString &path);
    bool goUpFolder();
    void showNotice(const QString &text);
    void clearSearchInternal(bool refreshView = true);
    void loadTheme();
    void handleSelectionChanged();
    static QString classifyFile(const QString &path);
    static QString formatSize(qint64 bytes);
    static bool validEntryName(const QString &name);
    static bool copyPathRecursively(const QString &src, const QString &dst, QString *error);
    static bool removePath(const QString &path, QString *error);
    bool movePath(const QString &src, const QString &dst, QString *error);
    QString uniqueDestination(const QString &dirPath, const QString &name, bool isDir) const;
    bool pathWithinRoot(const QString &path) const;
    void pruneSelection();

    QString m_view = QStringLiteral("root"); // root | folder | image | text
    QString m_currentTitle;
    QString m_currentPath;
    QString m_rootPath;
    QString m_storageTitle;
    QVariantList m_breadcrumbs;
    QVariantList m_items;

    QString m_previewTitle;
    QString m_previewPath;
    QString m_previewText;
    QString m_imageUrl;
    QString m_notice;

    QString m_sortMode = QStringLiteral("name"); // name | date | size
    bool m_sortAscending = true;
    QString m_viewMode = QStringLiteral("list"); // list | grid
    QString m_searchQuery;

    bool m_selectionActive = false;
    QStringList m_selectedPaths;
    int m_selectionRevision = 0;

    QString m_clipboardMode = QStringLiteral("none"); // none | copy | move
    QStringList m_clipboardPaths;
    bool m_modalOpen = false;

    QSettings *m_settings = nullptr;
    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
    VixenTheme m_theme;
    QDBusVirtualObject *m_control = nullptr;
};
