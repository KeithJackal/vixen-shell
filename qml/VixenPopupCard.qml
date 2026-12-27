// SPDX-License-Identifier: MIT
import QtQuick
import "VixenMotion.js" as VixenMotion

/*
 * Global overlay popup/card container. Applies the shared Vixen scale+fade
 * enter/exit animation while leaving all normal Rectangle properties,
 * anchors/layout and child content untouched. Set `shown` instead of
 * `visible` on the popup card; the card keeps itself visible through the
 * exit animation and hides after it completes.
 */
Rectangle {
    id: root
    property bool shown: false
    transformOrigin: Item.Center
    opacity: 0
    scale: VixenMotion.overlayCloseScale
    visible: opacity > 0.001

    onShownChanged: {
        if (shown) {
            closeAnim.stop()
            opacity = 0
            scale = VixenMotion.overlayOpenScale
            openAnim.restart()
        } else if (visible) {
            openAnim.stop()
            closeAnim.restart()
        } else {
            openAnim.stop()
            closeAnim.stop()
            opacity = 0
            scale = VixenMotion.overlayCloseScale
        }
    }

    Component.onCompleted: {
        if (shown) {
            opacity = 1
            scale = 1
        } else {
            opacity = 0
            scale = VixenMotion.overlayCloseScale
        }
    }

    ParallelAnimation {
        id: openAnim
        NumberAnimation {
            target: root
            property: "opacity"
            to: 1
            duration: VixenMotion.overlayOpenDuration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "scale"
            to: 1
            duration: VixenMotion.overlayOpenDuration
            easing.type: Easing.OutCubic
        }
    }

    ParallelAnimation {
        id: closeAnim
        NumberAnimation {
            target: root
            property: "opacity"
            to: 0
            duration: VixenMotion.overlayCloseDuration
            easing.type: Easing.InCubic
        }
        NumberAnimation {
            target: root
            property: "scale"
            to: VixenMotion.overlayCloseScale
            duration: VixenMotion.overlayCloseDuration
            easing.type: Easing.InCubic
        }
    }
}
