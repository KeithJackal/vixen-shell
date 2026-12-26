/* SPDX-License-Identifier: MIT */
#include "terminalbackend.h"

#include <QDBusConnection>
#include <QDir>
#include <QFileInfo>
#include <QFileSystemWatcher>
#include <QSettings>
#include <QSocketNotifier>
#include <QStringConverter>

#include <algorithm>
#include <cerrno>
#include <csignal>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

namespace {
constexpr int kMaxScrollback = 1000;

void setEnv(const char *key, const char *value)
{
    ::setenv(key, value, 1);
}
}

TerminalBackend::TerminalBackend(QObject *parent)
    : QObject(parent)
{
    m_decoder = new QStringDecoder(QStringDecoder::Utf8);

    m_themeSettings = new QSettings(QStringLiteral("Vixen"), QStringLiteral("vixen-settings"), this);
    const QString themeDir = QFileInfo(m_themeSettings->fileName()).absolutePath();
    QDir().mkpath(themeDir);
    m_themeWatcher = new QFileSystemWatcher(this);
    m_themeWatcher->addPath(themeDir);
    connect(m_themeWatcher, &QFileSystemWatcher::directoryChanged,
            this, &TerminalBackend::loadTheme);
    loadTheme();

    resetBuffer(m_primary, true);
    resetBuffer(m_alt, true);
    spawnShell();
}

TerminalBackend::~TerminalBackend()
{
    if (m_notifier) {
        m_notifier->setEnabled(false);
        delete m_notifier;
        m_notifier = nullptr;
    }
    if (m_masterFd >= 0) {
        ::close(m_masterFd);
        m_masterFd = -1;
    }
    if (m_childPid > 0) {
        ::kill(pid_t(m_childPid), SIGHUP);
        int status = 0;
        ::waitpid(pid_t(m_childPid), &status, WNOHANG);
        m_childPid = -1;
    }
    delete m_decoder;
    m_decoder = nullptr;
}

void TerminalBackend::loadTheme()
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

bool TerminalBackend::spawnShell()
{
    int master = ::posix_openpt(O_RDWR | O_NOCTTY);
    if (master < 0)
        return false;
    if (::grantpt(master) != 0 || ::unlockpt(master) != 0) {
        ::close(master);
        return false;
    }
    const char *slaveName = ::ptsname(master);
    if (!slaveName) {
        ::close(master);
        return false;
    }
    QString slavePath = QString::fromLocal8Bit(slaveName);

    pid_t pid = ::fork();
    if (pid < 0) {
        ::close(master);
        return false;
    }
    if (pid == 0) {
        ::setsid();
        int slave = ::open(slavePath.toLocal8Bit().constData(), O_RDWR);
        if (slave < 0)
            _exit(127);
        ::ioctl(slave, TIOCSCTTY, 0);
        ::dup2(slave, STDIN_FILENO);
        ::dup2(slave, STDOUT_FILENO);
        ::dup2(slave, STDERR_FILENO);
        if (slave > STDERR_FILENO)
            ::close(slave);
        ::close(master);
        ::prctl(PR_SET_PDEATHSIG, SIGHUP);
        const QByteArray home = QDir::homePath().toLocal8Bit();
        ::chdir(home.constData());
        setEnv("TERM", "xterm-256color");
        setEnv("COLORTERM", "truecolor");
        setEnv("TERM_PROGRAM", "VixenTerminal");
        setEnv("LANG", "C.UTF-8");
        setEnv("LC_ALL", "C.UTF-8");
        setEnv("HOME", QDir::homePath().toLocal8Bit().constData());
        setEnv("USER", "root");
        setEnv("LOGNAME", "root");
        setEnv("SHELL", "/bin/bash");
        setEnv("PS1", "\\u@vixen:\\w\\$ ");
        setEnv("PS2", "> ");
        ::execl("/bin/bash", "bash", "--noprofile", "--norc", "-i", (char *)nullptr);
        _exit(127);
    }

    m_childPid = pid;
    m_masterFd = master;

    struct winsize ws;
    std::memset(&ws, 0, sizeof(ws));
    ws.ws_row = ushort(m_rows);
    ws.ws_col = ushort(m_cols);
    ::ioctl(master, TIOCSWINSZ, &ws);

    int flags = ::fcntl(master, F_GETFL, 0);
    if (flags >= 0)
        ::fcntl(master, F_SETFL, flags | O_NONBLOCK);

    m_notifier = new QSocketNotifier(master, QSocketNotifier::Read, this);
    connect(m_notifier, &QSocketNotifier::activated,
            this, &TerminalBackend::handleReadable);
    m_running = true;
    emit runningChanged();
    return true;
}

TerminalBackend::ScreenBuffer &TerminalBackend::active()
{
    return m_altActive ? m_alt : m_primary;
}

const TerminalBackend::ScreenBuffer &TerminalBackend::active() const
{
    return m_altActive ? m_alt : m_primary;
}

int TerminalBackend::scrollbackLines() const
{
    return m_altActive ? 0 : m_scrollback.size();
}

bool TerminalBackend::cursorVisible() const
{
    return active().cursorVisible;
}

int TerminalBackend::cursorRow() const
{
    return active().row;
}

