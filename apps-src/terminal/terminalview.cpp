/* SPDX-License-Identifier: MIT */
#include "terminalview.h"
#include "terminalbackend.h"

#include <QFontMetricsF>
#include <QPainter>
#include <QString>
#include <QtMath>

#include <algorithm>

TerminalView::TerminalView(QQuickItem *parent)
    : QQuickPaintedItem(parent)
{
    setOpaquePainting(true);
    setAntialiasing(true);
    m_font = QFont(QStringLiteral("DejaVu Sans Mono"));
    m_font.setPixelSize(18);
    m_boldFont = m_font;
    m_boldFont.setBold(true);

    m_blinkTimer.setInterval(560);
    connect(&m_blinkTimer, &QTimer::timeout, this, &TerminalView::onBlinkTimeout);
    m_blinkTimer.start();
}

void TerminalView::setBackend(TerminalBackend *backend)
{
    if (m_backend == backend)
        return;
    if (m_backend)
        disconnect(m_backend, nullptr, this, nullptr);
    m_backend = backend;
    if (m_backend) {
        connect(m_backend, &TerminalBackend::screenChanged,
                this, &TerminalView::onScreenChanged);
        connect(m_backend, &TerminalBackend::themeChanged, this, [this]() { update(); });
    }
    m_scrollOffset = 0;
    m_scrollAccum = 0.0;
    emit backendChanged();
    emit scrollOffsetChanged();
    updateGridSize();
    update();
}

void TerminalView::setBackgroundColor(const QColor &c)
{
    if (m_backgroundColor == c)
        return;
    m_backgroundColor = c;
    emit colorsChanged();
    update();
}

void TerminalView::setForegroundColor(const QColor &c)
{
    if (m_foregroundColor == c)
        return;
    m_foregroundColor = c;
    emit colorsChanged();
    update();
}

void TerminalView::setAccentColor(const QColor &c)
{
    if (m_accentColor == c)
        return;
    m_accentColor = c;
    emit colorsChanged();
    update();
}

int TerminalView::maxScrollOffset() const
{
    return m_backend ? m_backend->scrollbackLines() : 0;
}

void TerminalView::setScrollOffset(int offset)
{
    const int clamped = qBound(0, offset, maxScrollOffset());
    if (m_scrollOffset == clamped)
        return;
    m_scrollOffset = clamped;
    m_scrollAccum = 0.0;
    emit scrollOffsetChanged();
    update();
}

void TerminalView::scrollByPixels(qreal delta)
{
    if (!m_backend || m_backend->alternateScreen())
        return;
    const int maxOffset = maxScrollOffset();
    if (maxOffset <= 0) {
        if (m_scrollOffset != 0) {
            m_scrollOffset = 0;
            emit scrollOffsetChanged();
            update();
        }
        m_scrollAccum = 0.0;
        return;
    }
    if (m_cellH <= 0.0)
        return;
    m_scrollAccum += delta / m_cellH;
    int offset = m_scrollOffset;
    while (m_scrollAccum >= 1.0 && offset < maxOffset) {
        ++offset;
        m_scrollAccum -= 1.0;
    }
    while (m_scrollAccum <= -1.0 && offset > 0) {
        --offset;
        m_scrollAccum += 1.0;
    }
    if (offset >= maxOffset && m_scrollAccum > 0.0)
        m_scrollAccum = 0.0;
    if (offset <= 0 && m_scrollAccum < 0.0)
        m_scrollAccum = 0.0;
    if (offset != m_scrollOffset) {
        m_scrollOffset = offset;
        emit scrollOffsetChanged();
        update();
    }
}

void TerminalView::resetScroll()
{
    if (m_scrollOffset != 0 || m_scrollAccum != 0.0) {
        m_scrollOffset = 0;
        m_scrollAccum = 0.0;
        emit scrollOffsetChanged();
        update();
    }
}

void TerminalView::onScreenChanged()
{
    const int maxOffset = maxScrollOffset();
    if (m_scrollOffset > maxOffset) {
        m_scrollOffset = maxOffset;
        m_scrollAccum = 0.0;
        emit scrollOffsetChanged();
    } else if (m_scrollOffset > 0 && maxOffset == 0 && m_backend && m_backend->alternateScreen()) {
        m_scrollOffset = 0;
        m_scrollAccum = 0.0;
        emit scrollOffsetChanged();
    }
    update();
}

void TerminalView::onBlinkTimeout()
{
    m_blinkVisible = !m_blinkVisible;
    if (m_backend)
        update();
}

void TerminalView::geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry)
{
    QQuickPaintedItem::geometryChange(newGeometry, oldGeometry);
    if (newGeometry.size() != oldGeometry.size())
        updateGridSize();
}

void TerminalView::componentComplete()
{
    QQuickPaintedItem::componentComplete();
    updateGridSize();
}

void TerminalView::updateGridSize()
{
    if (!m_backend || width() <= 0.0 || height() <= 0.0)
        return;
    const QFontMetricsF fm(m_font);
    const QFontMetricsF fmb(m_boldFont);
    qreal cellW = qMax(fm.horizontalAdvance(QLatin1Char('M')),
                       fmb.horizontalAdvance(QLatin1Char('M')));
    if (cellW <= 0.0)
        cellW = 10.0;
    qreal cellH = qMax(fm.lineSpacing(), fmb.lineSpacing());
    if (cellH <= 0.0)
        cellH = 21.0;
    const int cols = qMax(20, int(width() / cellW));
    const int rows = qMax(5, int(height() / cellH));
    m_columns = cols;
    m_rows = rows;
    m_cellW = cellW;
    m_cellH = cellH;
    m_offsetX = (width() - cols * cellW) / 2.0;
    m_offsetY = (height() - rows * cellH) / 2.0;
    m_ascent = fm.ascent();
    if (m_backend->columns() != cols || m_backend->rows() != rows)
        m_backend->setSize(cols, rows);
    emit gridChanged();
    update();
}

