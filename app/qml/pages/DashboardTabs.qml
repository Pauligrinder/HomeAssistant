import QtQuick 2.6
import Sailfish.Silica 1.0
import Sailfish.Silica.private 1.0 as Private
import "../dashboard"

// TabView pages the dashboard. TabButton pins the first and last labels to
// the inner edges and grows those two buttons with the leftover width, which
// spreads icon tabs apart, so the strip is an even row of the same pager.
Item {
    id: tabs
    property var page
    // The pager's current item is the TabItem. Scrolling follows the flickable inside it.
    readonly property Item currentItem: {
        var item = view.currentItem
        return item && item.flickable ? item.flickable : item
    }
    readonly property int tabCount: page && page.tabViews ? page.tabViews.length : 0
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
        // Build every view up front. The default cache creates the next page
        // during the drag, which is the hitch while swiping.
        cacheSize: Math.max(1, count)
        model: page && page.showViewTabs ? page.tabViews : []

        header: Item {
            id: headerBar
            readonly property int topPad: tabs.page && tabs.page.topCutoutInset > 0
                                          ? tabs.page.topCutoutInset : Theme.paddingLarge
            readonly property int sideInset: tabs.page && !tabs.page.followDefault
                                             ? Theme.itemSizeLarge
                                             : Theme.horizontalPageMargin
            width: parent ? parent.width : 0
            height: topPad + Theme.itemSizeSmall

            readonly property real stripWidth: Math.max(0, width - sideInset
                                                        - Theme.horizontalPageMargin)
            // Tabs keep their own width and sit in the middle when all of them
            // fit. Otherwise they share the strip in equal slots.
            property real naturalWidth: 0
            readonly property bool compact: naturalWidth > 0 && naturalWidth <= stripWidth
            function measure() {
                var sum = 0
                for (var i = 0; i < tabRepeater.count; ++i) {
                    var tab = tabRepeater.itemAt(i)
                    if (!tab)
                        return
                    sum += tab.naturalWidth
                }
                headerBar.naturalWidth = sum
            }

            Row {
                id: tabRow
                y: headerBar.topPad
                x: headerBar.compact
                   ? Math.max(headerBar.sideInset,
                              Math.min(Math.round((parent.width - width) / 2),
                                       parent.width - Theme.horizontalPageMargin - width))
                   : headerBar.sideInset
                width: headerBar.compact ? headerBar.naturalWidth : headerBar.stripWidth
                height: Theme.itemSizeSmall

                Repeater {
                    id: tabRepeater
                    model: view.model
                    onItemAdded: headerBar.measure()
                    onItemRemoved: headerBar.measure()
                    delegate: Item {
                        id: tabButton
                        property var entry: modelData
                        property var viewData: entry && entry.view ? entry.view : ({})
                        readonly property bool selected: index === view.currentIndex
                        readonly property bool showIcon: !!(tabs.page && viewData
                                                            && tabs.page.viewHasIcon(viewData))
                        readonly property bool iconAndTitle: !!(tabs.page && viewData
                                                                && tabs.page.viewShowIconAndTitle(viewData))
                        readonly property bool showTitle: !showIcon || iconAndTitle
                        readonly property int slotCount: Math.max(1, tabs.tabCount)
                        readonly property int slotWidth: Math.floor(tabRow.width / slotCount)
                        // Taken from the text itself, not from the clipped label.
                        readonly property real naturalWidth: Math.ceil(
                                (showIcon ? Theme.iconSizeSmall : 0)
                                + (showTitle ? tabLabel.implicitWidth : 0)
                                + (showIcon && showTitle ? Theme.paddingSmall : 0)
                                + 2 * Theme.paddingLarge)
                        onNaturalWidthChanged: headerBar.measure()
                        Component.onCompleted: headerBar.measure()
                        width: headerBar.compact
                               ? naturalWidth
                               : (index === slotCount - 1
                                  ? (tabRow.width - slotWidth * (slotCount - 1))
                                  : slotWidth)
                        height: Theme.itemSizeSmall

                        Row {
                            id: contentRow
                            anchors.centerIn: parent
                            spacing: Theme.paddingSmall
                            width: implicitWidth

                            MdiIcon {
                                visible: showIcon
                                anchors.verticalCenter: parent.verticalCenter
                                width: Theme.iconSizeSmall
                                mdiIcons: tabs.page ? tabs.page.mdiIcons : null
                                name: viewData && viewData.icon ? String(viewData.icon) : ""
                                iconColor: selected ? Theme.highlightColor : Theme.secondaryColor
                            }
                            Label {
                                id: tabLabel
                                visible: showTitle
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, Math.max(0, tabButton.width
                                       - Theme.paddingSmall
                                       - (showIcon ? Theme.iconSizeSmall + contentRow.spacing : 0)))
                                text: tabs.page ? tabs.page.viewTabTitle(viewData) : ""
                                color: selected ? Theme.highlightColor : Theme.secondaryColor
                                font.pixelSize: Theme.fontSizeSmall
                                truncationMode: TruncationMode.Fade
                                horizontalAlignment: showIcon ? Text.AlignLeft : Text.AlignHCenter
                            }
                        }

                        Rectangle {
                            visible: selected
                            anchors.bottom: parent.bottom
                            anchors.horizontalCenter: parent.horizontalCenter
                            width: Math.min(tabButton.width - Theme.paddingMedium,
                                            Math.max(Theme.iconSizeSmall, contentRow.width))
                            height: Math.max(2, Theme.paddingSmall / 4)
                            radius: height / 2
                            color: Theme.highlightColor
                        }

                        MouseArea {
                            anchors.fill: parent
                            onClicked: view.moveTo(index)
                        }
                    }
                }
            }
        }

        // TabItem grows to the full pager height when its flickable has a pulley,
        // and reports _yOffset so the tab strip slides down with the page.
        // The opened menu then sits above the tabs.
        delegate: Private.TabItem {
            id: tabItem
            // Keep a built page. Otherwise a view that is not on screen is
            // dropped after a short while and the next swipe builds it again.
            allowDeletion: false
            flickable: tabPage
            readonly property int underTabs: {
                var slot = PagedView.contentHeight
                return (slot > 1 && height > slot) ? Math.round(height - slot) : 0
            }

            DashboardTabPage {
                id: tabPage
                anchors.fill: parent
                page: tabs.page
                viewData: modelData && modelData.view ? modelData.view : ({})
                topInset: tabItem.underTabs
            }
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
