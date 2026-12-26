/* SPDX-License-Identifier: MIT */
#include "filesbackend.h"

#include <QCoreApplication>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusVariant>
#include <QDBusVirtualObject>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QSettings>
#include <QTimer>
#include <QUrl>

#include <algorithm>

namespace {
constexpr qint64 kMaxTextPreviewBytes = 512 * 1024;

bool isImageExt(const QString &ext)
{
    static const QStringList exts = {
        QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("png"),
        QStringLiteral("gif"), QStringLiteral("bmp"), QStringLiteral("webp"),
        QStringLiteral("svg")
    };
    return exts.contains(ext);
}

bool isTextExt(const QString &ext)
{
    static const QStringList exts = {
        QStringLiteral("txt"), QStringLiteral("md"), QStringLiteral("log"),
        QStringLiteral("conf"), QStringLiteral("cfg"), QStringLiteral("ini"),
        QStringLiteral("json"), QStringLiteral("csv"), QStringLiteral("xml"),
        QStringLiteral("yaml"), QStringLiteral("yml"), QStringLiteral("sh"),
        QStringLiteral("py"), QStringLiteral("c"), QStringLiteral("h"),
        QStringLiteral("cpp"), QStringLiteral("hpp"), QStringLiteral("qml"),
        QStringLiteral("pro"), QStringLiteral("desktop"), QStringLiteral("service"),
        QStringLiteral("list"), QStringLiteral("rules"), QStringLiteral("start"),
        QStringLiteral("disabled")
    };
    return exts.contains(ext);
}

bool isAudioExt(const QString &ext)
{
    static const QStringList exts = {
        QStringLiteral("mp3"), QStringLiteral("flac"), QStringLiteral("ogg"),
        QStringLiteral("oga"), QStringLiteral("opus"), QStringLiteral("wav"),
        QStringLiteral("m4a")
    };
    return exts.contains(ext);
}

bool isSortModeValid(const QString &mode)
{
    return mode == QStringLiteral("name") || mode == QStringLiteral("date") ||
           mode == QStringLiteral("size");
}

QString safeFilePath(const QString &dir, const QString &name)
{
    return QDir(dir).absoluteFilePath(name);
}
}

/*
 * Generic app-control D-Bus handler for org.vixen.App.files. Replies immediately;
 * navigation for GoBack is queued so the compositor's chevron animation is not
 * stalled (same pattern as Music).
 */
class FilesControlObject : public QDBusVirtualObject
{
public:
    explicit FilesControlObject(FilesBackend *backend, QObject *parent = nullptr)
        : QDBusVirtualObject(parent), m_backend(backend) {}

    QString introspect(const QString &) const override { return QString(); }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        const QString iface = message.interface();
        const QString member = message.member();
        QDBusMessage reply = message.createReply();
        if (iface == QStringLiteral("org.vixen.App")) {
            if (member == QStringLiteral("BackMode")) {
                reply.setArguments(QVariantList() << m_backend->backMode());
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("CanGoBack")) {
                reply.setArguments(QVariantList() << m_backend->canGoBack());
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("GoBack")) {
                const bool handled = m_backend->canGoBack();
                reply.setArguments(QVariantList() << handled);
                connection.send(reply);
                if (handled)
                    QTimer::singleShot(0, m_backend, [this]() { m_backend->goBack(); });
                return true;
            }
            if (member == QStringLiteral("CloseApp")) {
                // Files has no background mode: default exit terminates it.
                reply.setArguments(QVariantList() << false);
                connection.send(reply);
                return true;
            }
            connection.send(reply);
            return true;
        }
        return false;
    }

private:
    FilesBackend *m_backend;
};

FilesBackend::FilesBackend(QObject *parent)
    : QObject(parent)
{
    m_settings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-files"), this);
    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString themeDir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(themeDir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(themeDir);
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, &FilesBackend::loadTheme);
    loadTheme();
    const QString savedSort = m_settings->value(QStringLiteral("sortMode")).toString();
    if (isSortModeValid(savedSort))
        m_sortMode = savedSort;
    m_sortAscending = m_settings->value(QStringLiteral("sortAscending"), true).toBool();
    const QString savedView = m_settings->value(QStringLiteral("viewMode")).toString();
    if (savedView == QStringLiteral("list") || savedView == QStringLiteral("grid"))
        m_viewMode = savedView;

    m_control = new FilesControlObject(this, this);
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (bus.isConnected()) {
        bus.registerService(QStringLiteral("org.vixen.App.files"));
        bus.registerVirtualObject(QStringLiteral("/org/vixen/App"),
                                  m_control, QDBusConnection::SingleNode);
    }
    if (!openDefaultStorage())
        showRoot();
}

FilesBackend::~FilesBackend()
{
    if (m_control) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected()) {
            bus.unregisterObject(QStringLiteral("/org/vixen/App"));
            bus.unregisterService(QStringLiteral("org.vixen.App.files"));
        }
    }
}

