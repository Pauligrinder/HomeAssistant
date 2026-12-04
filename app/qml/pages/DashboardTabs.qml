import QtQuick 2.6
import Sailfish.Silica 1.0
import Sailfish.Silica.private 1.0 as Private
import "../dashboard"

// Sailfish 5.2 tabs are TabView (a swipeable PagedView) plus TabBar.
// TabButtonRow is not in this Silica, and referencing it kept the
// dashboard page from loading.
Item {
    id: tabs
    property var page
    readonly property Item currentItem: view.currentItem
    readonly property bool swipeBlocked: {
        var views = page ? page.tabViews : []
        var i = view.currentIndex
        if (!page || !views || i < 0 || i >= views.length)
            return page ? page.viewBlocksTabSwipe(page.boundView) : false
        return page.viewBlocksTabSwipe(views[i].view)
    }

    property bool syncing: false
    function syncToPage() {
        if (!page || !view)
            return
        var pos = page.tabPositionForView(page.viewIndex)
        if (pos < 0 || view.currentIndex === pos)
            return
        syncing = true
        view.moveTo(pos, Private.TabViewAction.Immediate)
        syncing = false
    }

    anchors.fill: parent
    visible: !!(page && page.showViewTabs)

    Private.TabView {
        id: view
        anchors.fill: parent
        interactive: !tabs.swipeBlocked
        cacheSize: 1
        model: page && page.showViewTabs ? page.tabViews : []

        header: Item {
            width: parent ? parent.width : 0
            height: bar.height

            Private.TabBar {
                id: bar
                x: tabs.page && tabs.page.followDefault ? 0 : Theme.itemSizeLarge
                width: Math.max(0, parent.width - x)
                model: view.model

                delegate: Private.TabButton {
                    property var entry: modelData
                    property var viewData: entry && entry.view ? entry.view : ({})
                    readonly property bool showIcon: !!(tabs.page && viewData
                                                        && (tabs.page.viewHasIcon(viewData)
                                                            || tabs.page.viewShowIconAndTitle(viewData)))
                    readonly property bool showTitle: !(tabs.page && tabs.page.viewHasIcon(viewData)
                                                        && !tabs.page.viewShowIconAndTitle(viewData))
                    title: showTitle && tabs.page ? tabs.page.viewTabTitle(viewData) : ""

                    MdiIcon {
                        visible: showIcon
                        anchors.horizontalCenter: parent.horizontalCenter
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.verticalCenterOffset: showTitle ? -Theme.paddingLarge : 0
                        width: Theme.iconSizeSmall
                        mdiIcons: tabs.page ? tabs.page.mdiIcons : null
                        name: viewData && viewData.icon ? String(viewData.icon) : ""
                        iconColor: isCurrentTab ? Theme.highlightColor : Theme.primaryColor
                    }
                }
            }
        }

        delegate: DashboardTabPage {
            page: tabs.page
            viewData: modelData && modelData.view ? modelData.view : ({})
        }

        onCurrentIndexChanged: {
            if (tabs.syncing || !tabs.page || !tabs.page.tabViews)
                return
            if (currentIndex < 0 || currentIndex >= tabs.page.tabViews.length)
                return
            var idx = tabs.page.tabViews[currentIndex].index
            if (tabs.page.viewIndex !== idx)
                tabs.page.selectViewIndex(idx)
        }
    }

    Connections {
        target: page
        onViewIndexChanged: tabs.syncToPage()
    }

    Component.onCompleted: tabs.syncToPage()
}