void TerminalView::resolveColors(const TerminalCell &cell, QRgb &fg, QRgb &bg) const
{
    uint32_t f = (cell.fg == kTermDefaultFg)
                     ? uint32_t(m_foregroundColor.rgb())
                     : (cell.fg | 0xff000000u);
    uint32_t b = (cell.bg == kTermDefaultBg)
                     ? uint32_t(m_backgroundColor.rgb())
                     : (cell.bg | 0xff000000u);
    if (cell.attrs & AttrReverse)
        std::swap(f, b);
    if (cell.attrs & AttrDim) {
        QColor dim = QColor::fromRgb(QRgb(f)).darker(135);
        f = uint32_t(dim.rgb());
    }
    fg = QRgb(f);
    bg = QRgb(b);
}

void TerminalView::paint(QPainter *painter)
{
    painter->fillRect(boundingRect(), m_backgroundColor);
    if (!m_backend)
        return;
    const int cols = m_backend->columns();
    const int rows = m_backend->rows();
    if (cols <= 0 || rows <= 0 || m_cellW <= 0.0 || m_cellH <= 0.0)
        return;

    const QRgb defaultBg = m_backgroundColor.rgb();
    const QColor textColor = QColor::fromRgb(QRgb(uint32_t(m_foregroundColor.rgb())));
    Q_UNUSED(textColor);

    int scroll = m_backend->alternateScreen() ? 0 : m_scrollOffset;
    if (scroll < 0)
        scroll = 0;

    for (int r = 0; r < rows; ++r) {
        const QVector<TerminalCell> line = m_backend->lineAt(r, scroll);
        int c = 0;
        const qreal rowTop = m_offsetY + r * m_cellH;
        const qreal baseline = rowTop + m_ascent;
        while (c < cols) {
            const TerminalCell cell = (c < line.size()) ? line[c] : TerminalCell{};
            QRgb fg = 0, bg = 0;
            resolveColors(cell, fg, bg);
            const uint8_t styleMask = uint8_t(cell.attrs & (AttrBold | AttrUnderline | AttrStrike));
            int c2 = c + 1;
            while (c2 < cols) {
                const TerminalCell next = (c2 < line.size()) ? line[c2] : TerminalCell{};
                QRgb nfg = 0, nbg = 0;
                resolveColors(next, nfg, nbg);
                if (nfg != fg || nbg != bg || uint8_t(next.attrs & (AttrBold | AttrUnderline | AttrStrike)) != styleMask)
                    break;
                ++c2;
            }
            const qreal x = m_offsetX + c * m_cellW;
            const qreal w = (c2 - c) * m_cellW;
            if (bg != defaultBg)
                painter->fillRect(QRectF(x, rowTop, w, m_cellH), QColor::fromRgb(bg));

            QString run;
            run.reserve(c2 - c);
            bool hasVisible = false;
            for (int j = c; j < c2; ++j) {
                const TerminalCell jc = (j < line.size()) ? line[j] : TerminalCell{};
                if (jc.attrs & AttrHidden) {
                    run.append(QLatin1Char(' '));
                    continue;
                }
                const uint32_t ch = jc.ch;
                if (ch == 0 || ch == ' ')
                    run.append(QLatin1Char(' '));
                else if (ch <= 0xFFFF) {
                    run.append(QChar(ushort(ch)));
                    hasVisible = true;
                } else {
                    run.append(QLatin1Char('?'));
                    hasVisible = true;
                }
            }
            const bool bold = (styleMask & AttrBold) != 0;
            if (hasVisible) {
                painter->setFont(bold ? m_boldFont : m_font);
                painter->setPen(QColor::fromRgb(fg));
                painter->drawText(QPointF(x, baseline), run);
            }
            if (styleMask & (AttrUnderline | AttrStrike)) {
                painter->setPen(QColor::fromRgb(fg));
                if (styleMask & AttrUnderline)
                    painter->drawLine(QPointF(x, baseline + 1.5), QPointF(x + w, baseline + 1.5));
                if (styleMask & AttrStrike) {
                    const qreal sy = baseline - m_ascent * 0.32;
                    painter->drawLine(QPointF(x, sy), QPointF(x + w, sy));
                }
            }
            c = c2;
        }
    }

    if (scroll == 0 && m_backend->cursorVisible() && m_blinkVisible) {
        const int cr = m_backend->cursorRow();
        const int cc = m_backend->cursorCol();
        if (cr >= 0 && cr < rows && cc >= 0 && cc < cols) {
            const qreal x = m_offsetX + cc * m_cellW;
            const qreal rowTop = m_offsetY + cr * m_cellH;
            painter->fillRect(QRectF(x, rowTop, m_cellW, m_cellH), m_accentColor);
            const QVector<TerminalCell> line = m_backend->lineAt(cr, 0);
            const TerminalCell cell = (cc < line.size()) ? line[cc] : TerminalCell{};
            uint32_t ch = cell.ch;
            if (ch > 0 && ch <= 0xFFFF && ch != ' ') {
                painter->setFont(m_font);
                painter->setPen(m_backgroundColor);
                painter->drawText(QPointF(x, rowTop + m_ascent), QString(QChar(ushort(ch))));
            }
        }
    }
}
