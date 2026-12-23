import QtQuick 2.6
import Sailfish.Silica 1.0
import ".."

CardChrome {
    id: root
    tapEnabled: false

    readonly property var entities: (card && card.entities) ? card.entities : []
    property int listTick: 0
    readonly property int rev: root.statesRevision + listTick
    readonly property bool pictureHeader: !!(card && card.header
                                              && card.header.type === "picture")
    readonly property bool pictureFooter: !!(card && card.footer
                                              && card.footer.type === "picture")
    contentTopMargin: pictureHeader ? 0 : Theme.paddingMedium
    contentBottomMargin: pictureFooter ? 0 : Theme.paddingMedium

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

    CardHeaderFooter {
        config: (card && card.header) ? card.header : ({})
        dashboard: root.dashboard
        edgeWidth: root.width
        edgeOffset: -Theme.paddingMedium
        cornerRadius: root.radius
        roundTop: true
    }

    Label {
        width: parent.width
        // A chained && yields undefined rather than false when the card has no
        // title, which leaves visible untouched and reserves an empty line.
        visible: !!(card && card.title && String(card.title).length > 0)
        text: card && card.title ? card.title : ""
        color: Theme.highlightColor
        font.pixelSize: Theme.fontSizeSmall
        truncationMode: TruncationMode.Fade
    }

    Repeater {
        model: root.entities
        BackgroundItem {
            id: row
            width: parent.width
            height: visible ? Theme.itemSizeSmall : 0
            property var config: (modelData && typeof modelData === "object")
                                 ? modelData : { "entity": String(modelData) }
            // A conditional row holds its conditions at the top level and the
            // row they guard under "row", so the row itself is what every other
            // binding has to read.
            readonly property bool conditionalRow: String(row.config.type || "") === "conditional"
            readonly property var entry: (row.conditionalRow && row.config.row)
                                         ? row.config.row : row.config
            readonly property string rowType: (row.entry && row.entry.type)
                                              ? String(row.entry.type) : "entity"
            property string entityId: (row.entry && row.entry.entity)
                                      ? String(row.entry.entity) : ""
            property bool toggleable: (rowType === "entity" && row.entityId.length > 0
                                       && dashboard && root.rev >= 0)
                                      ? dashboard.isToggleable(row.entityId) : false
            // Prefer entity-id prefix so scripts still get a Run control before
            // states arrive (domainOf alone is fine, but keep this resilient).
            readonly property bool isScript: {
                if (row.entityId.indexOf("script.") === 0)
                    return true
                if (!dashboard || !row.entityId.length || root.rev < 0)
                    return false
                return dashboard.domainOf(row.entityId) === "script"
            }
            readonly property bool isButton: {
                if (row.entityId.indexOf("button.") === 0
                        || row.entityId.indexOf("input_button.") === 0)
                    return true
                if (!dashboard || !row.entityId.length || root.rev < 0)
                    return false
                var domain = dashboard.domainOf(row.entityId)
                return domain === "button" || domain === "input_button"
            }
            readonly property string entityDomain: {
                if (row.entityId.indexOf("select.") === 0)
                    return "select"
                if (row.entityId.indexOf("input_select.") === 0)
                    return "input_select"
                return dashboard && row.entityId.length && root.rev >= 0
                        ? dashboard.domainOf(row.entityId) : ""
            }
            readonly property bool isSelect: row.entityDomain === "select"
                                             || row.entityDomain === "input_select"
            readonly property var selectOptions: {
                if (!row.isSelect || !dashboard || root.rev < 0)
                    return []
                var options = dashboard.attribute(row.entityId, "options")
                if (!options || typeof options.length !== "number")
                    return []
                var out = []
                for (var i = 0; i < options.length; ++i)
                    out.push(String(options[i]))
                return out
            }
            // Lovelace entities "button" rows render an action chip (default Run).
            readonly property bool showActionButton: rowType === "button" || row.isButton
            readonly property string actionButtonText: {
                if (entry && entry.action_name !== undefined && entry.action_name !== null
                        && String(entry.action_name).length)
                    return String(entry.action_name)
                return row.isButton ? i18n.translation("press") : i18n.translation("run")
            }
            readonly property bool showRunText: row.isScript
                    && rowType === "entity" && row.entityId.length > 0
            // Covers and valves get up, stop and down like in the web UI.
            readonly property bool isCover: rowType === "entity" && (row.entityDomain === "cover"
                                                                     || row.entityDomain === "valve")
            readonly property int coverFeatures: (row.isCover && dashboard && root.rev >= 0)
                    ? (Number(dashboard.attribute(row.entityId, "supported_features")) || 0) : 0
            readonly property bool showToggle: row.toggleable && !row.isScript && !row.isButton
                                               && !row.isCover
            readonly property bool showState: rowType === "entity" && row.entityId.length > 0
                    && !row.toggleable && !row.isScript && !row.isButton && !row.isSelect

            function runRowAction() {
                if (!dashboard)
                    return
                var confirm = entry.confirmation
                if (confirm === undefined && entry.tap_action)
                    confirm = entry.tap_action.confirmation
                dashboard.performAction(root.mergeConfirmation(
                                            entry.tap_action || { "action": "toggle" }, confirm),
                                        row.entityId)
            }

            // Collapse when visibility/conditions fail or the entity is registry-hidden.
            visible: {
                if (!dashboard || root.rev < 0)
                    return true
                return !!dashboard.entityEntryVisible(row.config)
            }
            opacity: root.withPressOpacity(
                         (row.entityId.length && dashboard && root.rev >= 0
                          && (row.isSelect || row.isButton
                              ? dashboard.isEntityDisabled(row.entityId)
                              : dashboard.entityDimmed(row.entityId))) ? 0.45 : 1.0,
                         row.down)

            onClicked: {
                if (rowType === "weblink" && dashboard) {
                    dashboard.performAction({ "action": "url", "url_path": entry.url }, "")
                    return
                }
                if (row.showActionButton || row.showRunText) {
                    row.runRowAction()
                    return
                }
                if (row.entityId.length && dashboard)
                    dashboard.performAction(entry.tap_action || { "action": "more-info" }, row.entityId)
            }
            onPressAndHold: {
                if (row.entityId.length && dashboard)
                    dashboard.openMoreInfo(row.entityId)
            }

            Rectangle {
                visible: rowType === "divider"
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: 2
                color: Theme.secondaryColor
                opacity: 0.3
            }

            Label {
                visible: rowType === "section"
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                text: entry.label || (typeof entry.name === "string" ? entry.name : "")
                color: Theme.secondaryHighlightColor
                font.pixelSize: Theme.fontSizeExtraSmall
                font.bold: true
            }

            Row {
                visible: rowType !== "divider" && rowType !== "section"
                anchors.fill: parent
                anchors.leftMargin: 0
                anchors.rightMargin: 0
                spacing: Theme.paddingSmall

                Item {
                    id: rowIconBox
                    y: (parent.height - height) / 2
                    width: Theme.iconSizeSmall
                    height: Theme.iconSizeSmall

                    MdiIcon {
                        id: rowIcon
                        anchors.fill: parent
                        mdiIcons: root.mdiIcons
                        name: {
                            if (entry.icon)
                                return entry.icon
                            if (!dashboard || !row.entityId.length || root.rev < 0)
                                return "mdi:link"
                            return dashboard.entityIcon(row.entityId)
                        }
                        iconColor: (dashboard && row.entityId.length && root.rev >= 0
                                    && dashboard.isOn(row.entityId))
                                   ? Theme.highlightColor : Theme.primaryColor
                        width: Theme.iconSizeSmall
                        opacity: (dashboard && row.entityId.length && root.rev >= 0
                                  && dashboard.isPending(row.entityId)) ? 0.55 : 1.0
                    }

                    PendingIndicator {
                        anchors.centerIn: parent
                        dashboard: root.dashboard
                        entityId: row.entityId
                    }

                    MouseArea {
                        anchors.fill: parent
                        z: 2
                        enabled: row.entityId.length > 0
                        onClicked: {
                            if (!dashboard || !row.entityId.length)
                                return
                            var action = entry.icon_tap_action
                            if (action) {
                                dashboard.performAction(root.mergeConfirmation(action), row.entityId)
                                return
                            }
                            if (dashboard.isToggleable(row.entityId)) {
                                dashboard.toggle(row.entityId)
                                return
                            }
                            dashboard.performAction(entry.tap_action || { "action": "more-info" },
                                                   row.entityId)
                        }
                    }
                }

                Label {
                    id: nameLabel
                    y: (parent.height - height) / 2
                    // Leave room for trailing state / Run / toggle; do not bind
                    // to their widths here or the Row can push them off-card.
                    width: Math.max(0, parent.width - rowIconBox.width - Theme.paddingSmall
                                    - trailingBox.width
                                    - (trailingBox.width > 0 ? Theme.paddingSmall : 0))
                    text: {
                        if (entry.name && root.rev >= 0)
                            return root.labelFor(row.entityId, entry.name)
                        if (rowType === "weblink")
                            return entry.url || "Link"
                        if (dashboard && row.entityId.length && root.rev >= 0)
                            return dashboard.friendlyName(row.entityId)
                        return row.entityId
                    }
                    truncationMode: TruncationMode.Fade
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.primaryColor
                }

                Item {
                    id: trailingBox
                    y: (parent.height - height) / 2
                    height: parent.height
                    width: {
                        if (selectControl.visible)
                            return selectControl.width
                        if (actionButton.visible)
                            return actionButton.width
                        if (toggle.visible)
                            return toggle.width
                        if (coverRow.visible)
                            return coverRow.width
                        if (stateLabel.visible)
                            return Math.min(stateLabel.implicitWidth, row.width * 0.45)
                        return 0
                    }

                    ComboBox {
                        id: selectControl
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        width: Math.min(row.width * 0.4, Theme.buttonWidthSmall)
                        visible: row.isSelect && row.selectOptions.length > 0
                        label: ""
                        leftMargin: 0
                        rightMargin: 0
                        valueColor: "transparent"
                        currentIndex: row.selectOptions.indexOf(
                                          dashboard ? dashboard.entityState(row.entityId) : "")
                        menu: ContextMenu {
                            Repeater {
                                model: row.selectOptions
                                MenuItem {
                                    text: String(modelData)
                                    horizontalAlignment: Text.AlignHCenter
                                    onClicked: {
                                        selectControl.currentIndex = index
                                        dashboard.callService(row.entityDomain, "select_option",
                                                              { "option": String(modelData) },
                                                              row.entityId)
                                    }
                                }
                            }
                        }
                    }

                    Label {
                        anchors.fill: selectControl
                        verticalAlignment: Text.AlignVCenter
                        horizontalAlignment: Text.AlignRight
                        visible: selectControl.visible
                        text: (dashboard && root.rev >= 0)
                              ? dashboard.entityState(row.entityId) : ""
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: Theme.secondaryColor
                        truncationMode: TruncationMode.Fade
                    }

                    Button {
                        id: actionButton
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        visible: row.showActionButton
                        preferredWidth: Theme.buttonWidthExtraSmall
                        height: Theme.itemSizeExtraSmall
                        text: row.actionButtonText
                        onClicked: row.runRowAction()
                    }

                    Label {
                        id: stateLabel
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        visible: row.showState || row.showRunText
                        width: Math.min(implicitWidth, row.width * 0.45)
                        horizontalAlignment: Text.AlignRight
                        text: {
                            if (row.showRunText) {
                                if (dashboard && root.rev >= 0 && dashboard.isOn(row.entityId))
                                    return i18n.translation("running")
                                return i18n.translation("run")
                            }
                            return (dashboard && row.entityId.length && root.rev >= 0)
                                   ? dashboard.formatState(row.entityId) : ""
                        }
                        font.pixelSize: Theme.fontSizeExtraSmall
                        color: Theme.secondaryColor
                        truncationMode: TruncationMode.Fade
                    }

                    Row {
                        id: coverRow
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        visible: row.isCover
                        spacing: Theme.paddingSmall

                        RoundIconButton {
                            mdiIcons: root.mdiIcons
                            size: Theme.iconSizeMedium
                            visible: (row.coverFeatures & 1) !== 0 || row.coverFeatures === 0
                            iconName: "mdi:arrow-up"
                            onClicked: dashboard.callService(row.entityDomain,
                                                             "open_" + row.entityDomain,
                                                             {}, row.entityId)
                        }
                        RoundIconButton {
                            mdiIcons: root.mdiIcons
                            size: Theme.iconSizeMedium
                            visible: (row.coverFeatures & 8) !== 0
                            iconName: "mdi:stop"
                            onClicked: dashboard.callService(row.entityDomain,
                                                             "stop_" + row.entityDomain,
                                                             {}, row.entityId)
                        }
                        RoundIconButton {
                            mdiIcons: root.mdiIcons
                            size: Theme.iconSizeMedium
                            visible: (row.coverFeatures & 2) !== 0 || row.coverFeatures === 0
                            iconName: "mdi:arrow-down"
                            onClicked: dashboard.callService(row.entityDomain,
                                                             "close_" + row.entityDomain,
                                                             {}, row.entityId)
                        }
                    }

                    Switch {
                        id: toggle
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.right: parent.right
                        visible: row.showToggle
                        automaticCheck: false
                        // root.rev is read so the switch follows entity updates.
                        checked: (row.showToggle && root.rev >= 0)
                                 ? dashboard.isOn(row.entityId) : false
                        onClicked: {
                            var confirm = entry.confirmation
                            if (confirm === undefined && entry.tap_action)
                                confirm = entry.tap_action.confirmation
                            dashboard.performAction(root.mergeConfirmation({ "action": "toggle" }, confirm),
                                                   row.entityId)
                        }
                    }
                }
            }
        }
    }

    CardHeaderFooter {
        config: (card && card.footer) ? card.footer : ({})
        dashboard: root.dashboard
        edgeWidth: root.width
        edgeOffset: -Theme.paddingMedium
        cornerRadius: root.radius
        roundBottom: true
    }
}
