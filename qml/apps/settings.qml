// SPDX-License-Identifier: MIT
/*
 * Settings app UI (org.vixen.App.settings).
 *
 * Sections: Wireless (hardware availability + radio switches), Display
 * (brightness + idle timeout), Battery (telemetry) and Theme (accent color +
 * background shade + Home/lock-screen wallpaper). Theme writes QSettings
 * Vixen/vixen-settings; shell and apps watch that file for live updates.
 */
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../qml/VixenMotion.js" as VixenMotion
import "../qml"

Window {
    id: root
    width: Screen.width
    height: Screen.height
    visible: true
    color: root.backgroundColor

    // Shared aspect-aware viewport: uniform scale, no content stretch.
    // Override "block" to prevent horizontal content spanning near 1:1.
    property string vixenHorizontalSpan: "block"
    VixenViewport {
        id: vp
        windowWidth: root.width
        windowHeight: root.height
        baseWidth: 720
        baseHeight: 1214
        statusBarHeight: 66
        horizontalSpan: root.vixenHorizontalSpan
    }
    readonly property real uiScale: vp.scale
    readonly property real logicalWidth: vp.logicalWidth
    readonly property real logicalHeight: vp.logicalHeight
    readonly property real assetScale: vp.assetScale
    readonly property real layerScale: vp.layerScale

    property color accentColor: Settings.accentColor
    readonly property bool isLight: Settings.isLight
    property color backgroundColor: Settings.backgroundColor
    property color surfaceColor: Settings.surfaceColor
    property color surfaceAltColor: Settings.surfaceAltColor
    property color surfaceSelectedColor: Settings.surfaceSelectedColor
    property color surfaceOffColor: Settings.surfaceOffColor
    property color surfaceLowColor: Settings.surfaceLowColor
    property color borderColor: Settings.borderColor
    property color borderStrongColor: Settings.borderStrongColor
    property color borderHighlightColor: Settings.borderHighlightColor
    property color textPrimaryColor: Settings.textPrimaryColor
    property color textSecondaryColor: Settings.textSecondaryColor
    property color textMutedColor: Settings.textMutedColor
    property color textFaintColor: Settings.textFaintColor
    property color knobColor: Settings.knobColor
    readonly property color dividerColor: root.isLight ? "#6f6a66" : "#5c5558"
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

    // Flickable's clip only trims fragments; Qt Quick still submits every
    // descendant of long pages to the renderer. Collapse off-screen rows to
    // zero opacity (layout-safe) so only visible content reaches the GPU.
    function contentCullOpacity(item) {
        if (flick.height <= 0)
            return 1
        var viewY = item.mapToItem(flick, 0, 0).y
        return (viewY + item.height >= -80 && viewY <= flick.height + 80) ? 1 : 0
    }

    function themedIcon(name) {
        if (root.isLight)
            return Settings.dataDirUrl + "/icons/" + name.replace(".svg", "-" + Settings.accent + ".svg")
        return Settings.dataDirUrl + "/icons/" + name
    }

    function timeoutLabel(seconds) {
        if (seconds === 0)
            return "Never"
        if (seconds < 60)
            return seconds + " seconds"
        const mins = Math.round(seconds / 60)
        return mins + (mins === 1 ? " minute" : " minutes")
    }

    property string pendingWifiSsid: ""
    property string pendingWifiSecurity: ""
    property bool wifiPasswordDialogOpen: false
    property bool wallpaperPickerOpen: false
    property bool wallpaperCropOpen: false
    property bool debugPageOpen: false
    property bool debugPageVisible: false
    property bool resetLayoutConfirmOpen: false
    property bool hostAppsPickerOpen: false
    property real mainPageOpacity: 1
    property real debugPageOffsetX: 0
    property string debugConfirmAction: ""
    property string pendingAccent: Settings.accent
    property string pendingBackground: Settings.background
    property string pendingWallpaper: Settings.wallpaper
    readonly property bool themeDirty: pendingAccent !== Settings.accent || pendingBackground !== Settings.background
    readonly property bool wallpaperDirty: pendingWallpaper !== Settings.wallpaper
    property var wallpaperTiles: []

    onDebugPageOpenChanged: Settings.setDebugPageOpen(debugPageOpen)

    function openDebugPage() {
        if (root.debugPageOpen || root.debugPageVisible)
            return
        openDebugPageAnim.stop()
        root.debugConfirmAction = ""
        root.mainPageOpacity = 1
        root.debugPageOffsetX = vp.contentWidth
        root.debugPageVisible = true
        root.debugPageOpen = true
        openDebugPageAnim.restart()
    }

    function closeDebugPage() {
        openDebugPageAnim.stop()
        root.debugConfirmAction = ""
        root.debugPageOpen = false
        root.debugPageVisible = false
        root.debugPageOffsetX = 0
        root.mainPageOpacity = 1
    }

    ParallelAnimation {
        id: openDebugPageAnim
        NumberAnimation {
            target: root
            property: "mainPageOpacity"
            from: 1
            to: 0
            duration: VixenMotion.contextPreviousFadeDuration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "debugPageOffsetX"
            from: vp.contentWidth
            to: 0
            duration: VixenMotion.contextForwardDuration
            easing.type: Easing.OutCubic
        }
    }

    function openDebugConfirm(action) {
        debugConfirmAction = action
    }

    function wallpaperLabel() {
        var value = root.pendingWallpaper
        if (value === "none" || value === "")
            return "Theme background"
        if (value.startsWith("/") || value.startsWith("file://")) {
            var p = value.startsWith("file://") ? decodeURIComponent(value.substring(7)) : value
            return "Custom · " + p.substring(p.lastIndexOf("/") + 1)
        }
        var names = {
            aurora: "Aurora", sunset: "Sunset", forest: "Forest",
            ocean: "Ocean", ember: "Ember", lavender: "Lavender"
        }
        return "Built-in · " + (names[value] || value)
    }

    function rebuildWallpaperTiles() {
        var arr = [
            { kind: "none", value: "none", label: "None", preview: "" },
            { kind: "builtin", value: "aurora", label: "Aurora", preview: Settings.dataDirUrl + "/wallpapers/aurora.svg" },
            { kind: "builtin", value: "sunset", label: "Sunset", preview: Settings.dataDirUrl + "/wallpapers/sunset.svg" },
            { kind: "builtin", value: "forest", label: "Forest", preview: Settings.dataDirUrl + "/wallpapers/forest.svg" },
            { kind: "builtin", value: "ocean", label: "Ocean", preview: Settings.dataDirUrl + "/wallpapers/ocean.svg" },
            { kind: "builtin", value: "ember", label: "Ember", preview: Settings.dataDirUrl + "/wallpapers/ember.svg" },
            { kind: "builtin", value: "lavender", label: "Lavender", preview: Settings.dataDirUrl + "/wallpapers/lavender.svg" }
        ]
        var saved = Settings.savedWallpapers
        for (var i = 0; i < saved.length; ++i) {
            arr.push({ kind: "saved", value: saved[i].path, label: saved[i].label, preview: saved[i].url })
        }
        arr.push({ kind: "pick", value: "__pick__", label: "Images", preview: "" })
        root.wallpaperTiles = arr
    }

    function wallpaperSourceFor(value) {
        if (!value || value === "none")
            return ""
        if (value.startsWith("file://"))
            return value
        if (value.startsWith("/"))
            return "file://" + value
        return Settings.dataDirUrl + "/wallpapers/" + value + ".svg"
    }

    function debugConfirmTitle() {
        if (debugConfirmAction === "xfce")
            return "Exit to XFCE desktop"
        if (debugConfirmAction === "restore")
            return "Restore default desktop"
        if (debugConfirmAction === "restore-final")
            return "Delete all Vixen data?"
        if (debugConfirmAction === "softreboot")
            return "Soft reboot shell"
        return "Reboot device"
    }

    function debugConfirmText() {
        if (debugConfirmAction === "xfce")
            return "Stop the custom Vixen shell and launch the XFCE desktop. Reboot the device to return to the stock Vixen shell."
        if (debugConfirmAction === "restore")
            return "Remove Vixen boot integration and restore the default desktop startup? The device will reboot into the default desktop."
        if (debugConfirmAction === "restore-final")
            return "Final warning: this will also permanently delete ALL Vixen settings, wallpapers, notes, logs, caches and residual files. This cannot be undone."
        if (debugConfirmAction === "softreboot")
            return "Restart the Vixen shell session and replay the boot animation without rebooting the operating system?"
        return "Restart the device now? Debug test toggles will be reset."
    }

    function debugConfirmButton() {
        if (debugConfirmAction === "xfce")
            return "Exit"
        if (debugConfirmAction === "restore")
            return "Continue"
        if (debugConfirmAction === "restore-final")
            return "Delete & Restore"
        if (debugConfirmAction === "softreboot")
            return "Restart"
        return "Reboot"
    }

    function openWallpaperPicker() {
        wallpaperPickerOpen = true
        Settings.browseWallpaper("")
    }

    function openHostAppsPicker() {
        root.hostAppsPickerOpen = true
        Settings.refreshHostApps()
    }

    function closeHostAppsPicker() {
        root.hostAppsPickerOpen = false
    }

    function isSecured(security) {
        if (!security)
            return false
        const s = String(security).trim().toLowerCase()
        return s !== "" && s !== "--" && s !== "open" && s !== "none"
    }

    function securityText(security) {
        return isSecured(security) ? security : "Open"
    }

    function wifiSubtitle() {
        if (!Settings.wifiAvailable)
            return "Unavailable — no Wi-Fi hardware"
        if (!Settings.wifiEnabled)
            return "Off"
        if (Settings.wifiBusy)
            return "Connecting…"
        if (Settings.wifiConnected)
            return Settings.wifiConnectedSsid !== ""
                   ? "Connected to " + Settings.wifiConnectedSsid
                   : "Connected"
        return Settings.wifiScanning ? "Scanning…" : "Not connected"
    }

    function bluetoothSubtitle() {
        if (!Settings.bluetoothAvailable)
            return "Unavailable — no Bluetooth hardware"
        if (!Settings.bluetoothEnabled)
            return "Off"
        if (Settings.bluetoothBusy)
            return "Pairing / connecting…"
        if (Settings.bluetoothAdapterAddress !== "")
            return "On · " + Settings.bluetoothAdapterAddress
        return "On"
    }

    function closeWifiPasswordDialog() {
        wifiPasswordDialogOpen = false
        wifiPasswordField.text = ""
        wifiPasswordField.focus = false
    }

    function submitWifiPassword() {
        const ssid = pendingWifiSsid
        const password = wifiPasswordField.text
        closeWifiPasswordDialog()
        Settings.connectWifi(ssid, password)
    }

    onWifiPasswordDialogOpenChanged: {
        if (wifiPasswordDialogOpen) {
            wifiPasswordField.text = ""
            Qt.callLater(function() { wifiPasswordField.forceActiveFocus() })
        } else {
            wifiPasswordField.focus = false
        }
    }

    Component.onCompleted: { root.rebuildWallpaperTiles() }

    component ToggleSwitch: Item {
        id: sw
        property bool checked: false
        property bool usable: true
        signal toggled()

        width: 92
        height: 60
        opacity: sw.usable ? 1 : 0.5

        Rectangle {
            anchors.centerIn: parent
            width: 76
            height: 44
            radius: 4
            color: sw.checked ? root.accentColor : root.borderColor
            Behavior on color { ColorAnimation { duration: 140 } }

            Rectangle {
                width: 34
                height: 34
                radius: 4
                y: 5
                x: sw.checked ? parent.width - width - 5 : 5
                color: root.knobColor
                Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: sw.usable
            onClicked: sw.toggled()
        }
    }

    component InfoCell: Item {
        property string label: ""
        property string value: ""
        height: 64

        Column {
            width: parent.width
            spacing: 5

            Text {
                width: parent.width
                text: label
                color: root.textMutedColor
                font.pixelSize: 18
                elide: Text.ElideRight
            }
            Text {
                width: parent.width
                text: value
                color: root.textPrimaryColor
                font.pixelSize: 23
                elide: Text.ElideRight
            }
        }
    }

    component SmallButton: Rectangle {
        id: btn
        property string text: ""
        property bool primary: false
        signal clicked()
        width: 120
        height: 52
        radius: 0
        color: "transparent"
        border.width: 0
        opacity: btn.enabled ? 1.0 : 0.45

        Text {
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - 12)
            text: btn.text
            color: btn.primary ? root.accentColor : root.textPrimaryColor
            font.pixelSize: 18
            font.bold: btn.primary
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
            opacity: buttonMouse.pressed ? 0.65 : 1.0
            Behavior on opacity { NumberAnimation { duration: 90 } }
        }
        MouseArea {
            id: buttonMouse
            anchors.fill: parent
            enabled: btn.enabled
            onClicked: btn.clicked()
        }
    }

    component SignalBars: Item {
        id: bars
        property int signalValue: 0
        width: 40
        height: 32
        Repeater {
            model: 4
            Rectangle {
                property int barHeight: 8 + index * 7
                x: index * 9
                y: bars.height - barHeight
                width: 6
                height: barHeight
                radius: 1
                color: index < Math.ceil(bars.signalValue / 25.0)
                       ? root.accentColor : root.borderStrongColor
            }
        }
    }

    Timer {
        id: noticeTimer
        interval: 3200
        repeat: false
        onTriggered: Settings.clearNotice()
    }

    Connections {
        target: Settings
        function onNoticeChanged() {
            if (Settings.notice !== "")
                noticeTimer.restart()
        }
        function onDebugPageBackRequested() {
            if (root.debugConfirmAction === "restore-final")
                root.debugConfirmAction = "restore"
            else if (root.debugConfirmAction !== "")
                root.debugConfirmAction = ""
            else
                root.closeDebugPage()
        }
        function onThemeChanged() {
            if (!root.themeDirty) {
                root.pendingAccent = Settings.accent
                root.pendingBackground = Settings.background
            }
            if (!root.wallpaperDirty)
                root.pendingWallpaper = Settings.wallpaper
        }
        function onSavedWallpapersChanged() {
            root.rebuildWallpaperTiles()
        }
        function onWallpaperPicked(path) {
            root.pendingWallpaper = path
        }
    }

    // Opaque full-window background (host Wayland alpha buffers can otherwise
    // leave the app surface transparent).
    Rectangle {
        anchors.fill: parent
        z: -100
        color: root.backgroundColor
    }

    // Scaled design canvas: all app UI lives here in logical coordinates.
    Item {
        id: appCanvas
        x: vp.contentX * root.uiScale
        y: 0
        width: vp.contentWidth
        height: vp.logicalHeight
        scale: root.uiScale
        transformOrigin: Item.TopLeft
        antialiasing: true
        smooth: true
        // Header
        Item {
            id: header
            visible: root.mainPageOpacity > 0.001
            opacity: root.mainPageOpacity
            enabled: root.mainPageOpacity > 0.99 && !root.debugPageOpen
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.topMargin: 30
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            height: 58

            Text {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                text: "Settings"
                color: root.textPrimaryColor
                font.pixelSize: 36
            }
        }

        Item {
            id: flickClip
            visible: root.mainPageOpacity > 0.001
            opacity: root.mainPageOpacity
            enabled: root.mainPageOpacity > 0.99 && !root.debugPageOpen
            anchors.top: header.bottom
            anchors.topMargin: 20
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true

            Item {
                id: flickWrap
                anchors.fill: parent

                readonly property real bottomOverscroll: (flick.contentHeight > flick.height + 0.5)
                    ? Math.max(0, flick.contentY + flick.height - flick.contentHeight)
                    : 0
                readonly property real topOverscroll: Math.max(0, -flick.contentY)
                readonly property real stretchScale: 1.0
                    + Math.min(0.06, Math.max(bottomOverscroll, topOverscroll)
                                 / Math.max(1, flick.height) * 0.30)

                Flickable {
                    id: flick
                    anchors.fill: parent
                    clip: true
                    contentWidth: width
                    contentHeight: contentColumn.y + contentColumn.height
                    boundsBehavior: Flickable.DragAndOvershootBounds
                    rebound: Transition {
                        NumberAnimation {
                            properties: "x,y"
                            duration: 200
                            easing.type: Easing.OutCubic
                        }
                    }

            Column {
                id: contentColumn
                x: 24
                y: 24
                width: flick.width - 48
                spacing: 44

                // Stretch the content itself while keeping the pulled edge anchored
                // at the viewport edge (no moving viewport wrapper / blank strip).
                transform: [
                    Scale {
                        origin.x: contentColumn.width / 2
                        origin.y: flickWrap.bottomOverscroll > 0 ? contentColumn.height : 0
                        xScale: 1.0
                        yScale: flickWrap.stretchScale
                    },
                    Translate {
                        y: flickWrap.bottomOverscroll > 0
                           ? flickWrap.bottomOverscroll
                           : (flickWrap.topOverscroll > 0 ? -flickWrap.topOverscroll : 0)
                    }
                ]

                // ----------------------------------------------------------
                // Wireless
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Wireless"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        id: wirelessInner
                        width: parent.width
                        spacing: 18

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 84

                            Image {
                                mipmap: true
                                anchors.left: parent.left
                                anchors.leftMargin: 2
                                anchors.verticalCenter: parent.verticalCenter
                                width: 54
                                height: 42
                                source: root.themedIcon("wifi-" +
                                                (Settings.wifiEnabled ? "on" : "off") + ".svg")
                                sourceSize.width: Math.max(1, Math.round(54 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: Settings.wifiAvailable ? 1.0 : 0.55
                            }

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.leftMargin: 78
                                anchors.right: wifiSwitch.left
                                anchors.rightMargin: 20
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Wi-Fi"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 26
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: root.wifiSubtitle()
                                    color: root.textMutedColor
                                    font.pixelSize: 19
                                    elide: Text.ElideRight
                                }
                            }

                            ToggleSwitch {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: wifiSwitch
                                anchors.right: parent.right
                                anchors.rightMargin: 0
                                anchors.verticalCenter: parent.verticalCenter
                                checked: Settings.wifiEnabled
                                usable: Settings.wifiAvailable
                                onToggled: Settings.setWifiEnabled(!Settings.wifiEnabled)
                            }
                        }

                        // Wi-Fi network list
                        Column {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: wifiPanel
                            width: parent.width
                            spacing: 12
                            visible: Settings.wifiAvailable && Settings.wifiEnabled

                            Item {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                height: 56

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Settings.wifiScanning ? "Scanning for networks…"
                                                                : "Available networks"
                                    color: root.textMutedColor
                                    font.pixelSize: 20
                                    elide: Text.ElideRight
                                }

                                SmallButton {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 128
                                    height: 52
                                    primary: true
                                    text: Settings.wifiScanning ? "Scanning…" : "Scan"
                                    enabled: !Settings.wifiBusy && !Settings.wifiScanning
                                    onClicked: Settings.scanWifi()
                                }
                            }

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: wifiNetworkList
                                width: parent.width
                                spacing: 0
                                visible: Settings.wifiNetworks.length > 0

                                Repeater {
                                    model: Settings.wifiNetworks
                                    delegate: Rectangle {
                                        width: wifiNetworkList.width
                                        height: 96
                                        radius: 0
                                        color: "transparent"
                                        border.width: 0

                                        Rectangle {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: 1
                                            color: root.dividerColor
                                            visible: index < Settings.wifiNetworks.length - 1
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: !modelData.connected && !Settings.wifiBusy
                                            onClicked: {
                                                if (modelData.saved || !root.isSecured(modelData.security)) {
                                                    Settings.connectWifi(modelData.ssid, "")
                                                } else {
                                                    root.pendingWifiSsid = modelData.ssid
                                                    root.pendingWifiSecurity = modelData.security
                                                    root.wifiPasswordDialogOpen = true
                                                }
                                            }
                                        }

                                        Item {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.fill: parent
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 12

                                            SignalBars {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 40
                                                height: 32
                                                signalValue: modelData.signal
                                            }

                                            Column {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                anchors.left: parent.left
                                                anchors.leftMargin: 54
                                                anchors.right: wifiRowActions.left
                                                anchors.rightMargin: 12
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 5

                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    width: parent.width
                                                    text: modelData.ssid
                                                    color: root.textPrimaryColor
                                                    font.pixelSize: 23
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    width: parent.width
                                                    text: root.securityText(modelData.security) +
                                                          (modelData.saved ? " · Saved" : "") +
                                                          (modelData.connected ? " · Connected" : "")
                                                    color: modelData.connected ? root.accentColor
                                                                               : root.textMutedColor
                                                    font.pixelSize: 17
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            Row {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                id: wifiRowActions
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 8

                                                SmallButton {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    visible: modelData.connected
                                                    width: 116
                                                    height: 52
                                                    text: "Disconnect"
                                                    enabled: !Settings.wifiBusy
                                                    onClicked: Settings.disconnectWifi()
                                                }
                                                SmallButton {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    visible: modelData.saved || modelData.connected
                                                    width: 92
                                                    height: 52
                                                    text: "Forget"
                                                    enabled: !Settings.wifiBusy
                                                    onClicked: Settings.forgetWifi(modelData.ssid)
                                                }
                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    visible: !modelData.connected
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "Connect"
                                                    color: root.accentColor
                                                    font.pixelSize: 19
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                visible: Settings.wifiNetworks.length === 0 && !Settings.wifiScanning
                                text: "No networks found. Tap Scan to refresh."
                                color: root.textFaintColor
                                font.pixelSize: 18
                                wrapMode: Text.Wrap
                            }
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 2
                            radius: 1
                            color: root.accentColor
                        }

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 84

                            Image {
                                mipmap: true
                                anchors.left: parent.left
                                anchors.leftMargin: 2
                                anchors.verticalCenter: parent.verticalCenter
                                width: 32
                                height: 42
                                source: root.themedIcon("bluetooth-" +
                                                (Settings.bluetoothEnabled ? "on" : "off") + ".svg")
                                sourceSize.width: Math.max(1, Math.round(32 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                                opacity: Settings.bluetoothAvailable ? 1.0 : 0.55
                            }

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.leftMargin: 78
                                anchors.right: btSwitch.left
                                anchors.rightMargin: 20
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 6

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Bluetooth"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 26
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: root.bluetoothSubtitle()
                                    color: root.textMutedColor
                                    font.pixelSize: 19
                                    elide: Text.ElideRight
                                }
                            }

                            ToggleSwitch {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: btSwitch
                                anchors.right: parent.right
                                anchors.rightMargin: 0
                                anchors.verticalCenter: parent.verticalCenter
                                checked: Settings.bluetoothEnabled
                                usable: Settings.bluetoothAvailable
                                onToggled: Settings.setBluetoothEnabled(!Settings.bluetoothEnabled)
                            }
                        }

                        // Bluetooth device list
                        Column {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: bluetoothPanel
                            width: parent.width
                            spacing: 12
                            visible: Settings.bluetoothAvailable && Settings.bluetoothEnabled

                            Item {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                height: 56

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Settings.bluetoothScanning ? "Scanning for devices…"
                                                                     : "Devices"
                                    color: root.textMutedColor
                                    font.pixelSize: 20
                                    elide: Text.ElideRight
                                }

                                SmallButton {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 120
                                    height: 52
                                    primary: true
                                    text: Settings.bluetoothScanning ? "Stop" : "Scan"
                                    enabled: !Settings.bluetoothBusy
                                    onClicked: {
                                        if (Settings.bluetoothScanning)
                                            Settings.stopBluetoothScan()
                                        else
                                            Settings.scanBluetooth()
                                    }
                                }
                            }

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: bluetoothDeviceList
                                width: parent.width
                                spacing: 0
                                visible: Settings.bluetoothDevices.length > 0

                                Repeater {
                                    model: Settings.bluetoothDevices
                                    delegate: Rectangle {
                                        width: bluetoothDeviceList.width
                                        height: 100
                                        radius: 0
                                        color: "transparent"
                                        border.width: 0

                                        Rectangle {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.bottom: parent.bottom
                                            height: 1
                                            color: root.dividerColor
                                            visible: index < Settings.bluetoothDevices.length - 1
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            enabled: !modelData.connected && !Settings.bluetoothBusy
                                            onClicked: Settings.connectBluetooth(modelData.address)
                                        }

                                        Item {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.fill: parent
                                            anchors.leftMargin: 14
                                            anchors.rightMargin: 12

                                            Image {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                mipmap: true
                                                anchors.left: parent.left
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 28
                                                height: 38
                                                source: root.themedIcon("bluetooth-on.svg")
                                                sourceSize.width: Math.max(1, Math.round(28 * root.assetScale))
                                                sourceSize.height: Math.max(1, Math.round(38 * root.assetScale))
                                                fillMode: Image.PreserveAspectFit
                                                smooth: true
                                            }

                                            Column {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                anchors.left: parent.left
                                                anchors.leftMargin: 48
                                                anchors.right: btRowActions.left
                                                anchors.rightMargin: 10
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 5

                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    width: parent.width
                                                    text: modelData.name
                                                    color: root.textPrimaryColor
                                                    font.pixelSize: 22
                                                    elide: Text.ElideRight
                                                }
                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    width: parent.width
                                                    text: modelData.address + " · " +
                                                          (modelData.connected ? "Connected"
                                                           : (modelData.paired ? "Paired" : modelData.kind))
                                                    color: modelData.connected ? root.accentColor
                                                                               : root.textMutedColor
                                                    font.pixelSize: 17
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            Row {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                id: btRowActions
                                                anchors.right: parent.right
                                                anchors.verticalCenter: parent.verticalCenter
                                                spacing: 8

                                                SmallButton {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    width: 112
                                                    height: 52
                                                    primary: !modelData.connected
                                                    text: modelData.connected ? "Disconnect"
                                                                              : (modelData.paired ? "Connect" : "Pair")
                                                    enabled: !Settings.bluetoothBusy
                                                    onClicked: {
                                                        if (modelData.connected)
                                                            Settings.disconnectBluetooth(modelData.address)
                                                        else
                                                            Settings.connectBluetooth(modelData.address)
                                                    }
                                                }
                                                SmallButton {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    visible: modelData.paired
                                                    width: 92
                                                    height: 52
                                                    text: "Forget"
                                                    enabled: !Settings.bluetoothBusy
                                                    onClicked: Settings.forgetBluetooth(modelData.address)
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                visible: Settings.bluetoothDevices.length === 0
                                text: Settings.bluetoothScanning
                                      ? "Scanning for nearby devices…"
                                      : "No devices found. Tap Scan to discover nearby Bluetooth devices."
                                color: root.textFaintColor
                                font.pixelSize: 18
                                wrapMode: Text.Wrap
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            visible: !Settings.wifiAvailable && !Settings.bluetoothAvailable
                            text: "Radio controls are disabled until compatible Wi-Fi or Bluetooth hardware is available."
                            color: root.textFaintColor
                            font.pixelSize: 18
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // ----------------------------------------------------------
                // Display
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Display"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        id: displayInner
                        width: parent.width
                        spacing: 18

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 32

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Brightness"
                                color: root.textPrimaryColor
                                font.pixelSize: 23
                            }
                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: Settings.brightness + "%"
                                color: root.accentColor
                                font.pixelSize: 23
                            }
                        }

                        Row {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            spacing: 16

                            Item {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: 40
                                height: 64
                                Image {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    mipmap: true
                                    anchors.centerIn: parent
                                    width: 40
                                    height: 40
                                    source: root.themedIcon("brightness.svg")
                                    sourceSize.width: Math.max(1, Math.round(40 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(40 * root.assetScale))
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                            }

                            Slider {
                                id: brightnessSlider
                                width: parent.width - 40 - parent.spacing
                                height: 72
                                enabled: !Settings.debugForceMaxBrightness
                                opacity: Settings.debugForceMaxBrightness ? 0.5 : 1.0
                                from: 5
                                to: 100
                                stepSize: 1
                                value: Settings.brightness
                                property real targetValue: Settings.brightness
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
                                        Settings.setBrightness(Math.round(value))
                                    }
                                }

                                background: Rectangle {
                                    x: brightnessSlider.leftPadding
                                    y: brightnessSlider.topPadding + brightnessSlider.availableHeight / 2 - height / 2
                                    width: brightnessSlider.availableWidth
                                    height: 14
                                    radius: 4
                                    color: root.borderStrongColor

                                    Rectangle {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        width: parent.width * brightnessSlider.shownRatio
                                        height: parent.height
                                        radius: 4
                                        color: root.accentColor
                                    }
                                }

                                handle: Rectangle {
                                    x: brightnessSlider.leftPadding + brightnessSlider.shownRatio * (brightnessSlider.availableWidth - width)
                                    y: brightnessSlider.topPadding + brightnessSlider.availableHeight / 2 - height / 2
                                    width: 44
                                    height: 44
                                    radius: 22
                                    color: root.knobColor
                                    border.color: root.accentColor
                                    border.width: 3
                                }
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            text: "Screen timeout"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                        }

                        Grid {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: timeoutGrid
                            width: parent.width
                            columns: 3
                            columnSpacing: 12
                            rowSpacing: 12

                            Repeater {
                                model: ListModel {
                                    ListElement { seconds: 30; label: "30 seconds" }
                                    ListElement { seconds: 60; label: "1 minute" }
                                    ListElement { seconds: 120; label: "2 minutes" }
                                    ListElement { seconds: 300; label: "5 minutes" }
                                    ListElement { seconds: 600; label: "10 minutes" }
                                    ListElement { seconds: 0; label: "Never" }
                                }

                                delegate: Rectangle {
                                    width: (timeoutGrid.width - 2 * timeoutGrid.columnSpacing) / 3
                                    height: 72
                                    radius: 4
                                    property bool selected: Settings.idleTimeoutSeconds === seconds
                                    color: selected ? root.surfaceAltColor : root.surfaceLowColor
                                    border.color: selected ? root.accentColor : root.borderColor
                                    border.width: selected ? 2 : 1
                                    Behavior on color { ColorAnimation { duration: 120 } }
                                    Behavior on border.color { ColorAnimation { duration: 120 } }

                                    Text {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        anchors.centerIn: parent
                                        text: label
                                        color: parent.selected ? root.textPrimaryColor : root.textSecondaryColor
                                        font.pixelSize: 21
                                    }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: Settings.setIdleTimeout(seconds)
                                    }
                                }
                            }
                        }

                        // UI scaling: automatic active-display resolution/DPI
                        // scaling with a user multiplier for accessibility/panels.
                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 88

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.right: autoDpiSwitch.left
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 5

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Automatic DPI scaling"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 23
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: {
                                        var w = VixenDisplay.screenWidth
                                        var h = VixenDisplay.screenHeight
                                        var res = (w > 0 && h > 0) ? (w + " × " + h) : "Resolution unavailable"
                                        var dpi = VixenDisplay.screenDpi > 0
                                                ? Math.round(VixenDisplay.screenDpi) + " DPI"
                                                : "DPI not reported"
                                        return "Active display " + res + " · " + dpi
                                    }
                                    color: root.textMutedColor
                                    font.pixelSize: 17
                                    wrapMode: Text.Wrap
                                }
                            }
                            ToggleSwitch {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: autoDpiSwitch
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                checked: VixenDisplay.autoDpiScaling
                                onToggled: VixenDisplay.setAutoDpiScaling(!VixenDisplay.autoDpiScaling)
                            }
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 1
                            color: root.dividerColor
                        }

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 32

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: "UI scale"
                                color: root.textPrimaryColor
                                font.pixelSize: 23
                            }
                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: VixenDisplay.uiScalePercent + "%"
                                color: root.accentColor
                                font.pixelSize: 23
                            }
                        }

                        Slider {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: uiScaleSlider
                            width: parent.width
                            height: 72
                            from: 75
                            to: 125
                            stepSize: 5
                            property real targetValue: VixenDisplay.uiScalePercent
                            onTargetValueChanged: {
                                if (!pressed)
                                    value = targetValue
                            }
                            Component.onCompleted: value = VixenDisplay.uiScalePercent
                            onMoved: {
                                var v = Math.round(value)
                                if (v !== VixenDisplay.uiScalePercent)
                                    VixenDisplay.setUiScalePercent(v)
                            }

                            background: Rectangle {
                                x: uiScaleSlider.leftPadding
                                y: uiScaleSlider.topPadding + uiScaleSlider.availableHeight / 2 - height / 2
                                width: uiScaleSlider.availableWidth
                                height: 14
                                radius: 4
                                color: root.borderStrongColor

                                Rectangle {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width * (uiScaleSlider.value - uiScaleSlider.from)
                                                 / Math.max(1, uiScaleSlider.to - uiScaleSlider.from)
                                    height: parent.height
                                    radius: 4
                                    color: root.accentColor
                                }
                            }

                            handle: Rectangle {
                                x: uiScaleSlider.leftPadding
                                   + (uiScaleSlider.value - uiScaleSlider.from)
                                     / Math.max(1, uiScaleSlider.to - uiScaleSlider.from)
                                     * (uiScaleSlider.availableWidth - width)
                                y: uiScaleSlider.topPadding + uiScaleSlider.availableHeight / 2 - height / 2
                                width: 44
                                height: 44
                                radius: 22
                                color: root.knobColor
                                border.color: root.accentColor
                                border.width: 3
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            text: "Automatic mode follows the active display's resolution and DPI; the scale multiplier applies in both modes (75–125%)."
                            color: root.textMutedColor
                            font.pixelSize: 17
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // ----------------------------------------------------------
                // Status bar
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Status bar"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        id: statusBarInner
                        width: parent.width
                        spacing: 0

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 104

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.right: statusBarBatterySwitch.left
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 5

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Show battery percentage"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 23
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Show the battery level number inside the status bar battery icon"
                                    color: root.textMutedColor
                                    font.pixelSize: 17
                                    wrapMode: Text.Wrap
                                }
                            }
                            ToggleSwitch {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: statusBarBatterySwitch
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                checked: Settings.statusBarBatteryPercentage
                                onToggled: Settings.setStatusBarBatteryPercentage(!Settings.statusBarBatteryPercentage)
                            }
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 1
                            color: root.dividerColor
                        }

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 104

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.right: statusBarVolumeSwitch.left
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 5

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Show volume indicator"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 23
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Show the volume icon and level in the status bar"
                                    color: root.textMutedColor
                                    font.pixelSize: 17
                                    wrapMode: Text.Wrap
                                }
                            }
                            ToggleSwitch {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: statusBarVolumeSwitch
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                checked: Settings.statusBarVolumeIndicator
                                onToggled: Settings.setStatusBarVolumeIndicator(!Settings.statusBarVolumeIndicator)
                            }
                        }
                    }
                }

                // ----------------------------------------------------------
                // Battery
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Battery"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Item {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        id: batteryInner
                        width: parent.width
                        height: 276

                        // Vertical battery icon on the left with the percentage
                        // centered inside the fill.
                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: batteryVisual
                            x: 12
                            y: 0
                            width: 134
                            height: 276

                            Rectangle {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 0
                                width: 52
                                height: 20
                                radius: 4
                                color: root.borderStrongColor
                            }

                            Rectangle {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: batteryBody
                                x: 0
                                y: 14
                                width: 134
                                height: 262
                                radius: 12
                                color: "transparent"
                                border.width: 4
                                border.color: root.borderStrongColor

                                Rectangle {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    id: batteryInnerFill
                                    anchors.fill: parent
                                    anchors.margins: 9
                                    radius: 7
                                    color: root.surfaceLowColor

                                    Rectangle {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        id: batteryFill
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: parent.height * Math.max(0, Math.min(1, Settings.batteryPercent / 100))
                                        color: root.accentColor
                                        bottomLeftRadius: 7
                                        bottomRightRadius: 7
                                        topLeftRadius: Settings.batteryPercent >= 99 ? 7 : 0
                                        topRightRadius: Settings.batteryPercent >= 99 ? 7 : 0
                                        Behavior on height { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
                                    }
                                }

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    anchors.centerIn: batteryInnerFill
                                    text: (Settings.batteryPercent >= 0
                                           ? Settings.batteryPercent : "--") + "%"
                                    color: Settings.batteryPercent >= 50
                                           ? (root.isLight ? "#ffffff" : root.knobColor)
                                           : root.textPrimaryColor
                                    font.pixelSize: 35
                                    font.weight: Font.Medium
                                }
                            }
                        }

                        Grid {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: batteryGrid
                            x: 176
                            y: 28
                            width: parent.width - x
                            columns: 2
                            columnSpacing: 28
                            rowSpacing: 20

                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Charging status"
                                value: Settings.batteryStatus !== "" ? Settings.batteryStatus : "--"
                            }
                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Technology"
                                value: Settings.batteryTechnology !== "" ? Settings.batteryTechnology : "--"
                            }
                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Temperature"
                                value: Settings.batteryTempC > 0
                                       ? Settings.batteryTempC.toFixed(1) + " °C" : "--"
                            }
                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Voltage"
                                value: Settings.batteryVoltageV > 0
                                       ? Settings.batteryVoltageV.toFixed(2) + " V" : "--"
                            }
                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Current"
                                value: Math.abs(Settings.batteryCurrentMa) > 0
                                       ? Math.abs(Settings.batteryCurrentMa).toFixed(1) + " mA" : "--"
                            }
                            InfoCell {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: (batteryGrid.width - batteryGrid.columnSpacing) / 2
                                label: "Power source"
                                value: Settings.powerSource
                            }
                        }
                    }
                }

                // ----------------------------------------------------------
                // Theme
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Theme"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        id: themeInner
                        width: parent.width
                        spacing: 18

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            text: "Accent color"
                            color: root.textMutedColor
                            font.pixelSize: 20
                        }

                        Grid {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: accentGrid
                            width: parent.width
                            columns: 3
                            columnSpacing: 12
                            rowSpacing: 14

                            Repeater {
                                model: ListModel {
                                    ListElement { name: "orange"; label: "Orange"; swatch: "#e07030" }
                                    ListElement { name: "blue"; label: "Blue"; swatch: "#3f8fd2" }
                                    ListElement { name: "green"; label: "Green"; swatch: "#3daa78" }
                                    ListElement { name: "violet"; label: "Violet"; swatch: "#9a7ad6" }
                                    ListElement { name: "pink"; label: "Pink"; swatch: "#e05a9a" }
                                    ListElement { name: "red"; label: "Red"; swatch: "#e05a5a" }
                                }

                                delegate: Item {
                                    width: (accentGrid.width - 2 * accentGrid.columnSpacing) / 3
                                    height: 140
                                    property bool selected: root.pendingAccent === name

                                    Rectangle {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        y: 2
                                        width: 88
                                        height: 88
                                        radius: 4
                                        color: swatch
                                        border.color: parent.selected ? (root.isLight ? root.textPrimaryColor : "#ffffff") : root.borderColor
                                        border.width: parent.selected ? 3 : 1
                                        scale: accentMouse.pressed ? 0.95 : 1.0
                                        Behavior on scale { NumberAnimation { duration: 90 } }

                                        Text {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.centerIn: parent
                                            visible: parent.parent.selected
                                            text: "\u2713"
                                            color: "#ffffff"
                                            font.pixelSize: 34
                                            font.bold: true
                                        }
                                    }

                                    Text {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        y: 104
                                        text: label
                                        color: parent.selected ? root.textPrimaryColor : root.textMutedColor
                                        font.pixelSize: 20
                                    }

                                    MouseArea {
                                        id: accentMouse
                                        anchors.fill: parent
                                        onClicked: root.pendingAccent = name
                                    }
                                }
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            text: "Background shade"
                            color: root.textMutedColor
                            font.pixelSize: 20
                        }

                        Row {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: bgRow
                            width: parent.width
                            spacing: 12

                            Repeater {
                                model: ListModel {
                                    ListElement { name: "accent"; label: "Accent"; swatch: "#17110c" }
                                    ListElement { name: "black"; label: "Black"; swatch: "#05080b" }
                                    ListElement { name: "light"; label: "Light"; swatch: "#fcf1e8" }
                                }

                                delegate: Rectangle {
                                    width: (bgRow.width - 2 * bgRow.spacing) / 3
                                    height: 96
                                    radius: 4
                                    property bool selected: root.pendingBackground === name
                                    color: name === "accent" ? Qt.lighter(Settings.accentBackgroundColor, 2.0)
                                           : (name === "light" ? Settings.lightBackgroundColor : swatch)
                                    Behavior on color { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
                                    border.color: selected ? root.accentColor : root.borderColor
                                    border.width: selected ? 2 : 1
                                    scale: bgMouse.pressed ? 0.97 : 1.0
                                    Behavior on scale { NumberAnimation { duration: 90 } }
                                    Behavior on border.color { ColorAnimation { duration: 120 } }

                                    Text {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        anchors.centerIn: parent
                                        text: label
                                        color: name === "light" ? "#17212b" : "#ffffff"
                                        font.pixelSize: 22
                                    }
                                    MouseArea {
                                        id: bgMouse
                                        anchors.fill: parent
                                        onClicked: root.pendingBackground = name
                                    }
                                }
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            visible: root.themeDirty
                            text: "Unsaved theme changes — tap Apply to commit"
                            color: root.accentColor
                            font.pixelSize: 17
                            wrapMode: Text.Wrap
                        }

                        SmallButton {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 60
                            text: "Apply theme"
                            primary: root.themeDirty
                            enabled: root.themeDirty
                            onClicked: {
                                Settings.applyTheme(root.pendingAccent, root.pendingBackground)
                                root.pendingAccent = Settings.accent
                                root.pendingBackground = Settings.background
                            }
                        }
                    }
                }

                // ----------------------------------------------------------
                // Wallpaper
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Wallpaper"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        spacing: 18

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            text: "Home and lock screen"
                            color: root.textMutedColor
                            font.pixelSize: 20
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: wallpaperPreview
                            width: parent.width
                            height: 170
                            radius: 4
                            color: root.backgroundColor
                            border.color: (root.pendingWallpaper !== "" && root.pendingWallpaper !== "none")
                                         ? root.accentColor : root.borderColor
                            border.width: 1
                            clip: true

                            Image {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                mipmap: true
                                anchors.fill: parent
                                visible: root.pendingWallpaper !== "" && root.pendingWallpaper !== "none"
                                source: root.wallpaperSourceFor(root.pendingWallpaper)
                                sourceSize.width: Math.max(1, Math.round((wallpaperPreview.width) * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round((wallpaperPreview.height) * root.assetScale))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                            }
                            Rectangle {
                                anchors.fill: parent
                                visible: root.pendingWallpaper !== "" && root.pendingWallpaper !== "none"
                                color: root.backgroundColor
                                opacity: root.isLight ? 0.45 : 0.35
                            }
                            Rectangle {
                                anchors.left: parent.left
                                anchors.bottom: parent.bottom
                                anchors.leftMargin: 14
                                anchors.bottomMargin: 12
                                width: previewLabel.implicitWidth + 28
                                height: 40
                                radius: 4
                                color: root.surfaceColor
                                border.color: root.borderColor
                                border.width: 1
                                opacity: 0.94

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    id: previewLabel
                                    anchors.centerIn: parent
                                    text: root.wallpaperLabel()
                                    color: root.textPrimaryColor
                                    font.pixelSize: 18
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        Flickable {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            id: wallpaperFlick
                            width: parent.width
                            height: 286
                            contentWidth: wallpaperRow.width
                            contentHeight: height
                            clip: true
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds

                            Row {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: wallpaperRow
                                height: parent.height
                                spacing: 12

                                Repeater {
                                    model: root.wallpaperTiles

                                    delegate: Item {
                                        id: wallpaperTile
                                        width: 176
                                        height: wallpaperRow.height
                                        readonly property string kind: modelData.kind
                                        readonly property string value: modelData.value
                                        readonly property string label: modelData.label
                                        readonly property string preview: modelData.preview
                                        readonly property bool isSelected: kind === "none"
                                            ? (root.pendingWallpaper === "none" || root.pendingWallpaper === "")
                                            : ((kind === "builtin" || kind === "saved")
                                                ? root.pendingWallpaper === value : false)

                                        Rectangle {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            id: wallpaperThumb
                                            width: 176
                                            height: 238
                                            radius: 4
                                            color: root.backgroundColor
                                            border.color: wallpaperTile.isSelected ? root.accentColor : root.borderColor
                                            border.width: wallpaperTile.isSelected ? 3 : 1
                                            clip: true
                                            scale: wallpaperTileMouse.pressed ? 0.96 : 1.0
                                            Behavior on scale { NumberAnimation { duration: 90 } }
                                            Behavior on border.color { ColorAnimation { duration: 120 } }

                                            Image {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                mipmap: true
                                                anchors.fill: parent
                                                visible: wallpaperTile.kind === "builtin" || wallpaperTile.kind === "saved"
                                                source: wallpaperTile.preview
                                                sourceSize.width: Math.max(1, Math.round(176 * root.assetScale))
                                                sourceSize.height: Math.max(1, Math.round(238 * root.assetScale))
                                                fillMode: Image.PreserveAspectCrop
                                                asynchronous: true
                                                cache: true
                                            }
                                            Rectangle {
                                                anchors.fill: parent
                                                visible: wallpaperTile.kind === "builtin" || wallpaperTile.kind === "saved"
                                                color: root.backgroundColor
                                                opacity: root.isLight ? 0.35 : 0.22
                                            }
                                            Text {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                anchors.centerIn: parent
                                                visible: wallpaperTile.kind === "none"
                                                text: "—"
                                                color: root.textMutedColor
                                                font.pixelSize: 44
                                            }
                                            Text {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                anchors.centerIn: parent
                                                visible: wallpaperTile.kind === "pick"
                                                text: "+"
                                                color: root.accentColor
                                                font.pixelSize: 60
                                            }
                                            Rectangle {
                                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                visible: wallpaperTile.isSelected
                                                anchors.top: parent.top
                                                anchors.right: parent.right
                                                anchors.margins: 6
                                                width: 32
                                                height: 32
                                                radius: 16
                                                color: root.accentColor
                                                Text {
                                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                                    anchors.centerIn: parent
                                                    text: "✓"
                                                    color: "#ffffff"
                                                    font.pixelSize: 19
                                                    font.bold: true
                                                }
                                            }
                                        }
                                        Text {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            anchors.top: wallpaperThumb.bottom
                                            anchors.topMargin: 8
                                            width: parent.width
                                            text: wallpaperTile.label
                                            horizontalAlignment: Text.AlignHCenter
                                            color: wallpaperTile.isSelected ? root.textPrimaryColor : root.textMutedColor
                                            font.pixelSize: 18
                                            elide: Text.ElideRight
                                        }
                                        MouseArea {
                                            id: wallpaperTileMouse
                                            anchors.fill: parent
                                            onClicked: {
                                                if (wallpaperTile.kind === "pick")
                                                    root.openWallpaperPicker()
                                                else
                                                    root.pendingWallpaper = wallpaperTile.value
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            visible: root.wallpaperDirty
                            text: "Unsaved wallpaper changes — tap Apply to commit"
                            color: root.accentColor
                            font.pixelSize: 17
                            wrapMode: Text.Wrap
                        }

                        SmallButton {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 60
                            text: "Apply wallpaper"
                            primary: root.wallpaperDirty
                            enabled: root.wallpaperDirty
                            onClicked: {
                                var target = root.pendingWallpaper
                                Settings.applyWallpaper(target)
                                if (Settings.wallpaper === target)
                                    root.pendingWallpaper = Settings.wallpaper
                            }
                        }
                    }
                }

                // ----------------------------------------------------------
                // Home / Apps screen
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Home / Apps screen"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        spacing: 18

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            visible: Settings.debugDisableAppsScreen
                            width: parent.width
                            height: disableAppsNote.implicitHeight + 28
                            radius: 4
                            color: root.surfaceLowColor
                            border.color: "#8a3a46"
                            border.width: 1

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: disableAppsNote
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 14
                                text: "Apps screen is disabled in Debug tools. The Home swipe hint and left-swipe gesture are hidden until re-enabled."
                                color: "#ff9b9b"
                                font.pixelSize: 17
                                wrapMode: Text.Wrap
                            }
                        }

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 34

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                text: "App shortcuts on Home"
                                color: root.textPrimaryColor
                                font.pixelSize: 23
                            }
                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                text: Settings.homeShortcutCount
                                      + (Settings.homeShortcutCount === 1 ? " shortcut" : " shortcuts")
                                color: root.accentColor
                                font.pixelSize: 21
                            }
                        }
                        Text {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            text: "Maximum number of pinned app shortcuts shown on the Home screen (1–7). Drag the slider to change."
                            color: root.textMutedColor
                            font.pixelSize: 18
                            wrapMode: Text.Wrap
                        }

                        Item {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 108

                            Slider {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                id: shortcutCountSlider
                                anchors.fill: parent
                                from: 1
                                to: 7
                                stepSize: 1
                                value: 6
                                property real targetValue: Settings.homeShortcutCount
                                readonly property real ratio: (Math.round(value) - from) / Math.max(1, to - from)
                                onTargetValueChanged: {
                                    if (!pressed)
                                        value = targetValue
                                }
                                Component.onCompleted: value = Settings.homeShortcutCount
                                onMoved: {
                                    var count = Math.round(value)
                                    if (count !== Settings.homeShortcutCount)
                                        Settings.setHomeShortcutCount(count)
                                }

                                background: Item {
                                    id: sliderTrackArea
                                    x: shortcutCountSlider.leftPadding
                                    y: shortcutCountSlider.topPadding
                                    width: shortcutCountSlider.availableWidth
                                    height: shortcutCountSlider.availableHeight

                                    Rectangle {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        id: sliderTrack
                                        y: sliderTrackArea.height / 2 - height / 2 - 10
                                        width: parent.width
                                        height: 16
                                        radius: 8
                                        color: root.borderStrongColor

                                        Rectangle {
                                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                            width: parent.width * shortcutCountSlider.ratio
                                            height: parent.height
                                            radius: 8
                                            color: root.accentColor
                                            Behavior on width {
                                                NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                            }
                                        }
                                    }

                                    Repeater {
                                        model: 7
                                        delegate: Rectangle {
                                            x: (sliderTrackArea.width - width) * (index / 6)
                                            y: sliderTrack.y + sliderTrack.height + 10
                                            width: 6
                                            height: 6
                                            radius: 3
                                            color: index <= Math.round(shortcutCountSlider.value) - 1
                                                   ? root.accentColor : root.textFaintColor
                                            opacity: index === Math.round(shortcutCountSlider.value) - 1 ? 1.0 : 0.7
                                        }
                                    }
                                }

                                handle: Rectangle {
                                    x: shortcutCountSlider.leftPadding
                                       + shortcutCountSlider.ratio
                                         * (shortcutCountSlider.availableWidth - width)
                                    y: shortcutCountSlider.topPadding
                                       + shortcutCountSlider.availableHeight / 2
                                       - height / 2 - 10
                                    width: 58
                                    height: 58
                                    radius: 29
                                    color: root.knobColor
                                    border.color: root.accentColor
                                    border.width: 4

                                    Text {
                                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                        anchors.centerIn: parent
                                        text: Math.round(shortcutCountSlider.value)
                                        color: root.accentColor
                                        font.pixelSize: 23
                                        font.bold: true
                                    }
                                }
                            }
                        }

                        Rectangle {
                            width: parent.width
                            height: 78
                            radius: 0
                            color: "transparent"
                            border.width: 0
                            opacity: manageAppsMouse.pressed ? 0.65 : 1.0
                            Behavior on opacity { NumberAnimation { duration: 90 } }

                            Column {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                anchors.left: parent.left
                                anchors.right: manageAppsChevron.left
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 4

                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Manage apps"
                                    color: root.textPrimaryColor
                                    font.pixelSize: 23
                                    elide: Text.ElideRight
                                }
                                Text {
                                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                    width: parent.width
                                    text: "Placeholder · coming soon"
                                    color: root.textMutedColor
                                    font.pixelSize: 17
                                    elide: Text.ElideRight
                                }
                            }
                            Image {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                mipmap: true
                                id: manageAppsChevron
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                width: 16
                                height: 28
                                source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                                sourceSize.width: Math.max(1, Math.round(16 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(28 * root.assetScale))
                                rotation: 180
                                smooth: true
                            }
                            MouseArea {
                                id: manageAppsMouse
                                anchors.fill: parent
                                onClicked: Settings.showManageAppsPlaceholder()
                            }
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 1
                            color: root.dividerColor
                        }

                        SmallButton {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 60
                            text: "Install apps"
                            onClicked: root.openHostAppsPicker()
                        }

                        Rectangle {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 1
                            color: root.dividerColor
                        }

                        SmallButton {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            height: 60
                            text: "Reset layout to default (6 shortcuts)"
                            onClicked: root.resetLayoutConfirmOpen = true
                        }
                    }
                }

                // ----------------------------------------------------------
                // About
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "About"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Column {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        spacing: 8

                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "OS"
                            value: Settings.aboutOsName + " · " + Settings.aboutOsVersion
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "Interface"
                            value: Settings.aboutShellName + " " + Settings.aboutShellVersion
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "Resolution"
                            value: Settings.aboutResolution
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "Refresh rate"
                            value: Settings.aboutRefreshRate
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "Internal storage"
                            value: Settings.aboutInternalStorage
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "External storage (SD card)"
                            value: Settings.aboutExternalStorage
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "CPU"
                            value: Settings.aboutCpu
                        }
                        InfoCell {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            width: parent.width
                            label: "GPU"
                            value: Settings.aboutGpu
                        }
                    }
                }

                // ----------------------------------------------------------
                // Debug
                // ----------------------------------------------------------
                Column {
                    opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                    width: parent.width
                    spacing: 14

                    Text {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        text: "Debug"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 2
                        radius: 1
                        color: root.accentColor
                    }

                    Rectangle {
                        opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                        width: parent.width
                        height: 88
                        radius: 0
                        color: "transparent"
                        border.width: 0
                        scale: debugEntryMouse.pressed ? 0.985 : 1.0
                        Behavior on scale { NumberAnimation { duration: 90 } }

                        Column {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            anchors.left: parent.left
                            anchors.right: debugChevron.left
                            anchors.rightMargin: 12
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4

                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                text: "Debug tools"
                                color: root.textPrimaryColor
                                font.pixelSize: 23
                                elide: Text.ElideRight
                            }
                            Text {
                                opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                                width: parent.width
                                text: "Hardware test points, XFCE, reboot"
                                color: root.textMutedColor
                                font.pixelSize: 17
                                elide: Text.ElideRight
                            }
                        }

                        Image {
                            opacity: (flick.contentY, flick.contentHeight, flick.height, flick.width, y, height, width, root.contentCullOpacity(this))
                            mipmap: true
                            id: debugChevron
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18
                            height: 30
                            source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                            sourceSize.width: Math.max(1, Math.round(18 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(30 * root.assetScale))
                            rotation: 180
                            smooth: true
                        }

                        MouseArea {
                            id: debugEntryMouse
                            anchors.fill: parent
                            onClicked: root.openDebugPage()
                        }
                    }
                }

                // Keep the last interactive row scrollable above the shell's
                // bottom home-gesture strip.
                Item { width: 1; height: 72 }
            }
        }
        }
        }

        // Debug submenu page
        Rectangle {
            id: debugPage
            anchors.fill: parent
            z: 20
            visible: root.debugPageVisible
            transform: Translate { x: root.debugPageOffsetX }
            color: root.backgroundColor

            Item {
                id: debugHeader
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 30
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                height: 58

                Text {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    text: "Debug"
                    color: root.textPrimaryColor
                    font.pixelSize: 36
                }

                SmallButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 112
                    height: 48
                    text: "Back"
                    onClicked: root.closeDebugPage()
                }
            }

            Flickable {
                id: debugFlick
                anchors.top: debugHeader.bottom
                anchors.topMargin: 20
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 24
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                clip: true
                contentWidth: width
                contentHeight: debugContent.y + debugContent.height
                boundsBehavior: Flickable.StopAtBounds

            Column {
                id: debugContent
                x: 0
                y: 0
                width: debugFlick.width
                spacing: 10

                Text {
                    width: parent.width
                    text: "Boot logs persist; other test points reset on reboot"
                    color: root.textMutedColor
                    font.pixelSize: 18
                    elide: Text.ElideRight
                }

                // Persistent boot log toggle
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugBootLogs(!Settings.debugBootLogs)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: bootLogsSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Show boot / kernel logs"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Persistent · disables the boot splash and shows boot logs"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: bootLogsSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugBootLogs
                        onToggled: Settings.setDebugBootLogs(!Settings.debugBootLogs)
                    }
                }

                // Force max brightness toggle
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugForceMaxBrightness(!Settings.debugForceMaxBrightness)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: maxBrightSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Force max brightness"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Hold backlight at maximum while screen is on"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: maxBrightSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugForceMaxBrightness
                        onToggled: Settings.setDebugForceMaxBrightness(!Settings.debugForceMaxBrightness)
                    }
                }

                // Disable GPU acceleration toggle (software Qt Quick backend)
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugDisableGpuAcceleration(!Settings.debugDisableGpuAcceleration)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: disableGpuSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Disable GPU acceleration"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Software rendering for apps · applies on next launch"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: disableGpuSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugDisableGpuAcceleration
                        onToggled: Settings.setDebugDisableGpuAcceleration(!Settings.debugDisableGpuAcceleration)
                    }
                }

                // USB data disable toggle (keep charging)
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugUsbMode(
                            (Settings.debugUsbDataDisabled && !Settings.debugUsbChargingDisabled)
                            ? "normal" : "data")
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: usbDataSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Disable USB data"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Detach the RNDIS gadget; keep USB charging"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: usbDataSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugUsbDataDisabled && !Settings.debugUsbChargingDisabled
                        onToggled: Settings.setDebugUsbMode(
                            (Settings.debugUsbDataDisabled && !Settings.debugUsbChargingDisabled)
                            ? "normal" : "data")
                    }
                }

                // USB data + charging disable toggle
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugUsbMode(
                            (Settings.debugUsbDataDisabled && Settings.debugUsbChargingDisabled)
                            ? "normal" : "alloff")
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: usbAllSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Disable USB data and charging"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Detach USB data and stop battery charging"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: usbAllSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugUsbDataDisabled && Settings.debugUsbChargingDisabled
                        onToggled: Settings.setDebugUsbMode(
                            (Settings.debugUsbDataDisabled && Settings.debugUsbChargingDisabled)
                            ? "normal" : "alloff")
                    }
                }

                // USB networking disable toggle (MTP only)
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugUsbNetworkingDisabled(!Settings.debugUsbNetworkingDisabled)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: usbNetSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Disable USB networking"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Switch gadget to MTP only; keep MTP file access"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: usbNetSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugUsbNetworkingDisabled
                        onToggled: Settings.setDebugUsbNetworkingDisabled(!Settings.debugUsbNetworkingDisabled)
                    }
                }

                // Dummy apps debug toggle (ten extra unboxed All Apps entries)
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugDummyApps(!Settings.debugDummyApps)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: dummyAppsSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Show 10 dummy apps"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Debug only · add ten dummy entries to All Apps for pin testing"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: dummyAppsSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugDummyApps
                        onToggled: Settings.setDebugDummyApps(!Settings.debugDummyApps)
                    }
                }

                // Disable Apps screen debug toggle
                Rectangle {
                    width: parent.width
                    height: 88
                    radius: 4
                    color: root.surfaceAltColor
                    border.color: root.borderColor
                    border.width: 1

                    MouseArea {
                        anchors.fill: parent
                        onClicked: Settings.setDebugDisableAppsScreen(!Settings.debugDisableAppsScreen)
                    }
                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: disableAppsSwitch.left
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4

                        Text {
                            width: parent.width
                            text: "Disable Apps screen"
                            color: root.textPrimaryColor
                            font.pixelSize: 23
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Hide the Home swipe hint, app list and left-swipe gesture"
                            color: root.textMutedColor
                            font.pixelSize: 17
                            elide: Text.ElideRight
                        }
                    }
                    ToggleSwitch {
                        id: disableAppsSwitch
                        anchors.right: parent.right
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        checked: Settings.debugDisableAppsScreen
                        onToggled: Settings.setDebugDisableAppsScreen(!Settings.debugDisableAppsScreen)
                    }
                }

                // Soft reboot action (restart shell/session, not the OS)
                Rectangle {
                    width: parent.width
                    height: 76
                    radius: 0
                    color: "transparent"
                    border.width: 0
                    scale: softRebootMouse.pressed ? 0.985 : 1.0
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Column {
                        anchors.left: parent.left
                        anchors.right: softRebootChevron.left
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            text: "Soft reboot shell"
                            color: root.textPrimaryColor
                            font.pixelSize: 22
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Restart shell and replay boot splash without OS reboot"
                            color: root.textMutedColor
                            font.pixelSize: 16
                            elide: Text.ElideRight
                        }
                    }
                    Image {
                        mipmap: true
                        id: softRebootChevron
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 28
                        source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                        sourceSize.width: Math.max(1, Math.round(16 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(28 * root.assetScale))
                        rotation: 180
                        smooth: true
                    }
                    MouseArea {
                        id: softRebootMouse
                        anchors.fill: parent
                        onClicked: root.openDebugConfirm("softreboot")
                    }
                }

                // Exit to XFCE action
                Rectangle {
                    width: parent.width
                    height: 76
                    radius: 0
                    color: "transparent"
                    border.width: 0
                    scale: xfceActionMouse.pressed ? 0.985 : 1.0
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Column {
                        anchors.left: parent.left
                        anchors.right: xfceChevron.left
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            text: "Exit custom shell and enter XFCE desktop"
                            color: root.textPrimaryColor
                            font.pixelSize: 22
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Reboot the device to return to the Vixen shell"
                            color: root.textMutedColor
                            font.pixelSize: 16
                            elide: Text.ElideRight
                        }
                    }
                    Image {
                        mipmap: true
                        id: xfceChevron
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 28
                        source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                        sourceSize.width: Math.max(1, Math.round(16 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(28 * root.assetScale))
                        rotation: 180
                        smooth: true
                    }
                    MouseArea {
                        id: xfceActionMouse
                        anchors.fill: parent
                        onClicked: root.openDebugConfirm("xfce")
                    }
                }

                // Restore default desktop (uninstall Vixen boot integration)
                Rectangle {
                    width: parent.width
                    height: 76
                    radius: 0
                    color: "transparent"
                    border.width: 0
                    scale: restoreActionMouse.pressed ? 0.985 : 1.0
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Column {
                        anchors.left: parent.left
                        anchors.right: restoreChevron.left
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            text: "Restore default desktop"
                            color: root.textPrimaryColor
                            font.pixelSize: 22
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Remove Vixen, all data and reboot to default desktop"
                            color: root.textMutedColor
                            font.pixelSize: 16
                            elide: Text.ElideRight
                        }
                    }
                    Image {
                        mipmap: true
                        id: restoreChevron
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 28
                        source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                        sourceSize.width: Math.max(1, Math.round(16 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(28 * root.assetScale))
                        rotation: 180
                        smooth: true
                    }
                    MouseArea {
                        id: restoreActionMouse
                        anchors.fill: parent
                        onClicked: root.openDebugConfirm("restore")
                    }
                }

                // Reboot action
                Rectangle {
                    width: parent.width
                    height: 76
                    radius: 0
                    color: "transparent"
                    border.width: 0
                    scale: rebootActionMouse.pressed ? 0.985 : 1.0
                    Behavior on scale { NumberAnimation { duration: 90 } }

                    Column {
                        anchors.left: parent.left
                        anchors.right: rebootChevron.left
                        anchors.rightMargin: 14
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 3

                        Text {
                            width: parent.width
                            text: "Reboot device"
                            color: root.textPrimaryColor
                            font.pixelSize: 22
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: "Restart now; debug toggles reset"
                            color: root.textMutedColor
                            font.pixelSize: 16
                            elide: Text.ElideRight
                        }
                    }
                    Image {
                        mipmap: true
                        id: rebootChevron
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 16
                        height: 28
                        source: Settings.dataDirUrl + "/icons/back-chevron-" + Settings.accent + ".svg"
                        sourceSize.width: Math.max(1, Math.round(16 * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round(28 * root.assetScale))
                        rotation: 180
                        smooth: true
                    }
                    MouseArea {
                        id: rebootActionMouse
                        anchors.fill: parent
                        onClicked: root.openDebugConfirm("reboot")
                    }
                }

                Text {
                    width: parent.width
                    text: "Boot logs setting persists; other debug toggles are runtime-only and reset after reboot."
                    color: root.textFaintColor
                    font.pixelSize: 16
                    wrapMode: Text.Wrap
                }
                Item { width: 1; height: 60 }
            }
            }
        }

        // Install / add host Linux Wayland applications
        VixenOverlay {
            id: hostAppsOverlay
            anchors.fill: parent
            z: 180
            shown: root.hostAppsPickerOpen
            color: "#99000000"

            MouseArea {
                anchors.fill: parent
                onClicked: root.closeHostAppsPicker()
            }

            VixenPopupCard {
                anchors.centerIn: parent
                shown: root.hostAppsPickerOpen
                width: parent.width - 32
                height: parent.height - 112
                radius: 4
                color: root.surfaceColor
                border.color: root.borderStrongColor
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                Item {
                    id: hostAppsHeader
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: 20
                    height: 92

                    Text {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        text: "Install apps"
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                    }
                    Text {
                        anchors.left: parent.left
                        anchors.right: hostAppsClose.left
                        anchors.rightMargin: 12
                        anchors.top: parent.top
                        anchors.topMargin: 42
                        text: "Wayland applications installed on this host"
                        color: root.textMutedColor
                        font.pixelSize: 17
                        wrapMode: Text.Wrap
                    }
                    SmallButton {
                        id: hostAppsClose
                        anchors.right: parent.right
                        anchors.top: parent.top
                        width: 96
                        height: 48
                        text: "Close"
                        onClicked: root.closeHostAppsPicker()
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: hostAppsHeader.bottom
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    height: 2
                    radius: 1
                    color: root.accentColor
                }

                Flickable {
                    id: hostAppsFlick
                    anchors.top: hostAppsHeader.bottom
                    anchors.topMargin: 16
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 16
                    anchors.rightMargin: 16
                    anchors.bottomMargin: 16
                    clip: true
                    contentWidth: width
                    contentHeight: hostAppsColumn.height
                    boundsBehavior: Flickable.StopAtBounds

                    Column {
                        id: hostAppsColumn
                        width: hostAppsFlick.width
                        spacing: 10

                        Repeater {
                            model: Settings.hostApps

                            delegate: Rectangle {
                                width: hostAppsColumn.width
                                height: 88
                                radius: 4
                                color: root.surfaceLowColor
                                border.color: root.borderColor
                                border.width: 1

                                Image {
                                    mipmap: true
                                    id: hostAppIcon
                                    anchors.left: parent.left
                                    anchors.leftMargin: 14
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 42
                                    height: 42
                                    source: modelData.iconSource && modelData.iconSource.length > 0
                                            ? modelData.iconSource
                                            : Settings.dataDirUrl + "/icons/apps/app-generic-" + Settings.accent + ".svg"
                                    sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                    fillMode: Image.PreserveAspectFit
                                    smooth: true
                                }
                                Column {
                                    anchors.left: hostAppIcon.right
                                    anchors.leftMargin: 14
                                    anchors.right: hostAppButton.left
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 4

                                    Text {
                                        width: parent.width
                                        text: modelData.title
                                        color: root.textPrimaryColor
                                        font.pixelSize: 23
                                        elide: Text.ElideRight
                                    }
                                    Text {
                                        width: parent.width
                                        text: modelData.description && modelData.description.length > 0
                                              ? modelData.description : modelData.desktopId
                                        color: root.textMutedColor
                                        font.pixelSize: 16
                                        elide: Text.ElideRight
                                    }
                                }
                                SmallButton {
                                    id: hostAppButton
                                    anchors.right: parent.right
                                    anchors.rightMargin: 12
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 108
                                    height: 50
                                    text: modelData.added ? "Remove" : "Add"
                                    primary: !modelData.added
                                    onClicked: {
                                        if (modelData.added)
                                            Settings.removeHostApp(modelData.appId)
                                        else
                                            Settings.addHostApp(modelData.appId)
                                    }
                                }
                            }
                        }

                        Item {
                            visible: Settings.hostApps.length === 0
                            width: parent.width
                            height: 140
                            Text {
                                anchors.centerIn: parent
                                width: Math.min(parent.width - 32, 520)
                                horizontalAlignment: Text.AlignHCenter
                                text: "No Wayland-capable host applications found.\nInstall packages on the host OS, then reopen this page."
                                color: root.textMutedColor
                                font.pixelSize: 20
                                wrapMode: Text.Wrap
                            }
                        }
                        Item { width: 1; height: 12 }
                    }
                }
            }
        }

        // Reset Home layout confirmation dialog
        VixenOverlay {
            id: resetLayoutConfirmOverlay
            anchors.fill: parent
            z: 190
            shown: root.resetLayoutConfirmOpen
            color: "#99000000"

            MouseArea {
                anchors.fill: parent
                onClicked: root.resetLayoutConfirmOpen = false
            }

            VixenPopupCard {
                anchors.centerIn: parent
                shown: root.resetLayoutConfirmOpen
                width: parent.width - 64
                height: 300
                radius: 4
                color: root.surfaceColor
                border.color: root.borderStrongColor
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 24
                    spacing: 16

                    Text {
                        width: parent.width
                        text: "Reset Home layout?"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: "Restore the default six pinned shortcuts and reset the Home layout? Your custom shortcut order will be lost."
                        color: root.textSecondaryColor
                        font.pixelSize: 20
                        wrapMode: Text.Wrap
                        lineHeight: 1.15
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 24
                    spacing: 12

                    SmallButton {
                        width: 140
                        height: 56
                        text: "Cancel"
                        onClicked: root.resetLayoutConfirmOpen = false
                    }
                    SmallButton {
                        width: 170
                        height: 56
                        primary: true
                        text: "Reset"
                        onClicked: {
                            root.resetLayoutConfirmOpen = false
                            Settings.resetHomeLayout()
                        }
                    }
                }
            }
        }

        // Debug confirmation dialog
        VixenOverlay {
            id: debugConfirmOverlay
            anchors.fill: parent
            z: 190
            shown: root.debugConfirmAction !== ""
            color: "#99000000"

            MouseArea {
                anchors.fill: parent
                onClicked: root.debugConfirmAction = ""
            }

            VixenPopupCard {
                anchors.centerIn: parent
                shown: root.debugConfirmAction !== ""
                width: parent.width - 64
                height: 320
                radius: 4
                color: root.surfaceColor
                border.color: root.borderStrongColor
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 24
                    spacing: 16

                    Text {
                        width: parent.width
                        text: root.debugConfirmTitle()
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                        elide: Text.ElideRight
                    }
                    Text {
                        width: parent.width
                        text: root.debugConfirmText()
                        color: root.textSecondaryColor
                        font.pixelSize: 20
                        wrapMode: Text.Wrap
                        lineHeight: 1.15
                    }
                }

                Row {
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.margins: 24
                    spacing: 12

                    SmallButton {
                        width: 140
                        height: 56
                        text: "Cancel"
                        onClicked: root.debugConfirmAction = ""
                    }
                    SmallButton {
                        width: root.debugConfirmAction === "restore-final" ? 230 : 190
                        height: 56
                        primary: true
                        text: root.debugConfirmButton()
                        onClicked: {
                            var action = root.debugConfirmAction
                            if (action === "restore") {
                                root.debugConfirmAction = "restore-final"
                                return
                            }
                            root.debugConfirmAction = ""
                            if (action === "xfce")
                                Settings.debugExitToXfce()
                            else if (action === "restore-final")
                                Settings.debugRestoreDefaultDesktop()
                            else if (action === "softreboot")
                                Settings.debugSoftReboot()
                            else if (action === "reboot")
                                Settings.debugReboot()
                        }
                    }
                }
            }
        }

        // Wallpaper image picker
        VixenOverlay {
            id: wallpaperPickerOverlay
            anchors.fill: parent
            z: 155
            shown: root.wallpaperPickerOpen
            color: "#99000000"

            MouseArea {
                anchors.fill: parent
                onClicked: root.wallpaperPickerOpen = false
            }

            VixenPopupCard {
                id: wallpaperPickerCard
                shown: root.wallpaperPickerOpen
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                anchors.topMargin: 64
                anchors.bottomMargin: 64
                radius: 4
                color: root.surfaceColor
                border.color: root.borderStrongColor
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                Item {
                    id: wallpaperPickerHeader
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.topMargin: 20
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    height: 52

                    Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Choose wallpaper"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                    }
                    SmallButton {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 112
                        height: 48
                        text: "Cancel"
                        onClicked: root.wallpaperPickerOpen = false
                    }
                }

                Row {
                    id: wallpaperPathRow
                    anchors.top: wallpaperPickerHeader.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.topMargin: 14
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    height: 46
                    spacing: 10

                    SmallButton {
                        width: 96
                        height: 46
                        text: "Up"
                        enabled: Settings.wallpaperBrowserParent !== ""
                                 && Settings.wallpaperBrowserParent !== Settings.wallpaperBrowserPath
                        onClicked: Settings.browseWallpaper(Settings.wallpaperBrowserParent)
                    }
                    Rectangle {
                        width: wallpaperPathRow.width - 96 - wallpaperPathRow.spacing
                        height: 46
                        radius: 4
                        color: root.surfaceLowColor
                        border.color: root.borderColor
                        border.width: 1

                        Text {
                            anchors.fill: parent
                            anchors.leftMargin: 12
                            anchors.rightMargin: 12
                            verticalAlignment: Text.AlignVCenter
                            text: Settings.wallpaperBrowserPath
                            color: root.textSecondaryColor
                            font.pixelSize: 18
                            elide: Text.ElideMiddle
                        }
                    }
                }

                ListView {
                    id: wallpaperBrowserList
                    anchors.top: wallpaperPathRow.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.topMargin: 12
                    anchors.leftMargin: 20
                    anchors.rightMargin: 20
                    anchors.bottomMargin: 20
                    clip: true
                    spacing: 8
                    model: Settings.wallpaperBrowserEntries

                    delegate: Rectangle {
                        id: wallpaperEntry
                        width: wallpaperBrowserList.width
                        height: 78
                        radius: 4
                        color: wallpaperEntryMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                        border.color: root.borderColor
                        border.width: 1

                        Rectangle {
                            anchors.left: parent.left
                            anchors.leftMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            width: 62
                            height: 62
                            radius: 4
                            color: root.surfaceLowColor
                            clip: true

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                visible: modelData.isDir
                                width: 38
                                height: 38
                                source: Settings.dataDirUrl + "/icons/apps/app-files-" + Settings.accent + ".svg"
                                sourceSize.width: Math.max(1, Math.round(38 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(38 * root.assetScale))
                                fillMode: Image.PreserveAspectFit
                                smooth: true
                            }
                            Image {
                                mipmap: true
                                anchors.fill: parent
                                visible: !modelData.isDir
                                source: modelData.isDir ? "" : modelData.url
                                sourceSize.width: Math.max(1, Math.round(62 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(62 * root.assetScale))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                            }
                        }
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: 88
                            anchors.right: entryHint.left
                            anchors.rightMargin: 10
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.name
                            color: root.textPrimaryColor
                            font.pixelSize: 21
                            elide: Text.ElideMiddle
                        }
                        Text {
                            id: entryHint
                            anchors.right: parent.right
                            anchors.rightMargin: 14
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData.isDir ? "›" : "Select"
                            color: modelData.isDir ? root.accentColor : root.textMutedColor
                            font.pixelSize: modelData.isDir ? 32 : 17
                        }
                        MouseArea {
                            id: wallpaperEntryMouse
                            anchors.fill: parent
                            onClicked: {
                                if (modelData.isDir) {
                                    Settings.browseWallpaper(modelData.path)
                                } else {
                                    root.wallpaperPickerOpen = false
                                    if (Settings.startWallpaperCrop(modelData.path)) {
                                        wallpaperCropOverlay.resetCrop()
                                        root.wallpaperCropOpen = true
                                    }
                                }
                            }
                        }
                    }
                }

                Text {
                    anchors.centerIn: wallpaperBrowserList
                    visible: Settings.wallpaperBrowserEntries.length === 0
                    text: "No images or subfolders"
                    color: root.textMutedColor
                    font.pixelSize: 22
                }
            }
        }

        // Wi-Fi password dialog
        VixenOverlay {
            id: wifiPasswordOverlay
            anchors.fill: parent
            z: 150
            shown: root.wifiPasswordDialogOpen
            color: "#99000000"

            MouseArea {
                anchors.fill: parent
                onClicked: root.closeWifiPasswordDialog()
            }

            VixenPopupCard {
                anchors.horizontalCenter: parent.horizontalCenter
                shown: root.wifiPasswordDialogOpen
                y: 170
                width: Math.min(parent.width - 48, 580)
                height: wifiDialogColumn.implicitHeight + 48
                radius: 4
                color: root.surfaceColor
                border.color: root.borderStrongColor
                border.width: 1

                MouseArea {
                    anchors.fill: parent
                    onClicked: {}
                }

                Column {
                    id: wifiDialogColumn
                    x: 24
                    y: 24
                    width: parent.width - 48
                    spacing: 16

                    Text {
                        width: parent.width
                        text: "Connect to Wi-Fi"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                    }
                    Text {
                        width: parent.width
                        text: root.pendingWifiSsid +
                              (root.pendingWifiSecurity !== ""
                               ? " · " + root.pendingWifiSecurity : "")
                        color: root.textMutedColor
                        font.pixelSize: 19
                        elide: Text.ElideRight
                    }
                    Rectangle {
                        width: parent.width
                        height: 64
                        radius: 4
                        color: root.backgroundColor
                        border.color: wifiPasswordField.activeFocus
                                      ? root.borderHighlightColor : root.borderColor
                        border.width: 1

                        TextField {
                            id: wifiPasswordField
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            verticalAlignment: TextInput.AlignVCenter
                            color: root.textPrimaryColor
                            font.pixelSize: 24
                            placeholderText: "Password"
                            placeholderTextColor: root.textMutedColor
                            echoMode: TextInput.Password
                            selectByMouse: true
                            background: null
                            onAccepted: {
                                if (text.length > 0)
                                    root.submitWifiPassword()
                            }
                        }
                    }
                    Item {
                        width: parent.width
                        height: 56

                        SmallButton {
                            anchors.left: parent.left
                            width: 140
                            height: 56
                            text: "Cancel"
                            onClicked: root.closeWifiPasswordDialog()
                        }
                        SmallButton {
                            anchors.right: parent.right
                            width: 168
                            height: 56
                            primary: true
                            text: "Connect"
                            enabled: wifiPasswordField.text.length > 0
                            onClicked: root.submitWifiPassword()
                        }
                    }
                }
            }
        }

        // Wallpaper crop overlay: 9:16 frame, drag to position, zoom slider.
        VixenPopupCard {
            id: wallpaperCropOverlay
            anchors.fill: parent
            z: 160
            shown: root.wallpaperCropOpen
            color: root.backgroundColor

            property real cropW: 450
            property real cropH: 800
            property real sourceW: Math.max(1, Settings.wallpaperCropWidth)
            property real sourceH: Math.max(1, Settings.wallpaperCropHeight)
            readonly property real coverScale: Math.max(cropW / sourceW, cropH / sourceH)
            readonly property real baseW: sourceW * coverScale
            readonly property real baseH: sourceH * coverScale
            property real zoom: 1.0
            readonly property real displayW: baseW * zoom
            readonly property real displayH: baseH * zoom
            property real offsetX: 0
            property real offsetY: 0
            readonly property real minOffsetX: Math.max(0, (displayW - cropW) / 2)
            readonly property real minOffsetY: Math.max(0, (displayH - cropH) / 2)

            function resetCrop() {
                zoom = 1.0
                offsetX = 0
                offsetY = 0
                clampOffsets()
            }
            function clampOffsets() {
                offsetX = Math.max(-minOffsetX, Math.min(minOffsetX, offsetX))
                offsetY = Math.max(-minOffsetY, Math.min(minOffsetY, offsetY))
            }
            function setZoom(value) {
                var z = Math.max(1.0, Math.min(4.0, value))
                if (z === zoom)
                    return
                zoom = z
                clampOffsets()
            }
            function applyCrop() {
                var imgX = (cropW - displayW) / 2 + offsetX
                var imgY = (cropH - displayH) / 2 + offsetY
                var nx = Math.max(0, Math.min(1, -imgX / displayW))
                var ny = Math.max(0, Math.min(1, -imgY / displayH))
                var nw = Math.max(0.01, Math.min(1 - nx, cropW / displayW))
                var nh = Math.max(0.01, Math.min(1 - ny, cropH / displayH))
                Settings.applyWallpaperCrop(nx, ny, nw, nh)
                root.wallpaperCropOpen = false
            }

            Text {
                x: 24
                y: 22
                text: "Crop wallpaper"
                color: root.textPrimaryColor
                font.pixelSize: 32
            }
            Text {
                x: 24
                y: 64
                text: "Drag to position · use the slider to zoom"
                color: root.textMutedColor
                font.pixelSize: 18
            }

            Item {
                id: cropViewport
                x: (parent.width - width) / 2
                y: 96
                width: wallpaperCropOverlay.cropW
                height: wallpaperCropOverlay.cropH
                clip: true

                Rectangle {
                    anchors.fill: parent
                    color: root.surfaceLowColor
                }
                Image {
                    mipmap: true
                    x: (wallpaperCropOverlay.cropW - wallpaperCropOverlay.displayW) / 2
                       + wallpaperCropOverlay.offsetX
                    y: (wallpaperCropOverlay.cropH - wallpaperCropOverlay.displayH) / 2
                       + wallpaperCropOverlay.offsetY
                    width: wallpaperCropOverlay.displayW
                    height: wallpaperCropOverlay.displayH
                    source: Settings.wallpaperCropPreview
                    fillMode: Image.Stretch
                    cache: false
                    smooth: true
                    asynchronous: false
                }
                Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    border.color: root.accentColor
                    border.width: 3
                    radius: 2
                }
                MouseArea {
                    anchors.fill: parent
                    property real lastX: 0
                    property real lastY: 0
                    onPressed: (mouse) => {
                        lastX = mouse.x
                        lastY = mouse.y
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed)
                            return
                        var dx = mouse.x - lastX
                        var dy = mouse.y - lastY
                        lastX = mouse.x
                        lastY = mouse.y
                        wallpaperCropOverlay.offsetX += dx
                        wallpaperCropOverlay.offsetY += dy
                        wallpaperCropOverlay.clampOffsets()
                    }
                }
            }

            Item {
                anchors.top: cropViewport.bottom
                anchors.topMargin: 18
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 80
                anchors.rightMargin: 80
                height: 32

                Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Zoom"
                    color: root.textPrimaryColor
                    font.pixelSize: 23
                }
                Text {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    text: wallpaperCropOverlay.zoom.toFixed(2) + "×"
                    color: root.accentColor
                    font.pixelSize: 23
                }
            }

            Slider {
                id: cropZoomSlider
                anchors.top: cropViewport.bottom
                anchors.topMargin: 58
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 80
                anchors.rightMargin: 80
                height: 64
                from: 1.0
                to: 4.0
                stepSize: 0.05
                value: wallpaperCropOverlay.zoom
                onMoved: {
                    if (pressed)
                        wallpaperCropOverlay.setZoom(value)
                }
                onPressedChanged: {
                    if (!pressed)
                        wallpaperCropOverlay.setZoom(value)
                }

                background: Rectangle {
                    x: cropZoomSlider.leftPadding
                    y: cropZoomSlider.topPadding + cropZoomSlider.availableHeight / 2 - height / 2
                    width: cropZoomSlider.availableWidth
                    height: 14
                    radius: 4
                    color: root.borderStrongColor

                    Rectangle {
                        width: parent.width * cropZoomSlider.visualPosition
                        height: parent.height
                        radius: 4
                        color: root.accentColor
                    }
                }
                handle: Rectangle {
                    x: cropZoomSlider.leftPadding + cropZoomSlider.visualPosition
                       * (cropZoomSlider.availableWidth - width)
                    y: cropZoomSlider.topPadding + cropZoomSlider.availableHeight / 2 - height / 2
                    width: 44
                    height: 44
                    radius: 22
                    color: root.knobColor
                    border.color: root.accentColor
                    border.width: 3
                }
            }

            Item {
                anchors.top: cropZoomSlider.bottom
                anchors.topMargin: 28
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 32
                anchors.rightMargin: 32
                height: 60

                SmallButton {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 160
                    height: 60
                    text: "Cancel"
                    onClicked: {
                        Settings.cancelWallpaperCrop()
                        root.wallpaperCropOpen = false
                    }
                }
                SmallButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 190
                    height: 60
                    primary: true
                    text: "Use crop"
                    onClicked: wallpaperCropOverlay.applyCrop()
                }
            }
        }

        // Notice toast
        VixenPopupCard {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 56
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width - 48, noticeLabel.implicitWidth + 48)
            height: 68
            radius: 4
            shown: Settings.notice !== ""
            color: root.surfaceSelectedColor
            border.color: root.borderHighlightColor
            border.width: 1
            z: 100

            Text {
                id: noticeLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 32)
                text: Settings.notice
                color: root.textPrimaryColor
                font.pixelSize: 21
                elide: Text.ElideRight
            }
            MouseArea {
                anchors.fill: parent
                onClicked: Settings.clearNotice()
            }
        }
    }


}
