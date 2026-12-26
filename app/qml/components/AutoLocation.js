.pragma library
// Auto location mode: when to run a GPS burst, decided from cheap signals.
//
// The other modes run a burst whenever the last fix is older than the stale
// interval, and retry 75 s after a burst that found nothing, for as long as
// nothing is found (indoors: all day). Auto instead keeps two states:
//
// still  - no periodic bursts. A burst runs when something suggests we
//          moved: a cell tower not seen in the last half hour, a Wi-Fi
//          network change, or the stale interval as a safety net.
// moving - entered when a fix is MOVE_START_M or more from where we were
//          still. A burst runs every MOVING_SEEK_MS (skipped while other
//          apps' fixes keep arriving). Back to still once fixes stay within
//          STILL_RADIUS_M for STILL_AFTER_MS, or after MOVING_FAILS_TO_STILL
//          bursts in a row found nothing.
//
// Bursts that find nothing back off (BACKOFF_MS) instead of retrying every
// 75 s; a movement trigger skips the backoff, so a real move is never
// missed for long. Pure functions over a plain state object, so the rules
// can be tested outside QML (tests/auto_location_test.js).

var MOVE_START_M = 400
var STILL_RADIUS_M = 150
var STILL_AFTER_MS = 5 * 60 * 1000
// A little under the 60 s stale-check tick that asks, so a tick firing a
// bit early does not skip a whole minute.
var MOVING_SEEK_MS = 55 * 1000
var TRIGGER_MIN_GAP_MS = 2 * 60 * 1000
var CELL_FORGET_MS = 30 * 60 * 1000
var BACKOFF_MS = [75 * 1000, 5 * 60 * 1000, 15 * 60 * 1000, 30 * 60 * 1000]
// Still, the stale interval is only a safety net: each check that finds
// nothing new (a fix where we were, or no fix indoors) doubles it, up to
// STILL_STALE_MAX_FACTOR times; anything that suggests a move resets it.
var STILL_STALE_MAX_FACTOR = 4
var MOVING_FAILS_TO_STILL = 3
var MAX_CELLS = 32

function newState() {
    return {
        mode: "still",
        // still: where we were still. moving: start of the current
        // stillness check (reset whenever a fix leaves STILL_RADIUS_M).
        anchorLat: 0, anchorLon: 0, anchorAtMs: 0, haveAnchor: false,
        lastFixAtMs: -1,      // -1 = never
        lastSeekAtMs: -1,
        failures: 0,
        trigger: "",          // pending movement trigger ("" = none)
        stillChecks: 0,       // stale checks since we became still
        lastCell: "",
        cells: {},            // cell key -> last seen (ms)
        stayCells: {},        // cells seen while still here (this stay)
        lastWifi: null        // null until first observed
    }
}

function meters(lat1, lon1, lat2, lon2) {
    var r = 6371000
    var p1 = lat1 * Math.PI / 180
    var p2 = lat2 * Math.PI / 180
    var dp = (lat2 - lat1) * Math.PI / 180
    var dl = (lon2 - lon1) * Math.PI / 180
    var a = Math.sin(dp / 2) * Math.sin(dp / 2)
            + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) * Math.sin(dl / 2)
    return 2 * r * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))
}

// Short, stable tag for a cell key, so the log can show "new vs. seen"
// without writing tower identifiers (which locate the phone) to disk.
function tag(key) {
    var h = 5381
    for (var i = 0; i < key.length; i++)
        h = ((h * 33) ^ key.charCodeAt(i)) >>> 0
    return ("000000" + (h & 0xffffff).toString(16)).slice(-6)
}

function forgetOldCells(st, now) {
    var keys = Object.keys(st.cells)
    for (var i = 0; i < keys.length; i++) {
        if (now - st.cells[keys[i]] > CELL_FORGET_MS)
            delete st.cells[keys[i]]
    }
    keys = Object.keys(st.cells)
    if (keys.length > MAX_CELLS) {
        keys.sort(function(a, b) { return st.cells[a] - st.cells[b] })
        for (var j = 0; j < keys.length - MAX_CELLS; j++)
            delete st.cells[keys[j]]
    }
}

// The serving cell, as observed now. Returns "same", "first", "seen"
// (back to a tower of the last half hour: ping-pong, not a move) or "new"
// (sets a pending trigger).
function onCell(st, key, now) {
    if (!key)
        return "none"
    forgetOldCells(st, now)
    var result
    if (st.lastCell === "")
        result = "first"
    else if (key === st.lastCell)
        result = "same"
    else if (st.cells[key] !== undefined
             || (st.mode === "still" && st.stayCells[key] !== undefined))
        result = "seen"
    else
        result = "new"
    st.cells[key] = now
    st.lastCell = key
    // While still, every tower seen here belongs to this place for the rest
    // of the stay: towers taking turns over hours are not a move.
    if (st.mode === "still")
        st.stayCells[key] = now
    if (result === "new") {
        st.trigger = "cell"
        st.stillChecks = 0
    }
    return result
}

// The connected Wi-Fi network ("" when none). A change sets a trigger;
// the first observation does not.
function onWifi(st, ssid, now) {
    var s = ssid || ""
    if (st.lastWifi === null) {
        st.lastWifi = s
        return false
    }
    if (s === st.lastWifi)
        return false
    st.lastWifi = s
    st.trigger = "wifi"
    st.stillChecks = 0
    return true
}