QList<FilesBackend::StorageRoot> FilesBackend::storageRoots() const
{
    QList<StorageRoot> roots;
    const QString home = QDir::homePath();
    if (QDir(home).exists())
        roots.append({QStringLiteral("Internal storage"), home});

    QStringList mediaBases;
    const QString user = qEnvironmentVariable("USER");
    for (const QString &base : { QStringLiteral("/run/media/root"),
                                 QStringLiteral("/media/root"),
                                 QStringLiteral("/run/media/") + user,
                                 QStringLiteral("/media/") + user }) {
        if (!base.isEmpty() && !mediaBases.contains(base))
            mediaBases.append(base);
    }
    for (const QString &base : mediaBases) {
        QDir dir(base);
        if (!dir.exists())
            continue;
        const QFileInfoList vols = dir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
        for (const QFileInfo &fi : vols) {
            if (fi.fileName().startsWith('.'))
                continue;
            const QString canonical = fi.canonicalFilePath();
            if (canonical.isEmpty())
                continue;
            bool dup = false;
            for (const StorageRoot &r : roots) {
                if (QDir(r.path).canonicalPath() == canonical) {
                    dup = true;
                    break;
                }
            }
            if (dup)
                continue;
            roots.append({QStringLiteral("SD card"), canonical});
        }
    }
    return roots;
}

void FilesBackend::rebuildRootItems()
{
    m_items.clear();
    QList<StorageRoot> roots = storageRoots();
    std::sort(roots.begin(), roots.end(), [this](const StorageRoot &a, const StorageRoot &b) {
        const int cmp = QString::localeAwareCompare(a.title, b.title);
        return m_sortAscending ? cmp < 0 : cmp > 0;
    });
    const QString query = m_searchQuery.trimmed();
    for (const StorageRoot &r : roots) {
        if (!query.isEmpty() &&
            !r.title.contains(query, Qt::CaseInsensitive) &&
            !r.path.contains(query, Qt::CaseInsensitive))
            continue;
        QVariantMap item;
        item.insert(QStringLiteral("name"), r.title);
        item.insert(QStringLiteral("path"), r.path);
        item.insert(QStringLiteral("isDir"), true);
        item.insert(QStringLiteral("kind"), QStringLiteral("folder"));
        item.insert(QStringLiteral("subtitle"), r.path);
        item.insert(QStringLiteral("imageUrl"), QString());
        item.insert(QStringLiteral("size"), 0);
        item.insert(QStringLiteral("modifiedMs"), 0);
        m_items.append(item);
    }
}

void FilesBackend::showRoot()
{
    m_view = QStringLiteral("root");
    m_currentTitle = QStringLiteral("Storage");
    m_currentPath.clear();
    m_rootPath.clear();
    m_storageTitle.clear();
    m_previewTitle.clear();
    m_previewPath.clear();
    m_previewText.clear();
    m_imageUrl.clear();

    clearSelection();
    rebuildRootItems();
    updateBreadcrumbs();
    emit previewChanged();
    emit viewChanged();
}

bool FilesBackend::openDefaultStorage()
{
    const QList<StorageRoot> roots = storageRoots();
    for (const StorageRoot &r : roots) {
        if (r.title == QStringLiteral("SD card")) {
            openStorage(r);
            return true;
        }
    }
    return false;
}

void FilesBackend::openStorage(const StorageRoot &root)
{
    m_rootPath = root.path;
    m_storageTitle = root.title;
    openFolder(root.path, root.title);
}

void FilesBackend::openFolder(const QString &path, const QString &title)
{
    QDir dir(path);
    if (!dir.exists()) {
        showNotice(QStringLiteral("Folder is not accessible"));
        return;
    }
    const QString canonical = dir.canonicalPath();
    if (canonical.isEmpty()) {
        showNotice(QStringLiteral("Folder is not accessible"));
        return;
    }
    clearSearchInternal(false);
    clearSelection();
    m_view = QStringLiteral("folder");
    m_currentPath = canonical;
    m_currentTitle = title.isEmpty() ? QFileInfo(canonical).fileName() : title;
    if (m_currentTitle.isEmpty())
        m_currentTitle = canonical;
    refreshFolder();
}

void FilesBackend::openPath(const QString &path)
{
    if (path.isEmpty()) {
        clearSearchInternal(false);
        showRoot();
        return;
    }
    if (!pathWithinRoot(path)) {
        showNotice(QStringLiteral("Folder is not accessible"));
        return;
    }
    const QString canonical = QDir(path).canonicalPath();
    if (canonical.isEmpty() || !QDir(canonical).exists()) {
        showNotice(QStringLiteral("Folder is not accessible"));
        return;
    }
    const QString rootCanonical = QDir(m_rootPath).canonicalPath();
    const QString title = (canonical == rootCanonical && !m_storageTitle.isEmpty())
                              ? m_storageTitle
                              : QFileInfo(canonical).fileName();
    openFolder(canonical, title);
}