int TerminalBackend::cursorCol() const
{
    return active().col;
}

void TerminalBackend::blankLine(QVector<TerminalCell> &line, const ScreenBuffer &s) const
{
    line.resize(m_cols);
    TerminalCell blank;
    blank.ch = ' ';
    blank.fg = kTermDefaultFg;
    blank.bg = s.bg;
    blank.attrs = 0;
    std::fill(line.begin(), line.end(), blank);
}

void TerminalBackend::resetBuffer(ScreenBuffer &s, bool clearToDefault)
{
    if (clearToDefault) {
        s.fg = kTermDefaultFg;
        s.bg = kTermDefaultBg;
        s.attrs = 0;
        s.savedFg = kTermDefaultFg;
        s.savedBg = kTermDefaultBg;
        s.savedAttrs = 0;
        s.savedCol = 0;
        s.savedRow = 0;
        s.cursorVisible = true;
    }
    s.lines.clear();
    s.lines.reserve(m_rows);
    for (int r = 0; r < m_rows; ++r) {
        QVector<TerminalCell> line;
        blankLine(line, s);
        s.lines.append(line);
    }
    s.col = 0;
    s.row = 0;
    s.scrollTop = 0;
    s.scrollBottom = m_rows - 1;
    s.wrapPending = false;
}

void TerminalBackend::clampCursor(ScreenBuffer &s)
{
    s.row = qBound(0, s.row, m_rows - 1);
    s.col = qBound(0, s.col, m_cols - 1);
}

QVector<TerminalCell> TerminalBackend::lineAt(int viewRow, int scrollOffset) const
{
    QVector<TerminalCell> line;
    if (viewRow < 0 || viewRow >= m_rows)
        return line;
    const ScreenBuffer &s = active();
    if (m_altActive || scrollOffset <= 0) {
        if (viewRow < s.lines.size())
            return s.lines[viewRow];
        blankLine(line, s);
        return line;
    }
    const int offset = qBound(0, scrollOffset, m_scrollback.size());
    int idx = m_scrollback.size() - offset + viewRow;
    if (idx >= 0 && idx < m_scrollback.size())
        return m_scrollback[idx];
    int screenRow = idx - m_scrollback.size();
    if (screenRow >= 0 && screenRow < s.lines.size())
        return s.lines[screenRow];
    blankLine(line, s);
    return line;
}

void TerminalBackend::setSize(int cols, int rows)
{
    cols = qBound(20, cols, 240);
    rows = qBound(5, rows, 120);
    if (cols == m_cols && rows == m_rows)
        return;

    const int oldCols = m_cols;
    const int oldRows = m_rows;
    m_cols = cols;
    m_rows = rows;

    auto resizeBuffer = [&](ScreenBuffer &s, bool primary) {
        QVector<QVector<TerminalCell>> newLines;
        newLines.reserve(rows);
        int dropTop = qMax(0, oldRows - rows);
        int copyRows = qMin(rows, oldRows);
        int dstStart = (oldRows > rows) ? 0 : 0;
        if (dropTop > 0 && primary && !m_altActive) {
            for (int r = 0; r < dropTop; ++r)
                m_scrollback.append(s.lines.value(r));
        }
        for (int r = 0; r < rows; ++r) {
            QVector<TerminalCell> line(cols);
            TerminalCell blank;
            blank.ch = ' ';
            blank.fg = kTermDefaultFg;
            blank.bg = s.bg;
            std::fill(line.begin(), line.end(), blank);
            if (r >= dstStart && r < dstStart + copyRows) {
                const int srcRow = r + dropTop;
                const QVector<TerminalCell> &src = s.lines[srcRow];
                const int n = qMin(cols, int(src.size()));
                for (int c = 0; c < n; ++c)
                    line[c] = src[c];
            }
            newLines.append(line);
        }
        s.lines = newLines;
        if (oldRows > rows && s.row >= dropTop)
            s.row -= dropTop;
        else if (s.row >= rows)
            s.row = rows - 1;
        if (s.col >= cols)
            s.col = cols - 1;
        s.row = qBound(0, s.row, rows - 1);
        s.col = qBound(0, s.col, cols - 1);
        s.scrollTop = 0;
        s.scrollBottom = rows - 1;
        s.wrapPending = false;
        s.savedRow = qBound(0, s.savedRow, rows - 1);
        s.savedCol = qBound(0, s.savedCol, cols - 1);
        static_cast<void>(primary);
    };
    resizeBuffer(m_primary, true);
    resizeBuffer(m_alt, false);

    if (m_scrollback.size() > kMaxScrollback)
        m_scrollback.remove(0, m_scrollback.size() - kMaxScrollback);

    if (m_masterFd >= 0) {
        struct winsize ws;
        std::memset(&ws, 0, sizeof(ws));
        ws.ws_row = ushort(m_rows);
        ws.ws_col = ushort(m_cols);
        ::ioctl(m_masterFd, TIOCSWINSZ, &ws);
    }
    m_dirty = true;
    emit sizeChanged();
    emitScreenChanged();
}

