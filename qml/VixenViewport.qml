// SPDX-License-Identifier: MIT
import QtQuick

/*
 * VixenViewport — shared aspect-aware layout metrics for the shell and every
 * bundled Qt Quick app.
 *
 * The UI is authored in a fixed portrait design space (shell 720x1280,
 * app viewport 720x1214 below the 66 px shell status bar). Those are layout
 * coordinates, not a hard-coded target display resolution. We never stretch
 * that design space: `scale` is a single uniform factor fitted to the current
 * window/viewport, so:
 *
 *  - Portrait displays: fit scale maps the authored layout onto the active
 *    window; narrower/taller panels grow logicalHeight so lists expand.
 *  - High-DPI density scaling: the active screen's reported physical DPI is
 *    compared with the same screen's Qt logical DPI (no fixed reference DPI),
 *    keeping UI elements at a consistent physical density without inflating
 *    past the fitted viewport. The logical canvas grows instead.
 *  - Wide displays: height scale wins; logicalWidth grows (> base).
 *    The shell anchors its phone-width content column in the centre and fills
 *    the outer gutters with the theme background.
 *  - Near-square displays: logicalWidth also grows. Apps that allow horizontal
 *    content spanning use the full logical width; apps that block it stay in
 *    a centred content column (background gutters either side).
 *
 * `horizontalSpan` is the app override:
 *   "allow" — span horizontally when the display is near-square
 *   "block" — always keep the centred content column
 *   "auto"  — same as allow for Vixen apps (safe default)
 *
 * The layout values update immediately on resize or scaling changes (no
 * animated transform/layout interpolation) so text and assets are laid out
 * once at their final pixel size instead of resampling through fractional
 * intermediate scales.
 *
 * AVOID content stretch: callers scale their root design Item uniformly by
 * `scale` and size it with `contentWidth` x `logicalHeight`.
 */
QtObject {
    id: vp

    // Current active window/viewport size in Qt logical pixels.
    property real windowWidth: 0
    property real windowHeight: 0

    // Authored design-space dimensions (layout coordinates, not a target
    // display resolution).
    property real baseWidth: 720
    property real baseHeight: 1280

    // Logical status bar height included in baseHeight (0 for the shell,
    // 66 for apps whose window starts below the status bar).
    property real statusBarHeight: 0

    // App-level horizontal spanning override: "allow" | "block" | "auto".
    property string horizontalSpan: "auto"

    // Aspect ratios within this band are treated as "near 1:1".
    property real nearSquareMin: 0.75
    property real nearSquareMax: 1.35

    // Dynamic DPI scaling (VixenDisplay is a context property in the shell and
    // every bundled app; fall back to the classic fit scale if unavailable).
    property bool autoDpiScaling: (typeof VixenDisplay !== "undefined" && VixenDisplay !== null)
                                  ? VixenDisplay.autoDpiScaling : true
    property real screenDpi: (typeof VixenDisplay !== "undefined" && VixenDisplay !== null)
                             ? VixenDisplay.screenDpi : 0
    property real logicalDpi: (typeof VixenDisplay !== "undefined" && VixenDisplay !== null)
                              ? VixenDisplay.logicalDpi : 0
    property real userScale: (typeof VixenDisplay !== "undefined" && VixenDisplay !== null)
                             ? VixenDisplay.uiScalePercent / 100.0 : 1.0

    // Active Qt device pixel ratio (used to size layered-effect textures).
    property real devicePixelRatio: (typeof VixenDisplay !== "undefined" && VixenDisplay !== null)
                                    ? VixenDisplay.devicePixelRatio : 1.0

    // Fit scale of the authored design space to the currently active window.
    // Guard the very first frame before the window reports its real size.
    readonly property real fitScale: (windowWidth > 0 && windowHeight > 0)
        ? Math.max(0.01, Math.min(windowWidth / baseWidth, windowHeight / baseHeight))
        : 1.0
    // Density ratio from the currently active screen: reported physical DPI
    // over Qt's logical DPI for that same screen. No fixed DPI baseline is
    // assumed; when panels report no distinct density (or scaling is off),
    // the fitted scale is used directly.
    readonly property real detectedDpiScale: (autoDpiScaling
                                               && screenDpi > 0 && logicalDpi > 0
                                               && Math.abs(screenDpi - logicalDpi) > 0.5)
                                              ? screenDpi / logicalDpi : 0
    // Never exceed the fitted viewport; density scaling only prevents
    // physical elements from inflating on panels whose logical DPI differs
    // from their reported physical density.
    readonly property real baseScale: detectedDpiScale > 0
                                      ? Math.min(fitScale, detectedDpiScale)
                                      : fitScale
    readonly property real clampedUserScale: Math.max(0.5, Math.min(2.0, userScale))
    readonly property real targetScale: Math.max(0.01, baseScale * clampedUserScale)
    // Quantized supersampling factor for SVG/raster assets and layered
    // effects. It changes only in 25% steps so rescaling does not reload or
    // re-rasterize artwork on every intermediate fractional scale.
    readonly property real assetScale: Math.max(1.0,
        Math.min(4.0, Math.ceil(targetScale * 4.0) / 4.0))
    readonly property real layerScale: assetScale * Math.max(1.0, devicePixelRatio)
    readonly property real targetLogicalWidth: windowWidth / targetScale
    readonly property real targetLogicalHeight: windowHeight / targetScale

    // Recover the full display aspect ratio.  App windows cover only the area
    // below the shell status bar, whose physical height is statusBarHeight *
    // scale, so adding it back recovers the shell's display aspect ratio.
    readonly property real aspectRatio: statusBarHeight > 0
        ? (windowWidth / Math.max(1, windowHeight + statusBarHeight * targetScale))
        : (windowWidth / Math.max(1, windowHeight))

    readonly property bool nearSquare: aspectRatio >= nearSquareMin
                                        && aspectRatio <= nearSquareMax
    readonly property bool widerThanBase: targetLogicalWidth > baseWidth + 0.5
    readonly property bool tallerThanBase: targetLogicalHeight > baseHeight + 0.5
    readonly property bool tallDisplay: aspectRatio < (baseWidth / (baseHeight + statusBarHeight)) - 0.001
    readonly property bool wideDisplay: aspectRatio > nearSquareMax

    // Horizontal content spanning is used for near-square/portrait displays
    // (including portrait high-DPI panels whose logical width exceeds 720)
    // when the app allows it. Wide landscape displays keep the 720-wide
    // content column anchored in the centre.
    readonly property bool allowHorizontalSpan: widerThanBase && !wideDisplay
        && horizontalSpan !== "block"

    readonly property real targetContentWidth: allowHorizontalSpan
        ? targetLogicalWidth
        : Math.min(targetLogicalWidth, baseWidth)
    readonly property real targetContentX: (targetLogicalWidth - targetContentWidth) / 2

    // Instant layout outputs consumed by the shell/app canvas.
    property real scale: targetScale
    property real logicalWidth: targetLogicalWidth
    property real logicalHeight: targetLogicalHeight
    property real contentWidth: targetContentWidth
    property real contentX: targetContentX
}