void FilesBackend::updateBreadcrumbs()
{
    m_breadcrumbs.clear();
    if (m_view == QStringLiteral("root") || m_rootPath.isEmpty())
        return;

    auto addCrumb = [this](const QString &name, const QString &path) {
        QVariantMap c;
        c.insert(QStringLiteral("name"), name);
        c.insert(QStringLiteral("path"), path);
        m_breadcrumbs.append(c);
    };

    const QString rootCanonical = QDir(m_rootPath).canonicalPath();
    const QString curCanonical = QDir(m_currentPath).canonicalPath();
    if (rootCanonical.isEmpty() || curCanonical.isEmpty())
        return;

    addCrumb(QStringLiteral("Storage"), QString());
    addCrumb(m_storageTitle.isEmpty() ? QFileInfo(rootCanonical).fileName() : m_storageTitle,
             rootCanonical);
    if (curCanonical != rootCanonical &&
        curCanonical.startsWith(rootCanonical + QLatin1Char('/'))) {
        const QString rel = curCanonical.mid(rootCanonical.size() + 1);
        const QStringList parts = rel.split(QLatin1Char('/'), Qt::SkipEmptyParts);
        QString partial = rootCanonical;
        for (const QString &part : parts) {
            partial += QLatin1Char('/') + part;
            addCrumb(part, partial);
        }
    }
}

void FilesBackend::refresh()
{
    if (m_view == QStringLiteral("root")) {
        showRoot();
    } else if (m_view == QStringLiteral("folder")) {
        refreshFolder();
    } else if (m_view == QStringLiteral("text") && !m_previewPath.isEmpty()) {
        previewTextFile(m_previewPath);
    } else if (m_view == QStringLiteral("image") && !m_previewPath.isEmpty()) {
        previewImageFile(m_previewPath);
    }
}

QString FilesBackend::classifyFile(const QString &path)
{
    const QString ext = QFileInfo(path).suffix().toLower();
    if (isImageExt(ext))
        return QStringLiteral("image");
    if (isTextExt(ext))
        return QStringLiteral("text");
    if (isAudioExt(ext))
        return QStringLiteral("audio");
    const QString base = QFileInfo(path).completeBaseName().toUpper();
    if (base == QStringLiteral("README") || base == QStringLiteral("LICENSE") ||
        base == QStringLiteral("CHANGELOG"))
        return QStringLiteral("text");
    return QStringLiteral("other");
}

QString FilesBackend::formatSize(qint64 bytes)
{
    if (bytes < 1024)
        return QStringLiteral("%1 B").arg(bytes);
    if (bytes < 1024 * 1024)
        return QStringLiteral("%1 KB").arg(bytes / 1024.0, 0, 'f', bytes < 10 * 1024 ? 1 : 0);
    if (bytes < 1024LL * 1024 * 1024)
        return QStringLiteral("%1 MB").arg(bytes / (1024.0 * 1024.0), 0, 'f', 1);
    return QStringLiteral("%1 GB").arg(bytes / (1024.0 * 1024.0 * 1024.0), 0, 'f', 1);
}

void FilesBackend::refreshFolder()
{
    QDir dir(m_currentPath);
    if (!dir.exists()) {
        showNotice(QStringLiteral("Folder no longer exists"));
        showRoot();
        return;
    }

    const QFileInfoList entries = dir.entryInfoList(
        QDir::AllEntries | QDir::NoDotAndDotDot | QDir::NoSymLinks | QDir::Readable,
        QDir::Name);
    const QString query = m_searchQuery.trimmed();
    QList<QFileInfo> dirs;
    QList<QFileInfo> files;
    for (const QFileInfo &fi : entries) {
        if (fi.fileName().startsWith('.'))
            continue;
        if (!query.isEmpty() && !fi.fileName().contains(query, Qt::CaseInsensitive))
            continue;
        if (fi.isDir())
            dirs.append(fi);
        else if (fi.isFile())
            files.append(fi);
    }

    auto compareInfo = [this](const QFileInfo &a, const QFileInfo &b) {
        int cmp = 0;
        if (m_sortMode == QStringLiteral("size")) {
            const qint64 as = a.isDir() ? 0 : a.size();
            const qint64 bs = b.isDir() ? 0 : b.size();
            if (as < bs) cmp = -1;
            else if (as > bs) cmp = 1;
            else cmp = QString::localeAwareCompare(a.fileName(), b.fileName());
        } else if (m_sortMode == QStringLiteral("date")) {
            const QDateTime ad = a.lastModified();
            const QDateTime bd = b.lastModified();
            if (ad < bd) cmp = -1;
            else if (ad > bd) cmp = 1;
            else cmp = QString::localeAwareCompare(a.fileName(), b.fileName());
        } else {
            cmp = QString::localeAwareCompare(a.fileName(), b.fileName());
        }
        return m_sortAscending ? cmp < 0 : cmp > 0;
    };
    std::sort(dirs.begin(), dirs.end(), compareInfo);
    std::sort(files.begin(), files.end(), compareInfo);

    m_items.clear();
    for (const QFileInfo &fi : dirs) {
        QVariantMap item;
        item.insert(QStringLiteral("name"), fi.fileName());
        item.insert(QStringLiteral("path"), fi.absoluteFilePath());
        item.insert(QStringLiteral("isDir"), true);
        item.insert(QStringLiteral("kind"), QStringLiteral("folder"));
        item.insert(QStringLiteral("subtitle"), QStringLiteral("Folder"));
        item.insert(QStringLiteral("imageUrl"), QString());
        item.insert(QStringLiteral("size"), 0);
        item.insert(QStringLiteral("modifiedMs"), fi.lastModified().toMSecsSinceEpoch());
        m_items.append(item);
    }
    for (const QFileInfo &fi : files) {
        const QString kind = classifyFile(fi.absoluteFilePath());
        QVariantMap item;
        item.insert(QStringLiteral("name"), fi.fileName());
        item.insert(QStringLiteral("path"), fi.absoluteFilePath());
        item.insert(QStringLiteral("isDir"), false);
        item.insert(QStringLiteral("kind"), kind);
        item.insert(QStringLiteral("subtitle"), formatSize(fi.size()));
        if (kind == QStringLiteral("image"))
            item.insert(QStringLiteral("imageUrl"), QUrl::fromLocalFile(fi.absoluteFilePath()).toString());
        else
            item.insert(QStringLiteral("imageUrl"), QString());
        item.insert(QStringLiteral("size"), fi.size());
        item.insert(QStringLiteral("modifiedMs"), fi.lastModified().toMSecsSinceEpoch());
        m_items.append(item);
    }
    pruneSelection();
    updateBreadcrumbs();
    emit previewChanged();
    emit viewChanged();
}

