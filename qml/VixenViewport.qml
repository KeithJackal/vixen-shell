// SPDX-License-Identifier: MIT
import QtQuick

/*
 * VixenViewport — shared aspect-aware layout metrics for the shell and every
 * bundled Qt Quick app.
 *
 * The UI is authored in a 720-wide portrait design space (shell 720x1280,
 * app viewport 720x1214 below the 66 px shell status bar).  We never stretch
 * that design space: `scale` is a single uniform factor that fits the base
 * design inside the physical window, so:
 *
 *  - 9:16  (720x1280): scale matches the device, logical size = base size.
 *  - 9:21  (narrow/tall): width scale wins; logicalHeight grows (> base), so
 *    layouts/list viewports expand vertically.
 *  - 16:9  (wide/widen): height scale wins; logicalWidth grows (> base).
 *    The shell anchors its phone-width content column in the centre and fills
 *    the outer gutters with the theme background.
 *  - 1:1   (near square): logicalWidth also grows.  Apps that allow horizontal
 *    content spanning use the full logical width; apps that block it stay in
 *    a centred 720-wide column (background gutters either side).
 *
 * `horizontalSpan` is the app override:
 *   "allow" — span horizontally when the display is near-square
 *   "block" — always keep the 720-wide centred content column
 *   "auto"  — same as allow for Vixen apps (safe default)
 *
 * The target* values are instant; the exposed layout values (scale,
 * logicalWidth/Height, contentWidth/X) animate smoothly toward them for a
 * slight transition when the shell window is resized (disable during initial
 * bring-up via `transitionsEnabled: false`, then enable once ready).
 *
 * AVOID content stretch: callers scale their root design Item uniformly by
 * `scale` and size it with `contentWidth` x `logicalHeight`.
 */
QtObject {
    id: vp

    // Physical window size (pixels).
    property real windowWidth: 720
    property real windowHeight: 1280

    // Design-space base dimensions.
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

    // Smooth transition for layout scaling changes (live window resize).
    property bool transitionsEnabled: true
    property int transitionDuration: 170

    readonly property real targetScale: Math.max(0.01,
        Math.min(windowWidth / baseWidth, windowHeight / baseHeight))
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

    // Horizontal content spanning is only used for near-square displays and
    // only when the app allows it.  Wide displays always anchor the 720-wide
    // content column in the centre.
    readonly property bool allowHorizontalSpan: widerThanBase && nearSquare
        && horizontalSpan !== "block"

    readonly property real targetContentWidth: allowHorizontalSpan
        ? targetLogicalWidth
        : Math.min(targetLogicalWidth, baseWidth)
    readonly property real targetContentX: (targetLogicalWidth - targetContentWidth) / 2

    // Animated outputs consumed by the shell/app canvas (Behavior smooths
    // live window-resize changes; initial sync happens with transitions off).
    property real scale: targetScale
    property real logicalWidth: targetLogicalWidth
    property real logicalHeight: targetLogicalHeight
    property real contentWidth: targetContentWidth
    property real contentX: targetContentX

    Behavior on scale {
        enabled: vp.transitionsEnabled && vp.transitionDuration > 0
        NumberAnimation { duration: vp.transitionDuration; easing.type: Easing.OutCubic }
    }
    Behavior on logicalWidth {
        enabled: vp.transitionsEnabled && vp.transitionDuration > 0
        NumberAnimation { duration: vp.transitionDuration; easing.type: Easing.OutCubic }
    }
    Behavior on logicalHeight {
        enabled: vp.transitionsEnabled && vp.transitionDuration > 0
        NumberAnimation { duration: vp.transitionDuration; easing.type: Easing.OutCubic }
    }
    Behavior on contentWidth {
        enabled: vp.transitionsEnabled && vp.transitionDuration > 0
        NumberAnimation { duration: vp.transitionDuration; easing.type: Easing.OutCubic }
    }
    Behavior on contentX {
        enabled: vp.transitionsEnabled && vp.transitionDuration > 0
        NumberAnimation { duration: vp.transitionDuration; easing.type: Easing.OutCubic }
    }
}
