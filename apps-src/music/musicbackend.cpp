/* SPDX-License-Identifier: MIT */
#include "musicbackend.h"

/*
 * MusicBackend implementation:
 *  - Library roots are discovered by scanning for directories named "Music"
 *    under common mount points; folders are counted/cached and direct audio
 *    files become a playlist queue sorted by filename.
 *  - Tags/album art are read with TagLib (legacy CP1251 mojibake repaired) and
 *    extracted embedded pictures cached under <home>/.cache/vixen-music/art.
 *  - D-Bus virtual objects implement MPRIS and org.vixen.App.music in
 *    MusicMprisObject::handleMessage(); replies for GoBack are sent before the
 *    queued folder navigation so the shell gesture animation is not blocked.
 */

#include <QCoreApplication>
#include <QCryptographicHash>
#include <QDBusConnection>
#include <QDBusMessage>
#include <QDBusObjectPath>
#include <QDBusVariant>
#include <QDBusVirtualObject>
#include <QDir>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QRegularExpression>
#include <QRandomGenerator>
#include <QSettings>
#include <QUrl>

#include <taglib/fileref.h>
#include <taglib/tag.h>
#include <taglib/tfile.h>
#include <taglib/tvariant.h>
#include <taglib/tbytevector.h>
#include <taglib/tstring.h>

#include <algorithm>

namespace {
const QStringList kAudioExtensions = {
    QStringLiteral("mp3"), QStringLiteral("flac"), QStringLiteral("ogg"),
    QStringLiteral("oga"), QStringLiteral("opus"), QStringLiteral("wav")
};
}

/*
 * Single virtual D-Bus object class shared by the MPRIS path and the
 * org.vixen.App path; it dispatches by message interface/member and replies via
 * the same session-bus connection.
 */
class MusicMprisObject : public QDBusVirtualObject
{
public:
    explicit MusicMprisObject(MusicBackend *backend, QObject *parent = nullptr)
        : QDBusVirtualObject(parent), m_backend(backend) {}

    QString introspect(const QString &) const override { return QString(); }

    bool handleMessage(const QDBusMessage &message, const QDBusConnection &connection) override
    {
        const QString iface = message.interface();
        const QString member = message.member();
        QDBusMessage reply = message.createReply();

        if (iface == QStringLiteral("org.mpris.MediaPlayer2.Player")) {
            if (member == QStringLiteral("PlayPause"))
                m_backend->togglePlayPause();
            else if (member == QStringLiteral("Play"))
                m_backend->play();
            else if (member == QStringLiteral("Pause"))
                m_backend->pause();
            else if (member == QStringLiteral("Stop"))
                m_backend->stop();
            else if (member == QStringLiteral("Next"))
                m_backend->next();
            else if (member == QStringLiteral("Previous"))
                m_backend->previous();
            else if (member == QStringLiteral("Seek")) {
                const qint64 offsetUs = message.arguments().value(0).toLongLong();
                m_backend->seekRelativeMs(offsetUs / 1000);
            } else if (member == QStringLiteral("SetPosition")) {
                const qint64 posUs = message.arguments().value(1).toLongLong();
                m_backend->seekToMs(int(posUs / 1000));
            }
            connection.send(reply);
            return true;
        }

        if (iface == QStringLiteral("org.freedesktop.DBus.Properties")) {
            if (member == QStringLiteral("Get")) {
                const QString piface = message.arguments().value(0).toString();
                const QString prop = message.arguments().value(1).toString();
                const QVariant value = m_backend->mprisProperty(piface, prop);
                reply.setArguments(QVariantList() << QVariant::fromValue(QDBusVariant(value)));
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("GetAll")) {
                const QString piface = message.arguments().value(0).toString();
                const QVariantMap all = m_backend->mprisAllProperties(piface);
                reply.setArguments(QVariantList() << QVariant::fromValue(all));
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("Set")) {
                connection.send(reply);
                return true;
            }
        }

        if (iface == QStringLiteral("org.mpris.MediaPlayer2")) {
            if (member == QStringLiteral("Raise"))
                m_backend->requestShowUi();
            else if (member == QStringLiteral("Quit"))
                m_backend->requestQuit();
            connection.send(reply);
            return true;
        }

        if (iface == QStringLiteral("org.vixen.App")) {
            if (member == QStringLiteral("BackMode")) {
                int mode = 0;
                if (!m_backend->libraryOpen())
                    mode = 2; // full-screen player ignores back
                else if (m_backend->canGoUp())
                    mode = 1; // in-app folder navigation
                // library root (first menu) falls through to system default
                reply.setArguments(QVariantList() << mode);
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("CanGoBack")) {
                const bool canBack = m_backend->libraryOpen() && m_backend->canGoUp();
                reply.setArguments(QVariantList() << canBack);
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("GoBack")) {
                const bool handled = m_backend->libraryOpen() && m_backend->canGoUp();
                reply.setArguments(QVariantList() << handled);
                connection.send(reply);
                if (handled)
                    QTimer::singleShot(0, m_backend, [this]() { m_backend->goBack(); });
                return true;
            }
            if (member == QStringLiteral("CloseApp")) {
                const bool stayAlive = m_backend->requestExit();
                reply.setArguments(QVariantList() << stayAlive);
                connection.send(reply);
                return true;
            }
            if (member == QStringLiteral("PlayFolder")) {
                const QString folder = message.arguments().value(0).toString();
                reply.setArguments(QVariantList() << true);
                connection.send(reply);
                QTimer::singleShot(0, m_backend, [this, folder]() { m_backend->playFolder(folder); });
                return true;
            }
            if (member == QStringLiteral("ShowUi"))
                m_backend->requestShowUi();
            connection.send(reply);
            return true;
        }
        return false;
    }

private:
    MusicBackend *m_backend;
};