void FilesBackend::previewTextFile(const QString &path)
{
    QFileInfo fi(path);
    if (!fi.exists() || !fi.isFile()) {
        showNotice(QStringLiteral("File not found"));
        return;
    }
    if (fi.size() > kMaxTextPreviewBytes) {
        showNotice(QStringLiteral("File too large to preview"));
        return;
    }
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) {
        showNotice(QStringLiteral("Cannot read file"));
        return;
    }
    const QByteArray data = f.readAll();
    f.close();
    clearSelection();
    m_previewTitle = fi.fileName();
    m_previewPath = fi.absoluteFilePath();
    m_previewText = QString::fromUtf8(data);
    if (m_previewText.isEmpty() && !data.isEmpty())
        m_previewText = QStringLiteral("(unable to decode as UTF-8 text)");
    m_imageUrl.clear();
    m_view = QStringLiteral("text");
    emit previewChanged();
    emit viewChanged();
}

void FilesBackend::previewImageFile(const QString &path)
{
    QFileInfo fi(path);
    if (!fi.exists() || !fi.isFile()) {
        showNotice(QStringLiteral("File not found"));
        return;
    }
    clearSelection();
    m_previewTitle = fi.fileName();
    m_previewPath = fi.absoluteFilePath();
    m_previewText.clear();
    m_imageUrl = QUrl::fromLocalFile(fi.absoluteFilePath()).toString();
    m_view = QStringLiteral("image");
    emit previewChanged();
    emit viewChanged();
}

void FilesBackend::openItem(const QString &path)
{
    if (path.isEmpty())
        return;

    if (m_view == QStringLiteral("root")) {
        const QList<StorageRoot> roots = storageRoots();
        for (const StorageRoot &r : roots) {
            if (QDir(r.path).canonicalPath() == QDir(path).canonicalPath()) {
                openStorage(r);
                return;
            }
        }
        showNotice(QStringLiteral("Storage is not available"));
        return;
    }

    QFileInfo fi(path);
    if (!fi.exists()) {
        showNotice(QStringLiteral("Item no longer exists"));
        refreshFolder();
        return;
    }
    if (fi.isDir()) {
        openFolder(fi.absoluteFilePath(), fi.fileName());
        return;
    }
    const QString kind = classifyFile(fi.absoluteFilePath());
    if (kind == QStringLiteral("image")) {
        previewImageFile(fi.absoluteFilePath());
    } else if (kind == QStringLiteral("text")) {
        previewTextFile(fi.absoluteFilePath());
    } else if (kind == QStringLiteral("audio")) {
        showNotice(QStringLiteral("Audio file - select it and play its folder in Music"));
    } else {
        showNotice(QStringLiteral("No preview available for this file"));
    }
}

bool FilesBackend::goUpFolder()
{
    if (m_rootPath.isEmpty())
        return false;
    const QString curCanonical = QDir(m_currentPath).canonicalPath();
    const QString rootCanonical = QDir(m_rootPath).canonicalPath();
    if (curCanonical == rootCanonical || curCanonical.isEmpty()) {
        showRoot();
        return true;
    }
    QDir dir(m_currentPath);
    if (!dir.cdUp()) {
        showRoot();
        return true;
    }
    const QString parent = dir.canonicalPath();
    if (parent != rootCanonical &&
        !parent.startsWith(rootCanonical + QLatin1Char('/'))) {
        showRoot();
        return true;
    }
    openFolder(parent, dir.dirName());
    return true;
}

