import QtQuick 2.6
import Sailfish.Silica 1.0
import ".."

CardChrome {
    id: root
    tapEnabled: false
    contentTopMargin: Theme.paddingSmall
    contentBottomMargin: Theme.paddingSmall

    property int listTick: 0
    readonly property int rev: root.statesRevision + listTick
    readonly property var entities: (card && card.entities) ? card.entities : []
    readonly property var visibleEntities: {
        var list = root.entities
        var _ = root.rev
        if (!list || !list.length)
            return []
        if (!dashboard || root.rev < 0)
            return list
        var out = []
        for (var i = 0; i < list.length; ++i) {
            if (dashboard.entityEntryVisible(list[i]))
                out.push(list[i])
        }
        return out
    }

    function rowEntityId(entry) {
        if (typeof entry === "string")
            return entry
        if (entry && entry.entity)
            return String(entry.entity)
        return ""
    }

    Connections {
        target: dashboard
        onEntityChanged: {
            var list = root.entities
            for (var i = 0; i < list.length; ++i) {
                if (root.rowEntityId(list[i]) === entityId) {
                    root.listTick++
                    return
                }
            }
        }
    }
    readonly property bool hasTitle: !!(card && card.title && String(card.title).length > 0)
    readonly property bool showName: !card || card.show_name !== false
    readonly property bool showIcon: !card || card.show_icon !== false
    readonly property bool showState: !card || card.show_state !== false
    // HA: columns, or min(entities, 5) so a short list fills the row.
    // A set columns value keeps empty space on the right when the row is short.
    readonly property int columnCount: {
        var configured = 0
        if (card && card.columns !== undefined && card.columns !== null && card.columns !== "")
            configured = Number(card.columns)
        if (configured > 0)
            return Math.max(1, Math.round(configured))
        var n = root.visibleEntities.length
        if (n < 1)
            return 1
        return Math.min(n, 5)
    }

    Label {
        width: parent.width
        visible: root.hasTitle
        height: visible ? implicitHeight : 0
        text: root.hasTitle ? String(card.title) : ""
        color: Theme.highlightColor
        font.pixelSize: Theme.fontSizeSmall
        elide: Text.ElideRight
        truncationMode: TruncationMode.Fade
    }

    Grid {
        id: grid
        width: parent.width
        columns: root.columnCount
        rowSpacing: Theme.paddingSmall
        columnSpacing: 0

        Repeater {
            model: root.visibleEntities
            MouseArea {
                width: Math.floor(grid.width / Math.max(1, grid.columns))
                height: cell.height
                opacity: root.withPressOpacity(
                             (entityId.length && dashboard && root.rev >= 0
                              && dashboard.entityDimmed(entityId)) ? 0.45 : 1.0,
                             pressed)
                property string entityId: typeof modelData === "string"
                                          ? modelData
                                          : (modelData.entity ? String(modelData.entity) : "")
                property bool entityShowState: root.showState
                        && !(modelData && modelData.show_state === false)
                onClicked: {
                    if (dashboard && entityId.length) {
                        var card = { "entity": entityId }
                        if (typeof modelData === "object") {
                            if (modelData.tap_action)
                                card.tap_action = modelData.tap_action
                            if (modelData.confirmation !== undefined)
                                card.confirmation = modelData.confirmation
                        }
                        dashboard.handleCardTap(card)
                    }
                }
                onPressAndHold: {
                    if (dashboard && entityId.length)
                        dashboard.openMoreInfo(entityId)
                }

                Column {
                    id: cell
                    width: parent.width
                    spacing: 0

                    Label {
                        width: parent.width
                        visible: root.showName
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        wrapMode: Text.NoWrap
                        font.pixelSize: Theme.fontSizeTiny
                        color: Theme.secondaryColor
                        text: (modelData && modelData.name) ? modelData.name
                              : ((dashboard && root.rev >= 0) ? dashboard.friendlyName(entityId) : entityId)
                    }

                    Item {
                        visible: root.showIcon
                        x: Math.round((parent.width - width) / 2)
                        width: Theme.iconSizeSmall
                        height: Theme.iconSizeSmall

                        MouseArea {
                            anchors.fill: parent
                            z: 2
                            enabled: entityId.length > 0
                            onClicked: {
                                if (!dashboard || !entityId.length)
                                    return
                                var action = (modelData && modelData.icon_tap_action)
                                        ? modelData.icon_tap_action : null
                                if (action) {
                                    dashboard.performAction(action, entityId)
                                    return
                                }
                                if (dashboard.isToggleable(entityId)) {
                                    dashboard.toggle(entityId)
                                    return
                                }
                                var card = { "entity": entityId }
                                if (typeof modelData === "object" && modelData.tap_action)
                                    card.tap_action = modelData.tap_action
                                dashboard.handleCardTap(card)
                            }
                        }

                        MdiIcon {
                            anchors.fill: parent
                            width: Theme.iconSizeSmall
                            height: Theme.iconSizeSmall
                            mdiIcons: root.mdiIcons
                            name: (dashboard && root.rev >= 0) ? dashboard.entityIcon(entityId, modelData.icon || "") : ""
                            iconColor: (dashboard && root.rev >= 0 && dashboard.isOn(entityId))
                                       ? Theme.highlightColor : Theme.primaryColor
                            opacity: (dashboard && root.rev >= 0 && dashboard.isPending(entityId)) ? 0.55 : 1.0
                        }

                        PendingIndicator {
                            anchors.centerIn: parent
                            dashboard: root.dashboard
                            entityId: entityId
                        }
                    }

                    Label {
                        width: parent.width
                        visible: entityShowState && entityId.indexOf("script.") !== 0
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        wrapMode: Text.NoWrap
                        font.pixelSize: Theme.fontSizeTiny
                        color: Theme.primaryColor
                        text: (dashboard && root.rev >= 0) ? dashboard.formatState(entityId) : ""
                    }
                    Label {
                        width: parent.width
                        visible: entityId.indexOf("script.") === 0
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        wrapMode: Text.NoWrap
                        font.pixelSize: Theme.fontSizeTiny
                        color: Theme.highlightColor
                        text: i18n.translation("run")
                    }
                }
            }
        }
    }
}