// An accepted (posted) fix, from a burst or from another app. Returns the
// mode change, if any: { from, to, distM }.
function onFix(st, lat, lon, now) {
    st.lastFixAtMs = now
    st.failures = 0
    if (!st.haveAnchor) {
        st.anchorLat = lat
        st.anchorLon = lon
        st.anchorAtMs = now
        st.haveAnchor = true
        return null
    }
    var d = meters(st.anchorLat, st.anchorLon, lat, lon)
    if (st.mode === "still") {
        if (d >= MOVE_START_M) {
            st.mode = "moving"
            st.stillChecks = 0
            st.anchorLat = lat
            st.anchorLon = lon
            st.anchorAtMs = now
            return { from: "still", to: "moving", distM: Math.round(d) }
        }
        return null
    }
    // moving
    if (d > STILL_RADIUS_M) {
        st.anchorLat = lat
        st.anchorLon = lon
        st.anchorAtMs = now
        return null
    }
    if (now - st.anchorAtMs >= STILL_AFTER_MS) {
        enterStill(st)
        return { from: "moving", to: "still", distM: Math.round(d) }
    }
    return null
}

// A new place: its own towers, and the safety net back at its start.
function enterStill(st) {
    st.mode = "still"
    st.stillChecks = 0
    st.stayCells = {}
}

// reason: what decide() gave ("stale" counts as a still check).
function onSeekStart(st, now, reason) {
    st.lastSeekAtMs = now
    st.trigger = ""
    if (reason === "stale" && st.mode === "still")
        st.stillChecks += 1
}

// The stale interval while still: doubled per check that found nothing new.
function stillStaleMs(st, staleMs) {
    return staleMs * Math.min(Math.pow(2, st.stillChecks), STILL_STALE_MAX_FACTOR)
}

// A burst ended. Returns the mode change, if any.
function onSeekEnd(st, gotFix, now) {
    if (gotFix)
        return null
    st.failures += 1
    if (st.mode === "moving" && st.failures >= MOVING_FAILS_TO_STILL) {
        enterStill(st)
        return { from: "moving", to: "still", distM: -1 }
    }
    return null
}

function backoffMs(failures) {
    if (failures <= 0)
        return 0
    return BACKOFF_MS[Math.min(failures, BACKOFF_MS.length) - 1]
}

// Whether to start a burst now. Returns { seek, reason, waitMs }:
// reason is the trigger ("cell", "wifi"), "moving", "stale", "first", or
// why not ("trigger-gap", "backoff", "fresh").
function decide(st, now, staleMs) {
    var sinceSeek = st.lastSeekAtMs >= 0 ? now - st.lastSeekAtMs : Infinity
    var sinceFix = st.lastFixAtMs >= 0 ? now - st.lastFixAtMs : Infinity
    if (st.trigger !== "") {
        // moving: bursts run every MOVING_SEEK_MS anyway, a trigger need
        // not wait longer than that
        var gap = st.mode === "moving" ? MOVING_SEEK_MS : TRIGGER_MIN_GAP_MS
        if (sinceSeek >= gap)
            return { seek: true, reason: st.trigger, waitMs: 0 }
        return { seek: false, reason: "trigger-gap", waitMs: gap - sinceSeek }
    }
    var back = backoffMs(st.failures)
    if (sinceSeek < back)
        return { seek: false, reason: "backoff", waitMs: back - sinceSeek }
    if (st.lastFixAtMs < 0 && st.lastSeekAtMs < 0)
        return { seek: true, reason: "first", waitMs: 0 }
    if (st.mode === "moving") {
        var since = Math.min(sinceSeek, sinceFix)
        if (since >= MOVING_SEEK_MS)
            return { seek: true, reason: "moving", waitMs: 0 }
        return { seek: false, reason: "fresh", waitMs: MOVING_SEEK_MS - since }
    }
    // still: a check that found nothing (indoors) counts as a check too, so
    // the safety net does not turn into the 75 s retry loop
    var still = stillStaleMs(st, staleMs)
    var sinceCheck = Math.min(sinceFix, sinceSeek)
    if (sinceCheck >= still)
        return { seek: true, reason: "stale", waitMs: 0 }
    return { seek: false, reason: "fresh", waitMs: still - sinceCheck }
}

// For tests run under node; QML ignores this.
if (typeof module !== "undefined")
    module.exports = {
        newState: newState, onCell: onCell, onWifi: onWifi, onFix: onFix,
        onSeekStart: onSeekStart, onSeekEnd: onSeekEnd, decide: decide,
        backoffMs: backoffMs, meters: meters, tag: tag, stillStaleMs: stillStaleMs,
        MOVE_START_M: MOVE_START_M, STILL_AFTER_MS: STILL_AFTER_MS,
        MOVING_SEEK_MS: MOVING_SEEK_MS, TRIGGER_MIN_GAP_MS: TRIGGER_MIN_GAP_MS,
        CELL_FORGET_MS: CELL_FORGET_MS, BACKOFF_MS: BACKOFF_MS
    }
