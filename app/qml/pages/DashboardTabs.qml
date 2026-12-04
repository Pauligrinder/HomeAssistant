import QtQuick 2.6
import Sailfish.Silica 1.0
import Sailfish.Silica.private 1.0 as Private
import "../dashboard"

// Silica's TabButtonRow is the Clock/Settings tab strip. TabView's pages are a
// private horizontal list; this pager uses the same snap so a sideways swipe
// changes view. TabButton looks up moveTo/currentIndex on an ancestor.
Item {
    id: tabs
    property var page
    function moveTo(index) {
        if (!pager.model || index < 0 || index >= pager.count)
            return
        pager.currentIndex = index
    }
    property int currentIndex: pager.currentIndex
    readonly property Item currentItem: pager.currentItem
    readonly property bool swipeBlocked: {
        var views = page ? page.tabViews : []
        var i = pager.currentIndex
        if (!page || !views || i < 0 || i >= views.length)
            return page ? page.viewBlocksTabSwipe(page.boundView) : false
        return page.viewBlocksTabSwipe(views[i].view)
    }

    property bool syncing: false
    function syncToPage() {
        if (!page)
            return
        var pos = page.tabPositionForView(page.viewIndex)
        if (pos < 0 || pager.currentIndex === pos)
            return
        syncing = true
        pager.currentIndex = pos
        syncing = false
    }

    anchors.fill: parent
    visible: !!(page && page.showViewTabs)

    Private.TabButtonRow {
        id: buttonRow
        z: 2
        y: page && page.topCutoutInset > 0 ? page.topCutoutInset : Theme.paddingLarge
        x: page && page.followDefault ? 0 : Theme.itemSizeLarge
        width: parent.width - x
        height: Theme.itemSizeSmall

        Repeater {
            model: page && page.showViewTabs ? page.tabViews : []
            Private.TabButton {
                property var entry: modelData
                property var viewData: entry && entry.view ? entry.view : ({})
                property int viewIdx: entry && entry.index !== undefined ? entry.index : -1
                property bool selected: page && viewIdx === page.viewIndex
                property bool iconAndTitle: page && page.viewShowIconAndTitle(viewData)
                property bool iconOnly: page && page.viewHasIcon(viewData) && !iconAndTitle
                property bool titleOnly: !iconOnly && !iconAndTitle
                title: ""
                tabIndex: index
                width: Math.max(Theme.itemSizeSmall, buttonRow.width / Math.max(1, page.tabViews.length))
                height: Theme.itemSizeSmall

                Row {
                    anchors.centerIn: parent
                    spacing: Theme.paddingSmall
                    width: Math.min(implicitWidth, parent.width - Theme.paddingSmall)

                    MdiIcon {
                        visible: iconOnly || iconAndTitle
                        anchors.verticalCenter: parent.verticalCenter
                        width: Theme.iconSizeSmall
                        mdiIcons: page ? page.mdiIcons : null
                        name: viewData.icon ? String(viewData.icon) : ""
                        iconColor: selected ? Theme.highlightColor : Theme.secondaryColor
                    }
                    Label {
                        visible: iconAndTitle || titleOnly
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.max(0, parent.width - (iconOnly || iconAndTitle
                                                           ? Theme.iconSizeSmall + Theme.paddingSmall : 0))
                        text: page ? page.viewTabTitle(viewData) : ""
                        color: selected ? Theme.highlightColor : Theme.secondaryColor
                        font.pixelSize: Theme.fontSizeSmall
                        truncationMode: TruncationMode.Fade
                    }
                }
            }
        }
    }

    ListView {
        id: pager
        anchors.top: buttonRow.bottom
        anchors.bottom: parent.bottom
        width: parent.width
        orientation: ListView.Horizontal
        snapMode: ListView.SnapOneItem
        highlightRangeMode: ListView.StrictlyEnforceRange
        highlightMoveDuration: 180
        boundsBehavior: Flickable.StopAtBounds
        clip: true
        cacheBuffer: width
        interactive: !tabs.swipeBlocked
        model: page && page.showViewTabs ? page.tabViews : []

        onCurrentIndexChanged: {
            if (tabs.syncing || !page || !page.tabViews)
                return
            if (currentIndex < 0 || currentIndex >= page.tabViews.length)
                return
            var idx = page.tabViews[currentIndex].index
            if (page.viewIndex !== idx)
                page.selectViewIndex(idx)
        }
        onModelChanged: tabs.syncToPage()

        delegate: DashboardTabPage {
            width: pager.width
            height: pager.height
            page: tabs.page
            viewData: modelData && modelData.view ? modelData.view : ({})
        }
    }

    Connections {
        target: page
        onViewIndexChanged: tabs.syncToPage()
    }

    Component.onCompleted: tabs.syncToPage()
}