bool MusicBackend::isAudioFile(const QFileInfo &fi)
{
    return fi.isFile() && kAudioExtensions.contains(fi.suffix().toLower());
}

QString MusicBackend::cleanTitle(const QString &baseName)
{
    QString title = baseName;
    static const QRegularExpression trackNum(
        QStringLiteral("^\\s*\\d+\\s*[-._)]\\s*(.+)$"));
    const auto m = trackNum.match(title);
    if (m.hasMatch())
        title = m.captured(1);
    title.replace('_', ' ');
    return title.trimmed();
}


static bool looksLikeCp1251Mojibake(const QString &s)
{
    int wordLetters = 0;
    int wordHigh = 0;
    for (const QChar ch : s) {
        if (ch.isLetter()) {
            ++wordLetters;
            const ushort u = ch.unicode();
            if (u >= 0x80 && u <= 0xFF)
                ++wordHigh;
        } else {
            if (wordLetters >= 2 && wordHigh == wordLetters)
                return true;
            wordLetters = 0;
            wordHigh = 0;
        }
    }
    return wordLetters >= 2 && wordHigh == wordLetters;
}

static QString repairCp1251Mojibake(const QString &s)
{
    if (!looksLikeCp1251Mojibake(s))
        return s;
    static const ushort map[128] = {
        0x0402,0x0403,0x201A,0x0453,0x201E,0x2026,0x2020,0x2021,
        0x20AC,0x2030,0x0409,0x2039,0x040A,0x040C,0x040B,0x040F,
        0x0452,0x2018,0x2019,0x201C,0x201D,0x2022,0x2013,0x2014,
        0x0098,0x2122,0x0459,0x203A,0x045A,0x045C,0x045B,0x045F,
        0x00A0,0x040E,0x045E,0x0408,0x00A4,0x0490,0x00A6,0x00A7,
        0x0401,0x00A9,0x0404,0x00AB,0x00AC,0x00AD,0x00AE,0x0407,
        0x00B0,0x00B1,0x0406,0x0456,0x0491,0x00B5,0x00B6,0x00B7,
        0x0451,0x2116,0x0454,0x00BB,0x0458,0x0405,0x0455,0x0457,
        0x0410,0x0411,0x0412,0x0413,0x0414,0x0415,0x0416,0x0417,
        0x0418,0x0419,0x041A,0x041B,0x041C,0x041D,0x041E,0x041F,
        0x0420,0x0421,0x0422,0x0423,0x0424,0x0425,0x0426,0x0427,
        0x0428,0x0429,0x042A,0x042B,0x042C,0x042D,0x042E,0x042F,
        0x0430,0x0431,0x0432,0x0433,0x0434,0x0435,0x0436,0x0437,
        0x0438,0x0439,0x043A,0x043B,0x043C,0x043D,0x043E,0x043F,
        0x0440,0x0441,0x0442,0x0443,0x0444,0x0445,0x0446,0x0447,
        0x0448,0x0449,0x044A,0x044B,0x044C,0x044D,0x044E,0x044F
    };
    QString out;
    out.reserve(s.size());
    int mapped = 0;
    for (const QChar ch : s) {
        const ushort u = ch.unicode();
        if (u < 0x80) {
            out.append(ch);
        } else if (u <= 0xFF) {
            out.append(QChar(map[u - 0x80]));
            ++mapped;
        } else {
            out.append(ch);
        }
    }
    return mapped >= 2 ? out : s;
}

MusicBackend::Track MusicBackend::trackFromFile(const QFileInfo &fi)
{
    Track t;
    t.title = cleanTitle(fi.completeBaseName());
    if (t.title.isEmpty())
        t.title = fi.fileName();
    const QString parentName = fi.dir().dirName();
    const bool genericParent = parentName == QStringLiteral("root") ||
                               parentName == QStringLiteral("Music") ||
                               parentName == QStringLiteral("home") ||
                               parentName.isEmpty();
    t.artist = genericParent ? QStringLiteral("Local files") : parentName;
    t.album = genericParent ? QString() : parentName;
    t.path = fi.absoluteFilePath();

    TagLib::FileRef ref(fi.absoluteFilePath().toLocal8Bit().constData(), false);
    if (!ref.isNull() && ref.tag()) {
        const TagLib::Tag *tag = ref.tag();
        QString taggedTitle = QString::fromUtf8(tag->title().toCString(true)).trimmed();
        taggedTitle = repairCp1251Mojibake(taggedTitle);
        if (!taggedTitle.isEmpty())
            t.title = taggedTitle;
        QString taggedArtist = QString::fromUtf8(tag->artist().toCString(true)).trimmed();
        taggedArtist = repairCp1251Mojibake(taggedArtist);
        if (!taggedArtist.isEmpty())
            t.artist = taggedArtist;
        QString taggedAlbum = QString::fromUtf8(tag->album().toCString(true)).trimmed();
        taggedAlbum = repairCp1251Mojibake(taggedAlbum);
        if (!taggedAlbum.isEmpty())
            t.album = taggedAlbum;
    }
    if (t.album.isEmpty())
        t.album = QStringLiteral("Unknown album");
    return t;
}