uint32_t TerminalBackend::paletteColor(int index)
{
    static const uint32_t base[16] = {
        0xff000000, 0xffcd3131, 0xff0dbc79, 0xffe5e510,
        0xff2472c8, 0xffbc3fbc, 0xff11a8cd, 0xffe5e5e5,
        0xff666666, 0xfff14c4c, 0xff23d18b, 0xfff5f543,
        0xff3b8eea, 0xffd670d6, 0xff29b8db, 0xffffffff,
    };
    index = qBound(0, index, 255);
    if (index < 16)
        return base[index];
    if (index < 232) {
        static const int levels[6] = {0, 95, 135, 175, 215, 255};
        const int v = index - 16;
        const int r = levels[v / 36];
        const int g = levels[(v / 6) % 6];
        const int b = levels[v % 6];
        return 0xff000000u | (uint32_t(r) << 16) | (uint32_t(g) << 8) | uint32_t(b);
    }
    const int gs = 8 + (index - 232) * 10;
    return 0xff000000u | (uint32_t(gs) << 16) | (uint32_t(gs) << 8) | uint32_t(gs);
}

QVector<int> TerminalBackend::parseParams(const QString &text)
{
    QVector<int> out;
    if (text.isEmpty())
        return out;
    const QStringList parts = text.split(QLatin1Char(';'));
    out.reserve(parts.size());
    for (const QString &p : parts) {
        bool ok = false;
        int v = p.toInt(&ok);
        out.append(ok ? v : 0);
    }
    return out;
}

void TerminalBackend::putChar(ScreenBuffer &s, uint32_t ch)
{
    if (ch >= 0x21 && ch <= 0x7e && (m_useG1 ? m_g1Special : m_g0Special)) {
        switch (ch) {
        case '`': ch = 0x25c6; break;
        case 'a': ch = 0x2592; break;
        case 'f': ch = 0x00b0; break;
        case 'g': ch = 0x00b1; break;
        case 'j': ch = 0x2518; break;
        case 'k': ch = 0x2510; break;
        case 'l': ch = 0x250c; break;
        case 'm': ch = 0x2514; break;
        case 'n': ch = 0x253c; break;
        case 'o': ch = 0x23ba; break;
        case 'p': ch = 0x23bb; break;
        case 'q': ch = 0x2500; break;
        case 'r': ch = 0x23bc; break;
        case 's': ch = 0x23bd; break;
        case 't': ch = 0x251c; break;
        case 'u': ch = 0x2524; break;
        case 'v': ch = 0x2534; break;
        case 'w': ch = 0x252c; break;
        case 'x': ch = 0x2502; break;
        case 'y': ch = 0x2264; break;
        case 'z': ch = 0x2265; break;
        case '{': ch = 0x03c0; break;
        case '|': ch = 0x2260; break;
        case '}': ch = 0x00a3; break;
        case '~': ch = 0x00b7; break;
        default: break;
        }
    }
    if (s.wrapPending) {
        s.wrapPending = false;
        if (m_autoWrap) {
            s.col = 0;
            lineFeed(s);
        }
    }
    if (s.row < 0 || s.row >= m_rows)
        return;
    if (s.col < 0)
        s.col = 0;
    if (s.col >= m_cols)
        s.col = m_cols - 1;
    if (s.lines[s.row].size() != m_cols)
        blankLine(s.lines[s.row], s);
    if (m_insertMode)
        insertChars(s, 1);
    TerminalCell &cell = s.lines[s.row][s.col];
    cell.ch = ch;
    cell.fg = s.fg;
    cell.bg = s.bg;
    cell.attrs = s.attrs;
    m_lastChar = ch;
    if (s.col < m_cols - 1) {
        ++s.col;
    } else if (m_autoWrap) {
        s.wrapPending = true;
    }
}

void TerminalBackend::lineFeed(ScreenBuffer &s)
{
    s.wrapPending = false;
    if (s.row == s.scrollBottom) {
        scrollRegionUp(s, s.scrollTop, s.scrollBottom, 1);
    } else if (s.row < m_rows - 1) {
        ++s.row;
    }
}

void TerminalBackend::reverseIndex(ScreenBuffer &s)
{
    s.wrapPending = false;
    if (s.row == s.scrollTop) {
        scrollRegionDown(s, s.scrollTop, s.scrollBottom, 1);
    } else if (s.row > 0) {
        --s.row;
    }
}

void TerminalBackend::scrollRegionUp(ScreenBuffer &s, int top, int bottom, int count)
{
    top = qBound(0, top, m_rows - 1);
    bottom = qBound(0, bottom, m_rows - 1);
    if (top > bottom)
        return;
    count = qBound(0, count, bottom - top + 1);
    for (int i = 0; i < count; ++i) {
        if (&s == &m_primary && !m_altActive && top == 0 && bottom == m_rows - 1) {
            m_scrollback.append(s.lines[top]);
            if (m_scrollback.size() > kMaxScrollback)
                m_scrollback.remove(0, m_scrollback.size() - kMaxScrollback);
        }
        for (int r = top; r < bottom; ++r)
            s.lines[r] = s.lines[r + 1];
        blankLine(s.lines[bottom], s);
    }
}

