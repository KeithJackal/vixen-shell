// SPDX-License-Identifier: MIT
import QtQuick
import "VixenMotion.js" as VixenMotion

/*
 * VixenHeaderFilter — system standard for header-based filter/sort menus.
 *
 * Renders a large section header with a right-aligned filter trigger. Tapping
 * the trigger expands the header downwards in place: the filter options sit
 * directly inside the expanded header (no card/panel background) and the
 * accent divider moves down to the bottom of the expanded header. Tapping an
 * option emits `optionSelected(key)` and collapses the menu; callers can
 * collapse it programmatically with `close()` (e.g. on navigation, outside
 * tap backdrop, or opening another overlay).
 *
 * Properties:
 *   title              Header title text (e.g. "Apps").
 *   options            Array of `{ key, label }` objects (strings are accepted
 *                      and used as both key and label).
 *   currentKey         Key of the currently selected filter option.
 *   prefix             Text shown before the current option label
 *                      (default `"Sort · "`; use `""` for a plain filter).
 *   expanded           Whether the options are expanded (toggle via `toggle()`,
 *                      `open()`, `close()`).
 *   accentColor / textPrimaryColor / textSecondaryColor
 *                      Theme colours supplied by the host screen/app.
 *   chevronSource      Theme-accented chevron icon URL for the filter trigger.
 *
 * Host integration: place the component in the header layer (above any
 * outside-tap backdrop) and anchor the scrolling content below its `bottom`.
 * While `expanded` is true, provide an outside-tap backdrop below the header
 * that calls `close()`.
 */
Item {
    id: root

    property string title: ""
    property var options: []
    property string currentKey: ""
    property string prefix: "Sort · "
    property bool expanded: false
    property color accentColor: "#e05a5a"
    property color textPrimaryColor: "#ffffff"
    property color textSecondaryColor: "#cccccc"
    property string chevronSource: ""
    property int titlePixelSize: 44
    property int filterPixelSize: 25
    property int optionPixelSize: 25
    property real titleRowHeight: 78
    property real optionHeight: 66
    property real dividerHeight: 2
    readonly property real menuPanelHeight: options && options.length > 0
                                            ? options.length * optionHeight + 4 : 0
    readonly property string currentLabel: labelForKey(currentKey)

    signal optionSelected(string key)

    function optionKey(option) {
        return (option && typeof option === "object") ? String(option.key) : String(option)
    }

    function optionLabel(option) {
        return (option && typeof option === "object") ? String(option.label) : String(option)
    }

    function labelForKey(key) {
        for (var i = 0; i < options.length; ++i) {
            if (optionKey(options[i]) === String(key))
                return optionLabel(options[i])
        }
        return String(key)
    }

    function toggle() {
        expanded = !expanded
    }

    function open() {
        expanded = true
    }

    function close() {
        expanded = false
    }

    function choose(key) {
        expanded = false
        root.optionSelected(String(key))
    }

    height: titleRowHeight + (expanded ? menuPanelHeight : 0)
    clip: true
    implicitHeight: height

    Behavior on height {
        NumberAnimation {
            duration: root.expanded ? VixenMotion.overlayOpenDuration
                                    : VixenMotion.overlayCloseDuration
            easing.type: Easing.OutCubic
        }
    }

    Item {
        id: titleRow
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.titleRowHeight

        Text {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: root.title
            color: root.textPrimaryColor
            font.pixelSize: root.titlePixelSize
            font.weight: Font.Light
        }

        Item {
            id: filterTrigger
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: filterTriggerRow.width + 32
            height: 64

            Row {
                id: filterTriggerRow
                anchors.centerIn: parent
                spacing: 12

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.prefix + root.currentLabel
                    color: root.textSecondaryColor
                    font.pixelSize: root.filterPixelSize
                }

                Image {
                    anchors.verticalCenter: parent.verticalCenter
                    width: 18
                    height: 26
                    source: root.chevronSource
                    sourceSize.width: 18
                    sourceSize.height: 26
                    fillMode: Image.PreserveAspectFit
                    smooth: true
                    visible: root.chevronSource !== ""
                    rotation: root.expanded ? 90 : -90
                    Behavior on rotation {
                        NumberAnimation {
                            duration: root.expanded ? VixenMotion.overlayOpenDuration
                                                    : VixenMotion.overlayCloseDuration
                            easing.type: Easing.OutCubic
                        }
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: root.toggle()
            }
        }
    }

    // Options expand downwards inside the header; the accent divider extends
    // down with the header. No card or panel background is drawn.
    Item {
        id: dropdownPanel
        anchors.top: titleRow.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.menuPanelHeight
        opacity: root.expanded ? 1 : 0
        visible: opacity > 0.001
        Behavior on opacity {
            NumberAnimation {
                duration: root.expanded ? VixenMotion.overlayOpenDuration
                                        : VixenMotion.overlayCloseDuration
                easing.type: Easing.OutCubic
            }
        }

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            spacing: 0

            Repeater {
                model: root.options

                delegate: Item {
                    id: optionRow
                    readonly property string keyValue: root.optionKey(modelData)
                    readonly property string labelValue: root.optionLabel(modelData)
                    property bool selected: root.currentKey === keyValue
                    width: parent.width
                    height: root.optionHeight
                    opacity: optionMouse.pressed ? 0.6 : 1.0
                    Behavior on opacity { NumberAnimation { duration: 90 } }

                    Rectangle {
                        visible: optionRow.selected
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        width: 4
                        height: 32
                        radius: 2
                        color: root.accentColor
                    }

                    Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 20
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        text: optionRow.labelValue
                        color: optionRow.selected ? root.accentColor : root.textSecondaryColor
                        font.pixelSize: root.optionPixelSize
                        font.weight: optionRow.selected ? Font.Medium : Font.Normal
                        elide: Text.ElideRight
                    }

                    MouseArea {
                        id: optionMouse
                        anchors.fill: parent
                        onClicked: root.choose(optionRow.keyValue)
                    }
                }
            }
        }
    }

    // Accent divider sits at the bottom of the header and extends downward
    // as the context options open.
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        height: root.dividerHeight
        radius: root.dividerHeight / 2
        color: root.accentColor
    }
}