bool FilesBackend::goBack()
{
    if (m_modalOpen) {
        emit transientDismissRequested();
        return true;
    }
    if (m_selectionActive) {
        clearSelection();
        return true;
    }
    if (!m_searchQuery.isEmpty()) {
        clearSearchInternal();
        return true;
    }
    if (m_view == QStringLiteral("root"))
        return false;
    if (m_view == QStringLiteral("image") || m_view == QStringLiteral("text")) {
        m_view = QStringLiteral("folder");
        m_previewText.clear();
        m_imageUrl.clear();
        emit previewChanged();
        emit viewChanged();
        return true;
    }
    return goUpFolder();
}

int FilesBackend::backMode() const
{
    return (m_view != QStringLiteral("root") || m_selectionActive ||
            !m_searchQuery.isEmpty() || m_modalOpen) ? 1 : 0;
}

bool FilesBackend::canGoBack() const
{
    return m_modalOpen || m_selectionActive || !m_searchQuery.isEmpty() ||
           m_view != QStringLiteral("root");
}

void FilesBackend::showNotice(const QString &text)
{
    m_notice = text;
    emit noticeChanged();
}

void FilesBackend::clearNotice()
{
    if (m_notice.isEmpty())
        return;
    m_notice.clear();
    emit noticeChanged();
}

void FilesBackend::setSortMode(const QString &mode)
{
    if (!isSortModeValid(mode) || mode == m_sortMode)
        return;
    m_sortMode = mode;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("sortMode"), m_sortMode);
        m_settings->sync();
    }
    if (m_view == QStringLiteral("folder"))
        refreshFolder();
    else if (m_view == QStringLiteral("root")) {
        rebuildRootItems();
        emit viewChanged();
    }
    emit sortChanged();
}

void FilesBackend::setSortAscending(bool ascending)
{
    if (ascending == m_sortAscending)
        return;
    m_sortAscending = ascending;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("sortAscending"), m_sortAscending);
        m_settings->sync();
    }
    if (m_view == QStringLiteral("folder"))
        refreshFolder();
    else if (m_view == QStringLiteral("root")) {
        rebuildRootItems();
        emit viewChanged();
    }
    emit sortChanged();
}

void FilesBackend::setViewMode(const QString &mode)
{
    if ((mode != QStringLiteral("list") && mode != QStringLiteral("grid")) ||
        mode == m_viewMode)
        return;
    m_viewMode = mode;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("viewMode"), m_viewMode);
        m_settings->sync();
    }
    emit viewModeChanged();
}

void FilesBackend::setSearchQuery(const QString &query)
{
    if (query == m_searchQuery)
        return;
    m_searchQuery = query;
    clearSelection();
    if (m_view == QStringLiteral("folder"))
        refreshFolder();
    else if (m_view == QStringLiteral("root")) {
        rebuildRootItems();
        emit viewChanged();
    }
    emit searchChanged();
}

void FilesBackend::loadTheme()
{
    if (!m_themeSettings)
        return;
    m_themeSettings->sync();
    const QString rawAccent = m_themeSettings->value(QStringLiteral("accent"), QStringLiteral("orange")).toString();
    const QString rawBackground = m_themeSettings->value(QStringLiteral("background"), QStringLiteral("accent")).toString();
    const VixenTheme theme = vixenMakeTheme(rawAccent, rawBackground);
    if (theme.accentName != m_theme.accentName ||
        theme.backgroundName != m_theme.backgroundName ||
        theme.light != m_theme.light ||
        theme.accentColor != m_theme.accentColor ||
        theme.backgroundColor != m_theme.backgroundColor) {
        m_theme = theme;
        emit themeChanged();
    }
}

void FilesBackend::clearSearchInternal(bool refreshView)
{
    if (m_searchQuery.isEmpty())
        return;
    m_searchQuery.clear();
    emit searchChanged();
    if (refreshView) {
        if (m_view == QStringLiteral("folder"))
            refreshFolder();
        else if (m_view == QStringLiteral("root")) {
            rebuildRootItems();
            emit viewChanged();
        }
    }
}

QString FilesBackend::selectedName() const
{
    if (m_selectedPaths.size() != 1)
        return QString();
    return QFileInfo(m_selectedPaths.first()).fileName();
}

bool FilesBackend::selectedPlayableInMusic() const
{
    if (m_selectedPaths.size() != 1)
        return false;
    QFileInfo fi(m_selectedPaths.first());
    if (!fi.exists())
        return false;
    if (fi.isDir())
        return true;
    return classifyFile(fi.absoluteFilePath()) == QStringLiteral("audio");
}