void TerminalBackend::scrollRegionDown(ScreenBuffer &s, int top, int bottom, int count)
{
    top = qBound(0, top, m_rows - 1);
    bottom = qBound(0, bottom, m_rows - 1);
    if (top > bottom)
        return;
    count = qBound(0, count, bottom - top + 1);
    for (int i = 0; i < count; ++i) {
        for (int r = bottom; r > top; --r)
            s.lines[r] = s.lines[r - 1];
        blankLine(s.lines[top], s);
    }
}

void TerminalBackend::eraseLine(ScreenBuffer &s, int mode)
{
    if (s.row < 0 || s.row >= m_rows)
        return;
    QVector<TerminalCell> &line = s.lines[s.row];
    if (line.size() != m_cols)
        blankLine(line, s);
    int start = 0, end = m_cols - 1;
    if (mode == 0)
        start = qBound(0, s.col, m_cols - 1);
    else if (mode == 1)
        end = qBound(0, s.col, m_cols - 1);
    for (int c = start; c <= end; ++c) {
        TerminalCell &cell = line[c];
        cell.ch = ' ';
        cell.fg = kTermDefaultFg;
        cell.bg = s.bg;
        cell.attrs = 0;
    }
    s.wrapPending = false;
}

void TerminalBackend::eraseDisplay(ScreenBuffer &s, int mode)
{
    if (mode == 0) {
        eraseLine(s, 0);
        for (int r = s.row + 1; r < m_rows; ++r)
            blankLine(s.lines[r], s);
    } else if (mode == 1) {
        for (int r = 0; r < s.row; ++r)
            blankLine(s.lines[r], s);
        eraseLine(s, 1);
    } else {
        for (int r = 0; r < m_rows; ++r)
            blankLine(s.lines[r], s);
        if (mode == 3)
            m_scrollback.clear();
    }
    s.wrapPending = false;
}

void TerminalBackend::eraseChars(ScreenBuffer &s, int count)
{
    if (s.row < 0 || s.row >= m_rows)
        return;
    count = qBound(0, count, m_cols - s.col);
    for (int c = s.col; c < s.col + count; ++c) {
        TerminalCell &cell = s.lines[s.row][c];
        cell.ch = ' ';
        cell.fg = kTermDefaultFg;
        cell.bg = s.bg;
        cell.attrs = 0;
    }
    s.wrapPending = false;
}

void TerminalBackend::insertChars(ScreenBuffer &s, int count)
{
    if (s.row < 0 || s.row >= m_rows)
        return;
    count = qBound(0, count, m_cols - s.col);
    if (count <= 0)
        return;
    QVector<TerminalCell> &line = s.lines[s.row];
    for (int c = m_cols - 1; c >= s.col + count; --c)
        line[c] = line[c - count];
    TerminalCell blank;
    blank.ch = ' ';
    blank.fg = kTermDefaultFg;
    blank.bg = s.bg;
    blank.attrs = 0;
    for (int c = s.col; c < s.col + count; ++c)
        line[c] = blank;
    s.wrapPending = false;
}

void TerminalBackend::deleteChars(ScreenBuffer &s, int count)
{
    if (s.row < 0 || s.row >= m_rows)
        return;
    count = qBound(0, count, m_cols - s.col);
    if (count <= 0)
        return;
    QVector<TerminalCell> &line = s.lines[s.row];
    for (int c = s.col; c < m_cols - count; ++c)
        line[c] = line[c + count];
    TerminalCell blank;
    blank.ch = ' ';
    blank.fg = kTermDefaultFg;
    blank.bg = s.bg;
    blank.attrs = 0;
    for (int c = m_cols - count; c < m_cols; ++c)
        line[c] = blank;
    s.wrapPending = false;
}

void TerminalBackend::insertLines(ScreenBuffer &s, int count)
{
    if (s.row < s.scrollTop || s.row > s.scrollBottom)
        return;
    count = qBound(0, count, s.scrollBottom - s.row + 1);
    for (int i = 0; i < count; ++i) {
        for (int r = s.scrollBottom; r > s.row; --r)
            s.lines[r] = s.lines[r - 1];
        blankLine(s.lines[s.row], s);
    }
    s.wrapPending = false;
}

void TerminalBackend::deleteLines(ScreenBuffer &s, int count)
{
    if (s.row < s.scrollTop || s.row > s.scrollBottom)
        return;
    count = qBound(0, count, s.scrollBottom - s.row + 1);
    for (int i = 0; i < count; ++i) {
        for (int r = s.row; r < s.scrollBottom; ++r)
            s.lines[r] = s.lines[r + 1];
        blankLine(s.lines[s.scrollBottom], s);
    }
    s.wrapPending = false;
}

void TerminalBackend::saveCursor(ScreenBuffer &s)
{
    s.savedCol = s.col;
    s.savedRow = s.row;
    s.savedFg = s.fg;
    s.savedBg = s.bg;
    s.savedAttrs = s.attrs;
}

void TerminalBackend::restoreCursor(ScreenBuffer &s)
{
    s.col = s.savedCol;
    s.row = s.savedRow;
    s.fg = s.savedFg;
    s.bg = s.savedBg;
    s.attrs = s.savedAttrs;
    s.wrapPending = false;
    clampCursor(s);
}

