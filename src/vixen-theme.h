/* SPDX-License-Identifier: MIT */
#pragma once

#include <QColor>
#include <QString>

/*
 * Shared Vixen theme palette.
 *
 * background options:
 *   accent  — dark background tinted by the chosen accent (legacy "midnight")
 *   black   — near-black neutral
 *   light   — bright accent-tinted UI backgrounds with dark text
 *
 * Legacy values "midnight" and "slate" normalize to "accent" and "light".
 *
 * This palette is the mandatory system UI baseline: app panels, cards, rows,
 * buttons, toggles, sliders and text must consume these values rather than
 * hardcoded surface/text colours so every app follows the active theme.
 */
struct VixenTheme {
    bool light = false;
    QString accentName = QStringLiteral("orange");
    QString accentColor = QStringLiteral("#e07030");
    QString backgroundName = QStringLiteral("accent");
    QString backgroundColor = QStringLiteral("#17110c");
    QString surfaceColor = QStringLiteral("#14212c");
    QString surfaceAltColor = QStringLiteral("#1c2e3c");
    QString surfaceSelectedColor = QStringLiteral("#243c4f");
    QString surfaceOffColor = QStringLiteral("#182733");
    QString surfaceLowColor = QStringLiteral("#0f1a24");
    QString borderColor = QStringLiteral("#223546");
    QString borderStrongColor = QStringLiteral("#2c4357");
    QString borderHighlightColor = QStringLiteral("#3b5a73");
    QString textPrimaryColor = QStringLiteral("#e8f1fa");
    QString textSecondaryColor = QStringLiteral("#cfe3ff");
    QString textMutedColor = QStringLiteral("#8aa0b5");
    QString textFaintColor = QStringLiteral("#53697b");
    QString knobColor = QStringLiteral("#cfe3ff");
};

inline QString vixenNormalizeAccent(const QString &value)
{
    const QString a = value.trimmed().toLower();
    if (a == QStringLiteral("blue") || a == QStringLiteral("green") ||
        a == QStringLiteral("violet") || a == QStringLiteral("pink") ||
        a == QStringLiteral("red"))
        return a;
    return QStringLiteral("orange");
}

inline QString vixenNormalizeBackground(const QString &value)
{
    const QString b = value.trimmed().toLower();
    if (b == QStringLiteral("black"))
        return QStringLiteral("black");
    if (b == QStringLiteral("light") || b == QStringLiteral("slate"))
        return QStringLiteral("light");
    return QStringLiteral("accent"); // "accent", legacy "midnight", default
}

inline QString vixenAccentColorFor(const QString &accent)
{
    if (accent == QStringLiteral("blue"))
        return QStringLiteral("#3f8fd2");
    if (accent == QStringLiteral("green"))
        return QStringLiteral("#3daa78");
    if (accent == QStringLiteral("violet"))
        return QStringLiteral("#9a7ad6");
    if (accent == QStringLiteral("pink"))
        return QStringLiteral("#e05a9a");
    if (accent == QStringLiteral("red"))
        return QStringLiteral("#e05a5a");
    return QStringLiteral("#e07030");
}

inline QString vixenMixHex(const QString &a, const QString &b, double bWeight)
{
    const QColor ca(a);
    const QColor cb(b);
    const double t = qBound(0.0, bWeight, 1.0);
    const auto mix = [t](int x, int y) {
        return qBound(0, qRound(x * (1.0 - t) + y * t), 255);
    };
    QColor r(mix(ca.red(), cb.red()), mix(ca.green(), cb.green()), mix(ca.blue(), cb.blue()));
    return r.name();
}

inline QString vixenAccentBackgroundColorFor(const QString &accent)
{
    if (accent == QStringLiteral("blue"))
        return QStringLiteral("#081724");
    if (accent == QStringLiteral("green"))
        return QStringLiteral("#091a13");
    if (accent == QStringLiteral("violet"))
        return QStringLiteral("#130f21");
    if (accent == QStringLiteral("pink"))
        return QStringLiteral("#1b0f1b");
    if (accent == QStringLiteral("red"))
        return QStringLiteral("#1c0e10");
    return QStringLiteral("#17110c");
}

inline QString vixenLightBackgroundColorFor(const QString &accent)
{
    return vixenMixHex(vixenAccentColorFor(accent), QStringLiteral("#ffffff"), 0.90);
}

