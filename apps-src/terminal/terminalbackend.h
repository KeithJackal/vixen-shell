/* SPDX-License-Identifier: MIT */
#pragma once

#include <QByteArray>
#include <QObject>
#include <QString>
#include <QVector>
#include "vixen-theme.h"

class QFileSystemWatcher;
class QSettings;
class QSocketNotifier;
class QStringDecoder;

// Terminal cell colour sentinels (real colours always have alpha 0xFF).
constexpr uint32_t kTermDefaultFg = 0x00000000u;
constexpr uint32_t kTermDefaultBg = 0x00000001u;

enum TermAttr : uint8_t {
    AttrBold      = 1u << 0,
    AttrDim       = 1u << 1,
    AttrItalic    = 1u << 2,
    AttrUnderline = 1u << 3,
    AttrReverse   = 1u << 4,
    AttrStrike    = 1u << 5,
    AttrHidden    = 1u << 6,
};

struct TerminalCell {
    uint32_t ch = ' ';
    uint32_t fg = kTermDefaultFg;
    uint32_t bg = kTermDefaultBg;
    uint8_t attrs = 0;
};

/*
 * TerminalBackend — Qt/QML backend for the Terminal app.
 *
 * Spawns an interactive bash session on a POSIX PTY and runs a compact VT100/
 * ANSI/xterm-256color emulator (primary + alternate screen, scrollback,
 * cursor addressing, scroll regions, erase/insert/delete, SGR colours/attrs,
 * DEC private modes). The terminal view paints the active screen grid.
 */
class TerminalBackend : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString output READ output NOTIFY outputChanged)
    Q_PROPERTY(bool running READ running NOTIFY runningChanged)
    Q_PROPERTY(int columns READ columns NOTIFY sizeChanged)
    Q_PROPERTY(int rows READ rows NOTIFY sizeChanged)
    Q_PROPERTY(int scrollbackLines READ scrollbackLines NOTIFY screenChanged)
    Q_PROPERTY(bool alternateScreen READ alternateScreen NOTIFY screenChanged)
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
    explicit TerminalBackend(QObject *parent = nullptr);
    ~TerminalBackend() override;

    QString output() const { return m_output; }
    bool running() const { return m_running; }
    int columns() const { return m_cols; }
    int rows() const { return m_rows; }
    int scrollbackLines() const;
    bool alternateScreen() const { return m_altActive; }
    bool cursorVisible() const;
    int cursorRow() const;
    int cursorCol() const;

    // Visible line for TerminalView. scrollOffset is lines scrolled up from bottom.
    QVector<TerminalCell> lineAt(int viewRow, int scrollOffset) const;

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

    Q_INVOKABLE void sendLine(const QString &line);
    Q_INVOKABLE void sendRaw(const QString &text);
    Q_INVOKABLE void sendKey(const QString &key);
    Q_INVOKABLE void clearOutput();
    Q_INVOKABLE void setSize(int cols, int rows);

signals:
    void outputChanged();
    void runningChanged();
    void themeChanged();
    void screenChanged();
    void sizeChanged();

private:
    struct ScreenBuffer {
        QVector<QVector<TerminalCell>> lines;
        int col = 0;
        int row = 0;
        int scrollTop = 0;
        int scrollBottom = 0;
        uint32_t fg = kTermDefaultFg;
        uint32_t bg = kTermDefaultBg;
        uint8_t attrs = 0;
        bool wrapPending = false;
        bool cursorVisible = true;
        int savedCol = 0;
        int savedRow = 0;
        uint32_t savedFg = kTermDefaultFg;
        uint32_t savedBg = kTermDefaultBg;
        uint8_t savedAttrs = 0;
    };

    enum ParseState {
        ParseNormal,
        ParseEsc,
        ParseEscOne,
        ParseCsi,
        ParseOsc,
        ParseOscEsc,
        ParseString,
        ParseStringEsc,
    };

    bool spawnShell();
    void handleReadable();
    void handleEof();
    void feedText(const QString &text);
    void processChar(ushort u);
    void handleEsc(ushort u);
    void handleCsi(ushort finalChar);
    void handleSgr(const QVector<int> &params);
    void handleMode(const QVector<int> &params, bool set, bool privateMode);
    void emitScreenChanged();
    void loadTheme();
    void writePty(const QString &text);

    ScreenBuffer &active();
    const ScreenBuffer &active() const;
    void blankLine(QVector<TerminalCell> &line, const ScreenBuffer &s) const;
    void resetBuffer(ScreenBuffer &s, bool clearToDefault);
    void clampCursor(ScreenBuffer &s);
    void putChar(ScreenBuffer &s, uint32_t ch);
    void lineFeed(ScreenBuffer &s);
    void reverseIndex(ScreenBuffer &s);
    void scrollRegionUp(ScreenBuffer &s, int top, int bottom, int count);
    void scrollRegionDown(ScreenBuffer &s, int top, int bottom, int count);
    void eraseDisplay(ScreenBuffer &s, int mode);
    void eraseLine(ScreenBuffer &s, int mode);
    void eraseChars(ScreenBuffer &s, int count);
    void insertChars(ScreenBuffer &s, int count);
    void deleteChars(ScreenBuffer &s, int count);
    void insertLines(ScreenBuffer &s, int count);
    void deleteLines(ScreenBuffer &s, int count);
    void saveCursor(ScreenBuffer &s);
    void restoreCursor(ScreenBuffer &s);
    void enterAltScreen();
    void leaveAltScreen();
    void rebuildOutput();

    static uint32_t paletteColor(int index);
    static QVector<int> parseParams(const QString &text);

    int m_masterFd = -1;
    qint64 m_childPid = -1;
    bool m_running = false;
    QSocketNotifier *m_notifier = nullptr;
    QStringDecoder *m_decoder = nullptr;
    QString m_output;

    int m_cols = 60;
    int m_rows = 26;
    bool m_altActive = false;
    bool m_appCursorKeys = false;
    bool m_autoWrap = true;
    bool m_insertMode = false;
    bool m_dirty = false;
    bool m_g0Special = false;
    bool m_g1Special = false;
    bool m_useG1 = false;
    ushort m_escIntermediate = 0;
    uint32_t m_lastChar = ' ';

    ScreenBuffer m_primary;
    ScreenBuffer m_alt;
    QVector<QVector<TerminalCell>> m_scrollback;

    int m_savedPrimaryCol = 0;
    int m_savedPrimaryRow = 0;
    uint32_t m_savedPrimaryFg = kTermDefaultFg;
    uint32_t m_savedPrimaryBg = kTermDefaultBg;
    uint8_t m_savedPrimaryAttrs = 0;
    bool m_savedPrimaryCursorVisible = true;

    ParseState m_parseState = ParseNormal;
    QString m_csi;
    QString m_osc;
    QByteArray m_utf8Pending;

    QSettings *m_themeSettings = nullptr;
    QFileSystemWatcher *m_themeWatcher = nullptr;
    VixenTheme m_theme;
};
