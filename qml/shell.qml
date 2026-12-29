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
            // Follow the active screen's current resolution instead of a
            // fixed startup size; host/test overrides still resize the window.
            width: Screen.width
            height: Screen.height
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
            // Home ↔ All Apps horizontal pager (home screen only).
            property bool appsScreenOpen: false
            property real appsScreenProgress: 0
            property bool appsScreenDragging: false
            property bool appsScreenAnimating: false
            property bool homeOrganizing: false
            property bool hostPanAvailable: false
            property real hostPanMaxX: 0
            property real hostPanMaxY: 0
            property real hostPanX: 0
            property real hostPanY: 0
            property real hostJoyX: 0
            property real hostJoyY: 0
            property bool hostJoyActive: false
            property string hostExitConfirmKind: ""
            property string hostExitConfirmAppId: ""
            property real hostExitConfirmUntil: 0
            readonly property bool activeHostIsMobile: root.hostAppIsMobile(root.activeAppId)
            property string homeUnpinConfirmAppId: ""
            property string homeRemovingAppId: ""
            property int homeRemovingIndex: -1
            property int launcherRevision: 0
            property string pinPromptAppId: ""
            property string pinPromptTitle: ""
            property int pinPromptIndex: -1
            property bool pinPromptIsUnpin: false
            property bool pinPromptFull: false
            property string appsSortMode: "name"
            readonly property var appsSortOptions: [
                { key: "name", label: "Name" },
                { key: "pinned", label: "Pinned" },
                { key: "recent", label: "Recently added" }
            ]
            readonly property bool appsScreenDisabled: VixenSystem.appsScreenDisabled
            readonly property var baseAppsCatalog: [
                { title: "Music", icon: "app-music", appId: "music", command: "/opt/vixen-qt/apps/vixen-music", dummy: false },
                { title: "Files", icon: "app-files", appId: "files", command: "/opt/vixen-qt/apps/vixen-files", dummy: false },
                { title: "Browser", icon: "app-browser", appId: "browser", command: "/opt/vixen-qt/apps/vixen-browser", dummy: false },
                { title: "Notes", icon: "app-notes", appId: "notes", command: "/opt/vixen-qt/apps/vixen-notes", dummy: false },
                { title: "Settings", icon: "app-settings", appId: "settings", command: "/opt/vixen-qt/apps/vixen-settings", dummy: false },
                { title: "Terminal", icon: "app-terminal", appId: "terminal", command: "/opt/vixen-qt/apps/vixen-terminal", dummy: false }
            ]
            readonly property var dummyAppsCatalog: [
                { title: "Dummy App 1", icon: "app-dummy1", appId: "dummy1", command: "", dummy: true },
                { title: "Dummy App 2", icon: "app-dummy2", appId: "dummy2", command: "", dummy: true },
                { title: "Dummy App 3", icon: "app-dummy3", appId: "dummy3", command: "", dummy: true },
                { title: "Dummy App 4", icon: "app-dummy4", appId: "dummy4", command: "", dummy: true },
                { title: "Dummy App 5", icon: "app-dummy5", appId: "dummy5", command: "", dummy: true },
                { title: "Dummy App 6", icon: "app-dummy6", appId: "dummy6", command: "", dummy: true },
                { title: "Dummy App 7", icon: "app-dummy7", appId: "dummy7", command: "", dummy: true },
                { title: "Dummy App 8", icon: "app-dummy8", appId: "dummy8", command: "", dummy: true },
                { title: "Dummy App 9", icon: "app-dummy9", appId: "dummy9", command: "", dummy: true },
                { title: "Dummy App 10", icon: "app-dummy10", appId: "dummy10", command: "", dummy: true }
            ]
            property bool keyboardOpen: false
            property bool keyboardClosing: false
            readonly property real backProgress: Math.max(0, Math.min(1, root.backDragX / root.logicalWidth))
            property string clockText: Qt.formatTime(new Date(), "HH:mm")
            property string dateText: Qt.formatDate(new Date(), "dddd, d MMMM")
            property string greetingText: root.greetingForHour(new Date().getHours())
            property bool quickSettingsOpen: false
            property bool qsPrep: false
            property real qsProgress: 0
            property real qsOverscroll: 0
            readonly property bool qsLayerActive: qsPrep || quickSettingsOpen
                || qsProgress > 0.001 || qsOverscroll > 0.5
            property bool lockPrep: false
            readonly property bool lockLayerActive: lockPrep || lockDragY > 0.5
                || lockAnimating || lockCompleting
            readonly property real qsPanelHeight: 640
            readonly property real qsStretchScale: 1.0
                + Math.min(0.06, qsOverscroll / Math.max(1, qsPanelHeight) * 0.30)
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
            // Dynamic aspect/density-aware scaling (shared VixenViewport).
            // The authored design space is 720x1280; apps use 720x1214 below
            // the status bar. Override "block" to keep a centred column near 1:1.
            property string vixenHorizontalSpan: "allow"
                    VixenViewport {
                id: vp
                windowWidth: root.width
                windowHeight: root.height
                baseWidth: 720
                baseHeight: 1280
                statusBarHeight: 0
                horizontalSpan: root.vixenHorizontalSpan
                    }
            readonly property real uiScale: vp.scale
            readonly property real logicalWidth: vp.logicalWidth
            readonly property real logicalHeight: vp.logicalHeight
            readonly property real assetScale: vp.assetScale
            readonly property real layerScale: vp.layerScale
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
            readonly property bool wallpaperApplied: root.wallpaperSource !== ""
            readonly property bool wallpaperIsLight: VixenSystem.wallpaperLight
            readonly property bool homeLightWallpaper: root.wallpaperApplied && root.wallpaperIsLight
            // Home/lock screens sit on the wallpaper: default to dark-theme
            // light text/icons, darkening text only on a light wallpaper (or
            // on the light theme background when no wallpaper is selected).
            readonly property bool homeDarkText: root.wallpaperApplied
                                                     ? root.wallpaperIsLight : root.isLight
            readonly property bool homeIconShadow: root.homeLightWallpaper
            readonly property bool statusOnAppSurface: root.activeApp !== ""
                || root.appsScreenProgress > 0.5
            readonly property color homeTextPrimaryColor: root.homeDarkText ? "#17212b" : "#f1f5f9"
            readonly property color homeTextSecondaryColor: root.homeDarkText ? "#243445" : "#d4dee8"
            readonly property color homeTextMutedColor: root.homeDarkText ? "#5f7284" : "#9aa7b4"
            readonly property color homeTextFaintColor: root.homeDarkText ? "#7f8f9e" : "#687582"
            readonly property color statusTextPrimaryColor: root.statusOnAppSurface
                                                              ? root.textPrimaryColor : root.homeTextPrimaryColor
            readonly property color statusTextSecondaryColor: root.statusOnAppSurface
                                                                ? root.textSecondaryColor : root.homeTextSecondaryColor
            readonly property color statusTextMutedColor: root.statusOnAppSurface
                                                            ? root.textMutedColor : root.homeTextMutedColor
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

            function homeThemedIcon(name) {
                // Home and lock screens keep the default dark-theme icon set
                // (except for the light theme with no wallpaper, where the
                // plain light background needs accent icons).
                if (!root.wallpaperApplied && root.isLight)
                    return root.dataDirUrl + "/icons/" + name.replace(".svg", "-" + root.accentName + ".svg")
                return root.dataDirUrl + "/icons/" + name
            }

            function statusIcon(name) {
                return root.statusOnAppSurface ? root.themedIcon(name) : root.homeThemedIcon(name)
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
                root.rebuildAppCatalog()
                root.prepareBootSequence()
                root.visible = true
                Qt.callLater(root.startBootSequence)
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
                qsProgressAnim.stop()
                qsOverscrollAnim.stop()
                root.qsOverscroll = 0
                root.quickSettingsOpen = true
                qsProgressAnim.to = 1
                qsProgressAnim.duration = Math.max(120, Math.round(220 * Math.max(0.1, 1 - root.qsProgress)))
                qsProgressAnim.restart()
                brightnessSlider.value = VixenSystem.screenBrightnessPercent
                brightnessSlider.shownValue = brightnessSlider.targetValue
            }

            function closeQuickSettings() {
                qsProgressAnim.stop()
                root.quickSettingsOpen = false
                qsProgressAnim.to = 0
                qsProgressAnim.duration = Math.max(100, Math.round(220 * Math.max(0.1, root.qsProgress)))
                qsProgressAnim.restart()
                if (root.qsOverscroll !== 0) {
                    qsOverscrollAnim.stop()
                    qsOverscrollAnim.to = 0
                    qsOverscrollAnim.restart()
                }
            }

            function settleQuickSettingsOpen() {
                qsProgressAnim.stop()
                root.quickSettingsOpen = true
                if (root.qsProgress < 0.999) {
                    qsProgressAnim.to = 1
                    qsProgressAnim.duration = Math.max(120, Math.round(220 * (1 - root.qsProgress)))
                    qsProgressAnim.restart()
                } else {
                    root.qsProgress = 1
                }
                if (root.qsOverscroll > 0) {
                    qsOverscrollAnim.stop()
                    qsOverscrollAnim.to = 0
                    qsOverscrollAnim.restart()
                }
            }

            function settleQuickSettingsClosed() {
                qsProgressAnim.stop()
                root.quickSettingsOpen = false
                qsProgressAnim.to = 0
                qsProgressAnim.duration = Math.max(100, Math.round(220 * Math.max(0, root.qsProgress)))
                qsProgressAnim.restart()
                if (root.qsOverscroll !== 0) {
                    qsOverscrollAnim.stop()
                    qsOverscrollAnim.to = 0
                    qsOverscrollAnim.restart()
                }
            }

            function resetQuickSettingsImmediate() {
                qsProgressAnim.stop()
                qsOverscrollAnim.stop()
                root.qsPrep = false
                root.quickSettingsOpen = false
                root.qsProgress = 0
                root.qsOverscroll = 0
            }

            function openSettingsFromQuickSettings() {
                root.resetQuickSettingsImmediate()
                root.launchAppFromTile("Settings", "settings",
                                       "/opt/vixen-qt/apps/vixen-settings")
            }

            function launchAppFromTile(title, appId, command) {
                root.appLaunchError = ""
                root.appHasSurface = false
                root.appHasContent = false
                if (command && command.length > 0) {
                    root.activeAppId = appId
                    root.activeApp = title
                    if (!VixenSystem.launchApp(appId, command))
                        root.appLaunchError = "Could not start " + title
                } else {
                    if (VixenSystem.appRunning)
                        VixenSystem.stopApp()
                    root.activeAppId = ""
                    root.activeApp = title
                }
            }

            function animateAppBackdrop(show) {
                appBackdropAnim.stop()
                appBackdropAnim.to = show ? 1 : 0
                appBackdropAnim.restart()
            }

            ListModel {
                id: allAppsModel
            }

            ListModel {
                id: homeAppsModel
            }

            function appIconSource(iconName) {
                return root.dataDirUrl + "/icons/apps/" + iconName + "-" + root.accentName + ".svg"
            }

            function hostFallbackIconSource() {
                return root.dataDirUrl + "/icons/apps/app-generic-" + root.accentName + ".svg"
            }

            function hostAppIsMobile(appId) {
                var list = VixenSystem.hostApps
                for (var i = 0; i < list.length; ++i) {
                    if (list[i].appId === appId)
                        return list[i].mobile === true
                }
                return false
            }

            function hostAppIsGtk(appId) {
                var list = VixenSystem.hostApps
                for (var i = 0; i < list.length; ++i) {
                    if (list[i].appId === appId)
                        return list[i].gtk === true
                }
                return false
            }

            function clampHostPan() {
                root.hostPanX = Math.max(0, Math.min(root.hostPanMaxX, root.hostPanX))
                root.hostPanY = Math.max(0, Math.min(root.hostPanMaxY, root.hostPanY))
            }

            function resetHostPan() {
                root.hostPanAvailable = false
                root.hostPanMaxX = 0
                root.hostPanMaxY = 0
                root.hostPanX = 0
                root.hostPanY = 0
                root.hostJoyX = 0
                root.hostJoyY = 0
                root.hostJoyActive = false
            }

            function hostPanStep() {
                if (!root.hostJoyActive || !root.hostPanAvailable)
                    return
                var speed = 700
                var dt = hostPanTimer.interval / 1000
                root.hostPanX = Math.max(0, Math.min(root.hostPanMaxX,
                                                      root.hostPanX + root.hostJoyX * speed * dt))
                root.hostPanY = Math.max(0, Math.min(root.hostPanMaxY,
                                                      root.hostPanY + root.hostJoyY * speed * dt))
            }

            function clearHostAppExitConfirm() {
                root.hostExitConfirmKind = ""
                root.hostExitConfirmAppId = ""
                root.hostExitConfirmUntil = 0
            }

            function confirmHostAppExit(kind) {
                if (root.activeAppId.indexOf("host:") !== 0)
                    return true
                var now = Date.now()
                if (root.hostExitConfirmKind === kind
                        && root.hostExitConfirmAppId === root.activeAppId
                        && now < root.hostExitConfirmUntil) {
                    root.clearHostAppExitConfirm()
                    return true
                }
                root.hostExitConfirmKind = kind
                root.hostExitConfirmAppId = root.activeAppId
                root.hostExitConfirmUntil = now + 3000
                hostExitConfirmTimer.restart()
                return false
            }

            function rebuildAppCatalog() {
                var entries = []
                for (var i = 0; i < root.baseAppsCatalog.length; ++i) {
                    var base = root.baseAppsCatalog[i]
                    entries.push({
                        title: base.title, icon: base.icon, iconSource: root.appIconSource(base.icon),
                        appId: base.appId, command: base.command, dummy: base.dummy, host: false,
                        mobile: false, addedOrder: entries.length
                    })
                }
                if (VixenSystem.dummyAppsEnabled) {
                    for (var d = 0; d < root.dummyAppsCatalog.length; ++d) {
                        var dummyEntry = root.dummyAppsCatalog[d]
                        entries.push({
                            title: dummyEntry.title, icon: dummyEntry.icon,
                            iconSource: root.appIconSource(dummyEntry.icon),
                            appId: dummyEntry.appId, command: dummyEntry.command,
                            dummy: dummyEntry.dummy, host: false, mobile: false,
                            addedOrder: entries.length
                        })
                    }
                }
                var addedHost = VixenSystem.addedHostAppIds
                var hostApps = VixenSystem.hostApps
                for (var ha = 0; ha < hostApps.length; ++ha) {
                    var hostApp = hostApps[ha]
                    if (addedHost.indexOf(hostApp.appId) < 0)
                        continue
                    entries.push({
                        title: hostApp.title, icon: "",
                        iconSource: hostApp.iconSource && hostApp.iconSource.length > 0
                                    ? hostApp.iconSource : root.hostFallbackIconSource(),
                        appId: hostApp.appId, command: "host",
                        dummy: false, host: true, mobile: hostApp.mobile === true,
                        addedOrder: entries.length
                    })
                }
                if (root.appsSortMode === "name") {
                    entries.sort(function(a, b) { return a.title.localeCompare(b.title) })
                } else if (root.appsSortMode === "pinned") {
                    var pinnedOrder = VixenSystem.pinnedAppIds
                    entries.sort(function(a, b) {
                        var ai = pinnedOrder.indexOf(a.appId)
                        var bi = pinnedOrder.indexOf(b.appId)
                        if (ai >= 0 && bi >= 0)
                            return ai - bi
                        if (ai >= 0)
                            return -1
                        if (bi >= 0)
                            return 1
                        return a.title.localeCompare(b.title)
                    })
                } else if (root.appsSortMode === "recent") {
                    entries.sort(function(a, b) { return b.addedOrder - a.addedOrder })
                }
                allAppsModel.clear()
                for (var s = 0; s < entries.length; ++s)
                    allAppsModel.append(entries[s])
                if (appsListView)
                    appsListView.positionViewAtBeginning()
                var desiredHome = []
                var pinned = VixenSystem.pinnedAppIds
                var maxCount = Math.min(VixenSystem.homeShortcutCount, pinned.length)
                for (var p = 0; p < maxCount; ++p) {
                    for (var e = 0; e < entries.length; ++e) {
                        if (entries[e].appId === pinned[p]) {
                            desiredHome.push(entries[e])
                            break
                        }
                    }
                }
                var homeChanged = desiredHome.length !== homeAppsModel.count
                if (!homeChanged) {
                    for (var h = 0; h < desiredHome.length; ++h) {
                        var cur = homeAppsModel.get(h)
                        var want = desiredHome[h]
                        if (cur.appId !== want.appId || cur.title !== want.title
                                || cur.icon !== want.icon || cur.iconSource !== want.iconSource
                                || cur.command !== want.command || cur.dummy !== want.dummy
                                || cur.host !== want.host || cur.mobile !== want.mobile) {
                            homeChanged = true
                            break
                        }
                    }
                }
                if (homeChanged) {
                    homeAppsModel.clear()
                    for (var h2 = 0; h2 < desiredHome.length; ++h2)
                        homeAppsModel.append(desiredHome[h2])
                }
                root.launcherRevision++
            }

            function enterHomeOrganizeMode() {
                if (root.homeOrganizing || root.activeApp !== "" || root.locked
                        || root.quickSettingsOpen || root.powerMenuOpen || root.splashActive
                        || root.appsScreenProgress > 0.001)
                    return
                root.homeUnpinConfirmAppId = ""
                root.homeOrganizing = true
            }

            function exitHomeOrganizeMode() {
                if (!root.homeOrganizing || root.homeRemovingAppId !== "")
                    return
                root.homeOrganizing = false
                root.homeUnpinConfirmAppId = ""
                var ids = []
                for (var i = 0; i < homeAppsModel.count; ++i)
                    ids.push(homeAppsModel.get(i).appId)
                VixenSystem.setPinnedAppOrder(ids)
            }

            function confirmUnpinHomeApp(appId) {
                if (root.homeRemovingAppId !== "")
                    return
                var idx = -1
                for (var i = 0; i < homeAppsModel.count; ++i) {
                    if (homeAppsModel.get(i).appId === appId) {
                        idx = i
                        break
                    }
                }
                if (idx < 0)
                    return
                var below = homeAppsModel.count - idx - 1
                var total = Math.max(280, below > 0 ? 40 + (below - 1) * 50 + 260 : 0) + 30
                root.homeUnpinConfirmAppId = ""
                root.homeRemovingIndex = idx
                root.homeRemovingAppId = appId
                homeRemoveTimer.interval = total
                homeRemoveTimer.restart()
            }

            function removeHomeApp(appId) {
                for (var i = 0; i < homeAppsModel.count; ++i) {
                    if (homeAppsModel.get(i).appId === appId) {
                        homeAppsModel.remove(i)
                        return
                    }
                }
            }

            function moveHomeApp(from, to) {
                if (from === to || from < 0 || to < 0
                        || from >= homeAppsModel.count || to >= homeAppsModel.count)
                    return
                homeAppsModel.move(from, to, 1)
            }

            Timer {
                id: homeRemoveTimer
                repeat: false
                onTriggered: {
                    var appId = root.homeRemovingAppId
                    var idx = root.homeRemovingIndex
                    if (appId !== "" && idx >= 0 && idx < homeAppsModel.count
                            && homeAppsModel.get(idx).appId === appId) {
                        homeAppsModel.remove(idx)
                    }
                    root.homeRemovingIndex = -1
                    root.homeRemovingAppId = ""
                }
            }

            Timer {
                id: hostPanTimer
                interval: 16
                repeat: true
                running: root.hostJoyActive && root.hostPanAvailable
                onTriggered: root.hostPanStep()
            }

            Timer {
                id: hostExitConfirmTimer
                interval: 3000
                repeat: false
                onTriggered: root.clearHostAppExitConfirm()
            }

            function selectAppsSort(mode) {
                root.appsSortMode = mode
                appsHeaderFilter.close()
                root.rebuildAppCatalog()
                appsListView.positionViewAtBeginning()
            }

            function isPinned(appId) {
                // Reading launcherRevision makes bindings re-evaluate whenever
                // pinnedApps changes in VixenSystem.
                var rev = root.launcherRevision
                var list = VixenSystem.pinnedAppIds
                for (var i = 0; i < list.length; ++i) {
                    if (list[i] === appId)
                        return true
                }
                return false
            }

            function beginPinPrompt(appId, title, index) {
                if (root.pinPromptAppId !== "" || root.appsScreenDisabled)
                    return
                appsHeaderFilter.close()
                root.pinPromptFull = false
                root.pinPromptAppId = appId
                root.pinPromptTitle = title
                root.pinPromptIndex = index
                root.pinPromptIsUnpin = root.isPinned(appId)
            }

            function cancelPinPrompt() {
                root.pinPromptAppId = ""
                root.pinPromptTitle = ""
                root.pinPromptIndex = -1
                root.pinPromptIsUnpin = false
                root.pinPromptFull = false
            }

            function confirmPinPrompt() {
                if (root.pinPromptAppId === "")
                    return
                if (!root.pinPromptIsUnpin
                        && VixenSystem.pinnedAppIds.length >= VixenSystem.homeShortcutCount) {
                    // Home is full: shake the target row and wait for a tap to
                    // dismiss; do not override an existing pinned shortcut.
                    root.pinPromptFull = true
                    return
                }
                var appId = root.pinPromptAppId
                root.cancelPinPrompt()
                VixenSystem.togglePinnedApp(appId)
            }

            function handlePinPromptClick(mx, my) {
                if (root.pinPromptAppId === "")
                    return
                if (root.pinPromptFull) {
                    root.cancelPinPrompt()
                    return
                }
                var item = appsListView.itemAtIndex(root.pinPromptIndex)
                if (item) {
                    var pos = item.mapToItem(appsScreen, 0, 0)
                    if (mx >= pos.x && mx <= pos.x + item.width
                            && my >= pos.y && my <= pos.y + item.height) {
                        root.confirmPinPrompt()
                        return
                    }
                }
                root.cancelPinPrompt()
            }

            function openAppsScreen() {
                if (root.appsScreenDisabled || root.activeApp !== "" || root.locked
                        || root.quickSettingsOpen || root.powerMenuOpen || root.splashActive)
                    return
                appsScreenSlideAnim.stop()
                appsHeaderFilter.close()
                root.appsScreenDragging = false
                root.appsScreenOpen = true
                root.appsScreenAnimating = true
                appsScreenSlideAnim.to = 1
                appsScreenSlideAnim.restart()
            }

            function closeAppsScreen() {
                appsScreenSlideAnim.stop()
                root.cancelPinPrompt()
                appsHeaderFilter.close()
                root.appsScreenDragging = false
                root.appsScreenOpen = false
                root.appsScreenAnimating = true
                appsScreenSlideAnim.to = 0
                appsScreenSlideAnim.restart()
            }

            function finishAppsSwipe(targetOpen) {
                appsScreenSlideAnim.stop()
                root.cancelPinPrompt()
                appsHeaderFilter.close()
                root.appsScreenDragging = false
                root.appsScreenOpen = targetOpen === true
                root.appsScreenAnimating = true
                appsScreenSlideAnim.to = root.appsScreenOpen ? 1 : 0
                appsScreenSlideAnim.restart()
            }

            Connections {
                target: VixenSystem
                function onHomeLayoutChanged() {
                    root.rebuildAppCatalog()
                }
                function onHostAppsChanged() {
                    root.rebuildAppCatalog()
                }
                function onDebugChanged() {
                    root.rebuildAppCatalog()
                    if (root.appsScreenDisabled) {
                        appsScreenSlideAnim.stop()
                        root.cancelPinPrompt()
                        appsHeaderFilter.close()
                        root.appsScreenDragging = false
                        root.appsScreenOpen = false
                        root.appsScreenAnimating = false
                        root.appsScreenProgress = 0
                    }
                }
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
                root.resetQuickSettingsImmediate()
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
                // Back/home gestures are intentionally blocked on Home and All Apps.
                if (root.activeApp === "")
                    return
                if (!root.confirmHostAppExit("back"))
                    return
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
                root.resetHostPan()
                root.clearHostAppExitConfirm()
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
                if (root.activeAppId.indexOf("host:") === 0
                        && root.hostAppIsGtk(root.activeAppId))
                    toplevel.sendFullscreen(Qt.size(w, h))
                else
                    toplevel.sendConfigure(Qt.size(w, h), [])
            }

            function reconfigureSurfaces() {
                for (var i = 0; i < root.surfaceToplevels.length; ++i)
                    root.configureToplevel(root.surfaceToplevels[i])
            }

            onWidthChanged: root.reconfigureSurfaces()
            onHeightChanged: root.reconfigureSurfaces()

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
                PauseAnimation { duration: 1000 }
                SequentialAnimation {
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: 0
                        to: -16
                        duration: 160
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: -16
                        to: 0
                        duration: 300
                        easing.type: Easing.InOutCubic
                    }
                }
                PauseAnimation { duration: 2000 }
                SequentialAnimation {
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: 0
                        to: -16
                        duration: 160
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: -16
                        to: 0
                        duration: 300
                        easing.type: Easing.InOutCubic
                    }
                }
                PauseAnimation { duration: 2000 }
                SequentialAnimation {
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: 0
                        to: -16
                        duration: 160
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: root
                        property: "lockChevronOffset"
                        from: -16
                        to: 0
                        duration: 300
                        easing.type: Easing.InOutCubic
                    }
                }
            }

            Timer {
                id: lockHintTimer
                // First chevron jump starts after 1 s (460 ms animation), then
                // the hint swaps to the charge row after the 2 s interval.
                interval: 3460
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
                id: qsProgressAnim
                target: root
                property: "qsProgress"
                easing.type: Easing.OutCubic
                onFinished: {
                    if (root.qsProgress <= 0.001) {
                        root.qsProgress = 0
                        if (!root.quickSettingsOpen)
                            root.qsOverscroll = 0
                    } else if (root.qsProgress >= 0.999) {
                        root.qsProgress = 1
                    }
                }
            }

            NumberAnimation {
                id: qsOverscrollAnim
                target: root
                property: "qsOverscroll"
                duration: 200
                easing.type: Easing.OutCubic
            }

            NumberAnimation {
                id: appsScreenSlideAnim
                target: root
                property: "appsScreenProgress"
                duration: 300
                easing.type: Easing.OutCubic
                onFinished: {
                    root.appsScreenAnimating = false
                    root.appsScreenProgress = root.appsScreenOpen ? 1 : 0
                }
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
                property color tickerPrimaryColor: root.textPrimaryColor
                property color tickerSecondaryColor: root.textSecondaryColor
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
                    layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                    layer.smooth: true
                    layer.mipmap: true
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
                                    color: ticker.tickerPrimaryColor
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
                                    color: ticker.tickerSecondaryColor
                                    font.pixelSize: 28
                                }
                            }
                            Row {
                                id: copy2
                                visible: ticker.overflow
                                spacing: 12
                                Text {
                                    text: ticker.tickerTitle
                                    color: ticker.tickerPrimaryColor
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
                                    color: ticker.tickerSecondaryColor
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
                    layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                    layer.smooth: true
                    layer.mipmap: true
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
                layer.enabled: root.qsLayerActive || root.lockLayerActive
                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                layer.smooth: true
                layer.mipmap: true
                x: root.contentX * root.uiScale
                y: 0
                width: root.contentWidth
                height: root.logicalHeight
                scale: root.uiScale
                transformOrigin: Item.TopLeft
                antialiasing: true
                smooth: true
                opacity: shellRoot.opacity
                enabled: !root.splashActive

            // Home/status-bar wallpaper (lock screen draws its own copy so it
            // covers the Home widgets while visible and slides with unlock).
            Item {
                id: shellWallpaper
                anchors.fill: parent
                visible: root.wallpaperSource !== ""
                         && (root.activeApp === "" || root.backGestureActive || root.homeGestureActive)
                         && (!root.locked || root.lockPrep || root.lockDragY > 0.5
                             || root.lockAnimating)

                Image {
                    mipmap: true
                    anchors.fill: parent
                    source: root.wallpaperSource
                    sourceSize.width: Math.max(1, Math.round(root.contentWidth * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(root.logicalHeight * root.assetScale))
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
                Rectangle {
                    anchors.fill: parent
                    visible: root.wallpaperSource !== "" && !root.isLight
                    color: root.backgroundColor
                    opacity: 0.42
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
                visible: (root.activeApp === "" || root.backGestureActive || root.homeGestureActive || opacity > 0)
                         && root.appsScreenProgress < 0.999
                opacity: (root.activeApp === "" || root.backGestureActive || root.homeGestureActive) ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                transform: Translate { x: -root.appsScreenProgress * root.logicalWidth }

                // Fade the Home content out while sliding left to reveal All Apps
                // and fade it back in when sliding right to return. Keeping this
                // on an inner item preserves the existing app-transition fade.
                Item {
                    id: homeContent
                    anchors.fill: parent
                    opacity: Math.max(0, 1 - root.appsScreenProgress)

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
                            color: root.homeTextSecondaryColor
                            font.pixelSize: 28
                        }

                        Text {
                            text: root.clockText
                            color: root.homeTextPrimaryColor
                            font.pixelSize: 128
                            font.weight: Font.Light
                        }

                        Text {
                            text: root.dateText
                            color: root.accentColor
                            font.pixelSize: 30
                        }
                    }

                    ListView {
                        id: appList
                        z: 20
                        anchors.top: homeHeader.bottom
                        anchors.topMargin: 42 + root.verticalExtra * 0.15
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.leftMargin: 32
                        anchors.rightMargin: 32
                        height: contentHeight
                        spacing: 12 + root.verticalExtra * 0.08
                        interactive: false
                        boundsBehavior: Flickable.StopAtBounds
                        model: homeAppsModel

                        add: Transition {
                            NumberAnimation {
                                property: "opacity"
                                from: 0
                                to: 1
                                duration: 180
                                easing.type: Easing.OutCubic
                            }
                        }
                        addDisplaced: Transition {
                            NumberAnimation {
                                properties: "y"
                                duration: 220
                                easing.type: Easing.OutCubic
                            }
                        }
                        move: Transition {
                            NumberAnimation {
                                properties: "y"
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }
                        moveDisplaced: Transition {
                            NumberAnimation {
                                properties: "y"
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }

                        delegate: Item {
                            id: appRow
                            readonly property int rowIndex: index
                            readonly property string rowAppId: appId
                            readonly property string rowTitle: title
                            readonly property string rowCommand: command
                            readonly property bool rowDummy: dummy
                            readonly property bool isRemoving: root.homeRemovingAppId !== ""
                                                                && root.homeRemovingAppId === rowAppId
                            readonly property bool isBelowRemoval: root.homeRemovingAppId !== ""
                                                                  && rowIndex > root.homeRemovingIndex
                            readonly property bool isConfirmTarget: root.homeUnpinConfirmAppId === rowAppId
                            readonly property real rowStep: height + appList.spacing
                            property bool dragActive: false
                            property bool dragArmed: false
                            property real liftOffset: 0
                            property real shakeDelay: Math.floor(Math.random() * 150)
                            property real shakeDuration: 65 + Math.floor(Math.random() * 45)
                            property real shakeAngle: 0.55 + Math.random() * 0.35
                            width: appList.width
                            height: 92
                            rotation: 0
                            z: dragActive || dragArmed ? 5 : 0
                            transform: [
                                Translate { id: rowSwipeTranslate; x: 0 },
                                Translate { id: rowDragTranslate; y: 0 },
                                Translate { id: rowLiftTranslate; y: appRow.liftOffset }
                            ]

                            SequentialAnimation {
                                id: rowShakeAnim
                                loops: Animation.Infinite
                                running: root.homeOrganizing
                                         && root.homeUnpinConfirmAppId === ""
                                         && root.homeRemovingAppId === ""
                                         && !appRow.dragActive && !appRow.dragArmed
                                         && !appRow.isRemoving
                                onRunningChanged: {
                                    if (!running)
                                        appRow.rotation = 0
                                }
                                PauseAnimation { duration: appRow.shakeDelay }
                                NumberAnimation {
                                    target: appRow
                                    property: "rotation"
                                    from: -appRow.shakeAngle
                                    to: appRow.shakeAngle
                                    duration: appRow.shakeDuration
                                    easing.type: Easing.InOutSine
                                }
                                NumberAnimation {
                                    target: appRow
                                    property: "rotation"
                                    from: appRow.shakeAngle
                                    to: -appRow.shakeAngle
                                    duration: appRow.shakeDuration
                                    easing.type: Easing.InOutSine
                                }
                            }

                            NumberAnimation {
                                id: rowSwipeAnim
                                target: rowSwipeTranslate
                                property: "x"
                                from: 0
                                to: appRow.width + 48
                                duration: 270
                                easing.type: Easing.OutCubic
                            }

                            SequentialAnimation {
                                id: rowLiftAnim
                                PauseAnimation { id: rowLiftPause; duration: 0 }
                                NumberAnimation {
                                    target: appRow
                                    property: "liftOffset"
                                    from: 0
                                    to: -appRow.rowStep
                                    duration: 220
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Connections {
                                target: appRow
                                function onIsRemovingChanged() {
                                    if (appRow.isRemoving) {
                                        appRow.dragActive = false
                                        appRow.dragArmed = false
                                        appRow.rotation = 0
                                        rowSwipeTranslate.x = 0
                                        rowSwipeAnim.restart()
                                    }
                                }
                                function onIsBelowRemovalChanged() {
                                    if (appRow.isBelowRemoval) {
                                        appRow.liftOffset = 0
                                        rowLiftPause.duration = 40
                                            + (appRow.rowIndex - root.homeRemovingIndex - 1) * 50
                                        rowLiftAnim.restart()
                                    }
                                }
                            }

                            Connections {
                                target: root
                                function onHomeRemovingAppIdChanged() {
                                    if (root.homeRemovingAppId === "") {
                                        rowLiftAnim.stop()
                                        rowLiftPause.duration = 0
                                        appRow.liftOffset = 0
                                        rowSwipeAnim.stop()
                                        rowSwipeTranslate.x = 0
                                    }
                                }
                            }

                            Item {
                                id: rowContent
                                anchors.fill: parent
                                opacity: root.homeUnpinConfirmAppId !== ""
                                         ? (appRow.isConfirmTarget ? 1.0 : 0.34)
                                         : (rowMouse.pressed && !root.homeOrganizing ? 0.55 : 1.0)
                                scale: appRow.dragActive || appRow.dragArmed ? 1.02 : 1.0
                                Behavior on opacity {
                                    NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                }
                                Behavior on scale {
                                    NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                                }

                                MouseArea {
                                    id: rowMouse
                                    anchors.fill: parent
                                    property bool longPressFired: false
                                    onPressed: longPressFired = false
                                    onPressAndHold: {
                                        longPressFired = true
                                        if (root.homeOrganizing) {
                                            if (root.homeUnpinConfirmAppId === ""
                                                    && root.homeRemovingAppId === "")
                                                appRow.dragArmed = true
                                        } else {
                                            root.enterHomeOrganizeMode()
                                        }
                                    }
                                    onReleased: {
                                        if (!appRow.dragActive)
                                            appRow.dragArmed = false
                                    }
                                    onCanceled: {
                                        if (!appRow.dragActive)
                                            appRow.dragArmed = false
                                    }
                                    onClicked: {
                                        if (longPressFired) {
                                            longPressFired = false
                                            return
                                        }
                                        if (root.homeOrganizing) {
                                            if (root.homeUnpinConfirmAppId !== "")
                                                root.homeUnpinConfirmAppId = ""
                                            return
                                        }
                                        if (!appRow.rowDummy)
                                            root.launchAppFromTile(appRow.rowTitle,
                                                                   appRow.rowAppId,
                                                                   appRow.rowCommand)
                                    }
                                }

                                Image {
                                    mipmap: true
                                    id: appIcon
                                    anchors.left: parent.left
                                    anchors.leftMargin: 4
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 42
                                    height: 42
                                    source: iconSource
                                    sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    layer.enabled: root.homeIconShadow
                                    layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                    layer.smooth: true
                                    layer.mipmap: true
                                    layer.effect: MultiEffect {
                                        shadowEnabled: true
                                        shadowColor: root.accentColor
                                        shadowOpacity: 0.88
                                        shadowBlur: 0.55
                                        shadowHorizontalOffset: 0
                                        shadowVerticalOffset: 2
                                    }
                                }

                                Text {
                                    anchors.left: appIcon.right
                                    anchors.leftMargin: 24
                                    anchors.right: rowRightSide.left
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    visible: appRow.isConfirmTarget
                                             || !(appId === "music" && VixenSystem.nowPlayingVisible)
                                    text: appRow.isConfirmTarget
                                          ? "Unpin " + appRow.rowTitle + "?" : appRow.rowTitle
                                    color: appRow.isConfirmTarget ? root.accentColor : root.homeTextPrimaryColor
                                    font.pixelSize: 33
                                    elide: Text.ElideRight
                                }

                                NowPlayingTicker {
                                    id: musicTicker
                                    anchors.left: appIcon.right
                                    anchors.leftMargin: 24
                                    anchors.right: rowRightSide.left
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 64
                                    tickerPrimaryColor: root.homeTextPrimaryColor
                                    tickerSecondaryColor: root.homeTextSecondaryColor
                                    visible: appId === "music" && home.visible
                                             && VixenSystem.nowPlayingVisible
                                             && !appRow.isConfirmTarget
                                }

                                Item {
                                    id: rowRightSide
                                    anchors.right: parent.right
                                    anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    height: 92
                                    width: root.homeOrganizing ? 200 : 24
                                    Behavior on width {
                                        NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                                    }

                                    Text {
                                        id: rowChevron
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "\u203a"
                                        color: root.accentColor
                                        opacity: 0.55
                                        visible: !root.homeOrganizing
                                        font.pixelSize: 34
                                        layer.enabled: root.homeIconShadow
                                        layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                        layer.smooth: true
                                        layer.mipmap: true
                                        layer.effect: MultiEffect {
                                            shadowEnabled: true
                                            shadowColor: root.accentColor
                                            shadowOpacity: 0.9
                                            shadowBlur: 0.55
                                            shadowHorizontalOffset: 0
                                            shadowVerticalOffset: 2
                                        }
                                    }

                                    Row {
                                        id: organizeControls
                                        visible: root.homeOrganizing
                                        anchors.right: parent.right
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 200
                                        height: 92
                                        spacing: 18

                                        Item {
                                            id: unpinTarget
                                            width: 78
                                            height: 92

                                            Image {
                                                mipmap: true
                                                id: unpinIcon
                                                anchors.centerIn: parent
                                                width: 28
                                                height: 38
                                                source: root.dataDirUrl + "/icons/pin-" + root.accentName + ".svg"
                                                sourceSize.width: Math.max(1, Math.round(28 * root.assetScale))
                                                sourceSize.height: Math.max(1, Math.round(38 * root.assetScale))
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                opacity: unpinMouse.pressed ? 0.45 : 0.95
                                                Behavior on opacity { NumberAnimation { duration: 90 } }
                                            }

                                            MouseArea {
                                                id: unpinMouse
                                                anchors.fill: parent
                                                enabled: root.homeOrganizing
                                                         && root.homeRemovingAppId === ""
                                                preventStealing: true
                                                onClicked: {
                                                    if (root.homeUnpinConfirmAppId === appRow.rowAppId) {
                                                        root.confirmUnpinHomeApp(appRow.rowAppId)
                                                    } else if (root.homeUnpinConfirmAppId === "") {
                                                        root.homeUnpinConfirmAppId = appRow.rowAppId
                                                    } else {
                                                        root.homeUnpinConfirmAppId = ""
                                                    }
                                                }
                                            }
                                        }

                                        Item {
                                            id: dragHandleTarget
                                            width: 104
                                            height: 92

                                            Image {
                                                mipmap: true
                                                anchors.centerIn: parent
                                                width: 26
                                                height: 39
                                                source: root.dataDirUrl + "/icons/drag-handle-" + root.accentName + ".svg"
                                                sourceSize.width: Math.max(1, Math.round(26 * root.assetScale))
                                                sourceSize.height: Math.max(1, Math.round(39 * root.assetScale))
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                                opacity: appRow.dragActive || appRow.dragArmed ? 1.0 : 0.85
                                                Behavior on opacity { NumberAnimation { duration: 100 } }
                                            }

                                            MouseArea {
                                                id: dragHandleMouse
                                                anchors.fill: parent
                                                enabled: root.homeOrganizing
                                                         && root.homeUnpinConfirmAppId === ""
                                                         && root.homeRemovingAppId === ""
                                                onPressed: dragHoldTimer.start()
                                                onReleased: {
                                                    dragHoldTimer.stop()
                                                    if (!appRow.dragActive)
                                                        appRow.dragArmed = false
                                                }
                                                onCanceled: {
                                                    dragHoldTimer.stop()
                                                    if (!appRow.dragActive)
                                                        appRow.dragArmed = false
                                                }
                                                onClicked: {}

                                                Timer {
                                                    id: dragHoldTimer
                                                    interval: 280
                                                    repeat: false
                                                    onTriggered: {
                                                        if (dragHandleMouse.pressed)
                                                            appRow.dragArmed = true
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            DragHandler {
                                id: organizeDrag
                                target: null
                                enabled: root.homeOrganizing
                                         && root.homeUnpinConfirmAppId === ""
                                         && root.homeRemovingAppId === ""
                                         && !appRow.isRemoving
                                dragThreshold: appRow.dragArmed ? 0 : 10
                                xAxis.enabled: false
                                yAxis.enabled: true
                                minimumPointCount: 1
                                maximumPointCount: 1
                                grabPermissions: PointerHandler.CanTakeOverFromAnything

                                property int startIndex: -1
                                property real lastTranslationY: 0
                                readonly property real rowStep: appRow.rowStep

                                onActiveChanged: {
                                    if (active) {
                                        startIndex = appRow.rowIndex
                                        lastTranslationY = 0
                                        rowDragTranslate.y = 0
                                        appRow.dragArmed = true
                                        appRow.dragActive = true
                                    } else if (appRow.dragActive) {
                                        var delta = Math.round(lastTranslationY / Math.max(1, rowStep))
                                        var count = homeAppsModel.count
                                        var targetIndex = Math.max(0, Math.min(count - 1, startIndex + delta))
                                        appRow.dragActive = false
                                        appRow.dragArmed = false
                                        rowDragTranslate.y = 0
                                        if (targetIndex !== startIndex)
                                            root.moveHomeApp(startIndex, targetIndex)
                                    }
                                }

                                onActiveTranslationChanged: {
                                    if (!active)
                                        return
                                    var step = Math.max(1, rowStep)
                                    var count = homeAppsModel.count
                                    var minOffset = -startIndex * step
                                    var maxOffset = Math.max(0, (count - 1 - startIndex) * step)
                                    var ty = Math.max(minOffset, Math.min(maxOffset, activeTranslation.y))
                                    rowDragTranslate.y = ty
                                    lastTranslationY = ty
                                }
                            }
                        }
                    }

                    // Dims the Home screen behind a pending unpin confirmation;
                    // rows remain above the overlay so the target stays bright.
                    Rectangle {
                        id: homeUnpinDimOverlay
                        anchors.fill: parent
                        z: 16
                        color: "#000000"
                        opacity: root.homeUnpinConfirmAppId !== "" ? 0.46 : 0
                        visible: opacity > 0.001
                        Behavior on opacity {
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }
                    }

                    // Tapping anywhere outside a shortcut while organising stops
                    // the shake and locks the new order; while an unpin prompt is
                    // pending the first outside tap dismisses it instead.
                    MouseArea {
                        id: homeOrganizeBackdrop
                        anchors.fill: parent
                        z: 17
                        visible: root.homeOrganizing
                        onClicked: {
                            if (root.homeRemovingAppId !== "")
                                return
                            if (root.homeUnpinConfirmAppId !== "") {
                                root.homeUnpinConfirmAppId = ""
                                return
                            }
                            root.exitHomeOrganizeMode()
                        }
                    }

                    // Separate right-aligned Home swipe hint for the All Apps screen.
                    Item {
                        id: appsSwipeHint
                        visible: !root.appsScreenDisabled
                        anchors.right: parent.right
                        anchors.rightMargin: 32
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 26
                        height: 44
                        width: swipeHintRow.width

                        Row {
                            id: swipeHintRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Swipe left for apps"
                                color: root.homeTextMutedColor
                                font.pixelSize: 21
                                layer.enabled: root.homeIconShadow
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.9
                                    shadowBlur: 0.6
                                    shadowHorizontalOffset: 1
                                    shadowVerticalOffset: 2
                                }
                            }

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "\u203a"
                                color: root.accentColor
                                opacity: 0.5
                                font.pixelSize: 30
                                layer.enabled: root.homeIconShadow
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.9
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.openAppsScreen()
                        }
                    }
                }
            }

            // All Apps screen (revealed from the right while Home slides out
            // to the left). It has its own theme/accent-aware background and a
            // vertically scrolling list of unboxed app shortcuts. Pinned apps
            // show a pin icon beside the chevron; long-press opens an inline
            // Pin/Unpin confirmation on the target shortcut.
            Item {
                id: appsScreen
                anchors.fill: parent
                visible: root.appsScreenProgress > 0.001 && !root.appsScreenDisabled
                enabled: root.activeApp === ""
                transform: Translate { x: (1 - root.appsScreenProgress) * root.logicalWidth }

                Rectangle {
                    anchors.fill: parent
                    color: root.backgroundColor
                }

                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop {
                            position: 0.0
                            color: root.accentTint(root.isLight ? 0.16 : 0.26)
                        }
                        GradientStop {
                            position: 0.30
                            color: root.accentTint(root.isLight ? 0.05 : 0.07)
                        }
                        GradientStop {
                            position: 1.0
                            color: root.accentTint(0.0)
                        }
                    }
                }

                VixenHeaderFilter {
                    id: appsHeaderFilter
                    z: root.pinPromptAppId !== "" ? 10 : 40
                    anchors.top: parent.top
                    anchors.topMargin: root.statusBarHeightLogical + 24 + root.verticalExtra * 0.20
                    anchors.left: parent.left
                    anchors.leftMargin: 32
                    anchors.right: parent.right
                    anchors.rightMargin: 32
                    title: "Apps"
                    options: root.appsSortOptions
                    currentKey: root.appsSortMode
                    prefix: "Sort · "
                    accentColor: root.accentColor
                    textPrimaryColor: root.textPrimaryColor
                    textSecondaryColor: root.textSecondaryColor
                    chevronSource: root.dataDirUrl + "/icons/back-chevron-" + root.accentName + ".svg"
                    onOptionSelected: (key) => root.selectAppsSort(key)
                }

                // Invisible backdrop below the header: tapping outside the sort
                // dropdown dismisses it instead of activating a shortcut.
                MouseArea {
                    anchors.fill: parent
                    z: 30
                    visible: appsHeaderFilter.expanded && root.pinPromptAppId === ""
                    onClicked: appsHeaderFilter.close()
                }

                // Dims the All Apps background + header while a pin prompt is
                // active; non-target rows dim individually, and the list sits
                // above this overlay so the target shortcut stays undimmed.
                Rectangle {
                    id: pinDimOverlay
                    anchors.fill: parent
                    z: 20
                    color: "#000000"
                    opacity: root.pinPromptAppId !== "" ? 0.46 : 0
                    visible: opacity > 0.001
                    Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                }

                Item {
                    id: appsListWrap
                    z: root.pinPromptAppId !== "" ? 30 : 10
                    anchors.top: appsHeaderFilter.bottom
                    anchors.topMargin: 20 + root.verticalExtra * 0.10
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 32
                    anchors.rightMargin: 32
                    anchors.bottomMargin: 24
                    clip: true

                    readonly property real bottomOverscroll: (appsListView.contentHeight > appsListView.height + 0.5)
                        ? Math.max(0, appsListView.contentY + appsListView.height - appsListView.contentHeight)
                        : 0
                    readonly property real topOverscroll: Math.max(0, -appsListView.contentY)
                    readonly property real stretchScale: 1.0
                        + Math.min(0.06, Math.max(bottomOverscroll, topOverscroll)
                                     / Math.max(1, appsListView.height) * 0.30)

                    ListView {
                        id: appsListView
                        anchors.fill: parent
                        cacheBuffer: 320
                        displayMarginBeginning: 320
                        displayMarginEnd: 320
                        Component.onCompleted: contentItem.transform = [appsListScale, appsListTranslate]
                        clip: true
                        spacing: 12 + root.verticalExtra * 0.08
                        boundsBehavior: Flickable.DragAndOvershootBounds
                        rebound: Transition {
                            NumberAnimation {
                                properties: "x,y"
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }
                        flickableDirection: Flickable.VerticalFlick
                        model: allAppsModel

                        delegate: Item {
                            id: allAppsRow
                            readonly property string rowTitle: title
                            readonly property string rowAppId: appId
                            readonly property string rowCommand: command
                            readonly property bool rowDummy: dummy
                            readonly property int rowIndex: index
                            width: appsListView.width
                            height: 92
                            opacity: root.pinPromptAppId === rowAppId
                                     ? 1.0
                                     : (root.pinPromptAppId !== ""
                                        ? 0.34
                                        : (allAppsMouse.pressed ? 0.55 : 1.0))
                            Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

                            transform: Translate { id: rowShakeTranslate; x: 0 }

                            SequentialAnimation {
                                id: rowShakeAnim
                                NumberAnimation {
                                    target: rowShakeTranslate
                                    property: "x"
                                    from: 0; to: -10
                                    duration: 45
                                    easing.type: Easing.OutQuad
                                }
                                NumberAnimation {
                                    target: rowShakeTranslate
                                    property: "x"
                                    from: -10; to: 10
                                    duration: 60
                                    easing.type: Easing.InOutQuad
                                }
                                NumberAnimation {
                                    target: rowShakeTranslate
                                    property: "x"
                                    from: 10; to: -7
                                    duration: 50
                                    easing.type: Easing.InOutQuad
                                }
                                NumberAnimation {
                                    target: rowShakeTranslate
                                    property: "x"
                                    from: -7; to: 7
                                    duration: 45
                                    easing.type: Easing.InOutQuad
                                }
                                NumberAnimation {
                                    target: rowShakeTranslate
                                    property: "x"
                                    from: 7; to: 0
                                    duration: 40
                                    easing.type: Easing.OutQuad
                                }
                            }

                            Connections {
                                target: root
                                function onPinPromptFullChanged() {
                                    if (root.pinPromptFull && root.pinPromptAppId === allAppsRow.rowAppId) {
                                        rowShakeTranslate.x = 0
                                        rowShakeAnim.restart()
                                    }
                                }
                                function onPinPromptAppIdChanged() {
                                    if (root.pinPromptAppId !== allAppsRow.rowAppId) {
                                        rowShakeAnim.stop()
                                        rowShakeTranslate.x = 0
                                    }
                                }
                            }

                            Image {
                                mipmap: true
                                id: allAppsIcon
                                anchors.left: parent.left
                                anchors.leftMargin: 4
                                anchors.verticalCenter: parent.verticalCenter
                                width: 42
                                height: 42
                                source: iconSource
                                sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }

                            Text {
                                anchors.left: allAppsIcon.right
                                anchors.leftMargin: 24
                                anchors.right: allAppsRightIcons.left
                                anchors.rightMargin: 12
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.pinPromptAppId === allAppsRow.rowAppId
                                      ? (root.pinPromptFull
                                         ? "List full"
                                         : ((root.pinPromptIsUnpin ? "Unpin " : "Pin ")
                                            + allAppsRow.rowTitle + "?"))
                                      : allAppsRow.rowTitle
                                color: root.pinPromptAppId === allAppsRow.rowAppId
                                       ? root.accentColor : root.textPrimaryColor
                                font.pixelSize: 33
                                elide: Text.ElideRight
                            }

                            Row {
                                id: allAppsRightIcons
                                anchors.right: parent.right
                                anchors.rightMargin: 6
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 14

                                Image {
                                    mipmap: true
                                    id: allAppsPinIcon
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 26
                                    height: 36
                                    source: root.dataDirUrl + "/icons/pin-" + root.accentName + ".svg"
                                    sourceSize.width: Math.max(1, Math.round(26 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(36 * root.assetScale))
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                    visible: root.isPinned(allAppsRow.rowAppId)
                                    opacity: 0.95
                                }

                                Text {
                                    id: allAppsChevron
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "\u203a"
                                    color: root.accentColor
                                    opacity: 0.55
                                    font.pixelSize: 34
                                }
                            }

                            MouseArea {
                                id: allAppsMouse
                                anchors.fill: parent
                                property bool longPressFired: false
                                onPressed: longPressFired = false
                                onPressAndHold: {
                                    longPressFired = true
                                    root.beginPinPrompt(allAppsRow.rowAppId,
                                                        allAppsRow.rowTitle,
                                                        allAppsRow.rowIndex)
                                }
                                onClicked: {
                                    if (longPressFired) {
                                        longPressFired = false
                                        return
                                    }
                                    if (root.pinPromptAppId !== "")
                                        return
                                    if (!allAppsRow.rowDummy)
                                        root.launchAppFromTile(allAppsRow.rowTitle,
                                                               allAppsRow.rowAppId,
                                                               allAppsRow.rowCommand)
                                }
                            }
                        }
                    }

                    Item {
                        visible: false
                        transform: [
                            Scale {
                                id: appsListScale
                                origin.x: appsListWrap.width / 2
                                origin.y: (appsListWrap.bottomOverscroll > 0 && appsListView.contentItem)
                                           ? appsListView.contentItem.height : 0
                                xScale: 1.0
                                yScale: appsListWrap.stretchScale
                            },
                            Translate {
                                id: appsListTranslate
                                y: appsListWrap.bottomOverscroll > 0
                                   ? appsListWrap.bottomOverscroll
                                   : (appsListWrap.topOverscroll > 0 ? -appsListWrap.topOverscroll : 0)
                            }
                        ]
                    }
                }

                // Transparent click catcher above the list while the pin prompt
                // is active: tapping the target confirms, tapping elsewhere cancels.
                MouseArea {
                    id: pinPromptClickArea
                    anchors.fill: parent
                    z: 50
                    visible: root.pinPromptAppId !== ""
                    onClicked: (mouse) => root.handlePinPromptClick(mouse.x, mouse.y)
                }
            }

            // Home ↔ All Apps horizontal swipe. Active only on the launcher
            // screens (never inside apps) and not while a shell overlay or lock
            // screen is showing.
            DragHandler {
                id: launcherSwipe
                target: null
                enabled: root.activeApp === "" && !root.locked
                         && !root.quickSettingsOpen && !root.powerMenuOpen
                         && !root.splashActive && !root.appsScreenAnimating
                         && !root.appsScreenDisabled && root.pinPromptAppId === ""
                         && !appsHeaderFilter.expanded && !root.homeOrganizing
                xAxis.enabled: true
                yAxis.enabled: false
                minimumPointCount: 1
                maximumPointCount: 1
                grabPermissions: PointerHandler.CanTakeOverFromAnything

                property real startProgress: 0
                property real lastTranslationX: 0
                property real lastTimeMs: 0
                property real velocity: 0

                onActiveChanged: {
                    if (active) {
                        appsScreenSlideAnim.stop()
                        root.appsScreenDragging = true
                        startProgress = root.appsScreenProgress
                        lastTranslationX = 0
                        lastTimeMs = Date.now()
                        velocity = 0
                    } else if (root.appsScreenDragging) {
                        var target = root.appsScreenProgress
                        if (velocity < -0.35 && root.appsScreenProgress > 0.02)
                            target = 1
                        else if (velocity > 0.35 && root.appsScreenProgress < 0.98)
                            target = 0
                        else
                            target = root.appsScreenProgress >= 0.25 ? 1 : 0
                        root.finishAppsSwipe(target === 1)
                    }
                }

                onActiveTranslationChanged: {
                    if (!active)
                        return
                    var tx = activeTranslation.x
                    var now = Date.now()
                    var dt = now - lastTimeMs
                    if (dt > 0) {
                        velocity = (tx - lastTranslationX) / dt
                        lastTranslationX = tx
                        lastTimeMs = now
                    }
                    var p = startProgress - tx / root.logicalWidth
                    root.appsScreenProgress = Math.max(0, Math.min(1, p))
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
                        mipmap: true
                        anchors.centerIn: parent
                        width: 34
                        height: 58
                        source: root.dataDirUrl + "/icons/back-chevron-" + root.accentName + ".svg"
                        sourceSize.width: Math.max(1, Math.round(34 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(58 * root.assetScale))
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
                    mipmap: true
                    anchors.centerIn: parent
                    width: 120
                    height: 120
                    source: {
                        if (root.activeApp === "")
                            return ""
                        if (root.activeAppId.indexOf("host:") === 0) {
                            var hostApps = VixenSystem.hostApps
                            for (var i = 0; i < hostApps.length; ++i) {
                                if (hostApps[i].appId === root.activeAppId) {
                                    return hostApps[i].iconSource && hostApps[i].iconSource.length > 0
                                           ? hostApps[i].iconSource : root.hostFallbackIconSource()
                                }
                            }
                            return root.hostFallbackIconSource()
                        }
                        var appIconId = root.activeAppId !== ""
                                        ? root.activeAppId
                                        : root.activeApp.toLowerCase()
                        return root.appIconSource("app-" + appIconId)
                    }
                    sourceSize.width: Math.max(1, Math.round(120 * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(120 * root.assetScale))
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
                        clip: true
                        opacity: root.internalBackOpacity
                        visible: root.activeApp !== ""
                        property int modelIndex: index
                        readonly property bool isHostSurface: root.activeAppId.indexOf("host:") === 0
                        readonly property real nativeSurfaceWidth: shellItem.surface
                                && shellItem.surface.destinationSize.width > 0
                                ? shellItem.surface.destinationSize.width : width
                        readonly property real nativeSurfaceHeight: shellItem.surface
                                && shellItem.surface.destinationSize.height > 0
                                ? shellItem.surface.destinationSize.height : height
                        readonly property bool panMode: isHostSurface && !root.activeHostIsMobile
                                && (nativeSurfaceWidth > width + 0.5
                                    || nativeSurfaceHeight > height + 0.5)

                        function updateHostPanState() {
                            if (!isHostSurface || root.activeApp === ""
                                    || modelIndex !== root.surfaceModel.count - 1)
                                return
                            root.hostPanMaxX = Math.max(0, nativeSurfaceWidth - width)
                            root.hostPanMaxY = Math.max(0, nativeSurfaceHeight - height)
                            root.hostPanAvailable = panMode
                            if (!panMode) {
                                root.hostPanX = 0
                                root.hostPanY = 0
                                root.hostJoyX = 0
                                root.hostJoyY = 0
                                root.hostJoyActive = false
                            } else {
                                root.clampHostPan()
                            }
                        }
                        Component.onCompleted: Qt.callLater(surfaceContainer.updateHostPanState)
                        onPanModeChanged: surfaceContainer.updateHostPanState()
                        onNativeSurfaceWidthChanged: surfaceContainer.updateHostPanState()
                        onNativeSurfaceHeightChanged: surfaceContainer.updateHostPanState()
                        onVisibleChanged: {
                            if (visible)
                                Qt.callLater(surfaceContainer.updateHostPanState)
                        }
                        Connections {
                            target: root
                            function onActiveAppChanged() {
                                Qt.callLater(surfaceContainer.updateHostPanState)
                            }
                            function onActiveHostIsMobileChanged() {
                                surfaceContainer.updateHostPanState()
                            }
                        }

                        ShellSurfaceItem {
                            id: shellItem
                            width: surfaceContainer.panMode ? surfaceContainer.nativeSurfaceWidth
                                                            : surfaceContainer.width
                            height: surfaceContainer.panMode ? surfaceContainer.nativeSurfaceHeight
                                                             : surfaceContainer.height
                            x: surfaceContainer.panMode ? -root.hostPanX : 0
                            y: surfaceContainer.panMode ? -root.hostPanY : 0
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
                antialiasing: true
                smooth: true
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
                        id: volumeStatusRow
                        visible: VixenSystem.statusBarVolumeIndicator
                        spacing: 10

                        Item {
                            width: 39
                            height: 30

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.statusIcon("volume-mute.svg")
                                sourceSize.width: Math.max(1, Math.round(39 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.88
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
                                opacity: (VixenSystem.muted || VixenSystem.volumePercent <= 0)
                                         ? (VixenSystem.muted ? 0.65 : 1.0) : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.statusIcon("volume-low.svg")
                                sourceSize.width: Math.max(1, Math.round(39 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.88
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 0
                                          && VixenSystem.volumePercent <= 33) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.statusIcon("volume-medium.svg")
                                sourceSize.width: Math.max(1, Math.round(39 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.88
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 33
                                          && VixenSystem.volumePercent <= 66) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 39
                                height: 30
                                source: root.statusIcon("speaker.svg")
                                sourceSize.width: Math.max(1, Math.round(39 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.88
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
                                opacity: (!VixenSystem.muted && VixenSystem.volumePercent > 66) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                            }
                        }

                        Text {
                            height: 30
                            verticalAlignment: Text.AlignVCenter
                            text: VixenSystem.volumePercent.toString()
                            color: VixenSystem.muted ? root.statusTextMutedColor : root.statusTextSecondaryColor
                            font.pixelSize: 29
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }
                    }
                }

                // Center: clock (hidden on Home, slides down into view on All Apps).
                Text {
                    id: statusClock
                    visible: opacity > 0.001
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.clockText
                    color: root.textSecondaryColor
                    font.pixelSize: 31
                    opacity: root.activeApp !== "" ? 1 : root.appsScreenProgress
                    transform: Translate {
                        y: root.activeApp !== "" ? 0 : -24 * (1 - root.appsScreenProgress)
                    }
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
                            mipmap: true
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.statusIcon("wifi-on.svg")
                            sourceSize.width: Math.max(1, Math.round(38 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.wifiEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.statusIcon("wifi-off.svg")
                            sourceSize.width: Math.max(1, Math.round(38 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.wifiEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        width: 20
                        height: 30

                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.statusIcon("bluetooth-on.svg")
                            sourceSize.width: Math.max(1, Math.round(20 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.bluetoothEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.statusIcon("bluetooth-off.svg")
                            sourceSize.width: Math.max(1, Math.round(20 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.bluetoothEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        id: batteryIcon
                        width: 56 + 21 * chargeReveal
                        height: 30
                        readonly property int pct: Math.max(0, Math.min(100, VixenSystem.batteryPercent))
                        readonly property color fg: (pct >= 0 && pct <= 15) ? "#ff6b6b" : root.statusTextSecondaryColor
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
                            visible: VixenSystem.statusBarBatteryPercentage
                            anchors.horizontalCenter: batteryBody.horizontalCenter
                            anchors.verticalCenter: batteryBody.verticalCenter
                            anchors.verticalCenterOffset: 1
                            text: VixenSystem.batteryPercent >= 0
                                  ? VixenSystem.batteryPercent.toString() : "--"
                            color: batteryIcon.fg
                            font.pixelSize: 18
                        }

                        Image {
                            mipmap: true
                            id: statusChargingIcon
                            x: 56 + 7 + 14 * (1 - batteryIcon.chargeReveal)
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 25
                            source: root.statusIcon("bolt.svg")
                            sourceSize.width: Math.max(1, Math.round(14 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(25 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow && !root.statusOnAppSurface
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: batteryIcon.chargeReveal
                            visible: opacity > 0.001
                        }
                    }
                }

                // Tap Back / pull down from the status bar to open Quick
                // Settings. The card tracks the pull distance interactively;
                // pulling past the fully-open panel stretches it downwards.
                MouseArea {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    height: parent.height + 20
                    property bool tracking: false
                    property bool pulling: false
                    property real startY: 0
                    property real lastY: 0
                    property real lastTime: 0
                    property real velocity: 0

                    onPressed: (mouse) => {
                        tracking = true
                        pulling = false
                        root.qsPrep = true
                        startY = mouse.y
                        lastY = mouse.y
                        lastTime = Date.now()
                        velocity = 0
                        if (root.qsProgress > 0.001 || root.qsOverscroll > 0) {
                            // Should not happen while the shade is open, but
                            // keep animation state consistent for safety.
                            qsProgressAnim.stop()
                            qsOverscrollAnim.stop()
                        }
                    }
                    onPositionChanged: (mouse) => {
                        if (!tracking)
                            return
                        var dy = mouse.y - startY
                        if (!pulling && dy > 6) {
                            pulling = true
                            qsProgressAnim.stop()
                            qsOverscrollAnim.stop()
                        }
                        if (!pulling)
                            return
                        var total = Math.max(0, dy)
                        var h = root.qsPanelHeight
                        if (total <= h) {
                            root.qsProgress = total / h
                            root.qsOverscroll = 0
                        } else {
                            root.qsProgress = 1
                            root.qsOverscroll = total - h
                        }
                        var now = Date.now()
                        var dt = now - lastTime
                        if (dt > 0) {
                            velocity = (mouse.y - lastY) / dt
                            lastY = mouse.y
                            lastTime = now
                        }
                    }
                    onReleased: (mouse) => {
                        if (!tracking)
                            return
                        tracking = false
                        root.qsPrep = false
                        if (pulling) {
                            pulling = false
                            var shouldOpen = root.qsOverscroll > 0
                                || root.qsProgress > 0.25
                                || (velocity > 0.35 && root.qsProgress > 0.02)
                            if (shouldOpen)
                                root.settleQuickSettingsOpen()
                            else
                                root.settleQuickSettingsClosed()
                            return
                        }
                        if (root.activeApp !== "" &&
                                mouse.x >= leftStatusRow.x - 8 &&
                                mouse.x <= leftStatusRow.x + backLabel.x + backLabel.width + 12)
                            root.handleBack()
                    }
                    onCanceled: {
                        tracking = false
                        root.qsPrep = false
                        if (pulling) {
                            pulling = false
                            root.settleQuickSettingsClosed()
                        }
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
                antialiasing: true
                smooth: true
                opacity: shellRoot.opacity
                enabled: !root.splashActive

            // Left-edge interactive back swipe.
            // Uses a DragHandler (not a MouseArea) so simple taps in the
            // left 60px still reach app controls such as hamburger menus;
            // only an actual horizontal drag is taken over as a gesture.
            Item {
                id: backGestureArea
                z: 45
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: 60
                enabled: root.activeApp !== "" && !root.quickSettingsOpen
                         && !root.backAnimating && !root.homeAnimating
                property bool gestureActive: false
                property bool gestureMoved: false
                property real internalDx: 0
                property real peakDx: 0
                property real lastDx: 0
                property real lastTime: 0
                property real velocity: 0

                function beginGesture() {
                    gestureActive = true
                    gestureMoved = false
                    internalDx = 0
                    peakDx = 0
                    lastDx = 0
                    lastTime = Date.now()
                    velocity = 0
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

                function updateGesture(rawDx) {
                    if (!gestureActive)
                        return
                    var dx = Math.max(0, Math.min(root.logicalWidth, rawDx))
                    var now = Date.now()
                    if (!gestureMoved) {
                        gestureMoved = true
                        lastDx = dx
                        lastTime = now
                    } else {
                        var dt = now - lastTime
                        if (dt > 0) {
                            velocity = (dx - lastDx) / dt
                            lastDx = dx
                            lastTime = now
                        }
                    }
                    peakDx = Math.max(peakDx, dx)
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

                function finishGesture() {
                    if (!gestureActive)
                        return
                    gestureActive = false
                    if (root.backIgnored) {
                        backInternalOpacityAnim.stop()
                        root.internalBackOpacity = 1
                        root.backDragX = 0
                        root.backGestureActive = false
                        root.backInternal = false
                        root.backIgnored = false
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
                        if (!root.confirmHostAppExit("back")) {
                            root.backAnimating = true
                            backAnim.to = 0
                            backAnim.restart()
                            backSnapTimer.restart()
                            return
                        }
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

                function cancelGesture() {
                    if (!gestureActive)
                        return
                    gestureActive = false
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

                DragHandler {
                    id: backDragHandler
                    target: null
                    xAxis.enabled: true
                    yAxis.enabled: false
                    xAxis.minimum: 0
                    xAxis.maximum: root.logicalWidth
                    grabPermissions: PointerHandler.CanTakeOverFromAnything
                    onActiveChanged: {
                        if (active) {
                            backGestureArea.beginGesture()
                            backGestureArea.updateGesture(activeTranslation.x)
                        } else if (backGestureArea.gestureActive) {
                            backGestureArea.finishGesture()
                        }
                    }
                    onActiveTranslationChanged: {
                        if (active)
                            backGestureArea.updateGesture(activeTranslation.x)
                    }
                    onCanceled: backGestureArea.cancelGesture()
                }
            }

            // Bottom-edge swipe up to go home (card-style slide, like the
            // Windows Phone lock screen). Uses a DragHandler so taps on app
            // bottom bars still pass through; only an upward drag becomes
            // the home gesture. Uses the same app exit policy as back:
            // default terminate unless the app opts into backgrounding.
            Item {
                id: homeGestureArea
                z: 46
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: 56
                enabled: root.activeApp !== "" && !root.quickSettingsOpen
                         && !root.homeAnimating && !root.backAnimating
                         && !root.backGestureActive
                property bool gestureActive: false
                property bool gestureMoved: false
                property real peakDy: 0
                property real lastDy: 0
                property real lastTime: 0
                property real velocity: 0

                function beginGesture() {
                    gestureActive = true
                    gestureMoved = false
                    peakDy = 0
                    lastDy = 0
                    lastTime = Date.now()
                    velocity = 0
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

                function updateGesture(rawDy) {
                    if (!gestureActive)
                        return
                    var dy = Math.max(0, Math.min(root.homeTravel, rawDy))
                    var now = Date.now()
                    if (!gestureMoved) {
                        gestureMoved = true
                        lastDy = dy
                        lastTime = now
                    } else {
                        var dt = now - lastTime
                        if (dt > 0) {
                            velocity = (dy - lastDy) / dt
                            lastDy = dy
                            lastTime = now
                        }
                    }
                    peakDy = Math.max(peakDy, dy)
                    root.homeDragY = dy
                }

                function finishGesture() {
                    if (!gestureActive)
                        return
                    gestureActive = false
                    var peak = Math.max(root.homeDragY, peakDy)
                    if (peak > root.homeTravel * 0.16 || (velocity > 0.35 && peak > 35)) {
                        if (!root.confirmHostAppExit("home")) {
                            root.homeAnimating = true
                            root.homeCompleting = false
                            homeAnim.to = 0
                            homeAnim.restart()
                            homeSnapTimer.restart()
                            return
                        }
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

                function cancelGesture() {
                    if (!gestureActive)
                        return
                    gestureActive = false
                    root.homeAnimating = true
                    root.homeCompleting = false
                    homeAnim.to = 0
                    homeAnim.restart()
                    homeSnapTimer.restart()
                }

                DragHandler {
                    id: homeDragHandler
                    target: null
                    xAxis.enabled: false
                    yAxis.enabled: true
                    yAxis.minimum: -root.homeTravel
                    yAxis.maximum: 0
                    grabPermissions: PointerHandler.CanTakeOverFromAnything
                    onActiveChanged: {
                        if (active) {
                            homeGestureArea.beginGesture()
                            homeGestureArea.updateGesture(-activeTranslation.y)
                        } else if (homeGestureArea.gestureActive) {
                            homeGestureArea.finishGesture()
                        }
                    }
                    onActiveTranslationChanged: {
                        if (active)
                            homeGestureArea.updateGesture(-activeTranslation.y)
                    }
                    onCanceled: homeGestureArea.cancelGesture()
                }
            }

            // On-screen pan joystick for oversized desktop Wayland apps.
            // Mobile host apps (Plasma Mobile etc.) and normal apps never get it.
            Item {
                id: hostJoystick
                z: 60
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: 18
                anchors.bottomMargin: 18
                width: 146
                height: 146
                visible: root.hostPanAvailable && root.activeApp !== ""
                         && !root.locked && !root.quickSettingsOpen
                         && !root.powerMenuOpen && !root.splashActive
                opacity: 0.92

                Rectangle {
                    anchors.centerIn: parent
                    width: 132
                    height: 132
                    radius: 66
                    color: "#99000000"
                    border.color: root.borderHighlightColor
                    border.width: 2
                }
                Rectangle {
                    id: hostJoystickKnob
                    anchors.centerIn: parent
                    width: 54
                    height: 54
                    radius: 27
                    color: root.accentColor
                    border.color: root.knobColor
                    border.width: 2
                    transform: Translate {
                        x: root.hostJoyX * 38
                        y: root.hostJoyY * 38
                        Behavior on x {
                            enabled: !root.hostJoyActive
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }
                        Behavior on y {
                            enabled: !root.hostJoyActive
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    preventStealing: true

                    function updateJoy(mx, my) {
                        var cx = width / 2
                        var cy = height / 2
                        var dx = (mx - cx) / 40.0
                        var dy = (my - cy) / 40.0
                        var len = Math.sqrt(dx * dx + dy * dy)
                        if (len > 1.0) {
                            dx /= len
                            dy /= len
                        } else if (len < 0.12) {
                            dx = 0
                            dy = 0
                        }
                        root.hostJoyX = dx
                        root.hostJoyY = dy
                    }
                    onPressed: (mouse) => {
                        root.hostJoyActive = true
                        updateJoy(mouse.x, mouse.y)
                    }
                    onPositionChanged: (mouse) => {
                        if (pressed)
                            updateJoy(mouse.x, mouse.y)
                    }
                    onReleased: {
                        root.hostJoyActive = false
                        root.hostJoyX = 0
                        root.hostJoyY = 0
                    }
                    onCanceled: {
                        root.hostJoyActive = false
                        root.hostJoyX = 0
                        root.hostJoyY = 0
                    }
                }
            }

            // Second-gesture confirmation toast for external host apps.
            VixenPopupCard {
                id: hostExitConfirmToast
                z: 62
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 92
                width: hostExitConfirmLabel.implicitWidth + 40
                height: 56
                radius: 4
                shown: root.hostExitConfirmKind !== ""
                color: root.surfaceSelectedColor
                border.color: root.borderHighlightColor
                border.width: 1

                Text {
                    id: hostExitConfirmLabel
                    anchors.centerIn: parent
                    text: root.hostExitConfirmKind === "home"
                          ? "Swipe up again to go home"
                          : (root.hostExitConfirmKind === "back"
                             ? "Swipe from the left again to go back" : "")
                    color: root.textPrimaryColor
                    font.pixelSize: 20
                }
            }

            // Quick Settings shade (pull down from status bar). The card
            // slides down/up with the gesture; pulling past fully open
            // stretches the whole panel downwards (global list overscroll rule).
            Item {
                id: quickSettings
                z: 70
                anchors.fill: parent
                visible: root.qsProgress > 0.001 || root.qsOverscroll > 0.5

                Rectangle {
                    anchors.fill: parent
                    color: "#000000"
                    opacity: 0.667 * Math.max(0, Math.min(1, root.qsProgress))
                }

                // Outside/blank area: swipe up to dismiss; pull down once
                // open to stretch the card downwards; tapping does nothing.
                MouseArea {
                    id: qsOutsideSwipe
                    anchors.fill: parent
                    property bool armed: false
                    property bool swiping: false
                    property real startY: 0
                    property real startProgress: 1
                    property real baseOverscroll: 0
                    property real lastY: 0
                    property real lastTime: 0
                    property real velocity: 0

                    onPressed: (mouse) => {
                        if (root.qsProgress <= 0.001)
                            return
                        armed = true
                        swiping = false
                        startY = mapToItem(null, mouse.x, mouse.y).y
                        lastY = startY
                        lastTime = Date.now()
                        velocity = 0
                        baseOverscroll = root.qsOverscroll
                        qsProgressAnim.stop()
                        qsOverscrollAnim.stop()
                    }
                    onPositionChanged: (mouse) => {
                        if (!armed)
                            return
                        var gy = mapToItem(null, mouse.x, mouse.y).y
                        var dy = gy - startY
                        if (!swiping && Math.abs(dy) > 8) {
                            swiping = true
                            startProgress = root.qsProgress
                            baseOverscroll = root.qsOverscroll
                        }
                        if (!swiping)
                            return
                        var h = root.qsPanelHeight
                        if (dy > 0) {
                            var excess = dy - (1.0 - startProgress) * h
                            if (excess > 0) {
                                root.qsProgress = 1
                                root.qsOverscroll = Math.max(0, baseOverscroll + excess)
                            } else {
                                root.qsProgress = Math.min(1, startProgress + dy / h)
                                root.qsOverscroll = 0
                            }
                        } else {
                            root.qsProgress = Math.max(0, Math.min(1, startProgress + dy / h))
                            root.qsOverscroll = 0
                        }
                        var now = Date.now()
                        var dt = now - lastTime
                        if (dt > 0) {
                            velocity = (lastY - gy) / dt
                            lastY = gy
                            lastTime = now
                        }
                    }
                    onReleased: (mouse) => {
                        if (!armed)
                            return
                        armed = false
                        if (!swiping)
                            return
                        swiping = false
                        if (root.qsOverscroll > 0)
                            root.settleQuickSettingsOpen()
                        else if (root.qsProgress < 0.75
                                || (velocity > 0.35 && root.qsProgress < 0.999))
                            root.settleQuickSettingsClosed()
                        else
                            root.settleQuickSettingsOpen()
                    }
                    onCanceled: {
                        if (!armed)
                            return
                        armed = false
                        if (swiping) {
                            swiping = false
                            root.settleQuickSettingsOpen()
                        }
                    }
                }

                Rectangle {
                    id: qsPanel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    y: -root.qsPanelHeight * (1 - root.qsProgress)
                    height: root.qsPanelHeight
                    radius: 4
                    color: root.surfaceColor
                    layer.enabled: root.qsLayerActive
                    layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                    layer.smooth: true
                    layer.mipmap: true
                    transform: Scale {
                        origin.x: qsPanel.width / 2
                        origin.y: 0
                        xScale: 1.0
                        yScale: root.qsStretchScale
                    }

                    // Panel body: absorbs outside-tap dismissal; pulling down
                    // when fully open stretches the whole card. Swiping up on
                    // the body does not close (outside area/pill only).
                    MouseArea {
                        id: qsPanelBodyMouse
                        anchors.fill: parent
                        property bool armed: false
                        property bool stretching: false
                        property real startY: 0
                        property real baseOverscroll: 0
                        property real lastY: 0
                        property real lastTime: 0
                        property real velocity: 0

                        onPressed: (mouse) => {
                            armed = true
                            stretching = false
                            startY = mapToItem(null, mouse.x, mouse.y).y
                            lastY = startY
                            lastTime = Date.now()
                            velocity = 0
                            baseOverscroll = root.qsOverscroll
                            qsOverscrollAnim.stop()
                        }
                        onPositionChanged: (mouse) => {
                            if (!armed)
                                return
                            var gy = mapToItem(null, mouse.x, mouse.y).y
                            var dy = gy - startY
                            if (!stretching && dy > 8 && root.qsProgress >= 0.999) {
                                stretching = true
                                qsProgressAnim.stop()
                            }
                            if (!stretching)
                                return
                            root.qsOverscroll = Math.max(0, baseOverscroll + dy)
                            var now = Date.now()
                            var dt = now - lastTime
                            if (dt > 0) {
                                velocity = (gy - lastY) / dt
                                lastY = gy
                                lastTime = now
                            }
                        }
                        onReleased: (mouse) => {
                            if (!armed)
                                return
                            armed = false
                            if (stretching) {
                                stretching = false
                                qsOverscrollAnim.stop()
                                qsOverscrollAnim.to = 0
                                qsOverscrollAnim.restart()
                            }
                        }
                        onCanceled: {
                            if (!armed)
                                return
                            armed = false
                            if (stretching) {
                                stretching = false
                                qsOverscrollAnim.stop()
                                qsOverscrollAnim.to = 0
                                qsOverscrollAnim.restart()
                            }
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

                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.top: parent.top
                        anchors.topMargin: 300
                        spacing: 10

                        Item {
                            id: qsWifiToggle
                            width: 140
                            height: 132
                            opacity: qsWifiMouse.pressed ? 0.6 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 90 } }

                            Image {
                                mipmap: true
                                width: 60
                                height: 46
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 20
                                source: root.themedIcon("wifi-" +
                                                (VixenSystem.wifiEnabled ? "on" : "off") + ".svg")
                                sourceSize.width: Math.max(1, Math.round(60 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(46 * root.assetScale))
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
                                mipmap: true
                                width: 36
                                height: 46
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 20
                                source: root.themedIcon("bluetooth-" +
                                                (VixenSystem.bluetoothEnabled ? "on" : "off") + ".svg")
                                sourceSize.width: Math.max(1, Math.round(36 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(46 * root.assetScale))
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
                                mipmap: true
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
                                sourceSize.width: Math.max(1, Math.round(60 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(46 * root.assetScale))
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
                            id: qsUsbToggle
                            width: 140
                            height: 132
                            opacity: qsUsbMouse.pressed ? 0.6 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 90 } }

                            Image {
                                mipmap: true
                                width: 60
                                height: 46
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.top: parent.top
                                anchors.topMargin: 20
                                source: root.themedIcon("usb-" +
                                                (VixenSystem.usbDataEnabled ? "on" : "off") + ".svg")
                                sourceSize.width: Math.max(1, Math.round(60 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(46 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 16
                                text: "USB data"
                                color: VixenSystem.usbDataEnabled ? root.accentColor : root.textMutedColor
                                font.pixelSize: 22
                            }
                            MouseArea {
                                id: qsUsbMouse
                                anchors.fill: parent
                                onClicked: VixenSystem.toggleUsbData()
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
                            mipmap: true
                            width: 18
                            height: 32
                            anchors.centerIn: qsBatteryBody
                            source: root.themedIcon("bolt.svg")
                            sourceSize.width: Math.max(1, Math.round(18 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(32 * root.assetScale))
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
                                mipmap: true
                                width: 32
                                height: 32
                                anchors.centerIn: parent
                                source: root.themedIcon("brightness.svg")
                                sourceSize.width: Math.max(1, Math.round(32 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(32 * root.assetScale))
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

                    // Indicator pill: larger touch target; swipe up to close
                    // (card follows the finger; no stretch on swipe up).
                    Item {
                        id: qsPillHandle
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.bottom: parent.bottom
                        width: 200
                        height: 64

                        Rectangle {
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 18
                            width: 96
                            height: 8
                            radius: 4
                            color: root.textMutedColor
                        }

                        MouseArea {
                            id: qsPillMouse
                            anchors.fill: parent
                            property bool armed: false
                            property bool swiping: false
                            property real startY: 0
                            property real startProgress: 1
                            property real baseOverscroll: 0
                            property real lastY: 0
                            property real lastTime: 0
                            property real velocity: 0

                            onPressed: (mouse) => {
                                armed = true
                                swiping = false
                                startY = mapToItem(null, mouse.x, mouse.y).y
                                lastY = startY
                                lastTime = Date.now()
                                velocity = 0
                                baseOverscroll = root.qsOverscroll
                                qsProgressAnim.stop()
                                qsOverscrollAnim.stop()
                            }
                            onPositionChanged: (mouse) => {
                                if (!armed)
                                    return
                                var gy = mapToItem(null, mouse.x, mouse.y).y
                                var dy = gy - startY
                                if (!swiping && Math.abs(dy) > 8) {
                                    swiping = true
                                    startProgress = root.qsProgress
                                    baseOverscroll = root.qsOverscroll
                                }
                                if (!swiping)
                                    return
                                var h = root.qsPanelHeight
                                if (dy > 0) {
                                    var excess = dy - (1.0 - startProgress) * h
                                    if (excess > 0) {
                                        root.qsProgress = 1
                                        root.qsOverscroll = Math.max(0, baseOverscroll + excess)
                                    } else {
                                        root.qsProgress = Math.min(1, startProgress + dy / h)
                                        root.qsOverscroll = 0
                                    }
                                } else {
                                    root.qsProgress = Math.max(0, Math.min(1, startProgress + dy / h))
                                    root.qsOverscroll = 0
                                }
                                var now = Date.now()
                                var dt = now - lastTime
                                if (dt > 0) {
                                    velocity = (lastY - gy) / dt
                                    lastY = gy
                                    lastTime = now
                                }
                            }
                            onReleased: (mouse) => {
                                if (!armed)
                                    return
                                armed = false
                                if (!swiping)
                                    return
                                swiping = false
                                if (root.qsOverscroll > 0)
                                    root.settleQuickSettingsOpen()
                                else if (root.qsProgress < 0.75
                                        || (velocity > 0.35 && root.qsProgress < 0.999))
                                    root.settleQuickSettingsClosed()
                                else
                                    root.settleQuickSettingsOpen()
                            }
                            onCanceled: {
                                if (!armed)
                                    return
                                armed = false
                                if (swiping) {
                                    swiping = false
                                    root.settleQuickSettingsOpen()
                                }
                            }
                        }
                    }

                    // Quick shortcut to the Settings app (bottom-right).
                    Item {
                        id: qsSettingsButton
                        anchors.right: parent.right
                        anchors.rightMargin: 24
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 18
                        width: 68
                        height: 68
                        opacity: qsSettingsMouse.pressed ? 0.5 : 1.0
                        Behavior on opacity { NumberAnimation { duration: 90 } }

                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 34
                            height: 34
                            source: root.dataDirUrl + "/icons/apps/app-settings-" + root.accentName + ".svg"
                            sourceSize.width: Math.max(1, Math.round(34 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(34 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            opacity: 0.9
                        }
                        MouseArea {
                            id: qsSettingsMouse
                            anchors.fill: parent
                            onClicked: root.openSettingsFromQuickSettings()
                        }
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
                layer.enabled: root.lockLayerActive
                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                layer.smooth: true
                layer.mipmap: true
                transform: Translate { y: -root.lockDragY }

                Image {
                    mipmap: true
                    anchors.fill: parent
                    visible: root.wallpaperSource !== ""
                    source: root.wallpaperSource
                    sourceSize.width: Math.max(1, Math.round(root.contentWidth * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(root.logicalHeight * root.assetScale))
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                }
                Rectangle {
                    anchors.fill: parent
                    visible: root.wallpaperSource !== "" && !root.isLight
                    color: root.backgroundColor
                    opacity: 0.42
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
                        color: root.homeTextSecondaryColor
                        font.pixelSize: 28
                    }
                    Text {
                        width: parent.width
                        text: root.clockText
                        color: root.homeTextPrimaryColor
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
                            mipmap: true
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.homeThemedIcon("wifi-on.svg")
                            sourceSize.width: Math.max(1, Math.round(38 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.wifiEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 38
                            height: 30
                            source: root.homeThemedIcon("wifi-off.svg")
                            sourceSize.width: Math.max(1, Math.round(38 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.wifiEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        width: 20
                        height: 30

                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.homeThemedIcon("bluetooth-on.svg")
                            sourceSize.width: Math.max(1, Math.round(20 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.bluetoothEnabled ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 20
                            height: 30
                            source: root.homeThemedIcon("bluetooth-off.svg")
                            sourceSize.width: Math.max(1, Math.round(20 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
                            opacity: VixenSystem.bluetoothEnabled ? 0 : 1
                            Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
                        }
                    }

                    Item {
                        id: lockBatteryIcon
                        width: 56 + 21 * chargeReveal
                        height: 30
                        readonly property int pct: Math.max(0, Math.min(100, VixenSystem.batteryPercent))
                        readonly property color fg: (pct >= 0 && pct <= 15) ? "#ff6b6b" : root.homeTextSecondaryColor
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
                            mipmap: true
                            id: lockChargingBolt
                            x: 63
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 25
                            source: root.homeThemedIcon("bolt.svg")
                            sourceSize.width: Math.max(1, Math.round(14 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(25 * root.assetScale))
                            fillMode: Image.PreserveAspectFit
                            smooth: true
                            layer.enabled: root.homeIconShadow
                            layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                            layer.smooth: true
                            layer.mipmap: true
                            layer.effect: MultiEffect {
                                shadowEnabled: true
                                shadowColor: root.accentColor
                                shadowOpacity: 0.88
                                shadowBlur: 0.55
                                shadowHorizontalOffset: 0
                                shadowVerticalOffset: 2
                            }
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
                        mipmap: true
                        id: lockMusicIcon
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.verticalCenter: parent.verticalCenter
                        width: 42
                        height: 42
                        source: root.dataDirUrl + "/icons/apps/app-music-" + root.accentName + ".svg"
                        sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        layer.enabled: root.homeIconShadow
                        layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                        layer.smooth: true
                        layer.mipmap: true
                        layer.effect: MultiEffect {
                            shadowEnabled: true
                            shadowColor: root.accentColor
                            shadowOpacity: 0.88
                            shadowBlur: 0.55
                            shadowHorizontalOffset: 0
                            shadowVerticalOffset: 2
                        }
                    }
                    NowPlayingTicker {
                        id: lockTicker
                        anchors.left: lockMusicIcon.right
                        anchors.leftMargin: 24
                        anchors.right: lockTickerSpacer.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        height: 64
                        tickerPrimaryColor: root.homeTextPrimaryColor
                        tickerSecondaryColor: root.homeTextSecondaryColor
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
                                mipmap: true
                                anchors.fill: parent
                                source: root.dataDirUrl + "/icons/back-chevron-" + root.accentName + ".svg"
                                sourceSize.width: Math.max(1, Math.round(34 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(58 * root.assetScale))
                                rotation: 90
                                smooth: true
                                layer.enabled: root.homeIconShadow
                                layer.textureSize: Qt.size(Math.max(1, Math.round(width * root.layerScale)), Math.max(1, Math.round(height * root.layerScale)))
                                layer.smooth: true
                                layer.mipmap: true
                                layer.effect: MultiEffect {
                                    shadowEnabled: true
                                    shadowColor: root.accentColor
                                    shadowOpacity: 0.88
                                    shadowBlur: 0.55
                                    shadowHorizontalOffset: 0
                                    shadowVerticalOffset: 2
                                }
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
                            color: root.homeTextMutedColor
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
                                color: root.homeTextMutedColor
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
                        root.lockPrep = true
                        lockChevronJumpAnim.stop()
                        root.lockChevronOffset = 0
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
                        root.lockPrep = false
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
                        root.lockPrep = false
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
                    mipmap: true
                    x: 24
                    anchors.verticalCenter: parent.verticalCenter
                    width: 48
                    height: 36
                    source: root.mediaOsdAction === "previous"
                            ? root.themedIcon("media-previous.svg")
                            : (root.mediaOsdAction === "next"
                               ? root.themedIcon("media-next.svg")
                               : root.themedIcon("media-playpause.svg"))
                    sourceSize.width: Math.max(1, Math.round(48 * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(36 * root.assetScale))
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
                    mipmap: true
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
                    sourceSize.width: Math.max(1, Math.round(46 * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(36 * root.assetScale))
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
                antialiasing: true
                smooth: true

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
                    mipmap: true
                    anchors.fill: parent
                    source: root.dataDirUrl + "/boot/splash-" +
                            (root.isLight ? "light" : "dark") + "-" +
                            root.accentName + ".png"
                    sourceSize.width: Math.max(1, Math.round(root.contentWidth * root.assetScale))
                    sourceSize.height: Math.max(1, Math.round(root.logicalHeight * root.assetScale))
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

    // Tell clients we provide server-side decorations; Vixen intentionally draws
    // no titlebar, so GTK/Qt Wayland apps run clean full-viewport content.
    XdgDecorationManagerV1 {
        preferredMode: XdgToplevel.ServerSideDecoration
    }

    // Wayland text-input support for client apps (Qt Virtual Keyboard runs in
    // the compositor and receives input-method events through these extensions).
    TextInputManager {}
    TextInputManagerV3 {}
    QtTextInputMethodManager {}

    Component.onCompleted: console.log("Vixen compositor started on socket", socketName)
}
