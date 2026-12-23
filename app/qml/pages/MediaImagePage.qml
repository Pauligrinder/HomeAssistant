import QtQuick 2.6
import Sailfish.Silica 1.0

Page {
    id: page
    property var dashboard: null
    property var sourceItems: []
    property int initialIndex: 0
    property string titleText: ""
    property string sourceUrl: ""

    property var urlsById: ({})
    property var failedById: ({})
    property var requestedById: ({})
    property int urlTick: 0
    property int lastIndex: -1
    property string statusMessage: ""

    readonly property int itemCount: {
        if (page.sourceItems && page.sourceItems.length > 0)
            return page.sourceItems.length
        return page.sourceUrl.length > 0 ? 1 : 0
    }

    function itemAt(idx) {
        if (page.sourceItems && idx >= 0 && idx < page.sourceItems.length)
            return page.sourceItems[idx]
        if (idx === 0 && page.sourceUrl.length > 0)
            return { media_content_id: "", title: page.titleText, sourceUrl: page.sourceUrl }
        return null
    }

    function contentIdOf(item) {
        if (!item)
            return ""
        if (item.media_content_id)
            return String(item.media_content_id)
        if (item.contentId)
            return String(item.contentId)
        return ""
    }

    function isImageItem(item) {
        if (!item || item.can_expand)
            return false
        if (item.sourceUrl && String(item.sourceUrl).length)
            return true
        var cls = item.media_class ? String(item.media_class).toLowerCase() : ""
        if (cls === "image")
            return true
        var ct = item.media_content_type ? String(item.media_content_type).toLowerCase() : ""
        if (ct.indexOf("image/") === 0)
            return true
        var id = page.contentIdOf(item).toLowerCase()
        var q = id.indexOf("?")
        if (q >= 0)
            id = id.slice(0, q)
        return /\.(png|jpe?g|gif|webp|bmp|svg)$/.test(id)
    }

    readonly property var currentItem: page.itemAt(gallery.currentIndex)

    readonly property string currentTitle: {
        if (page.currentItem && page.currentItem.title && String(page.currentItem.title).length)
            return String(page.currentItem.title)
        if (page.titleText.length)
            return page.titleText
        return i18n.translation("media_browser_local")
    }

    readonly property string currentFileUrl: {
        page.urlTick
        return page.urlForItem(page.currentItem)
    }

    function urlForItem(item) {
        if (!item)
            return ""
        if (item.sourceUrl && String(item.sourceUrl).length)
            return String(item.sourceUrl)
        var cid = page.contentIdOf(item)
        if (!cid.length)
            return ""
        if (page.urlsById[cid])
            return String(page.urlsById[cid])
        if (page.dashboard) {
            var cached = page.dashboard.cachedMediaUrl(cid)
            if (cached && String(cached).length)
                return String(cached)
        }
        return ""
    }

    function requestItem(idx, force) {
        if (!page.dashboard || idx < 0 || idx >= page.itemCount)
            return
        var item = page.itemAt(idx)
        if (!item || !page.isImageItem(item))
            return
        var cid = page.contentIdOf(item)
        if (!cid.length)
            return
        if (!force) {
            var existing = page.urlForItem(item)
            if (existing.length) {
                if (!page.urlsById[cid]) {
                    page.urlsById[cid] = existing
                    page.urlTick++
                }
                return
            }
            if (page.requestedById[cid])
                return
        }
        page.failedById[cid] = false
        page.requestedById[cid] = true
        page.urlTick++
        page.dashboard.openBrowsableMedia(cid)
    }

    function ensureLoaded(idx) {
        page.requestItem(idx, false)
        page.requestItem(idx + 1, false)
        page.requestItem(idx - 1, false)
    }

    function findNearestImage(startIdx, dir) {
        var step = dir >= 0 ? 1 : -1
        for (var i = startIdx; i >= 0 && i < page.itemCount; i += step) {
            if (page.isImageItem(page.itemAt(i)))
                return i
        }
        return -1
    }

    function showStatus(msg) {
        page.statusMessage = msg
        statusTimer.restart()
    }

    function downloadCurrent() {
        var cid = page.contentIdOf(page.currentItem)
        if (page.dashboard && cid.length)
            page.dashboard.downloadMediaToDevice(cid, page.currentTitle)
    }

    function showDownloadResult(saved) {
        if (!saved.length) {
            page.showStatus(i18n.translation("media_save_failed"))
            return
        }
        var idx = saved.indexOf("/Pictures/")
        page.showStatus(i18n.translation("media_saved_to_device")
                        .arg(idx >= 0 ? saved.slice(idx + 1) : saved))
    }

    Timer {
        id: statusTimer
        interval: 3000
        onTriggered: page.statusMessage = ""
    }

    Connections {
        target: page.dashboard
        onMediaOpenReady: {
            var cid = mediaContentId ? String(mediaContentId) : ""
            if (!cid.length)
                return
            var url = fileUrl ? String(fileUrl) : ""
            if (url.length) {
                page.urlsById[cid] = url
                page.failedById[cid] = false
            } else {
                page.failedById[cid] = true
            }
            page.requestedById[cid] = false
            page.urlTick++
        }
        onMediaDownloadFinished: page.showDownloadResult(savedPath ? String(savedPath) : "")
        onMediaCached: {
            var cid = path ? String(path) : ""
            if (!cid.length || !fileUrl)
                return
            page.urlsById[cid] = String(fileUrl)
            page.failedById[cid] = false
            page.requestedById[cid] = false
            page.urlTick++
        }
    }

    SilicaFlickable {
        id: flick
        anchors.fill: parent
        contentHeight: height

        PullDownMenu {
            MenuItem {
                text: i18n.translation("download_to_device")
                enabled: page.currentFileUrl.length > 0
                onClicked: page.downloadCurrent()
            }
            MenuItem {
                text: i18n.translation("refresh")
                enabled: page.itemCount > 0
                onClicked: page.requestItem(gallery.currentIndex, true)
            }
        }

        PageHeader {
            id: header
            title: page.currentTitle
            description: page.itemCount > 1
                         ? ((gallery.currentIndex + 1) + " / " + page.itemCount)
                         : ""
        }

        ListView {
            id: gallery
            anchors.top: header.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            orientation: ListView.Horizontal
            snapMode: ListView.SnapOneItem
            highlightRangeMode: ListView.StrictlyEnforceRange
            // Open directly on the tapped image instead of scrolling to it.
            highlightMoveDuration: 0
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick
            cacheBuffer: width
            clip: true
            model: page.itemCount

            Component.onCompleted: {
                var start = page.initialIndex
                if (start < 0 || start >= page.itemCount)
                    start = 0
                page.lastIndex = start
                gallery.positionViewAtIndex(start, ListView.SnapPosition)
                gallery.currentIndex = start
                page.ensureLoaded(start)
            }

            onCurrentIndexChanged: {
                var cur = currentIndex
                if (cur < 0 || cur >= page.itemCount)
                    return
                if (!page.isImageItem(page.itemAt(cur))) {
                    var dir = (page.lastIndex >= 0 && cur < page.lastIndex) ? -1 : 1
                    var next = page.findNearestImage(cur + dir, dir)
                    if (next < 0 && page.lastIndex >= 0 && page.isImageItem(page.itemAt(page.lastIndex)))
                        next = page.lastIndex
                    if (next >= 0 && next !== cur) {
                        page.lastIndex = next
                        gallery.positionViewAtIndex(next, ListView.SnapPosition)
                        gallery.currentIndex = next
                        return
                    }
                }
                page.lastIndex = cur
                page.ensureLoaded(cur)
            }

            delegate: Item {
                id: slide
                width: gallery.width
                height: gallery.height
                readonly property var item: page.itemAt(index) || {}
                readonly property string cid: page.contentIdOf(slide.item)
                readonly property string resolvedUrl: {
                    page.urlTick
                    return page.urlForItem(slide.item)
                }
                readonly property bool failed: {
                    page.urlTick
                    return (slide.cid.length > 0 && !!page.failedById[slide.cid])
                           || image.status === Image.Error
                }

                Image {
                    id: image
                    anchors.fill: parent
                    anchors.margins: Theme.paddingMedium
                    fillMode: Image.PreserveAspectFit
                    asynchronous: true
                    cache: true
                    source: slide.resolvedUrl
                }

                BusyIndicator {
                    anchors.centerIn: parent
                    size: BusyIndicatorSize.Large
                    running: !slide.failed && (!slide.resolvedUrl.length || image.status === Image.Loading)
                }

                ViewPlaceholder {
                    enabled: slide.failed
                    text: i18n.translation("media_open_failed")
                }
            }
        }
    }

    Rectangle {
        visible: page.statusMessage.length > 0
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: Theme.horizontalPageMargin
        height: statusLabel.implicitHeight + Theme.paddingMedium * 2
        radius: Theme.paddingSmall
        color: Theme.rgba(Theme.overlayBackgroundColor, 0.85)

        Label {
            id: statusLabel
            anchors.centerIn: parent
            width: parent.width - Theme.paddingLarge * 2
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            font.pixelSize: Theme.fontSizeSmall
            color: Theme.primaryColor
            text: page.statusMessage
        }
    }
}
