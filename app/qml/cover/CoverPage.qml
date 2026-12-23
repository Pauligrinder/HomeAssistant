import QtQuick 2.6
import Sailfish.Silica 1.0
import "../dashboard"

CoverBackground {
    id: cover
    property var hassClient
    property var mdiIcons
    property int notificationCount: 0
    property string notificationTitle: ""
    property string notificationBody: ""
    property string notificationColor: "#03A9F4"
    property string notificationIcon: ""
    property bool showingNotification: notificationCount > 0
            && (notificationTitle.length > 0 || notificationBody.length > 0)
    property int coverPage: 0
    property int entitiesGen: 0
    property bool coverActionOdd: false
    property int locationTick: 0

    readonly property var sensors: hassClient ? hassClient.sensors : null
    readonly property var dashboard: hassClient ? hassClient.lovelace : null
    // Both URLs set → show which endpoint is active.
    readonly property bool dualEndpoint: !!(hassClient
            && String(hassClient.internalUrl || "").length
            && String(hassClient.externalUrl || "").length)
    readonly property string locationZone: {
        var _ = cover.locationTick
        if (!cover.sensors)
            return ""
        return cover.sensors.locationZone ? String(cover.sensors.locationZone) : ""
    }
    readonly property string locationZoneIcon: {
        var _ = cover.locationTick
        var zone = cover.locationZone
        if (cover.dashboard && zone.length) {
            var id = cover.zoneEntityId(zone)
            if (id.length) {
                var icon = cover.dashboard.attribute(id, "icon")
                if (icon && String(icon).length)
                    return String(icon)
            }
        }
        if (cover.sensors && cover.sensors.locationZoneIcon)
            return String(cover.sensors.locationZoneIcon)
        if (zone === "home")
            return "mdi:home"
        if (zone === "not_home")
            return "mdi:home-export-outline"
        if (zone.length)
            return "mdi:map-marker-radius"
        return "mdi:map-marker-question"
    }
    readonly property color locationZoneColor: {
        var zone = cover.locationZone
        if (zone === "home")
            return "#7CFC00"
        if (zone === "not_home" || !zone.length)
            return "#FF6B6B"
        return "#FFD54F"
    }
    readonly property string locationZoneLabel: {
        var _ = cover.locationTick
        var name = cover.prettyZoneName(cover.locationZone)
        if (cover.liveLocationActive)
            return "Live · " + name
        return name
    }
    readonly property string endpointIcon: {
        if (!cover.dualEndpoint || !hassClient)
            return ""
        return hassClient.usingInternalUrl ? "mdi:lan" : "mdi:cloud-outline"
    }

    readonly property var favorites: {
        var _ = cover.entitiesGen
        return (hassClient && hassClient.widget)
                ? (hassClient.widget.widgetEntities || [])
                : []
    }
    readonly property bool showingFavorites: !showingNotification
            && hassClient && hassClient.loggedIn
            && favorites.length > 0
    readonly property bool liveLocationButton: !!(cover.sensors
            && cover.sensors.coverLiveLocationButton)
    readonly property bool liveLocationActive: !!(cover.sensors
            && cover.sensors.liveLocationActive)
    // Lipstick only delivers taps to CoverAction (max two). More than two
    // favorites are shown one at a time so the left action can stay "toggle".
    // Live-location cover button also needs a slot, so keep one favorite/page.
    readonly property int itemsPerPage: (favorites.length > 2
                                         || cover.liveLocationButton) ? 1 : 2
    readonly property int pageCount: Math.max(1, Math.ceil(favorites.length / itemsPerPage))
    readonly property var pageEntities: {
        var all = favorites
        var start = coverPage * itemsPerPage
        var out = []
        for (var i = 0; i < itemsPerPage; ++i) {
            var idx = start + i
            if (idx >= all.length)
                break
            out.push(all[idx])
        }
        return out
    }
    readonly property var leftEntity: pageEntities.length > 0 ? pageEntities[0] : null
    readonly property var rightEntity: pageEntities.length > 1 ? pageEntities[1] : null
    readonly property string leftEntityId: leftEntity && leftEntity.entityId ? leftEntity.entityId : ""
    readonly property string leftToggleIcon: coverToggleIcon(leftEntity)
    readonly property string rightToggleIcon: coverToggleIcon(rightEntity)
    // Sensors have no service to call, so their action slot stays empty. It is
    // still laid out so a paired toggle or next-page button keeps its half.
    readonly property bool leftActionEnabled: !!leftEntity && !isSensor(leftEntity)
    readonly property bool rightActionEnabled: !!rightEntity && !isSensor(rightEntity)
    readonly property bool watermarkOn: favoriteEmphasized(leftEntity)
    readonly property string watermarkIconName: (leftEntity && leftEntity.icon) ? String(leftEntity.icon) : ""
    property string favoriteWatermarkPath: ""

    function isSensor(entity) {
        return !!entity && entity.kind === "sensor"
    }

    function prettyZoneName(state) {
        var s = String(state || "")
        if (!s.length)
            return hassClient && hassClient.loggedIn ? "Locating…" : "Not connected"
        if (s === "home")
            return "Home"
        if (s === "not_home")
            return "Away"
        return s.replace(/_/g, " ")
    }

    function zoneEntityId(state) {
        var s = String(state || "")
        if (!s.length || s === "not_home" || s === "unavailable" || s === "unknown")
            return ""
        if (s === "home")
            return "zone.home"
        if (!cover.dashboard)
            return "zone." + s
        var direct = "zone." + s
        var ent = cover.dashboard.entity(direct)
        if (ent && (ent.state !== undefined || ent.entity_id))
            return direct
        var slug = "zone." + s.toLowerCase().replace(/ /g, "_")
        ent = cover.dashboard.entity(slug)
        if (ent && (ent.state !== undefined || ent.entity_id))
            return slug
        var zones = cover.dashboard.zones() || []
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

    // Sensors and lit favorites get the stronger watermark, matching the widget.
    function favoriteEmphasized(entity) {
        if (!entity)
            return false
        if (isSensor(entity))
            return true
        return entity.kind !== "script" && entity.on === true
    }

    function formatSensorValue(value) {
        var n = Number(value)
        if (!isFinite(n))
            return ""
        if (Math.abs(n) >= 100)
            return String(Math.round(n))
        var shown = n.toFixed(2).replace(/\.?0+$/, "")
        return shown.length ? shown : "0"
    }

    function sensorLabel(entity) {
        var shown = cover.formatSensorValue(entity.graphNow)
        if (!shown.length && entity.state && entity.state !== "unknown"
                && entity.state !== "unavailable")
            shown = entity.state
        var unit = entity.graphUnit || ""
        if (!shown.length)
            return unit
        return unit ? (shown + " " + unit) : shown
    }

    function prettyEntityState(entity) {
        if (!entity)
            return ""
        var s = entity.state ? String(entity.state) : ""
        if (!s.length)
            return entity.on ? "On" : "Off"
        return s.charAt(0).toUpperCase() + s.slice(1).replace(/_/g, " ")
    }

    function favoriteStateLabel(entity) {
        if (!entity)
            return ""
        if (entity.available === false)
            return entity.state || "unavailable"
        if (entity.kind === "script" || entity.kind === "scene" || entity.kind === "button")
            return ""
        if (cover.isSensor(entity))
            return cover.sensorLabel(entity)
        if (entity.dimmable === true && entity.on)
            return "On · " + Math.round(Number(entity.brightnessPct) || 0) + "%"
        if (entity.kind === "climate")
            return entity.on ? cover.prettyEntityState(entity) : "Off"
        if (entity.kind === "lock" || entity.kind === "cover" || entity.kind === "valve"
                || entity.kind === "vacuum" || entity.kind === "media_player")
            return cover.prettyEntityState(entity)
        return entity.on ? "On" : "Off"
    }

    function favoriteName(entity) {
        if (!entity)
            return ""
        return entity.name || entity.entityId || ""
    }

    function coverToggleIcon(entity) {
        if (cover.isSensor(entity))
            return ""
        if (!entity || entity.available === false)
            return "image://theme/icon-cover-refresh"
        if (entity.kind === "script" || entity.kind === "scene" || entity.kind === "button")
            return "image://theme/icon-cover-play"
        if (entity.on)
            return "image://theme/icon-cover-pause"
        return "image://theme/icon-cover-play"
    }

    function favoriteWatermarkMdi(entity) {
        if (!entity)
            return ""
        var icon = entity.icon ? String(entity.icon) : ""
        if (entity.kind === "script")
            return icon.length ? icon : "mdi:script-text"
        if (entity.kind === "scene")
            return icon.length ? icon : "mdi:palette"
        if (entity.kind === "button")
            return icon.length ? icon : "mdi:gesture-tap-button"
        if (cover.isSensor(entity))
            return icon.length ? icon : "mdi:chart-line"
        if (entity.kind === "climate") {
            if (!icon.length)
                return entity.on === true ? "mdi:air-conditioner" : "mdi:fan-off"
            if (entity.on !== true && icon === "mdi:air-conditioner")
                return "mdi:fan-off"
            return icon
        }
        if (entity.kind === "lock") {
            if (entity.on === true)
                return icon.length ? icon : "mdi:lock"
            if (!icon.length || icon === "mdi:lock" || icon === "mdi:lock-outline")
                return "mdi:lock-open-variant"
            return icon
        }
        if (entity.kind === "cover") {
            if (entity.on === true)
                return icon.length ? icon : "mdi:window-open"
            return icon.length ? icon : "mdi:window-closed"
        }
        if (entity.kind === "fan") {
            if (entity.on === true)
                return icon.length ? icon : "mdi:fan"
            return icon.length ? icon : "mdi:fan-off"
        }
        if (entity.kind === "switch" || entity.kind === "input_boolean") {
            if (entity.on === true)
                return icon.length ? icon : "mdi:toggle-switch"
            return icon.length ? icon : "mdi:toggle-switch-off"
        }
        if (entity.kind === "vacuum")
            return icon.length ? icon : "mdi:robot-vacuum"
        if (entity.kind === "media_player") {
            if (entity.on === true)
                return icon.length ? icon : "mdi:play-circle"
            return icon.length ? icon : "mdi:pause-circle"
        }
        if (entity.on === true)
            return icon.length ? icon : "mdi:lightbulb"
        if (!icon.length)
            return "mdi:lightbulb-outline"
        if (icon.indexOf("-outline") >= 0 || icon.indexOf("-off") >= 0)
            return icon
        var outline = icon + "-outline"
        if (mdiIcons && mdiIcons.hasIcon && mdiIcons.hasIcon(outline))
            return outline
        return icon
    }

    function updateFavoriteWatermark() {
        if (!cover.showingFavorites || !mdiIcons || !mdiIcons.ready || !cover.leftEntity) {
            cover.favoriteWatermarkPath = ""
            return
        }
        var name = cover.favoriteWatermarkMdi(cover.leftEntity)
        var path = name.length ? mdiIcons.renderIconFile(name, String(Theme.primaryColor), 256) : ""
        cover.favoriteWatermarkPath = path || ""
    }

    function toggleFavorite(entity) {
        if (!entity || cover.isSensor(entity))
            return
        var entityId = entity.entityId
        if (!entityId || !hassClient || !hassClient.widget)
            return
        hassClient.widget.toggleLight(entityId)
        cover.coverActionOdd = !cover.coverActionOdd
    }

    function syncCoverPage() {
        var last = Math.max(0, pageCount - 1)
        if (coverPage > last)
            coverPage = last
    }

    function nextCoverPage() {
        coverPage = (coverPage + 1) % pageCount
    }

    function toggleLiveLocation() {
        if (!cover.sensors || !cover.liveLocationButton)
            return
        cover.sensors.toggleLiveLocation()
        cover.coverActionOdd = !cover.coverActionOdd
    }

    onPageCountChanged: syncCoverPage()
    onStatusChanged: {
        if (status === Cover.Active && hassClient && hassClient.widget && hassClient.loggedIn)
            hassClient.widget.refresh()
    }

    // With the live-location button taking the right action, page favorites
    // automatically when more than one is configured.
    Timer {
        interval: 5000
        repeat: true
        running: cover.status === Cover.Active
                 && cover.showingFavorites
                 && cover.liveLocationButton
                 && cover.pageCount > 1
        onTriggered: cover.nextCoverPage()
    }

    Connections {
        target: (hassClient && hassClient.widget) ? hassClient.widget : null
        onWidgetEntitiesChanged: cover.entitiesGen += 1
    }

    Connections {
        target: cover.sensors
        onLocationZoneChanged: cover.locationTick++
        onLastLocationTextChanged: cover.locationTick++
        onHomeOnInternalChanged: cover.locationTick++
        onLiveLocationActiveChanged: cover.locationTick++
        onCoverLiveLocationButtonChanged: cover.locationTick++
    }

    Connections {
        target: hassClient
        onUsingInternalUrlChanged: cover.locationTick++
        onInternalUrlChanged: cover.locationTick++
        onExternalUrlChanged: cover.locationTick++
        onLoggedInChanged: cover.locationTick++
    }

    Connections {
        target: cover.dashboard
        onStatesRevisionChanged: cover.locationTick++
    }

    Connections {
        target: mdiIcons
        onReadyChanged: cover.updateFavoriteWatermark()
    }

    onShowingFavoritesChanged: cover.updateFavoriteWatermark()
    onLeftEntityIdChanged: cover.updateFavoriteWatermark()
    onWatermarkOnChanged: cover.updateFavoriteWatermark()
    onWatermarkIconNameChanged: cover.updateFavoriteWatermark()

    // Required for the ambience wallpaper to remain visible behind the tint.
    transparent: true

    // Only notifications tint the cover. Otherwise it looks like every other app.
    // Use item opacity (not #AARRGGBB in a gradient) — cover gradients often
    // composite as opaque and completely hide the ambience.
    Rectangle {
        anchors.fill: parent
        visible: cover.showingNotification
        color: cover.notificationColor
        opacity: 0.72
    }

    // Default house watermark when idle: full cover height, half off the right edge.
    Item {
        id: houseWatermark
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.right
        width: height
        opacity: 0.22
        visible: !cover.showingNotification && !cover.showingFavorites
        z: 0

        Canvas {
            id: homeCanvas
            anchors.fill: parent
            antialiasing: true
            // Software target. The default is an OpenGL framebuffer, which
            // never completes on some hybris GPUs and freezes the window.
            renderTarget: Canvas.Image

            // Rounded-rect hole; used with destination-out for windows.
            function punchRoundRect(ctx, x, y, w, h, r) {
                if (r * 2 > w)
                    r = w * 0.5
                if (r * 2 > h)
                    r = h * 0.5
                ctx.beginPath()
                ctx.moveTo(x + r, y)
                ctx.lineTo(x + w - r, y)
                ctx.quadraticCurveTo(x + w, y, x + w, y + r)
                ctx.lineTo(x + w, y + h - r)
                ctx.quadraticCurveTo(x + w, y + h, x + w - r, y + h)
                ctx.lineTo(x + r, y + h)
                ctx.quadraticCurveTo(x, y + h, x, y + h - r)
                ctx.lineTo(x, y + r)
                ctx.quadraticCurveTo(x, y, x + r, y)
                ctx.closePath()
                ctx.fill()
            }

            onPaint: {
                var ctx = getContext("2d")
                var w = width
                var h = height
                ctx.clearRect(0, 0, w, h)

                // Design space is 100x100, mapped to fill the canvas.
                var s = Math.min(w, h) / 100
                var ox = (w - 100 * s) * 0.5
                var oy = (h - 100 * s) * 0.5
                function X(u) { return ox + u * s }
                function Y(v) { return oy + v * s }

                // Roof line (left eave 6,41 → peak 50,3) so the chimney sits on it.
                function roofY(x) {
                    return 41 + (3 - 41) * (x - 6) / (50 - 6)
                }

                var chimL = 25
                var chimR = 33.5
                var chimTop = 6.5

                ctx.fillStyle = String(Theme.primaryColor)
                ctx.strokeStyle = String(Theme.primaryColor)
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.lineWidth = Math.max(1.5, s * 1.15)

                ctx.beginPath()
                // Bottom-left, slightly rounded.
                ctx.moveTo(X(21), Y(97))
                ctx.quadraticCurveTo(X(16.5), Y(97), X(16.5), Y(92.5))
                ctx.lineTo(X(16.5), Y(41))
                ctx.lineTo(X(6), Y(41))
                ctx.lineTo(X(chimL), Y(roofY(chimL)))
                ctx.lineTo(X(chimL), Y(chimTop))
                ctx.lineTo(X(chimR), Y(chimTop))
                ctx.lineTo(X(chimR), Y(roofY(chimR)))
                ctx.lineTo(X(50), Y(3))
                ctx.lineTo(X(94), Y(41))
                ctx.lineTo(X(83.5), Y(41))
                ctx.lineTo(X(83.5), Y(92.5))
                ctx.quadraticCurveTo(X(83.5), Y(97), X(79), Y(97))
                // Arched door cut from the base.
                ctx.lineTo(X(58), Y(97))
                ctx.lineTo(X(58), Y(70))
                ctx.quadraticCurveTo(X(50), Y(62), X(42), Y(70))
                ctx.lineTo(X(42), Y(97))
                ctx.closePath()
                ctx.fill()
                ctx.stroke()

                // Portrait windows and a small gable light.
                ctx.globalCompositeOperation = "destination-out"
                punchRoundRect(ctx, X(23), Y(50), 11.5 * s, 16 * s, 2.4 * s)
                punchRoundRect(ctx, X(65.5), Y(50), 11.5 * s, 16 * s, 2.4 * s)
                ctx.beginPath()
                ctx.arc(X(50), Y(26.5), 4.6 * s, 0, Math.PI * 2)
                ctx.fill()
                ctx.globalCompositeOperation = "source-over"
            }

            Connections {
                target: Theme
                onPrimaryColorChanged: {
                    homeCanvas.requestPaint()
                    cover.updateFavoriteWatermark()
                }
            }

            Component.onCompleted: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
        }
    }

    // Notification icon watermark (drawn white for contrast on tinted cover).
    Image {
        id: iconWatermark
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.right
        width: height
        opacity: cover.showingFavorites && cover.watermarkOn ? 0.34 : 0.22
        visible: (cover.showingNotification && cover.notificationIcon.length > 0)
                 || (cover.showingFavorites && cover.favoriteWatermarkPath.length > 0)
        fillMode: Image.PreserveAspectFit
        cache: true
        z: 0
        property string path: {
            var icon = cover.showingNotification ? cover.notificationIcon
                                                 : cover.favoriteWatermarkPath
            if (!icon || icon.length === 0)
                return ""
            if (icon.indexOf("http://") === 0 || icon.indexOf("https://") === 0
                    || icon.indexOf("file://") === 0)
                return icon
            return "file://" + icon
        }
        property bool beenActive: false
        property bool textureLost: false
        onPathChanged: iconWatermark.applyPath()
        Component.onCompleted: {
            beenActive = Qt.application.state === Qt.ApplicationActive
            iconWatermark.applyPath()
        }
        function applyPath() {
            if (String(source) === path)
                return
            source = path
        }
        function reload() {
            if (!path.length)
                return
            restore.next = path
            source = ""
            restore.restart()
        }

        Timer {
            id: restore
            interval: 1
            property string next
            onTriggered: {
                if (next.length && String(iconWatermark.source).length === 0)
                    iconWatermark.source = next
                next = ""
            }
        }

        Connections {
            target: Qt.application
            onStateChanged: {
                if (Qt.application.state === Qt.ApplicationActive) {
                    if (iconWatermark.beenActive && iconWatermark.textureLost)
                        iconWatermark.reload()
                    else
                        iconWatermark.textureLost = false
                    iconWatermark.beenActive = true
                } else if (iconWatermark.beenActive) {
                    iconWatermark.textureLost = true
                }
            }
        }

        BusyIndicator {
            anchors.centerIn: parent
            running: iconWatermark.visible
                     && iconWatermark.path.length > 0
                     && iconWatermark.status !== Image.Ready
                     && iconWatermark.status !== Image.Error
            visible: running
            size: BusyIndicatorSize.Small
        }
    }

    // Idle status: instance name + zone (icon/color) + optional endpoint icon
    Column {
        anchors.centerIn: parent
        width: parent.width - Theme.paddingLarge * 2
        spacing: Theme.paddingSmall
        z: 1
        visible: !cover.showingNotification && !cover.showingFavorites

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            truncationMode: TruncationMode.Fade
            color: Theme.primaryColor
            text: hassClient && hassClient.instanceName.length > 0
                  ? hassClient.instanceName
                  : "Helmsman"
            font.pixelSize: Theme.fontSizeLarge
            font.bold: true
        }

        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Theme.paddingSmall

            MdiIcon {
                anchors.verticalCenter: parent.verticalCenter
                width: Theme.iconSizeSmall
                height: width
                mdiIcons: cover.mdiIcons
                name: cover.locationZoneIcon
                iconColor: cover.locationZoneColor
            }

            Label {
                anchors.verticalCenter: parent.verticalCenter
                color: cover.locationZoneColor
                font.pixelSize: Theme.fontSizeSmall
                font.bold: true
                text: cover.locationZoneLabel
            }
        }

        MdiIcon {
            anchors.horizontalCenter: parent.horizontalCenter
            width: Theme.iconSizeSmall
            height: width
            visible: cover.endpointIcon.length > 0
            mdiIcons: cover.mdiIcons
            name: cover.endpointIcon
            iconColor: Theme.secondaryColor
        }
    }

    // Latest notification content
    Column {
        anchors.centerIn: parent
        width: parent.width - Theme.paddingMedium * 2
        spacing: Theme.paddingSmall
        z: 1
        visible: cover.showingNotification

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            color: "white"
            text: cover.notificationTitle
            font.pixelSize: Theme.fontSizeMedium
            font.bold: true
            visible: cover.notificationTitle.length > 0
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            maximumLineCount: 4
            elide: Text.ElideRight
            color: "#F2FFFFFF"
            text: cover.notificationBody
            font.pixelSize: Theme.fontSizeExtraSmall
            visible: cover.notificationBody.length > 0
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            color: "#E6FFFFFF"
            font.pixelSize: Theme.fontSizeTiny
            font.bold: true
            visible: cover.notificationCount > 1
            text: cover.notificationCount === 2
                  ? "+ 1 notification"
                  : ("+ " + (cover.notificationCount - 1) + " notifications")
        }
    }

    Column {
        id: favoritesColumn
        visible: cover.showingFavorites
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.topMargin: Theme.paddingMedium
        anchors.leftMargin: Theme.paddingSmall
        anchors.rightMargin: Theme.paddingSmall
        anchors.bottomMargin: Theme.itemSizeSmall
        spacing: Theme.paddingSmall
        z: 1

        // One favorite: name in the middle, action is the left CoverAction.
        Column {
            visible: cover.pageEntities.length === 1
            width: parent.width
            spacing: Theme.paddingSmall

            Label {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                maximumLineCount: 3
                elide: Text.ElideRight
                color: Theme.primaryColor
                font.pixelSize: Theme.fontSizeMedium
                font.bold: cover.favoriteEmphasized(cover.leftEntity)
                text: cover.favoriteName(cover.leftEntity)
            }

            Label {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                color: Theme.secondaryColor
                font.pixelSize: Theme.fontSizeSmall
                visible: cover.favoriteStateLabel(cover.leftEntity).length > 0
                text: cover.favoriteStateLabel(cover.leftEntity)
            }
        }

        // Two favorites: columns sit above the left/right CoverAction buttons.
        Row {
            visible: cover.pageEntities.length >= 2
            width: parent.width
            spacing: Theme.paddingSmall

            Repeater {
                model: cover.pageEntities
                delegate: Column {
                    width: (favoritesColumn.width - Theme.paddingSmall) / 2
                    spacing: Theme.paddingSmall

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        maximumLineCount: 3
                        elide: Text.ElideRight
                        color: Theme.primaryColor
                        font.pixelSize: Theme.fontSizeSmall
                        font.bold: cover.favoriteEmphasized(modelData)
                        text: cover.favoriteName(modelData)
                    }

                    Label {
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        color: Theme.secondaryColor
                        font.pixelSize: Theme.fontSizeTiny
                        visible: cover.favoriteStateLabel(modelData).length > 0
                        text: cover.favoriteStateLabel(modelData)
                    }
                }
            }
        }

        Item {
            width: 1
            height: Theme.paddingSmall
            visible: cover.pageCount > 1
        }

        Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            visible: cover.pageCount > 1
            color: Theme.secondaryColor
            font.pixelSize: Theme.fontSizeTiny
            text: (cover.coverPage + 1) + " / " + cover.pageCount
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length >= 2
                 && (cover.leftActionEnabled || cover.rightActionEnabled) && !cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: cover.rightToggleIcon
            onTriggered: cover.toggleFavorite(cover.rightEntity)
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length >= 2
                 && (cover.leftActionEnabled || cover.rightActionEnabled) && cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: cover.rightToggleIcon
            onTriggered: cover.toggleFavorite(cover.rightEntity)
        }
    }

    // One favorite + live-location button: left toggles entity, right toggles live GPS.
    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1
                 && cover.liveLocationButton && !cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: cover.liveLocationActive
                        ? "image://theme/icon-cover-sync"
                        : "image://theme/icon-cover-location"
            onTriggered: cover.toggleLiveLocation()
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1
                 && cover.liveLocationButton && cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: cover.liveLocationActive
                        ? "image://theme/icon-cover-sync"
                        : "image://theme/icon-cover-location"
            onTriggered: cover.toggleLiveLocation()
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1 && cover.pageCount > 1
                 && !cover.liveLocationButton && !cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: "image://theme/icon-cover-next"
            onTriggered: cover.nextCoverPage()
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1 && cover.pageCount > 1
                 && !cover.liveLocationButton && cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
        CoverAction {
            iconSource: "image://theme/icon-cover-next"
            onTriggered: cover.nextCoverPage()
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1 && cover.pageCount === 1
                 && !cover.liveLocationButton
                 && cover.leftActionEnabled && !cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
    }

    CoverActionList {
        enabled: cover.showingFavorites && cover.pageEntities.length === 1 && cover.pageCount === 1
                 && !cover.liveLocationButton
                 && cover.leftActionEnabled && cover.coverActionOdd
        CoverAction {
            iconSource: cover.leftToggleIcon
            onTriggered: cover.toggleFavorite(cover.leftEntity)
        }
    }

    // No favorites (or notifications covering them): live location alone.
    CoverActionList {
        enabled: cover.liveLocationButton && !cover.showingFavorites && !cover.coverActionOdd
        CoverAction {
            iconSource: cover.liveLocationActive
                        ? "image://theme/icon-cover-sync"
                        : "image://theme/icon-cover-location"
            onTriggered: cover.toggleLiveLocation()
        }
    }

    CoverActionList {
        enabled: cover.liveLocationButton && !cover.showingFavorites && cover.coverActionOdd
        CoverAction {
            iconSource: cover.liveLocationActive
                        ? "image://theme/icon-cover-sync"
                        : "image://theme/icon-cover-location"
            onTriggered: cover.toggleLiveLocation()
        }
    }
}
