import QtQuick 2.6
import Sailfish.Silica 1.0

// The actions an entity supports, following its supported_features bits in
// Home Assistant. Lights, numbers, selects and input_datetime are handled by
// the details page itself.
Column {
    id: root
    property var dashboard
    property var mdiIcons
    property string entityId: ""
    // The accessors have no NOTIFY, so the page passes its revision counter in.
    property int rev: 0

    readonly property string domain: dashboard ? dashboard.domainOf(root.entityId) : ""
    readonly property string stateValue: (dashboard && root.rev >= 0 && root.entityId.length)
                                         ? String(dashboard.entityState(root.entityId) || "") : ""
    readonly property int features: root.num("supported_features", 0)

    spacing: Theme.paddingMedium
    visible: !!loader.sourceComponent
    enabled: root.stateValue !== "unavailable"
    opacity: enabled ? 1.0 : Theme.opacityLow

    function has(bit) {
        return (root.features & bit) !== 0
    }

    function attr(name) {
        return (dashboard && root.rev >= 0 && root.entityId.length)
                ? dashboard.attribute(root.entityId, name) : undefined
    }

    function num(name, fallback) {
        var raw = root.attr(name)
        if (raw === undefined || raw === null || raw === "")
            return fallback
        var value = Number(raw)
        return isFinite(value) ? value : fallback
    }

    function text(name) {
        var raw = root.attr(name)
        return (raw === undefined || raw === null) ? "" : String(raw)
    }

    function list(name) {
        var raw = root.attr(name)
        if (!raw || typeof raw === "string")
            return []
        var out = []
        if (typeof raw.length === "number") {
            for (var i = 0; i < raw.length; ++i)
                out.push(String(raw[i]))
        } else {
            // Siren tones may be a map of id to name.
            for (var key in raw)
                out.push(String(key))
        }
        return out
    }

    function call(service, data) {
        if (dashboard && root.entityId.length)
            dashboard.callService(root.domain, service, data || {}, root.entityId)
    }

    function callWith(service, key, value) {
        var data = {}
        data[key] = value
        root.call(service, data)
    }

    function clamp(value, low, high) {
        return Math.round(Math.max(low, Math.min(high, value)) * 100) / 100
    }

    readonly property string tempUnit: {
        var raw = root.text("temperature_unit")
        if (raw.indexOf("F") >= 0)
            return "°F"
        return raw.indexOf("°") >= 0 ? raw : "°C"
    }
    readonly property bool fahrenheit: root.tempUnit.indexOf("F") >= 0
    readonly property real tempStep: {
        var step = root.num("target_temp_step", 0)
        return step > 0 ? step : (root.fahrenheit ? 1 : 0.5)
    }

    function formatTemp(value) {
        if (!isFinite(value))
            return "—"
        return (root.tempStep < 1 ? Number(value).toFixed(1) : String(Math.round(value)))
                + " " + root.tempUnit
    }

    function currentTempText() {
        var value = root.num("current_temperature", NaN)
        return isFinite(value)
                ? i18n.translation("current_temperature").arg(value + " " + root.tempUnit) : ""
    }

    function nudgeTemp(key, direction) {
        var low = root.num("min_temp", root.fahrenheit ? 45 : 7)
        var high = root.num("max_temp", root.fahrenheit ? 95 : 35)
        var from = root.num(key, NaN)
        if (!isFinite(from))
            return
        var next = root.clamp(from + direction * root.tempStep, low, high)
        if (key === "temperature") {
            root.callWith("set_temperature", "temperature", next)
            return
        }
        // Home Assistant wants both ends of a range in the same call.
        var data = {
            "target_temp_low": root.num("target_temp_low", low),
            "target_temp_high": root.num("target_temp_high", high)
        }
        data[key] = next
        if (data.target_temp_low <= data.target_temp_high)
            root.call("set_temperature", data)
    }

    function componentFor(name) {
        switch (name) {
        case "climate": return climateComp
        case "water_heater": return waterHeaterComp
        case "humidifier": return humidifierComp
        case "fan": return fanComp
        case "cover": return coverComp
        case "valve": return valveComp
        case "media_player": return mediaComp
        case "vacuum": return vacuumComp
        case "lawn_mower": return mowerComp
        case "lock": return lockComp
        case "alarm_control_panel": return alarmComp
        case "siren": return sirenComp
        case "update": return updateComp
        case "remote": return remoteComp
        case "text":
        case "input_text": return textComp
        case "notify": return notifyComp
        case "counter": return counterComp
        case "timer": return timerComp
        case "automation": return automationComp
        case "script": return scriptComp
        }
        return null
    }

    Loader {
        id: loader
        width: parent.width
        sourceComponent: root.componentFor(root.domain)
    }

    Component {
        id: climateComp
        Column {
            spacing: Theme.paddingMedium
            readonly property bool ranged: isFinite(root.num("target_temp_low", NaN))
                                           && isFinite(root.num("target_temp_high", NaN))

            ActionStepper {
                mdiIcons: root.mdiIcons
                visible: !parent.ranged && isFinite(root.num("temperature", NaN))
                valueText: root.formatTemp(root.num("temperature", NaN))
                onStep: root.nudgeTemp("temperature", direction)
            }
            ActionStepper {
                mdiIcons: root.mdiIcons
                visible: parent.ranged
                valueText: root.formatTemp(root.num("target_temp_low", NaN))
                caption: i18n.translation("target_low")
                onStep: root.nudgeTemp("target_temp_low", direction)
            }
            ActionStepper {
                mdiIcons: root.mdiIcons
                visible: parent.ranged
                valueText: root.formatTemp(root.num("target_temp_high", NaN))
                caption: i18n.translation("target_high")
                onStep: root.nudgeTemp("target_temp_high", direction)
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                visible: text.length > 0
                horizontalAlignment: Text.AlignHCenter
                color: Theme.secondaryColor
                font.pixelSize: Theme.fontSizeSmall
                text: root.currentTempText()
            }
            ActionCombo {
                label: i18n.translation("mode")
                options: root.list("hvac_modes")
                current: root.stateValue
                onPicked: root.callWith("set_hvac_mode", "hvac_mode", option)
            }
            ActionCombo {
                label: i18n.translation("preset")
                options: root.has(16) ? root.list("preset_modes") : []
                current: root.text("preset_mode")
                onPicked: root.callWith("set_preset_mode", "preset_mode", option)
            }
            ActionCombo {
                label: i18n.translation("fan")
                options: root.has(8) ? root.list("fan_modes") : []
                current: root.text("fan_mode")
                onPicked: root.callWith("set_fan_mode", "fan_mode", option)
            }
            ActionCombo {
                label: i18n.translation("swing")
                options: root.has(32) ? root.list("swing_modes") : []
                current: root.text("swing_mode")
                onPicked: root.callWith("set_swing_mode", "swing_mode", option)
            }
            ActionCombo {
                label: i18n.translation("horizontal_swing")
                options: root.has(512) ? root.list("swing_horizontal_modes") : []
                current: root.text("swing_horizontal_mode")
                onPicked: root.callWith("set_swing_horizontal_mode", "swing_horizontal_mode", option)
            }
            ActionSlider {
                visible: root.has(4)
                label: i18n.translation("target_humidity")
                minimumValue: root.num("min_humidity", 0)
                maximumValue: root.num("max_humidity", 100)
                remoteValue: root.num("humidity", NaN)
                onCommitted: root.callWith("set_humidity", "humidity", Math.round(newValue))
            }
        }
    }

    Component {
        id: waterHeaterComp
        Column {
            spacing: Theme.paddingMedium

            ActionStepper {
                mdiIcons: root.mdiIcons
                visible: root.has(1) && isFinite(root.num("temperature", NaN))
                valueText: root.formatTemp(root.num("temperature", NaN))
                caption: root.currentTempText()
                onStep: root.nudgeTemp("temperature", direction)
            }
            ActionCombo {
                label: i18n.translation("mode")
                options: root.has(2) ? root.list("operation_list") : []
                current: root.text("operation_mode").length ? root.text("operation_mode")
                                                             : root.stateValue
                onPicked: root.callWith("set_operation_mode", "operation_mode", option)
            }
            TextSwitch {
                visible: root.has(4)
                text: i18n.translation("away_mode")
                automaticCheck: false
                checked: root.text("away_mode") === "on" || root.text("away_mode") === "true"
                onClicked: root.callWith("set_away_mode", "away_mode", !checked)
            }
        }
    }

    Component {
        id: humidifierComp
        Column {
            spacing: Theme.paddingMedium

            ActionSlider {
                label: i18n.translation("target_humidity")
                minimumValue: root.num("min_humidity", 0)
                maximumValue: root.num("max_humidity", 100)
                remoteValue: root.num("humidity", NaN)
                onCommitted: root.callWith("set_humidity", "humidity", Math.round(newValue))
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                visible: isFinite(root.num("current_humidity", NaN))
                horizontalAlignment: Text.AlignHCenter
                color: Theme.secondaryColor
                font.pixelSize: Theme.fontSizeSmall
                text: i18n.translation("current_humidity").arg(root.num("current_humidity", 0) + " %")
            }
            ActionCombo {
                label: i18n.translation("mode")
                options: root.has(1) ? root.list("available_modes") : []
                current: root.text("mode")
                onPicked: root.callWith("set_mode", "mode", option)
            }
        }
    }

    Component {
        id: fanComp
        Column {
            spacing: Theme.paddingMedium

            ActionSlider {
                visible: root.has(1)
                label: i18n.translation("speed")
                stepSize: {
                    var step = root.num("percentage_step", 1)
                    return step > 0 ? step : 1
                }
                remoteValue: root.num("percentage", 0)
                onCommitted: root.callWith("set_percentage", "percentage",
                                           Math.min(100, Math.round(newValue)))
            }
            ActionCombo {
                label: i18n.translation("preset")
                options: root.has(8) ? root.list("preset_modes") : []
                current: root.text("preset_mode")
                onPicked: root.callWith("set_preset_mode", "preset_mode", option)
            }
            ActionCombo {
                label: i18n.translation("direction")
                options: root.has(4) ? ["forward", "reverse"] : []
                current: root.text("direction")
                onPicked: root.callWith("set_direction", "direction", option)
            }
            TextSwitch {
                visible: root.has(2)
                text: i18n.translation("oscillate")
                automaticCheck: false
                checked: root.attr("oscillating") === true
                onClicked: root.callWith("oscillate", "oscillating", !checked)
            }
        }
    }

    Component {
        id: coverComp
        Column {
            spacing: Theme.paddingMedium
            // Covers that report no features at all still get the three buttons.
            readonly property bool unspecified: root.features === 0

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.paddingLarge
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(1) || parent.parent.unspecified
                    iconName: "mdi:arrow-up"
                    onClicked: root.call("open_cover")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(8) || parent.parent.unspecified
                    iconName: "mdi:stop"
                    onClicked: root.call("stop_cover")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(2) || parent.parent.unspecified
                    iconName: "mdi:arrow-down"
                    onClicked: root.call("close_cover")
                }
            }

            Label {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: tiltRow.visible
                color: Theme.secondaryColor
                font.pixelSize: Theme.fontSizeExtraSmall
                text: i18n.translation("tilt")
            }
            Row {
                id: tiltRow
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.paddingLarge
                visible: root.has(16) || root.has(32) || root.has(64)
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(16)
                    iconName: "mdi:arrow-top-right"
                    onClicked: root.call("open_cover_tilt")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(64)
                    iconName: "mdi:stop"
                    onClicked: root.call("stop_cover_tilt")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(32)
                    iconName: "mdi:arrow-bottom-left"
                    onClicked: root.call("close_cover_tilt")
                }
            }
        }
    }

    Component {
        id: valveComp
        Column {
            spacing: Theme.paddingMedium

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.paddingLarge
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(1)
                    iconName: "mdi:arrow-up"
                    onClicked: root.call("open_valve")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(8)
                    iconName: "mdi:stop"
                    onClicked: root.call("stop_valve")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: root.has(2)
                    iconName: "mdi:arrow-down"
                    onClicked: root.call("close_valve")
                }
            }
            ActionSlider {
                visible: root.has(4)
                label: i18n.translation("position")
                remoteValue: root.num("current_position", NaN)
                onCommitted: root.callWith("set_valve_position", "position", Math.round(newValue))
            }
        }
    }

    Component {
        id: mediaComp
        Column {
            id: media
            spacing: Theme.paddingMedium
            readonly property bool active: root.stateValue !== "off"
                                           && root.stateValue !== "unavailable"
            readonly property bool playing: root.stateValue === "playing"
            readonly property bool muted: root.attr("is_volume_muted") === true
            readonly property bool shuffled: root.attr("shuffle") === true
            readonly property string repeatMode: root.text("repeat")
            readonly property real duration: root.num("media_duration", 0)
            property int tick: 0

            // Home Assistant sends the position only when it jumps, so the time
            // that has passed since then is added while playing.
            readonly property real position: {
                var _ = media.tick
                var at = root.num("media_position", NaN)
                if (!isFinite(at) || !media.playing)
                    return at
                var stamp = Date.parse(root.text("media_position_updated_at"))
                return isNaN(stamp) ? at : at + Math.max(0, (Date.now() - stamp) / 1000)
            }

            function clock(seconds) {
                var total = Math.max(0, Math.round(seconds))
                var hours = Math.floor(total / 3600)
                var minutes = Math.floor((total % 3600) / 60)
                var rest = ("0" + (total % 60)).slice(-2)
                return hours > 0 ? hours + ":" + ("0" + minutes).slice(-2) + ":" + rest
                                 : minutes + ":" + rest
            }

            Timer {
                interval: 1000
                repeat: true
                running: media.playing && seekSlider.visible && Qt.application.active
                onTriggered: media.tick++
            }

            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                visible: text.length > 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: root.text("media_title")
            }
            Label {
                x: Theme.horizontalPageMargin
                width: parent.width - 2 * x
                visible: text.length > 0
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                color: Theme.secondaryColor
                font.pixelSize: Theme.fontSizeSmall
                text: root.text("media_artist")
            }

            ActionSlider {
                id: seekSlider
                visible: root.has(2) && media.active && media.duration > 0
                maximumValue: Math.max(1, media.duration)
                valueText: media.clock(value) + " / " + media.clock(media.duration)
                remoteValue: media.position
                onCommitted: root.callWith("media_seek", "seek_position", newValue)
            }

            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: media.active
                spacing: Theme.paddingMedium
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    visible: root.has(32768)
                    active: media.shuffled
                    iconName: media.shuffled ? "mdi:shuffle" : "mdi:shuffle-disabled"
                    onClicked: root.callWith("shuffle_set", "shuffle", !media.shuffled)
                }
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    visible: root.has(16)
                    iconName: "mdi:skip-previous"
                    onClicked: root.call("media_previous_track")
                }
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    size: Theme.itemSizeMedium
                    visible: media.playing ? root.has(1) : root.has(16384)
                    iconName: media.playing ? "mdi:pause" : "mdi:play"
                    onClicked: root.call(media.playing ? "media_pause" : "media_play")
                }
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    visible: root.has(4096)
                    iconName: "mdi:stop"
                    onClicked: root.call("media_stop")
                }
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    visible: root.has(32)
                    iconName: "mdi:skip-next"
                    onClicked: root.call("media_next_track")
                }
                RoundIconButton {
                    anchors.verticalCenter: parent.verticalCenter
                    mdiIcons: root.mdiIcons
                    visible: root.has(262144)
                    active: media.repeatMode === "all" || media.repeatMode === "one"
                    iconName: media.repeatMode === "one" ? "mdi:repeat-once"
                              : (media.repeatMode === "all" ? "mdi:repeat" : "mdi:repeat-off")
                    onClicked: root.callWith("repeat_set", "repeat",
                                             media.repeatMode === "all" ? "one"
                                             : (media.repeatMode === "one" ? "off" : "all"))
                }
            }

            ActionSlider {
                visible: root.has(4) && media.active
                label: i18n.translation("volume")
                remoteValue: root.num("volume_level", 0) * 100
                onCommitted: root.callWith("volume_set", "volume_level",
                                           Math.round(newValue) / 100)
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: Theme.paddingMedium
                visible: media.active && (root.has(8) || root.has(1024))
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(1024)
                    iconName: "mdi:volume-minus"
                    onClicked: root.call("volume_down")
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(8)
                    active: media.muted
                    iconName: media.muted ? "mdi:volume-off" : "mdi:volume-high"
                    onClicked: root.callWith("volume_mute", "is_volume_muted", !media.muted)
                }
                RoundIconButton {
                    mdiIcons: root.mdiIcons
                    visible: root.has(1024)
                    iconName: "mdi:volume-plus"
                    onClicked: root.call("volume_up")
                }
            }

            ActionCombo {
                label: i18n.translation("source")
                prettify: false
                options: root.has(2048) ? root.list("source_list") : []
                current: root.text("source")
                onPicked: root.callWith("select_source", "source", option)
            }
            ActionCombo {
                label: i18n.translation("sound_mode")
                prettify: false
                options: root.has(65536) ? root.list("sound_mode_list") : []
                current: root.text("sound_mode")
                onPicked: root.callWith("select_sound_mode", "sound_mode", option)
            }
            ActionButtons {
                actions: root.has(8192) && media.active
                         ? [{ "id": "clear_playlist", "label": i18n.translation("clear_playlist") }]
                         : []
                onTriggered: root.call(action)
            }
        }
    }

    Component {
        id: vacuumComp
        Column {
            spacing: Theme.paddingMedium

            ActionButtons {
                actions: {
                    var out = []
                    if (root.stateValue === "cleaning") {
                        if (root.has(4))
                            out.push({ "id": "pause", "label": i18n.translation("pause") })
                    } else if (root.has(8192)) {
                        out.push({ "id": "start", "label": i18n.translation("start") })
                    }
                    if (root.has(8))
                        out.push({ "id": "stop", "label": i18n.translation("stop") })
                    if (root.has(16))
                        out.push({ "id": "return_to_base", "label": i18n.translation("return_to_dock") })
                    if (root.has(1024))
                        out.push({ "id": "clean_spot", "label": i18n.translation("clean_spot") })
                    if (root.has(512))
                        out.push({ "id": "locate", "label": i18n.translation("locate") })
                    return out
                }
                onTriggered: root.call(action)
            }
            ActionCombo {
                label: i18n.translation("speed")
                options: root.has(32) ? root.list("fan_speed_list") : []
                current: root.text("fan_speed")
                onPicked: root.callWith("set_fan_speed", "fan_speed", option)
            }
        }
    }

    Component {
        id: mowerComp
        ActionButtons {
            actions: {
                var out = []
                if (root.has(1) && root.stateValue !== "mowing")
                    out.push({ "id": "start_mowing", "label": i18n.translation("start") })
                if (root.has(2) && root.stateValue === "mowing")
                    out.push({ "id": "pause", "label": i18n.translation("pause") })
                if (root.has(4))
                    out.push({ "id": "dock", "label": i18n.translation("return_to_dock") })
                return out
            }
            onTriggered: root.call(action)
        }
    }

    Component {
        id: lockComp
        Column {
            spacing: Theme.paddingMedium

            CodeField {
                id: lockCode
                format: root.text("code_format")
            }
            ActionButtons {
                actions: {
                    var out = []
                    if (root.stateValue !== "unlocked" && root.stateValue !== "open")
                        out.push({ "id": "unlock", "label": i18n.translation("unlock") })
                    if (root.stateValue !== "locked")
                        out.push({ "id": "lock", "label": i18n.translation("lock") })
                    if (root.has(1))
                        out.push({ "id": "open", "label": i18n.translation("open") })
                    return out
                }
                onTriggered: root.call(action, lockCode.takeCode())
            }
        }
    }

    Component {
        id: alarmComp
        Column {
            spacing: Theme.paddingMedium

            CodeField {
                id: alarmCode
                format: (root.stateValue === "disarmed"
                         && root.attr("code_arm_required") === false)
                        ? "" : root.text("code_format")
            }
            ActionButtons {
                actions: {
                    if (root.stateValue !== "disarmed")
                        return [{ "id": "alarm_disarm", "label": i18n.translation("disarm") }]
                    var out = []
                    if (root.has(1))
                        out.push({ "id": "alarm_arm_home", "label": i18n.translation("arm_home") })
                    if (root.has(2))
                        out.push({ "id": "alarm_arm_away", "label": i18n.translation("arm_away") })
                    if (root.has(4))
                        out.push({ "id": "alarm_arm_night", "label": i18n.translation("arm_night") })
                    if (root.has(32))
                        out.push({ "id": "alarm_arm_vacation",
                                   "label": i18n.translation("arm_vacation") })
                    if (root.has(16))
                        out.push({ "id": "alarm_arm_custom_bypass",
                                   "label": i18n.translation("arm_custom_bypass") })
                    return out
                }
                onTriggered: root.call(action, alarmCode.takeCode())
            }
        }
    }

    Component {
        id: sirenComp
        Column {
            id: siren
            spacing: Theme.paddingMedium
            // Tone, volume and duration only go out with the next turn_on.
            property string tone: ""

            ActionCombo {
                label: i18n.translation("tone")
                options: root.has(4) ? root.list("available_tones") : []
                current: siren.tone
                onPicked: siren.tone = option
            }
            Slider {
                id: sirenVolume
                width: parent.width
                visible: root.has(8)
                minimumValue: 0
                maximumValue: 100
                stepSize: 5
                value: 100
                valueText: Math.round(value) + "%"
                label: i18n.translation("volume")
            }
            Slider {
                id: sirenDuration
                width: parent.width
                visible: root.has(16)
                minimumValue: 0
                maximumValue: 120
                stepSize: 5
                value: 0
                valueText: value > 0 ? Math.round(value) + " s" : "—"
                label: i18n.translation("duration")
            }
            ActionButtons {
                actions: {
                    var out = []
                    if (root.stateValue !== "on" || !root.has(2))
                        out.push({ "id": "turn_on", "label": i18n.translation("turn_on") })
                    else
                        out.push({ "id": "turn_off", "label": i18n.translation("turn_off") })
                    return out
                }
                onTriggered: {
                    var data = {}
                    if (action === "turn_on") {
                        if (siren.tone.length)
                            data.tone = siren.tone
                        if (sirenVolume.visible)
                            data.volume_level = Math.round(sirenVolume.value) / 100
                        if (sirenDuration.visible && sirenDuration.value > 0)
                            data.duration = Math.round(sirenDuration.value)
                    }
                    root.call(action, data)
                }
            }
        }
    }

    Component {
        id: updateComp
        Column {
            spacing: Theme.paddingMedium
            readonly property bool installing: root.attr("in_progress") === true
                                               || root.num("in_progress", 0) > 0

            DetailItem {
                visible: value.length > 0
                label: i18n.translation("installed_version")
                value: root.text("installed_version")
            }
            DetailItem {
                visible: value.length > 0
                label: i18n.translation("latest_version")
                value: root.text("latest_version")
            }
            TextSwitch {
                id: backupSwitch
                visible: root.has(8) && root.has(1) && root.stateValue === "on"
                text: i18n.translation("create_backup_first")
                checked: true
            }
            BusyIndicator {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: parent.installing
                running: visible
                size: BusyIndicatorSize.Medium
            }
            ActionButtons {
                actions: {
                    var out = []
                    if (parent.installing)
                        return out
                    if (root.stateValue === "on") {
                        if (root.has(1))
                            out.push({ "id": "install", "label": i18n.translation("install") })
                        if (root.attr("auto_update") !== true)
                            out.push({ "id": "skip", "label": i18n.translation("skip") })
                    } else if (root.text("skipped_version").length) {
                        out.push({ "id": "clear_skipped",
                                   "label": i18n.translation("clear_skipped") })
                    }
                    return out
                }
                onTriggered: root.call(action, action === "install" && backupSwitch.visible
                                               ? { "backup": backupSwitch.checked } : {})
            }
        }
    }

    Component {
        id: remoteComp
        ActionCombo {
            label: i18n.translation("activity")
            prettify: false
            options: root.has(4) ? root.list("activity_list") : []
            current: root.text("current_activity")
            onPicked: root.callWith("turn_on", "activity", option)
        }
    }

    Component {
        id: textComp
        Column {
            id: editor
            spacing: Theme.paddingSmall
            readonly property string remote: root.stateValue === "unknown"
                                             || root.stateValue === "unavailable"
                                             ? "" : root.stateValue
            readonly property bool valid: field.text.length >= root.num("min", 0)
                                          && field.text.length <= root.num("max", 255)

            property bool dirty: false

            // Keep what is being typed when the entity changes elsewhere.
            onRemoteChanged: {
                if (!field.activeFocus)
                    field.text = editor.remote
                editor.dirty = field.text !== editor.remote
            }

            function save() {
                if (editor.valid)
                    root.callWith("set_value", "value", field.text)
                field.focus = false
            }

            TextField {
                id: field
                width: parent.width
                label: i18n.translation("value")
                placeholderText: label
                echoMode: root.text("mode") === "password" ? TextInput.Password : TextInput.Normal
                inputMethodHints: root.text("mode") === "password"
                                  ? Qt.ImhNoPredictiveText | Qt.ImhNoAutoUppercase : Qt.ImhNone
                errorHighlight: !editor.valid
                EnterKey.enabled: editor.valid
                EnterKey.iconSource: "image://theme/icon-m-enter-accept"
                EnterKey.onClicked: editor.save()
                onTextChanged: editor.dirty = text !== editor.remote
                Component.onCompleted: text = editor.remote
            }
            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                visible: editor.dirty
                enabled: editor.valid
                text: i18n.translation("save")
                onClicked: editor.save()
            }
        }
    }

    Component {
        id: notifyComp
        Column {
            spacing: Theme.paddingSmall

            TextField {
                id: message
                width: parent.width
                label: i18n.translation("message")
                placeholderText: label
            }
            Button {
                anchors.horizontalCenter: parent.horizontalCenter
                enabled: message.text.length > 0
                text: i18n.translation("send")
                onClicked: {
                    root.callWith("send_message", "message", message.text)
                    message.text = ""
                    message.focus = false
                }
            }
        }
    }

    Component {
        id: counterComp
        Column {
            spacing: Theme.paddingMedium

            ActionStepper {
                mdiIcons: root.mdiIcons
                valueText: root.stateValue
                onStep: root.call(direction > 0 ? "increment" : "decrement")
            }
            ActionButtons {
                actions: [{ "id": "reset", "label": i18n.translation("reset") }]
                onTriggered: root.call(action)
            }
        }
    }

    Component {
        id: timerComp
        ActionButtons {
            actions: {
                var out = []
                if (root.stateValue === "active")
                    out.push({ "id": "pause", "label": i18n.translation("pause") })
                else
                    out.push({ "id": "start", "label": i18n.translation("start") })
                if (root.stateValue === "active" || root.stateValue === "paused") {
                    out.push({ "id": "cancel", "label": i18n.translation("cancel") })
                    out.push({ "id": "finish", "label": i18n.translation("finish") })
                }
                return out
            }
            onTriggered: root.call(action)
        }
    }

    Component {
        id: automationComp
        ActionButtons {
            actions: [{ "id": "trigger", "label": i18n.translation("run") }]
            onTriggered: root.callWith("trigger", "skip_condition", true)
        }
    }

    Component {
        id: scriptComp
        ActionButtons {
            actions: root.stateValue === "on"
                     ? [{ "id": "turn_off", "label": i18n.translation("stop") }] : []
            onTriggered: root.call(action)
        }
    }
}