QString MusicBackend::findFolderImage(const QString &dirPath)
{
    QDir dir(dirPath);
    if (!dir.exists())
        return QString();
    const QFileInfoList files = dir.entryInfoList(QDir::Files | QDir::Readable, QDir::Name);
    QFileInfo best;
    int bestScore = 999;
    for (const QFileInfo &fi : files) {
        const QString suf = fi.suffix().toLower();
        if (suf != QStringLiteral("jpg") && suf != QStringLiteral("jpeg") &&
            suf != QStringLiteral("png"))
            continue;
        const QString name = fi.fileName().toLower();
        int score = 10;
        if (name == QStringLiteral("cover.jpg") || name == QStringLiteral("cover.jpeg") ||
            name == QStringLiteral("cover.png"))
            score = 0;
        else if (name == QStringLiteral("folder.jpg") || name == QStringLiteral("folder.jpeg") ||
                 name == QStringLiteral("folder.png"))
            score = 1;
        else if (name.startsWith(QStringLiteral("front.")))
            score = 2;
        else if (name.startsWith(QStringLiteral("album.")))
            score = 3;
        else if (name.contains(QStringLiteral("albumart"))) {
            score = name.contains(QStringLiteral("large")) ? 4 : 6;
        } else {
            score = 8;
        }
        if (score < bestScore ||
            (score == bestScore && (!best.exists() || fi.size() > best.size()))) {
            best = fi;
            bestScore = score;
        }
    }
    return best.exists() ? best.absoluteFilePath() : QString();
}