void TerminalBackend::enterAltScreen()
{
    if (m_altActive)
        return;
    m_savedPrimaryCol = m_primary.col;
    m_savedPrimaryRow = m_primary.row;
    m_savedPrimaryFg = m_primary.fg;
    m_savedPrimaryBg = m_primary.bg;
    m_savedPrimaryAttrs = m_primary.attrs;
    m_savedPrimaryCursorVisible = m_primary.cursorVisible;
    m_altActive = true;
    resetBuffer(m_alt, true);
}

void TerminalBackend::leaveAltScreen()
{
    if (!m_altActive)
        return;
    m_altActive = false;
    m_primary.col = m_savedPrimaryCol;
    m_primary.row = m_savedPrimaryRow;
    m_primary.fg = m_savedPrimaryFg;
    m_primary.bg = m_savedPrimaryBg;
    m_primary.attrs = m_savedPrimaryAttrs;
    m_primary.cursorVisible = m_savedPrimaryCursorVisible;
    m_primary.wrapPending = false;
    clampCursor(m_primary);
}

void TerminalBackend::handleSgr(const QVector<int> &params)
{
    ScreenBuffer &s = active();
    if (params.isEmpty()) {
        s.fg = kTermDefaultFg;
        s.bg = kTermDefaultBg;
        s.attrs = 0;
        return;
    }
    for (int i = 0; i < params.size(); ++i) {
        const int v = params[i];
        if (v == 0) {
            s.fg = kTermDefaultFg;
            s.bg = kTermDefaultBg;
            s.attrs = 0;
        } else if (v == 1) {
            s.attrs |= AttrBold;
        } else if (v == 2) {
            s.attrs |= AttrDim;
        } else if (v == 3) {
            s.attrs |= AttrItalic;
        } else if (v == 4 || v == 21) {
            s.attrs |= AttrUnderline;
        } else if (v == 5 || v == 6) {
            // blink unsupported
        } else if (v == 7) {
            s.attrs |= AttrReverse;
        } else if (v == 8) {
            s.attrs |= AttrHidden;
        } else if (v == 9) {
            s.attrs |= AttrStrike;
        } else if (v == 22) {
            s.attrs &= ~(AttrBold | AttrDim);
        } else if (v == 23) {
            s.attrs &= ~AttrItalic;
        } else if (v == 24) {
            s.attrs &= ~AttrUnderline;
        } else if (v == 25) {
            // blink off
        } else if (v == 27) {
            s.attrs &= ~AttrReverse;
        } else if (v == 28) {
            s.attrs &= ~AttrHidden;
        } else if (v == 29) {
            s.attrs &= ~AttrStrike;
        } else if (v >= 30 && v <= 37) {
            int idx = v - 30;
            if (s.attrs & AttrBold)
                idx += 8;
            s.fg = paletteColor(idx);
        } else if (v == 38) {
            if (i + 1 < params.size() && params[i + 1] == 5 && i + 2 < params.size()) {
                s.fg = paletteColor(params[i + 2]);
                i += 2;
            } else if (i + 1 < params.size() && params[i + 1] == 2 && i + 4 < params.size()) {
                s.fg = 0xff000000u |
                       (uint32_t(qBound(0, params[i + 2], 255)) << 16) |
                       (uint32_t(qBound(0, params[i + 3], 255)) << 8) |
                       uint32_t(qBound(0, params[i + 4], 255));
                i += 4;
            } else {
                break;
            }
        } else if (v == 39) {
            s.fg = kTermDefaultFg;
        } else if (v >= 40 && v <= 47) {
            s.bg = paletteColor(v - 40);
        } else if (v == 48) {
            if (i + 1 < params.size() && params[i + 1] == 5 && i + 2 < params.size()) {
                s.bg = paletteColor(params[i + 2]);
                i += 2;
            } else if (i + 1 < params.size() && params[i + 1] == 2 && i + 4 < params.size()) {
                s.bg = 0xff000000u |
                       (uint32_t(qBound(0, params[i + 2], 255)) << 16) |
                       (uint32_t(qBound(0, params[i + 3], 255)) << 8) |
                       uint32_t(qBound(0, params[i + 4], 255));
                i += 4;
            } else {
                break;
            }
        } else if (v == 49) {
            s.bg = kTermDefaultBg;
        } else if (v >= 90 && v <= 97) {
            s.fg = paletteColor(v - 90 + 8);
        } else if (v >= 100 && v <= 107) {
            s.bg = paletteColor(v - 100 + 8);
        }
    }
}

void TerminalBackend::handleMode(const QVector<int> &params, bool set, bool privateMode)
{
    for (int mode : params) {
        if (privateMode) {
            switch (mode) {
            case 1:
                m_appCursorKeys = set;
                break;
            case 7:
                m_autoWrap = set;
                break;
            case 25:
                active().cursorVisible = set;
                break;
            case 47:
            case 1047:
            case 1049:
                if (set)
                    enterAltScreen();
                else
                    leaveAltScreen();
                break;
            case 1048:
                if (set)
                    saveCursor(active());
                else
                    restoreCursor(active());
                break;
            default:
                break;
            }
        } else {
            switch (mode) {
            case 4:
                m_insertMode = set;
                break;
            case 7:
                m_autoWrap = set;
                break;
            case 25:
                active().cursorVisible = set;
                break;
            default:
                break;
            }
        }
    }
}

