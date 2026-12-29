// SPDX-License-Identifier: MIT
/*
 * Files app UI (org.vixen.App.files) — practical touch file manager.
 *
 *  - storage root (internal storage + SD card), clickable breadcrumbs
 *  - list/grid toggle, sort dialog (name/date/size + ascending)
 *  - current-folder search field (Virtual Keyboard via Wayland text-input)
 *  - multi-select via long press or Select, bottom action bar
 *  - new folder, rename, delete confirmation, copy/move clipboard + paste
 *  - read-only text/image previews, transient notice toast
 *  - back gesture handled by FilesBackend: dismiss dialog -> exit selection
 *    -> clear search -> preview to folder -> parent folder -> root exits Home.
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

    property color accentColor: Files.accentColor
    readonly property bool isLight: Files.isLight
    property color backgroundColor: Files.backgroundColor
    property color surfaceColor: Files.surfaceColor
    property color surfaceAltColor: Files.surfaceAltColor
    property color surfaceSelectedColor: Files.surfaceSelectedColor
    property color surfaceOffColor: Files.surfaceOffColor
    property color surfaceLowColor: Files.surfaceLowColor
    property color borderColor: Files.borderColor
    property color borderStrongColor: Files.borderStrongColor
    property color borderHighlightColor: Files.borderHighlightColor
    property color textPrimaryColor: Files.textPrimaryColor
    property color textSecondaryColor: Files.textSecondaryColor
    property color textMutedColor: Files.textMutedColor
    property color textFaintColor: Files.textFaintColor
    property color knobColor: Files.knobColor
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

    property string dialogMode: ""
    property bool searchOpen: false
    property bool isPreview: Files.view === "image" || Files.view === "text"

    function kindGlyph(kind) {
        if (kind === "folder")
            return "\u25b8"
        if (kind === "image")
            return "\u25a3"
        if (kind === "text")
            return "\u2261"
        if (kind === "audio")
            return "\u266a"
        return "\u2022"
    }

    function handleItemClick(path, kind) {
        if (Files.selectionActive) {
            Files.toggleSelection(path)
        } else if (kind === "folder" || kind === "image" || kind === "text" ||
                   Files.view === "root") {
            contextTransition.beginForward(function() {
                Files.openItem(path)
            })
        } else {
            Files.openItem(path)
        }
    }

    function handleItemLongPress(path) {
        if (!Files.selectionActive) {
            Files.startSelection()
            Files.toggleSelection(path)
        } else {
            Files.toggleSelection(path)
        }
    }

    function toggleSearch() {
        if (root.searchOpen) {
            root.searchOpen = false
            searchField.focus = false
            Files.setSearchQuery("")
        } else {
            root.searchOpen = true
            searchFocusTimer.restart()
        }
    }

    function openNewFolderDialog() {
        if (Files.view !== "folder")
            return
        Files.clearNotice()
        nameField.text = ""
        root.dialogMode = "newFolder"
        Files.setModalOpen(true)
        nameFocusTimer.restart()
    }

    function openRenameDialog() {
        if (Files.selectedCount !== 1)
            return
        Files.clearNotice()
        nameField.text = Files.selectedName
        root.dialogMode = "rename"
        Files.setModalOpen(true)
        nameFocusTimer.restart()
    }

    function openDeleteDialog() {
        if (Files.selectedCount < 1)
            return
        Files.clearNotice()
        root.dialogMode = "delete"
        Files.setModalOpen(true)
    }

    function openSortDialog() {
        Files.clearNotice()
        root.dialogMode = "sort"
        Files.setModalOpen(true)
    }

    function closeDialog() {
        nameField.focus = false
        if (Files.modalOpen)
            Files.setModalOpen(false)
        root.dialogMode = ""
    }

    function submitNameDialog() {
        if (root.dialogMode === "newFolder") {
            if (Files.createFolder(nameField.text)) {
                root.closeDialog()
                root.searchOpen = false
            }
        } else if (root.dialogMode === "rename") {
            if (Files.renameSelection(nameField.text))
                root.closeDialog()
        }
    }

    function sortLabel() {
        if (Files.sortMode === "date")
            return "Date"
        if (Files.sortMode === "size")
            return "Size"
        return "Name"
    }

    component UiButton: Rectangle {
        id: btn
        property string label: ""
        property bool active: false
        property bool danger: false
        property int fontSize: 20
        signal clicked()
        width: labelText.implicitWidth + 28
        height: 48
        radius: 4
        color: !btn.enabled ? root.surfaceLowColor
               : (btn.danger ? (btnMouse.pressed ? "#4a2028" : "#321a20")
                             : (btn.active ? root.surfaceSelectedColor : (btnMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor)))
        border.color: btn.active ? root.accentColor : (btn.danger ? "#8a3a46" : root.borderColor)
        border.width: btn.active ? 2 : 1
        opacity: btn.enabled ? 1 : 0.42
        scale: (btnMouse.pressed && btn.enabled) ? 0.96 : 1.0
        Behavior on scale { NumberAnimation { duration: 90 } }
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on border.color { ColorAnimation { duration: 110 } }

        Text {
            id: labelText
            anchors.centerIn: parent
            width: Math.min(implicitWidth, btn.width - 10)
            text: btn.label
            color: btn.danger ? "#ff9b9b" : (btn.active ? root.textPrimaryColor : root.textSecondaryColor)
            font.pixelSize: btn.fontSize
            elide: Text.ElideRight
            horizontalAlignment: Text.AlignHCenter
        }

        MouseArea {
            id: btnMouse
            anchors.fill: parent
            enabled: btn.enabled
            onClicked: btn.clicked()
        }
    }

    Timer {
        id: noticeTimer
        interval: 3200
        repeat: false
        onTriggered: Files.clearNotice()
    }

    Timer {
        id: nameFocusTimer
        interval: 70
        repeat: false
        onTriggered: {
            if (root.dialogMode === "newFolder" || root.dialogMode === "rename") {
                nameField.forceActiveFocus()
                nameField.selectAll()
            }
        }
    }

    Timer {
        id: searchFocusTimer
        interval: 70
        repeat: false
        onTriggered: if (root.searchOpen) searchField.forceActiveFocus()
    }

    Connections {
        target: Files
        function onNoticeChanged() {
            if (Files.notice !== "")
                noticeTimer.restart()
        }
        function onTransientDismissRequested() {
            root.closeDialog()
        }
        function onSearchChanged() {
            if (searchField.text !== Files.searchQuery) {
                searchField.text = Files.searchQuery
                if (Files.searchQuery === "") {
                    root.searchOpen = false
                    searchField.focus = false
                }
            }
        }
        function onViewChanged() {
            if (root.isPreview) {
                root.searchOpen = false
                breadcrumbFlick.contentX = 0
            } else {
                Qt.callLater(function() {
                    breadcrumbFlick.contentX = Math.max(0, breadcrumbFlick.contentWidth - breadcrumbFlick.width)
                })
            }
        }
    }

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
        Column {
            id: filesPage
            anchors.fill: parent
            anchors.margins: 24
            spacing: 10
            transform: Translate { x: contextTransition.pageOffset }

            // Title + path/refresh
            Item {
                width: parent.width
                height: 64

                Column {
                    anchors.left: parent.left
                    anchors.right: refreshBtn.left
                    anchors.rightMargin: 16
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2

                    Text {
                        width: parent.width
                        text: root.isPreview ? Files.previewTitle : Files.currentTitle
                        color: root.textPrimaryColor
                        font.pixelSize: 30
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        visible: root.isPreview || Files.view === "root"
                        text: root.isPreview ? Files.previewPath : "Internal storage and SD card"
                        color: root.textMutedColor
                        font.pixelSize: 17
                        elide: Text.ElideMiddle
                    }
                }

                UiButton {
                    id: refreshBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: 112
                    height: 48
                    label: "Refresh"
                    fontSize: 21
                    onClicked: Files.refresh()
                }
            }

            // Breadcrumbs (folder view)
            Item {
                width: parent.width
                height: 42
                visible: Files.view === "folder"

                Flickable {
                    id: breadcrumbFlick
                    anchors.fill: parent
                    clip: true
                    contentWidth: crumbRow.width
                    contentHeight: height
                    interactive: contentWidth > width
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: crumbRow
                        spacing: 8
                        height: parent.height

                        Repeater {
                            model: Files.breadcrumbs
                            delegate: Rectangle {
                                width: crumbLabel.implicitWidth + 24
                                height: 40
                                radius: 4
                                color: crumbMouse.pressed ? root.surfaceSelectedColor : root.surfaceColor
                                border.color: index === Files.breadcrumbs.length - 1 ? root.borderHighlightColor : root.borderColor
                                border.width: 1

                                Text {
                                    id: crumbLabel
                                    anchors.centerIn: parent
                                    text: modelData.name
                                    color: index === Files.breadcrumbs.length - 1 ? root.textPrimaryColor : root.accentColor
                                    font.pixelSize: 19
                                    elide: Text.ElideRight
                                    width: Math.min(implicitWidth, 190)
                                }
                                MouseArea {
                                    id: crumbMouse
                                    anchors.fill: parent
                                    onClicked: Files.openPath(modelData.path)
                                }
                            }
                        }
                    }
                }
            }

            // Search field
            Rectangle {
                width: parent.width
                height: 56
                radius: 4
                color: root.surfaceColor
                border.color: searchField.activeFocus ? root.borderHighlightColor : root.borderColor
                border.width: 1
                visible: !root.isPreview && (root.searchOpen || Files.searchQuery.length > 0)

                TextField {
                    id: searchField
                    anchors.fill: parent
                    anchors.leftMargin: 16
                    anchors.rightMargin: 54
                    verticalAlignment: TextInput.AlignVCenter
                    color: root.textPrimaryColor
                    font.pixelSize: 23
                    placeholderText: "Search this folder"
                    placeholderTextColor: root.textMutedColor
                    selectByMouse: true
                    background: null
                    onTextEdited: Files.setSearchQuery(text)
                    onAccepted: Files.setSearchQuery(text)
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: 6
                    anchors.verticalCenter: parent.verticalCenter
                    width: 44
                    height: 44
                    radius: 4
                    color: clearSearchMouse.pressed ? root.surfaceSelectedColor : "transparent"
                    Text {
                        anchors.centerIn: parent
                        text: "\u00d7"
                        color: root.accentColor
                        font.pixelSize: 28
                    }
                    MouseArea {
                        id: clearSearchMouse
                        anchors.fill: parent
                        onClicked: {
                            searchField.text = ""
                            Files.setSearchQuery("")
                            root.searchOpen = false
                            searchField.focus = false
                        }
                    }
                }
            }

            // Action toolbar
            Item {
                width: parent.width
                height: 52
                visible: !root.isPreview && !Files.selectionActive

                Row {
                    anchors.fill: parent
                    spacing: 8

                    UiButton {
                        height: 50
                        label: "Search"
                        active: root.searchOpen
                        onClicked: root.toggleSearch()
                    }
                    UiButton {
                        height: 50
                        label: Files.viewMode === "list" ? "Grid" : "List"
                        onClicked: Files.setViewMode(Files.viewMode === "list" ? "grid" : "list")
                    }
                    UiButton {
                        height: 50
                        label: "Sort: " + root.sortLabel()
                        onClicked: root.openSortDialog()
                    }
                    UiButton {
                        height: 50
                        label: "New folder"
                        enabled: Files.view === "folder"
                        onClicked: root.openNewFolderDialog()
                    }
                    UiButton {
                        height: 50
                        label: "Select"
                        enabled: Files.view === "folder"
                        onClicked: Files.startSelection()
                    }
                }
            }

            // Clipboard status/paste bar
            Rectangle {
                width: parent.width
                height: 56
                radius: 4
                color: root.surfaceColor
                border.color: root.borderHighlightColor
                border.width: 1
                visible: !root.isPreview && !Files.selectionActive && Files.clipboardCount > 0

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.right: clipboardButtons.left
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Clipboard: " + Files.clipboardCount +
                          (Files.clipboardMode === "move" ? " (move)" : " (copy)")
                    color: root.textSecondaryColor
                    font.pixelSize: 19
                    elide: Text.ElideRight
                }

                Row {
                    id: clipboardButtons
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8

                    UiButton {
                        width: 132
                        height: 44
                        fontSize: 18
                        label: "Paste here"
                        active: true
                        enabled: Files.view === "folder"
                        onClicked: Files.pasteHere()
                    }
                    UiButton {
                        width: 84
                        height: 44
                        fontSize: 18
                        label: "Cancel"
                        onClicked: Files.clearClipboard()
                    }
                }
            }

            // Content: listing/grid or previews
            Item {
                id: contentArea
                width: parent.width
                height: parent.height - y
                clip: true

                // List view
                Item {
                    id: listWrap
                    anchors.fill: parent
                    clip: true
                    visible: !root.isPreview && Files.viewMode === "list"

                    readonly property real bottomOverscroll: (itemList.contentHeight > itemList.height + 0.5)
                        ? Math.max(0, itemList.contentY + itemList.height - itemList.contentHeight)
                        : 0
                    readonly property real topOverscroll: Math.max(0, -itemList.contentY)
                    readonly property real stretchScale: 1.0
                        + Math.min(0.06, Math.max(bottomOverscroll, topOverscroll)
                                     / Math.max(1, itemList.height) * 0.30)

                    ListView {
                        id: itemList
                        anchors.fill: parent
                        cacheBuffer: 320
                        displayMarginBeginning: 320
                        displayMarginEnd: 320
                        Component.onCompleted: contentItem.transform = [listScale, listTranslate]
                        visible: true
                        clip: true
                        boundsBehavior: Flickable.DragAndOvershootBounds
                        rebound: Transition {
                            NumberAnimation {
                                properties: "x,y"
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }
                        spacing: 12
                        model: Files.items
                        footer: Item { width: itemList.width; height: Files.selectionActive ? 96 : 0 }

                    delegate: Rectangle {
                        id: itemRow
                        width: itemList.width
                        height: 92
                        radius: 4
                        property bool isSelected: {
                            var rev = Files.selectionRevision
                            return Files.isSelected(modelData.path)
                        }
                        property bool longPressHandled: false
                        color: isSelected ? root.surfaceSelectedColor : (itemMouse.pressed ? root.surfaceAltColor : root.surfaceColor)
                        border.color: isSelected ? root.accentColor : root.borderColor
                        border.width: isSelected ? 2 : 1
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on border.color { ColorAnimation { duration: 110 } }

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
                                id: thumbImage
                                anchors.fill: parent
                                source: modelData.kind === "image" && modelData.imageUrl ? modelData.imageUrl : ""
                                sourceSize.width: Math.max(1, Math.round(120 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(120 * root.assetScale))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                opacity: (source !== "" && status === Image.Ready) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !(modelData.kind === "image" && modelData.imageUrl
                                           && thumbImage.status === Image.Ready)
                                text: root.kindGlyph(modelData.kind)
                                color: modelData.kind === "folder" ? root.accentColor
                                       : (modelData.kind === "audio" ? root.accentColor : root.textSecondaryColor)
                                font.pixelSize: modelData.kind === "folder" ? 34 : 30
                            }
                        }

                        Column {
                            anchors.left: parent.left
                            anchors.leftMargin: 90
                            anchors.right: parent.right
                            anchors.rightMargin: Files.selectionActive ? 68 : 20
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 5

                            Text {
                                width: parent.width
                                text: modelData.name
                                color: root.textPrimaryColor
                                font.pixelSize: 26
                                elide: Text.ElideRight
                            }
                            Text {
                                width: parent.width
                                text: modelData.subtitle
                                color: root.textMutedColor
                                font.pixelSize: 20
                                elide: Text.ElideMiddle
                            }
                        }

                        Rectangle {
                            visible: Files.selectionActive
                            anchors.right: parent.right
                            anchors.rightMargin: 16
                            anchors.verticalCenter: parent.verticalCenter
                            width: 40
                            height: 40
                            radius: 20
                            color: itemRow.isSelected ? root.accentColor : "transparent"
                            border.color: itemRow.isSelected ? root.accentColor : root.textFaintColor
                            border.width: 2
                            Text {
                                anchors.centerIn: parent
                                visible: itemRow.isSelected
                                text: "\u2713"
                                color: "#ffffff"
                                font.pixelSize: 23
                                font.bold: true
                            }
                        }

                        MouseArea {
                            id: itemMouse
                            anchors.fill: parent
                            onPressed: itemRow.longPressHandled = false
                            onPressAndHold: {
                                itemRow.longPressHandled = true
                                root.handleItemLongPress(modelData.path)
                            }
                            onCanceled: itemRow.longPressHandled = false
                            onClicked: {
                                if (itemRow.longPressHandled) {
                                    itemRow.longPressHandled = false
                                    return
                                }
                                root.handleItemClick(modelData.path, modelData.kind)
                            }
                        }
                    }
                }
                    Item {
                        visible: false
                        transform: [
                            Scale {
                                id: listScale
                                origin.x: listWrap.width / 2
                                origin.y: (listWrap.bottomOverscroll > 0 && itemList.contentItem)
                                           ? itemList.contentItem.height : 0
                                xScale: 1.0
                                yScale: listWrap.stretchScale
                            },
                            Translate {
                                id: listTranslate
                                y: listWrap.bottomOverscroll > 0
                                   ? listWrap.bottomOverscroll
                                   : (listWrap.topOverscroll > 0 ? -listWrap.topOverscroll : 0)
                            }
                        ]
                    }
                }

                // Grid view
                Item {
                    id: gridWrap
                    anchors.fill: parent
                    clip: true
                    visible: !root.isPreview && Files.viewMode === "grid"

                    readonly property real bottomOverscroll: (itemGrid.contentHeight > itemGrid.height + 0.5)
                        ? Math.max(0, itemGrid.contentY + itemGrid.height - itemGrid.contentHeight)
                        : 0
                    readonly property real topOverscroll: Math.max(0, -itemGrid.contentY)
                    readonly property real stretchScale: 1.0
                        + Math.min(0.06, Math.max(bottomOverscroll, topOverscroll)
                                     / Math.max(1, itemGrid.height) * 0.30)

                    GridView {
                        id: itemGrid
                        anchors.fill: parent
                        cacheBuffer: 320
                        displayMarginBeginning: 320
                        displayMarginEnd: 320
                        Component.onCompleted: contentItem.transform = [gridScale, gridTranslate]
                        visible: true
                        clip: true
                        boundsBehavior: Flickable.DragAndOvershootBounds
                        rebound: Transition {
                            NumberAnimation {
                                properties: "x,y"
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                        }
                        property int gap: 12
                        property int columns: Math.max(3, Math.floor(width / 224))
                        cellWidth: width / columns
                        cellHeight: 202 + gap
                        model: Files.items
                        footer: Item { width: itemGrid.width; height: Files.selectionActive ? 96 : 0 }

                    delegate: Rectangle {
                        id: gridCell
                        width: itemGrid.cellWidth - itemGrid.gap
                        height: itemGrid.cellHeight - itemGrid.gap
                        radius: 4
                        property bool isSelected: {
                            var rev = Files.selectionRevision
                            return Files.isSelected(modelData.path)
                        }
                        property bool longPressHandled: false
                        color: isSelected ? root.surfaceSelectedColor : (gridMouse.pressed ? root.surfaceAltColor : root.surfaceColor)
                        border.color: isSelected ? root.accentColor : root.borderColor
                        border.width: isSelected ? 2 : 1
                        Behavior on color { ColorAnimation { duration: 110 } }
                        Behavior on border.color { ColorAnimation { duration: 110 } }

                        Rectangle {
                            id: gridThumb
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.top: parent.top
                            anchors.topMargin: 18
                            width: 120
                            height: 120
                            radius: 4
                            color: root.surfaceAltColor
                            border.color: root.borderStrongColor
                            border.width: 1
                            clip: true

                            Image {
                                mipmap: true
                                id: gridImage
                                anchors.fill: parent
                                source: modelData.kind === "image" && modelData.imageUrl ? modelData.imageUrl : ""
                                sourceSize.width: Math.max(1, Math.round(240 * root.assetScale))
                                sourceSize.height: Math.max(1, Math.round(240 * root.assetScale))
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                opacity: (source !== "" && status === Image.Ready) ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 160 } }
                            }

                            Text {
                                anchors.centerIn: parent
                                visible: !(modelData.kind === "image" && modelData.imageUrl
                                           && gridImage.status === Image.Ready)
                                text: root.kindGlyph(modelData.kind)
                                color: modelData.kind === "folder" ? root.accentColor
                                       : (modelData.kind === "audio" ? root.accentColor : root.textSecondaryColor)
                                font.pixelSize: modelData.kind === "folder" ? 56 : 48
                            }

                            Rectangle {
                                visible: Files.selectionActive
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.rightMargin: 6
                                anchors.topMargin: 6
                                width: 34
                                height: 34
                                radius: 17
                                color: gridCell.isSelected ? root.accentColor : root.surfaceColor
                                border.color: gridCell.isSelected ? root.accentColor : root.textFaintColor
                                border.width: 2
                                Text {
                                    anchors.centerIn: parent
                                    visible: gridCell.isSelected
                                    text: "\u2713"
                                    color: "#ffffff"
                                    font.pixelSize: 20
                                    font.bold: true
                                }
                            }
                        }

                        Text {
                            anchors.top: gridThumb.bottom
                            anchors.topMargin: 8
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: parent.width - 16
                            height: 48
                            text: modelData.name
                            color: root.textPrimaryColor
                            font.pixelSize: 19
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignTop
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                        }

                        MouseArea {
                            id: gridMouse
                            anchors.fill: parent
                            onPressed: gridCell.longPressHandled = false
                            onPressAndHold: {
                                gridCell.longPressHandled = true
                                root.handleItemLongPress(modelData.path)
                            }
                            onCanceled: gridCell.longPressHandled = false
                            onClicked: {
                                if (gridCell.longPressHandled) {
                                    gridCell.longPressHandled = false
                                    return
                                }
                                root.handleItemClick(modelData.path, modelData.kind)
                            }
                        }
                    }
                }
                    Item {
                        visible: false
                        transform: [
                            Scale {
                                id: gridScale
                                origin.x: gridWrap.width / 2
                                origin.y: (gridWrap.bottomOverscroll > 0 && itemGrid.contentItem)
                                           ? itemGrid.contentItem.height : 0
                                xScale: 1.0
                                yScale: gridWrap.stretchScale
                            },
                            Translate {
                                id: gridTranslate
                                y: gridWrap.bottomOverscroll > 0
                                   ? gridWrap.bottomOverscroll
                                   : (gridWrap.topOverscroll > 0 ? -gridWrap.topOverscroll : 0)
                            }
                        ]
                    }
                }

                // Empty state
                Text {
                    anchors.centerIn: parent
                    visible: !root.isPreview && Files.items.length === 0
                    text: Files.searchQuery.length > 0 ? "No matching items"
                                                      : "This folder is empty"
                    color: root.textMutedColor
                    font.pixelSize: 24
                }

                // Image preview
                Rectangle {
                    anchors.fill: parent
                    visible: Files.view === "image"
                    radius: 4
                    color: root.surfaceColor
                    border.color: root.borderColor
                    border.width: 1
                    clip: true

                    Image {
                        mipmap: true
                        anchors.fill: parent
                        anchors.margins: 12
                        source: Files.imageUrl
                        sourceSize.width: Math.max(1, Math.round((parent.width) * root.assetScale))
                        sourceSize.height: Math.max(1, Math.round((parent.height) * root.assetScale))
                        fillMode: Image.PreserveAspectFit
                        asynchronous: true
                        cache: false
                        smooth: true
                    }
                }

                // Text preview
                Rectangle {
                    anchors.fill: parent
                    visible: Files.view === "text"
                    radius: 4
                    color: root.surfaceColor
                    border.color: root.borderColor
                    border.width: 1
                    clip: true

                    Item {
                        id: textWrap
                        anchors.fill: parent
                        anchors.margins: 16
                        clip: true

                        readonly property real bottomOverscroll: (textFlick.contentHeight > textFlick.height + 0.5)
                            ? Math.max(0, textFlick.contentY + textFlick.height - textFlick.contentHeight)
                            : 0
                        readonly property real topOverscroll: Math.max(0, -textFlick.contentY)
                        readonly property real stretchScale: 1.0
                            + Math.min(0.06, Math.max(bottomOverscroll, topOverscroll)
                                         / Math.max(1, textFlick.height) * 0.30)

                        Flickable {
                            id: textFlick
                            anchors.fill: parent
                            clip: true
                            contentWidth: width
                            contentHeight: textPreview.implicitHeight
                            boundsBehavior: Flickable.DragAndOvershootBounds
                            rebound: Transition {
                                NumberAnimation {
                                    properties: "x,y"
                                    duration: 200
                                    easing.type: Easing.OutCubic
                                }
                            }

                            Text {
                                id: textPreview
                                width: textFlick.width
                                text: Files.previewText
                                textFormat: Text.PlainText
                                wrapMode: Text.Wrap
                                color: root.textPrimaryColor
                                font.pixelSize: 22
                                lineHeight: 1.2
                                transform: [
                                    Scale {
                                        origin.x: textPreview.width / 2
                                        origin.y: textWrap.bottomOverscroll > 0 ? textPreview.height : 0
                                        xScale: 1.0
                                        yScale: textWrap.stretchScale
                                    },
                                    Translate {
                                        y: textWrap.bottomOverscroll > 0
                                           ? textWrap.bottomOverscroll
                                           : (textWrap.topOverscroll > 0 ? -textWrap.topOverscroll : 0)
                                    }
                                ]
                            }
                        }
                    }
                }
            }
        }

        // Selection action bar
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 24
            anchors.rightMargin: 24
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 56
            height: 78
            radius: 4
            color: root.surfaceColor
            border.color: root.borderHighlightColor
            border.width: 1
            visible: Files.selectionActive && !root.isPreview && root.dialogMode === ""
            z: 60

            Text {
                anchors.left: parent.left
                anchors.leftMargin: 16
                anchors.right: selectionActions.left
                anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: Files.selectedCount + " selected"
                color: root.textSecondaryColor
                font.pixelSize: 20
                elide: Text.ElideRight
            }

            Row {
                id: selectionActions
                anchors.right: parent.right
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                UiButton {
                    width: 86
                    height: 56
                    fontSize: 17
                    label: "Rename"
                    enabled: Files.selectedCount === 1
                    onClicked: root.openRenameDialog()
                }
                UiButton {
                    width: 70
                    height: 56
                    fontSize: 17
                    label: "Copy"
                    enabled: Files.selectedCount > 0
                    onClicked: Files.copySelection()
                }
                UiButton {
                    width: 70
                    height: 56
                    fontSize: 17
                    label: "Move"
                    enabled: Files.selectedCount > 0
                    onClicked: Files.moveSelection()
                }
                UiButton {
                    width: 82
                    height: 56
                    fontSize: 18
                    label: "Music"
                    enabled: Files.selectedPlayableInMusic
                    onClicked: Files.playSelectedInMusic()
                }
                UiButton {
                    width: 82
                    height: 56
                    fontSize: 18
                    label: "Delete"
                    danger: true
                    enabled: Files.selectedCount > 0
                    onClicked: root.openDeleteDialog()
                }
                UiButton {
                    width: 76
                    height: 56
                    fontSize: 18
                    label: "Cancel"
                    onClicked: Files.clearSelection()
                }
            }
        }

        // Modal dialog layer
        VixenOverlay {
            anchors.fill: parent
            shown: root.dialogMode !== ""
            z: 200
            color: "#b0050a0f"

            MouseArea {
                anchors.fill: parent
                onClicked: {}
            }

            // New folder / rename card
            VixenPopupCard {
                shown: root.dialogMode === "newFolder" || root.dialogMode === "rename"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 150
                width: 600
                height: 344
                radius: 4
                color: root.surfaceColor
                border.color: root.borderHighlightColor
                border.width: 1

                Column {
                    anchors.fill: parent
                    anchors.margins: 24
                    spacing: 12

                    Text {
                        width: parent.width
                        text: root.dialogMode === "newFolder" ? "New folder" : "Rename item"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                    }

                    Text {
                        width: parent.width
                        text: root.dialogMode === "newFolder"
                              ? "Create inside " + Files.currentPath
                              : "Rename " + Files.selectedName
                        color: root.textMutedColor
                        font.pixelSize: 18
                        elide: Text.ElideMiddle
                    }

                    Rectangle {
                        width: parent.width
                        height: 64
                        radius: 4
                        color: root.backgroundColor
                        border.color: nameField.activeFocus ? root.borderHighlightColor : root.borderColor
                        border.width: 1

                        TextField {
                            id: nameField
                            anchors.fill: parent
                            anchors.leftMargin: 14
                            anchors.rightMargin: 14
                            verticalAlignment: TextInput.AlignVCenter
                            color: root.textPrimaryColor
                            font.pixelSize: 24
                            placeholderText: "Name"
                            placeholderTextColor: root.textMutedColor
                            selectByMouse: true
                            background: null
                            onAccepted: root.submitNameDialog()
                            onTextEdited: Files.clearNotice()
                        }
                    }

                    Text {
                        width: parent.width
                        height: 24
                        text: Files.notice
                        visible: Files.notice !== ""
                        color: "#ff8b8b"
                        font.pixelSize: 18
                        elide: Text.ElideRight
                    }

                    Item {
                        width: parent.width
                        height: 56

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            UiButton {
                                width: 118
                                height: 56
                                label: "Cancel"
                                onClicked: root.closeDialog()
                            }
                            UiButton {
                                width: 136
                                height: 56
                                label: root.dialogMode === "newFolder" ? "Create" : "Rename"
                                active: true
                                onClicked: root.submitNameDialog()
                            }
                        }
                    }
                }
            }

            // Delete confirmation card
            VixenPopupCard {
                shown: root.dialogMode === "delete"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 220
                width: 600
                height: 300
                radius: 4
                color: root.surfaceColor
                border.color: "#8a3a46"
                border.width: 1

                Column {
                    anchors.fill: parent
                    anchors.margins: 24
                    spacing: 14

                    Text {
                        width: parent.width
                        text: "Delete " + Files.selectedCount + " item(s)?"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                    }

                    Text {
                        width: parent.width
                        text: "This permanently deletes the selected items and cannot be undone."
                        color: root.textMutedColor
                        font.pixelSize: 20
                        wrapMode: Text.Wrap
                    }

                    Item { width: 1; height: 8 }

                    Item {
                        width: parent.width
                        height: 56

                        Row {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 10

                            UiButton {
                                width: 118
                                height: 56
                                label: "Cancel"
                                onClicked: root.closeDialog()
                            }
                            UiButton {
                                width: 126
                                height: 56
                                label: "Delete"
                                danger: true
                                onClicked: {
                                    root.closeDialog()
                                    Files.deleteSelection()
                                }
                            }
                        }
                    }
                }
            }

            // Sort options card
            VixenPopupCard {
                shown: root.dialogMode === "sort"
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 190
                width: 600
                height: 392
                radius: 4
                color: root.surfaceColor
                border.color: root.borderHighlightColor
                border.width: 1

                Column {
                    anchors.fill: parent
                    anchors.margins: 24
                    spacing: 14

                    Text {
                        width: parent.width
                        text: "Sort items"
                        color: root.textPrimaryColor
                        font.pixelSize: 28
                    }

                    Text {
                        text: "Sort by"
                        color: root.textMutedColor
                        font.pixelSize: 20
                    }

                    Row {
                        spacing: 10

                        UiButton {
                            width: 140
                            height: 56
                            label: "Name"
                            active: Files.sortMode === "name"
                            onClicked: Files.setSortMode("name")
                        }
                        UiButton {
                            width: 140
                            height: 56
                            label: "Date"
                            active: Files.sortMode === "date"
                            onClicked: Files.setSortMode("date")
                        }
                        UiButton {
                            width: 140
                            height: 56
                            label: "Size"
                            active: Files.sortMode === "size"
                            onClicked: Files.setSortMode("size")
                        }
                    }

                    Text {
                        text: "Order"
                        color: root.textMutedColor
                        font.pixelSize: 20
                    }

                    Row {
                        spacing: 10

                        UiButton {
                            width: 190
                            height: 56
                            label: "Ascending"
                            active: Files.sortAscending
                            onClicked: Files.setSortAscending(true)
                        }
                        UiButton {
                            width: 190
                            height: 56
                            label: "Descending"
                            active: !Files.sortAscending
                            onClicked: Files.setSortAscending(false)
                        }
                    }

                    Item {
                        width: parent.width
                        height: 8
                    }

                    Item {
                        width: parent.width
                        height: 56

                        UiButton {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 128
                            height: 56
                            label: "Close"
                            active: true
                            onClicked: root.closeDialog()
                        }
                    }
                }
            }
        }

        // Transient error/info toast
        VixenPopupCard {
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 24
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(parent.width - 48, noticeLabel.implicitWidth + 48)
            height: 64
            radius: 4
            shown: Files.notice !== ""
            color: root.surfaceSelectedColor
            border.color: root.borderHighlightColor
            border.width: 1
            z: 300

            Text {
                id: noticeLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 32)
                text: Files.notice
                color: root.textPrimaryColor
                font.pixelSize: 21
                elide: Text.ElideRight
            }

            MouseArea {
                anchors.fill: parent
                onClicked: Files.clearNotice()
            }
        }


        // Global forward context-menu transition: new page slides in from the
        // right while the previous page snapshot fades out.
        VixenContextTransition {
            id: contextTransition
            snapshotTarget: filesPage
        }
    }

}
