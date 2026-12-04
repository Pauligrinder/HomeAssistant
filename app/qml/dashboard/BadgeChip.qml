import QtQuick 2.6
import Sailfish.Silica 1.0

// Lovelace view badges: HA's current look is a capsule with an icon and
// the entity state, not a bare label.
Rectangle {
    id: pill
    property var dashboard
    property var mdiIcons
    property var badge
    property int entityTick: 0
    readonly property int rev: (dashboard ? dashboard.statesRevision : 0) + entityTick

    signal clicked(string entityId)

    Connections {
        target: dashboard
        onEntityChanged: {
            if (entityId === pill.entityId)
                pill.entityTick++
        }
    }

    readonly property string entityId: {
        if (typeof pill.badge === "string")
            return pill.badge
        if (pill.badge && pill.badge.entity)
            return String(pill.badge.entity)
        if (pill.badge && pill.badge.entity_id)
            return String(pill.badge.entity_id)
        return ""
    }
    readonly property bool showIcon: !(pill.badge && typeof pill.badge === "object"
                                       && pill.badge.show_icon === false)
    readonly property string iconName: {
        if (!pill.showIcon || pill.rev < 0)
            return ""
        var custom = (pill.badge && typeof pill.badge === "object" && pill.badge.icon)
                     ? String(pill.badge.icon) : ""
        if (!dashboard || pill.entityId.length === 0)
            return custom
        return dashboard.entityIcon(pill.entityId, custom)
    }
    readonly property string configuredLabel: {
        if (!dashboard || pill.entityId.length === 0 || pill.rev < 0)
            return ""
        if (pill.badge && typeof pill.badge === "object"
                && pill.badge.name !== undefined && pill.badge.name !== null && pill.badge.name !== "")
            return dashboard.configuredName(pill.entityId, pill.badge.name)
        return dashboard.friendlyName(pill.entityId)
    }
    readonly property bool nameConfigured: !!(pill.badge && typeof pill.badge === "object"
                                              && pill.badge.name !== undefined
                                              && pill.badge.name !== null && pill.badge.name !== "")
    readonly property string labelText: {
        var showState = !(pill.badge && typeof pill.badge === "object"
                          && pill.badge.show_state === false)
        var showName = !!(pill.badge && typeof pill.badge === "object"
                          && (pill.badge.show_name === true
                              || (pill.nameConfigured && !showState)))
        if (pill.rev < 0 || !dashboard || pill.entityId.length === 0)
            return pill.configuredLabel
        if (showName)
            return pill.configuredLabel
        if (pill.nameConfigured && pill.entityId.indexOf("script.") === 0)
            return pill.configuredLabel
        if (pill.entityId.indexOf("script.") === 0)
            return i18n.translation("run")
        if (showState)
            return dashboard.formatState(pill.entityId)
        return pill.configuredLabel
    }
    readonly property bool shown: {
        if (pill.entityId.length === 0 || pill.labelText.length === 0)
            return false
        if (!dashboard || pill.rev < 0)
            return true
        return !!dashboard.entityEntryVisible(pill.badge)
    }

    height: shown ? Theme.itemSizeExtraSmall : 0
    radius: height / 2
    width: shown ? Math.ceil(content.implicitWidth + Theme.paddingMedium * 2) : 0
    color: Theme.rgba(Theme.primaryColor,
                      Theme.colorScheme === Theme.LightOnDark ? 0.20 : 0.10)
    opacity: {
        var base = 1.0
        if (dashboard && pill.entityId.length > 0 && dashboard.entityDimmed(pill.entityId))
            base = 0.45
        return tapArea.pressed && tapArea.enabled ? base * 0.6 : base
    }
    visible: shown

    Row {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        x: Theme.paddingMedium
        spacing: Theme.paddingSmall
        visible: pill.shown

        MdiIcon {
            visible: pill.iconName.length > 0
            anchors.verticalCenter: parent.verticalCenter
            mdiIcons: pill.mdiIcons
            name: pill.iconName
            width: Theme.iconSizeSmall
            iconColor: (dashboard && dashboard.isOn(pill.entityId))
                       ? Theme.highlightColor : Theme.primaryColor
            opacity: (dashboard && pill.rev >= 0 && dashboard.isPending(pill.entityId)) ? 0.55 : 1.0
        }

        PendingIndicator {
            visible: running
            anchors.verticalCenter: parent.verticalCenter
            dashboard: pill.dashboard
            entityId: pill.entityId
        }

        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: pill.labelText
            color: Theme.primaryColor
            font.pixelSize: Theme.fontSizeExtraSmall
        }
    }

    MouseArea {
        id: tapArea
        anchors.fill: parent
        enabled: pill.shown && pill.entityId.length > 0
        onClicked: pill.clicked(pill.entityId)
    }
}