void FilesBackend::playSelectedInMusic()
{
    if (!selectedPlayableInMusic()) {
        showNotice(QStringLiteral("Select one audio file or folder"));
        return;
    }
    const QFileInfo fi(m_selectedPaths.first());
    const QString folder = fi.isDir() ? fi.absoluteFilePath() : fi.absolutePath();
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (!bus.isConnected()) {
        showNotice(QStringLiteral("Session bus is not available"));
        return;
    }
    QDBusMessage msg = QDBusMessage::createMethodCall(
        QStringLiteral("org.vixen.Shell"),
        QStringLiteral("/org/vixen/Shell"),
        QStringLiteral("org.vixen.Shell"),
        QStringLiteral("PlayMusicFolder"));
    msg.setArguments(QVariantList() << folder);
    const QDBusMessage reply = bus.call(msg, QDBus::Block, 1200);
    if (reply.type() != QDBusMessage::ReplyMessage ||
        !reply.arguments().value(0).toBool()) {
        showNotice(QStringLiteral("Could not launch Music"));
    }
}

void FilesBackend::handleSelectionChanged()
{
    ++m_selectionRevision;
    emit selectionChanged();
}

void FilesBackend::startSelection()
{
    if (m_view != QStringLiteral("folder")) {
        showNotice(QStringLiteral("Selection is available inside folders"));
        return;
    }
    if (m_selectionActive)
        return;
    m_selectionActive = true;
    m_selectedPaths.clear();
    handleSelectionChanged();
}

void FilesBackend::clearSelection()
{
    if (!m_selectionActive && m_selectedPaths.isEmpty())
        return;
    m_selectionActive = false;
    m_selectedPaths.clear();
    handleSelectionChanged();
}

void FilesBackend::toggleSelection(const QString &path)
{
    if (m_view != QStringLiteral("folder"))
        return;
    const QString abs = QFileInfo(path).absoluteFilePath();
    const QString cur = QDir(m_currentPath).canonicalPath();
    const QString parent = QDir(QFileInfo(abs).absolutePath()).canonicalPath();
    if (cur.isEmpty() || parent != cur)
        return;
    if (!m_selectionActive) {
        m_selectionActive = true;
        m_selectedPaths.clear();
    }
    if (m_selectedPaths.contains(abs))
        m_selectedPaths.removeAll(abs);
    else
        m_selectedPaths.append(abs);
    handleSelectionChanged();
}

void FilesBackend::selectAll()
{
    if (m_view != QStringLiteral("folder"))
        return;
    m_selectionActive = true;
    m_selectedPaths.clear();
    for (const QVariant &v : m_items) {
        const QVariantMap item = v.toMap();
        m_selectedPaths.append(item.value(QStringLiteral("path")).toString());
    }
    handleSelectionChanged();
}

bool FilesBackend::isSelected(const QString &path) const
{
    return m_selectedPaths.contains(QFileInfo(path).absoluteFilePath());
}

void FilesBackend::pruneSelection()
{
    if (!m_selectionActive && m_selectedPaths.isEmpty())
        return;
    QStringList valid;
    for (const QVariant &v : m_items) {
        const QVariantMap item = v.toMap();
        if (m_selectedPaths.contains(item.value(QStringLiteral("path")).toString()))
            valid.append(item.value(QStringLiteral("path")).toString());
    }
    if (valid != m_selectedPaths) {
        m_selectedPaths = valid;
        handleSelectionChanged();
    }
}

bool FilesBackend::validEntryName(const QString &name)
{
    if (name.isEmpty() || name.size() > 255)
        return false;
    if (name == QStringLiteral(".") || name == QStringLiteral(".."))
        return false;
    if (name.contains(QLatin1Char('/')) || name.contains(QLatin1Char('\\')))
        return false;
    for (const QChar &c : name) {
        if (c.unicode() < 0x20)
            return false;
    }
    return true;
}

bool FilesBackend::createFolder(const QString &name)
{
    if (m_view != QStringLiteral("folder") || m_currentPath.isEmpty()) {
        showNotice(QStringLiteral("Open a folder first"));
        return false;
    }
    const QString clean = name.trimmed();
    if (!validEntryName(clean)) {
        showNotice(QStringLiteral("Enter a valid folder name"));
        return false;
    }
    QDir dir(m_currentPath);
    const QString dest = dir.absoluteFilePath(clean);
    if (QFileInfo::exists(dest)) {
        showNotice(QStringLiteral("An item named \"%1\" already exists").arg(clean));
        return false;
    }
    if (!dir.mkdir(clean)) {
        showNotice(QStringLiteral("Could not create folder \"%1\"").arg(clean));
        return false;
    }
    clearSearchInternal(false);
    clearSelection();
    refreshFolder();
    showNotice(QStringLiteral("Folder created"));
    return true;
}