void TerminalBackend::handleCsi(ushort finalChar)
{
    QString spec = m_csi;
    bool privateMode = false;
    bool greaterMode = false;
    bool exclaimMode = false;
    if (spec.startsWith(QLatin1Char('?'))) {
        privateMode = true;
        spec.remove(0, 1);
    } else if (spec.startsWith(QLatin1Char('>'))) {
        greaterMode = true;
        spec.remove(0, 1);
    } else if (spec.startsWith(QLatin1Char('!'))) {
        exclaimMode = true;
        spec.remove(0, 1);
    } else if (spec.startsWith(QLatin1Char('='))) {
        spec.remove(0, 1);
    }
    const QVector<int> params = parseParams(spec);
    auto arg = [&](int index, int def) -> int {
        if (index < params.size() && params[index] > 0)
            return params[index];
        return def;
    };
    auto rawArg = [&](int index, int def) -> int {
        if (index < params.size())
            return params[index];
        return def;
    };

    ScreenBuffer &s = active();
    switch (finalChar) {
    case 'A':
        s.row -= arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'B':
        s.row += arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'C':
        s.col += arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'D':
        s.col -= arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'E':
        s.row += arg(0, 1);
        s.col = 0;
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'F':
        s.row -= arg(0, 1);
        s.col = 0;
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'G':
    case '`':
        s.col = arg(0, 1) - 1;
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'd':
        s.row = arg(0, 1) - 1;
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'H':
    case 'f':
        s.row = arg(0, 1) - 1;
        s.col = arg(1, 1) - 1;
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'a':
        s.col += arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'e':
        s.row += arg(0, 1);
        s.wrapPending = false;
        clampCursor(s);
        break;
    case 'I': {
        const int n = arg(0, 1);
        for (int i = 0; i < n; ++i)
            s.col = qMin(m_cols - 1, (s.col / 8 + 1) * 8);
        s.wrapPending = false;
        break;
    }
    case 'Z': {
        const int n = arg(0, 1);
        for (int i = 0; i < n; ++i) {
            if (s.col == 0)
                break;
            --s.col;
            while (s.col > 0 && (s.col % 8) != 0)
                --s.col;
        }
        s.wrapPending = false;
        break;
    }
    case 'J':
        eraseDisplay(s, rawArg(0, 0));
        break;
    case 'K':
        eraseLine(s, rawArg(0, 0));
        break;
    case 'X':
        eraseChars(s, arg(0, 1));
        break;
    case '@':
        insertChars(s, arg(0, 1));
        break;
    case 'P':
        deleteChars(s, arg(0, 1));
        break;
    case 'L':
        insertLines(s, arg(0, 1));
        break;
    case 'M':
        deleteLines(s, arg(0, 1));
        break;
    case 'S':
        scrollRegionUp(s, s.scrollTop, s.scrollBottom, arg(0, 1));
        break;
    case 'T':
        scrollRegionDown(s, s.scrollTop, s.scrollBottom, arg(0, 1));
        break;
    case 'b': {
        const int n = arg(0, 1);
        for (int i = 0; i < n; ++i)
            putChar(s, m_lastChar);
        break;
    }
    case 'm':
        if (!privateMode && !greaterMode)
            handleSgr(params);
        break;
    case 'h':
    case 'l':
        if (!greaterMode)
            handleMode(params, finalChar == 'h', privateMode);
        break;
    case 'r': {
        int top = rawArg(0, 1);
        int bottom = rawArg(1, m_rows);
        if (bottom <= 0)
            bottom = m_rows;
        --top;
        --bottom;
        top = qBound(0, top, m_rows - 1);
        bottom = qBound(0, bottom, m_rows - 1);
        if (top < bottom) {
            s.scrollTop = top;
            s.scrollBottom = bottom;
        } else {
            s.scrollTop = 0;
            s.scrollBottom = m_rows - 1;
        }
        s.col = 0;
        s.row = 0;
        s.wrapPending = false;
        break;
    }
    case 's':
        saveCursor(s);
        break;
    case 'u':
        restoreCursor(s);
        break;
    case 'n': {
        const int req = rawArg(0, 0);
        if (req == 6)
            writePty(QStringLiteral("\x1b[%1;%2R").arg(s.row + 1).arg(s.col + 1));
        else if (req == 5)
            writePty(QStringLiteral("\x1b[0n"));
        break;
    }
    case 'c':
        if (!greaterMode && !privateMode)
            writePty(QStringLiteral("\x1b[?1;2c"));
        break;
    case 'p':
        if (exclaimMode) {
            s.fg = kTermDefaultFg;
            s.bg = kTermDefaultBg;
            s.attrs = 0;
            s.col = 0;
            s.row = 0;
            s.scrollTop = 0;
            s.scrollBottom = m_rows - 1;
            s.wrapPending = false;
        }
        break;
    default:
        break;
    }
}

