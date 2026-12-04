import QtQuick 2.6
import Sailfish.Silica 1.0
import ".."

CardChrome {
    id: root
    readonly property string areaId: card && (card.area || card.entity) ? String(card.area || card.entity) : ""
    property int listTick: 0
    readonly property int rev: root.statesRevision + listTick
    readonly property string navPath: card && card.navigation_path ? String(card.navigation_path) : ""
    tapEnabled: navPath.length > 0
    tapHandler: function() {
        if (dashboard && root.navPath.length)
            dashboard.performAction({ "action": "navigate", "navigation_path": root.navPath }, "")
    }

    Connections {
        target: dashboard
        onEntityChanged: root.listTick++
    }

    function stringList(value) {
        var out = []
        if (!value)
            return out
        if (typeof value === "string") {
            if (value.length)
                out.push(value)
            return out
        }
        if (!value.length)
            return out
        for (var i = 0; i < value.length; ++i) {
            var item = value[i]
            if (item === undefined || item === null)
                continue
            var text = String(item)
            if (text.length)
                out.push(text)
        }
        return out
    }

    function classIn(list, deviceClass) {
        if (!deviceClass)
            return false
        for (var i = 0; i < list.length; ++i) {
            if (list[i] === deviceClass)
                return true
        }
        return false
    }

    function alerting(entityId) {
        if (!dashboard)
            return false
        var state = String(dashboard.entityState(entityId) || "")
        return state === "on" || state === "open" || state === "problem"
                || state === "unsafe" || state === "detected"
    }

    readonly property var sensorItems: {
        var _ = root.rev
        var classes = root.stringList(card && card.sensor_classes)
        var out = []
        if (!dashboard || !classes.length || !root.areaId.length)
            return out
        var ids = dashboard.areaEntities(root.areaId) || []
        var used = {}
        for (var c = 0; c < classes.length; ++c) {
            var wanted = classes[c]
            for (var i = 0; i < ids.length; ++i) {
                var id = String(ids[i] || "")
                if (!id || used[wanted])
                    continue
                if (dashboard.domainOf(id) !== "sensor")
                    continue
                var deviceClass = String(dashboard.attribute(id, "device_class") || "")
                if (deviceClass !== wanted)
                    continue
                used[wanted] = true
                out.push({
                             "entity": id,
                             "text": dashboard.formatState(id),
                             "icon": dashboard.entityIcon(id)
                         })
            }
        }
        return out
    }

    readonly property var alertItems: {
        var _ = root.rev
        var classes = root.stringList(card && card.alert_classes)
        var out = []
        if (!dashboard || !classes.length || !root.areaId.length)
            return out
        var ids = dashboard.areaEntities(root.areaId) || []
        var shown = {}
        for (var i = 0; i < ids.length; ++i) {
            var id = String(ids[i] || "")
            if (!id || !root.alerting(id))
                continue
            var deviceClass = String(dashboard.attribute(id, "device_class") || "")
            if (!root.classIn(classes, deviceClass) || shown[deviceClass])
                continue
            shown[deviceClass] = true
            out.push({
                         "entity": id,
                         "icon": dashboard.entityIcon(id)
                     })
        }
        return out
    }

    Label {
        width: parent.width
        text: (dashboard && root.rev >= 0) ? dashboard.areaName(root.areaId) : root.areaId
        color: Theme.highlightColor
        font.pixelSize: Theme.fontSizeMedium
        truncationMode: TruncationMode.Fade
    }

    Flow {
        width: parent.width
        spacing: Theme.paddingMedium
        visible: root.sensorItems.length > 0

        Repeater {
            model: root.sensorItems
            Row {
                spacing: Theme.paddingSmall
                height: Theme.iconSizeSmall

                MdiIcon {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Theme.iconSizeSmall
                    mdiIcons: root.mdiIcons
                    name: modelData.icon || ""
                    iconColor: Theme.primaryColor
                }
                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.text || ""
                    color: Theme.primaryColor
                    font.pixelSize: Theme.fontSizeExtraSmall
                }
            }
        }
    }

    Row {
        spacing: Theme.paddingSmall
        visible: root.alertItems.length > 0
        height: visible ? Theme.iconSizeSmall : 0

        Repeater {
            model: root.alertItems
            MdiIcon {
                width: Theme.iconSizeSmall
                mdiIcons: root.mdiIcons
                name: modelData.icon || "mdi:alert"
                iconColor: Theme.highlightColor
            }
        }
    }
}
