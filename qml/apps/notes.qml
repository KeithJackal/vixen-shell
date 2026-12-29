// SPDX-License-Identifier: MIT
/*
 * Notes app UI — single persistent note.
 *
 * Follows the shared Vixen palette/accent live and saves every edit to
 * /root/.config/Vixen/notes.txt via NotesBackend.
 */
import QtQuick
import QtQuick.Window
import QtQuick.Controls
import "../qml"

Window {
    id: root
    width: Screen.width
    height: Screen.height
    visible: true
    color: root.backgroundColor

    // Shared aspect-aware viewport: uniform scale, no content stretch.
    // Override "block" to prevent horizontal content spanning near 1:1.
    property string vixenHorizontalSpan: "allow"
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

    property color accentColor: Notes.accentColor
    readonly property bool isLight: Notes.isLight
    property color backgroundColor: Notes.backgroundColor
    property color surfaceColor: Notes.surfaceColor
    property color surfaceAltColor: Notes.surfaceAltColor
    property color surfaceSelectedColor: Notes.surfaceSelectedColor
    property color surfaceOffColor: Notes.surfaceOffColor
    property color surfaceLowColor: Notes.surfaceLowColor
    property color borderColor: Notes.borderColor
    property color borderStrongColor: Notes.borderStrongColor
    property color borderHighlightColor: Notes.borderHighlightColor
    property color textPrimaryColor: Notes.textPrimaryColor
    property color textSecondaryColor: Notes.textSecondaryColor
    property color textMutedColor: Notes.textMutedColor
    property color textFaintColor: Notes.textFaintColor
    property color knobColor: Notes.knobColor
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

    property bool loading: true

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
        Column {
            anchors.fill: parent
            anchors.margins: 24
            spacing: 14

            Text {
                id: title
                text: "Notes"
                color: root.textPrimaryColor
                font.pixelSize: 36
            }

            Rectangle {
                width: parent.width
                height: parent.height - title.implicitHeight - 14
                radius: 4
                color: root.surfaceColor
                border.color: root.borderColor
                border.width: 1

                Text {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.leftMargin: 16
                    anchors.topMargin: 16
                    text: "Write a note..."
                    color: root.textMutedColor
                    font.pixelSize: 26
                    visible: editor.text.length === 0
                    enabled: false
                }

                TextArea {
                    id: editor
                    anchors.fill: parent
                    anchors.margins: 16
                    padding: 0
                    color: root.textPrimaryColor
                    selectionColor: root.accentColor
                    selectedTextColor: root.knobColor
                    font.pixelSize: 26
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    background: null
                    onTextChanged: {
                        if (!root.loading)
                            Notes.saveText(text)
                    }
                }
            }
        }
    }

    Component.onCompleted: {
        editor.text = Notes.initialText
        editor.cursorPosition = editor.length
        loading = false
    }
}
