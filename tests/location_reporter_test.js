// LocationReporter.qml's fix filter (acceptFix and its helpers), under node:
//   node tests/location_reporter_test.js
// The functions are cut out of the QML file and run against a stand-in
// `reporter` / `hassClient`, with the real AutoLocation.js.
"use strict"
var fs = require("fs")
var path = require("path")
var assert = require("assert")

var dir = path.join(__dirname, "../app/qml/components")
var autoSrc = fs.readFileSync(path.join(dir, "AutoLocation.js"), "utf8")
        .replace(/^\.pragma library\s*$/m, "")
var autoMod = { exports: {} }
new Function("module", autoSrc)(autoMod)
var Auto = autoMod.exports

var qml = fs.readFileSync(path.join(dir, "LocationReporter.qml"), "utf8")

// The source of `function name(...) { ... }`, by brace matching.
function cut(name) {
    var start = qml.indexOf("function " + name + "(")
    assert.ok(start >= 0, "no function " + name)
    var i = qml.indexOf("{", start), depth = 0
    for (; i < qml.length; i++) {
        if (qml[i] === "{") depth++
        else if (qml[i] === "}" && --depth === 0) break
    }
    return qml.slice(start, i + 1)
}

var NAMES = ["accuracyMeters", "approxMeters", "clearPending", "holdPending",
             "isPendingCopy", "isGpsFix", "acceptFix", "autoFix", "autoSeekEnded"]

var MIN = 60000
var T0 = 1700000000000                                  // an arbitrary "now"
var HOME = [0.5, 0.5]           // invented: open sea
function north(m) { return [HOME[0] + m / 111000, HOME[1]] }

function makeReporter() {
    var posted = []
    var r = {
        enabled: true, liveLocation: false, autoMode: true, seeking: true,
        locationPreset: 1, maxPostAccuracyM: 120, confirmJumpM: 400,
        lastSeekAtMs: T0 - 20000, lastFixAtMs: 0, lastSeekGotFix: false,
        lastPostedLat: 0, lastPostedLon: 0, havePostedFix: false,
        pendingLat: 0, pendingLon: 0, pendingAcc: 0, pendingAtMs: 0,
        pendingFixAtMs: 0, pendingHasTs: false, havePending: false,
        autoState: Auto.newState(), autoLines: [], stopped: 0, now: T0,
        nowMs: function() { return r.now },
        maxAcceptAgeMs: function() { return 120000 },
        staleMs: function() { return 15 * MIN },
        stopSeek: function() { r.stopped++; r.seeking = false },
        autoLog: function(m) { r.autoLines.push(m) },
        autoLogChange: function(c, why) { if (c) r.autoLines.push(c.from + "->" + c.to + " on " + why) }
    }
    var hassClient = { sensors: { updateLocation: function(lat, lon, acc) { posted.push([lat, lon, acc]) } } }
    var quiet = { log: function() {} }
    var fns = new Function("reporter", "hassClient", "Auto", "console",
                           NAMES.map(cut).join("\n") + "\nreturn {" +
                           NAMES.map(function(n) { return n + ": " + n }).join(", ") + "}")(
                               r, hassClient, Auto, quiet)
    for (var k in fns) r[k] = fns[k]
    r.posted = posted
    return r
}

// One fix as the PositionSource handler / GeoClue listener would pass it.
// ts in ms (0 = none); qt fixes from GPS carry altitude.
function fix(r, p, acc, tsMs, src, alt) {
    return r.acceptFix(p[0], p[1], acc, tsMs ? tsMs / 1000 : 0, src,
                       undefined, alt, undefined, undefined)
}

// Settled at home: posted fix and a still anchor there.
function atHome() {
    var r = makeReporter()
    assert.strictEqual(fix(r, HOME, 10, T0, "hybris"), true)
    r.seeking = true
    r.stopped = 0
    r.now = T0 + 20 * MIN
    r.lastSeekAtMs = r.now
    Auto.onSeekStart(r.autoState, r.now, "cell")
    return r
}

var tests = []
function test(name, fn) { tests.push([name, fn]) }

test("a Qt copy of the held estimate is not the agreeing second sample", function() {
    var r = atHome()
    var far = north(930), ts = r.now - 1000
    assert.strictEqual(fix(r, far, 56, ts, "qt"), false)          // held
    assert.strictEqual(r.havePending, true)
    r.now += 10000
    assert.strictEqual(fix(r, far, 56, ts, "qt"), false)          // same estimate again
    assert.strictEqual(fix(r, far, 56, ts, "mls"), false)         // and its Mlsdb copy
    assert.strictEqual(r.posted.length, 1)
    // a new measurement that agrees is
    assert.strictEqual(fix(r, north(940), 50, r.now - 500, "hybris"), true)
    assert.strictEqual(r.posted.length, 2)
})

