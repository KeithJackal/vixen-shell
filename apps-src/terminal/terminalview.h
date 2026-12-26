/* SPDX-License-Identifier: MIT */
#pragma once

#include <QColor>
#include <QFont>
#include <QQuickPaintedItem>
#include <QTimer>

#include "terminalbackend.h"

class QPainter;

class TerminalView : public QQuickPaintedItem
{
    Q_OBJECT
    Q_PROPERTY(TerminalBackend *backend READ backend WRITE setBackend NOTIFY backendChanged)
    Q_PROPERTY(QColor backgroundColor READ backgroundColor WRITE setBackgroundColor NOTIFY colorsChanged)
    Q_PROPERTY(QColor foregroundColor READ foregroundColor WRITE setForegroundColor NOTIFY colorsChanged)
    Q_PROPERTY(QColor accentColor READ accentColor WRITE setAccentColor NOTIFY colorsChanged)
    Q_PROPERTY(int scrollOffset READ scrollOffset WRITE setScrollOffset NOTIFY scrollOffsetChanged)
    Q_PROPERTY(int maxScrollOffset READ maxScrollOffset NOTIFY scrollOffsetChanged)
    Q_PROPERTY(int columns READ columns NOTIFY gridChanged)
    Q_PROPERTY(int rows READ rows NOTIFY gridChanged)

public:
    explicit TerminalView(QQuickItem *parent = nullptr);

    TerminalBackend *backend() const { return m_backend; }
    void setBackend(TerminalBackend *backend);
    QColor backgroundColor() const { return m_backgroundColor; }
    void setBackgroundColor(const QColor &c);
    QColor foregroundColor() const { return m_foregroundColor; }
    void setForegroundColor(const QColor &c);
    QColor accentColor() const { return m_accentColor; }
    void setAccentColor(const QColor &c);
    int scrollOffset() const { return m_scrollOffset; }
    void setScrollOffset(int offset);
    int maxScrollOffset() const;
    int columns() const { return m_columns; }
    int rows() const { return m_rows; }

    Q_INVOKABLE void scrollByPixels(qreal delta);
    Q_INVOKABLE void resetScroll();

    void paint(QPainter *painter) override;
    void geometryChange(const QRectF &newGeometry, const QRectF &oldGeometry) override;
    void componentComplete() override;

signals:
    void backendChanged();
    void colorsChanged();
    void scrollOffsetChanged();
    void gridChanged();

private:
    void updateGridSize();
    void onScreenChanged();
    void onBlinkTimeout();
    void resolveColors(const TerminalCell &cell, QRgb &fg, QRgb &bg) const;

    TerminalBackend *m_backend = nullptr;
    QColor m_backgroundColor = QColor(QStringLiteral("#14212c"));
    QColor m_foregroundColor = QColor(QStringLiteral("#e8f1fa"));
    QColor m_accentColor = QColor(QStringLiteral("#e05a5a"));

    QFont m_font;
    QFont m_boldFont;
    qreal m_cellW = 10.0;
    qreal m_cellH = 21.0;
    qreal m_offsetX = 0.0;
    qreal m_offsetY = 0.0;
    qreal m_ascent = 0.0;
    int m_columns = 0;
    int m_rows = 0;

    int m_scrollOffset = 0;
    qreal m_scrollAccum = 0.0;

    QTimer m_blinkTimer;
    bool m_blinkVisible = true;
};
