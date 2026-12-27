// SPDX-License-Identifier: MIT
import QtQuick
import "VixenMotion.js" as VixenMotion

/*
 * Full-window/backdrop overlay root. Fades the dim layer in and out using the
 * shared Vixen overlay rule and stays visible until the close fade finishes.
 * Popup cards inside use VixenPopupCard for the matching scale+fade motion.
 */
Rectangle {
    id: root
    property bool shown: false
    anchors.fill: parent
    opacity: shown ? 1 : 0
    visible: opacity > 0.001
    enabled: shown
    Behavior on opacity {
        NumberAnimation {
            duration: root.shown ? VixenMotion.overlayOpenDuration
                                : VixenMotion.overlayCloseDuration
            easing.type: root.shown ? Easing.OutCubic : Easing.InCubic
        }
    }
}