bool FilesBackend::renameSelection(const QString &newName)
{
    if (m_view != QStringLiteral("folder") || m_selectedPaths.isEmpty()) {
        showNotice(QStringLiteral("Select an item to rename"));
        return false;
    }
    if (m_selectedPaths.size() != 1) {
        showNotice(QStringLiteral("Select one item to rename"));
        return false;
    }
    const QString src = m_selectedPaths.first();
    QFileInfo fi(src);
    if (!fi.exists()) {
        showNotice(QStringLiteral("Item no longer exists"));
        refreshFolder();
        return false;
    }
    const QString clean = newName.trimmed();
    if (!validEntryName(clean)) {
        showNotice(QStringLiteral("Enter a valid name"));
        return false;
    }
    if (clean == fi.fileName()) {
        clearSelection();
        return true;
    }
    const QString dst = safeFilePath(fi.absolutePath(), clean);
    if (QFileInfo::exists(dst)) {
        showNotice(QStringLiteral("An item named \"%1\" already exists").arg(clean));
        return false;
    }
    if (!QDir().rename(src, dst)) {
        showNotice(QStringLiteral("Could not rename item"));
        return false;
    }
    if (m_clipboardPaths.contains(src))
        clearClipboard();
    clearSelection();
    refreshFolder();
    showNotice(QStringLiteral("Renamed to \"%1\"").arg(clean));
    return true;
}

void FilesBackend::copySelection()
{
    if (m_view != QStringLiteral("folder") || m_selectedPaths.isEmpty()) {
        showNotice(QStringLiteral("Select items first"));
        return;
    }
    m_clipboardPaths = m_selectedPaths;
    m_clipboardMode = QStringLiteral("copy");
    const int count = m_clipboardPaths.size();
    clearSelection();
    emit clipboardChanged();
    showNotice(QStringLiteral("%1 item(s) ready to copy - open a folder and tap Paste").arg(count));
}

void FilesBackend::moveSelection()
{
    if (m_view != QStringLiteral("folder") || m_selectedPaths.isEmpty()) {
        showNotice(QStringLiteral("Select items first"));
        return;
    }
    m_clipboardPaths = m_selectedPaths;
    m_clipboardMode = QStringLiteral("move");
    const int count = m_clipboardPaths.size();
    clearSelection();
    emit clipboardChanged();
    showNotice(QStringLiteral("%1 item(s) ready to move - open a folder and tap Paste").arg(count));
}

void FilesBackend::clearClipboard()
{
    if (m_clipboardMode == QStringLiteral("none") && m_clipboardPaths.isEmpty())
        return;
    m_clipboardMode = QStringLiteral("none");
    m_clipboardPaths.clear();
    emit clipboardChanged();
}

QString FilesBackend::uniqueDestination(const QString &dirPath, const QString &name, bool isDir) const
{
    QDir dir(dirPath);
    QString candidate = dir.absoluteFilePath(name);
    if (!QFileInfo::exists(candidate))
        return candidate;

    QString base = name;
    QString suffix;
    if (!isDir) {
        const int dot = name.lastIndexOf(QLatin1Char('.'));
        if (dot > 0) {
            base = name.left(dot);
            suffix = name.mid(dot);
        }
    }
    for (int i = 1; i < 10000; ++i) {
        const QString newName = QStringLiteral("%1 (%2)%3").arg(base).arg(i).arg(suffix);
        candidate = dir.absoluteFilePath(newName);
        if (!QFileInfo::exists(candidate))
            return candidate;
    }
    return dir.absoluteFilePath(QStringLiteral("%1 (copy)%2").arg(base, suffix));
}

bool FilesBackend::copyPathRecursively(const QString &src, const QString &dst, QString *error)
{
    QFileInfo si(src);
    if (!si.exists()) {
        if (error) *error = QStringLiteral("source no longer exists");
        return false;
    }
    if (si.isSymLink()) {
        if (error) *error = QStringLiteral("symlinks are skipped");
        return false;
    }
    if (si.isDir()) {
        if (!QDir().mkpath(dst)) {
            if (error) *error = QStringLiteral("cannot create destination folder");
            return false;
        }
        QDir dir(src);
        const QFileInfoList entries = dir.entryInfoList(
            QDir::AllEntries | QDir::NoDotAndDotDot | QDir::NoSymLinks);
        for (const QFileInfo &fi : entries) {
            if (!copyPathRecursively(fi.absoluteFilePath(),
                                     QDir(dst).absoluteFilePath(fi.fileName()), error))
                return false;
        }
        return true;
    }
    if (si.isFile()) {
        if (!QFile::copy(src, dst)) {
            if (error) *error = QStringLiteral("cannot copy file");
            return false;
        }
        return true;
    }
    if (error) *error = QStringLiteral("unsupported item type");
    return false;
}

bool FilesBackend::removePath(const QString &path, QString *error)
{
    QFileInfo fi(path);
    if (!fi.exists() && !fi.isSymLink()) {
        if (error) *error = QStringLiteral("item no longer exists");
        return false;
    }
    if (fi.isSymLink()) {
        if (!QFile::remove(path)) {
            if (error) *error = QStringLiteral("cannot remove symlink");
            return false;
        }
        return true;
    }
    if (fi.isDir()) {
        QDir dir(path);
        if (!dir.removeRecursively()) {
            if (error) *error = QStringLiteral("cannot remove folder");
            return false;
        }
        return true;
    }
    if (!QFile::remove(path)) {
        if (error) *error = QStringLiteral("cannot remove file");
        return false;
    }
    return true;
}

