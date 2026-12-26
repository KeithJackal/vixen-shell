// SPDX-License-Identifier: MIT
import QtQuick
import "VixenMotion.js" as VixenMotion

/*
 * Shared forward context-menu transition overlay.
 * Apps pass snapshotTarget (their page/content item) and call
 * beginForward(function() { ...perform navigation... }). The old page is
 * captured, the new page immediately slides in from the right by binding a
 * Translate.x to pageOffset, and the old snapshot fades out simultaneously.
 */
Item {
    id: root
    anchors.fill: parent
    z: 500
    visible: true

    property Item snapshotTarget: null
    property real pageOffset: 0
    property bool running: false
    property var grabResult: null
    property var pendingAction: null

    function beginForward(action) {
        if (root.running || forwardAnim.running || root.pendingAction)
            return
        oldPage.visible = false
        oldPage.opacity = 0
        root.pageOffset = 0
        if (!snapshotTarget) {
            action()
            return
        }
        snapshotTarget.grabToImage(function(result) {
            if (!result) {
                action()
                return
            }
            root.grabResult = result
            root.pendingAction = action
            oldPage.source = result.url
            oldPage.opacity = 0
            oldPage.visible = true
            if (oldPage.status === Image.Ready)
                Qt.callLater(root.finishForwardCapture)
        })
    }

    function finishForwardCapture() {
        if (!root.pendingAction || root.running)
            return
        const action = root.pendingAction
        root.pendingAction = null
        oldPage.opacity = 1
        root.running = true
        action()
        root.pageOffset = root.width
        forwardAnim.restart()
    }

    Image {
        id: oldPage
        anchors.fill: parent
        visible: false
        fillMode: Image.Stretch
        smooth: true
        cache: false
        asynchronous: false
        opacity: 1
        onStatusChanged: {
            if (root.pendingAction && status === Image.Ready) {
                Qt.callLater(root.finishForwardCapture)
            } else if (root.pendingAction && status === Image.Error) {
                const action = root.pendingAction
                root.pendingAction = null
                oldPage.visible = false
                action()
            }
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: root.running
    }

    ParallelAnimation {
        id: forwardAnim
        NumberAnimation {
            target: root
            property: "pageOffset"
            from: root.width
            to: 0
            duration: VixenMotion.contextForwardDuration
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: oldPage
            property: "opacity"
            from: 1
            to: VixenMotion.contextPreviousFadeOpacity
            duration: VixenMotion.contextPreviousFadeDuration
            easing.type: Easing.OutCubic
        }
        onFinished: {
            root.running = false
            oldPage.visible = false
            oldPage.source = ""
            root.pageOffset = 0
            root.grabResult = null
        }
    }
}
