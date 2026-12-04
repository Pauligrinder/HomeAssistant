import QtQuick 2.6
import Sailfish.Silica 1.0
import Sailfish.Silica.private 1.0
import "../dashboard"

// One dashboard view inside the horizontal tab pager.
SilicaFlickable {
    id: flick
    property var page
    property var viewData: ({})
    // The pager sizes a page from implicitWidth/implicitHeight. Left unset,
    // a SilicaFlickable is 0×0: the icons still draw in the header, and the
    // body and its pulley have nothing to show.
    implicitWidth: PagedView.contentWidth
    implicitHeight: PagedView.contentHeight
    // Lets the tab bar slide behind the pulley while it is pulled.
    readonly property real _yOffset: pullDownMenu ? contentY - originY : 0
    clip: !pullDownMenu
    readonly property var dashboard: page ? page.dashboard : null
    readonly property bool panelMap: page ? page.viewIsPanelMap(viewData) : false
    readonly property var paged: page ? page.pagedView(viewData, page.cardPage) : ({})
    readonly property int topPad: {
        if (!page)
            return Theme.paddingLarge
        if (page.topCutoutInset > 0)
            return page.topCutoutInset
        return Theme.paddingLarge
    }
    readonly property int fillHeight: {
        if (!panelMap)
            return 0
        var h = flick.height - column.y
        if (badges.visible)
            h -= badges.height + column.spacing
        return Math.max(Theme.itemSizeHuge, Math.floor(h))
    }

    contentHeight: panelMap ? height : (column.y + column.height + Theme.paddingLarge)
    interactive: !panelMap

    DashboardPullDown {
        id: pulley
        page: flick.page
        blocked: flick.panelMap
    }

    Component.onCompleted: flick.pullDownMenu = pulley

    VerticalScrollDecorator {}

    Column {
        id: column
        width: parent.width
        y: flick.panelMap ? 0 : Theme.paddingSmall
        spacing: Theme.paddingMedium

        Flow {
            id: badges
            width: parent.width - 2 * Theme.horizontalPageMargin
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.paddingMedium
            visible: {
                var rev = dashboard ? dashboard.statesRevision : 0
                return !!(page && page.anyBadgeShown(flick.viewData, rev))
            }
            Repeater {
                model: flick.viewData && flick.viewData.badges ? flick.viewData.badges : []
                BadgeChip {
                    dashboard: flick.dashboard
                    mdiIcons: flick.page ? flick.page.mdiIcons : null
                    badge: modelData
                    onClicked: if (flick.page) flick.page.openMoreInfo(entityId)
                }
            }
        }

        Loader {
            id: viewLoader
            width: flick.panelMap ? parent.width : parent.width - 2 * Theme.horizontalPageMargin
            anchors.horizontalCenter: parent.horizontalCenter
            sourceComponent: {
                if (!page || !flick.viewData)
                    return null
                if (page.viewIsEmptyOrWebHtml(flick.viewData))
                    return page.promptComponent
                if (!flick.viewData.type && !page.collectViewCards(flick.viewData).length)
                    return page.emptyComponent
                return page.layoutComponentForType(flick.viewData.type)
            }
            onLoaded: {
                if (!item)
                    return
                if (item.sourceView !== undefined) {
                    item.sourceView = Qt.binding(function() { return flick.paged })
                }
                if (item.fillHeight !== undefined)
                    item.fillHeight = Qt.binding(function() { return flick.fillHeight })
                if (item.topContentInset !== undefined)
                    item.topContentInset = 0
            }
        }
    }
}