test("an untimestamped copy (same coordinates) does not confirm either", function() {
    var r = atHome()
    r.seeking = false
    var far = north(930)
    assert.strictEqual(fix(r, far, 60, 0, "qt"), false)
    r.now += 3000
    assert.strictEqual(fix(r, far, 60, 0, "qt"), false)
    assert.strictEqual(fix(r, north(935), 60, 0, "qt"), true)
})

test("GPS or not: hybris yes, Mlsdb no, Qt only with altitude or speed", function() {
    var r = makeReporter()
    assert.strictEqual(r.isGpsFix("hybris"), true)
    assert.strictEqual(r.isGpsFix("mls"), false)
    assert.strictEqual(r.isGpsFix("qt", undefined, undefined), false)
    assert.strictEqual(r.isGpsFix("qt", undefined, 21.5), true)
    assert.strictEqual(r.isGpsFix("qt", 3.2, undefined), true)
    assert.strictEqual(r.isGpsFix("qt", undefined, NaN), false)
})

test("auto: a network estimate far away (posted) neither moves us nor ends the burst", function() {
    var r = atHome()
    var ts = r.now - 1000
    fix(r, north(950), 56, ts, "qt")                               // held
    fix(r, north(955), 56, ts + 5000, "qt")                        // confirmed: posted
    assert.strictEqual(r.posted.length, 2)
    assert.strictEqual(r.autoState.mode, "still")
    assert.strictEqual(r.autoState.seekGotFix, false)
    assert.strictEqual(r.stopped, 0)                               // burst goes on for GPS
    assert.ok(r.autoLines.some(function(l) { return /^ignored network fix distM=9\d\d/.test(l) }),
              r.autoLines.join("|"))
})

test("auto: two GPS fixes far away move us; the first one keeps the burst going", function() {
    var r = atHome()
    assert.strictEqual(fix(r, north(900), 20, r.now - 1000, "hybris"), true)   // GPS-tight: posted
    assert.strictEqual(r.autoState.mode, "still")
    assert.strictEqual(r.stopped, 0)
    assert.ok(r.autoLines.some(function(l) { return /^move vote/.test(l) }), r.autoLines.join("|"))
    assert.strictEqual(fix(r, north(900), 20, r.now - 1000, "qt", 12.0), true) // its Qt copy
    assert.strictEqual(r.autoState.mode, "still")
    r.now += 5000
    fix(r, north(905), 18, r.now - 1000, "hybris")                 // too soon to confirm
    assert.strictEqual(r.autoState.mode, "still")
    assert.strictEqual(r.stopped, 0)                               // the burst keeps looking
    r.now += 30000
    assert.strictEqual(fix(r, north(910), 18, r.now - 1000, "hybris"), true)
    assert.strictEqual(r.autoState.mode, "moving")
    assert.strictEqual(r.stopped, 1)
})

test("auto: another app's cached fix does not count as a new fix", function() {
    var r = atHome()
    assert.strictEqual(fix(r, north(30), 20, r.now - 90000, "qt", 10.0), true) // posted (< 120 s)
    assert.strictEqual(r.autoState.seekGotFix, false)
    assert.strictEqual(r.autoState.lastFixAtMs, T0)
    assert.strictEqual(r.stopped, 0)
})

test("auto: a burst with only a network fix ends as failed (backoff), not as found", function() {
    var r = atHome()
    r.lastSeekGotFix = false
    fix(r, north(20), 56, r.now - 500, "mls")                      // posted, near home
    assert.strictEqual(r.lastSeekGotFix, true)                     // the other modes' flag
    r.now += 45000
    r.autoSeekEnded()
    assert.strictEqual(r.autoState.failures, 1)
    assert.ok(/^burst end gps=false anyFix=true/.test(r.autoLines[r.autoLines.length - 1]),
              r.autoLines.join("|"))
})

var failed = 0
tests.forEach(function(t) {
    try { t[1](); console.log("ok   " + t[0]) }
    catch (e) { failed++; console.log("FAIL " + t[0] + "\n     " + e.message) }
})
console.log(failed ? failed + " failed" : "all " + tests.length + " passed")
process.exit(failed ? 1 : 0)
