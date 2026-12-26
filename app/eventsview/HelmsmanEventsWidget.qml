import QtQuick 2.6
import Sailfish.Silica 1.0
import Nemo.DBus 2.0
import "i18n.js" as I18n

Item {
    id: root

    function translation(key) {
        return I18n.text(key)
    }

    // The events view loader only sets the width, and takes its height from
    // implicitHeight, so the widget has to report its content height there.
    width: parent ? parent.width : Screen.width
    implicitWidth: width
    implicitHeight: column.height
    height: implicitHeight

    property bool active: visible && eventsViewVisible
    // Bumped after the process returns from the background, so watermark
    // images decode again. The first time the widget is shown is not a resume.
    property int imageEpoch: 0
    property bool textureLost: false
    property bool beenActive: false
    property bool expanded: false
    property int collapsedCount: 2

    property var entities: []
    property string lastPayload: ""
    property string errorText: translation("widget_needs_app")
    property bool appRunning: false

    // Card whose brightness / color / temperature controls are open.
    property string adjustEntityId: ""
    property bool adjustingSlider: false
    // Script card whose Run/Cancel row is open.
    property string scriptEntityId: ""

    readonly property var notificationEntities: {
        var out = []
        var src = root.entities || []
        for (var i = 0; i < src.length; ++i) {
            if (src[i] && src[i].kind === "notification")
                out.push(src[i])
        }
        return out
    }
    readonly property var favoriteEntities: {
        var out = []
        var src = root.entities || []
        for (var i = 0; i < src.length; ++i) {
            if (src[i] && src[i].kind !== "notification")
                out.push(src[i])
        }
        return out
    }
    readonly property var visibleEntities: root.notificationEntities.concat(root.favoriteEntities)

    readonly property var colorSwatches: [
        { "r": 255, "g": 0, "b": 0 },
        { "r": 255, "g": 128, "b": 0 },
        { "r": 255, "g": 220, "b": 0 },
        { "r": 0, "g": 200, "b": 0 },
        { "r": 0, "g": 200, "b": 220 },
        { "r": 0, "g": 80, "b": 255 },
        { "r": 140, "g": 0, "b": 255 },
        { "r": 255, "g": 0, "b": 160 }
    ]

    function parseEntities(payload) {
        root.appRunning = true
        var next = payload || ""
        if (next === root.lastPayload)
            return
        root.lastPayload = next
        if (!next.length) {
            root.entities = []
            root.errorText = ""
            return
        }
        try {
            var parsed = JSON.parse(next)
            if (parsed instanceof Array) {
                root.entities = parsed
                root.errorText = ""
            } else {
                root.entities = []
                root.errorText = translation("invalid_widget_data")
            }
        } catch (e) {
            root.entities = []
            root.errorText = translation("widget_unavailable")
        }
    }

    function stateLabel(entity) {
        if (!entity)
            return ""
        if (entity.available === false)
            return entity.state || "unavailable"
        if (entity.kind === "script")
            return ""
        if (entity.kind === "notification")
            return entity.state || ""
        if (entity.kind === "climate")
            return root.climateLabel(entity)
        if (entity.kind === "graph" || entity.kind === "sensor")
            return root.graphLabel(entity)
        if (entity.dimmable === true && entity.on === true)
            return translation("on_percent").arg(Math.round(Number(entity.brightnessPct) || 0))
        return entity.on === true ? translation("on") : translation("off")
    }

    function formatGraphValue(value) {
        var n = Number(value)
        if (!isFinite(n))
            return ""
        if (Math.abs(n) >= 100)
            return String(Math.round(n))
        var shown = n.toFixed(2).replace(/\.?0+$/, "")
        return shown.length ? shown : "0"
    }

    function graphLabel(entity) {
        if (!entity)
            return ""
        if (entity.available === false)
            return entity.state || "unavailable"
        var shown = root.formatGraphValue(entity.graphNow)
        if (!shown.length && entity.state && entity.state !== "unknown"
                && entity.state !== "unavailable")
            shown = entity.state
        var unit = entity.graphUnit || ""
        if (!shown.length)
            return unit
        return unit ? (shown + " " + unit) : shown
    }

    function formatTemp(entity) {
        if (!entity)
            return ""
        var t = Number(entity.targetTemp)
        if (!isFinite(t))
            t = Number(entity.currentTemp)
        if (!isFinite(t))
            return ""
        var step = Number(entity.tempStep) || 0.5
        var shown = step < 1
                    ? (Math.round(t / step) * step).toFixed(1).replace(/\.0$/, "")
                    : String(Math.round(t))
        return shown + (entity.tempUnit || "°")
    }

    function climateLabel(entity) {
        if (!entity || entity.on !== true)
            return translation("off")
        var mode = entity.hvacMode || entity.state || ""
        var label = ""
        if (mode === "fan_only")
            label = translation("fan")
        else if (mode === "heat_cool")
            label = translation("heat_cool")
        else if (mode === "off")
            return translation("off")
        else if (!mode)
            label = translation("on")
        else
            label = mode.charAt(0).toUpperCase() + mode.slice(1)
        var temp = entity.supportsTargetTemp === true ? root.formatTemp(entity) : ""
        return temp ? (label + " · " + temp) : label
    }

    function hvacSupported(entity, mode) {
        if (!entity)
            return false
        var modes = entity.hvacModes
        if (!modes || modes.length === 0)
            return true
        for (var i = 0; i < modes.length; ++i) {
            if (modes[i] === mode)
                return true
        }
        return false
    }

    function acLevelMode(levels, level) {
        if (!levels || level < 1 || level > levels.length)
            return ""
        var mode = levels[level - 1]
        return mode ? String(mode) : ""
    }

    function acHasLevels(levels) {
        if (!levels)
            return false
        for (var i = 0; i < levels.length; ++i) {
            if (levels[i])
                return true
        }
        return false
    }

    // Repaint the card straight away; the app confirms with EntitiesChanged.
    function patchEntity(entityId, patch) {
        var next = []
        for (var i = 0; i < root.entities.length; ++i) {
            var item = root.entities[i]
            if (item.entityId !== entityId) {
                next.push(item)
                continue
            }
            var copy = {}
            for (var key in item)
                copy[key] = item[key]
            for (var field in patch)
                copy[field] = patch[field]
            next.push(copy)
        }
        root.entities = next
    }

    function toggleLight(entity) {
        if (!entity || entity.available === false)
            return
        if (entity.kind === "script" || entity.kind === "graph" || entity.kind === "sensor")
            return
        if (entity.kind === "climate") {
            var climateOn = !(entity.on === true)
            var climatePatch = { "on": climateOn }
            if (!climateOn) {
                climatePatch.state = "off"
                climatePatch.hvacMode = "off"
            }
            root.patchEntity(entity.entityId, climatePatch)
            widgetIface.call("ToggleLight", [entity.entityId])
            return
        }
        var on = !(entity.on === true)
        root.patchEntity(entity.entityId,
                         { "on": on,
                           "state": on ? "on" : "off",
                           "brightnessPct": on ? (Number(entity.brightnessPct) || 100) : 0 })
        widgetIface.call("ToggleLight", [entity.entityId])
    }

    function runScript(entity) {
        if (!entity || entity.available === false)
            return
        widgetIface.call("RunScript", [entity.entityId])
        root.scriptEntityId = ""
    }

    function cancelScript(entity) {
        if (!entity || entity.available === false)
            return
        widgetIface.call("CancelScript", [entity.entityId])
        root.scriptEntityId = ""
    }

    function activateNotification(entity) {
        if (!entity)
            return
        widgetIface.call("DismissNotification", [entity.entityId])
        widgetIface.call("OpenApp", [])
    }

    function activateNotificationAction(entity, action) {
        if (!entity || !action)
            return
        var actionId = String(action.action || "")
        var uri = String(action.uri || "")
        if (uri.length || actionId.toUpperCase() === "URI") {
            if (!uri.length) {
                console.log("Helmsman: URI notification action has no URI")
            } else if (Qt.openUrlExternally(uri)) {
                widgetIface.call("DismissNotification", [entity.entityId])
            } else {
                console.log("Helmsman: failed to open notification action URI", uri)
            }
            return
        }
        if (!actionId.length)
            return
        widgetIface.call("FireNotificationAction",
                         [actionId, String(entity.tag || "")],
                         function(sent) {
                             if (sent)
                                 widgetIface.call("DismissNotification", [entity.entityId])
                         },
                         function(error) {
                             console.log("Helmsman: notification action failed", error)
                         })
    }

    function activateCard(entity) {
        if (!entity || entity.available === false)
            return
        if (entity.kind === "notification") {
            root.activateNotification(entity)
            return
        }
        if (entity.kind === "script") {
            root.adjustEntityId = ""
            root.scriptEntityId = root.scriptEntityId === entity.entityId
                    ? ""
                    : entity.entityId
            return
        }
        if (entity.kind === "graph" || entity.kind === "sensor")
            return
        root.scriptEntityId = ""
        root.toggleLight(entity)
    }

    function setBrightness(entity, pct) {
        if (!entity || entity.available === false)
            return
        pct = Math.max(0, Math.min(100, Math.round(pct)))
        root.patchEntity(entity.entityId,
                         { "on": pct > 0,
                           "state": pct > 0 ? "on" : "off",
                           "brightnessPct": pct })
        widgetIface.call("SetBrightnessPct", [entity.entityId, pct])
    }

    function setColorTemp(entity, kelvin) {
        if (!entity || entity.available === false)
            return
        kelvin = Math.round(kelvin)
        root.patchEntity(entity.entityId,
                         { "on": true,
                           "state": "on",
                           "colorTempKelvin": kelvin,
                           "colorMode": "color_temp" })
        widgetIface.call("SetColorTempKelvin", [entity.entityId, kelvin])
    }

    function setRgbColor(entity, r, g, b) {
        if (!entity || entity.available === false)
            return
        root.patchEntity(entity.entityId,
                         { "on": true,
                           "state": "on",
                           "rgbR": r,
                           "rgbG": g,
                           "rgbB": b,
                           "colorMode": "rgb" })
        widgetIface.call("SetRgbColor", [entity.entityId, r, g, b])
    }

    function setHvacMode(entity, mode) {
        if (!entity || entity.available === false)
            return
        root.patchEntity(entity.entityId,
                         { "on": mode !== "off",
                           "state": mode,
                           "hvacMode": mode })
        widgetIface.call("SetHvacMode", [entity.entityId, mode])
    }

    function setFanLevel(entity, level) {
        if (!entity || entity.available === false)
            return
        if (level === 0) {
            if (!entity.fanAutoMode)
                return
        } else if (!root.acLevelMode(entity.fanLevels, level)) {
            return
        }
        root.patchEntity(entity.entityId,
                         { "fanLevel": level > 0 ? level : 0,
                           "fanIsAuto": level === 0,
                           "on": true })
        widgetIface.call("SetFanLevel", [entity.entityId, level])
    }

    function setVaneVertical(entity, level) {
        if (!entity || entity.available === false)
            return
        if (level === 0) {
            if (!entity.vaneVerticalAutoMode)
                return
        } else if (level < 0) {
            if (!entity.vaneVerticalSwingMode)
                return
        } else if (!root.acLevelMode(entity.vaneVerticalLevels, level)) {
            return
        }
        root.patchEntity(entity.entityId,
                         { "vaneVertical": level > 0 ? level : 0,
                           "vaneVerticalIsAuto": level === 0,
                           "vaneVerticalIsSwing": level < 0 })
        widgetIface.call("SetVaneVertical", [entity.entityId, level])
    }

    function setVaneHorizontal(entity, level) {
        if (!entity || entity.available === false)
            return
        if (level === 0) {
            if (!entity.vaneHorizontalAutoMode)
                return
        } else if (level < 0) {
            if (!entity.vaneHorizontalSwingMode)
                return
        } else if (!root.acLevelMode(entity.vaneHorizontalLevels, level)) {
            return
        }
        root.patchEntity(entity.entityId,
                         { "vaneHorizontal": level > 0 ? level : 0,
                           "vaneHorizontalIsAuto": level === 0,
                           "vaneHorizontalIsSwing": level < 0 })
        widgetIface.call("SetVaneHorizontal", [entity.entityId, level])
    }

    function setTargetTemp(entity, temp) {
        if (!entity || entity.available === false)
            return
        if (entity.supportsTargetTemp !== true)
            return
        var minT = Number(entity.minTemp)
        var maxT = Number(entity.maxTemp)
        temp = Number(temp)
        if (!isFinite(temp))
            return
        if (isFinite(minT) && isFinite(maxT) && maxT > minT)
            temp = Math.max(minT, Math.min(maxT, temp))
        root.patchEntity(entity.entityId,
                         { "targetTemp": temp, "on": true })
        widgetIface.call("SetTargetTemp", [entity.entityId, temp + 0.0])
    }

    function colorSwatchSelected(entity, swatch) {
        if (!entity || entity.colorMode === "color_temp")
            return false
        var er = Number(entity.rgbR)
        var eg = Number(entity.rgbG)
        var eb = Number(entity.rgbB)
        if (er < 0 || eg < 0 || eb < 0)
            return false
        return Math.abs(er - swatch.r) < 40
                && Math.abs(eg - swatch.g) < 40
                && Math.abs(eb - swatch.b) < 40
    }

    function hasAdjusters(entity) {
        if (!entity || entity.kind === "script" || entity.kind === "notification"
                || entity.kind === "graph" || entity.kind === "sensor")
            return false
        return entity.dimmable === true
                || entity.supportsColor === true
                || entity.supportsColorTemp === true
                || entity.kind === "climate"
    }

    function toggleAdjusters(entity) {
        if (!entity || entity.available === false || !root.hasAdjusters(entity))
            return
        root.scriptEntityId = ""
        root.adjustEntityId = root.adjustEntityId === entity.entityId
                ? ""
                : entity.entityId
    }

    function pingWidgetPresent() {
        widgetIface.call("WidgetPresent", [])
    }

    function fetchEntities() {
        // Replacing the model rebuilds the delegates, which would fight a slider drag.
        if (!root.active || root.adjustingSlider || root.scriptEntityId.length > 0)
            return
        widgetIface.call("GetEntitiesJson", [],
                         function(result) { root.parseEntities(result) },
                         function() {
                             root.appRunning = false
                             root.lastPayload = ""
                             root.entities = []
                             root.errorText = translation("widget_needs_app")
                         })
    }

    function refresh() {
        if (!root.active || root.adjustingSlider || root.scriptEntityId.length > 0)
            return
        root.pingWidgetPresent()
        widgetIface.call("Refresh", [])
        root.fetchEntities()
    }

    function reload() {
        refresh()
    }

    function save() {
    }

    Component.onCompleted: {
        root.beenActive = Qt.application.state === Qt.ApplicationActive
        root.pingWidgetPresent()
        if (active)
            refresh()
    }
    Component.onDestruction: widgetIface.call("WidgetGone", [])

    onActiveChanged: {
        if (active) {
            refresh()
            if (root.textureLost) {
                root.textureLost = false
                root.imageEpoch++
            }
        } else {
            root.adjustEntityId = ""
            root.scriptEntityId = ""
        }
    }

    Connections {
        target: Qt.application
        onStateChanged: {
            if (Qt.application.state === Qt.ApplicationActive) {
                if (root.beenActive && root.textureLost && root.active) {
                    root.textureLost = false
                    root.imageEpoch++
                }
                root.beenActive = true
            } else if (root.beenActive) {
                root.textureLost = true
            }
        }
    }

    Timer {
        id: presenceTimer
        interval: 8000
        repeat: true
        running: true
        onTriggered: root.pingWidgetPresent()
    }

    // While shown, ask the app to fetch fresh states (it no longer polls
    // every 8 s just because this widget exists).
    Timer {
        id: refreshTimer
        interval: 30000
        repeat: true
        running: root.active
        onTriggered: root.refresh()
    }

    DBusInterface {
        id: widgetIface
        service: "org.helmsman.harbour-helmsman"
        path: "/widget"
        iface: "org.helmsman.Widget"
        signalsEnabled: root.active
        // Nemo.DBus maps the D-Bus signal EntitiesChanged to a lowercase-initial handler.
        function entitiesChanged() {
            root.fetchEntities()
        }
    }

    Column {
        id: column
        width: parent.width
        spacing: Theme.paddingSmall

        Label {
            x: Theme.horizontalPageMargin
            width: parent.width - 2 * x
            text: translation("helmsman")
            color: Theme.highlightColor
            font.pixelSize: Theme.fontSizeMedium
            font.family: Theme.fontFamilyHeading
            truncationMode: TruncationMode.Fade
        }

        Label {
            x: Theme.horizontalPageMargin
            width: parent.width - 2 * x
            visible: root.favoriteEntities.length === 0
                     && root.notificationEntities.length === 0
            text: {
                if (!root.appRunning)
                    return translation("widget_needs_app")
                if (root.errorText.length > 0)
                    return root.errorText
                return translation("no_favorites_selected_yet")
            }
            color: Theme.secondaryColor
            font.pixelSize: Theme.fontSizeExtraSmall
            wrapMode: Text.Wrap
        }

        Repeater {
            id: cardRepeater
            model: root.visibleEntities

            delegate: Item {
                id: card

                property bool dimmable: modelData.dimmable === true
                property bool available: modelData.available !== false
                property bool isScript: modelData.kind === "script"
                property bool isClimate: modelData.kind === "climate"
                property bool isNotification: modelData.kind === "notification"
                property bool isGraph: modelData.kind === "graph"
                property bool isSensor: modelData.kind === "sensor"
                property int favoriteIndex: {
                    if (card.isNotification)
                        return -1
                    var favs = root.favoriteEntities
                    var id = modelData.entityId
                    for (var i = 0; i < favs.length; ++i) {
                        if (favs[i].entityId === id)
                            return i
                    }
                    return -1
                }
                property bool showFavorite: card.isNotification
                                            || root.expanded
                                            || card.favoriteIndex < root.collapsedCount
                property var entity: modelData
                property bool supportsColor: modelData.supportsColor === true
                property bool supportsColorTemp: modelData.supportsColorTemp === true
                property bool hasAdjusters: !card.isNotification && !card.isGraph && !card.isSensor
                                            && (card.dimmable
                                                || card.supportsColor
                                                || card.supportsColorTemp
                                                || card.isClimate)
                property bool hasWatermarkGraph: !!(modelData.graphPath
                                                    && String(modelData.graphPath).length > 0)
                property bool showAdjusters: card.hasAdjusters
                                             && card.available
                                             && root.adjustEntityId === modelData.entityId
                property bool showScriptActions: card.isScript
                                                 && card.available
                                                 && root.scriptEntityId === modelData.entityId
                property var colorChoices: {
                    var list = []
                    var src = root.colorSwatches
                    for (var i = 0; i < src.length; ++i)
                        list.push(src[i])
                    if (!card.supportsColorTemp)
                        list.push({ "r": 255, "g": 255, "b": 255 })
                    return list
                }
                property int swatchSize: {
                    var n = card.colorChoices.length
                    var gap = Theme.paddingSmall
                    if (n <= 0)
                        return Theme.iconSizeSmall
                    return Math.max(Theme.iconSizeSmall,
                                    Math.floor((cardColumn.width - (n - 1) * gap) / n))
                }
                property int acCellSize: {
                    var n = 5
                    var gap = Theme.paddingSmall
                    return Math.max(Theme.iconSizeMedium,
                                    Math.floor((cardColumn.width - (n - 1) * gap) / n))
                }
                property int acFanCellCount: (card.entity.fanAutoMode ? 1 : 0) + 5
                property int acFanCellSize: {
                    var n = Math.max(1, card.acFanCellCount)
                    var gap = Theme.paddingSmall
                    return Math.max(Theme.iconSizeSmall,
                                    Math.floor((cardColumn.width - (n - 1) * gap) / n))
                }
                // Vane levels take five cells, so they stay collapsed behind a
                // Manual chip whenever the AC also offers auto or swing.
                property bool vaneVerticalHasModes: !!card.entity.vaneVerticalAutoMode
                                                    || !!card.entity.vaneVerticalSwingMode
                property bool vaneVerticalIsManual: card.entity.vaneVerticalIsAuto !== true
                                                    && card.entity.vaneVerticalIsSwing !== true
                property bool vaneVerticalManualOpen: false
                property bool showVaneVerticalLevels: root.acHasLevels(card.entity.vaneVerticalLevels)
                                                      && (!card.vaneVerticalHasModes
                                                          || card.vaneVerticalIsManual
                                                          || card.vaneVerticalManualOpen)
                property bool vaneHorizontalHasModes: !!card.entity.vaneHorizontalAutoMode
                                                      || !!card.entity.vaneHorizontalSwingMode
                property bool vaneHorizontalIsManual: card.entity.vaneHorizontalIsAuto !== true
                                                      && card.entity.vaneHorizontalIsSwing !== true
                property bool vaneHorizontalManualOpen: false
                property bool showVaneHorizontalLevels: root.acHasLevels(card.entity.vaneHorizontalLevels)
                                                        && (!card.vaneHorizontalHasModes
                                                            || card.vaneHorizontalIsManual
                                                            || card.vaneHorizontalManualOpen)
                property var hvacChoices: {
                    var all = [
                        { "id": "cool", "label": "Cool" },
                        { "id": "heat", "label": "Heat" },
                        { "id": "dry", "label": "Dry" },
                        { "id": "fan_only", "label": "Fan" }
                    ]
                    var out = []
                    for (var i = 0; i < all.length; ++i) {
                        if (root.hvacSupported(card.entity, all[i].id))
                            out.push(all[i])
                    }
                    return out
                }

                x: Theme.horizontalPageMargin
                width: column.width - 2 * Theme.horizontalPageMargin
                visible: card.showFavorite
                height: card.showFavorite
                        ? Math.max(cardColumn.height + 2 * Theme.paddingMedium,
                                   ((card.isGraph || card.isSensor) ? Theme.itemSizeLarge : 0)
                                   + 2 * Theme.paddingMedium)
                        : 0
                clip: true

                Rectangle {
                    anchors.fill: parent
                    radius: Theme.paddingMedium
                    color: card.isNotification
                           ? (modelData.color && String(modelData.color).length > 0
                              ? modelData.color : "#03A9F4")
                           : "#03A9F4"
                    opacity: tapArea.pressed
                             ? 0.5
                             : (card.isNotification
                                ? 0.72
                                : ((card.isGraph || card.isSensor
                                    || (card.isScript ? card.showScriptActions
                                                      : modelData.on === true)) ? 0.32 : 0.16))
                }

                // Graph watermark (history or today/tomorrow series) plus the
                // MDI icon when there is no series to draw.
                Item {
                    anchors.fill: parent
                    clip: true

                    Image {
                        id: graphImage
                        anchors.fill: parent
                        visible: card.hasWatermarkGraph
                        fillMode: Image.Stretch
                        asynchronous: true
                        cache: true
                        smooth: true
                        property string path: modelData.graphPath
                                              ? "file://" + modelData.graphPath
                                              : ""
                        function applyPath() {
                            if (String(graphImage.source) === path)
                                return
                            graphImage.source = path
                        }
                        onPathChanged: applyPath()
                        Component.onCompleted: applyPath()
                        function reload() {
                            if (!path.length)
                                return
                            graphRestore.next = path
                            source = ""
                            graphRestore.restart()
                        }
                        Timer {
                            id: graphRestore
                            interval: 1
                            property string next
                            onTriggered: {
                                if (next.length && String(graphImage.source).length === 0)
                                    graphImage.source = next
                                next = ""
                            }
                        }
                        Connections {
                            target: root
                            onImageEpochChanged: graphImage.reload()
                        }
                    }

                    Image {
                        id: iconImage
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.horizontalCenter: parent.right
                        height: parent.height - 2 * Theme.paddingSmall
                        width: height
                        fillMode: Image.PreserveAspectFit
                        smooth: true
                        asynchronous: true
                        cache: true
                        opacity: (card.isGraph || card.isSensor || card.isNotification || card.isScript
                                  ? card.showScriptActions || card.isNotification || card.isGraph || card.isSensor
                                  : modelData.on === true) ? 0.34 : 0.22
                        visible: !card.hasWatermarkGraph && status === Image.Ready
                        property string path: modelData.iconPath
                                             ? "file://" + modelData.iconPath
                                             : ""
                        function applyPath() {
                            if (String(iconImage.source) === path)
                                return
                            iconImage.source = path
                        }
                        onPathChanged: applyPath()
                        Component.onCompleted: applyPath()
                        function reload() {
                            if (!path.length)
                                return
                            iconRestore.next = path
                            source = ""
                            iconRestore.restart()
                        }
                        Timer {
                            id: iconRestore
                            interval: 1
                            property string next
                            onTriggered: {
                                if (next.length && String(iconImage.source).length === 0)
                                    iconImage.source = next
                                next = ""
                            }
                        }
                        Connections {
                            target: root
                            onImageEpochChanged: iconImage.reload()
                        }
                    }

                    BusyIndicator {
                        anchors.centerIn: parent
                        z: 1
                        size: BusyIndicatorSize.Small
                        running: {
                            var img = card.hasWatermarkGraph ? graphImage : iconImage
                            return img.path.length > 0
                                    && img.status !== Image.Ready
                                    && img.status !== Image.Error
                        }
                        visible: running
                    }
                }

                Column {
                    id: cardColumn

                    x: Theme.paddingLarge
                    y: Theme.paddingMedium
                    width: parent.width - 2 * Theme.paddingLarge
                    spacing: Theme.paddingSmall

                    // Only the labels toggle, so the slider below keeps its drags.
                    MouseArea {
                        id: tapArea

                        width: parent.width
                        height: (card.isGraph || card.isSensor)
                                ? Math.max(labels.height, Theme.itemSizeLarge)
                                : labels.height
                        enabled: true

                        onClicked: {
                            if (card.available)
                                root.activateCard(modelData)
                        }
                        onPressAndHold: {
                            root.toggleAdjusters(modelData)
                        }

                            Column {
                                id: labels
                                width: parent.width

                            Row {
                                width: parent.width

                                Label {
                                    width: parent.width
                                    truncationMode: TruncationMode.Fade
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.bold: !card.isScript && (card.isNotification || card.isGraph || card.isSensor || modelData.on === true)
                                    text: modelData.name || modelData.entityId
                                }
                            }

                            Label {
                                width: parent.width
                                truncationMode: TruncationMode.Fade
                                color: Theme.secondaryColor
                                font.pixelSize: Theme.fontSizeExtraSmall
                                visible: labelText.length > 0
                                property string labelText: {
                                    if (card.isNotification)
                                        return root.stateLabel(modelData)
                                    if (card.isScript) {
                                        if (!card.available)
                                            return root.stateLabel(modelData)
                                        return card.showScriptActions
                                                ? ""
                                                : translation("tap_for_run_or_cancel")
                                    }
                                    if (card.hasAdjusters && card.available && !card.showAdjusters)
                                        return root.stateLabel(modelData) + translation("hold_to_adjust")
                                    return root.stateLabel(modelData)
                                }
                                text: labelText
                            }
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: Theme.paddingMedium
                        visible: card.showScriptActions

                        Button {
                            width: (parent.width - parent.spacing) / 2
                            text: translation("run")
                            onClicked: root.runScript(modelData)
                        }

                        Button {
                            width: (parent.width - parent.spacing) / 2
                            text: translation("cancel")
                            onClicked: root.cancelScript(modelData)
                        }
                    }

                    Flow {
                        id: notificationActions
                        width: parent.width
                        height: childrenRect.height
                        spacing: Theme.paddingSmall
                        property int actionCount: card.isNotification
                                                 && modelData.actions
                                                 ? modelData.actions.length : 0
                        property int columns: Math.min(2, Math.max(1, actionCount))

                        Repeater {
                            model: card.isNotification ? (modelData.actions || []) : []

                            delegate: Button {
                                width: (notificationActions.width
                                        - (notificationActions.columns - 1)
                                          * notificationActions.spacing)
                                       / notificationActions.columns
                                text: modelData.title || modelData.action
                                onClicked: root.activateNotificationAction(card.entity, modelData)
                            }
                        }
                    }

                    Slider {
                        id: dimmer

                        width: parent.width
                        visible: card.showAdjusters && card.dimmable
                        minimumValue: 0
                        maximumValue: 100
                        stepSize: 1
                        valueText: Math.round(value) + "%"
                        label: translation("brightness")

                        Binding {
                            target: dimmer
                            property: "value"
                            value: Number(modelData.brightnessPct) || 0
                            when: !dimmer.down
                        }

                        onDownChanged: {
                            root.adjustingSlider = down
                            if (!down)
                                root.setBrightness(modelData, dimmer.value)
                        }
                    }

                    Slider {
                        id: temperature

                        width: parent.width
                        visible: card.showAdjusters && card.supportsColorTemp
                        minimumValue: Number(modelData.minKelvin) || 2000
                        maximumValue: Number(modelData.maxKelvin) || 6500
                        stepSize: 50
                        valueText: Math.round(value) + " K"
                        label: translation("temperature")

                        Binding {
                            target: temperature
                            property: "value"
                            value: {
                                var k = Number(modelData.colorTempKelvin) || 0
                                if (k <= 0)
                                    return (temperature.minimumValue + temperature.maximumValue) / 2
                                return k
                            }
                            when: !temperature.down
                        }

                        onDownChanged: {
                            root.adjustingSlider = down
                            if (!down)
                                root.setColorTemp(modelData, temperature.value)
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Theme.paddingSmall
                        visible: card.showAdjusters && card.supportsColor

                        Label {
                            width: parent.width
                            color: Theme.secondaryColor
                            font.pixelSize: Theme.fontSizeExtraSmall
                            text: translation("color")
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall

                            Repeater {
                                model: card.colorChoices
                                delegate: Rectangle {
                                    width: card.swatchSize
                                    height: width
                                    radius: Theme.paddingSmall
                                    color: Qt.rgba(modelData.r / 255,
                                                   modelData.g / 255,
                                                   modelData.b / 255, 1)
                                    property bool selected: root.colorSwatchSelected(card.entity, modelData)
                                    property bool isWhite: modelData.r === 255
                                                           && modelData.g === 255
                                                           && modelData.b === 255
                                    border.width: selected ? 3 : (isWhite ? 1 : 0)
                                    border.color: selected
                                                  ? (isWhite ? "#222222" : "#FFFFFF")
                                                  : "#80FFFFFF"

                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: root.setRgbColor(card.entity,
                                                                    modelData.r,
                                                                    modelData.g,
                                                                    modelData.b)
                                    }
                                }
                            }
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: Theme.paddingSmall
                        visible: card.showAdjusters && card.isClimate

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.hvacChoices.length > 0

                            Repeater {
                                model: card.hvacChoices
                                delegate: Rectangle {
                                    width: card.hvacChoices.length > 0
                                           ? (parent.width - (card.hvacChoices.length - 1) * parent.spacing)
                                             / card.hvacChoices.length
                                           : parent.width
                                    height: Theme.itemSizeExtraSmall
                                    radius: Theme.paddingSmall
                                    color: (card.entity.hvacMode === modelData.id)
                                           ? "#73FFFFFF" : "#28FFFFFF"

                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: root.setHvacMode(card.entity, modelData.id)
                                    }

                                    Label {
                                        anchors.centerIn: parent
                                        color: Theme.primaryColor
                                        font.pixelSize: Theme.fontSizeExtraSmall
                                        font.bold: card.entity.hvacMode === modelData.id
                                        text: modelData.label
                                    }
                                }
                            }
                        }

                        Slider {
                            id: climateTemp

                            width: parent.width
                            visible: card.entity.supportsTargetTemp === true
                            minimumValue: Number(card.entity.minTemp) || 16
                            maximumValue: Number(card.entity.maxTemp) || 30
                            stepSize: Number(card.entity.tempStep) || 0.5
                            label: translation("temperature")
                            valueText: {
                                var step = Number(card.entity.tempStep) || 0.5
                                var shown = step < 1
                                            ? Number(value).toFixed(1)
                                            : String(Math.round(value))
                                return shown + (card.entity.tempUnit || "°")
                            }

                            Binding {
                                target: climateTemp
                                property: "value"
                                value: {
                                    var t = Number(card.entity.targetTemp)
                                    if (!isFinite(t))
                                        t = Number(card.entity.currentTemp)
                                    if (!isFinite(t))
                                        return (climateTemp.minimumValue + climateTemp.maximumValue) / 2
                                    return t
                                }
                                when: !climateTemp.down
                            }

                            onDownChanged: {
                                root.adjustingSlider = down
                                if (!down)
                                    root.setTargetTemp(card.entity, climateTemp.value)
                            }
                        }

                        Label {
                            width: parent.width
                            visible: card.entity.supportsFan === true
                            color: Theme.secondaryColor
                            font.pixelSize: Theme.fontSizeExtraSmall
                            text: translation("fan")
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.entity.supportsFan === true

                            Rectangle {
                                visible: !!card.entity.fanAutoMode
                                width: card.acFanCellSize
                                height: width
                                radius: Theme.paddingSmall
                                property bool selected: card.entity.fanIsAuto === true
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.fill: parent
                                    anchors.margins: Theme.paddingSmall / 2
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    wrapMode: Text.Wrap
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("auto")
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: root.setFanLevel(card.entity, 0)
                                }
                            }

                            Repeater {
                                model: 5
                                delegate: Rectangle {
                                    width: card.acFanCellSize
                                    height: width
                                    radius: Theme.paddingSmall
                                    property int level: index + 1
                                    property bool enabledLevel: root.acLevelMode(card.entity.fanLevels, level).length > 0
                                    property bool selected: card.entity.fanIsAuto !== true
                                                            && Number(card.entity.fanLevel) === level
                                    color: selected ? "#73FFFFFF" : "#28FFFFFF"
                                    opacity: enabledLevel ? 1 : 0.35

                                    Item {
                                        anchors.fill: parent
                                        anchors.margins: width * 0.16
                                        property int barCount: level
                                        Repeater {
                                            model: 5
                                            Rectangle {
                                                width: Math.max(2, Math.round(parent.width * 0.12))
                                                height: parent.height * (0.3 + index * 0.14)
                                                x: index * (parent.width / 5)
                                                y: parent.height - height
                                                radius: 1
                                                color: "#FFFFFF"
                                                opacity: index < parent.barCount ? 1 : 0.22
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: enabledLevel
                                        onClicked: root.setFanLevel(card.entity, level)
                                    }
                                }
                            }
                        }

                        Label {
                            width: parent.width
                            visible: card.entity.supportsVaneVertical === true
                            color: Theme.secondaryColor
                            font.pixelSize: Theme.fontSizeExtraSmall
                            text: translation("vertical_vanes")
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.vaneVerticalHasModes
                            property bool manualVisible: root.acHasLevels(card.entity.vaneVerticalLevels)
                            property int chipCount: (card.entity.vaneVerticalAutoMode ? 1 : 0)
                                                    + (card.entity.vaneVerticalSwingMode ? 1 : 0)
                                                    + (manualVisible ? 1 : 0)
                            property int chipWidth: {
                                var n = Math.max(chipCount, 2)
                                return Math.floor((width - (n - 1) * spacing) / n)
                            }

                            Rectangle {
                                visible: !!card.entity.vaneVerticalAutoMode
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.entity.vaneVerticalIsAuto === true
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("auto")
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        card.vaneVerticalManualOpen = false
                                        root.setVaneVertical(card.entity, 0)
                                    }
                                }
                            }

                            Rectangle {
                                visible: !!card.entity.vaneVerticalSwingMode
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.entity.vaneVerticalIsSwing === true
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("swing")
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        card.vaneVerticalManualOpen = false
                                        root.setVaneVertical(card.entity, -1)
                                    }
                                }
                            }

                            Rectangle {
                                visible: parent.manualVisible
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.vaneVerticalIsManual
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("manual")
                                }

                                // Reveals the level picker; the AC only changes
                                // once a level below is tapped.
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: card.vaneVerticalManualOpen = true
                                }
                            }
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.showVaneVerticalLevels

                            Repeater {
                                model: 5
                                delegate: Rectangle {
                                    width: card.acCellSize
                                    height: width
                                    radius: Theme.paddingSmall
                                    property int level: index + 1
                                    property bool enabledLevel: root.acLevelMode(card.entity.vaneVerticalLevels, level).length > 0
                                    property bool selected: card.entity.vaneVerticalIsAuto !== true
                                                            && card.entity.vaneVerticalIsSwing !== true
                                                            && Number(card.entity.vaneVertical) === level
                                    property real vaneAngle: -50 + (level - 1) * 25
                                    color: selected ? "#73FFFFFF" : "#28FFFFFF"
                                    opacity: enabledLevel ? 1 : 0.35

                                    Item {
                                        anchors.fill: parent
                                        property real angle: vaneAngle
                                        Repeater {
                                            model: 3
                                            Rectangle {
                                                width: parent.width * 0.7
                                                height: Math.max(2, Math.round(parent.height * 0.07))
                                                radius: height / 2
                                                color: "#FFFFFF"
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                y: parent.height * 0.22 + index * parent.height * 0.2
                                                rotation: parent.angle
                                                transformOrigin: Item.Center
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: enabledLevel
                                        onClicked: root.setVaneVertical(card.entity, level)
                                    }
                                }
                            }
                        }

                        Label {
                            width: parent.width
                            visible: card.entity.supportsVaneHorizontal === true
                            color: Theme.secondaryColor
                            font.pixelSize: Theme.fontSizeExtraSmall
                            text: translation("horizontal_vanes")
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.vaneHorizontalHasModes
                            property bool manualVisible: root.acHasLevels(card.entity.vaneHorizontalLevels)
                            property int chipCount: (card.entity.vaneHorizontalAutoMode ? 1 : 0)
                                                    + (card.entity.vaneHorizontalSwingMode ? 1 : 0)
                                                    + (manualVisible ? 1 : 0)
                            property int chipWidth: {
                                var n = Math.max(chipCount, 2)
                                return Math.floor((width - (n - 1) * spacing) / n)
                            }

                            Rectangle {
                                visible: !!card.entity.vaneHorizontalAutoMode
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.entity.vaneHorizontalIsAuto === true
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("auto")
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        card.vaneHorizontalManualOpen = false
                                        root.setVaneHorizontal(card.entity, 0)
                                    }
                                }
                            }

                            Rectangle {
                                visible: !!card.entity.vaneHorizontalSwingMode
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.entity.vaneHorizontalIsSwing === true
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("swing")
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: {
                                        card.vaneHorizontalManualOpen = false
                                        root.setVaneHorizontal(card.entity, -1)
                                    }
                                }
                            }

                            Rectangle {
                                visible: parent.manualVisible
                                width: parent.chipWidth
                                height: Theme.itemSizeExtraSmall
                                radius: Theme.paddingSmall
                                property bool selected: card.vaneHorizontalIsManual
                                color: selected ? "#73FFFFFF" : "#28FFFFFF"

                                Label {
                                    anchors.centerIn: parent
                                    color: Theme.primaryColor
                                    font.pixelSize: Theme.fontSizeExtraSmall
                                    font.bold: parent.selected
                                    text: translation("manual")
                                }

                                // Reveals the level picker; the AC only changes
                                // once a level below is tapped.
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: card.vaneHorizontalManualOpen = true
                                }
                            }
                        }

                        Row {
                            width: parent.width
                            spacing: Theme.paddingSmall
                            visible: card.showVaneHorizontalLevels

                            Repeater {
                                model: 5
                                delegate: Rectangle {
                                    width: card.acCellSize
                                    height: width
                                    radius: Theme.paddingSmall
                                    property int level: index + 1
                                    property bool enabledLevel: root.acLevelMode(card.entity.vaneHorizontalLevels, level).length > 0
                                    property bool selected: card.entity.vaneHorizontalIsAuto !== true
                                                            && card.entity.vaneHorizontalIsSwing !== true
                                                            && Number(card.entity.vaneHorizontal) === level
                                    property real vaneAngle: -50 + (level - 1) * 25
                                    color: selected ? "#73FFFFFF" : "#28FFFFFF"
                                    opacity: enabledLevel ? 1 : 0.35

                                    Item {
                                        anchors.fill: parent
                                        property real angle: vaneAngle
                                        Repeater {
                                            model: 3
                                            Rectangle {
                                                width: Math.max(2, Math.round(parent.width * 0.08))
                                                height: parent.height * 0.62
                                                radius: width / 2
                                                color: "#FFFFFF"
                                                anchors.verticalCenter: parent.verticalCenter
                                                x: parent.width * 0.22 + index * parent.width * 0.22
                                                rotation: parent.angle
                                                transformOrigin: Item.Center
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        enabled: enabledLevel
                                        onClicked: root.setVaneHorizontal(card.entity, level)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        BackgroundItem {
            id: chooseFavorites

            width: parent.width
            height: Theme.itemSizeExtraSmall
            visible: root.appRunning && root.favoriteEntities.length === 0
                     && root.errorText.length === 0
            onClicked: widgetIface.call("OpenFavorites", [])

            Label {
                x: Theme.horizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                color: chooseFavorites.highlighted ? Theme.highlightColor : Theme.primaryColor
                font.pixelSize: Theme.fontSizeSmall
                text: translation("choose_favorites")
            }
        }

        BackgroundItem {
            id: showMore

            width: parent.width
            height: Theme.itemSizeExtraSmall
            visible: root.favoriteEntities.length > root.collapsedCount
            onClicked: root.expanded = !root.expanded

            Label {
                x: Theme.horizontalPageMargin
                anchors.verticalCenter: parent.verticalCenter
                color: showMore.highlighted ? Theme.highlightColor : Theme.secondaryColor
                font.pixelSize: Theme.fontSizeSmall
                text: root.expanded
                      ? translation("show_less")
                      : translation("show_more").arg(root.favoriteEntities.length - root.collapsedCount)
            }
        }
    }
}
