// SPDX-License-Identifier: MIT
/*
 * Music player and library UI.
 *
 * Root view is toggled by Music.libraryOpen:
 *  - Player: 544px album art, title/artist (flick animation on track change),
 *    616px squared seek bar with the small 36px circular knob, and transport
 *    row (shuffle 96, prev 112, play/pause 140, next 112, loop 96; 4px radius).
 *  - Library: hamburger/header, folder nav/kill toggle, shuffle row, folder &
 *    track ListView. Back inside folders is handled by the shell's global
 *    chevron animation via org.vixen.App.music; player ignores back gesture.
 */
import QtQuick
import QtQuick.Window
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
    readonly property real verticalExtra: Math.max(0, root.logicalHeight - 1214)

    property color accentColor: Music.accentColor
    readonly property bool isLight: Music.isLight
    property color backgroundColor: Music.backgroundColor
    property color surfaceColor: Music.surfaceColor
    property color surfaceAltColor: Music.surfaceAltColor
    property color surfaceSelectedColor: Music.surfaceSelectedColor
    property color surfaceOffColor: Music.surfaceOffColor
    property color surfaceLowColor: Music.surfaceLowColor
    property color borderColor: Music.borderColor
    property color borderStrongColor: Music.borderStrongColor
    property color borderHighlightColor: Music.borderHighlightColor
    property color textPrimaryColor: Music.textPrimaryColor
    property color textSecondaryColor: Music.textSecondaryColor
    property color textMutedColor: Music.textMutedColor
    property color textFaintColor: Music.textFaintColor
    property color knobColor: Music.knobColor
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

    function openFolderForward(path) {
        contextTransition.beginForward(function() {
            Music.openFolder(path)
        })
    }

    // Icons live alongside the QML in the device/app tree (apps/music.qml and
    // ../icons). Using resolved URLs keeps the same layout in the AppImage.
    function iconUrl(name) {
        if (root.isLight && name.indexOf("-active-") < 0) {
            const base = name.substring(0, name.length - 4)
            return Qt.resolvedUrl("../icons/" + base + "-" + Music.accentName + ".svg")
        }
        return Qt.resolvedUrl("../icons/" + name)
    }

    Connections {
        target: Music
        function onTrackChanged() {
            if (Music.currentPath === "" || Music.trackChangeDirection === 0)
                return
            flickXAnim.stop()
            flickOAnim.stop()
            trackVisual.x = Music.trackChangeDirection > 0 ? 180 : -180
            trackVisual.opacity = 0.25
            flickXAnim.restart()
            flickOAnim.restart()
        }
    }

    // ------------------------------------------------------------------
    // Full-screen player view
    // ------------------------------------------------------------------
    Component.onCompleted: {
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
        Item {
            id: playerView
            anchors.fill: parent
            visible: !Music.libraryOpen

            Item {
                id: playerTop
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 24 + root.verticalExtra * 0.10
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                height: 72

                Rectangle {
                    id: menuBtn
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: 72
                    height: 72
                    radius: 4
                    color: menuMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
                    border.color: root.borderColor
                    border.width: 1
                    scale: menuMouse.pressed ? 0.95 : 1.0
                    Behavior on scale { NumberAnimation { duration: 90 } }
                    Behavior on color { ColorAnimation { duration: 120 } }

                    Column {
                        anchors.centerIn: parent
                        spacing: 6
                        Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                        Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                        Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                    }
                }

                Item {
                    id: menuHit
                    anchors.horizontalCenter: menuBtn.horizontalCenter
                    anchors.verticalCenter: menuBtn.verticalCenter
                    width: 96
                    height: 96

                    MouseArea {
                        id: menuMouse
                        anchors.fill: parent
                        onClicked: Music.libraryOpen = true
                    }
                }

                Text {
                    anchors.left: menuBtn.right
                    anchors.leftMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Now Playing"
                    color: root.textPrimaryColor
                    font.pixelSize: 32
                }
            }

            Column {
                anchors.top: playerTop.bottom
                anchors.topMargin: 22 + root.verticalExtra * 0.15
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 24
                anchors.rightMargin: 24
                spacing: 0

                // Album art + track metadata (flick-animated on track change)
                Item {
                    id: trackVisual
                    width: parent.width
                    height: 686 + root.verticalExtra * 0.15
                    x: 0
                    opacity: 1.0

                    NumberAnimation {
                        id: flickXAnim
                        target: trackVisual
                        property: "x"
                        to: 0
                        duration: 180
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        id: flickOAnim
                        target: trackVisual
                        property: "opacity"
                        to: 1.0
                        duration: 150
                        easing.type: Easing.OutCubic
                    }

                    Column {
                        anchors.fill: parent
                        spacing: 0

                        Item {
                            width: parent.width
                            height: 544

                            Rectangle {
                                anchors.centerIn: parent
                                width: 544
                                height: 544
                                radius: 4
                                color: root.surfaceAltColor
                                border.color: root.borderStrongColor
                                border.width: 1
                                clip: true

                                Image {
                                    mipmap: true
                                    id: coverImage
                                    anchors.fill: parent
                                    source: Music.currentArtUrl
                                    sourceSize.width: Math.max(1, Math.round(544 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(544 * root.assetScale))
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    opacity: (Music.currentArtUrl !== "" && status === Image.Ready) ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 220 } }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !(Music.currentArtUrl !== "" && coverImage.status === Image.Ready)
                                    text: "\u266a"
                                    color: root.accentColor
                                    font.pixelSize: 176
                                }
                            }
                        }

                        Item { width: 1; height: 26 }

                        Text {
                            width: parent.width
                            height: 50
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: Music.currentTitle !== "" ? Music.currentTitle : "No track selected"
                            color: root.textPrimaryColor
                            font.pixelSize: 38
                        }

                        Item { width: 1; height: 8 }

                        Text {
                            width: parent.width
                            height: 34
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: Music.currentArtist !== "" ? Music.currentArtist : "Open the library to pick music"
                            color: root.textMutedColor
                            font.pixelSize: 24
                        }

                        Item { width: 1; height: 24 }
                    }
                }

                // Seek bar (squared-off bar + original small seek button)
                Item {
                    id: seekBar
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width - 56
                    height: 100 + root.verticalExtra * 0.10
                    readonly property real progress: seekArea.preview >= 0
                                                      ? seekArea.preview
                                                      : (Music.durationMs > 0 ? Music.positionMs / Music.durationMs : 0)

                    Item {
                        id: seekHit
                        width: parent.width
                        height: 72

                        Rectangle {
                            id: seekTrack
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            height: 22
                            radius: 4
                            color: root.borderStrongColor

                            Rectangle {
                                width: parent.width * seekBar.progress
                                height: parent.height
                                radius: 4
                                color: root.accentColor
                            }
                        }

                        Rectangle {
                            id: seekKnob
                            width: 36
                            height: 36
                            radius: 18
                            x: seekTrack.x + seekTrack.width * seekBar.progress - width / 2
                            anchors.verticalCenter: seekTrack.verticalCenter
                            color: "#ffffff"
                            border.color: root.accentColor
                            border.width: 4
                            scale: seekArea.pressed ? 1.16 : 1.0
                            Behavior on scale { NumberAnimation { duration: 100 } }
                        }

                        MouseArea {
                            id: seekArea
                            anchors.fill: parent
                            enabled: Music.durationMs > 0
                            property real preview: -1

                            function posToFrac(x) {
                                return Math.max(0, Math.min(1, x / width))
                            }

                            onPressed: (mouse) => { preview = posToFrac(mouse.x) }
                            onPositionChanged: (mouse) => { if (pressed) preview = posToFrac(mouse.x) }
                            onReleased: (mouse) => {
                                if (preview >= 0)
                                    Music.seekToMs(Math.round(preview * Music.durationMs))
                                preview = -1
                            }
                            onCanceled: preview = -1
                        }
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.right: parent.horizontalCenter
                        anchors.top: seekHit.bottom
                        anchors.bottom: parent.bottom
                        verticalAlignment: Text.AlignVCenter
                        text: Music.formatTime(Music.positionMs)
                        color: root.textMutedColor
                        font.pixelSize: 21
                    }
                    Text {
                        anchors.right: parent.right
                        anchors.left: parent.horizontalCenter
                        anchors.top: seekHit.bottom
                        anchors.bottom: parent.bottom
                        horizontalAlignment: Text.AlignRight
                        verticalAlignment: Text.AlignVCenter
                        text: Music.durationMs > 0 ? Music.formatTime(Music.durationMs) : "--:--"
                        color: root.textMutedColor
                        font.pixelSize: 21
                    }
                }

                Item { width: 1; height: 22 + root.verticalExtra * 0.22 }

                // Transport controls with shuffle and loop
                Item {
                    width: parent.width
                    height: 140

                    Row {
                        anchors.centerIn: parent
                        spacing: 24

                        Rectangle {
                            id: shuffleBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 96
                            height: 96
                            radius: 4
                            color: shuffleMouse.pressed ? root.surfaceSelectedColor
                                   : (Music.shuffleEnabled ? root.surfaceSelectedColor : root.surfaceAltColor)
                            border.color: Music.shuffleEnabled ? root.accentColor : root.borderStrongColor
                            border.width: Music.shuffleEnabled ? 2 : 1
                            scale: shuffleMouse.pressed ? 0.93 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Behavior on border.color { ColorAnimation { duration: 120 } }

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 42
                                height: 42
                                source: root.iconUrl(Music.shuffleEnabled ? "shuffle-active-" + Music.accentName + ".svg" : "shuffle.svg")
                                sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                smooth: true
                            }
                            MouseArea {
                                id: shuffleMouse
                                anchors.fill: parent
                                onClicked: Music.toggleShuffle()
                            }
                        }

                        Rectangle {
                            id: prevBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 112
                            height: 112
                            radius: 4
                            color: prevMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                            border.color: root.borderStrongColor
                            border.width: 1
                            scale: prevMouse.pressed ? 0.93 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 46
                                height: 34
                                source: root.iconUrl("media-previous.svg")
                                sourceSize.width: Math.max(1, Math.round(46 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(34 * root.assetScale))
                                smooth: true
                            }
                            MouseArea {
                                id: prevMouse
                                anchors.fill: parent
                                onClicked: Music.previous()
                            }
                        }

                        Rectangle {
                            id: playBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 140
                            height: 140
                            radius: 4
                            color: playMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                            border.color: root.borderHighlightColor
                            border.width: 1
                            scale: playMouse.pressed ? 0.93 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 52
                                height: 52
                                source: root.iconUrl(Music.playing ? "pause.svg" : "play.svg")
                                sourceSize.width: Math.max(1, Math.round(52 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(52 * root.assetScale))
                                smooth: true
                            }
                            MouseArea {
                                id: playMouse
                                anchors.fill: parent
                                onClicked: Music.togglePlayPause()
                            }
                        }

                        Rectangle {
                            id: nextBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 112
                            height: 112
                            radius: 4
                            color: nextMouse.pressed ? root.surfaceSelectedColor : root.surfaceAltColor
                            border.color: root.borderStrongColor
                            border.width: 1
                            scale: nextMouse.pressed ? 0.93 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 46
                                height: 34
                                source: root.iconUrl("media-next.svg")
                                sourceSize.width: Math.max(1, Math.round(46 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(34 * root.assetScale))
                                smooth: true
                            }
                            MouseArea {
                                id: nextMouse
                                anchors.fill: parent
                                onClicked: Music.next()
                            }
                        }

                        Rectangle {
                            id: loopBtn
                            anchors.verticalCenter: parent.verticalCenter
                            width: 96
                            height: 96
                            radius: 4
                            color: loopMouse.pressed ? root.surfaceSelectedColor
                                   : (Music.loopMode > 0 ? root.surfaceSelectedColor : root.surfaceAltColor)
                            border.color: Music.loopMode > 0 ? root.accentColor : root.borderStrongColor
                            border.width: Music.loopMode > 0 ? 2 : 1
                            scale: loopMouse.pressed ? 0.93 : 1.0
                            Behavior on scale { NumberAnimation { duration: 90 } }
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Behavior on border.color { ColorAnimation { duration: 120 } }

                            Image {
                                mipmap: true
                                anchors.centerIn: parent
                                width: 42
                                height: 42
                                source: root.iconUrl(Music.loopMode === 2 ? "loop-one-active-" + Music.accentName + ".svg"
                                                                          : (Music.loopMode > 0 ? "loop-active-" + Music.accentName + ".svg" : "loop.svg"))
                                sourceSize.width: Math.max(1, Math.round(42 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(42 * root.assetScale))
                                smooth: true
                            }
                            MouseArea {
                                id: loopMouse
                                anchors.fill: parent
                                onClicked: Music.cycleLoop()
                            }
                        }
                    }
                }

                Item { width: 1; height: 12 + root.verticalExtra * 0.10 }

                Text {
                    width: parent.width
                    visible: Music.errorString !== ""
                    horizontalAlignment: Text.AlignHCenter
                    text: Music.errorString
                    color: "#ff6b6b"
                    font.pixelSize: 18
                    elide: Text.ElideRight
                }
            }
        }

        // ------------------------------------------------------------------
        // Library view (folder browser, opened via hamburger button)
        // ------------------------------------------------------------------
        Rectangle {
            id: libraryView
            anchors.fill: parent
            visible: Music.libraryOpen
            color: root.backgroundColor
            z: 1
            transform: Translate { x: contextTransition.pageOffset }

            Column {
                anchors.fill: parent
                anchors.margins: 24
                spacing: 12

                // Top row: hamburger + title + refresh
                Item {
                    width: parent.width
                    height: 72

                    Rectangle {
                        id: libraryMenuBtn
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 72
                        height: 72
                        radius: 4
                        color: libraryMenuMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
                        border.color: root.borderColor
                        border.width: 1
                        scale: libraryMenuMouse.pressed ? 0.95 : 1.0
                        Behavior on scale { NumberAnimation { duration: 90 } }
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Column {
                            anchors.centerIn: parent
                            spacing: 6
                            Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                            Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                            Rectangle { width: 28; height: 3; radius: 1.5; color: root.textSecondaryColor }
                        }
                        MouseArea {
                            id: libraryMenuMouse
                            anchors.fill: parent
                            onClicked: Music.libraryOpen = false
                        }
                    }

                    Text {
                        anchors.left: libraryMenuBtn.right
                        anchors.leftMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: "Library"
                        color: root.textPrimaryColor
                        font.pixelSize: 32
                    }

                    Rectangle {
                        id: refreshBtn
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: 118
                        height: 56
                        radius: 4
                        color: refreshMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
                        border.color: root.borderColor
                        border.width: 1
                        scale: refreshMouse.pressed ? 0.95 : 1.0
                        Behavior on scale { NumberAnimation { duration: 90 } }
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Text {
                            anchors.centerIn: parent
                            text: "Refresh"
                            color: root.accentColor
                            font.pixelSize: 23
                        }
                        MouseArea {
                            id: refreshMouse
                            anchors.fill: parent
                            onClicked: Music.rescan()
                        }
                    }
                }

                // Second row: current folder title + kill-on-exit toggle
                Item {
                    width: parent.width
                    height: 54

                    Text {
                        id: folderTitle
                        anchors.left: parent.left
                        anchors.leftMargin: 4
                        anchors.right: killToggle.left
                        anchors.rightMargin: 12
                        anchors.verticalCenter: parent.verticalCenter
                        text: Music.currentFolderTitle
                        color: root.textSecondaryColor
                        font.pixelSize: 26
                        elide: Text.ElideRight
                    }

                    Item {
                        id: killToggle
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        width: killRow.width
                        height: 54

                        Row {
                            id: killRow
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 12

                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "Kill on exit"
                                color: Music.killOnExit ? root.textSecondaryColor : root.textMutedColor
                                font.pixelSize: 22
                                Behavior on color { ColorAnimation { duration: 120 } }
                            }

                            Rectangle {
                                id: killSwitch
                                anchors.verticalCenter: parent.verticalCenter
                                width: 64
                                height: 36
                                radius: 4
                                color: Music.killOnExit ? root.accentColor : root.borderColor
                                Behavior on color { ColorAnimation { duration: 140 } }

                                Rectangle {
                                    width: 28
                                    height: 28
                                    radius: 4
                                    y: 4
                                    x: Music.killOnExit ? parent.width - width - 4 : 4
                                    color: root.knobColor
                                    Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                                }
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: Music.killOnExit = !Music.killOnExit
                        }
                    }
                }

                // Shuffle button styled like a track/library row
                Rectangle {
                    id: libraryShuffleBtn
                    width: parent.width
                    height: 92
                    radius: 4
                    color: libShuffleMouse.pressed ? root.surfaceAltColor : root.surfaceColor
                    border.color: Music.shuffleEnabled ? root.borderHighlightColor : root.borderColor
                    border.width: 1
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Behavior on border.color { ColorAnimation { duration: 120 } }

                    Rectangle {
                        x: 16
                        anchors.verticalCenter: parent.verticalCenter
                        width: 60
                        height: 60
                        radius: 4
                        color: root.surfaceAltColor
                        border.color: Music.shuffleEnabled ? root.accentColor : root.borderStrongColor
                        border.width: 1

                        Image {
                            mipmap: true
                            anchors.centerIn: parent
                            width: 36
                            height: 36
                            source: root.iconUrl(Music.shuffleEnabled ? "shuffle-active-" + Music.accentName + ".svg" : "shuffle.svg")
                            sourceSize.width: Math.max(1, Math.round(36 * root.assetScale))
                            sourceSize.height: Math.max(1, Math.round(36 * root.assetScale))
                            smooth: true
                        }
                    }

                    Column {
                        anchors.left: parent.left
                        anchors.leftMargin: 90
                        anchors.right: parent.right
                        anchors.rightMargin: 74
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5

                        Text {
                            width: parent.width
                            text: "Shuffle"
                            color: root.textPrimaryColor
                            font.pixelSize: 27
                            elide: Text.ElideRight
                        }
                        Text {
                            width: parent.width
                            text: Music.shuffleEnabled ? "On - random playback" : "Off - play in order"
                            color: Music.shuffleEnabled ? root.accentColor : root.textMutedColor
                            font.pixelSize: 21
                            elide: Text.ElideRight
                        }
                    }

                    Text {
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: Music.shuffleEnabled ? "ON" : "OFF"
                        color: Music.shuffleEnabled ? root.accentColor : root.textMutedColor
                        font.pixelSize: 22
                    }

                    MouseArea {
                        id: libShuffleMouse
                        anchors.fill: parent
                        onClicked: Music.toggleShuffle()
                    }
                }

                // Folder/track list
                Item {
                    width: parent.width
                    height: parent.height - y
                    clip: true

                    Item {
                        id: trackWrap
                        anchors.fill: parent
                        clip: true

                        transform: Scale {
                            origin.x: trackWrap.width / 2
                            origin.y: (trackList.contentY + trackList.height > trackList.contentHeight + 0.5) ? trackWrap.height : 0
                            xScale: 1.0
                            yScale: 1.0 + Math.min(0.06, Math.abs(trackList.verticalOvershoot) / Math.max(1, trackList.height) * 0.30)
                        }

                        ListView {
                            id: trackList
                            anchors.fill: parent
                            clip: true
                            boundsBehavior: Flickable.DragAndOvershootBounds
                            spacing: 12
                            model: Music.folderItems

                        delegate: Rectangle {
                            id: itemRow
                            width: trackList.width
                            height: 92
                            radius: 4
                            color: (modelData.type === "track" && modelData.path === Music.currentPath)
                                   ? root.surfaceSelectedColor : (itemMouse.pressed ? root.surfaceAltColor : root.surfaceColor)
                            border.color: (modelData.type === "track" && modelData.path === Music.currentPath)
                                          ? root.borderHighlightColor : root.borderColor
                            border.width: 1
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Behavior on border.color { ColorAnimation { duration: 120 } }

                            Rectangle {
                                x: 16
                                anchors.verticalCenter: parent.verticalCenter
                                width: 60
                                height: 60
                                radius: 4
                                color: root.surfaceAltColor
                                border.color: root.borderStrongColor
                                border.width: 1
                                clip: true

                                Image {
                                    mipmap: true
                                    id: itemArt
                                    anchors.fill: parent
                                    source: modelData.artUrl ? modelData.artUrl : ""
                                    sourceSize.width: Math.max(1, Math.round(60 * root.assetScale))
                                    sourceSize.height: Math.max(1, Math.round(60 * root.assetScale))
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    cache: true
                                    opacity: (modelData.artUrl && status === Image.Ready) ? 1 : 0
                                    Behavior on opacity { NumberAnimation { duration: 180 } }
                                }

                                Text {
                                    anchors.centerIn: parent
                                    visible: !(modelData.artUrl && itemArt.status === Image.Ready)
                                    text: modelData.type === "folder" ? "\u25b8" : "\u266a"
                                    color: modelData.type === "folder" ? root.accentColor : root.accentColor
                                    font.pixelSize: 34
                                }
                            }

                            Column {
                                anchors.left: parent.left
                                anchors.leftMargin: 90
                                anchors.right: parent.right
                                anchors.rightMargin: 44
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: 5

                                Text {
                                    width: parent.width
                                    text: modelData.title
                                    color: root.textPrimaryColor
                                    font.pixelSize: 27
                                    elide: Text.ElideRight
                                }
                                Text {
                                    width: parent.width
                                    text: modelData.type === "folder" ? modelData.subtitle : modelData.artist
                                    color: modelData.path === Music.currentPath && modelData.type === "track"
                                           ? root.accentColor : root.textMutedColor
                                    font.pixelSize: 21
                                    elide: Text.ElideRight
                                }
                            }

                            Text {
                                anchors.right: parent.right
                                anchors.rightMargin: 16
                                anchors.verticalCenter: parent.verticalCenter
                                visible: modelData.type === "folder" || modelData.path === Music.currentPath
                                text: modelData.type === "folder"
                                      ? "\u203a"
                                      : (Music.playing ? "\u25b6" : "\u2161")
                                color: modelData.type === "folder" ? root.textMutedColor : root.textSecondaryColor
                                font.pixelSize: 26
                            }

                            MouseArea {
                                id: itemMouse
                                anchors.fill: parent
                                onClicked: {
                                    if (modelData.type === "folder") {
                                        root.openFolderForward(modelData.path)
                                    } else {
                                        Music.playTrack(modelData.path)
                                    }
                                }
                            }
                        }
                    }
                    }

                    Text {
                        anchors.centerIn: parent
                        width: parent.width - 80
                        visible: Music.folderItems.length === 0
                        horizontalAlignment: Text.AlignHCenter
                        text: "No music found\nCopy audio files to /root/Music or a Music folder on the SD card"
                        color: root.textMutedColor
                        font.pixelSize: 24
                        lineHeight: 1.3
                    }
                }
            }
        }


        // Global forward context-menu transition: new folder card slides in from
        // the right while the previous folder snapshot fades out.
        VixenContextTransition {
            id: contextTransition
            snapshotTarget: libraryView
        }
    }

}