inline VixenTheme vixenMakeTheme(const QString &rawAccent, const QString &rawBackground)
{
    VixenTheme t;
    t.accentName = vixenNormalizeAccent(rawAccent);
    t.accentColor = vixenAccentColorFor(t.accentName);
    t.backgroundName = vixenNormalizeBackground(rawBackground);
    t.light = (t.backgroundName == QStringLiteral("light"));

    if (t.light) {
        // Bright accent-tinted mode: accent-tinted page, subtly tinted
        // surfaces, accent-tinted control/selected/border shades, dark text.
        t.backgroundColor = vixenLightBackgroundColorFor(t.accentName);
        t.surfaceColor = vixenMixHex(t.accentColor, QStringLiteral("#ffffff"), 0.97);
        t.surfaceAltColor = vixenMixHex(t.accentColor, QStringLiteral("#ffffff"), 0.84);
        t.surfaceSelectedColor = vixenMixHex(t.accentColor, QStringLiteral("#ffffff"), 0.72);
        t.surfaceOffColor = vixenMixHex(t.accentColor, QStringLiteral("#ffffff"), 0.88);
        t.surfaceLowColor = vixenMixHex(t.accentColor, QStringLiteral("#ffffff"), 0.94);
        t.borderColor = vixenMixHex(t.accentColor, QStringLiteral("#c8d1d9"), 0.84);
        t.borderStrongColor = vixenMixHex(t.accentColor, QStringLiteral("#9aa8b5"), 0.76);
        t.borderHighlightColor = vixenMixHex(t.accentColor, QStringLiteral("#7f8f9e"), 0.55);
        t.textPrimaryColor = QStringLiteral("#17212b");
        t.textSecondaryColor = QStringLiteral("#243445");
        t.textMutedColor = QStringLiteral("#5f7284");
        t.textFaintColor = QStringLiteral("#7f8f9e");
        t.knobColor = QStringLiteral("#ffffff");
    } else if (t.backgroundName == QStringLiteral("black")) {
        // Neutral near-black mode with neutral surfaces/text.
        t.backgroundColor = QStringLiteral("#05080b");
        t.surfaceColor = QStringLiteral("#0f1216");
        t.surfaceAltColor = QStringLiteral("#171c22");
        t.surfaceSelectedColor = QStringLiteral("#222a32");
        t.surfaceOffColor = QStringLiteral("#12161b");
        t.surfaceLowColor = QStringLiteral("#0b0e12");
        t.borderColor = QStringLiteral("#242b33");
        t.borderStrongColor = QStringLiteral("#333d47");
        t.borderHighlightColor = QStringLiteral("#46525f");
        t.textPrimaryColor = QStringLiteral("#edf2f7");
        t.textSecondaryColor = QStringLiteral("#cbd6e1");
        t.textMutedColor = QStringLiteral("#8d9aa8");
        t.textFaintColor = QStringLiteral("#5f6c79");
        t.knobColor = QStringLiteral("#edf2f7");
    } else {
        // Accent mode: dark accent-tinted background plus accent-tinted
        // surfaces, controls, selected states and borders — every app card,
        // panel and button must use these baseline palette values.
        t.backgroundColor = vixenAccentBackgroundColorFor(t.accentName);
        t.surfaceColor = vixenMixHex(t.accentColor, QStringLiteral("#12151a"), 0.86);
        t.surfaceAltColor = vixenMixHex(t.accentColor, QStringLiteral("#171b21"), 0.78);
        t.surfaceSelectedColor = vixenMixHex(t.accentColor, QStringLiteral("#1c2128"), 0.68);
        t.surfaceOffColor = vixenMixHex(t.accentColor, QStringLiteral("#12151a"), 0.88);
        t.surfaceLowColor = vixenMixHex(t.accentColor, QStringLiteral("#0d1014"), 0.92);
        t.borderColor = vixenMixHex(t.accentColor, QStringLiteral("#2b3138"), 0.82);
        t.borderStrongColor = vixenMixHex(t.accentColor, QStringLiteral("#3a434d"), 0.72);
        t.borderHighlightColor = vixenMixHex(t.accentColor, QStringLiteral("#4b5662"), 0.60);
        t.textPrimaryColor = QStringLiteral("#f1f5f9");
        t.textSecondaryColor = QStringLiteral("#d4dee8");
        t.textMutedColor = QStringLiteral("#9aa7b4");
        t.textFaintColor = QStringLiteral("#687582");
        t.knobColor = QStringLiteral("#f1f5f9");
    }
    return t;
}
