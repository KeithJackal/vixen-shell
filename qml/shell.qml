// SPDX-License-Identifier: MIT
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.VirtualKeyboard
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell
import QtQuick.Effects
import "qml"
import "qml/VixenMotion.js" as VixenMotion

/*
 * Vixen mobile shell — Qt Wayland compositor UI (720x1280, status bar 66px).
 *
 * Layers (z order): home/back-reveal/placeholder/surfaces (0, declaration
 * order), status bar (20), back-edge MouseArea (45), home-edge MouseArea (46),
 * Quick Settings (70), virtual keyboard InputPanel (99), OSDs (110), lock
 * screen (150), power menu (160).
 *
 * Compositor/backend state lives in the root Window properties below; helper
 * functions goHome()/handleBack()/lockAndSleep()/handlePower*() drive app and
 * power transitions. Gesture animations are solid card translations (no fade
 * or scale) matching the shell design; the internal-back chevron/backing is
 * drawn behind the sliding app surface in globalBackReveal.
 *
 * Asset paths are resolved through VixenSystem.dataDirUrl (VixenPaths in C++),
 * so the same QML runs from /opt/vixen-qt on the YMP-A1 device or from a
 * standalone install prefix. The app tile commands retain the historical
 * /opt/vixen-qt/apps/... form; VixenSystem::launchApp() rewrites that prefix to
 * the resolved data directory. See docs/ARCHITECTURE.md for the full state
 * machine and docs/APPS.md for the app control protocol.
 */
