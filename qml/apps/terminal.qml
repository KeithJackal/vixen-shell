// SPDX-License-Identifier: MIT
/*
 * Terminal app UI (org.vixen.App.terminal).
 *
 * The Wayland Virtual Keyboard is kept focused at all times and the terminal
 * view is padded to sit directly above the keyboard. The PTY runs a full
 * VT100/xterm-256color emulator rendered as a cell grid (primary + alternate
 * screen, colors, attributes, scrollback), so curses/full-screen apps such as
 * vi, top and less work properly. Extra touch keys cover Esc/arrows/Tab/Ctrl+C
 * and Clear.
 */
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import VixenTerminal 1.0
import "../qml"

Window {
    id: root
    width: 720
    height: 1214
    visible: true
    color: root.backgroundColor

    // Shared aspect-aware viewport: uniform scale, no content stretch.
    // Override "block" to prevent horizontal content spanning near 1:1.
    property string vixenHorizontalSpan: "allow"
    property bool uiReady: false
    VixenViewport {
        id: vp
        windowWidth: 720
        windowHeight: 1214
        baseWidth: 720
        baseHeight: 1214
        statusBarHeight: 66
        horizontalSpan: root.vixenHorizontalSpan
        transitionsEnabled: root.uiReady
    }
    readonly property real uiScale: vp.scale
    readonly property real logicalWidth: vp.logicalWidth
    readonly property real logicalHeight: vp.logicalHeight
    function syncViewportSize() {
        if (vp.windowWidth !== root.width)
            vp.windowWidth = root.width
        if (vp.windowHeight !== root.height)
            vp.windowHeight = root.height
    }
    onWidthChanged: root.syncViewportSize()
    onHeightChanged: root.syncViewportSize()

    // Reserved bottom space for the compositor's Qt Virtual Keyboard (~461 px
    // tall) plus a small visual gap above it.
    readonly property int keyboardPad: 474

    readonly property bool isLight: Terminal.isLight
    property color accentColor: Terminal.accentColor
    property color backgroundColor: Terminal.backgroundColor
    property color surfaceColor: Terminal.surfaceColor
    property color surfaceAltColor: Terminal.surfaceAltColor
    property color surfaceSelectedColor: Terminal.surfaceSelectedColor
    property color surfaceOffColor: Terminal.surfaceOffColor
    property color surfaceLowColor: Terminal.surfaceLowColor
    property color borderColor: Terminal.borderColor
    property color borderStrongColor: Terminal.borderStrongColor
    property color borderHighlightColor: Terminal.borderHighlightColor
    property color textPrimaryColor: Terminal.textPrimaryColor
    property color textSecondaryColor: Terminal.textSecondaryColor
    property color textMutedColor: Terminal.textMutedColor
    property color textFaintColor: Terminal.textFaintColor
    property color knobColor: Terminal.knobColor

    // In light mode keep the terminal viewport a dark/black cutout so
    // command-line output and light-on-dark CLI conventions stay readable.
    property color terminalBackgroundColor: root.isLight ? "#05080b" : root.surfaceColor
    property color terminalTextColor: root.isLight ? "#f1f5f9" : root.textPrimaryColor
    property color terminalMutedColor: root.isLight ? "#9aa7b4" : root.textMutedColor

    Behavior on terminalBackgroundColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
    Behavior on terminalTextColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
    Behavior on terminalMutedColor { ColorAnimation { duration: 280; easing.type: Easing.InOutCubic } }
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

    component TermButton: Rectangle {
        id: btn
        property string label: ""
        property int fontSize: 18
        signal clicked()
        width: 76
        height: 50
        radius: 4
        color: btnMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
        border.color: btnMouse.pressed ? root.accentColor : root.borderColor
        border.width: 1
        scale: btnMouse.pressed ? 0.96 : 1.0
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on border.color { ColorAnimation { duration: 110 } }

        Text {
            anchors.centerIn: parent
            text: btn.label
            color: root.textPrimaryColor
            font.pixelSize: btn.fontSize
        }
        MouseArea {
            id: btnMouse
            anchors.fill: parent
            onClicked: btn.clicked()
        }
    }

    function sendSpecial(key) {
        keyInput.resetBuffer()
        Terminal.sendKey(key)
    }

    function sendControl(text) {
        keyInput.resetBuffer()
        Terminal.sendRaw(text)
    }

    Connections {
        target: Terminal
        function onRunningChanged() {
            if (!Terminal.running)
                keyInput.resetBuffer()
        }
    }

    // Hidden key sink. Always focused so the Virtual Keyboard stays visible;
    // diffs in its text are forwarded live to the PTY (characters/backspace).
    Component.onCompleted: {
        root.syncViewportSize()
        Qt.callLater(function() { root.uiReady = true })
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
        Item {
            id: keySink
            width: 1
            height: 1
            visible: true

            TextInput {
                id: keyInput
                anchors.fill: parent
                opacity: 0
                color: "transparent"
                selectionColor: "transparent"
                selectedTextColor: "transparent"
                cursorVisible: false
                focus: true
                inputMethodHints: Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase | Qt.ImhNoSuggestions
                property string lastText: ""

                function resetBuffer() {
                    text = ""
                    lastText = ""
                }

                onTextEdited: {
                    var now = text
                    if (now.length > lastText.length && now.startsWith(lastText)) {
                        Terminal.sendRaw(now.substring(lastText.length))
                    } else if (now.length < lastText.length) {
                        var removed = lastText.length - now.length
                        for (var i = 0; i < removed; ++i)
                            Terminal.sendRaw("\u007f")
                    } else if (now !== lastText) {
                        Terminal.sendRaw(now)
                    }
                    lastText = now
                    // Keep the buffer bounded while preserving diff tracking.
                    if (now.length > 64) {
                        text = ""
                        lastText = ""
                    }
                }
                onAccepted: {
                    Terminal.sendRaw("\r")
                    resetBuffer()
                }
            }
        }

        // Re-assert focus if the virtual keyboard is dismissed; keyboard is always
        // meant to be available in Terminal.
        Timer {
            interval: 300
            repeat: true
            running: Terminal.running
            onTriggered: {
                if (!keyInput.activeFocus)
                    keyInput.forceActiveFocus()
            }
        }

        Component.onCompleted: keyInput.forceActiveFocus()

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.topMargin: 24
            anchors.bottom: parent.bottom
            anchors.bottomMargin: root.keyboardPad
            spacing: 10

            // Header
            Item {
                width: parent.width
                height: 58

                Column {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 0

                    Text {
                        text: "Terminal"
                        color: root.textPrimaryColor
                        font.pixelSize: 32
                    }
                    Text {
                        text: Terminal.running ? ("bash · xterm-256color · /root" +
                                                  (terminalView.scrollOffset > 0
                                                   ? " · scrollback " + terminalView.scrollOffset + "/" + terminalView.maxScrollOffset
                                                   : ""))
                                               : "Session ended"
                        color: Terminal.running ? root.textMutedColor : root.accentColor
                        font.pixelSize: 16
                    }
                }
            }

            // Touch key row for TUI navigation and control keys
            Row {
                id: keyRow
                width: parent.width
                height: 50
                spacing: 6
                readonly property real btnW: (width - spacing * 7) / 8

                TermButton {
                    label: "Esc"; fontSize: 17; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("escape")
                }
                TermButton {
                    label: "←"; fontSize: 22; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("left")
                }
                TermButton {
                    label: "↑"; fontSize: 22; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("up")
                }
                TermButton {
                    label: "↓"; fontSize: 22; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("down")
                }
                TermButton {
                    label: "→"; fontSize: 22; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("right")
                }
                TermButton {
                    label: "Tab"; fontSize: 17; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendSpecial("tab")
                }
                TermButton {
                    label: "Ctrl+C"; fontSize: 15; width: keyRow.btnW; height: keyRow.height
                    onClicked: root.sendControl("\u0003")
                }
                TermButton {
                    label: "Clear"; fontSize: 15; width: keyRow.btnW; height: keyRow.height
                    onClicked: {
                        keyInput.resetBuffer()
                        terminalView.resetScroll()
                        Terminal.clearOutput()
                    }
                }
            }

            // Full-screen emulator viewport fills the space above the keyboard
            Rectangle {
                width: parent.width
                height: parent.height - y
                radius: 4
                color: root.terminalBackgroundColor
                border.color: keyInput.activeFocus ? root.accentColor : root.borderColor
                border.width: keyInput.activeFocus ? 2 : 1
                clip: true
                Behavior on border.color { ColorAnimation { duration: 140 } }

                TerminalView {
                    id: terminalView
                    anchors.fill: parent
                    anchors.margins: 12
                    backend: Terminal
                    backgroundColor: root.terminalBackgroundColor
                    foregroundColor: root.terminalTextColor
                    accentColor: root.accentColor
                }

                Text {
                    anchors.centerIn: parent
                    visible: Terminal.output.length === 0
                    text: Terminal.running ? "Terminal ready" : "No output"
                    color: root.terminalMutedColor
                    font.pixelSize: 22
                }

                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    property real lastY: 0

                    onPressed: (mouse) => {
                        lastY = mouse.y
                        keyInput.forceActiveFocus()
                    }
                    onPositionChanged: (mouse) => {
                        if (!pressed)
                            return
                        var dy = mouse.y - lastY
                        lastY = mouse.y
                        terminalView.scrollByPixels(dy)
                    }
                    onWheel: (wheel) => {
                        terminalView.scrollByPixels(wheel.angleDelta.y / 120 * 90)
                    }
                    onClicked: keyInput.forceActiveFocus()
                }
            }
        }
    }
}
