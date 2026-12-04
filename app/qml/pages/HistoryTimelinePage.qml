import QtQuick 2.6
import Sailfish.Silica 1.0
import harbour.helmsman 1.0
import "../dashboard"

Page {
    id: page
    property var hassClient
    property var mdiIcons
    property string entityId: ""
    property var dashboard: hassClient ? hassClient.lovelace : null
    property var points: []
    property var rows: []
    property bool loading: true
    property date rangeStart: new Date(new Date().getTime() - 24 * 3600 * 1000)
    property date rangeEnd: new Date()
    property bool pendingTimeForStart: false
    // Open time picker only after this page is Active again (date dialog gone).
    property bool openTimeWhenActive: false

    onStatusChanged: {
        if (status === PageStatus.Active && page.openTimeWhenActive) {
            page.openTimeWhenActive = false
            page.openTimeDialog(page.pendingTimeForStart)
        }
    }

    SilicaListView {
        id: list
        anchors.fill: parent
        model: page.rows
        spacing: Theme.paddingMedium

        header: Column {
            width: list.width
            spacing: Theme.paddingMedium

            PageHeader {
                title: i18n.translation("history")
                description: page.rangeLabel()
            }

            ValueButton {
                width: parent.width
                label: "Start"
                value: page.dateTimeLabel(page.rangeStart)
                onClicked: page.openDateDialog(true)
            }

            ValueButton {
                width: parent.width
                label: "End"
                value: page.dateTimeLabel(page.rangeEnd)
                onClicked: page.openDateDialog(false)
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: page.loading ? i18n.translation("loading") : i18n.translation("refresh")
                enabled: !page.loading
                onClicked: page.refresh()
            }

            HistoryGraph {
                width: parent.width
                dashboard: page.dashboard
                entityId: page.entityId
                hours: 24
            }
        }

        ViewPlaceholder {
            enabled: !page.loading && page.rows.length === 0
            text: i18n.translation("no_history")
        }

        BusyIndicator {
            anchors.centerIn: parent
            size: BusyIndicatorSize.Large
            running: page.loading && page.rows.length === 0
        }

        delegate: Item {
            id: row
            width: list.width
            readonly property bool isHeader: modelData.kind === "day"
            height: isHeader
                    ? (dayLabel.implicitHeight + Theme.paddingLarge)
                    : Math.max(card.implicitHeight, Theme.itemSizeMedium)

            readonly property string stateValue: String(modelData.state || "")
            readonly property var startDate: modelData.start
            readonly property var endDate: modelData.end
            readonly property bool ongoing: !!modelData.ongoing
            readonly property bool isZone: page.isZoneState(row.stateValue)
            readonly property string zoneIcon: page.zoneIconFor(row.stateValue)
            readonly property color accent: page.colorForState(row.stateValue)

            // Plain Label: SectionHeader offsets by horizontalPageMargin while
            // still using full parent width, which spills past the right edge.
            Label {
                id: dayLabel
                visible: row.isHeader
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Theme.horizontalPageMargin
                anchors.rightMargin: Theme.horizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                truncationMode: TruncationMode.Fade
                color: Theme.highlightColor
                font.pixelSize: Theme.fontSizeMedium
                text: String(modelData.day || "")
            }

            // Timeline rail
            Rectangle {
                id: rail
                visible: !row.isHeader
                anchors.top: index === 0 ? dot.verticalCenter : parent.top
                anchors.bottom: index === list.count - 1 ? dot.verticalCenter : parent.bottom
                x: Theme.horizontalPageMargin + Theme.paddingSmall
                width: Math.max(2, Math.round(Theme.paddingSmall / 2))
                color: Theme.rgba(Theme.secondaryColor, 0.4)
            }

            Rectangle {
                id: dot
                visible: !row.isHeader
                width: Theme.paddingMedium + Theme.paddingSmall
                height: width
                radius: width / 2
                anchors.horizontalCenter: rail.horizontalCenter
                anchors.top: card.top
                anchors.topMargin: Theme.paddingLarge
                color: row.accent
                border.width: 2
                border.color: Theme.rgba(Theme.primaryColor, 0.25)
            }

            Rectangle {
                id: card
                visible: !row.isHeader
                anchors.left: rail.right
                anchors.leftMargin: Theme.paddingMedium
                anchors.right: parent.right
                anchors.rightMargin: Theme.horizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                implicitHeight: contentCol.height + Theme.paddingMedium * 2
                radius: Theme.paddingMedium
                color: Theme.rgba(row.accent, Theme.colorScheme === Theme.LightOnDark
                                               ? 0.28 : 0.18)
                border.width: 1
                border.color: Theme.rgba(row.accent, 0.55)

                Row {
                    id: contentCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.leftMargin: Theme.paddingMedium
                    anchors.rightMargin: Theme.paddingMedium
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Theme.paddingMedium

                    MdiIcon {
                        visible: row.zoneIcon.length > 0
                        anchors.verticalCenter: parent.verticalCenter
                        mdiIcons: page.mdiIcons
                        name: row.zoneIcon
                        width: Theme.iconSizeSmall
                        height: width
                        iconColor: row.accent
                    }

                    Label {
                        width: Math.max(0, contentCol.width
                                        - (row.zoneIcon.length > 0
                                           ? Theme.iconSizeSmall + Theme.paddingMedium
                                           : 0))
                        anchors.verticalCenter: parent.verticalCenter
                        wrapMode: Text.Wrap
                        color: Theme.primaryColor
                        font.pixelSize: Theme.fontSizeSmall
                        text: page.formatPeriod(row.stateValue, row.startDate, row.endDate,
                                                row.ongoing)
                    }
                }
            }
        }

        VerticalScrollDecorator {}
    }

    Connections {
        target: dashboard
        onHistoryReady: {
            if (entityId !== page.entityId)
                return
            page.points = points
            page.rows = page.buildRows(points)
            page.loading = false
        }
    }

    onEntityIdChanged: page.refresh()
    onDashboardChanged: page.refresh()
    Component.onCompleted: page.refresh()

    function refresh() {
        page.points = []
        page.rows = []
        page.loading = true
        if (dashboard && page.entityId.length) {
            var startIso = page.rangeStart.toISOString()
            var endIso = page.rangeEnd.toISOString()
            dashboard.fetchHistoryRange([page.entityId], startIso, endIso)
        } else {
            page.loading = false
        }
    }

    function parseTime(stamp) {
        if (!stamp)
            return null
        if (stamp instanceof Date)
            return isNaN(stamp.getTime()) ? null : stamp
        var t = Date.parse(stamp)
        return isNaN(t) ? null : new Date(t)
    }

    function buildRows(src) {
        src = src || []
        var points = []
        for (var i = 0; i < src.length; ++i) {
            var t = page.parseTime(src[i].last_changed)
            if (!t)
                continue
            points.push({
                            "state": src[i].state,
                            "start": t
                        })
        }
        points.sort(function(a, b) { return a.start.getTime() - b.start.getTime() })

        var periods = []
        var rangeEnd = page.rangeEnd && !isNaN(page.rangeEnd.getTime())
                ? page.rangeEnd : new Date()
        for (var j = 0; j < points.length; ++j) {
            var start = points[j].start
            var end = (j + 1 < points.length) ? points[j + 1].start : rangeEnd
            if (!end || end < start)
                end = start
            periods.push({
                             "kind": "period",
                             "state": points[j].state,
                             "start": start,
                             "end": end,
                             "ongoing": (j + 1 >= points.length
                                         && Math.abs(end.getTime() - (new Date()).getTime()) < 2 * 60 * 1000)
                         })
        }
        periods.reverse()

        var rows = []
        var lastDay = ""
        for (var k = 0; k < periods.length; ++k) {
            var d = periods[k].start
            var key = d.getFullYear() + "-" + d.getMonth() + "-" + d.getDate()
            if (key !== lastDay) {
                rows.push({ "kind": "day", "day": page.dayLabel(d) })
                lastDay = key
            }
            rows.push(periods[k])
        }
        return rows
    }

    function dateTimeLabel(d) {
        if (!d || isNaN(d.getTime()))
            return "—"
        return Qt.formatDate(d, "yyyy-MM-dd") + " " + Qt.formatTime(d, "hh:mm")
    }

    function rangeLabel() {
        return page.dateTimeLabel(page.rangeStart) + " - " + page.dateTimeLabel(page.rangeEnd)
    }

    function openDateDialog(forStart) {
        var base = forStart ? page.rangeStart : page.rangeEnd
        var dialog = pageStack.push("Sailfish.Silica.DatePickerDialog", {
                                        date: base
                                    })
        dialog.accepted.connect(function() {
            var picked = dialog.date
            if (!picked || isNaN(picked.getTime()))
                return
            var current = forStart ? page.rangeStart : page.rangeEnd
            var merged = new Date(picked.getFullYear(), picked.getMonth(), picked.getDate(),
                                  current.getHours(), current.getMinutes(), 0, 0)
            if (forStart)
                page.rangeStart = merged
            else
                page.rangeEnd = merged
            page.pendingTimeForStart = forStart
            page.openTimeWhenActive = true
        })
    }

    function openTimeDialog(forStart) {
        var base = forStart ? page.rangeStart : page.rangeEnd
        var dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
                                        hour: base.getHours(),
                                        minute: base.getMinutes(),
                                        hourMode: DateTime.TwentyFourHours
                                    })
        dialog.accepted.connect(function() {
            var current = forStart ? page.rangeStart : page.rangeEnd
            var merged = new Date(current.getFullYear(), current.getMonth(), current.getDate(),
                                  dialog.hour, dialog.minute, 0, 0)
            if (forStart)
                page.rangeStart = merged
            else
                page.rangeEnd = merged
            if (page.rangeEnd < page.rangeStart) {
                var tmp = page.rangeStart
                page.rangeStart = page.rangeEnd
                page.rangeEnd = tmp
            }
        })
    }

    function prettyState(state) {
        if (page.dashboard && page.entityId.length)
            return page.dashboard.formatStateValue(page.entityId, String(state || ""))
        var s = String(state || "")
        if (!s.length)
            return i18n.translation("unknown")
        if (s === "unavailable")
            return i18n.translation("unavailable")
        if (s === "unknown")
            return i18n.translation("unknown")
        s = s.replace(/_/g, " ")
        return s.charAt(0).toUpperCase() + s.slice(1)
    }

    function sameDay(a, b) {
        return a.getFullYear() === b.getFullYear()
                && a.getMonth() === b.getMonth()
                && a.getDate() === b.getDate()
    }

    function dayLabel(d) {
        return Qt.formatDate(d, "d MMM")
    }

    function timeLabel(d) {
        return Qt.formatTime(d, "hh:mm")
    }

    function formatRange(start, end, ongoing) {
        if (!start)
            return ""
        // Day is shown by the section header; keep period rows to times only.
        var startPart = page.timeLabel(start)
        if (ongoing)
            return startPart + " - "
        if (!end)
            return startPart
        var endPart = page.timeLabel(end)
        if (!page.sameDay(start, end))
            endPart = page.dayLabel(end) + " " + endPart
        return startPart + " - " + endPart
    }

    function formatPeriod(state, start, end, ongoing) {
        return page.prettyState(state) + ": " + page.formatRange(start, end, ongoing)
    }

    function zoneEntityId(state) {
        var s = String(state || "")
        if (!s.length || s === "not_home" || s === "unavailable" || s === "unknown")
            return ""
        if (s === "home")
            return "zone.home"
        if (!dashboard)
            return "zone." + s
        var direct = "zone." + s
        var ent = dashboard.entity(direct)
        if (ent && (ent.state !== undefined || ent.entity_id))
            return direct
        var slug = "zone." + s.toLowerCase().replace(/ /g, "_")
        ent = dashboard.entity(slug)
        if (ent && (ent.state !== undefined || ent.entity_id))
            return slug
        var zones = dashboard.zones() || []
        for (var i = 0; i < zones.length; ++i) {
            var z = zones[i]
            if (!z)
                continue
            var id = String(z.entity_id || "")
            var attrs = z.attributes || {}
            var name = String(attrs.friendly_name || attrs.name || "")
            if (name === s || name.toLowerCase() === s.toLowerCase())
                return id
            if (id === direct || id === slug)
                return id
        }
        return slug
    }

    function isZoneState(state) {
        if (!dashboard)
            return false
        var id = page.zoneEntityId(state)
        if (!id.length)
            return false
        if (id === "zone.home")
            return true
        var ent = dashboard.entity(id)
        return !!(ent && (ent.state !== undefined || ent.entity_id))
    }

    function zoneIconFor(state) {
        var s = String(state || "")
        if (s === "home") {
            if (dashboard) {
                var homeIcon = dashboard.attribute("zone.home", "icon")
                if (homeIcon)
                    return String(homeIcon)
            }
            return "mdi:home"
        }
        if (s === "not_home")
            return "mdi:home-off"
        if (!page.isZoneState(s))
            return ""
        if (dashboard) {
            var icon = dashboard.attribute(page.zoneEntityId(s), "icon")
            if (icon)
                return String(icon)
        }
        return "mdi:map-marker-radius"
    }

    function colorForState(state) {
        var s = String(state || "").toLowerCase()
        if (s === "home" || s === "on" || s === "open" || s === "unlocked"
                || s === "active" || s === "playing" || s === "detected"
                || s === "occupied" || s === "wet" || s === "motion")
            return "#7CFC00"
        if (s === "not_home" || s === "off" || s === "closed" || s === "locked"
                || s === "idle" || s === "standby" || s === "clear" || s === "dry"
                || s === "empty")
            return "#FF5555"
        if (s === "unavailable" || s === "unknown")
            return Theme.secondaryColor
        if (page.isZoneState(state))
            return "#FFD700"
        // Stable tint from state text so categorical values stay distinct.
        var hash = 0
        for (var i = 0; i < s.length; ++i)
            hash = ((hash << 5) - hash) + s.charCodeAt(i)
        var hue = Math.abs(hash) % 360
        return Qt.hsla(hue / 360, 0.55, 0.45, 1)
    }
}