bool FilesBackend::movePath(const QString &src, const QString &dst, QString *error)
{
    QFileInfo fi(src);
    if (!fi.exists()) {
        if (error) *error = QStringLiteral("source no longer exists");
        return false;
    }
    bool renamed = false;
    if (fi.isDir() && !fi.isSymLink())
        renamed = QDir().rename(src, dst);
    else
        renamed = QFile::rename(src, dst);
    if (renamed)
        return true;

    if (!copyPathRecursively(src, dst, error))
        return false;
    if (!removePath(src, error))
        return false;
    return true;
}

void FilesBackend::pasteHere()
{
    if (m_clipboardPaths.isEmpty()) {
        showNotice(QStringLiteral("Nothing to paste"));
        return;
    }
    if (m_view != QStringLiteral("folder") || m_currentPath.isEmpty()) {
        showNotice(QStringLiteral("Open a destination folder first"));
        return;
    }
    const QString destDir = QDir(m_currentPath).canonicalPath();
    if (destDir.isEmpty()) {
        showNotice(QStringLiteral("Destination folder is not accessible"));
        return;
    }
    const bool isMove = (m_clipboardMode == QStringLiteral("move"));
    const QStringList sources = m_clipboardPaths;
    int done = 0;
    int skipped = 0;
    int failed = 0;
    QString lastError;

    for (const QString &src : sources) {
        QFileInfo sfi(src);
        if (!sfi.exists()) {
            ++skipped;
            continue;
        }
        const QString srcParent = QDir(sfi.absolutePath()).canonicalPath();
        if (isMove && srcParent == destDir) {
            ++skipped;
            continue;
        }
        if (sfi.isDir() && !sfi.isSymLink()) {
            const QString srcCanonical = QDir(src).canonicalPath();
            if (!srcCanonical.isEmpty() &&
                (destDir == srcCanonical || destDir.startsWith(srcCanonical + QLatin1Char('/')))) {
                ++skipped;
                continue;
            }
        }
        const QString dest = uniqueDestination(destDir, sfi.fileName(), sfi.isDir());
        QString err;
        bool ok = false;
        if (isMove)
            ok = movePath(src, dest, &err);
        else
            ok = copyPathRecursively(src, dest, &err);
        if (ok)
            ++done;
        else {
            ++failed;
            lastError = err;
        }
    }

    clearSelection();
    clearClipboard();
    clearSearchInternal(false);
    refreshFolder();

    QString msg;
    if (done > 0)
        msg = QStringLiteral("%1 %2 item(s)").arg(isMove ? QStringLiteral("Moved")
                                                        : QStringLiteral("Copied")).arg(done);
    else if (failed > 0)
        msg = QStringLiteral("%1 failed").arg(isMove ? QStringLiteral("Move") : QStringLiteral("Copy"));
    else
        msg = isMove ? QStringLiteral("Items are already in this folder")
                     : QStringLiteral("Nothing copied");
    if (done > 0 && skipped > 0)
        msg += QStringLiteral(", %1 skipped").arg(skipped);
    if (failed > 0 && done > 0)
        msg += QStringLiteral(", %1 failed").arg(failed);
    if (failed > 0 && !lastError.isEmpty())
        msg += QStringLiteral(" (%1)").arg(lastError);
    showNotice(msg);
}

void FilesBackend::deleteSelection()
{
    if (m_view != QStringLiteral("folder") || m_selectedPaths.isEmpty()) {
        showNotice(QStringLiteral("Select items first"));
        return;
    }
    const QStringList targets = m_selectedPaths;
    int removed = 0;
    int failed = 0;
    QString lastError;
    bool clipboardAffected = false;
    for (const QString &path : targets) {
        QString err;
        if (removePath(path, &err)) {
            ++removed;
            for (const QString &cp : m_clipboardPaths) {
                if (cp == path || cp.startsWith(path + QLatin1Char('/'))) {
                    clipboardAffected = true;
                    break;
                }
            }
        } else {
            ++failed;
            lastError = err;
        }
    }
    if (clipboardAffected)
        clearClipboard();
    clearSelection();
    clearSearchInternal(false);
    refreshFolder();
    if (failed == 0)
        showNotice(QStringLiteral("Deleted %1 item(s)").arg(removed));
    else if (removed > 0)
        showNotice(QStringLiteral("Deleted %1, failed %2 (%3)").arg(removed).arg(failed).arg(lastError));
    else
        showNotice(QStringLiteral("Could not delete: %1").arg(lastError));
}

void FilesBackend::setModalOpen(bool open)
{
    m_modalOpen = open;
}

bool FilesBackend::pathWithinRoot(const QString &path) const
{
    if (m_rootPath.isEmpty())
        return false;
    const QString rootCanonical = QDir(m_rootPath).canonicalPath();
    const QString canonical = QDir(path).canonicalPath();
    if (rootCanonical.isEmpty() || canonical.isEmpty())
        return false;
    return canonical == rootCanonical ||
           canonical.startsWith(rootCanonical + QLatin1Char('/'));
}