QString MusicBackend::firstAudioFile(const QString &dirPath, int depth)
{
    if (depth > 4)
        return QString();
    QDir dir(dirPath);
    if (!dir.exists())
        return QString();
    const QFileInfoList files = dir.entryInfoList(QDir::Files | QDir::Readable, QDir::Name);
    for (const QFileInfo &fi : files) {
        if (isAudioFile(fi))
            return fi.absoluteFilePath();
    }
    const QFileInfoList dirs = dir.entryInfoList(
        QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
    for (const QFileInfo &fi : dirs) {
        if (fi.fileName().startsWith('.') || fi.fileName() == QStringLiteral("stock-vendor"))
            continue;
        const QString found = firstAudioFile(fi.absoluteFilePath(), depth + 1);
        if (!found.isEmpty())
            return found;
    }
    return QString();
}

QString MusicBackend::extractEmbeddedArt(const QString &filePath)
{
    TagLib::FileRef ref(filePath.toLocal8Bit().constData(), false);
    if (ref.isNull() || !ref.file())
        return QString();
    const TagLib::List<TagLib::VariantMap> pics =
        ref.file()->complexProperties("PICTURE");
    if (pics.isEmpty())
        return QString();

    const TagLib::VariantMap &pic = pics.front();
    bool ok = false;
    const TagLib::ByteVector data = pic.value("data").toByteVector(&ok);
    if (!ok || data.isEmpty())
        return QString();
    const TagLib::String mime = pic.value("mimeType").toString();
    const QString mimeStr = QString::fromUtf8(mime.toCString(true)).toLower();
    const QString ext = mimeStr.contains(QStringLiteral("png")) ? QStringLiteral("png")
                                                                 : QStringLiteral("jpg");

    QFileInfo fi(filePath);
    const QString cacheDir = QDir::homePath() + QStringLiteral("/.cache/vixen-music/art");
    QDir().mkpath(cacheDir);
    const QString key = fi.absoluteFilePath() + QStringLiteral(":") +
                        QString::number(fi.size()) + QStringLiteral(":") +
                        QString::number(fi.lastModified().toMSecsSinceEpoch());
    const QString hash = QString::fromLatin1(
        QCryptographicHash::hash(key.toUtf8(), QCryptographicHash::Md5).toHex());
    const QString outPath = cacheDir + QStringLiteral("/") + hash + QStringLiteral(".") + ext;
    if (!QFile::exists(outPath)) {
        QFile out(outPath);
        if (!out.open(QIODevice::WriteOnly))
            return QString();
        if (out.write(data.data(), data.size()) != qint64(data.size()))
            return QString();
        out.close();
    }
    return QUrl::fromLocalFile(outPath).toString();
}

QString MusicBackend::artUrlForFolder(const QString &dirPath)
{
    const QString canonical = QDir(dirPath).canonicalPath();
    if (canonical.isEmpty())
        return QString();
    const auto it = m_artCache.constFind(canonical);
    if (it != m_artCache.constEnd())
        return it.value();

    QString result;
    const QString folderImage = findFolderImage(canonical);
    if (!folderImage.isEmpty()) {
        result = QUrl::fromLocalFile(folderImage).toString();
    } else {
        const QString first = firstAudioFile(canonical);
        if (!first.isEmpty())
            result = extractEmbeddedArt(first);
    }
    m_artCache.insert(canonical, result);
    return result;
}

QList<MusicBackend::Track> MusicBackend::directTracks(const QString &dirPath)
{
    QList<Track> result;
    QDir dir(dirPath);
    if (!dir.exists())
        return result;

    QFileInfoList files = dir.entryInfoList(QDir::Files | QDir::Readable, QDir::Name);
    for (const QFileInfo &fi : files) {
        if (isAudioFile(fi))
            result.append(trackFromFile(fi));
    }
    std::sort(result.begin(), result.end(), [](const Track &a, const Track &b) {
        return QString::localeAwareCompare(QFileInfo(a.path).fileName(),
                                           QFileInfo(b.path).fileName()) < 0;
    });
    return result;
}

int MusicBackend::countAudio(const QString &dirPath, int depth)
{
    if (depth > 8)
        return 0;
    QDir dir(dirPath);
    if (!dir.exists())
        return 0;
    int count = 0;
    const QFileInfoList files = dir.entryInfoList(QDir::Files | QDir::Readable, QDir::Name);
    for (const QFileInfo &fi : files) {
        if (isAudioFile(fi))
            ++count;
    }
    const QFileInfoList dirs = dir.entryInfoList(
        QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
    for (const QFileInfo &fi : dirs) {
        if (fi.fileName().startsWith('.'))
            continue;
        if (fi.fileName() == QStringLiteral("stock-vendor"))
            continue;
        count += countAudio(fi.absoluteFilePath(), depth + 1);
    }
    return count;
}

bool MusicBackend::containsAudio(const QString &dirPath)
{
    return countAudio(dirPath, 0) > 0;
}

void MusicBackend::findMusicRoots(const QString &base, int depth, QStringList &roots)
{
    if (depth > 4)
        return;
    QDir dir(base);
    if (!dir.exists())
        return;
    const QFileInfoList dirs = dir.entryInfoList(
        QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
    for (const QFileInfo &fi : dirs) {
        if (fi.fileName().startsWith('.'))
            continue;
        if (fi.fileName() == QStringLiteral("stock-vendor"))
            continue;
        const QString abs = fi.absoluteFilePath();
        if (fi.fileName() == QStringLiteral("Music")) {
            if (containsAudio(abs)) {
                const QString canonical = QDir(abs).canonicalPath();
                if (!roots.contains(canonical))
                    roots.append(canonical);
            }
            continue;
        }
        findMusicRoots(abs, depth + 1, roots);
    }
}

QString MusicBackend::rootDisplayName(const QString &path)
{
    QFileInfo fi(path);
    const QString parent = fi.dir().dirName();
    if (!parent.isEmpty() && parent != QStringLiteral("root") &&
        parent != QStringLiteral("media") && parent != QStringLiteral("run"))
        return QStringLiteral("Music (%1)").arg(parent);
    return QStringLiteral("Music");
}

void MusicBackend::collectRoots()
{
    m_roots.clear();
    // Optional explicit root list (colon-separated). Used by host/AppImage runs
    // so they do not scan embedded mount trees such as /mnt or /run/media.
    const QString envDirs = qEnvironmentVariable("VIXEN_MUSIC_DIRS");
    if (!envDirs.isEmpty()) {
        const QStringList parts = envDirs.split(QLatin1Char(':'), Qt::SkipEmptyParts);
        for (const QString &p : parts) {
            QDir d(p);
            if (!d.exists())
                continue;
            const QString canonical = d.canonicalPath();
            if (!canonical.isEmpty() && !m_roots.contains(canonical))
                m_roots.append(canonical);
        }
        return;
    }
    const QString internalMusic = QDir::homePath() + QStringLiteral("/Music");
    if (QDir(internalMusic).exists() && containsAudio(internalMusic))
        m_roots.append(QDir(internalMusic).canonicalPath());

    QStringList discovered;
    findMusicRoots(QStringLiteral("/home"), 0, discovered);
    findMusicRoots(QStringLiteral("/run/media"), 0, discovered);
    findMusicRoots(QStringLiteral("/media"), 0, discovered);
    findMusicRoots(QStringLiteral("/mnt"), 0, discovered);
    for (const QString &r : discovered) {
        if (!m_roots.contains(r))
            m_roots.append(r);
    }
}

int MusicBackend::audioCountFor(const QString &dirPath)
{
    const QString canonical = QDir(dirPath).canonicalPath();
    const QString key = canonical.isEmpty() ? dirPath : canonical;
    const auto it = m_audioCountCache.constFind(key);
    if (it != m_audioCountCache.constEnd())
        return it.value();
    const int count = countAudio(dirPath);
    m_audioCountCache.insert(key, count);
    return count;
}

MusicBackend::MusicBackend(QObject *parent)
    : QObject(parent)
{
    gst_init(nullptr, nullptr);

    m_playbin = gst_element_factory_make("playbin", "vixen-music-playbin");
    if (m_playbin) {
        GstElement *sink = gst_element_factory_make("pipewiresink", nullptr);
        if (!sink)
            sink = gst_element_factory_make("autoaudiosink", nullptr);
        if (sink)
            g_object_set(G_OBJECT(m_playbin), "audio-sink", sink, nullptr);
        guint flags = 0x2; // GST_PLAY_FLAG_AUDIO
        g_object_set(G_OBJECT(m_playbin), "flags", flags, nullptr);
        m_bus = gst_element_get_bus(m_playbin);
    } else {
        m_errorString = QStringLiteral("GStreamer playbin not available");
    }

    m_settings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-music"), this);
    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString themeDir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(themeDir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(themeDir);
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, &MusicBackend::loadTheme);
    loadTheme();
    m_killOnExit = m_settings->value(QStringLiteral("killOnExit"), false).toBool();
    m_shuffleEnabled = m_settings->value(QStringLiteral("shuffleEnabled"), false).toBool();
    m_loopMode = qBound(0, m_settings->value(QStringLiteral("loopMode"), 0).toInt(), 2);

    m_mpris = new MusicMprisObject(this, this);
    m_control = new MusicMprisObject(this, this);
    QDBusConnection bus = QDBusConnection::sessionBus();
    if (bus.isConnected()) {
        bus.registerService(QStringLiteral("org.mpris.MediaPlayer2.vixen"));
        bus.registerService(QStringLiteral("org.vixen.App.music"));
        bus.registerVirtualObject(QStringLiteral("/org/mpris/MediaPlayer2"),
                                  m_mpris, QDBusConnection::SingleNode);
        bus.registerVirtualObject(QStringLiteral("/org/vixen/App"),
                                  m_control, QDBusConnection::SingleNode);
    }

    connect(&m_timer, &QTimer::timeout, this, &MusicBackend::poll);
    m_timer.start(200);

    rescan();
}

MusicBackend::~MusicBackend()
{
    if (m_mpris) {
        QDBusConnection bus = QDBusConnection::sessionBus();
        if (bus.isConnected()) {
            bus.unregisterObject(QStringLiteral("/org/mpris/MediaPlayer2"));
            bus.unregisterObject(QStringLiteral("/org/vixen/App"));
            bus.unregisterService(QStringLiteral("org.vixen.App.music"));
            bus.unregisterService(QStringLiteral("org.mpris.MediaPlayer2.vixen"));
        }
    }
    if (m_playbin)
        gst_element_set_state(m_playbin, GST_STATE_NULL);
    if (m_bus)
        gst_object_unref(m_bus);
    if (m_playbin)
        gst_object_unref(m_playbin);
}

QString MusicBackend::currentPath() const
{
    if (m_currentIndex < 0 || m_currentIndex >= m_tracks.size())
        return QString();
    return m_tracks.at(m_currentIndex).path;
}

void MusicBackend::refreshFolder()
{
    m_folderItems.clear();

    if (m_currentFolder.isEmpty() && m_roots.size() > 1) {
        m_currentFolderTitle = QStringLiteral("Library");
        for (const QString &root : m_roots) {
            const int count = audioCountFor(root);
            QVariantMap item;
            item.insert(QStringLiteral("type"), QStringLiteral("folder"));
            item.insert(QStringLiteral("title"), rootDisplayName(root));
            item.insert(QStringLiteral("path"), root);
            item.insert(QStringLiteral("count"), count);
            item.insert(QStringLiteral("subtitle"),
                        count == 1 ? QStringLiteral("1 track")
                                   : QStringLiteral("%1 tracks").arg(count));
            item.insert(QStringLiteral("artUrl"), artUrlForFolder(root));
            m_folderItems.append(item);
        }
        emit folderChanged();
        return;
    }

    QString dirPath;
    if (m_currentFolder.isEmpty()) {
        if (!m_roots.isEmpty())
            dirPath = m_roots.first();
        m_currentFolderTitle = QStringLiteral("Library");
    } else {
        dirPath = m_currentFolder;
        m_currentFolderTitle = QDir(dirPath).dirName();
    }

    if (!dirPath.isEmpty()) {
        QDir dir(dirPath);
        QFileInfoList dirs = dir.entryInfoList(
            QDir::Dirs | QDir::NoDotAndDotDot | QDir::NoSymLinks, QDir::Name);
        QList<QFileInfo> folderInfos;
        for (const QFileInfo &fi : dirs) {
            if (fi.fileName().startsWith('.'))
                continue;
            if (fi.fileName() == QStringLiteral("stock-vendor"))
                continue;
            if (audioCountFor(fi.absoluteFilePath()) > 0)
                folderInfos.append(fi);
        }
        std::sort(folderInfos.begin(), folderInfos.end(),
                  [](const QFileInfo &a, const QFileInfo &b) {
                      return QString::localeAwareCompare(a.fileName(), b.fileName()) < 0;
                  });
        for (const QFileInfo &fi : folderInfos) {
            const int count = audioCountFor(fi.absoluteFilePath());
            QVariantMap item;
            item.insert(QStringLiteral("type"), QStringLiteral("folder"));
            item.insert(QStringLiteral("title"), fi.fileName());
            item.insert(QStringLiteral("path"), fi.absoluteFilePath());
            item.insert(QStringLiteral("count"), count);
            item.insert(QStringLiteral("subtitle"),
                        count == 1 ? QStringLiteral("1 track")
                                   : QStringLiteral("%1 tracks").arg(count));
            item.insert(QStringLiteral("artUrl"), artUrlForFolder(fi.absoluteFilePath()));
            m_folderItems.append(item);
        }

        const QString folderArt = artUrlForFolder(dirPath);
        const QList<Track> tracks = directTracks(dirPath);
        for (const Track &t : tracks) {
            QVariantMap item;
            item.insert(QStringLiteral("type"), QStringLiteral("track"));
            item.insert(QStringLiteral("title"), t.title);
            item.insert(QStringLiteral("artist"), t.artist);
            item.insert(QStringLiteral("path"), t.path);
            item.insert(QStringLiteral("artUrl"), folderArt);
            m_folderItems.append(item);
        }
    }

    emit folderChanged();
}

void MusicBackend::rescan()
{
    m_audioCountCache.clear();
    collectRoots();
    if (!m_currentFolder.isEmpty() && !QDir(m_currentFolder).exists())
        m_currentFolder.clear();
    refreshFolder();

    if (m_currentIndex >= m_tracks.size()) {
        m_currentIndex = -1;
        m_currentTitle.clear();
        m_currentArtist.clear();
        m_currentAlbum.clear();
        m_currentArtUrl.clear();
        emit trackChanged();
    }
}

void MusicBackend::openFolder(const QString &path)
{
    if (!QDir(path).exists())
        return;
    m_currentFolder = QDir(path).canonicalPath();
    refreshFolder();
}

void MusicBackend::playFolder(const QString &path)
{
    QDir dir(path);
    if (!dir.exists())
        return;
    const QString canonical = dir.canonicalPath();
    if (canonical.isEmpty())
        return;
    m_currentFolder = canonical;
    const QList<Track> queue = directTracks(canonical);
    if (!queue.isEmpty()) {
        m_tracks = queue;
        m_shuffleHistory.clear();
        m_libraryOpen = false;
        emit libraryChanged();
        refreshFolder();
        startTrack(0, 1);
    } else {
        m_libraryOpen = true;
        emit libraryChanged();
        refreshFolder();
    }
    requestShowUi();
}

void MusicBackend::goUp()
{
    if (m_currentFolder.isEmpty())
        return;

    const QString canonicalCur = QDir(m_currentFolder).canonicalPath();
    if (m_roots.size() > 1 && m_roots.contains(canonicalCur)) {
        m_currentFolder.clear();
        refreshFolder();
        return;
    }

    QDir dir(m_currentFolder);
    if (!dir.cdUp()) {
        m_currentFolder.clear();
        refreshFolder();
        return;
    }
    QString parent = dir.canonicalPath();

    if (m_roots.size() == 1) {
        const QString root = m_roots.first();
        if (canonicalCur == root || parent == root) {
            m_currentFolder.clear();
        } else {
            m_currentFolder = parent;
        }
    } else {
        m_currentFolder = parent;
    }
    refreshFolder();
}

void MusicBackend::playTrack(const QString &path)
{
    QFileInfo fi(path);
    if (!fi.exists())
        return;
    setLibraryOpen(false);

    const QString dirPath = fi.absolutePath();
    QList<Track> queue = directTracks(dirPath);
    int queueIndex = -1;
    const QString absPath = fi.absoluteFilePath();
    for (int i = 0; i < queue.size(); ++i) {
        if (queue.at(i).path == absPath) {
            queueIndex = i;
            break;
        }
    }
    if (queueIndex < 0) {
        queue.append(trackFromFile(fi));
        queueIndex = queue.size() - 1;
    }
    int oldQueueIndex = -1;
    const QString oldPath = currentPath();
    if (!oldPath.isEmpty()) {
        for (int i = 0; i < queue.size(); ++i) {
            if (queue.at(i).path == oldPath) {
                oldQueueIndex = i;
                break;
            }
        }
    }
    int direction = 1;
    if (m_currentIndex >= 0 && oldQueueIndex >= 0 && queueIndex < oldQueueIndex)
        direction = -1;
    m_tracks = queue;
    m_shuffleHistory.clear();
    startTrack(queueIndex, direction);
}

void MusicBackend::playIndex(int index)
{
    startTrack(index, 1);
}

/*
 * Begin a queue entry: reset playbin, update metadata/art, emit trackChanged
 * with direction (+1/-1 for flick animation, 0 for loop-one restart), set URI
 * and start PLAYING. Polling timer updates position/duration/state.
 */
void MusicBackend::startTrack(int index, int direction)
{
    if (index < 0 || index >= m_tracks.size() || !m_playbin)
        return;

    gst_element_set_state(m_playbin, GST_STATE_NULL);

    m_trackChangeDirection = direction;
    m_currentIndex = index;
    m_currentTitle = m_tracks.at(index).title;
    m_currentArtist = m_tracks.at(index).artist;
    m_currentAlbum = m_tracks.at(index).album;
    m_currentArtUrl = artUrlForFolder(QFileInfo(m_tracks.at(index).path).absolutePath());
    m_positionMs = 0;
    m_durationMs = 0;
    m_playing = false;
    m_gstState = GST_STATE_NULL;
    m_errorString.clear();

    emit trackChanged();
    emit positionChanged();
    emit durationChanged();
    emit playingChanged();
    emit errorChanged();

    const QString uri = QUrl::fromLocalFile(m_tracks.at(index).path).toString();
    const QByteArray uriBytes = uri.toUtf8();
    g_object_set(G_OBJECT(m_playbin), "uri", uriBytes.constData(), nullptr);
    gst_element_set_state(m_playbin, GST_STATE_PLAYING);
    updateState(true);
}

void MusicBackend::updateState(bool force)
{
    if (!m_playbin)
        return;
    GstState st = GST_STATE_NULL;
    gst_element_get_state(m_playbin, &st, nullptr, 0);
    m_gstState = st;
    const bool nowPlaying = (st == GST_STATE_PLAYING);
    if (force || nowPlaying != m_playing) {
        m_playing = nowPlaying;
        emit playingChanged();
    }
}

void MusicBackend::togglePlayPause()
{
    GstState st = GST_STATE_NULL;
    if (m_playbin)
        gst_element_get_state(m_playbin, &st, nullptr, 0);
    if (st == GST_STATE_PLAYING)
        pause();
    else
        play();
}

void MusicBackend::play()
{
    if (!m_playbin)
        return;
    GstState st = GST_STATE_NULL;
    gst_element_get_state(m_playbin, &st, nullptr, 0);
    if (st == GST_STATE_PAUSED) {
        gst_element_set_state(m_playbin, GST_STATE_PLAYING);
        m_playing = true;
        emit playingChanged();
    } else if (st == GST_STATE_NULL || st == GST_STATE_READY) {
        if (m_tracks.isEmpty())
            return;
        int idx = m_currentIndex;
        if (idx < 0)
            idx = 0;
        startTrack(idx, 1);
    }
}

void MusicBackend::pause()
{
    if (!m_playbin)
        return;
    gst_element_set_state(m_playbin, GST_STATE_PAUSED);
    m_playing = false;
    m_gstState = GST_STATE_PAUSED;
    emit playingChanged();
}

void MusicBackend::stop()
{
    if (!m_playbin)
        return;
    gst_element_set_state(m_playbin, GST_STATE_NULL);
    m_playing = false;
    m_gstState = GST_STATE_NULL;
    m_positionMs = 0;
    m_durationMs = 0;
    emit playingChanged();
    emit positionChanged();
    emit durationChanged();
}

// Queue navigation: shuffle picks a random different track and tracks history;
// regular next/previous wrap; EOS honours loopMode (one/all/off).
void MusicBackend::next()
{
    if (m_tracks.isEmpty())
        return;
    int idx = m_currentIndex;
    if (m_shuffleEnabled && m_tracks.size() > 1) {
        if (idx >= 0)
            m_shuffleHistory.append(idx);
        int nextIdx = idx;
        while (nextIdx == idx)
            nextIdx = QRandomGenerator::global()->bounded(m_tracks.size());
        startTrack(nextIdx, 1);
        return;
    }
    if (idx < 0)
        idx = 0;
    else
        idx = (idx + 1) % m_tracks.size();
    if (!m_shuffleEnabled && idx == 0 && m_currentIndex >= 0)
        m_shuffleHistory.clear();
    startTrack(idx, 1);
}

void MusicBackend::previous()
{
    if (m_tracks.isEmpty())
        return;
    int idx = m_currentIndex;
    if (m_shuffleEnabled && !m_shuffleHistory.isEmpty()) {
        idx = m_shuffleHistory.takeLast();
        if (idx >= 0 && idx < m_tracks.size()) {
            startTrack(idx, -1);
            return;
        }
    } else if (m_shuffleEnabled && m_tracks.size() > 1) {
        int prevIdx = idx;
        while (prevIdx == idx)
            prevIdx = QRandomGenerator::global()->bounded(m_tracks.size());
        startTrack(prevIdx, -1);
        return;
    }
    if (idx < 0)
        idx = 0;
    else
        idx = (idx - 1 + m_tracks.size()) % m_tracks.size();
    startTrack(idx, -1);
}

void MusicBackend::seekToMs(int ms)
{
    if (!m_playbin)
        return;
    if (m_durationMs > 0)
        ms = qBound(0, ms, m_durationMs);
    const qint64 ns = qint64(ms) * GST_MSECOND;
    if (gst_element_seek_simple(m_playbin, GST_FORMAT_TIME,
                                GstSeekFlags(GST_SEEK_FLAG_FLUSH | GST_SEEK_FLAG_KEY_UNIT),
                                ns)) {
        m_positionMs = ms;
        emit positionChanged();
    }
}

void MusicBackend::seekRelativeMs(qint64 deltaMs)
{
    seekToMs(m_positionMs + int(deltaMs));
}

QString MusicBackend::formatTime(int ms) const
{
    if (ms < 0)
        ms = 0;
    const int totalSec = ms / 1000;
    return QStringLiteral("%1:%2")
        .arg(totalSec / 60)
        .arg(totalSec % 60, 2, 10, QLatin1Char('0'));
}

void MusicBackend::poll()
{
    if (!m_playbin || !m_bus)
        return;

    bool eos = false;
    GstMessage *msg = nullptr;
    while ((msg = gst_bus_pop_filtered(m_bus, GST_MESSAGE_ANY)) != nullptr) {
        switch (GST_MESSAGE_TYPE(msg)) {
        case GST_MESSAGE_EOS:
            eos = true;
            break;
        case GST_MESSAGE_ERROR: {
            GError *err = nullptr;
            gchar *debug = nullptr;
            gst_message_parse_error(msg, &err, &debug);
            const QString text = err ? QString::fromUtf8(err->message) : QStringLiteral("Playback error");
            if (text != m_errorString) {
                m_errorString = text;
                emit errorChanged();
            }
            if (err)
                g_error_free(err);
            g_free(debug);
            gst_element_set_state(m_playbin, GST_STATE_NULL);
            break;
        }
        default:
            break;
        }
        gst_message_unref(msg);
    }

    updateState();

    if (m_gstState == GST_STATE_PLAYING || m_gstState == GST_STATE_PAUSED) {
        gint64 dur = 0;
        if (gst_element_query_duration(m_playbin, GST_FORMAT_TIME, &dur) && dur > 0) {
            const int d = int(dur / GST_MSECOND);
            if (d != m_durationMs) {
                m_durationMs = d;
                emit durationChanged();
            }
        }
        gint64 pos = 0;
        if (gst_element_query_position(m_playbin, GST_FORMAT_TIME, &pos) && pos >= 0) {
            const int p = int(pos / GST_MSECOND);
            if (p != m_positionMs) {
                m_positionMs = p;
                emit positionChanged();
            }
        }
    }

    if (eos) {
        if (m_loopMode == 2 && m_currentIndex >= 0 && m_currentIndex < m_tracks.size()) {
            startTrack(m_currentIndex, 0);
        } else if (m_shuffleEnabled && m_tracks.size() > 1) {
            next();
        } else if (m_currentIndex + 1 < m_tracks.size()) {
            next();
        } else if (m_loopMode == 1 && m_tracks.size() > 0) {
            next();
        } else {
            stop();
        }
    }
}


void MusicBackend::loadTheme()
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

void MusicBackend::setKillOnExit(bool value)
{
    if (value == m_killOnExit)
        return;
    m_killOnExit = value;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("killOnExit"), value);
        m_settings->sync();
    }
    emit killOnExitChanged();
}

void MusicBackend::setLibraryOpen(bool value)
{
    if (value == m_libraryOpen)
        return;
    m_libraryOpen = value;
    emit libraryChanged();
}

// BackMode/GoBack policy: full-screen player ignores back (handled in
// MusicMprisObject), folder menus navigate up, library root returns false so
// the shell performs its standard exit-to-home animation.
bool MusicBackend::goBack()
{
    if (!m_libraryOpen || !canGoUp())
        return false;
    goUp();
    return true;
}

void MusicBackend::setShuffleEnabled(bool value)
{
    if (value == m_shuffleEnabled)
        return;
    m_shuffleEnabled = value;
    if (!m_shuffleEnabled)
        m_shuffleHistory.clear();
    if (m_settings) {
        m_settings->setValue(QStringLiteral("shuffleEnabled"), value);
        m_settings->sync();
    }
    emit shuffleChanged();
}

void MusicBackend::toggleShuffle()
{
    setShuffleEnabled(!m_shuffleEnabled);
}

void MusicBackend::setLoopMode(int mode)
{
    mode = qBound(0, mode, 2);
    if (mode == m_loopMode)
        return;
    m_loopMode = mode;
    if (m_settings) {
        m_settings->setValue(QStringLiteral("loopMode"), mode);
        m_settings->sync();
    }
    emit loopModeChanged();
}

void MusicBackend::cycleLoop()
{
    setLoopMode((m_loopMode + 1) % 3);
}

void MusicBackend::requestShowUi()
{
    emit showUiRequested();
}

bool MusicBackend::requestExit()
{
    if (m_killOnExit) {
        requestQuit();
        return false;
    }
    emit hideUiRequested();
    return true;
}

void MusicBackend::requestQuit()
{
    emit quitRequested();
    QTimer::singleShot(0, qApp, &QCoreApplication::quit);
}

QString MusicBackend::playbackStatus() const
{
    if (m_gstState == GST_STATE_PLAYING)
        return QStringLiteral("Playing");
    if (m_gstState == GST_STATE_PAUSED)
        return QStringLiteral("Paused");
    return QStringLiteral("Stopped");
}

QVariantMap MusicBackend::mprisMetadata() const
{
    QVariantMap m;
    if (m_currentIndex >= 0 && m_currentIndex < m_tracks.size()) {
        m.insert(QStringLiteral("mpris:trackid"),
                 QVariant::fromValue(QDBusObjectPath(QStringLiteral("/org/vixen/Music/track/%1").arg(m_currentIndex))));
        m.insert(QStringLiteral("mpris:length"), qint64(m_durationMs) * 1000);
        m.insert(QStringLiteral("xesam:title"), m_currentTitle);
        m.insert(QStringLiteral("xesam:album"), m_currentAlbum);
        m.insert(QStringLiteral("xesam:artist"), QStringList() << m_currentArtist);
        m.insert(QStringLiteral("xesam:url"), QUrl::fromLocalFile(m_tracks.at(m_currentIndex).path).toString());
    } else {
        m.insert(QStringLiteral("mpris:trackid"),
                 QVariant::fromValue(QDBusObjectPath(QStringLiteral("/org/vixen/Music/track/none"))));
    }
    return m;
}

QVariant MusicBackend::mprisProperty(const QString &iface, const QString &name) const
{
    if (iface == QStringLiteral("org.mpris.MediaPlayer2.Player")) {
        if (name == QStringLiteral("PlaybackStatus")) return playbackStatus();
        if (name == QStringLiteral("Metadata")) return mprisMetadata();
        if (name == QStringLiteral("Position")) return qint64(m_positionMs) * 1000;
        if (name == QStringLiteral("CanPlay")) return true;
        if (name == QStringLiteral("CanPause")) return true;
        if (name == QStringLiteral("CanSeek")) return true;
        if (name == QStringLiteral("CanControl")) return true;
        if (name == QStringLiteral("CanGoNext")) return m_tracks.size() > 1;
        if (name == QStringLiteral("CanGoPrevious")) return m_tracks.size() > 1;
        if (name == QStringLiteral("Volume")) return 1.0;
        if (name == QStringLiteral("Rate") || name == QStringLiteral("MinimumRate") || name == QStringLiteral("MaximumRate"))
            return 1.0;
    } else if (iface == QStringLiteral("org.mpris.MediaPlayer2")) {
        if (name == QStringLiteral("Identity")) return QStringLiteral("Vixen Music");
        if (name == QStringLiteral("DesktopEntry")) return QStringLiteral("vixen-music");
        if (name == QStringLiteral("CanQuit")) return true;
        if (name == QStringLiteral("CanRaise")) return true;
        if (name == QStringLiteral("HasTrackList")) return false;
        if (name == QStringLiteral("CanSetFullscreen")) return false;
        if (name == QStringLiteral("SupportedUriSchemes")) return QStringList() << QStringLiteral("file");
        if (name == QStringLiteral("SupportedMimeTypes"))
            return QStringList() << QStringLiteral("audio/mpeg") << QStringLiteral("audio/flac")
                                 << QStringLiteral("audio/ogg") << QStringLiteral("audio/wav");
    }
    return QVariant();
}

QVariantMap MusicBackend::mprisAllProperties(const QString &iface) const
{
    QVariantMap m;
    if (iface == QStringLiteral("org.mpris.MediaPlayer2.Player")) {
        const QStringList keys = {
            QStringLiteral("PlaybackStatus"), QStringLiteral("Metadata"), QStringLiteral("Position"),
            QStringLiteral("CanPlay"), QStringLiteral("CanPause"), QStringLiteral("CanSeek"),
            QStringLiteral("CanControl"), QStringLiteral("CanGoNext"), QStringLiteral("CanGoPrevious"),
            QStringLiteral("Volume"), QStringLiteral("Rate")
        };
        for (const QString &k : keys)
            m.insert(k, mprisProperty(iface, k));
    } else if (iface == QStringLiteral("org.mpris.MediaPlayer2")) {
        const QStringList keys = {
            QStringLiteral("Identity"), QStringLiteral("DesktopEntry"), QStringLiteral("CanQuit"),
            QStringLiteral("CanRaise"), QStringLiteral("HasTrackList"), QStringLiteral("CanSetFullscreen"),
            QStringLiteral("SupportedUriSchemes"), QStringLiteral("SupportedMimeTypes")
        };
        for (const QString &k : keys)
            m.insert(k, mprisProperty(iface, k));
    }
    return m;
}