void TerminalBackend::handleEsc(ushort u)
{
    ScreenBuffer &s = active();
    switch (u) {
    case '7':
        saveCursor(s);
        break;
    case '8':
        restoreCursor(s);
        break;
    case 'D':
        lineFeed(s);
        break;
    case 'E':
        s.col = 0;
        lineFeed(s);
        break;
    case 'M':
        reverseIndex(s);
        break;
    case '=':
        m_appCursorKeys = true;
        break;
    case '>':
        m_appCursorKeys = false;
        break;
    case 'c':
        m_altActive = false;
        m_appCursorKeys = false;
        m_autoWrap = true;
        m_insertMode = false;
        m_g0Special = false;
        m_g1Special = false;
        m_useG1 = false;
        m_scrollback.clear();
        resetBuffer(m_primary, true);
        resetBuffer(m_alt, true);
        m_parseState = ParseNormal;
        break;
    default:
        break;
    }
}

void TerminalBackend::processChar(ushort u)
{
    if (m_parseState == ParseEsc) {
        if (u == '[') {
            m_parseState = ParseCsi;
            m_csi.clear();
        } else if (u == ']') {
            m_parseState = ParseOsc;
            m_osc.clear();
        } else if (u == 'P' || u == '^' || u == '_') {
            m_parseState = ParseString;
        } else if (u == '(' || u == ')' || u == '*' || u == '+' || u == '#' || u == '%') {
            m_escIntermediate = u;
            m_parseState = ParseEscOne;
        } else {
            m_parseState = ParseNormal;
            handleEsc(u);
        }
        return;
    }
    if (m_parseState == ParseEscOne) {
        if (m_escIntermediate == '(')
            m_g0Special = (u == '0' || u == 'A');
        else if (m_escIntermediate == ')')
            m_g1Special = (u == '0' || u == 'A');
        m_escIntermediate = 0;
        m_parseState = ParseNormal;
        return;
    }
    if (m_parseState == ParseCsi) {
        if (u >= 0x40 && u <= 0x7e) {
            m_parseState = ParseNormal;
            handleCsi(u);
            m_csi.clear();
        } else if (u == 0x1b) {
            m_parseState = ParseEsc;
            m_csi.clear();
        } else if (u >= 0x20 && u <= 0x3f) {
            if (m_csi.size() < 256)
                m_csi.append(QChar(u));
        }
        return;
    }
    if (m_parseState == ParseOsc) {
        if (u == 0x07) {
            m_parseState = ParseNormal;
        } else if (u == 0x1b) {
            m_parseState = ParseOscEsc;
        } else if (m_osc.size() < 1024) {
            m_osc.append(QChar(u));
        }
        return;
    }
    if (m_parseState == ParseOscEsc) {
        if (u == '\\')
            m_parseState = ParseNormal;
        else if (u != 0x1b)
            m_parseState = ParseOsc;
        return;
    }
    if (m_parseState == ParseString) {
        if (u == 0x1b)
            m_parseState = ParseStringEsc;
        return;
    }
    if (m_parseState == ParseStringEsc) {
        if (u == '\\')
            m_parseState = ParseNormal;
        else if (u != 0x1b)
            m_parseState = ParseString;
        return;
    }

    ScreenBuffer &s = active();
    if (u == 0x1b) {
        m_parseState = ParseEsc;
        return;
    }
    if (u == 0x9b) {
        m_parseState = ParseCsi;
        m_csi.clear();
        return;
    }
    if (u == 0x9d) {
        m_parseState = ParseOsc;
        m_osc.clear();
        return;
    }
    if (u == '\r') {
        s.col = 0;
        s.wrapPending = false;
        return;
    }
    if (u == '\n' || u == 0x0b || u == 0x0c) {
        lineFeed(s);
        return;
    }
    if (u == '\b') {
        if (s.col > 0)
            --s.col;
        s.wrapPending = false;
        return;
    }
    if (u == '\t') {
        s.col = qMin(m_cols - 1, (s.col / 8 + 1) * 8);
        s.wrapPending = false;
        return;
    }
    if (u == 0x0e) {
        m_useG1 = true;
        return;
    }
    if (u == 0x0f) {
        m_useG1 = false;
        return;
    }
    if (u < 0x20 || u == 0x7f)
        return;
    putChar(s, uint32_t(u));
}

void TerminalBackend::feedText(const QString &text)
{
    for (const QChar c : text)
        processChar(c.unicode());
    m_dirty = true;
}

void TerminalBackend::rebuildOutput()
{
    const ScreenBuffer &s = active();
    QString out;
    out.reserve(m_rows * (m_cols + 1));
    for (int r = 0; r < m_rows; ++r) {
        const QVector<TerminalCell> line = s.lines.value(r);
        QString row;
        row.reserve(m_cols);
        for (int c = 0; c < m_cols; ++c) {
            const TerminalCell cell = (c < line.size()) ? line[c] : TerminalCell{};
            if (cell.attrs & AttrHidden)
                row.append(QLatin1Char(' '));
            else
                row.append(QChar(ushort(cell.ch & 0xffff)));
        }
        while (row.endsWith(QLatin1Char(' ')))
            row.chop(1);
        out.append(row);
        out.append(QLatin1Char('\n'));
    }
    while (out.endsWith(QLatin1Char('\n')))
        out.chop(1);
    const QString old = m_output;
    m_output = out;
    emit screenChanged();
    if (m_output != old)
        emit outputChanged();
    m_dirty = false;
}