WaylandCompositor {
    id: compositor
    socketName: "wayland-vixen"

    ListModel { id: shellSurfaces }

    WaylandOutput {
        id: output
        compositor: compositor
        sizeFollowsWindow: true

        window: Window {
            id: root
            width: 720
            height: 1280
            // Keep the native framebuffer splash visible while the large QML
            // scene graph is still being created; show the window only after
            // the splash overlay is ready so there is no black gap.
            visible: false
            color: root.backgroundColor

            property string activeApp: ""
            property string activeAppId: ""
            property bool appHasSurface: false
            property bool appHasContent: false
            property string appLaunchError: ""
            property var surfaceModel: shellSurfaces
            property var surfaceToplevels: []
            property real backDragX: 0
            property bool backGestureActive: false
            property bool backAnimating: false
            property bool backCompleting: false
            property bool backInternal: false
            property bool backIgnored: false
            property real backInternalDragX: 0
            property real internalBackOpacity: 1
            property real homeDragY: 0
            property bool homeGestureActive: false
            property bool homeAnimating: false
            property bool homeCompleting: false
            readonly property real homeTravel: root.logicalHeight - 66
            readonly property real homeProgress: Math.max(0, Math.min(1, root.homeDragY / root.homeTravel))
            property bool keyboardOpen: false
            property bool keyboardClosing: false
            readonly property real backProgress: Math.max(0, Math.min(1, root.backDragX / root.logicalWidth))
            property string clockText: Qt.formatTime(new Date(), "HH:mm")
            property string dateText: Qt.formatDate(new Date(), "dddd, d MMMM")
            property string greetingText: root.greetingForHour(new Date().getHours())
            property bool quickSettingsOpen: false
            property bool locked: false
            property real lockDragY: 0
            property bool lockAnimating: false
            property bool lockCompleting: false
            property bool powerMenuOpen: false
            property bool volumeOsdVisible: false
            property bool mediaOsdVisible: false
            property string mediaOsdAction: "playpause"
            readonly property bool powerConnected: VixenSystem.powerSource === "USB"
                                                     || VixenSystem.powerSource === "AC"
            readonly property bool batteryCharging: VixenSystem.batteryStatus.toLowerCase() === "charging"
            readonly property bool chargeBoltVisible: root.powerConnected && root.batteryCharging
            property real appBackdropOpacity: 0
            property color accentColor: VixenSystem.accentColor
            readonly property string accentName: VixenSystem.accentName
            readonly property string dataDirUrl: VixenSystem.dataDirUrl
            readonly property bool isLight: VixenSystem.isLight
            property color backgroundColor: VixenSystem.backgroundColor
            property color surfaceColor: VixenSystem.surfaceColor
            property color surfaceAltColor: VixenSystem.surfaceAltColor
            property color surfaceSelectedColor: VixenSystem.surfaceSelectedColor
            property color surfaceOffColor: VixenSystem.surfaceOffColor
            property color surfaceLowColor: VixenSystem.surfaceLowColor
            property color borderColor: VixenSystem.borderColor
            property color borderStrongColor: VixenSystem.borderStrongColor
            property color borderHighlightColor: VixenSystem.borderHighlightColor
            property color textPrimaryColor: VixenSystem.textPrimaryColor
            property color textSecondaryColor: VixenSystem.textSecondaryColor
            property color textMutedColor: VixenSystem.textMutedColor
            property color textFaintColor: VixenSystem.textFaintColor
            property color knobColor: VixenSystem.knobColor
            // Dynamic aspect-aware scaling (shared VixenViewport). The shell
            // design space is 720x1280; apps use 720x1214 below the status bar.
            // Override "block" to keep a centred 720-wide column near 1:1.
            property string vixenHorizontalSpan: "allow"
            property bool uiReady: false
            VixenViewport {
                id: vp
                windowWidth: 720
                windowHeight: 1280
                baseWidth: 720
                baseHeight: 1280
                statusBarHeight: 0
                horizontalSpan: root.vixenHorizontalSpan
                transitionsEnabled: root.uiReady
            }
            readonly property real uiScale: vp.scale
            readonly property real logicalWidth: vp.logicalWidth
            readonly property real logicalHeight: vp.logicalHeight
            readonly property real contentWidth: vp.contentWidth
            readonly property real contentX: vp.contentX
            readonly property real displayAspect: vp.aspectRatio
            readonly property real verticalExtra: Math.max(0, root.logicalHeight - 1280)
            readonly property real statusBarHeightLogical: 66
            readonly property real statusBarPx: root.statusBarHeightLogical * root.uiScale
            // Use the instant target scale for Wayland surface geometry so
            // clients are configured to the exact physical viewport while the
            // shell chrome eases to its new scale.
            readonly property real targetStatusBarPx: root.statusBarHeightLogical * vp.targetScale
            readonly property real appViewportY: Math.round(root.targetStatusBarPx)
            readonly property real appViewportHeight: Math.max(1, root.height - root.appViewportY)
            readonly property string wallpaperSource: VixenSystem.wallpaperSource
            property bool splashActive: false
            property bool shellRevealed: false
            property bool bootSequenceStarted: false
            property real lockChevronOffset: 0
            property real lockHintOpacity: 1
            property real lockHintOffset: 0
            property real lockChargeOpacity: 0
            property real lockChargeOffset: 28
            Behavior on accentColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on backgroundColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on surfaceColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on surfaceAltColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on surfaceSelectedColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on surfaceOffColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on surfaceLowColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on borderColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on borderStrongColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on borderHighlightColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on textPrimaryColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on textSecondaryColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on textMutedColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on textFaintColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
            Behavior on knobColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }

            function accentTint(alpha) {
                return Qt.rgba(root.accentColor.r, root.accentColor.g, root.accentColor.b, alpha)
            }

            function themedIcon(name) {
                if (root.isLight)
                    return root.dataDirUrl + "/icons/" + name.replace(".svg", "-" + root.accentName + ".svg")
                return root.dataDirUrl + "/icons/" + name
            }

            function greetingForHour(hour) {
                if (hour >= 5 && hour < 12)
                    return "Good morning"
                if (hour >= 12 && hour < 17)
                    return "Good afternoon"
                if (hour >= 17 && hour < 22)
                    return "Good evening"
                return "Good night"
            }

            function updateClock() {
                var now = new Date()
                root.clockText = Qt.formatTime(now, "HH:mm")
                root.dateText = Qt.formatDate(now, "dddd, d MMMM")
                root.greetingText = root.greetingForHour(now.getHours())
            }

            function prepareBootSequence() {
                if (root.bootSequenceStarted)
                    return
                root.bootSequenceStarted = true
                if (VixenSystem.bootLogs) {
                    root.splashActive = false
                    root.shellRevealed = true
                    return
                }
                root.splashActive = true
                root.shellRevealed = false
                root.lockChevronOffset = 0
                bootSplash.opacity = 1
                shellRoot.opacity = 0
                bootSplashText.opacity = 0
                bootLoader.opacity = 0
                bootLoader.loaderRunning = false
            }

            function startBootSequence() {
                if (!root.splashActive)
                    return
                splashTextTimer.restart()
                splashRevealTimer.restart()
            }

            function resetLockHint() {
                lockHintTimer.stop()
                lockHintSwapAnim.stop()
                root.lockHintOpacity = 1
                root.lockHintOffset = 0
                root.lockChargeOpacity = 0
                root.lockChargeOffset = 28
            }

            function startLockIntro() {
                lockChevronJumpAnim.stop()
                root.lockChevronOffset = 0
                root.resetLockHint()
                lockChevronJumpAnim.restart()
                // Chevron jump is 150 + 280 = 430 ms; keep the swipe hint for
                // that animation plus 2 seconds, then swap to charge state.
                lockHintTimer.restart()
            }

            onLockedChanged: {
                if (root.locked && VixenSystem.screenOn)
                    root.startLockIntro()
                else if (!root.locked)
                    root.resetLockHint()
            }

            Component.onCompleted: {
                root.syncViewportSize()
                root.prepareBootSequence()
                root.visible = true
                Qt.callLater(root.startBootSequence)
                Qt.callLater(function() { root.uiReady = true })
            }

            onFrameSwapped: {
                VixenSystem.notifyFirstFrame()
                // In bootLogs mode there is no splash animation; the shell is
                // fully up at the first swapped frame. In normal boot the
                // splash animation calls notifyBootComplete when it finishes.
                if (!root.splashActive)
                    VixenSystem.notifyBootComplete()
            }

            function openQuickSettings() {
                root.quickSettingsOpen = true
                brightnessSlider.value = VixenSystem.screenBrightnessPercent
                brightnessSlider.shownValue = brightnessSlider.targetValue
            }

            function closeQuickSettings() {
                root.quickSettingsOpen = false
            }

            function launchAppFromTile(title, appId, command) {
                root.appLaunchError = ""
                root.appHasSurface = false
                root.appHasContent = false
                if (command && command.length > 0) {
                    root.activeApp = title
                    root.activeAppId = appId
                    if (!VixenSystem.launchApp(appId, command))
                        root.appLaunchError = "Could not start " + title
                } else {
                    if (VixenSystem.appRunning)
                        VixenSystem.stopApp()
                    root.activeApp = title
                    root.activeAppId = ""
                }
            }

            function animateAppBackdrop(show) {
                appBackdropAnim.stop()
                appBackdropAnim.to = show ? 1 : 0
                appBackdropAnim.restart()
            }

            function goHome(hideBackdropImmediately) {
                backAnim.stop()
                homeAnim.stop()
                backInternalAnim.stop()
                backInternalOpacityAnim.stop()
                root.backInternalDragX = 0
                root.internalBackOpacity = 1
                root.activeApp = ""
                root.activeAppId = ""
                root.appHasSurface = false
                root.appHasContent = false
                root.appLaunchError = ""
                root.backDragX = 0
                root.backGestureActive = false
                root.backAnimating = false
                root.backCompleting = false
                root.backInternal = false
                root.backIgnored = false
                root.homeDragY = 0
                root.homeGestureActive = false
                root.homeAnimating = false
                root.homeCompleting = false
                if (VixenSystem.appRunning)
                    VixenSystem.exitApp()
                if (hideBackdropImmediately === true) {
                    appBackdropAnim.stop()
                    root.appBackdropOpacity = 0
                }
            }

            function lockAndSleep() {
                var lockWasVisible = root.locked && VixenSystem.screenOn
                lockAnim.stop()
                lockSleepHideTimer.stop()
                root.quickSettingsOpen = false
                root.volumeOsdVisible = false
                root.mediaOsdVisible = false
                root.powerMenuOpen = false
                root.lockAnimating = false
                root.lockCompleting = false
                root.lockDragY = 0
                // Fade out the surface that is already in front instead of
                // swapping UI during the fade: keep the lock screen if it is
                // visible, otherwise keep Home/app visible and only show the
                // lock screen when waking again.
                root.locked = lockWasVisible
                VixenSystem.screenOff()
                if (lockWasVisible)
                    lockSleepHideTimer.restart()
            }

            function handlePowerShortPress() {
                if (!VixenSystem.screenOn) {
                    lockAnim.stop()
                    lockSleepHideTimer.stop()
                    root.lockDragY = 0
                    root.lockAnimating = false
                    root.lockCompleting = false
                    root.powerMenuOpen = false
                    VixenSystem.screenWake()
                    root.locked = true
                } else {
                    root.lockAndSleep()
                }
            }

            function handlePowerLongPress() {
                if (!VixenSystem.screenOn) {
                    lockAnim.stop()
                    lockSleepHideTimer.stop()
                    root.lockDragY = 0
                    root.lockAnimating = false
                    root.lockCompleting = false
                    VixenSystem.screenWake()
                    root.locked = true
                }
                root.powerMenuOpen = true
            }

            function handleBack() {
                var mode = VixenSystem.appBackMode()
                if (mode === 2) {
                    backAnim.stop()
                    backInternalOpacityAnim.stop()
                    root.backDragX = 0
                    root.internalBackOpacity = 1
                    root.backGestureActive = false
                    root.backAnimating = false
                    root.backCompleting = false
                    root.backInternal = false
                    root.backIgnored = true
                    return
                }
                if (VixenSystem.appGoBack()) {
                    backAnim.stop()
                    backInternalAnim.stop()
                    backInternalOpacityAnim.stop()
                    root.backInternalDragX = 0
                    root.internalBackOpacity = 1
                    root.backDragX = 0
                    root.backGestureActive = false
                    root.backAnimating = false
                    root.backCompleting = false
                    root.backInternal = false
                    root.backIgnored = false
                    return
                }
                backInternalOpacityAnim.stop()
                root.internalBackOpacity = 1
                root.backDragX = 0
                root.goHome(true)
            }

            function removeAppSurface(index) {
                var remaining = shellSurfaces.count - 1
                if (remaining <= 0) {
                    root.appHasSurface = false
                    root.appHasContent = false
                }
                if (index >= 0 && index < root.surfaceToplevels.length) {
                    var list = root.surfaceToplevels.slice()
                    list.splice(index, 1)
                    root.surfaceToplevels = list
                }
                shellSurfaces.remove(index)
            }

            function showVolumeOsd() {
                root.mediaOsdVisible = false
                root.volumeOsdVisible = true
                volumeOsdTimer.restart()
            }

            function showMediaOsd(action) {
                root.mediaOsdAction = action
                root.volumeOsdVisible = false
                root.mediaOsdVisible = true
                mediaOsdTimer.restart()
            }

            onActiveAppChanged: {
                if (root.activeApp === "Music") {
                    root.volumeOsdVisible = false
                    root.mediaOsdVisible = false
                }
                if (root.activeApp !== "")
                    root.animateAppBackdrop(true)
                else
                    root.animateAppBackdrop(false)
            }

            // Tell every Wayland app the current full app viewport size (the
            // area below the scaled status bar). Apps apply the same uniform
            // VixenViewport scaling/centring rules locally, so their content
            // never stretches even when the compositor window is resized.
            function configureToplevel(toplevel) {
                if (!toplevel)
                    return
                var w = Math.max(1, Math.round(root.width))
                var h = Math.max(1, Math.round(root.appViewportHeight))
                toplevel.sendConfigure(Qt.size(w, h), [])
            }

            function reconfigureSurfaces() {
                for (var i = 0; i < root.surfaceToplevels.length; ++i)
                    root.configureToplevel(root.surfaceToplevels[i])
            }

            function syncViewportSize() {
                if (vp.windowWidth !== root.width)
                    vp.windowWidth = root.width
                if (vp.windowHeight !== root.height)
                    vp.windowHeight = root.height
            }

            onWidthChanged: {
                root.syncViewportSize()
                root.reconfigureSurfaces()
            }
            onHeightChanged: {
                root.syncViewportSize()
                root.reconfigureSurfaces()
            }

            Timer {
                id: clockTimer
                interval: 60000 - (Date.now() % 60000) + 50
                repeat: false
                running: true
                onTriggered: {
                    root.updateClock()
                    interval = 60000 - (Date.now() % 60000) + 50
                    restart()
                }
            }

            Timer {
                id: volumeOsdTimer
                interval: 1400
                onTriggered: root.volumeOsdVisible = false
            }

            Timer {
                id: mediaOsdTimer
                interval: 1400
                onTriggered: root.mediaOsdVisible = false
            }

            NumberAnimation {
                id: appBackdropAnim
                target: root
                property: "appBackdropOpacity"
                duration: 180
                easing.type: Easing.InOutCubic
            }

            Timer {
                id: splashTextTimer
                interval: 550
                repeat: false
                onTriggered: {
                    bootTextAnim.restart()
                    splashLoaderTimer.restart()
                }
            }

            Timer {
                id: splashLoaderTimer
                interval: 280
                repeat: false
                onTriggered: {
                    bootLoaderFadeAnim.restart()
                    bootLoader.loaderRunning = true
                }
            }

            Timer {
                id: splashRevealTimer
                interval: 1700
                repeat: false
                onTriggered: bootRevealAnim.restart()
            }

            NumberAnimation {
                id: bootTextAnim
                target: bootSplashText
                property: "opacity"
                from: 0
                to: 1
                duration: 650
                easing.type: Easing.OutCubic
            }

            NumberAnimation {
                id: bootLoaderFadeAnim
                target: bootLoader
                property: "opacity"
                from: 0
                to: 1
                duration: 300
                easing.type: Easing.OutCubic
            }

            ParallelAnimation {
                id: bootRevealAnim
                NumberAnimation {
                    target: bootSplash
                    property: "opacity"
                    from: 1
                    to: 0
                    duration: 450
                    easing.type: Easing.InOutCubic
                }
                NumberAnimation {
                    target: shellRoot
                    property: "opacity"
                    from: 0
                    to: 1
                    duration: 450
                    easing.type: Easing.InOutCubic
                }
                onFinished: {
                    root.splashActive = false
                    root.shellRevealed = true
                    bootLoader.loaderRunning = false
                    VixenSystem.notifyBootComplete()
                }
            }

            SequentialAnimation {
                id: lockChevronJumpAnim
                NumberAnimation {
                    target: root
                    property: "lockChevronOffset"
                    from: 0
                    to: -16
                    duration: 150
                    easing.type: Easing.OutQuad
                }
                NumberAnimation {
                    target: root
                    property: "lockChevronOffset"
                    from: -16
                    to: 0
                    duration: 280
                    easing.type: Easing.OutBounce
                }
            }

            Timer {
                id: lockHintTimer
                interval: 2430
                repeat: false
                onTriggered: {
                    if (root.locked && VixenSystem.screenOn)
                        lockHintSwapAnim.restart()
                }
            }

            ParallelAnimation {
                id: lockHintSwapAnim
                NumberAnimation {
                    target: root
                    property: "lockHintOpacity"
                    from: 1
                    to: 0
                    duration: 380
                    easing.type: Easing.InOutCubic
                }
                NumberAnimation {
                    target: root
                    property: "lockHintOffset"
                    from: 0
                    to: -28
                    duration: 380
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    target: root
                    property: "lockChargeOpacity"
                    from: 0
                    to: 1
                    duration: 380
                    easing.type: Easing.InOutCubic
                }
                NumberAnimation {
                    target: root
                    property: "lockChargeOffset"
                    from: 28
                    to: 0
                    duration: 380
                    easing.type: Easing.OutCubic
                }
            }

            Timer {
                id: keyboardHideTimer
                interval: 260
                onTriggered: root.keyboardClosing = false
            }

            NumberAnimation {
                id: backAnim
                target: root
                property: "backDragX"
                duration: 260
                easing.type: Easing.OutCubic
            }

            NumberAnimation {
                id: backInternalAnim
                target: root
                property: "backInternalDragX"
                duration: 140
                easing.type: Easing.OutCubic
            }

            NumberAnimation {
                id: backInternalOpacityAnim
                target: root
                property: "internalBackOpacity"
                to: 1
                duration: VixenMotion.contextBackFadeDuration
                easing.type: Easing.OutCubic
            }

            Timer {
                id: backCompleteTimer
                interval: 280
                onTriggered: {
                    root.backAnimating = false
                    root.backCompleting = false
                    root.backGestureActive = false
                    root.goHome(true)
                    root.backDragX = 0
                }
            }

            Timer {
                id: backSnapTimer
                interval: 280
                onTriggered: {
                    root.backAnimating = false
                    root.backGestureActive = false
                    root.backDragX = 0
                }
            }

            NumberAnimation {
                id: homeAnim
                target: root
                property: "homeDragY"
                duration: 260
                easing.type: Easing.OutCubic
            }

            Timer {
                id: homeCompleteTimer
                interval: 280
                onTriggered: {
                    root.homeAnimating = false
                    root.homeCompleting = false
                    root.goHome()
                }
            }

            Timer {
                id: homeSnapTimer
                interval: 280
                onTriggered: {
                    root.homeAnimating = false
                    root.homeCompleting = false
                    root.homeGestureActive = false
                    root.homeDragY = 0
                }
            }

            NumberAnimation {
                id: lockAnim
                target: root
                property: "lockDragY"
                duration: 240
                easing.type: Easing.OutCubic
            }

            Timer {
                id: lockSleepHideTimer
                interval: 260
                onTriggered: {
                    if (!VixenSystem.screenOn) {
                        root.lockAnimating = false
                        root.lockCompleting = false
                        root.locked = false
                        root.lockDragY = 0
                    }
                }
            }

            Timer {
                id: lockCompleteTimer
                interval: 260
                onTriggered: {
                    root.lockAnimating = false
                    root.lockCompleting = false
                    root.locked = false
                    root.lockDragY = 0
                    VixenSystem.screenWake()
                }
            }

            Timer {
                id: lockSnapTimer
                interval: 260
                onTriggered: {
                    root.lockAnimating = false
                    root.lockCompleting = false
                    root.lockDragY = 0
                }
            }

            Connections {
                target: VixenSystem
                function onVolumeKey() {
                    root.showVolumeOsd()
                }
                function onMediaKey(action) {
                    root.showMediaOsd(action)
                }
                function onPowerKey() {
                    root.handlePowerShortPress()
                }
                function onPowerLongPressed() {
                    root.handlePowerLongPress()
                }
                function onIdleTimeout() {
                    if (VixenSystem.screenOn)
                        root.lockAndSleep()
                }
                function onScreenOnChanged() {
                    if (VixenSystem.screenOn) {
                        root.updateClock()
                        if (root.locked)
                            root.startLockIntro()
                    } else {
                        root.resetLockHint()
                    }
                }
                function onAppFinished(id, exitCode) {
                    if (root.activeAppId === id) {
                        root.activeApp = ""
                        root.activeAppId = ""
                        root.appHasSurface = false
                        root.appHasContent = false
                        root.appLaunchError = ""
                    }
                }
                function onAppSwitchRequested(id, title) {
                    root.appLaunchError = ""
                    root.appHasSurface = false
                    root.appHasContent = false
                    root.activeApp = title
                    root.activeAppId = id
                }
                function onAppSwitchFailed(message) {
                    root.activeApp = ""
                    root.activeAppId = ""
                    root.appHasSurface = false
                    root.appHasContent = false
                    root.appLaunchError = message
                }
            }

            // Reusable now-playing ticker (Home Music shortcut and lock screen).
            // Shows title · album; static when it fits, otherwise seamless loop
            // with both ends alpha-faded.
            component NowPlayingTicker: Item {
                id: ticker
                property string tickerTitle: VixenSystem.nowPlayingTitle
                property string tickerAlbum: VixenSystem.nowPlayingAlbum
                property int tickerGap: 72
                readonly property real contentWidth: copy1.childrenRect.width
                readonly property bool overflow: contentWidth > tContent.width
                visible: VixenSystem.nowPlayingVisible

                function restartTicker() {
                    tickerScroll.stop()
                    tickerTrack.x = 0
                    if (!visible || !overflow)
                        return
                    tickerScroll.from = 0
                    tickerScroll.to = -(contentWidth + tickerGap)
                    tickerScroll.duration = Math.max(2400, Math.round((contentWidth + tickerGap) / 44 * 1000))
                    tickerScroll.start()
                }

                onVisibleChanged: restartTicker()
                onWidthChanged: restartTicker()
                onContentWidthChanged: restartTicker()
                Component.onCompleted: restartTicker()

                Connections {
                    target: VixenSystem
                    function onNowPlayingChanged() {
                        Qt.callLater(ticker.restartTicker)
                    }
                }

                Item {
                    id: tContent
                    anchors.fill: parent
                    clip: true
                    layer.enabled: true
                    layer.effect: MultiEffect {
                        maskEnabled: ticker.overflow
                        maskSource: tMask
                        maskThresholdMin: 0.5
                        maskSpreadAtMin: 1.0
                        autoPaddingEnabled: false
                    }

                    Item {
                        id: tickerViewport
                        anchors.fill: parent
                        clip: true

                        Row {
                            id: tickerTrack
                            anchors.verticalCenter: parent.verticalCenter
                            x: 0
                            spacing: ticker.tickerGap

                            Row {
                                id: copy1
                                spacing: 12
                                Text {
                                    text: ticker.tickerTitle
                                    color: root.textPrimaryColor
                                    font.pixelSize: 28
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "·"
                                    color: root.accentColor
                                    font.pixelSize: 28
                                }
                                Text {
                                    text: ticker.tickerAlbum
                                    color: root.textSecondaryColor
                                    font.pixelSize: 28
                                }
                            }
                            Row {
                                id: copy2
                                visible: ticker.overflow
                                spacing: 12
                                Text {
                                    text: ticker.tickerTitle
                                    color: root.textPrimaryColor
                                    font.pixelSize: 28
                                }
                                Text {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "·"
                                    color: root.accentColor
                                    font.pixelSize: 28
                                }
                                Text {
                                    text: ticker.tickerAlbum
                                    color: root.textSecondaryColor
                                    font.pixelSize: 28
                                }
                            }
                        }
                    }

                    NumberAnimation {
                        id: tickerScroll
                        target: tickerTrack
                        property: "x"
                        loops: Animation.Infinite
                        easing.type: Easing.Linear
                    }
                }

                Item {
                    id: tMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    Rectangle {
                        anchors.fill: parent
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: "#00000000" }
                            GradientStop { position: 0.06; color: "#ffffffff" }
                            GradientStop { position: 0.94; color: "#ffffffff" }
                            GradientStop { position: 1.0; color: "#00000000" }
                        }
                    }
                }
            }

            // Opaque full-window backdrop: guarantees the shell surface has
            // a solid theme colour on desktop compositors even when GPU/alpha
            // buffers are involved.
            Rectangle {
                id: rootBackground
                z: -100
                anchors.fill: parent
                color: root.backgroundColor
            }

            // Non-visual opacity holder shared by the shell layers for the boot
            // crossfade. Visual layers are split so physical-resolution app
            // surfaces sit between the Home/backdrop layer and the overlays.
            Item {
                id: shellRoot
                visible: false
                opacity: root.shellRevealed ? 1 : 0
            }

            // Back layer: wallpaper, app backdrop, Home, back reveal, placeholder.
            Item {
                id: backStage
                z: 0
                x: root.contentX * root.uiScale
                y: 0
                width: root.contentWidth
                height: root.logicalHeight
                scale: root.uiScale
                transformOrigin: Item.TopLeft
                opacity: shellRoot.opacity
                enabled: !root.splashActive

            // Home/status-bar wallpaper (lock screen draws its own copy so it
            // covers the Home widgets while visible and slides with unlock).
            Item {
                id: shellWallpaper
                anchors.fill: parent
                visible: root.wallpaperSource !== ""
                         && (root.activeApp === "" || root.backGestureActive || root.homeGestureActive)
                         && (!root.locked || root.lockDragY > 0.5 || root.lockAnimating)

                Image {
                    anchors.fill: parent
                    source: root.wallpaperSource
                    sourceSize.width: root.logicalWidth
                    sourceSize.height: root.logicalHeight
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
                Rectangle {
                    anchors.fill: parent
                    color: root.backgroundColor
                    opacity: root.isLight ? 0.55 : 0.42
                }
            }

            // App background stretched behind the status bar. It follows the
            // app during back gestures; the status bar itself stays transparent.
            // On home gesture completion it remains in place and fades out.
            Rectangle {
                id: appBackdrop
                z: 10
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: root.statusBarHeightLogical
                color: root.backgroundColor
                opacity: root.appBackdropOpacity
                visible: opacity > 0
                transform: Translate {
                    x: (root.activeApp !== "" && root.backGestureActive ? root.backDragX : 0)
                       + root.backInternalDragX
                }
            }

            // Home screen
            Item {
                id: home
                anchors.top: parent.top
                anchors.topMargin: root.statusBarHeightLogical
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                visible: root.activeApp === "" || root.backGestureActive || root.homeGestureActive || opacity > 0
                opacity: (root.activeApp === "" || root.backGestureActive || root.homeGestureActive) ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }

                Column {
                    id: homeHeader
                    anchors.top: parent.top
                    anchors.topMargin: 24 + root.verticalExtra * 0.20
                    anchors.left: parent.left
                    anchors.leftMargin: 32
                    anchors.right: parent.right
                    anchors.rightMargin: 32
                    spacing: 0

                    Text {
                        text: root.greetingText
                        color: root.textSecondaryColor
                        font.pixelSize: 28
                    }

                    Text {
                        text: root.clockText
                        color: root.textPrimaryColor
                        font.pixelSize: 128
                        font.weight: Font.Light
                    }

                    Text {
                        text: root.dateText
                        color: root.accentColor
                        font.pixelSize: 30
                    }
                }

                Column {
                    id: appList
                    anchors.top: homeHeader.bottom
                    anchors.topMargin: 42 + root.verticalExtra * 0.15
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: 32
                    anchors.rightMargin: 32
                    spacing: 12 + root.verticalExtra * 0.08

                    Repeater {
                        // Tile commands keep the device path form; launchApp()
                        // resolves the /opt/vixen-qt/ prefix to VixenSystem.dataDir.
                        model: ListModel {
                            ListElement { title: "Music"; icon: "app-music"; appId: "music"; command: "/opt/vixen-qt/apps/vixen-music" }
                            ListElement { title: "Files"; icon: "app-files"; appId: "files"; command: "/opt/vixen-qt/apps/vixen-files" }
                            ListElement { title: "Browser"; icon: "app-browser"; appId: "browser"; command: "/opt/vixen-qt/apps/vixen-browser" }
                            ListElement { title: "Notes"; icon: "app-notes"; appId: "notes"; command: "/opt/vixen-qt/apps/vixen-notes" }
                            ListElement { title: "Settings"; icon: "app-settings"; appId: "settings"; command: "/opt/vixen-qt/apps/vixen-settings" }
                            ListElement { title: "Terminal"; icon: "app-terminal"; appId: "terminal"; command: "/opt/vixen-qt/apps/vixen-terminal" }
                        }

                        Item {
                            id: appRow
                            width: appList.width
                            height: 92
                            opacity: rowMouse.pressed ? 0.55 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 90 } }

                            Image {
                                id: appIcon
                                anchors.left: parent.left
                                anchors.leftMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: 42
                                height: 42
                                source: root.dataDirUrl + "/icons/apps/" + icon + "-" + root.accentName + ".svg"
                                sourceSize.width: 42
                                sourceSize.height: 42
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }

                            Text {
                                anchors.left: appIcon.right
                                anchors.leftMargin: 24
                                anchors.right: rowChevron.left
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !(appId === "music" && VixenSystem.nowPlayingVisible)
                                text: title
                                color: root.textPrimaryColor
                                font.pixelSize: 33
                                elide: Text.ElideRight
                            }

                            NowPlayingTicker {
                                id: musicTicker
                                anchors.left: appIcon.right
                                anchors.leftMargin: 24
                                anchors.right: rowChevron.left
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                height: 64
                                visible: appId === "music" && home.visible && VixenSystem.nowPlayingVisible
                            }

                            Text {
                                id: rowChevron
                                anchors.right: parent.right
                                anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                text: "\u203a"
                                color: root.accentColor
                                opacity: 0.55
                                font.pixelSize: 34
                            }

                            MouseArea {
                                id: rowMouse
                                anchors.fill: parent
                                onClicked: {
                                    root.launchAppFromTile(title, appId, command)
                                }
                            }
                        }
                    }
                }

            }

            // Global in-app back gesture backing + chevron (revealed behind
            // the sliding app surface while an app handles back internally).
            Item {
                id: globalBackReveal
                anchors.fill: parent
                visible: root.backInternalDragX > 0.5

                Rectangle {
                    x: root.backInternalDragX / 2 - width / 2
                    y: root.statusBarHeightLogical + (root.logicalHeight - root.statusBarHeightLogical) / 2 - height / 2
                    width: 92
                    height: 92
                    radius: 46
                    color: root.surfaceColor
                    border.color: root.borderColor
                    border.width: 1
                    opacity: Math.min(1.0, root.backInternalDragX / 104)

                    Image {
                        anchors.centerIn: parent
                        width: 34
                        height: 58
                        source: root.dataDirUrl + "/icons/back-chevron-" + root.accentName + ".svg"
                        sourceSize.width: 34
                        sourceSize.height: 58
                        smooth: true
                    }
                }
            }

            // Placeholder app view shown until a real Wayland app surfaces.
            Rectangle {
                anchors.top: parent.top
                anchors.topMargin: root.statusBarHeightLogical
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                visible: opacity > 0 || (root.activeApp !== "" && !root.appHasContent)
                opacity: (root.activeApp !== "" && !root.appHasContent) ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                color: root.backgroundColor
                transform: [
                    Translate {
                        x: (root.activeApp !== "" && root.backGestureActive ? root.backDragX : 0) + root.backInternalDragX
                        y: root.homeGestureActive ? -root.homeDragY : 0
                    },
                    Scale {
                        origin.x: root.logicalWidth / 2
                        origin.y: root.logicalHeight - root.statusBarHeightLogical
                        xScale: 1.0
                        yScale: 1.0 - (root.homeGestureActive ? root.homeProgress * 0.05 : 0)
                    }
                ]

                Image {
                    anchors.centerIn: parent
                    width: 120
                    height: 120
                    source: {
                        if (root.activeApp === "")
                            return ""
                        var appIconId = root.activeAppId !== ""
                                        ? root.activeAppId
                                        : root.activeApp.toLowerCase()
                        return root.dataDirUrl + "/icons/apps/app-" + appIconId + "-" + root.accentName + ".svg"
                    }
                    sourceSize.width: 120
                    sourceSize.height: 120
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                }
            }

                // Back-layer wrapper closes; app surfaces sit above it.
            }

            // Wayland client surfaces in physical pixels, rendered 1:1 between
            // the back and front shell layers. Each app receives the full app
            // viewport size and applies its own VixenViewport policy overlay.
            Item {
                id: appSurfaceLayer
                z: 10
                x: 0
                y: 0
                width: root.width
                height: root.height
                opacity: shellRoot.opacity
                enabled: !root.splashActive
                clip: true

                Repeater {
                    model: root.surfaceModel
                    Item {
                        id: surfaceContainer
                        x: 0
                        y: root.appViewportY
                        width: root.width
                        height: root.appViewportHeight
                        opacity: root.internalBackOpacity
                        visible: root.activeApp !== ""
                        property int modelIndex: index

                        ShellSurfaceItem {
                            id: shellItem
                            anchors.fill: parent
                            shellSurface: model.shellSurface
                            autoCreatePopupItems: true
                            opacity: 0
                            visible: opacity > 0
                            transform: [
                                Translate {
                                    x: ((root.activeApp !== "" && root.backGestureActive ? root.backDragX : 0)
                                        + root.backInternalDragX) * root.uiScale
                                    y: -(root.homeGestureActive ? root.homeDragY : 0) * root.uiScale
                                },
                                Scale {
                                    origin.x: surfaceContainer.width / 2
                                    origin.y: surfaceContainer.height
                                    xScale: 1.0
                                    yScale: 1.0 - (root.homeGestureActive ? root.homeProgress * 0.05 : 0)
                                }
                            ]

                        // Reveal the app UI with a short crossfade once the client
                        // has actually committed content, so it fades in over the
                        // loading icon's fade-out instead of snapping on top of it.
                        function fadeInIfReady() {
                            if (root.activeApp === "" || !surface || !surface.hasContent)
                                return
                            root.appHasContent = true
                            if (opacity >= 1 && !surfaceFadeIn.running)
                                return
                            surfaceFadeIn.stop()
                            shellItem.opacity = 0
                            surfaceFadeIn.start()
                        }

                        NumberAnimation {
                            id: surfaceFadeIn
                            target: shellItem
                            property: "opacity"
                            from: 0
                            to: 1
                            duration: 200
                            easing.type: Easing.OutCubic
                        }

                        Component.onCompleted: {
                            if (surface) takeFocus()
                            Qt.callLater(shellItem.fadeInIfReady)
                        }
                        Connections {
                            target: shellItem.surface
                            function onHasContentChanged() {
                                if (shellItem.surface && shellItem.surface.hasContent)
                                    shellItem.fadeInIfReady()
                            }
                        }
                        Connections {
                            target: root
                            function onActiveAppChanged() {
                                if (root.activeApp === "") {
                                    surfaceFadeIn.stop()
                                    shellItem.opacity = 0
                                } else {
                                    Qt.callLater(shellItem.fadeInIfReady)
                                }
                            }
                        }
                        onSurfaceChanged: {
                            if (surface) Qt.callLater(takeFocus)
                            Qt.callLater(shellItem.fadeInIfReady)
                        }
                        onSurfaceDestroyed: root.removeAppSurface(surfaceContainer.modelIndex)
                        }
                    }
                }

            }

            // Status bar layer: always spans the full physical width of the
            // viewable area (uniformly scaled, never stretched). Its left/right
            // groups anchor to the display edges and the clock stays centred.
            Item {
                id: statusStage
                z: 15
                x: 0
                y: 0
                width: root.logicalWidth
                height: root.logicalHeight
                scale: root.uiScale
                transformOrigin: Item.TopLeft
                opacity: shellRoot.opacity
                enabled: !root.splashActive
                visible: !root.quickSettingsOpen && !root.powerMenuOpen
                         && (!root.locked || root.lockDragY > 0.5 || root.lockAnimating)

            // Status bar
            Rectangle {
                id: statusBar
                z: 20
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 66
                color: "transparent"

                // Left: back target (app open) + audio output icon + volume.
                // Fades/slides in when an app opens; audio icon crossfades on
                // speaker/headphone route changes.
                Row {
                    id: leftStatusRow
                    anchors.left: parent.left
                    anchors.leftMargin: 24
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0

                    Text {
                        id: backLabel
                        height: 30
                        clip: true
                        verticalAlignment: Text.AlignVCenter
                        text: "‹ Back"
                        color: root.accentColor
                        font.pixelSize: 24
                        width: root.activeApp !== "" ? implicitWidth + 16 : 0
                        opacity: root.activeApp !== "" ? 1 : 0
                        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    }

                    Row {
                        spacing: 10

                        Item {
                            width: 39
                            height: 30

                            Image {
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.themedIcon("volume-mute.svg")
                                sourceSize.width: 39
                                sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: (VixenSystem.muted || VixenSystem.volumePercent <= 0)
                                         ? (VixenSystem.muted ? 0.65 : 1.0) : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.themedIcon("volume-low.svg")
                                sourceSize.width: 39
                                sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 0
                                          && VixenSystem.volumePercent <= 33) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.themedIcon("volume-medium.svg")
                                sourceSize.width: 39
                                sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 33
                                          && VixenSystem.volumePercent <= 66) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.themedIcon("speaker.svg")
                                sourceSize.width: 39
                                sourceSize.height: 30
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 66) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                        }

                        Text {
                            height: 30
                            verticalAlignment: Text.AlignVCenter
                            text: VixenSystem.volumePercent.toString()
                            color: VixenSystem.muted ? root.textMutedColor : root.textSecondaryColor
                            font.pixelSize: 29
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }
                    }
                }

                // Center: clock (remains hidden on the home screen).
                Text {
                    id: statusClock
                    visible: opacity > 0
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.clockText
                    color: root.textSecondaryColor
                    font.pixelSize: 31
                    opacity: root.activeApp !== "" ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                }

                // Right: wireless indicators + battery.
                Row {
                    anchors.right: parent.right
                    anchors.rightMargin: 24
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 14

                    Item {
                        width: 38
                        height: 30

                        Image {
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.themedIcon("wifi-on.svg")
                            sourceSize.width: 38
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.wifiEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.themedIcon("wifi-off.svg")
                            sourceSize.width: 38
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.wifiEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        width: 20
                        height: 30

                        Image {
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.themedIcon("bluetooth-on.svg")
                            sourceSize.width: 20
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.bluetoothEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.themedIcon("bluetooth-off.svg")
                            sourceSize.width: 20
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.bluetoothEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        id: batteryIcon
                        width: 56 + 21 * chargeReveal
                        height: 30
                        readonly property int pct: Math.max(0, Math.min(100, VixenSystem.batteryPercent))
                        readonly property color fg: (pct >= 0 && pct <= 15) ? "#ff6b6b" : root.textSecondaryColor
                        readonly property bool charging: VixenSystem.batteryStatus.toLowerCase() === "charging"
                        property real chargeReveal: charging ? 1 : 0
                        Behavior on chargeReveal {
                            NumberAnimation { duration: 260; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            id: batteryBody
                            x: 0
                            y: 0
                            width: 52
                            height: 30
                            radius: 4
                            color: "transparent"
                            border.color: batteryIcon.fg
                            border.width: 2

                            Rectangle {
                                x: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, 44 * batteryIcon.pct / 100)
                                height: 22
                                radius: 1
                                color: batteryIcon.fg
                                opacity: 0.32
                                visible: width > 0
                                Behavior on width { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                            }
                        }

                        Rectangle {
                            x: 52
                            anchors.verticalCenter: parent.verticalCenter
                            width: 4
                            height: 14
                            radius: 1
                            color: batteryIcon.fg
                        }

                        Text {
                            id: batteryPercentText
                            anchors.horizontalCenter: batteryBody.horizontalCenter
                            anchors.verticalCenter: batteryBody.verticalCenter
                            anchors.verticalCenterOffset: 1
                            text: VixenSystem.batteryPercent >= 0
                                  ? VixenSystem.batteryPercent.toString() : "--"
                            color: batteryIcon.fg
                            font.pixelSize: 18
                        }

                        Image {
                            id: statusChargingIcon
                            x: 56 + 7 + 14 * (1 - batteryIcon.chargeReveal)
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 25
                            source: root.themedIcon("bolt.svg")
                            sourceSize.width: 14
                            sourceSize.height: 25
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: batteryIcon.chargeReveal
                            visible: opacity > 0.001
                        }
                    }
                }

                // Tap Back / pull down from the status bar to open Quick Settings.
                MouseArea {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: parent.height + 20
                    property real pressY: 0
                    property real peakPull: 0
                    property bool pulled: false
                    onPressed: (mouse) => {
                        pressY = mouse.y
                        peakPull = 0
                        pulled = false
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed || pulled)
                            return
                        peakPull = Math.max(peakPull, mouse.y - pressY)
                        if (peakPull > 28) {
                            pulled = true
                            root.openQuickSettings()
                        }
                    }
                    onReleased: (mouse) => {
                        if (!pulled && root.activeApp !== "" &&
                                mouse.x >= leftStatusRow.x - 8 &&
                                mouse.x <= leftStatusRow.x + backLabel.x + backLabel.width + 12)
                            root.handleBack()
                    }
                }
            }

            }

            // Front layer: gesture areas and centred shell overlays.
            Item {
                id: frontStage
                z: 20
                x: root.contentX * root.uiScale
                y: 0
                width: root.contentWidth
                height: root.logicalHeight
                scale: root.uiScale
                transformOrigin: Item.TopLeft
                opacity: shellRoot.opacity
                enabled: !root.splashActive

            // Left-edge interactive back swipe.
            // If the app can handle back internally (universal org.vixen.App
            // override), the home screen is never revealed; the gesture only
            // triggers the app's back action. Otherwise it slides the app out
            // to the home screen.
            MouseArea {
                id: backGestureArea
                z: 45
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 60
                enabled: root.activeApp !== "" && !root.quickSettingsOpen
                         && !root.backAnimating && !root.homeAnimating
                preventStealing: true
                property bool swipeArmed: false
                property bool gestureLocked: false
                property real startGlobalX: 0
                property real startGlobalY: 0
                property real lastGlobalX: 0
                property real lastTime: 0
                property real velocity: 0
                property real internalDx: 0
                property real peakDx: 0

                onPressed: (mouse) => {
                    swipeArmed = true
                    gestureLocked = false
                    startGlobalX = mapToItem(null, mouse.x, mouse.y).x
                    startGlobalY = mapToItem(null, mouse.x, mouse.y).y
                    lastGlobalX = startGlobalX
                    lastTime = Date.now()
                    velocity = 0
                    internalDx = 0
                    peakDx = 0
                    backAnim.stop()
                    backInternalAnim.stop()
                    backInternalOpacityAnim.stop()
                    root.backInternalDragX = 0
                    root.internalBackOpacity = 1
                    var mode = VixenSystem.appBackMode()
                    root.backInternal = (mode === 1)
                    root.backIgnored = (mode === 2)
                    root.backDragX = 0
                    root.backGestureActive = (mode === 0 || mode > 2)
                }
                onPositionChanged: (mouse) => {
                    if (!pressed || !swipeArmed)
                        return
                    var gx = mapToItem(null, mouse.x, mouse.y).x
                    var gy = mapToItem(null, mouse.x, mouse.y).y
                    var rawDx = gx - startGlobalX
                    var rawDy = gy - startGlobalY
                    if (!gestureLocked) {
                        if (Math.abs(rawDx) < 5 && Math.abs(rawDy) < 5)
                            return
                        // Lock to the horizontal edge gesture once motion starts,
                        // ignoring off-axis jitter for the rest of the swipe.
                        gestureLocked = true
                    }
                    var dx = Math.max(0, Math.min(root.logicalWidth, rawDx))
                    peakDx = Math.max(peakDx, dx)
                    var now = Date.now()
                    var dt = now - lastTime
                    if (dt > 0) {
                        velocity = (gx - lastGlobalX) / dt
                        lastGlobalX = gx
                        lastTime = now
                    }
                    if (root.backIgnored)
                        return
                    if (root.backInternal) {
                        internalDx = dx
                        var progress = Math.max(0, Math.min(1, dx / root.logicalWidth))
                        root.backInternalDragX = progress * 260
                        var fade = Math.min(1, internalDx / VixenMotion.contextBackFadeMaxDistance)
                        root.internalBackOpacity = 1.0 - (1.0 - VixenMotion.contextBackFadeMinOpacity) * fade
                    } else {
                        root.backDragX = dx
                    }
                }
                onReleased: (mouse) => {
                    if (!swipeArmed)
                        return
                    swipeArmed = false
                    if (root.backIgnored) {
                        backInternalOpacityAnim.stop()
                        root.internalBackOpacity = 1
                        root.backDragX = 0
                        root.backGestureActive = false
                        root.backInternal = false
                        root.backIgnored = false
                        return
                    }
                    if (!gestureLocked) {
                        // Status-bar Back arrow tap fallback when the wide edge
                        // capture area intercepted a simple tap.
                        backInternalOpacityAnim.stop()
                        root.internalBackOpacity = 1
                        root.backDragX = 0
                        root.backGestureActive = false
                        root.backInternal = false
                        root.backIgnored = false
                        if (startGlobalY < root.statusBarHeightLogical + 12 && root.activeApp !== "")
                            root.handleBack()
                        return
                    }
                    var dx = root.backInternal ? internalDx : root.backDragX
                    var peak = Math.max(dx, peakDx)
                    var triggered = peak > root.logicalWidth * 0.18 || (velocity > 0.35 && peak > 40)
                    if (root.backInternal) {
                        if (triggered && !VixenSystem.appGoBack())
                            root.goHome(true)
                        backInternalAnim.to = 0
                        backInternalAnim.restart()
                        backInternalOpacityAnim.to = 1
                        backInternalOpacityAnim.restart()
                        root.backDragX = 0
                        root.backGestureActive = false
                        root.backInternal = false
                        return
                    }
                    if (triggered) {
                        root.backAnimating = true
                        root.backCompleting = true
                        backAnim.to = root.logicalWidth
                        backAnim.restart()
                        backCompleteTimer.restart()
                    } else {
                        root.backAnimating = true
                        backAnim.to = 0
                        backAnim.restart()
                        backSnapTimer.restart()
                    }
                }
                onCanceled: {
                    swipeArmed = false
                    gestureLocked = false
                    if (root.backInternal || root.backIgnored) {
                        if (root.backInternal) {
                            backInternalAnim.to = 0
                            backInternalAnim.restart()
                            backInternalOpacityAnim.to = 1
                            backInternalOpacityAnim.restart()
                        } else {
                            root.internalBackOpacity = 1
                        }
                        root.backDragX = 0
                        root.backGestureActive = false
                        root.backInternal = false
                        root.backIgnored = false
                        return
                    }
                    root.backAnimating = true
                    backAnim.to = 0
                    backAnim.restart()
                    backSnapTimer.restart()
                }
            }

            // Bottom-edge swipe up to go home (card-style slide, like the
            // Windows Phone lock screen). Uses the same app exit policy as
            // back: default terminate unless the app opts into backgrounding.
            MouseArea {
                id: homeGestureArea
                z: 46
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 56
                enabled: root.activeApp !== "" && !root.quickSettingsOpen
                         && !root.homeAnimating && !root.backAnimating
                         && !root.backGestureActive
                preventStealing: true
                property bool swipeArmed: false
                property real startGlobalY: 0
                property real lastGlobalY: 0
                property real lastTime: 0
                property real velocity: 0
                property real peakDy: 0

                onPressed: (mouse) => {
                    swipeArmed = true
                    startGlobalY = mapToItem(null, mouse.x, mouse.y).y
                    lastGlobalY = startGlobalY
                    lastTime = Date.now()
                    velocity = 0
                    peakDy = 0
                    backAnim.stop()
                    homeAnim.stop()
                    root.backInternal = false
                    root.backIgnored = false
                    backInternalAnim.stop()
                    root.backInternalDragX = 0
                    root.backDragX = 0
                    root.backGestureActive = false
                    root.backAnimating = false
                    root.backCompleting = false
                    root.homeGestureActive = true
                    root.homeDragY = 0
                }
                onPositionChanged: (mouse) => {
                    if (!pressed || !swipeArmed)
                        return
                    var gy = mapToItem(null, mouse.x, mouse.y).y
                    var dy = Math.max(0, Math.min(root.homeTravel, startGlobalY - gy))
                    peakDy = Math.max(peakDy, dy)
                    var now = Date.now()
                    var dt = now - lastTime
                    if (dt > 0) {
                        velocity = (lastGlobalY - gy) / dt
                        lastGlobalY = gy
                        lastTime = now
                    }
                    root.homeDragY = dy
                }
                onReleased: (mouse) => {
                    if (!swipeArmed)
                        return
                    swipeArmed = false
                    var peak = Math.max(root.homeDragY, peakDy)
                    if (peak > root.homeTravel * 0.16 || (velocity > 0.35 && peak > 35)) {
                        root.homeAnimating = true
                        root.homeCompleting = true
                        homeAnim.to = root.homeTravel
                        homeAnim.restart()
                        homeCompleteTimer.restart()
                    } else {
                        root.homeAnimating = true
                        root.homeCompleting = false
                        homeAnim.to = 0
                        homeAnim.restart()
                        homeSnapTimer.restart()
                    }
                }
                onCanceled: {
                    swipeArmed = false
                    root.homeAnimating = true
                    root.homeCompleting = false
                    homeAnim.to = 0
                    homeAnim.restart()
                    homeSnapTimer.restart()
                }
            }

            // Quick Settings shade (pull down from status bar).
            Rectangle {
                id: quickSettings
                z: 70
                anchors.fill: parent
                visible: opacity > 0
                opacity: root.quickSettingsOpen ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                color: "#aa000000"

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.closeQuickSettings()
                }

                Rectangle {
                    id: qsPanel
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: 640
                    radius: 4
                    color: root.surfaceColor
                    transform: Translate {
                        y: root.quickSettingsOpen ? 0 : -24
                        Behavior on y { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                    }

                    MouseArea {
                        anchors.fill: parent
                        property real pressY: 0
                        property real peakUp: 0
                        onPressed: (mouse) => {
                            pressY = mouse.y
                            peakUp = 0
                        }
                        onPositionChanged: (mouse) => {
                            if (pressed)
                                peakUp = Math.max(peakUp, pressY - mouse.y)
                        }
                        onReleased: (mouse) => {
                            peakUp = Math.max(peakUp, pressY - mouse.y)
                            if (peakUp > 30)
                                root.closeQuickSettings()
                        }
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 32
                        anchors.top: parent.top
                        anchors.topMargin: 52
                        text: root.greetingText
                        color: root.textSecondaryColor
                        font.pixelSize: 28
                    }

                    Text {
                        id: qsClock
                        anchors.left: parent.left
                        anchors.leftMargin: 32
                        anchors.top: parent.top
                        anchors.topMargin: 112
                        text: root.clockText
                        color: root.textPrimaryColor
                        font.pixelSize: 88
                        font.weight: Font.Light
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 32
                        anchors.top: parent.top
                        anchors.topMargin: 226
                        text: root.dateText
                        color: root.accentColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 32
                        anchors.rightMargin: 32
                        anchors.top: parent.top
                        anchors.topMargin: 300
                        height: 170
                        radius: 4
                        color: root.surfaceAltColor
                        border.color: root.borderStrongColor
                        border.width: 1

                        Row {
                            anchors.centerIn: parent
                            spacing: 10

                            Item {
                                id: qsWifiToggle
                                width: 140
                                height: 132
                                opacity: qsWifiMouse.pressed ? 0.6 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 90 } }

                                Image {
                                    width: 60
                                    height: 46
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.top: parent.top
                                    anchors.topMargin: 20
                                    source: root.themedIcon("wifi-" +
                                                    (VixenSystem.wifiEnabled ? "on" : "off") + ".svg")
                                    sourceSize.width: 60
                                    sourceSize.height: 46
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 16
                                    text: "WiFi"
                                    color: VixenSystem.wifiEnabled ? root.accentColor : root.textMutedColor
                                    font.pixelSize: 22
                                }
                                MouseArea {
                                    id: qsWifiMouse
                                    anchors.fill: parent
                                    onClicked: VixenSystem.toggleWifi()
                                }
                            }

                            Item {
                                id: qsBluetoothToggle
                                width: 140
                                height: 132
                                opacity: qsBluetoothMouse.pressed ? 0.6 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 90 } }

                                Image {
                                    width: 36
                                    height: 46
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.top: parent.top
                                    anchors.topMargin: 20
                                    source: root.themedIcon("bluetooth-" +
                                                    (VixenSystem.bluetoothEnabled ? "on" : "off") + ".svg")
                                    sourceSize.width: 36
                                    sourceSize.height: 46
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 16
                                    text: "Bluetooth"
                                    color: VixenSystem.bluetoothEnabled ? root.accentColor : root.textMutedColor
                                    font.pixelSize: 22
                                }
                                MouseArea {
                                    id: qsBluetoothMouse
                                    anchors.fill: parent
                                    onClicked: VixenSystem.toggleBluetooth()
                                }
                            }

                            Item {
                                id: qsVolumeToggle
                                width: 140
                                height: 132
                                opacity: qsVolumeMouse.pressed ? 0.6 : 1.0
                                Behavior on opacity { NumberAnimation { duration: 90 } }
                                readonly property int vol: VixenSystem.volumePercent

                                Image {
                                    width: 60
                                    height: 46
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.top: parent.top
                                    anchors.topMargin: 20
                                    opacity: VixenSystem.muted ? 0.55 : 1.0
                                    source: {
                                        if (VixenSystem.muted || qsVolumeToggle.vol <= 0)
                                            return root.themedIcon("volume-mute.svg")
                                        if (qsVolumeToggle.vol <= 33)
                                            return root.themedIcon("volume-low.svg")
                                        if (qsVolumeToggle.vol <= 66)
                                            return root.themedIcon("volume-medium.svg")
                                        return root.themedIcon("speaker.svg")
                                    }
                                    sourceSize.width: 60
                                    sourceSize.height: 46
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 16
                                    text: VixenSystem.muted ? "Muted" : "Volume"
                                    color: VixenSystem.muted ? root.textMutedColor : root.accentColor
                                    font.pixelSize: 22
                                }
                                MouseArea {
                                    id: qsVolumeMouse
                                    anchors.fill: parent
                                    onClicked: VixenSystem.toggleMute()
                                }
                            }

                            Item {
                                id: qsFlashlightToggle
                                width: 140
                                height: 132
                                opacity: qsFlashlightMouse.pressed ? 0.45 : 0.72
                                Behavior on opacity { NumberAnimation { duration: 90 } }

                                Image {
                                    width: 44
                                    height: 46
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.top: parent.top
                                    anchors.topMargin: 20
                                    source: root.themedIcon("flashlight.svg")
                                    sourceSize.width: 44
                                    sourceSize.height: 46
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 16
                                    text: "Flashlight"
                                    color: root.textMutedColor
                                    font.pixelSize: 22
                                }
                                MouseArea {
                                    id: qsFlashlightMouse
                                    anchors.fill: parent
                                    onClicked: {}
                                }
                            }
                        }
                    }

                    Item {
                        id: qsBattery
                        width: 48
                        height: 93
                        anchors.right: parent.right
                        anchors.rightMargin: 32
                        anchors.verticalCenter: qsClock.verticalCenter
                        anchors.verticalCenterOffset: -4

                        readonly property int pct: Math.max(0, Math.min(100, VixenSystem.batteryPercent))
                        readonly property color fg: (pct >= 0 && pct <= 15) ? "#ff6b6b" : root.textSecondaryColor
                        property real chargeReveal: root.chargeBoltVisible ? 1 : 0
                        Behavior on chargeReveal {
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 0
                            width: 14
                            height: 5
                            radius: 1
                            color: qsBattery.fg
                        }

                        Rectangle {
                            id: qsBatteryBody
                            x: 0
                            y: 5
                            width: 48
                            height: 88
                            radius: 4
                            color: "transparent"
                            border.color: qsBattery.fg
                            border.width: 2

                            Rectangle {
                                x: 4
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 4
                                width: 40
                                height: Math.max(0, 80 * qsBattery.pct / 100)
                                radius: 1
                                color: root.accentColor
                                opacity: 0.35
                                visible: height > 0
                                Behavior on height { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                            }
                        }

                        Image {
                            width: 18
                            height: 32
                            anchors.centerIn: qsBatteryBody
                            source: root.themedIcon("bolt.svg")
                            sourceSize.width: 18
                            sourceSize.height: 32
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: qsBattery.chargeReveal
                            visible: opacity > 0.001
                            transform: Translate {
                                x: -8 * (1 - qsBattery.chargeReveal)
                            }
                        }

                    }

                    Item {
                        id: qsBatteryInfo
                        width: 190
                        height: qsBattery.height
                        anchors.right: qsBattery.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: qsBattery.verticalCenter

                        Column {
                            id: qsBatteryColumn
                            width: parent.width
                            anchors.right: parent.right
                            y: (qsBatteryInfo.height - height) / 2

                            Text {
                                id: qsBatteryPercent
                                width: parent.width
                                horizontalAlignment: Text.AlignRight
                                text: VixenSystem.batteryPercent >= 0
                                      ? VixenSystem.batteryPercent + "%" : "--%"
                                color: qsBattery.fg
                                font.pixelSize: 36
                            }

                            Item {
                                id: qsConnectionWrap
                                width: parent.width
                                height: root.powerConnected ? qsConnectionMode.implicitHeight : 0
                                clip: true
                                opacity: root.powerConnected ? 1 : 0
                                Behavior on height {
                                    NumberAnimation { duration: 170; easing.type: Easing.OutCubic }
                                }
                                Behavior on opacity {
                                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                }

                                Text {
                                    id: qsConnectionMode
                                    width: parent.width
                                    horizontalAlignment: Text.AlignRight
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    text: VixenSystem.powerSource
                                    color: root.textMutedColor
                                    font.pixelSize: 22
                                }
                            }
                        }
                    }


                    Row {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 32
                        anchors.rightMargin: 32
                        anchors.top: parent.top
                        anchors.topMargin: 488
                        spacing: 18

                        Item {
                            width: 32
                            height: 48

                            Image {
                                width: 32
                                height: 32
                                anchors.centerIn: parent
                                source: root.themedIcon("brightness.svg")
                                sourceSize.width: 32
                                sourceSize.height: 32
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }
                        }

                        Slider {
                            id: brightnessSlider
                            width: parent.width - 32 - parent.spacing
                            height: 56
                            from: 5
                            to: 100
                            stepSize: 1
                            value: VixenSystem.screenBrightnessPercent
                            property real targetValue: VixenSystem.screenBrightnessPercent
                            property real shownValue: targetValue
                            readonly property real shownRatio: (Math.max(from, Math.min(to, shownValue)) - from) / Math.max(1, to - from)
                            Behavior on shownValue {
                                enabled: !brightnessSlider.pressed
                                NumberAnimation { duration: 320; easing.type: Easing.OutCubic }
                            }
                            onTargetValueChanged: {
                                if (!pressed) {
                                    value = targetValue
                                    shownValue = targetValue
                                }
                            }
                            onPressedChanged: {
                                if (pressed)
                                    shownValue = value
                            }
                            onMoved: {
                                if (pressed) {
                                    shownValue = value
                                    VixenSystem.setBrightness(Math.round(value))
                                }
                            }

                            background: Rectangle {
                                x: brightnessSlider.leftPadding
                                y: brightnessSlider.topPadding + brightnessSlider.availableHeight / 2 - height / 2
                                width: brightnessSlider.availableWidth
                                height: 10
                                radius: 5
                                color: root.borderStrongColor

                                Rectangle {
                                    width: parent.width * brightnessSlider.shownRatio
                                    height: parent.height
                                    radius: 4
                                    color: root.accentColor
                                }
                            }

                            handle: Rectangle {
                                x: brightnessSlider.leftPadding + brightnessSlider.shownRatio * (brightnessSlider.availableWidth - width)
                                y: brightnessSlider.topPadding + brightnessSlider.availableHeight / 2 - height / 2
                                width: 36
                                height: 36
                                radius: 18
                                color: root.knobColor
                                border.color: root.accentColor
                                border.width: 3
                            }
                        }
                    }

                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 56
                        text: "Swipe up or tap outside to close"
                        color: root.textMutedColor
                        font.pixelSize: 22
                    }

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 18
                        width: 96
                        height: 8
                        radius: 4
                        color: root.textMutedColor
                    }
                }
            }

            // Lock screen shown after power key / idle timeout.
            Rectangle {
                id: lockScreen
                z: 150
                anchors.fill: parent
                visible: root.locked && (VixenSystem.screenOn || lockSleepHideTimer.running)
                color: root.backgroundColor
                transform: Translate { y: -root.lockDragY }

                Image {
                    anchors.fill: parent
                    visible: root.wallpaperSource !== ""
                    source: root.wallpaperSource
                    sourceSize.width: root.logicalWidth
                    sourceSize.height: root.logicalHeight
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
                Rectangle {
                    anchors.fill: parent
                    visible: root.wallpaperSource !== ""
                    color: root.backgroundColor
                    opacity: root.isLight ? 0.55 : 0.42
                }

                // Match the Home header exactly (anchor, margins, fonts, colors).
                Column {
                    id: lockHeader
                    anchors.top: parent.top
                    anchors.topMargin: root.statusBarHeightLogical + 24 + root.verticalExtra * 0.20
                    anchors.left: parent.left
                    anchors.leftMargin: 32
                    anchors.right: parent.right
                    anchors.rightMargin: 32
                    spacing: 0

                    Text {
                        width: parent.width
                        text: root.greetingText
                        color: root.textSecondaryColor
                        font.pixelSize: 28
                    }
                    Text {
                        width: parent.width
                        text: root.clockText
                        color: root.textPrimaryColor
                        font.pixelSize: 128
                        font.weight: Font.Light
                    }
                    Text {
                        width: parent.width
                        text: root.dateText
                        color: root.accentColor
                        font.pixelSize: 30
                    }
                }

                // Left-anchored radio + battery status row below the date.
                // Matches the status-bar icons: disabled radios stay grey;
                // the battery is icon-only (percentage stays in the bottom
                // charge row) with a sliding/fading bolt while charging.
                Row {
                    id: lockStatusRow
                    anchors.top: lockHeader.bottom
                    anchors.topMargin: 26
                    anchors.left: parent.left
                    anchors.leftMargin: 32
                    spacing: 14
                    height: 30

                    Item {
                        width: 38
                        height: 30

                        Image {
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.themedIcon("wifi-on.svg")
                            sourceSize.width: 38
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.wifiEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.themedIcon("wifi-off.svg")
                            sourceSize.width: 38
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.wifiEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        width: 20
                        height: 30

                        Image {
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.themedIcon("bluetooth-on.svg")
                            sourceSize.width: 20
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.bluetoothEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.themedIcon("bluetooth-off.svg")
                            sourceSize.width: 20
                            sourceSize.height: 30
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: VixenSystem.bluetoothEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        id: lockBatteryIcon
                        width: 56 + 21 * chargeReveal
                        height: 30
                        readonly property int pct: Math.max(0, Math.min(100, VixenSystem.batteryPercent))
                        readonly property color fg: (pct >= 0 && pct <= 15) ? "#ff6b6b" : root.textSecondaryColor
                        property real chargeReveal: root.chargeBoltVisible ? 1 : 0
                        Behavior on chargeReveal {
                            NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                        }

                        Rectangle {
                            id: lockBatteryBody
                            x: 0
                            y: 0
                            width: 52
                            height: 30
                            radius: 4
                            color: "transparent"
                            border.color: lockBatteryIcon.fg
                            border.width: 2

                            Rectangle {
                                x: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.max(0, 44 * lockBatteryIcon.pct / 100)
                                height: 22
                                radius: 1
                                color: lockBatteryIcon.fg
                                opacity: 0.32
                                visible: width > 0
                                Behavior on width { NumberAnimation { duration: 250; easing.type: Easing.OutCubic } }
                            }
                        }

                        Rectangle {
                            x: 52
                            anchors.verticalCenter: parent.verticalCenter
                            width: 4
                            height: 14
                            radius: 1
                            color: lockBatteryIcon.fg
                        }

                        Image {
                            id: lockChargingBolt
                            x: 63
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 25
                            source: root.themedIcon("bolt.svg")
                            sourceSize.width: 14
                            sourceSize.height: 25
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: lockBatteryIcon.chargeReveal
                            visible: opacity > 0.001
                            transform: Translate {
                                x: -10 * (1 - lockBatteryIcon.chargeReveal)
                            }
                        }
                    }
                }

                // Now-playing below the date, matching the Home Music shortcut
                // ticker geometry and animation exactly.
                Item {
                    id: lockNowPlaying
                    visible: VixenSystem.nowPlayingVisible
                    anchors.top: lockStatusRow.bottom
                    anchors.topMargin: 18 + root.verticalExtra * 0.15
                    anchors.left: parent.left
                    anchors.leftMargin: 32
                    width: parent.width - 64
                    height: 92

                    Image {
                        id: lockMusicIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 42
                        height: 42
                        source: root.dataDirUrl + "/icons/apps/app-music-" + root.accentName + ".svg"
                        sourceSize.width: 42
                        sourceSize.height: 42
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                    }
                    NowPlayingTicker {
                        id: lockTicker
                        anchors.left: lockMusicIcon.right
                        anchors.leftMargin: 24
                        anchors.right: lockTickerSpacer.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        height: 64
                    }
                    Text {
                        id: lockTickerSpacer
                        opacity: 0
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        text: "\u203a"
                        font.pixelSize: 34
                    }
                }

                Column {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 70
                    width: 360
                    spacing: 12

                    Item {
                        width: parent.width
                        height: 58
                        Item {
                            id: lockChevronWrap
                            anchors.centerIn: parent
                            width: 34
                            height: 58
                            transform: Translate { y: root.lockChevronOffset }
                            Image {
                                anchors.fill: parent
                                source: root.dataDirUrl + "/icons/back-chevron-" + root.accentName + ".svg"
                                sourceSize.width: 34
                                sourceSize.height: 58
                                rotation: 90
                                smooth: true
                            }
                        }
                    }
                    Item {
                        width: parent.width
                        height: 38

                        Text {
                            id: lockHintText
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width
                            horizontalAlignment: Text.AlignHCenter
                            text: "Swipe up to unlock"
                            color: root.textMutedColor
                            font.pixelSize: 24
                            opacity: root.lockHintOpacity
                            transform: Translate { y: root.lockHintOffset }
                        }

                        Row {
                            id: lockChargeRow
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 12
                            opacity: root.lockChargeOpacity
                            transform: Translate { y: root.lockChargeOffset }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: {
                                    var pct = VixenSystem.batteryPercent >= 0
                                              ? VixenSystem.batteryPercent : "--"
                                    return pct + "%" + (root.batteryCharging ? "  ·  Charging" : "")
                                }
                                color: root.textMutedColor
                                font.pixelSize: 24
                            }
                        }
                    }
                }

                MouseArea {
                    id: lockSwipeArea
                    anchors.fill: parent
                    enabled: VixenSystem.screenOn && !root.powerMenuOpen
                    preventStealing: true
                    property bool swipeArmed: false
                    property real startY: 0
                    property real lastY: 0
                    property real lastTime: 0
                    property real velocity: 0
                    property real peakDy: 0

                    onPressed: (mouse) => {
                        if (root.lockAnimating)
                            return
                        swipeArmed = true
                        var gy = mapToItem(null, mouse.x, mouse.y).y
                        startY = gy
                        lastY = gy
                        lastTime = Date.now()
                        velocity = 0
                        peakDy = 0
                        lockAnim.stop()
                        root.lockDragY = 0
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed || !swipeArmed)
                            return
                        var gy = mapToItem(null, mouse.x, mouse.y).y
                        var dy = Math.max(0, Math.min(root.logicalHeight, startY - gy))
                        peakDy = Math.max(peakDy, dy)
                        var now = Date.now()
                        var dt = now - lastTime
                        if (dt > 0) {
                            velocity = (lastY - gy) / dt
                            lastY = gy
                            lastTime = now
                        }
                        root.lockDragY = dy
                    }
                    onReleased: (mouse) => {
                        if (!swipeArmed)
                            return
                        swipeArmed = false
                        var peak = Math.max(root.lockDragY, peakDy)
                        if (peak > root.logicalHeight * 0.10 || (velocity > 0.30 && peak > 30)) {
                            root.lockAnimating = true
                            root.lockCompleting = true
                            lockAnim.to = root.logicalHeight
                            lockAnim.restart()
                            lockCompleteTimer.restart()
                        } else {
                            root.lockAnimating = true
                            root.lockCompleting = false
                            lockAnim.to = 0
                            lockAnim.restart()
                            lockSnapTimer.restart()
                        }
                    }
                    onCanceled: {
                        swipeArmed = false
                        root.lockAnimating = true
                        root.lockCompleting = false
                        lockAnim.to = 0
                        lockAnim.restart()
                        lockSnapTimer.restart()
                    }
                }
            }

            // Power menu (long press power key).
            VixenOverlay {
                id: powerMenu
                z: 160
                anchors.fill: parent
                shown: root.powerMenuOpen
                color: "#aa000000"

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.powerMenuOpen = false
                }

                VixenPopupCard {
                    anchors.centerIn: parent
                    shown: root.powerMenuOpen
                    width: 440
                    height: 368
                    radius: 4
                    color: root.surfaceColor
                    border.color: root.borderStrongColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                    }

                    Column {
                        anchors.fill: parent
                        anchors.margins: 24
                        spacing: 16

                        Text {
                            width: parent.width
                            height: 36
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "Power"
                            color: root.textPrimaryColor
                            font.pixelSize: 28
                        }

                        Rectangle {
                            width: parent.width
                            height: 70
                            radius: 4
                            color: restartMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                            border.color: root.borderStrongColor
                            border.width: 1
                            scale: restartMouse.pressed ? 0.97 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Text {
                                anchors.centerIn: parent
                                text: "Restart"
                                color: root.textSecondaryColor
                                font.pixelSize: 26
                            }
                            MouseArea {
                                id: restartMouse
                                anchors.fill: parent
                                onClicked: {
                                    root.powerMenuOpen = false
                                    VixenSystem.reboot()
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 70
                            radius: 4
                            color: powerOffMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                            border.color: root.borderStrongColor
                            border.width: 1
                            scale: powerOffMouse.pressed ? 0.97 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Text {
                                anchors.centerIn: parent
                                text: "Power off"
                                color: "#ff8a7a"
                                font.pixelSize: 26
                            }
                            MouseArea {
                                id: powerOffMouse
                                anchors.fill: parent
                                onClicked: {
                                    root.powerMenuOpen = false
                                    VixenSystem.powerOff()
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 70
                            radius: 4
                            color: cancelMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
                            border.color: root.borderColor
                            border.width: 1
                            scale: cancelMouse.pressed ? 0.97 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Text {
                                anchors.centerIn: parent
                                text: "Cancel"
                                color: root.accentColor
                                font.pixelSize: 26
                            }
                            MouseArea {
                                id: cancelMouse
                                anchors.fill: parent
                                onClicked: root.powerMenuOpen = false
                            }
                        }
                    }
                }
            }

            // Media OSD shown briefly on hardware playback key presses.
            VixenPopupCard {
                id: mediaOsd
                z: 110
                shown: root.mediaOsdVisible && root.activeApp !== "Music"
                width: 320
                height: 96
                radius: 4
                color: Qt.rgba(root.surfaceColor.r, root.surfaceColor.g, root.surfaceColor.b, 0.94)
                border.color: root.borderStrongColor
                border.width: 1
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 90

                Image {
                    x: 24
                    anchors.verticalCenter: parent.verticalCenter
                    width: 48
                    height: 36
                    source: root.mediaOsdAction === "previous"
                            ? root.themedIcon("media-previous.svg")
                            : (root.mediaOsdAction === "next"
                               ? root.themedIcon("media-next.svg")
                               : root.themedIcon("media-playpause.svg"))
                    sourceSize.width: 48
                    sourceSize.height: 36
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                }

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 96
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.mediaOsdAction === "previous"
                          ? "Rewind"
                          : (root.mediaOsdAction === "next" ? "Seek" : "Play/Pause")
                    color: root.textSecondaryColor
                    font.pixelSize: 26
                }
            }

            // Volume OSD shown briefly on hardware volume key presses.
            VixenPopupCard {
                id: volumeOsd
                z: 110
                shown: root.volumeOsdVisible && root.activeApp !== "Music"
                width: 380
                height: 100
                radius: 4
                color: Qt.rgba(root.surfaceColor.r, root.surfaceColor.g, root.surfaceColor.b, 0.94)
                border.color: root.borderStrongColor
                border.width: 1
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 90

                Image {
                    x: 24
                    anchors.verticalCenter: parent.verticalCenter
                    width: 46
                    height: 36
                    opacity: VixenSystem.muted ? 0.55 : 1.0
                    source: {
                        if (VixenSystem.muted || VixenSystem.volumePercent <= 0)
                            return root.themedIcon("volume-mute.svg")
                        if (VixenSystem.volumePercent <= 33)
                            return root.themedIcon("volume-low.svg")
                        if (VixenSystem.volumePercent <= 66)
                            return root.themedIcon("volume-medium.svg")
                        return root.themedIcon("speaker.svg")
                    }
                    sourceSize.width: 46
                    sourceSize.height: 36
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                }

                Text {
                    x: 90
                    anchors.top: parent.top
                    anchors.topMargin: 20
                    text: VixenSystem.muted ? "Muted" : "Volume"
                    color: VixenSystem.muted ? root.textMutedColor : root.textSecondaryColor
                    font.pixelSize: 22
                }

                Text {
                    id: volumeOsdValue
                    anchors.right: parent.right
                    anchors.rightMargin: 24
                    anchors.verticalCenter: parent.verticalCenter
                    text: VixenSystem.volumePercent.toString()
                    color: VixenSystem.muted ? root.textMutedColor : root.textSecondaryColor
                    font.pixelSize: 32
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.leftMargin: 90
                    anchors.right: volumeOsdValue.left
                    anchors.rightMargin: 18
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 22
                    height: 8
                    radius: 4
                    color: root.borderStrongColor

                    Rectangle {
                        width: parent.width * VixenSystem.volumePercent / 100
                        height: parent.height
                        radius: 4
                        color: VixenSystem.muted ? root.textMutedColor : root.accentColor
                        Behavior on width { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                    }
                }
            }

            // Qt Virtual Keyboard (slides up/down like iOS)
            InputPanel {
                id: inputPanel
                z: 99
                visible: active || root.keyboardClosing
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(parent.width, 720)
                anchors.bottom: parent.bottom
                transform: Translate {
                    y: root.keyboardOpen ? 0 : inputPanel.height
                    Behavior on y { NumberAnimation { duration: 230; easing.type: Easing.OutCubic } }
                }
                onActiveChanged: {
                    if (active) {
                        root.keyboardClosing = false
                        root.keyboardOpen = true
                        keyboardHideTimer.stop()
                    } else {
                        root.keyboardOpen = false
                        root.keyboardClosing = true
                        keyboardHideTimer.restart()
                    }
                }
            }

            } // frontStage

            // Full-window splash backdrop (theme background fills any side
            // gutters when the splash stage is centred on a wide display).
            Rectangle {
                id: splashBackdrop
                z: 499
                anchors.fill: parent
                color: root.isLight ? "#ffffff" : "#000000"
                visible: opacity > 0.001
                opacity: root.splashActive ? bootSplash.opacity : 0
            }

            Item {
                id: splashStage
                z: 500
                x: root.contentX * root.uiScale
                y: 0
                width: root.contentWidth
                height: root.logicalHeight
                scale: root.uiScale
                transformOrigin: Item.TopLeft

            // Boot splash overlay (shown unless persistent boot logs are enabled).
            // Pre-rendered per theme/accent so the early raw splash and QML
            // overlay match; Powered by Vixen + loader dots animate over it.
            Rectangle {
                id: bootSplash
                z: 500
                anchors.fill: parent
                visible: root.splashActive
                opacity: 1
                color: root.isLight ? "#ffffff" : "#000000"

                Image {
                    anchors.fill: parent
                    source: root.dataDirUrl + "/boot/splash-" +
                            (root.isLight ? "light" : "dark") + "-" +
                            root.accentName + ".png"
                    sourceSize.width: root.logicalWidth
                    sourceSize.height: root.logicalHeight
                    fillMode: Image.PreserveAspectFit
                    asynchronous: false
                    cache: true
                }

                Text {
                    id: bootSplashText
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: (parent.height - 1280) / 2 + 684
                    // Underlying OS brand from /etc/os-release (via VixenSystem);
                    // the shell must not override the OS name here.
                    text: "Powered by " + VixenSystem.osBrandName
                    color: root.isLight ? "#3c3c3c" : "#f4eaea"
                    font.pixelSize: 25
                    font.weight: Font.Light
                    opacity: 0
                }

                Row {
                    id: bootLoader
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: (parent.height - 1280) / 2 + 744
                    spacing: 12
                    opacity: 0
                    property bool loaderRunning: false

                    Repeater {
                        model: 3
                        Rectangle {
                            id: loaderDot
                            width: 10
                            height: 10
                            radius: 5
                            color: root.accentColor
                            opacity: 0.28

                            SequentialAnimation {
                                running: bootLoader.loaderRunning
                                loops: Animation.Infinite
                                PauseAnimation { duration: index * 180 }
                                NumberAnimation {
                                    target: loaderDot
                                    property: "opacity"
                                    from: 0.28
                                    to: 1.0
                                    duration: 320
                                    easing.type: Easing.InOutQuad
                                }
                                NumberAnimation {
                                    target: loaderDot
                                    property: "opacity"
                                    from: 1.0
                                    to: 0.28
                                    duration: 320
                                    easing.type: Easing.InOutQuad
                                }
                                PauseAnimation { duration: (2 - index) * 180 }
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: root.splashActive
                }
            }

            } // splashStage
        }
    }

    XdgShell {
        onToplevelCreated: (toplevel, xdgSurface) => {
            console.log("toplevel created", toplevel, xdgSurface)
            var list = root.surfaceToplevels.slice()
            list.push(toplevel)
            root.surfaceToplevels = list
            shellSurfaces.append({ shellSurface: xdgSurface })
            if (root.activeApp !== "")
                root.appHasSurface = true
            Qt.callLater(function() { root.configureToplevel(toplevel) })
        }
    }

    // Wayland text-input support for client apps (Qt Virtual Keyboard runs in
    // the compositor and receives input-method events through these extensions).
    TextInputManager {}
    TextInputManagerV3 {}
    QtTextInputMethodManager {}

    Component.onCompleted: console.log("Vixen compositor started on socket", socketName)
}
