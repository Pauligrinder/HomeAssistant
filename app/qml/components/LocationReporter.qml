import QtQuick 2.6
import QtPositioning 5.2
import Nemo.DBus 2.0
import "AutoLocation.js" as Auto

// Location reporter for mobile_app update_location.
// Does not keep GPS running. Listens for GeoClue PositionChanged from other
// apps (Hybris GPS / Mlsdb-BeaconDB). Runs a bounded acquisition burst when
// the last fix is older than the configured stale interval.
//
// Geoclue's startUpdates() does synchronous D-Bus on the UI thread. Do not
// start a self-request until sensors are already running and the dashboard
// is up, or it wedges the app the same way sensor registration used to.
// GeoClue D-Bus listeners are Loader-gated the same way: instantiating them
// at ApplicationWindow construction activated GPS before the first frame.
//
// Auto mode (preset 3): AutoLocation.js decides when to run a burst — on a
// new cell tower, a Wi-Fi change, while moving, or at the stale interval —
// with backoff after bursts that find nothing. Bursts and accepted fixes
// work exactly as in balanced. Its decisions are logged as "Helmsman auto:".
Item {
    id: reporter
    property var hassClient
    // Home on internal owns the tracker — skip GeoClue seeks while pinned.
    // Live location temporarily overrides that pin (sensors.liveLocationActive).
    readonly property bool liveLocation: hassClient && hassClient.sensors
            ? !!hassClient.sensors.liveLocationActive : false
    readonly property bool pinnedHome: hassClient && hassClient.sensors
            && !reporter.liveLocation
            && ((hassClient.sensors.homeOnInternal && hassClient.usingInternalUrl)
                || (hassClient.homeWifiSsid.length > 0
                    && hassClient.currentWifiSsid.length > 0
                    && hassClient.currentWifiSsid.toLowerCase()
                       === hassClient.homeWifiSsid.toLowerCase()))
    property bool enabled: hassClient && hassClient.sensors
            ? hassClient.sensors.locationReporting
              && hassClient.sensors.active
              && !reporter.pinnedHome
            : false
    readonly property int staleMinutes: hassClient && hassClient.sensors
            ? hassClient.sensors.locationStaleMinutes : 15
    readonly property int startDelayMs: 4000
    readonly property int rawLocationPreset: hassClient && hassClient.sensors
            ? hassClient.sensors.locationPreset : 1
    // Auto runs balanced bursts; only when to run them differs.
    readonly property bool autoMode: !reporter.liveLocation && reporter.rawLocationPreset === 3
    readonly property int locationPreset: {
        if (reporter.liveLocation)
            return 2
        return reporter.rawLocationPreset === 3 ? 1 : reporter.rawLocationPreset
    }
    // Accurate may run a slightly longer confirmatory burst; saver/balanced stay short.
    // Live keeps GPS on continuously with a short update interval.
    readonly property int seekTimeoutMs: reporter.liveLocation ? 24 * 60 * 60 * 1000
            : reporter.autoMode && reporter.autoStill ? 45000
            : (locationPreset >= 2 ? 90000 : 60000)
    readonly property int seekUpdateMs: reporter.liveLocation ? 2000
            : (locationPreset >= 2 ? 3000 : 5000)
    readonly property int staleCheckMs: reporter.liveLocation ? 10000 : 60000
    // After a seek that produced nothing usable, retry soon — waiting the full
    // stale interval left daycare pickups with a single failed burst.
    readonly property int failedSeekRetryMs: 75000
    // Never post a fix older than this, even if the user's stale interval is
    // longer. Cached GeoClue dumps from other apps (e.g. an old Helsinki fix)
    // were jumping the device_tracker across the country.
    readonly property int maxPostAgeMs: 120000
    readonly property real maxPostAccuracyM: locationPreset >= 2 ? 150 : 120
    readonly property real confirmJumpM: 400
    property bool seeking: false
    property bool lastSeekGotFix: false
    property double lastFixAtMs: 0
    property double lastSeekAtMs: 0
    property double lastPostedLat: 0
    property double lastPostedLon: 0
    property bool havePostedFix: false
    // Large jumps need a second agreeing sample so one MLS blip cannot move us.
    property double pendingLat: 0
    property double pendingLon: 0
    property double pendingAcc: 0
    property double pendingAtMs: 0
    // When the held sample was measured: a second copy of the same estimate
    // (Qt and Mlsdb, or Qt and hybris, deliver one fix twice) must not
    // count as the agreeing second sample.
    property double pendingFixAtMs: 0
    property bool pendingHasTs: false
    property bool havePending: false

    // Auto mode state (AutoLocation.js) and log bookkeeping.
    property var autoState: Auto.newState()
    // autoState.mode as a property, for the bindings (a still burst is
    // shorter: indoors a fix that comes at all came within 40 s on 12-17)
    property bool autoStill: true
    property string autoReason: ""
    property string autoLastSkip: ""
    property double cellPollPausedUntilMs: 0
    property bool cellPollBusy: false
    function staleMs() {
        return Math.max(5, reporter.staleMinutes) * 60 * 1000
    }

    function maxAcceptAgeMs() {
        return Math.min(reporter.staleMs(), reporter.maxPostAgeMs)
    }

    function nowMs() {
        return Date.now()
    }

    function locationIsStale() {
        if (reporter.lastFixAtMs <= 0)
            return true
        return (reporter.nowMs() - reporter.lastFixAtMs) >= reporter.staleMs()
    }

    function seekCooldownMs() {
        if (reporter.lastSeekGotFix)
            return reporter.staleMs()
        return reporter.failedSeekRetryMs
    }

    function canSelfSeek() {
        if (!reporter.enabled || reporter.seeking)
            return false
        if (reporter.liveLocation)
            return true
        if (reporter.autoMode)
            return reporter.autoDecide()
        if (!reporter.locationIsStale())
            return false
        if (reporter.lastSeekAtMs <= 0)
            return true
        return (reporter.nowMs() - reporter.lastSeekAtMs) >= reporter.seekCooldownMs()
    }

    function accuracyMeters(accuracy) {
        if (accuracy === undefined || accuracy === null)
            return 0
        if (typeof accuracy === "number")
            return accuracy < 0 ? 0 : accuracy
        if (accuracy.horizontal !== undefined && accuracy.horizontal !== null)
            return accuracy.horizontal < 0 ? 0 : accuracy.horizontal
        if (accuracy.length > 1 && accuracy[1] !== undefined)
            return accuracy[1] < 0 ? 0 : accuracy[1]
        return 0
    }

    function approxMeters(lat1, lon1, lat2, lon2) {
        var r = 6371000
        var p1 = lat1 * Math.PI / 180
        var p2 = lat2 * Math.PI / 180
        var dp = (lat2 - lat1) * Math.PI / 180
        var dl = (lon2 - lon1) * Math.PI / 180
        var a = Math.sin(dp / 2) * Math.sin(dp / 2)
                + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) * Math.sin(dl / 2)
        return 2 * r * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
    }

    function clearPending() {
        reporter.havePending = false
        reporter.pendingAtMs = 0
    }

    function holdPending(latitude, longitude, acc, now, fixAtMs, hasTs) {
        reporter.pendingLat = latitude
        reporter.pendingLon = longitude
        reporter.pendingAcc = acc
        reporter.pendingAtMs = now
        reporter.pendingFixAtMs = fixAtMs
        reporter.pendingHasTs = hasTs
        reporter.havePending = true
    }

    // The same estimate as the held one, delivered again (same measurement
    // time, or the very same coordinates): not a second sample.
    function isPendingCopy(latitude, longitude, fixAtMs, hasTs) {
        if (hasTs && reporter.pendingHasTs
                && Math.abs(fixAtMs - reporter.pendingFixAtMs) < 1000)
            return true
        return latitude === reporter.pendingLat && longitude === reporter.pendingLon
    }

    // Whether a fix comes from satellites. Hybris is the GPS provider; Qt's
    // PositionSource passes on whichever GeoClue provider answered, and only
    // GPS fixes carry altitude or speed (Mlsdb gives latitude/longitude).
    function isGpsFix(src, speedMps, altitudeM) {
        if (src === "hybris" || src === "gps")
            return true
        if (src !== "qt")
            return false
        return (altitudeM !== undefined && altitudeM !== null && isFinite(altitudeM))
                || (speedMps !== undefined && speedMps !== null && isFinite(speedMps))
    }

    function acceptFix(latitude, longitude, accuracy, timestampSec, source,
                       speedMps, altitudeM, courseDeg, verticalAccM) {
        if (!reporter.enabled || !hassClient || !hassClient.sensors)
            return false
        if (latitude === undefined || longitude === undefined)
            return false
        if (!isFinite(latitude) || !isFinite(longitude))
            return false

        var now = reporter.nowMs()
        var hasTs = timestampSec !== undefined && timestampSec !== null
                && Number(timestampSec) > 0
        var fixAtMs = hasTs ? Math.min(now, Number(timestampSec) * 1000) : now
        var ageMs = now - fixAtMs
        var acc = reporter.accuracyMeters(accuracy)
        var maxAge = reporter.maxAcceptAgeMs()
        var src = source || "gps"

        // Drop other apps' cached GeoClue positions. A PositionSource burst
        // often surfaces those first; posting them made HA jump to Helsinki.
        if (hasTs && ageMs > maxAge) {
            console.log("Helmsman location: reject stale fix ageSec=",
                        Math.round(ageMs / 1000), "lat=", latitude, "lon=", longitude,
                        "src=", src)
            return false
        }

        // Mlsdb (cell/Wi‑Fi) regularly invents city-scale circles; Hybris GPS
        // is the only source trusted for large moves.
        if (src === "mls") {
            if (acc <= 0 || acc > 80)
                return false
            if (reporter.havePostedFix) {
                var mlsJump = reporter.approxMeters(reporter.lastPostedLat, reporter.lastPostedLon,
                                                    latitude, longitude)
                if (mlsJump > 300)
                    return false
            }
        }

        // Untimestamped first hits while seeking are usually the same cache.
        if (!hasTs && reporter.seeking) {
            var seekAge = now - reporter.lastSeekAtMs
            if (seekAge < 4000 && (acc <= 0 || acc > 75))
                return false
        }

        if (acc > reporter.maxPostAccuracyM) {
            console.log("Helmsman location: reject poor accuracy acc=", acc, "src=", src)
            return false
        }

        // Huge jump from a weak / untimestamped fix: wait for a better one.
        if (reporter.havePostedFix) {
            var jump = reporter.approxMeters(reporter.lastPostedLat, reporter.lastPostedLon,
                                             latitude, longitude)
            if (jump > 2000) {
                if (!hasTs || ageMs > 30000) {
                    console.log("Helmsman location: reject teleport jumpM=",
                                Math.round(jump), "ageSec=", Math.round(ageMs / 1000))
                    return false
                }
                if (acc <= 0 || acc > 100) {
                    console.log("Helmsman location: reject inaccurate teleport acc=", acc)
                    return false
                }
            }

            // Mid-range jumps (neighbourhood bounce / zone flicker) need two
            // agreeing samples, unless the fix is already GPS-tight.
            if (jump > reporter.confirmJumpM && !(acc > 0 && acc <= 35 && ageMs < 20000)) {
                if (!reporter.havePending
                        || (now - reporter.pendingAtMs) > 45000) {
                    reporter.holdPending(latitude, longitude, acc, now, fixAtMs, hasTs)
                    console.log("Helmsman location: hold jump pendingM=",
                                Math.round(jump), "acc=", acc, "src=", src)
                    return false
                }
                if (reporter.isPendingCopy(latitude, longitude, fixAtMs, hasTs)) {
                    console.log("Helmsman location: hold jump copy src=", src)
                    return false
                }
                var agree = reporter.approxMeters(reporter.pendingLat, reporter.pendingLon,
                                                  latitude, longitude)
                if (agree > 75) {
                    reporter.holdPending(latitude, longitude, acc, now, fixAtMs, hasTs)
                    console.log("Helmsman location: pending disagree agreeM=",
                                Math.round(agree), "src=", src)
                    return false
                }
                reporter.clearPending()
            } else if (jump <= reporter.confirmJumpM) {
                reporter.clearPending()
            }
        }

        // Preserve the real fix age so a cached hit cannot postpone the next
        // acquisition as if it had just been measured.
        reporter.lastFixAtMs = fixAtMs
        reporter.lastPostedLat = latitude
        reporter.lastPostedLon = longitude
        reporter.havePostedFix = true
        reporter.lastSeekGotFix = true
        console.log("Helmsman location: accept", latitude, longitude,
                    "acc=", acc, "ageSec=", Math.round(ageMs / 1000), "src=", src)

        // Motion extras only matter on accurate; omit (-1) otherwise.
        var speed = -1
        var alt = -1
        var course = -1
        var vacc = -1
        if (reporter.locationPreset >= 2) {
            if (speedMps !== undefined && speedMps !== null
                    && isFinite(speedMps) && speedMps >= 0)
                speed = speedMps
            if (altitudeM !== undefined && altitudeM !== null
                    && isFinite(altitudeM))
                alt = altitudeM
            if (courseDeg !== undefined && courseDeg !== null
                    && isFinite(courseDeg) && courseDeg >= 0)
                course = courseDeg
            if (verticalAccM !== undefined && verticalAccM !== null
                    && isFinite(verticalAccM) && verticalAccM >= 0)
                vacc = verticalAccM
        }
        hassClient.sensors.updateLocation(latitude, longitude, acc, -1,
                                          speed, alt, course, vacc)
        var gpsFix = reporter.isGpsFix(src, speedMps, altitudeM)
        if (reporter.autoMode)
            reporter.autoFix(latitude, longitude, acc, gpsFix, src, fixAtMs, now)

        // Fresh GPS-quality fix: end the burst early (keep running in live
        // mode). Auto waits for a GPS fix (a network estimate says nothing
        // about movement) and for a second one when the first was far away.
        if (!reporter.liveLocation
                && reporter.seeking && hasTs && ageMs < 30000 && acc > 0 && acc <= 75
                && (!reporter.autoMode
                    || (gpsFix && !Auto.wantsMoreFixes(reporter.autoState))))
            reporter.stopSeek()
        return true
    }

    function acceptGeoclue(fields, timestamp, latitude, longitude, altitude, accuracy, source) {
        // LatitudePresent = 1, LongitudePresent = 2, AltitudePresent = 4
        if (fields !== undefined && fields !== null && fields !== 0
                && (fields & 3) !== 3)
            return
        var alt = undefined
        if (fields !== undefined && fields !== null && (fields & 4)
                && altitude !== undefined && altitude !== null && isFinite(altitude))
            alt = altitude
        reporter.acceptFix(latitude, longitude, accuracy, timestamp, source,
                           undefined, alt, undefined, undefined)
    }

    function powerGps() {
        gpsTech.typedCall("SetProperty",
                          [
                              { "type": "s", "value": "Powered" },
                              { "type": "v", "value": { "type": "b", "value": true } }
                          ],
                          function() {},
                          function() {})
    }

    function startSeek() {
        if (!reporter.canSelfSeek())
            return
        startDelayTimer.stop()
        autoWakeTimer.stop()
        reporter.autoSeekStarted(reporter.autoReason)
        reporter.seeking = true
        reporter.lastSeekGotFix = false
        reporter.lastSeekAtMs = reporter.nowMs()
        reporter.clearPending()
        seekTimeoutTimer.restart()
        reporter.powerGps()
        positionSource.updateInterval = reporter.seekUpdateMs
        positionSource.active = true
    }

    function stopSeek() {
        startDelayTimer.stop()
        seekTimeoutTimer.stop()
        var wasSeeking = reporter.seeking
        reporter.seeking = false
        positionSource.active = false
        if (wasSeeking)
            reporter.autoSeekEnded()
    }

    // ---- Auto mode -------------------------------------------------------

    function autoLog(message) {
        reporter.autoStill = reporter.autoState.mode === "still"
        console.log("Helmsman auto: " + message
                    + " mode=" + reporter.autoState.mode
                    + " failures=" + reporter.autoState.failures)
    }

    function autoLogChange(change, why) {
        if (change)
            reporter.autoLog(change.from + "->" + change.to
                             + (change.distM >= 0 ? " distM=" + change.distM : "")
                             + (change.samePlace ? " same place (stay kept)" : "")
                             + " on " + why)
    }

    // An accepted fix, for the mode. Logs mode changes, move votes, and
    // fixes it ignored that would otherwise have looked like a move.
    function autoFix(latitude, longitude, acc, gpsFix, src, fixAtMs, now) {
        var st = reporter.autoState
        var why = "fix acc=" + Math.round(acc) + " src=" + src
        var change = Auto.onFix(st, latitude, longitude, acc,
                                gpsFix ? "gps" : "network", fixAtMs, now)
        if (change) {
            reporter.autoLogChange(change, why)
        } else if (st.fixNote === "vote") {
            reporter.autoLog("move vote distM=" + st.fixDistM + " on " + why)
        } else if ((st.fixNote === "network" || st.fixNote === "old")
                   && st.fixDistM >= Auto.MOVE_START_M) {
            reporter.autoLog("ignored " + st.fixNote + " fix distM=" + st.fixDistM
                             + " ageS=" + Math.round((now - fixAtMs) / 1000) + " " + why)
        }
    }

    // Whether auto wants a burst now; logs why not when that changes (not
    // "fresh": that is every tick). A wait shorter than the stale-check
    // tick is timed exactly, so the moving cadence stays at ~55 s instead
    // of slipping to the tick after next.
    function autoDecide() {
        var d = Auto.decide(reporter.autoState, reporter.nowMs(), reporter.staleMs())
        if (d.seek) {
            reporter.autoReason = d.reason
            reporter.autoLastSkip = ""
            return true
        }
        if (d.waitMs > 0 && d.waitMs < reporter.staleCheckMs) {
            autoWakeTimer.interval = Math.ceil(d.waitMs) + 250
            autoWakeTimer.restart()
        }
        if (d.reason !== reporter.autoLastSkip) {
            reporter.autoLastSkip = d.reason
            if (d.reason !== "fresh")
                reporter.autoLog("wait reason=" + d.reason + " nextInS=" + Math.round(d.waitMs / 1000))
        }
        return false
    }

    function autoSeekStarted(reason) {
        if (!reporter.autoMode)
            return
        Auto.onSeekStart(reporter.autoState, reporter.nowMs(), reason)
        reporter.autoLog("burst start reason=" + (reason || "?"))
        reporter.autoReason = ""
    }

    function autoSeekEnded() {
        if (!reporter.autoMode)
            return
        var now = reporter.nowMs()
        var st = reporter.autoState
        var tookS = Math.round((now - reporter.lastSeekAtMs) / 1000)
        // Only a fresh GPS fix counts: a network estimate or another app's
        // cached fix does not show where we are now.
        var gotGps = st.seekGotFix
        // Cut short because reporting stopped (back on home Wi-Fi, switched
        // off): not a burst that failed to find us, so no backoff step.
        if (!reporter.enabled && !gotGps) {
            reporter.autoLog("burst cancelled tookS=" + tookS)
            return
        }
        var change = Auto.onSeekEnd(st, gotGps, now)
        reporter.autoLog("burst end gps=" + gotGps
                         + " anyFix=" + reporter.lastSeekGotFix + " tookS=" + tookS
                         + (st.mode === "still"
                            ? " checks=" + st.stillChecks + " safetyMin="
                              + Math.round(Auto.stillStaleMs(st, reporter.staleMs()) / 60000)
                            : ""))
        reporter.autoLogChange(change, "failed bursts")
    }

    // Serving cell from oFono, then a decision. Cheap: one D-Bus call per
    // stale-check tick, only while auto runs. Errors (no modem, sandbox
    // refusal) pause polling for 10 minutes; auto then works without cells.
    function autoPollCell() {
        var now = reporter.nowMs()
        // Know the current network before it changes, so the first change
        // (leaving it) counts as a trigger.
        if (reporter.autoState.lastWifi === null && hassClient)
            Auto.onWifi(reporter.autoState, hassClient.currentWifiSsid, now)
        if (reporter.cellPollBusy || now < reporter.cellPollPausedUntilMs) {
            reporter.autoMaybeSeek()
            return
        }
        reporter.cellPollBusy = true
        cellReg.typedCall("GetProperties", [],
            function(props) {
                reporter.cellPollBusy = false
                var key = ""
                if (props && props.CellId !== undefined && props.CellId !== null)
                    key = [props.MobileCountryCode, props.MobileNetworkCode,
                           props.LocationAreaCode, props.CellId].join("-")
                var r = Auto.onCell(reporter.autoState, key, reporter.nowMs())
                if (r === "new" || r === "seen" || r === "first")
                    reporter.autoLog("cell " + r + " tag=" + Auto.tag(key)
                                     + " tech=" + (props && props.Technology ? props.Technology : "?"))
                reporter.autoMaybeSeek()
            },
            function(error, message) {
                reporter.cellPollBusy = false
                reporter.cellPollPausedUntilMs = reporter.nowMs() + 10 * 60 * 1000
                reporter.autoLog("cell unavailable: " + error + " " + (message || "")
                                 + " (retry in 10 min)")
                reporter.autoMaybeSeek()
            })
    }

    function autoMaybeSeek() {
        if (reporter.autoMode && reporter.canSelfSeek())
            reporter.startSeek()
    }

    function applyMode() {
        startDelayTimer.stop()
        if (!reporter.enabled) {
            reporter.stopSeek()
            return
        }
        if (reporter.liveLocation) {
            if (!reporter.seeking)
                reporter.refreshNow()
            else {
                positionSource.updateInterval = reporter.seekUpdateMs
                seekTimeoutTimer.restart()
            }
            return
        }
        // Leaving live mode: drop the continuous GPS session first.
        if (reporter.seeking)
            reporter.stopSeek()
        if (reporter.canSelfSeek())
            startDelayTimer.start()
    }

    function refreshNow() {
        if (!reporter.enabled)
            return
        // Force a new acquisition even if the last accepted fix is still
        // within the stale window — "Update location now" / leaving home Wi‑Fi
        // must not reuse a cached fix.
        if (reporter.seeking)
            reporter.stopSeek()
        startDelayTimer.stop()
        autoWakeTimer.stop()
        reporter.autoSeekStarted("refresh")
        reporter.seeking = true
        reporter.lastSeekGotFix = false
        reporter.lastSeekAtMs = reporter.nowMs()
        reporter.clearPending()
        seekTimeoutTimer.restart()
        reporter.powerGps()
        positionSource.updateInterval = reporter.seekUpdateMs
        positionSource.active = true
    }

    onEnabledChanged: reporter.applyMode()
    onStaleMinutesChanged: {
        if (reporter.enabled && reporter.canSelfSeek())
            reporter.applyMode()
    }

    Timer {
        id: startDelayTimer
        interval: reporter.startDelayMs
        repeat: false
        onTriggered: {
            if (reporter.canSelfSeek())
                reporter.startSeek()
        }
    }

    // Auto: the next decision when it is due before the next stale tick.
    Timer {
        id: autoWakeTimer
        repeat: false
        onTriggered: reporter.autoMaybeSeek()
    }

    Timer {
        id: seekTimeoutTimer
        interval: reporter.seekTimeoutMs
        repeat: false
        onTriggered: reporter.stopSeek()
    }

    Timer {
        id: staleCheckTimer
        interval: reporter.staleCheckMs
        repeat: true
        running: reporter.enabled
        onTriggered: {
            if (reporter.autoMode) {
                reporter.autoPollCell()
                return
            }
            if (reporter.canSelfSeek())
                reporter.startSeek()
        }
    }

    PositionSource {
        id: positionSource
        active: false
        preferredPositioningMethods: PositionSource.AllPositioningMethods

        onPositionChanged: {
            var coord = position.coordinate
            if (!coord || !coord.isValid)
                return
            var accuracy = position.horizontalAccuracy
            var ts = 0
            if (position.timestamp && !isNaN(position.timestamp.getTime())
                    && position.timestamp.getTime() > 0)
                ts = position.timestamp.getTime() / 1000
            var speed = (position.speedValid === true) ? position.speed : undefined
            var alt = (coord.altitude !== undefined && isFinite(coord.altitude))
                    ? coord.altitude : undefined
            var course = (position.directionValid === true)
                    ? position.direction : undefined
            var vacc = (typeof position.verticalAccuracyValid !== "undefined"
                        && position.verticalAccuracyValid === true)
                    ? position.verticalAccuracy : undefined
            reporter.acceptFix(coord.latitude, coord.longitude, accuracy, ts, "qt",
                               speed, alt, course, vacc)
        }
    }

    // Serving cell for auto mode (polled, not subscribed: NetworkRegistration
    // also signals every signal-strength change).
    DBusInterface {
        id: cellReg
        bus: DBus.SystemBus
        service: "org.ofono"
        path: "/ril_0"
        iface: "org.ofono.NetworkRegistration"
    }

    DBusInterface {
        id: gpsTech
        bus: DBus.SystemBus
        service: "net.connman"
        path: "/net/connman/technology/gps"
        iface: "net.connman.Technology"
    }

    // Only subscribe once location reporting is actually on. Creating these
    // at window construction D-Bus-activated Hybris GPS before first paint.
    Loader {
        active: reporter.enabled
        sourceComponent: geoclueListeners
    }

    Component {
        id: geoclueListeners
        Item {
            DBusInterface {
                bus: DBus.SessionBus
                service: "org.freedesktop.Geoclue.Providers.Hybris"
                path: "/org/freedesktop/Geoclue/Providers/Hybris"
                iface: "org.freedesktop.Geoclue.Position"
                signalsEnabled: true
                function positionChanged(fields, timestamp, latitude, longitude, altitude, accuracy) {
                    reporter.acceptGeoclue(fields, timestamp, latitude, longitude, altitude, accuracy, "hybris")
                }
            }

            DBusInterface {
                bus: DBus.SessionBus
                service: "org.freedesktop.Geoclue.Providers.Mlsdb"
                path: "/org/freedesktop/Geoclue/Providers/Mlsdb"
                iface: "org.freedesktop.Geoclue.Position"
                signalsEnabled: true
                function positionChanged(fields, timestamp, latitude, longitude, altitude, accuracy) {
                    reporter.acceptGeoclue(fields, timestamp, latitude, longitude, altitude, accuracy, "mls")
                }
            }
        }
    }

    Connections {
        target: hassClient && hassClient.sensors ? hassClient.sensors : null
        onLocationReportingChanged: reporter.applyMode()
        onActiveChanged: reporter.applyMode()
        onLocationStaleMinutesChanged: reporter.applyMode()
        onLiveLocationActiveChanged: reporter.applyMode()
        onLocationRefreshRequested: reporter.refreshNow()
        onLocationPresetChanged: {
            reporter.autoState = Auto.newState()
            reporter.autoStill = true
            reporter.autoLastSkip = ""
            autoWakeTimer.stop()
            // Read the setting itself: the autoMode binding may not have
            // caught up with this change yet.
            if (hassClient.sensors.locationPreset === 3)
                reporter.autoLog("on (stale interval " + reporter.staleMinutes + " min)")
            reporter.applyMode()
        }
    }

    Connections {
        target: hassClient ? hassClient : null
        onCurrentWifiSsidChanged: {
            if (!reporter.autoMode)
                return
            if (Auto.onWifi(reporter.autoState, hassClient.currentWifiSsid, reporter.nowMs()))
                reporter.autoLog("wifi changed connected="
                                 + (hassClient.currentWifiSsid.length > 0))
            reporter.autoMaybeSeek()
        }
    }

    Connections {
        target: Qt.application
        onStateChanged: {
            if (Qt.application.state === Qt.ApplicationActive)
                reporter.applyMode()
        }
    }
}
