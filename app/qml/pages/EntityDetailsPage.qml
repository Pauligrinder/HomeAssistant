import QtQuick 2.6
import Sailfish.Silica 1.0

Page {
    id: page
    property var hassClient
    property var mdiIcons
    property string entityId: ""
    property var dashboard: hassClient ? hassClient.lovelace : null
    property int clockTick: 0
    readonly property int rev: dashboard ? dashboard.statesRevision : 0

    Timer {
        interval: 30000
        running: true
        repeat: true
        onTriggered: page.clockTick++
    }

    SilicaFlickable {
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge

        VerticalScrollDecorator {}

        Column {
            id: column
            width: parent.width
            spacing: Theme.paddingSmall

            PageHeader {
                title: i18n.translation("details")
                description: (dashboard && page.rev >= 0)
                             ? dashboard.friendlyName(page.entityId) : page.entityId
            }

            DetailItem {
                label: i18n.translation("last_changed")
                value: page.formatEntityTime("last_changed")
                visible: value.length > 0
            }

            DetailItem {
                label: i18n.translation("last_updated")
                value: page.formatEntityTime("last_updated")
                visible: value.length > 0
            }

            SectionHeader {
                text: i18n.translation("attributes")
                visible: page.attributeList().length > 0
            }

            Repeater {
                model: page.attributeList()
                DetailItem {
                    label: modelData.key
                    value: modelData.value
                }
            }
        }
    }

    function parseEntityStamp(stamp) {
        if (!stamp)
            return null
        var t = Date.parse(String(stamp))
        return isNaN(t) ? null : new Date(t)
    }

    function formatEntityTime(field) {
        var tick = page.clockTick
        if (!dashboard || page.rev < 0 || !page.entityId.length)
            return ""
        var st = dashboard.entity(page.entityId)
        if (!st)
            return ""
        var d = page.parseEntityStamp(st[field])
        if (!d)
            return ""
        var ago = Format.formatDate(d, Formatter.DurationElapsed)
        var stamp = Format.formatDate(d, Formatter.Timepoint)
        if (!ago || !ago.length)
            return stamp
        return ago + " (" + stamp + ")"
    }

    function attributeList() {
        if (!dashboard || page.rev < 0)
            return []
        var st = dashboard.entity(page.entityId)
        var attrs = st && st.attributes ? st.attributes : {}
        var out = []
        for (var key in attrs) {
            if (!attrs.hasOwnProperty(key))
                continue
            var val = attrs[key]
            if (typeof val === "object")
                continue
            if (key === "access_token" || key === "entity_picture")
                continue
            out.push({ "key": key, "value": page.formatAttributeValue(key, val) })
        }
        return out
    }

    function formatAttributeValue(key, val) {
        if (key === "brightness") {
            var b = Number(val)
            if (isFinite(b))
                return Math.round(b * 100 / 255) + "%"
        }
        return String(val)
    }
}
