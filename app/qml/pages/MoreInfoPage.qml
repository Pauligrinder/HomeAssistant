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
    property int entityTick: 0
    readonly property int rev: (dashboard ? dashboard.statesRevision : 0) + entityTick
    readonly property string domain: dashboard ? dashboard.domainOf(entityId) : ""

    Connections {
        target: dashboard
        onEntityChanged: {
            if (entityId === page.entityId) {
                page.entityTick++
                page.refreshPicture()
            } else if (page.shownEntities[entityId]) {
                page.entityTick++
            }
        }
        onMediaCached: {
            if (path === page.picturePath)
                page.pictureUrl = fileUrl
        }
    }
    readonly property bool on: (dashboard && rev >= 0) ? dashboard.isOn(entityId) : false
    // CoverEntityFeature.SET_POSITION = 4, SET_TILT_POSITION = 128
    readonly property bool coverSupportsPosition: page.coverFeatureSupported(4)
            || page.coverAttrDefined("current_position")
    readonly property bool coverSupportsTilt: page.coverFeatureSupported(128)
            || page.coverAttrDefined("current_tilt_position")
    readonly property real latitude: page.locationLatitude()
    readonly property real longitude: page.locationLongitude()
    readonly property real locationRadius: page.locationAccuracy()
    readonly property bool hasLocation: isFinite(page.latitude) && isFinite(page.longitude)
                                        && Math.abs(page.latitude) <= 90
                                        && Math.abs(page.longitude) <= 180
                                        && !(page.latitude === 0 && page.longitude === 0)
    // Set in Helmsman settings: 0 minimal, 1 adds history, 2 adds times and
    // attributes, 3 adds the rest of the device and full light group controls.
    readonly property int detailsLevel: hassClient ? hassClient.detailsLevel : 0
    // These feed Repeaters. refreshLists() replaces them only when the ids
    // change, so a state update cannot rebuild a slider that is being dragged.
    property var lightGroupMembers: []
    property var compactMembers: []
    property var relatedControls: []
    property var relatedSensors: []
    property var relatedOther: []
    property var attributeKeys: []
    property var shownEntities: ({})
    readonly property string deviceId: (dashboard && page.rev >= 0 && page.entityId.length)
                                       ? String(dashboard.deviceIdFor(page.entityId) || "") : ""
    property int clockTick: 0
    property string pictureUrl: ""
    property string picturePath: ""
    readonly property bool hasPicture: page.pictureUrl.length > 0

    function entityPicturePath() {
        if (!dashboard || !page.entityId.length || page.rev < 0)
            return ""
        return dashboard.mediaPathOf(dashboard.attribute(page.entityId, "entity_picture")) || ""
    }

    function refreshPicture() {
        var path = page.entityPicturePath()
        page.picturePath = path
        if (!path.length) {
            page.pictureUrl = ""
            return
        }
        if (path.indexOf("data:") === 0) {
            page.pictureUrl = path
            return
        }
        if (!dashboard) {
            page.pictureUrl = ""
            return
        }
        var cached = dashboard.cachedMediaUrl(path)
        if (cached && cached.length)
            page.pictureUrl = cached
        else {
            page.pictureUrl = ""
            dashboard.prefetchMedia(path)
        }
    }

    Timer {
        interval: 30000
        running: page.status === PageStatus.Active
        repeat: true
        onTriggered: page.clockTick++
    }

    onEntityIdChanged: {
        page.refreshPicture()
        page.refreshLists()
    }
    onRevChanged: page.refreshLists()
    onDetailsLevelChanged: page.refreshLists()
    Component.onCompleted: {
        page.refreshPicture()
        page.refreshLists()
    }

    function refreshLists() {
        var lights = page.lightMemberIds(page.entityId)
        var members = page.compactMemberIds(page.entityId)
        var related = page.detailsLevel >= 3
                ? page.relatedIds(lights.concat(members)) : []
        page.lightGroupMembers = page.keepList(page.lightGroupMembers, lights)
        page.compactMembers = page.keepList(page.compactMembers, members)
        page.relatedControls = page.keepList(page.relatedControls,
                                             page.relatedBucket("controls", related))
        page.relatedSensors = page.keepList(page.relatedSensors,
                                            page.relatedBucket("sensors", related))
        page.relatedOther = page.keepList(page.relatedOther,
                                          page.relatedBucket("other", related))
        page.attributeKeys = page.keepList(page.attributeKeys,
                                           page.detailsLevel >= 2 ? page.attributeKeyList() : [])
        var shown = {}
        var all = lights.concat(members, related)
        for (var i = 0; i < all.length; ++i)
            shown[String(all[i])] = true
        page.shownEntities = shown
    }

    function keepList(current, next) {
        return JSON.stringify(current) === JSON.stringify(next) ? current : next
    }

    // Entities on the same device, minus the group members already listed.
    function relatedIds(skipIds) {
        if (!dashboard || !page.entityId.length)
            return []
        var skip = {}
        for (var i = 0; i < skipIds.length; ++i)
            skip[String(skipIds[i])] = true
        var related = dashboard.relatedEntities(page.entityId) || []
        var out = []
        for (var j = 0; j < related.length; ++j) {
            var id = String(related[j] || "")
            if (id.length && !skip[id])
                out.push(id)
        }
        return out
    }

    function relatedBucket(kind, all) {
        var out = []
        for (var i = 0; i < all.length; ++i) {
            var id = all[i]
            var domain = dashboard.domainOf(id)
            var control = dashboard.isToggleable(id)
                          || domain === "number" || domain === "input_number"
                          || domain === "select" || domain === "input_select"
            var sensor = domain === "sensor" || domain === "binary_sensor"
            if (kind === (control ? "controls" : (sensor ? "sensors" : "other")))
                out.push(id)
        }
        return out
    }

    // HA shows the level in place of "On", and next to "Open" for covers.
    function headerState() {
        if (!dashboard || page.rev < 0)
            return ""
        var state = dashboard.formatState(page.entityId)
        if (page.domain === "light" && page.on) {
            var level = Number(dashboard.attribute(page.entityId, "brightness"))
            if (isFinite(level) && level > 0)
                return Math.max(1, Math.round(level * 100 / 255)) + "%"
        }
        if (page.domain === "cover" || page.domain === "valve") {
            var position = dashboard.attribute(page.entityId, "current_position")
            if (position !== undefined && position !== null && Number(position) > 0)
                return state + " · " + Math.round(Number(position)) + "%"
        }
        return state
    }

    // Only for entities that are really turned on and off. The rest have
    // controls of their own in EntityControls.
    function powerButtonShown() {
        if (!dashboard || page.rev < 0)
            return false
        if (page.domain === "camera")
            return page.cameraPowerSupported()
        if (!dashboard.isToggleable(page.entityId))
            return false
        var features = Number(dashboard.attribute(page.entityId, "supported_features")) || 0
        switch (page.domain) {
        case "cover":
        case "valve":
        case "lock":
        case "vacuum":
        case "alarm_control_panel":
        case "siren":
        case "button":
        case "input_button":
            return false
        case "media_player":
            return (features & (page.on ? 256 : 128)) !== 0
        case "water_heater":
            return (features & 8) !== 0
        case "climate":
            var modes = dashboard.attribute(page.entityId, "hvac_modes") || []
            for (var i = 0; i < modes.length; ++i) {
                if (String(modes[i]) === "off")
                    return false
            }
            return (features & (page.on ? 128 : 256)) !== 0
        }
        return true
    }

    SilicaFlickable {
        id: flick
        anchors.fill: parent
        contentHeight: column.height + Theme.paddingLarge

        PullDownMenu {
            // Holds only what the page does not already show.
            visible: page.detailsLevel < 2 || page.domain === "camera"
                     || (page.detailsLevel < 3 && page.deviceId.length > 0)
            MenuItem {
                text: i18n.translation("history")
                visible: page.entityId.length > 0 && page.detailsLevel < 1
                onClicked: page.openHistory()
            }
            MenuItem {
                text: i18n.translation("details")
                visible: page.entityId.length > 0 && page.detailsLevel < 2
                onClicked: {
                    pageStack.push(Qt.resolvedUrl("EntityDetailsPage.qml"), {
                                       hassClient: page.hassClient,
                                       mdiIcons: page.mdiIcons,
                                       entityId: page.entityId
                                   })
                }
            }
            MenuItem {
                text: i18n.translation("device")
                visible: page.deviceId.length > 0 && page.detailsLevel < 3
                onClicked: page.openDevice()
            }
            MenuItem {
                text: i18n.translation("restart_stream")
                visible: page.domain === "camera"
                onClicked: {
                    if (dashboard && dashboard.cameraStream)
                        dashboard.cameraStream.restart()
                }
            }
        }

        VerticalScrollDecorator {}

        Column {
            id: column
            width: parent.width
            spacing: Theme.paddingMedium

            PageHeader {
                title: (dashboard && page.rev >= 0) ? dashboard.friendlyName(page.entityId) : page.entityId
            }

            Loader {
                width: parent.width
                active: page.domain === "camera"
                sourceComponent: streamComponent
            }

            Item {
                width: parent.width
                height: visible ? (page.hasPicture ? Theme.itemSizeExtraLarge
                                                   : Theme.itemSizeMedium) : 0
                visible: page.domain !== "camera"

                RoundedImage {
                    id: portrait
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Theme.itemSizeExtraLarge
                    height: width
                    visible: page.hasPicture
                    source: page.pictureUrl
                    fillMode: Image.PreserveAspectCrop
                    // Circular avatar, matching HA person more-info.
                    cornerRadius: width / 2
                    opacity: (dashboard && page.rev >= 0 && dashboard.isPending(page.entityId))
                             ? 0.55 : 1.0
                }

                MdiIcon {
                    id: icon
                    anchors.horizontalCenter: parent.horizontalCenter
                    visible: !page.hasPicture
                    mdiIcons: page.mdiIcons
                    name: (dashboard && page.rev >= 0) ? dashboard.entityIcon(page.entityId) : ""
                    iconColor: page.on ? Theme.highlightColor : Theme.primaryColor
                    width: Theme.iconSizeLarge
                    height: width
                    opacity: (dashboard && page.rev >= 0 && dashboard.isPending(page.entityId)) ? 0.55 : 1.0
                }
                PendingIndicator {
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    dashboard: page.dashboard
                    entityId: page.entityId
                    size: BusyIndicatorSize.Small
                }
            }

            Label {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Theme.horizontalPageMargin
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Theme.fontSizeLarge
                wrapMode: Text.Wrap
                visible: page.domain !== "script"
                text: page.headerState()
            }

            Label {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.margins: Theme.horizontalPageMargin
                horizontalAlignment: Text.AlignHCenter
                font.pixelSize: Theme.fontSizeExtraSmall
                color: Theme.secondaryColor
                wrapMode: Text.Wrap
                visible: text.length > 0
                text: page.relativeChanged()
            }

            Loader {
                width: parent.width
                active: page.detailsLevel >= 1
                visible: active
                sourceComponent: historyComponent
            }

            DetailItem {
                label: i18n.translation("last_changed")
                value: visible ? page.formatEntityTime("last_changed") : ""
                visible: page.detailsLevel >= 2
            }

            DetailItem {
                label: i18n.translation("last_updated")
                value: visible ? page.formatEntityTime("last_updated") : ""
                visible: page.detailsLevel >= 2
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: dashboard && page.rev >= 0 && page.domain === "media_player"
                         && dashboard.mediaPlayerCanBrowse(page.entityId)
                text: i18n.translation("browse_media")
                onClicked: {
                    pageStack.push(Qt.resolvedUrl("MediaBrowserPage.qml"), {
                                       hassClient: page.hassClient,
                                       mdiIcons: page.mdiIcons,
                                       entityId: page.entityId
                                   })
                }
            }

            Loader {
                id: mapLoader
                width: parent.width
                height: (active && status === Loader.Ready) ? Math.round(width * 0.7) : 0
                active: page.hasLocation
                source: Qt.resolvedUrl("../dashboard/EntityMap.qml")
                onLoaded: {
                    item.dashboard = Qt.binding(function() { return page.dashboard })
                    item.latitude = Qt.binding(function() { return page.latitude })
                    item.longitude = Qt.binding(function() { return page.longitude })
                    item.accuracy = Qt.binding(function() { return page.locationRadius })
                    item.autoFit = false
                    item.interactive = false
                    item.showZoomControls = false
                    item.markers = Qt.binding(function() { return page.mapMarkers() })
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: mapLoader.status === Loader.Ready
                    onClicked: {
                        pageStack.push(Qt.resolvedUrl("MapPage.qml"), {
                                           hassClient: page.hassClient,
                                           mdiIcons: page.mdiIcons,
                                           markers: page.mapMarkers(),
                                           latitude: page.latitude,
                                           longitude: page.longitude,
                                           zoom: 15,
                                           title: page.dashboard
                                                  ? page.dashboard.friendlyName(page.entityId)
                                                  : page.entityId,
                                           autoFit: false
                                       })
                    }
                }
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: page.powerButtonShown()
                text: {
                    if (page.domain === "script")
                        return i18n.translation("run")
                    return page.on ? i18n.translation("turn_off") : i18n.translation("turn_on")
                }
                onClicked: {
                    if (page.domain === "camera")
                        dashboard.callService("camera",
                                              page.on ? "turn_off" : "turn_on",
                                              {}, page.entityId)
                    else if (page.domain === "water_heater")
                        dashboard.callService("water_heater",
                                              page.on ? "turn_off" : "turn_on",
                                              {}, page.entityId)
                    else
                        dashboard.toggle(page.entityId)
                }
            }

            Loader {
                width: parent.width
                active: page.domain === "light"
                sourceComponent: lightControlsComp
                onLoaded: {
                    item.targetId = Qt.binding(function() { return page.entityId })
                    item.showMemberHeader = false
                }
            }

            SectionHeader {
                text: i18n.translation("lights")
                visible: page.lightGroupMembers.length > 0
            }

            Repeater {
                model: page.lightGroupMembers
                Loader {
                    width: column.width
                    property string memberId: String(modelData || "")
                    sourceComponent: lightControlsComp
                    onLoaded: {
                        item.targetId = Qt.binding(function() { return memberId })
                        item.showMemberHeader = true
                    }
                }
            }

            EntityControls {
                width: parent.width
                dashboard: page.dashboard
                mdiIcons: page.mdiIcons
                entityId: page.entityId
                rev: page.rev
            }

            Slider {
                id: coverSlider
                width: parent.width
                visible: page.domain === "cover" && page.coverSupportsPosition
                minimumValue: 0
                maximumValue: 100
                valueText: Math.round(value) + "%"
                label: i18n.translation("position")
                Binding {
                    target: coverSlider
                    property: "value"
                    when: !coverSlider.down
                    value: (dashboard && page.rev >= 0)
                           ? Number(dashboard.attribute(page.entityId, "current_position")) : 0
                }
                onReleased: dashboard.callService("cover", "set_cover_position",
                                                  { "position": Math.round(value) }, page.entityId)
            }

            Slider {
                id: coverTiltSlider
                width: parent.width
                visible: page.domain === "cover" && page.coverSupportsTilt
                minimumValue: 0
                maximumValue: 100
                valueText: Math.round(value) + "%"
                label: i18n.translation("tilt")
                Binding {
                    target: coverTiltSlider
                    property: "value"
                    when: !coverTiltSlider.down
                    value: (dashboard && page.rev >= 0)
                           ? Number(dashboard.attribute(page.entityId, "current_tilt_position")) : 0
                }
                onReleased: dashboard.callService("cover", "set_cover_tilt_position",
                                                  { "tilt_position": Math.round(value) },
                                                  page.entityId)
            }

            Slider {
                id: numberSlider
                width: parent.width
                visible: (page.domain === "number" || page.domain === "input_number")
                         && dashboard && page.rev >= 0
                minimumValue: page.numberBound("min", 0)
                maximumValue: page.numberBound("max", 100)
                stepSize: page.numberBound("step", 1)
                valueText: page.numberLabel(value)
                label: i18n.translation("value")
                Binding {
                    target: numberSlider
                    property: "value"
                    when: !numberSlider.down
                    value: (dashboard && page.rev >= 0)
                           ? Number(dashboard.entityState(page.entityId)) : 0
                }
                onReleased: dashboard.callService(page.domain, "set_value",
                                                  { "value": value }, page.entityId)
            }

            ComboBox {
                id: selectControl
                width: parent.width
                visible: (page.domain === "select" || page.domain === "input_select")
                         && dashboard && page.rev >= 0
                         && page.selectOptions.length > 0
                label: i18n.translation("select_option")
                description: (dashboard && page.rev >= 0)
                              ? dashboard.formatState(page.entityId) : ""
                currentIndex: page.selectOptions.indexOf(
                                  dashboard ? dashboard.entityState(page.entityId) : "")
                menu: ContextMenu {
                    Repeater {
                        model: page.selectOptions
                        MenuItem {
                            text: String(modelData)
                            onClicked: {
                                selectControl.currentIndex = index
                                dashboard.callService(page.domain, "select_option",
                                                      { "option": String(modelData) },
                                                      page.entityId)
                            }
                        }
                    }
                }
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: page.domain === "button" || page.domain === "input_button"
                text: i18n.translation("press")
                enabled: dashboard && page.rev >= 0
                onClicked: dashboard.callService(page.domain, "press", {}, page.entityId)
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: page.datetimeHasDate()
                text: page.datetimeDateLabel()
                onClicked: page.openDateHelper()
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: page.datetimeHasTime()
                text: page.datetimeTimeLabel()
                onClicked: page.openTimeHelper()
            }

            Repeater {
                model: page.compactMembers
                delegate: memberRow
            }

            SectionHeader {
                text: i18n.translation("controls")
                visible: page.relatedControls.length > 0
            }

            Repeater {
                model: page.relatedControls
                delegate: memberRow
            }

            SectionHeader {
                text: i18n.translation("sensors")
                visible: page.relatedSensors.length > 0
            }

            Repeater {
                model: page.relatedSensors
                delegate: memberRow
            }

            SectionHeader {
                text: i18n.translation("related")
                visible: page.relatedOther.length > 0
            }

            Repeater {
                model: page.relatedOther
                delegate: memberRow
            }

            SectionHeader {
                text: i18n.translation("attributes")
                visible: page.attributeKeys.length > 0
            }

            Repeater {
                model: page.attributeKeys
                DetailItem {
                    label: modelData
                    value: page.attributeText(modelData)
                }
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: page.detailsLevel >= 3 && page.deviceId.length > 0
                text: i18n.translation("device")
                onClicked: page.openDevice()
            }
        }
    }

    Component {
        id: historyComponent
        Column {
            spacing: Theme.paddingMedium

            HistoryGraph {
                width: parent.width
                dashboard: page.dashboard
                entityId: page.entityId
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                text: i18n.translation("history")
                onClicked: page.openHistory()
            }
        }
    }

    Component {
        id: streamComponent
        CameraStreamPlayer {
            width: parent.width
            stream: dashboard ? dashboard.cameraStream : null
            entityId: page.entityId
            active: page.status === PageStatus.Active
        }
    }

    Component {
        id: lightControlsComp
        Column {
            id: controls
            width: parent ? parent.width : Screen.width
            spacing: Theme.paddingSmall
            property string targetId: ""
            property bool showMemberHeader: false
            // Members of a light group stay a plain row unless everything is shown.
            readonly property bool full: !controls.showMemberHeader || page.detailsLevel >= 3
            readonly property int rev: page.rev
            readonly property int features: (dashboard && controls.rev >= 0 && controls.targetId.length)
                                            ? (Number(dashboard.attribute(controls.targetId,
                                                                          "supported_features")) || 0) : 0
            readonly property bool on: dashboard && controls.rev >= 0 && controls.targetId.length
                                      ? dashboard.isOn(controls.targetId) : false
            readonly property bool supportsBrightness: page.lightIsDimmable(controls.targetId)
            readonly property bool supportsColorTemp: page.lightHasColorTemp(controls.targetId)
            readonly property bool supportsColor: page.lightHasColor(controls.targetId)
            readonly property int minKelvin: page.lightColorTempMinK(controls.targetId)
            readonly property int maxKelvin: page.lightColorTempMaxK(controls.targetId)
            readonly property var favoriteColors: page.lightFavoriteColors(controls.targetId)
            property bool colorPaneTouched: false
            property string colorPane: ""
            readonly property string activeColorPane: {
                if (controls.colorPaneTouched)
                    return controls.colorPane
                if (controls.supportsColorTemp && !controls.supportsColor)
                    return "white"
                if (controls.supportsColor && !controls.supportsColorTemp)
                    return "color"
                if (!controls.supportsColorTemp && !controls.supportsColor)
                    return ""
                var mode = (dashboard && controls.rev >= 0 && controls.targetId.length)
                        ? String(dashboard.attribute(controls.targetId, "color_mode") || "") : ""
                return mode === "color_temp" ? "white" : "color"
            }
            onTargetIdChanged: controls.colorPaneTouched = false

            BackgroundItem {
                id: memberHeader
                width: parent.width
                height: visible ? Theme.itemSizeSmall : 0
                visible: controls.showMemberHeader && controls.targetId.length > 0
                onClicked: {
                    if (!controls.targetId.length || controls.targetId === page.entityId)
                        return
                    pageStack.push(Qt.resolvedUrl("MoreInfoPage.qml"), {
                                       hassClient: page.hassClient,
                                       mdiIcons: page.mdiIcons,
                                       entityId: controls.targetId
                                   })
                }

                Row {
                    anchors.fill: parent
                    anchors.leftMargin: Theme.horizontalPageMargin
                    anchors.rightMargin: Theme.horizontalPageMargin
                    spacing: Theme.paddingSmall

                    Item {
                        y: (parent.height - height) / 2
                        width: Theme.iconSizeSmall
                        height: Theme.iconSizeSmall

                        MdiIcon {
                            anchors.fill: parent
                            mdiIcons: page.mdiIcons
                            name: (dashboard && controls.rev >= 0 && controls.targetId.length)
                                  ? dashboard.entityIcon(controls.targetId) : ""
                            iconColor: controls.on ? Theme.highlightColor : Theme.primaryColor
                            width: Theme.iconSizeSmall
                            opacity: (dashboard && controls.rev >= 0 && controls.targetId.length
                                      && dashboard.isPending(controls.targetId)) ? 0.55 : 1.0
                        }

                        PendingIndicator {
                            anchors.centerIn: parent
                            dashboard: page.dashboard
                            entityId: controls.targetId
                        }
                    }

                    Label {
                        y: (parent.height - height) / 2
                        width: Math.max(0, parent.width - Theme.iconSizeSmall - Theme.paddingSmall
                                        - memberState.width - Theme.paddingSmall
                                        - memberToggle.width - Theme.paddingSmall)
                        text: (dashboard && controls.rev >= 0 && controls.targetId.length)
                              ? dashboard.friendlyName(controls.targetId) : controls.targetId
                        truncationMode: TruncationMode.Fade
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.primaryColor
                    }

                    Label {
                        id: memberState
                        y: (parent.height - height) / 2
                        width: Math.min(implicitWidth, parent.width * 0.35)
                        horizontalAlignment: Text.AlignRight
                        color: Theme.secondaryColor
                        font.pixelSize: Theme.fontSizeExtraSmall
                        truncationMode: TruncationMode.Fade
                        text: (dashboard && controls.rev >= 0 && controls.targetId.length)
                              ? dashboard.formatState(controls.targetId) : ""
                    }

                    Switch {
                        id: memberToggle
                        y: (parent.height - height) / 2
                        automaticCheck: false
                        checked: controls.on
                        onClicked: {
                            if (dashboard && controls.targetId.length)
                                dashboard.toggle(controls.targetId)
                        }
                    }
                }
            }

            Slider {
                id: brightness
                width: parent.width
                visible: controls.full && controls.supportsBrightness
                         && (controls.on || !controls.showMemberHeader)
                minimumValue: 0
                maximumValue: 100
                valueText: Math.round(value) + "%"
                label: i18n.translation("brightness")
                Binding {
                    target: brightness
                    property: "value"
                    when: !brightness.down
                    value: {
                        var b = (dashboard && controls.rev >= 0 && controls.targetId.length)
                                ? Number(dashboard.attribute(controls.targetId, "brightness")) : 0
                        return b ? Math.round(b * 100 / 255) : 0
                    }
                }
                onReleased: {
                    if (dashboard && controls.targetId.length)
                        dashboard.callService("light", "turn_on",
                                              { "brightness_pct": Math.round(value) },
                                              controls.targetId)
                }
            }

            Row {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                spacing: Theme.paddingMedium
                visible: controls.full && controls.on
                         && (controls.supportsColorTemp || controls.supportsColor)

                Button {
                    width: controls.supportsColor
                           ? (parent.width - Theme.paddingMedium) / 2 : parent.width
                    visible: controls.supportsColorTemp
                    text: i18n.translation("white")
                    color: controls.activeColorPane === "white" ? Theme.highlightColor
                                                                : Theme.primaryColor
                    onClicked: {
                        controls.colorPaneTouched = true
                        controls.colorPane = "white"
                    }
                }
                Button {
                    width: controls.supportsColorTemp
                           ? (parent.width - Theme.paddingMedium) / 2 : parent.width
                    visible: controls.supportsColor
                    text: i18n.translation("color")
                    color: controls.activeColorPane === "color" ? Theme.highlightColor
                                                                : Theme.primaryColor
                    onClicked: {
                        controls.colorPaneTouched = true
                        controls.colorPane = "color"
                    }
                }
            }

            Slider {
                id: temperature
                width: parent.width
                visible: controls.full && controls.supportsColorTemp && controls.on
                         && controls.activeColorPane === "white"
                minimumValue: controls.minKelvin
                maximumValue: controls.maxKelvin
                stepSize: 50
                valueText: Math.round(value) + " K"
                label: i18n.translation("temperature")

                Binding {
                    target: temperature
                    property: "value"
                    value: {
                        var k = page.lightCurrentKelvin(controls.targetId)
                        if (k <= 0)
                            return (temperature.minimumValue + temperature.maximumValue) / 2
                        return k
                    }
                    when: !temperature.down
                }

                onReleased: {
                    if (dashboard && controls.targetId.length)
                        dashboard.callService("light", "turn_on",
                                              { "color_temp_kelvin": Math.round(value) },
                                              controls.targetId)
                }
            }

            Slider {
                id: hueSlider
                width: parent.width
                visible: controls.full && controls.supportsColor && controls.on
                         && controls.activeColorPane === "color"
                minimumValue: 0
                maximumValue: 360
                stepSize: 1
                valueText: Math.round(value)
                label: i18n.translation("hue")
                // The handle and bar show the picked colour while dragging.
                color: Qt.hsva((value % 360) / 360, 1, 1, 1)
                highlightColor: color
                Binding {
                    target: hueSlider
                    property: "value"
                    when: !hueSlider.down
                    value: page.lightCurrentHue(controls.targetId)
                }
                onReleased: page.applyLightHs(controls.targetId, value, satSlider.value)
            }

            Slider {
                id: satSlider
                width: parent.width
                visible: controls.full && controls.supportsColor && controls.on
                         && controls.activeColorPane === "color"
                minimumValue: 0
                maximumValue: 100
                stepSize: 1
                valueText: Math.round(value) + "%"
                label: i18n.translation("saturation")
                color: Qt.hsva((hueSlider.value % 360) / 360, value / 100, 1, 1)
                highlightColor: color
                Binding {
                    target: satSlider
                    property: "value"
                    when: !satSlider.down
                    value: page.lightCurrentSaturation(controls.targetId)
                }
                onReleased: page.applyLightHs(controls.targetId, hueSlider.value, value)
            }

            Column {
                width: parent.width
                spacing: Theme.paddingSmall
                visible: controls.full && controls.on
                         && controls.favoriteColors.length > 0

                Repeater {
                    model: Math.ceil(controls.favoriteColors.length / 4)
                    Row {
                        id: favRow
                        property int rowIndex: index
                        anchors.horizontalCenter: parent.horizontalCenter
                        spacing: Theme.paddingSmall

                        Repeater {
                            model: 4
                            Rectangle {
                                readonly property int favIndex: favRow.rowIndex * 4 + index
                                readonly property var fav: favIndex < controls.favoriteColors.length
                                                          ? controls.favoriteColors[favIndex] : null
                                visible: !!fav
                                width: {
                                    var room = controls.width - 2 * Theme.horizontalPageMargin
                                               - 3 * Theme.paddingSmall
                                    return Math.max(Theme.iconSizeSmall, Math.floor(room / 8))
                                }
                                height: width
                                radius: Theme.paddingSmall
                                color: fav ? fav.swatch : "transparent"
                                border.width: fav && fav.light ? 1 : 0
                                border.color: "#80FFFFFF"

                                MouseArea {
                                    anchors.fill: parent
                                    enabled: !!fav
                                    onClicked: page.applyLightFavorite(controls.targetId, fav)
                                }
                            }
                        }
                    }
                }
            }

            ActionCombo {
                visible: controls.full && stableOptions.length > 0
                         && (controls.on || !controls.showMemberHeader)
                label: i18n.translation("effect")
                prettify: false
                options: (dashboard && controls.rev >= 0 && controls.targetId.length
                          && (controls.features & 4))
                         ? dashboard.attribute(controls.targetId, "effect_list") : []
                current: (dashboard && controls.rev >= 0 && controls.targetId.length)
                         ? String(dashboard.attribute(controls.targetId, "effect") || "") : ""
                onPicked: dashboard.callService("light", "turn_on", { "effect": option },
                                                controls.targetId)
            }

            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: !controls.showMemberHeader && (controls.features & 8) !== 0
                text: i18n.translation("flash")
                onClicked: dashboard.callService("light", "turn_on", { "flash": "short" },
                                                 controls.targetId)
            }
        }
    }

    Component {
        id: memberRow
        BackgroundItem {
            id: row
            width: column.width
            height: Theme.itemSizeSmall
            property string memberId: String(modelData || "")
            readonly property string memberDomain: (dashboard && row.memberId.length)
                                                  ? dashboard.domainOf(row.memberId) : ""
            readonly property bool coverMember: row.memberDomain === "cover"
                                                || row.memberDomain === "valve"
            readonly property bool pressMember: row.memberDomain === "button"
                                                || row.memberDomain === "input_button"
            readonly property bool runMember: row.memberDomain === "script"
                                              || row.memberDomain === "scene"
            readonly property bool toggleMember: !!(!row.coverMember && !row.pressMember
                                                    && !row.runMember
                                                    && dashboard && page.rev >= 0
                                                    && row.memberId.length
                                                    && dashboard.isToggleable(row.memberId))

            onClicked: {
                if (!row.memberId.length)
                    return
                pageStack.push(Qt.resolvedUrl("MoreInfoPage.qml"), {
                                   hassClient: page.hassClient,
                                   mdiIcons: page.mdiIcons,
                                   entityId: row.memberId
                               })
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: Theme.horizontalPageMargin
                anchors.rightMargin: Theme.horizontalPageMargin
                spacing: Theme.paddingSmall

                Label {
                    y: (parent.height - height) / 2
                    width: Math.max(0, parent.width - memberStateLabel.width - Theme.paddingSmall
                                    - (memberToggle.visible ? memberToggle.width + Theme.paddingSmall : 0)
                                    - (memberRun.visible ? memberRun.width + Theme.paddingSmall : 0)
                                    - (coverButtons.visible ? coverButtons.width + Theme.paddingSmall : 0))
                    text: (dashboard && page.rev >= 0 && row.memberId.length)
                          ? dashboard.friendlyName(row.memberId) : row.memberId
                    truncationMode: TruncationMode.Fade
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.primaryColor
                }

                Label {
                    id: memberStateLabel
                    y: (parent.height - height) / 2
                    width: Math.min(implicitWidth, row.width * 0.35)
                    horizontalAlignment: Text.AlignRight
                    text: (dashboard && page.rev >= 0 && row.memberId.length && !memberRun.visible)
                          ? dashboard.formatState(row.memberId) : ""
                    font.pixelSize: Theme.fontSizeExtraSmall
                    color: Theme.secondaryColor
                    truncationMode: TruncationMode.Fade
                }

                Row {
                    id: coverButtons
                    y: (parent.height - height) / 2
                    visible: row.coverMember
                    spacing: Theme.paddingSmall

                    IconButton {
                        width: Theme.iconSizeMedium
                        height: Theme.iconSizeMedium
                        icon.source: "image://theme/icon-m-up"
                        onClicked: {
                            if (dashboard && row.memberId.length)
                                dashboard.callService(row.memberDomain, "open_" + row.memberDomain,
                                                      {}, row.memberId)
                        }
                    }
                    IconButton {
                        width: Theme.iconSizeMedium
                        height: Theme.iconSizeMedium
                        icon.source: "image://theme/icon-m-down"
                        onClicked: {
                            if (dashboard && row.memberId.length)
                                dashboard.callService(row.memberDomain, "close_" + row.memberDomain,
                                                      {}, row.memberId)
                        }
                    }
                }

                Button {
                    id: memberRun
                    y: (parent.height - height) / 2
                    visible: row.pressMember || row.runMember
                    preferredWidth: Theme.buttonWidthExtraSmall
                    height: Theme.itemSizeExtraSmall
                    text: row.pressMember ? i18n.translation("press") : i18n.translation("run")
                    onClicked: {
                        if (dashboard && row.memberId.length)
                            dashboard.toggle(row.memberId)
                    }
                }

                Switch {
                    id: memberToggle
                    y: (parent.height - height) / 2
                    visible: row.toggleMember
                    automaticCheck: false
                    checked: (row.toggleMember && page.rev >= 0)
                             ? dashboard.isOn(row.memberId) : false
                    onClicked: {
                        if (dashboard && row.memberId.length)
                            dashboard.toggle(row.memberId)
                    }
                }
            }
        }
    }

    function compactMemberIds(groupId) {
        if (!dashboard || page.rev < 0 || !groupId)
            return []
        var domain = dashboard.domainOf(groupId)
        if (domain === "light")
            return []
        if (domain !== "group" && domain !== "cover" && domain !== "switch"
                && domain !== "fan" && domain !== "media_player")
            return []
        var ids = page.normalizeEntityIdList(dashboard.attribute(groupId, "entity_id"))
        var out = []
        var seen = {}
        for (var i = 0; i < ids.length; ++i) {
            var id = String(ids[i] || "")
            if (!id || id === groupId || seen[id])
                continue
            var st = dashboard.entity(id)
            if (!st || !st.state)
                continue
            seen[id] = true
            out.push(id)
        }
        return out
    }

    function numberBound(key, fallback) {
        if (!dashboard || page.rev < 0)
            return fallback
        var n = Number(dashboard.attribute(page.entityId, key))
        return isFinite(n) && (key !== "step" || n > 0) ? n : fallback
    }

    function coverAttrDefined(name) {
        if (!dashboard || page.rev < 0 || page.domain !== "cover")
            return false
        var value = dashboard.attribute(page.entityId, name)
        return value !== undefined && value !== null
    }

    function coverFeatureSupported(mask) {
        if (!dashboard || page.rev < 0 || page.domain !== "cover")
            return false
        var features = Number(dashboard.attribute(page.entityId, "supported_features"))
        return isFinite(features) && (features & mask) !== 0
    }

    function formatAttributeValue(key, val) {
        if (key === "brightness") {
            var b = Number(val)
            if (isFinite(b))
                return Math.round(b * 100 / 255) + "%"
        }
        return String(val)
    }

    function selectOptionList() {
        if (!dashboard || page.rev < 0
                || (page.domain !== "select" && page.domain !== "input_select"))
            return []
        var options = dashboard.attribute(page.entityId, "options")
        if (!options || typeof options.length !== "number")
            return []
        var out = []
        for (var i = 0; i < options.length; ++i)
            out.push(String(options[i]))
        return out
    }

    readonly property var selectOptions: page.selectOptionList()

    function cameraPowerSupported() {
        if (page.domain !== "camera" || !dashboard || page.rev < 0)
            return false
        var features = Number(dashboard.attribute(page.entityId, "supported_features"))
        return (features & 1) === 1
    }

    function lightSupportedColorModes(id) {
        if (!dashboard || page.rev < 0 || !id)
            return []
        var modes = dashboard.attribute(id, "supported_color_modes")
        if (!modes || !modes.length)
            return []
        var out = []
        for (var i = 0; i < modes.length; ++i) {
            var mode = String(modes[i] || "")
            if (mode.length)
                out.push(mode)
        }
        return out
    }

    function lightModesContain(id, wanted) {
        var modes = page.lightSupportedColorModes(id)
        for (var i = 0; i < wanted.length; ++i) {
            for (var j = 0; j < modes.length; ++j) {
                if (modes[j] === wanted[i])
                    return true
            }
        }
        return false
    }

    function lightIsDimmable(id) {
        if (!dashboard || page.rev < 0 || !id)
            return false
        var modes = page.lightSupportedColorModes(id)
        for (var i = 0; i < modes.length; ++i) {
            if (modes[i] !== "onoff")
                return true
        }
        var brightness = dashboard.attribute(id, "brightness")
        if (brightness !== undefined && brightness !== null && isFinite(Number(brightness)))
            return true
        var features = Number(dashboard.attribute(id, "supported_features"))
        return (features & 1) !== 0
    }

    function lightHasColorTemp(id) {
        if (!dashboard || page.rev < 0 || !id)
            return false
        if (page.lightModesContain(id, ["color_temp"]))
            return true
        var features = Number(dashboard.attribute(id, "supported_features"))
        return (features & 2) !== 0
    }

    function lightHasColor(id) {
        if (!dashboard || page.rev < 0 || !id)
            return false
        if (page.lightModesContain(id, ["hs", "xy", "rgb", "rgbw", "rgbww"]))
            return true
        var features = Number(dashboard.attribute(id, "supported_features"))
        return (features & 16) !== 0
    }

    function lightMiredsToKelvin(mireds) {
        var m = Number(mireds)
        if (!isFinite(m) || m <= 0)
            return 0
        return Math.max(1000, Math.min(10000, Math.round(1000000 / m)))
    }

    function lightColorTempRangeK(id) {
        var minK = 0
        var maxK = 0
        if (dashboard && page.rev >= 0 && id) {
            minK = Number(dashboard.attribute(id, "min_color_temp_kelvin"))
            maxK = Number(dashboard.attribute(id, "max_color_temp_kelvin"))
            if (!isFinite(minK) || minK <= 0 || !isFinite(maxK) || maxK <= 0) {
                var minMireds = Number(dashboard.attribute(id, "min_mireds"))
                var maxMireds = Number(dashboard.attribute(id, "max_mireds"))
                if ((!isFinite(minK) || minK <= 0) && isFinite(maxMireds) && maxMireds > 0)
                    minK = page.lightMiredsToKelvin(maxMireds)
                if ((!isFinite(maxK) || maxK <= 0) && isFinite(minMireds) && minMireds > 0)
                    maxK = page.lightMiredsToKelvin(minMireds)
            }
        }
        if (!isFinite(minK) || minK <= 0)
            minK = 2000
        if (!isFinite(maxK) || maxK <= 0)
            maxK = 6500
        if (minK > maxK) {
            var tmp = minK
            minK = maxK
            maxK = tmp
        }
        return { min: Math.round(minK), max: Math.round(maxK) }
    }

    function lightColorTempMinK(id) {
        return page.lightColorTempRangeK(id).min
    }

    function lightColorTempMaxK(id) {
        return page.lightColorTempRangeK(id).max
    }

    function lightCurrentKelvin(id) {
        if (!dashboard || page.rev < 0 || !id)
            return 0
        var k = Number(dashboard.attribute(id, "color_temp_kelvin"))
        if (isFinite(k) && k > 0)
            return Math.round(k)
        var mireds = Number(dashboard.attribute(id, "color_temp"))
        if (isFinite(mireds) && mireds > 0)
            return page.lightMiredsToKelvin(mireds)
        return 0
    }

    function lightCurrentRgb(id) {
        if (!dashboard || page.rev < 0 || !id)
            return null
        var rgb = dashboard.attribute(id, "rgb_color")
        if (rgb && rgb.length >= 3) {
            return {
                r: Math.max(0, Math.min(255, Math.round(Number(rgb[0]) || 0))),
                g: Math.max(0, Math.min(255, Math.round(Number(rgb[1]) || 0))),
                b: Math.max(0, Math.min(255, Math.round(Number(rgb[2]) || 0)))
            }
        }
        var hs = dashboard.attribute(id, "hs_color")
        if (!hs || hs.length < 2)
            return null
        var hue = ((Number(hs[0]) % 360) + 360) % 360
        var sat = Math.max(0, Math.min(100, Number(hs[1]))) / 100
        var c = sat
        var x = c * (1 - Math.abs((hue / 60) % 2 - 1))
        var r = 0, g = 0, b = 0
        if (hue < 60) { r = c; g = x }
        else if (hue < 120) { r = x; g = c }
        else if (hue < 180) { g = c; b = x }
        else if (hue < 240) { g = x; b = c }
        else if (hue < 300) { r = x; b = c }
        else { r = c; b = x }
        return {
            r: Math.round(r * 255),
            g: Math.round(g * 255),
            b: Math.round(b * 255)
        }
    }

    function normalizeEntityIdList(raw) {
        var out = []
        if (raw === undefined || raw === null)
            return out
        if (typeof raw === "string") {
            if (raw.length)
                out.push(raw)
            return out
        }
        if (!raw.length)
            return out
        for (var i = 0; i < raw.length; ++i) {
            var item = raw[i]
            if (item === undefined || item === null)
                continue
            if (typeof item === "string") {
                if (item.length)
                    out.push(item)
                continue
            }
            if (typeof item === "object") {
                var entity = String(item.entity || item.entity_id || "")
                if (entity.length)
                    out.push(entity)
            }
        }
        return out
    }

    function lightMemberIds(groupId) {
        if (!dashboard || page.rev < 0 || !groupId)
            return []
        if (dashboard.domainOf(groupId) !== "light")
            return []
        var ids = page.normalizeEntityIdList(dashboard.attribute(groupId, "entity_id"))
        var out = []
        var seen = {}
        for (var i = 0; i < ids.length; ++i) {
            var id = String(ids[i] || "")
            if (!id || id === groupId || seen[id])
                continue
            if (dashboard.domainOf(id) !== "light")
                continue
            var st = dashboard.entity(id)
            if (!st || !st.state)
                continue
            seen[id] = true
            out.push(id)
        }
        return out
    }

    function coordNumber(value) {
        if (value === undefined || value === null || value === "")
            return NaN
        var n = Number(value)
        return isFinite(n) ? n : NaN
    }

    function attributeNumber(name) {
        if (!dashboard || page.rev < 0)
            return NaN
        return page.coordNumber(dashboard.attribute(page.entityId, name))
    }

    function gpsPair() {
        if (!dashboard || page.rev < 0)
            return null
        var gps = dashboard.attribute(page.entityId, "gps")
        if (!gps || gps.length < 2)
            return null
        var lat = page.coordNumber(gps[0] !== undefined ? gps[0] : gps.latitude)
        var lon = page.coordNumber(gps[1] !== undefined ? gps[1] : gps.longitude)
        if (!isFinite(lat) || !isFinite(lon))
            return null
        return [lat, lon]
    }

    function locationLatitude() {
        var lat = page.attributeNumber("latitude")
        if (isFinite(lat))
            return lat
        var gps = page.gpsPair()
        return gps ? gps[0] : NaN
    }

    function locationLongitude() {
        var lon = page.attributeNumber("longitude")
        if (isFinite(lon))
            return lon
        var gps = page.gpsPair()
        return gps ? gps[1] : NaN
    }

    function locationAccuracy() {
        var radius = page.attributeNumber("radius")
        if (isFinite(radius) && radius > 0)
            return radius
        var accuracy = page.attributeNumber("gps_accuracy")
        if (isFinite(accuracy) && accuracy > 0)
            return accuracy
        return 0
    }

    function mapMarkers() {
        if (!page.hasLocation)
            return []
        var pic = ""
        var name = page.entityId
        if (dashboard && page.rev >= 0) {
            pic = dashboard.mediaPathOf(dashboard.attribute(page.entityId, "entity_picture")) || ""
            name = dashboard.friendlyName(page.entityId)
        }
        return [{
                    "id": page.entityId,
                    "lat": page.latitude,
                    "lon": page.longitude,
                    "name": name,
                    "picture": pic,
                    "accuracy": page.locationRadius
                }]
    }

    function attributeKeyList() {
        if (!dashboard || page.rev < 0)
            return []
        var st = dashboard.entity(page.entityId)
        var attrs = st && st.attributes ? st.attributes : {}
        var out = []
        for (var key in attrs) {
            if (typeof attrs[key] === "object" || key === "access_token" || key === "entity_picture")
                continue
            out.push(key)
        }
        return out
    }

    function attributeText(key) {
        if (!dashboard || page.rev < 0)
            return ""
        var val = dashboard.attribute(page.entityId, key)
        return (val === undefined || val === null) ? "" : page.formatAttributeValue(key, val)
    }

    function numberLabel(value) {
        var step = page.numberBound("step", 1)
        if (step < 1)
            return Number(value).toFixed(1)
        return String(Math.round(Number(value)))
    }

    function relativeChanged() {
        var tick = page.clockTick
        if (!dashboard || page.rev < 0 || !page.entityId.length)
            return ""
        var st = dashboard.entity(page.entityId)
        if (!st)
            return ""
        var d = page.parseEntityStamp(st.last_changed) || page.parseEntityStamp(st.last_updated)
        if (!d)
            return ""
        return Format.formatDate(d, Formatter.DurationElapsed) || ""
    }

    function datetimeFlag(key) {
        if (!dashboard || page.rev < 0)
            return false
        var value = dashboard.attribute(page.entityId, key)
        return value === true || value === "true" || value === 1
    }

    function datetimeHasDate() {
        if (page.domain === "date" || page.domain === "datetime")
            return true
        return page.domain === "input_datetime" && page.datetimeFlag("has_date")
    }

    function datetimeHasTime() {
        if (page.domain === "time" || page.domain === "datetime")
            return true
        return page.domain === "input_datetime" && page.datetimeFlag("has_time")
    }

    function twoDigits(n) {
        return ("0" + n).slice(-2)
    }

    function datetimeSplit() {
        var state = (dashboard && page.rev >= 0)
                ? String(dashboard.entityState(page.entityId) || "") : ""
        if (page.domain === "datetime") {
            // datetime entities report UTC, unlike the input_datetime helper.
            var when = page.parseEntityStamp(state)
            if (!when)
                return { date: "", time: "" }
            return {
                date: when.getFullYear() + "-" + page.twoDigits(when.getMonth() + 1)
                      + "-" + page.twoDigits(when.getDate()),
                time: page.twoDigits(when.getHours()) + ":" + page.twoDigits(when.getMinutes())
            }
        }
        var both = state.match(/^(\d{4}-\d{2}-\d{2})[ T](\d{2}:\d{2})/)
        if (both)
            return { date: both[1], time: both[2] }
        if (/^\d{4}-\d{2}-\d{2}/.test(state))
            return { date: state.substring(0, 10), time: "" }
        if (/^\d{2}:\d{2}/.test(state))
            return { date: "", time: state.substring(0, 5) }
        return { date: "", time: "" }
    }

    function datetimeDateLabel() {
        var parts = page.datetimeSplit()
        return parts.date.length ? parts.date : i18n.translation("date")
    }

    function datetimeTimeLabel() {
        var parts = page.datetimeSplit()
        return parts.time.length ? parts.time : i18n.translation("time")
    }

    function applyDatetime(dateStr, timeStr) {
        if (!dashboard)
            return
        if (page.domain === "date") {
            dashboard.callService("date", "set_value", { "date": dateStr }, page.entityId)
            return
        }
        if (page.domain === "time") {
            dashboard.callService("time", "set_value", { "time": timeStr }, page.entityId)
            return
        }
        if (page.domain === "datetime") {
            var now = new Date()
            var day = dateStr && dateStr.length
                    ? dateStr : now.getFullYear() + "-" + page.twoDigits(now.getMonth() + 1)
                                + "-" + page.twoDigits(now.getDate())
            dashboard.callService("datetime", "set_value", {
                                      "datetime": day + " " + (timeStr && timeStr.length
                                                               ? timeStr : "00:00:00")
                                  }, page.entityId)
            return
        }
        var data = {}
        if (page.datetimeHasDate() && dateStr && dateStr.length)
            data.date = dateStr
        if (page.datetimeHasTime() && timeStr && timeStr.length)
            data.time = timeStr
        dashboard.callService("input_datetime", "set_datetime", data, page.entityId)
    }

    function openDateHelper() {
        var parts = page.datetimeSplit()
        var base = parts.date.length ? new Date(parts.date + "T12:00:00") : new Date()
        var dialog = pageStack.push("Sailfish.Silica.DatePickerDialog", { date: base })
        dialog.accepted.connect(function() {
            var picked = dialog.date
            if (!picked || isNaN(picked.getTime()))
                return
            var month = ("0" + (picked.getMonth() + 1)).slice(-2)
            var day = ("0" + picked.getDate()).slice(-2)
            var time = page.datetimeSplit().time
            page.applyDatetime(picked.getFullYear() + "-" + month + "-" + day,
                               time.length ? time + ":00" : "")
        })
    }

    function openTimeHelper() {
        var parts = page.datetimeSplit()
        var hour = 0
        var minute = 0
        if (parts.time.length >= 4) {
            hour = Number(parts.time.substring(0, 2))
            minute = Number(parts.time.substring(3, 5))
        }
        var dialog = pageStack.push("Sailfish.Silica.TimePickerDialog", {
                                        hour: hour,
                                        minute: minute,
                                        hourMode: DateTime.TwentyFourHours
                                    })
        dialog.accepted.connect(function() {
            var hh = ("0" + dialog.hour).slice(-2)
            var mm = ("0" + dialog.minute).slice(-2)
            page.applyDatetime(page.datetimeSplit().date, hh + ":" + mm + ":00")
        })
    }

    function openHistory() {
        pageStack.push(Qt.resolvedUrl("HistoryTimelinePage.qml"), {
                           hassClient: page.hassClient,
                           mdiIcons: page.mdiIcons,
                           entityId: page.entityId
                       })
    }

    function openDevice() {
        if (!page.deviceId.length)
            return
        pageStack.push(Qt.resolvedUrl("HassWebViewPage.qml"), {
                           hassClient: page.hassClient,
                           startPath: "/config/devices/device/" + page.deviceId
                       })
    }

    function lightCurrentHue(id) {
        var hs = page.lightCurrentHs(id)
        return hs.h
    }

    function lightCurrentSaturation(id) {
        var hs = page.lightCurrentHs(id)
        return hs.s
    }

    function lightCurrentHs(id) {
        if (!dashboard || page.rev < 0 || !id)
            return { h: 0, s: 0 }
        var hs = dashboard.attribute(id, "hs_color")
        if (hs && hs.length >= 2 && isFinite(Number(hs[0])) && isFinite(Number(hs[1])))
            return { h: Number(hs[0]), s: Number(hs[1]) }
        return { h: 0, s: 0 }
    }

    function applyLightHs(id, hue, sat) {
        if (!dashboard || !id)
            return
        dashboard.callService("light", "turn_on", {
                                  "hs_color": [Math.round(hue), Math.max(0, Math.min(100, Math.round(sat)))]
                              }, id)
    }

    function applyLightFavorite(id, fav) {
        if (!dashboard || !id || !fav || !fav.payload)
            return
        dashboard.callService("light", "turn_on", fav.payload, id)
    }

    function lightFavoriteColors(id) {
        var stored = page.lightStoredFavorites(id)
        if (stored.length)
            return stored
        return page.lightDefaultFavorites(id)
    }

    function lightStoredFavorites(id) {
        if (!dashboard || !id)
            return []
        var record = dashboard.entityRecord(id)
        var options = record && record.options ? record.options : null
        var light = options && options.light ? options.light : null
        var raw = light ? light.favorite_colors : null
        if (!raw || !raw.length)
            return []
        var out = []
        for (var i = 0; i < raw.length; ++i) {
            var item = page.normalizeFavorite(raw[i])
            if (item)
                out.push(item)
        }
        return out
    }

    function lightDefaultFavorites(id) {
        var out = []
        var temp = page.lightHasColorTemp(id)
        var color = page.lightHasColor(id)
        var i
        if (temp) {
            var range = page.lightColorTempRangeK(id)
            for (i = 0; i < 4; ++i) {
                var kelvin = Math.round(range.min + (range.max - range.min) * i / 3)
                var warm = page.normalizeFavorite({ "color_temp_kelvin": kelvin })
                if (warm)
                    out.push(warm)
            }
        } else if (color) {
            var temps = [2000, 3500, 5000, 6500]
            for (i = 0; i < temps.length; ++i) {
                var rgb = page.kelvinToRgb(temps[i])
                var white = page.normalizeFavorite({ "rgb_color": [rgb.r, rgb.g, rgb.b] })
                if (white)
                    out.push(white)
            }
        }
        if (color) {
            var colors = [
                [127, 172, 255],
                [215, 150, 255],
                [255, 158, 243],
                [255, 110, 84]
            ]
            for (i = 0; i < colors.length; ++i) {
                var chip = page.normalizeFavorite({ "rgb_color": colors[i] })
                if (chip)
                    out.push(chip)
            }
        }
        return out
    }

    function normalizeFavorite(raw) {
        if (raw === undefined || raw === null)
            return null
        var payload = {}
        var rgb = null
        if (typeof raw === "number" || typeof raw === "string") {
            var kelvin = Number(raw)
            if (!isFinite(kelvin) || kelvin <= 0)
                return null
            payload.color_temp_kelvin = Math.round(kelvin)
            rgb = page.kelvinToRgb(kelvin)
        } else if (raw.color_temp_kelvin !== undefined && raw.color_temp_kelvin !== null) {
            payload.color_temp_kelvin = Math.round(Number(raw.color_temp_kelvin))
            rgb = page.kelvinToRgb(payload.color_temp_kelvin)
        } else if (raw.hs_color && raw.hs_color.length >= 2) {
            payload.hs_color = [Number(raw.hs_color[0]), Number(raw.hs_color[1])]
            rgb = page.hsToRgb(payload.hs_color[0], payload.hs_color[1])
        } else if (raw.rgb_color && raw.rgb_color.length >= 3) {
            payload.rgb_color = [Number(raw.rgb_color[0]), Number(raw.rgb_color[1]),
                                 Number(raw.rgb_color[2])]
            rgb = { r: payload.rgb_color[0], g: payload.rgb_color[1], b: payload.rgb_color[2] }
        } else if (raw.rgbw_color && raw.rgbw_color.length >= 3) {
            payload.rgbw_color = raw.rgbw_color
            rgb = { r: Number(raw.rgbw_color[0]), g: Number(raw.rgbw_color[1]),
                    b: Number(raw.rgbw_color[2]) }
        } else if (raw.rgbww_color && raw.rgbww_color.length >= 3) {
            payload.rgbww_color = raw.rgbww_color
            rgb = { r: Number(raw.rgbww_color[0]), g: Number(raw.rgbww_color[1]),
                    b: Number(raw.rgbww_color[2]) }
        } else {
            return null
        }
        if (!rgb)
            return null
        return {
            payload: payload,
            swatch: page.rgbCss(rgb),
            light: rgb.r > 230 && rgb.g > 230 && rgb.b > 230
        }
    }

    function hsToRgb(hue, sat) {
        var h = ((Number(hue) % 360) + 360) % 360
        var s = Math.max(0, Math.min(100, Number(sat))) / 100
        var c = s
        var x = c * (1 - Math.abs((h / 60) % 2 - 1))
        var r = 0, g = 0, b = 0
        if (h < 60) { r = c; g = x }
        else if (h < 120) { r = x; g = c }
        else if (h < 180) { g = c; b = x }
        else if (h < 240) { g = x; b = c }
        else if (h < 300) { r = x; b = c }
        else { r = c; b = x }
        return { r: Math.round(r * 255), g: Math.round(g * 255), b: Math.round(b * 255) }
    }

    function kelvinToRgb(kelvin) {
        var temp = Math.max(1000, Math.min(40000, Number(kelvin))) / 100
        var r, g, b
        if (temp <= 66) {
            r = 255
            g = temp <= 2 ? 0 : 99.4708025861 * Math.log(temp) - 161.1195681661
            b = temp <= 19 ? 0 : 138.5177312231 * Math.log(temp - 10) - 305.0447927307
        } else {
            r = 329.698727446 * Math.pow(temp - 60, -0.1332047592)
            g = 288.1221695283 * Math.pow(temp - 60, -0.0755148492)
            b = 255
        }
        return {
            r: Math.max(0, Math.min(255, Math.round(r))),
            g: Math.max(0, Math.min(255, Math.round(g))),
            b: Math.max(0, Math.min(255, Math.round(b)))
        }
    }

    function rgbCss(rgb) {
        function hex(n) {
            var v = Math.max(0, Math.min(255, Math.round(Number(n) || 0)))
            var s = v.toString(16)
            return s.length < 2 ? "0" + s : s
        }
        return "#" + hex(rgb.r) + hex(rgb.g) + hex(rgb.b)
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
}