void TerminalBackend::emitScreenChanged()
{
    rebuildOutput();
}

void TerminalBackend::handleReadable()
{
    if (m_masterFd < 0)
        return;
    char buf[8192];
    bool sawEof = false;
    for (;;) {
        const ssize_t n = ::read(m_masterFd, buf, sizeof(buf));
        if (n > 0) {
            const QByteArray bytes(buf, int(n));
            const QString text = m_decoder->decode(QByteArrayView(bytes));
            if (!text.isEmpty())
                feedText(text);
            continue;
        }
        if (n == 0) {
            sawEof = true;
            break;
        }
        if (errno == EINTR)
            continue;
        if (errno == EAGAIN || errno == EWOULDBLOCK)
            break;
        sawEof = true;
        break;
    }
    if (sawEof) {
        handleEof();
        return;
    }
    if (m_dirty)
        emitScreenChanged();
}

void TerminalBackend::handleEof()
{
    if (!m_running)
        return;
    m_running = false;
    if (m_notifier)
        m_notifier->setEnabled(false);
    if (m_masterFd >= 0) {
        ::close(m_masterFd);
        m_masterFd = -1;
    }
    if (m_childPid > 0) {
        int status = 0;
        ::waitpid(pid_t(m_childPid), &status, WNOHANG);
        m_childPid = -1;
    }
    emit runningChanged();
    feedText(QStringLiteral("\r\n[Session ended]\r\n"));
    emitScreenChanged();
}

void TerminalBackend::writePty(const QString &text)
{
    if (m_masterFd < 0 || text.isEmpty())
        return;
    const QByteArray bytes = text.toUtf8();
    const char *data = bytes.constData();
    qsizetype remaining = bytes.size();
    while (remaining > 0) {
        const ssize_t n = ::write(m_masterFd, data, size_t(remaining));
        if (n > 0) {
            data += n;
            remaining -= n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            usleep(5000);
            continue;
        } else {
            break;
        }
    }
}

void TerminalBackend::sendRaw(const QString &text)
{
    if (!m_running || m_masterFd < 0 || text.isEmpty())
        return;
    writePty(text);
}

void TerminalBackend::sendKey(const QString &key)
{
    if (!m_running)
        return;
    const QChar esc(0x1b);
    QString seq;
    if (key == QLatin1String("up") || key == QLatin1String("down") ||
        key == QLatin1String("right") || key == QLatin1String("left")) {
        QChar code = QLatin1Char('A');
        if (key == QLatin1String("down"))
            code = QLatin1Char('B');
        else if (key == QLatin1String("right"))
            code = QLatin1Char('C');
        else if (key == QLatin1String("left"))
            code = QLatin1Char('D');
        seq = QString(esc) + (m_appCursorKeys ? QLatin1Char('O') : QLatin1Char('[')) + code;
    } else if (key == QLatin1String("home")) {
        seq = m_appCursorKeys ? QStringLiteral("\x1bOH") : QStringLiteral("\x1b[H");
    } else if (key == QLatin1String("end")) {
        seq = m_appCursorKeys ? QStringLiteral("\x1bOF") : QStringLiteral("\x1b[F");
    } else if (key == QLatin1String("pageup")) {
        seq = QStringLiteral("\x1b[5~");
    } else if (key == QLatin1String("pagedown")) {
        seq = QStringLiteral("\x1b[6~");
    } else if (key == QLatin1String("insert")) {
        seq = QStringLiteral("\x1b[2~");
    } else if (key == QLatin1String("delete")) {
        seq = QStringLiteral("\x1b[3~");
    } else if (key == QLatin1String("escape") || key == QLatin1String("esc")) {
        seq = QStringLiteral("\x1b");
    } else if (key == QLatin1String("tab")) {
        seq = QStringLiteral("\t");
    } else if (key == QLatin1String("enter") || key == QLatin1String("return")) {
        seq = QStringLiteral("\r");
    } else if (key == QLatin1String("backspace")) {
        seq = QStringLiteral("\x7f");
    } else if (key == QLatin1String("ctrl-c")) {
        seq = QStringLiteral("\x03");
    } else if (key == QLatin1String("ctrl-d")) {
        seq = QStringLiteral("\x04");
    } else if (key == QLatin1String("ctrl-l")) {
        seq = QStringLiteral("\x0c");
    } else if (key == QLatin1String("ctrl-z")) {
        seq = QStringLiteral("\x1a");
    } else if (key.size() == 1) {
        seq = key;
    } else {
        return;
    }
    sendRaw(seq);
}

void TerminalBackend::sendLine(const QString &line)
{
    if (!m_running)
        return;
    sendRaw(line + QStringLiteral("\r"));
}

void TerminalBackend::clearOutput()
{
    m_scrollback.clear();
    resetBuffer(m_primary, true);
    resetBuffer(m_alt, true);
    m_parseState = ParseNormal;
    m_csi.clear();
    m_osc.clear();
    m_dirty = true;
    emitScreenChanged();
}
