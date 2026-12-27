// Rules of app/qml/components/AutoLocation.js, under node:
//   node tests/auto_location_test.js
// The file is QML JavaScript (".pragma library"), so the pragma line is
// dropped before it is evaluated here.
"use strict"
var fs = require("fs")
var path = require("path")
var assert = require("assert")

var src = fs.readFileSync(path.join(__dirname, "../app/qml/components/AutoLocation.js"), "utf8")
        .replace(/^\.pragma library\s*$/m, "")
var mod = { exports: {} }
new Function("module", src)(mod)
var A = mod.exports

var MIN = 60 * 1000
var STALE = 15 * MIN
// ~111 m per 0.001 deg latitude
var HOME = [0.5, 0.5]           // invented: open sea
function north(m) { return [HOME[0] + m / 111000, HOME[1]] }
// A fresh GPS fix (measured now) at [lat, lon].
function gps(st, p, t, acc) { return A.onFix(st, p[0], p[1], acc === undefined ? 10 : acc, "gps", t, t) }
// A network (cell/Wi-Fi) estimate, measured now.
// Two fresh GPS fixes 35 s apart at p: what leaving still takes.
function moveTo(st, p, t) { gps(st, p, t); return gps(st, p, t + 35000) }
function net(st, p, t, acc) { return A.onFix(st, p[0], p[1], acc === undefined ? 56 : acc, "network", t, t) }

var tests = []
function test(name, fn) { tests.push([name, fn]) }

test("first decision seeks once, then waits for the stale interval", function() {
    var st = A.newState()
    var d = A.decide(st, 0, STALE)
    assert.strictEqual(d.seek, true)
    assert.strictEqual(d.reason, "first")
    A.onSeekStart(st, 0)
    gps(st, HOME, 20000)
    A.onSeekEnd(st, true, 20000)
    d = A.decide(st, 5 * MIN, STALE)
    assert.strictEqual(d.seek, false)
    assert.strictEqual(d.reason, "fresh")
    d = A.decide(st, 20000 + STALE, STALE)
    assert.strictEqual(d.seek, true)
    assert.strictEqual(d.reason, "stale")
})

test("indoors all day: failed bursts back off 75 s, 5, 15, 30 min, not every 75 s", function() {
    var st = A.newState()
    var t = 0, seeks = []
    // one decision a minute for 8 hours, every burst finds nothing
    for (; t < 8 * 60 * MIN; t += MIN) {
        var d = A.decide(st, t, STALE)
        if (d.seek) {
            seeks.push(t)
            A.onSeekStart(st, t, d.reason)
            A.onSeekEnd(st, false, t + MIN)
        }
    }
    // old behaviour: one burst every ~2.25 min = ~210 bursts in 8 h
    assert.ok(seeks.length <= 20, "bursts: " + seeks.length)
    var gaps = []
    for (var i = 1; i < seeks.length; i++) gaps.push(seeks[i] - seeks[i - 1])
    assert.ok(gaps[gaps.length - 1] >= 30 * MIN, "last gap " + gaps[gaps.length - 1])
})

test("a new cell tower skips the backoff (after the 2 min gap)", function() {
    var st = A.newState()
    A.onCell(st, "c1", 0)
    A.onSeekStart(st, 0)
    A.onSeekEnd(st, false, MIN)
    A.onSeekStart(st, 3 * MIN)
    A.onSeekEnd(st, false, 4 * MIN)       // failures = 2: backoff 5 min
    assert.strictEqual(A.decide(st, 5 * MIN, STALE).reason, "backoff")
    assert.strictEqual(A.onCell(st, "c2", 5 * MIN), "new")
    var d = A.decide(st, 5 * MIN, STALE)
    assert.strictEqual(d.seek, true)
    assert.strictEqual(d.reason, "cell")
})

test("trigger right after a burst waits for the 2 min gap", function() {
    var st = A.newState()
    A.onCell(st, "c1", 0)
    A.onSeekStart(st, 0)
    A.onSeekEnd(st, true, 10000)
    A.onCell(st, "c2", 30000)
    var d = A.decide(st, 30000, STALE)
    assert.strictEqual(d.seek, false)
    assert.strictEqual(d.reason, "trigger-gap")
    assert.strictEqual(A.decide(st, A.TRIGGER_MIN_GAP_MS, STALE).seek, true)
})

test("ping-pong between two towers is not a move", function() {
    var st = A.newState()
    assert.strictEqual(A.onCell(st, "a", 0), "first")
    assert.strictEqual(A.onCell(st, "b", MIN), "new")   // the first switch counts
    A.onSeekStart(st, MIN)
    var res = []
    for (var t = 2 * MIN; t < 60 * MIN; t += MIN)
        res.push(A.onCell(st, (t / MIN) % 2 ? "a" : "b", t))
    assert.ok(res.every(function(r) { return r === "seen" || r === "same" }), res.join(","))
    assert.strictEqual(st.trigger, "")
})

test("while moving, a tower unseen for over 30 min counts as new again", function() {
    var st = A.newState()
    st.mode = "moving"      // still, the stay's own towers stay known (see below)
    A.onCell(st, "a", 0)
    A.onCell(st, "b", MIN)
    A.onCell(st, "c", 2 * MIN)
    A.onSeekStart(st, 2 * MIN)
    assert.strictEqual(A.onCell(st, "a", 3 * MIN), "seen")
    // c was last seen at 2 min: 38 min later it is forgotten, so new again
    assert.strictEqual(A.onCell(st, "c", 40 * MIN), "new")
})

test("Wi-Fi change triggers, first observation does not", function() {
    var st = A.newState()
    assert.strictEqual(A.onWifi(st, "Work", 0), false)
    assert.strictEqual(A.onWifi(st, "Work", MIN), false)
    assert.strictEqual(A.onWifi(st, "", 2 * MIN), true)
    assert.strictEqual(st.trigger, "wifi")
})

test("driving: still -> moving at 400 m (2 GPS fixes), then a burst a minute, then still after 5 min parked", function() {
    var st = A.newState()
    A.onSeekStart(st, 0)
    gps(st, HOME, 0)
    A.onSeekEnd(st, true, 0)
    var ch = gps(st, north(300), MIN)
    assert.strictEqual(ch, null)
    ch = gps(st, north(450), 2 * MIN)
    assert.strictEqual(ch, null)                       // one fix is a vote, not a move
    assert.strictEqual(st.fixNote, "vote")
    assert.strictEqual(A.wantsMoreFixes(st), true)
    ch = gps(st, north(460), 2 * MIN + 5000)           // too soon to confirm
    assert.strictEqual(ch, null)
    assert.strictEqual(st.fixNote, "early")
    ch = gps(st, north(470), 2 * MIN + 35000)
    assert.deepStrictEqual([ch.from, ch.to], ["still", "moving"])
    // while moving, a burst every minute
    assert.strictEqual(A.decide(st, 3 * MIN, STALE).seek, false)
    var d = A.decide(st, 3 * MIN + 35000, STALE)
    assert.strictEqual(d.seek, true)
    assert.strictEqual(d.reason, "moving")
    // keep driving 10 min, 700 m a minute
    var t = 3 * MIN + 35000, m = 470
    for (var i = 0; i < 10; i++, t += MIN) {
        A.onSeekStart(st, t); m += 700
        gps(st, north(m), t + 10000)
        A.onSeekEnd(st, true, t + 10000)
        assert.strictEqual(st.mode, "moving")
    }
    // parked: fixes within 50 m for 5 min
    var parkedAt = t
    for (; t <= parkedAt + 5 * MIN; t += MIN) {
        A.onSeekStart(st, t)
        ch = gps(st, north(m + 20), t + 10000)
        A.onSeekEnd(st, true, t + 10000)
    }
    assert.strictEqual(st.mode, "still")
})

test("tunnel/metro while moving: 3 failed bursts in a row -> still", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    moveTo(st, north(500), MIN)
    assert.strictEqual(st.mode, "moving")
    A.onSeekStart(st, 2 * MIN); assert.strictEqual(A.onSeekEnd(st, false, 3 * MIN), null)
    A.onSeekStart(st, 4 * MIN); assert.strictEqual(A.onSeekEnd(st, false, 5 * MIN), null)
    A.onSeekStart(st, 10 * MIN)
    var ch = A.onSeekEnd(st, false, 11 * MIN)
    assert.deepStrictEqual([ch.from, ch.to], ["moving", "still"])
})

test("other apps' fixes while moving postpone our own bursts", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    moveTo(st, north(500), MIN)
    A.onSeekStart(st, MIN)
    // navigation app delivers a fix every 20 s
    for (var t = MIN + 20000; t < 10 * MIN; t += 20000) {
        gps(st, [north(500 + t / 100)[0], HOME[1]], t)
        assert.strictEqual(A.decide(st, t + 1000, STALE).seek, false, "t=" + t)
    }
})

test("a fix resets the failure count", function() {
    var st = A.newState()
    A.onSeekStart(st, 0); A.onSeekEnd(st, false, MIN)
    A.onSeekStart(st, 3 * MIN); A.onSeekEnd(st, false, 4 * MIN)
    assert.strictEqual(st.failures, 2)
    gps(st, HOME, 5 * MIN)
    assert.strictEqual(st.failures, 0)
})

test("while moving, a new tower starts a burst after the moving cadence, not 2 min", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    moveTo(st, north(500), MIN)
    assert.strictEqual(st.mode, "moving")
    A.onCell(st, "a", MIN)
    A.onSeekStart(st, 2 * MIN, "moving")
    A.onSeekEnd(st, true, 2 * MIN + 2000)
    A.onCell(st, "b", 2 * MIN + 30000)
    assert.strictEqual(A.decide(st, 2 * MIN + 30000, STALE).reason, "trigger-gap")
    var d = A.decide(st, 2 * MIN + A.MOVING_SEEK_MS, STALE)
    assert.strictEqual(d.seek, true)
    assert.strictEqual(d.reason, "cell")
})

test("still at a desk: each check that finds nothing new doubles the interval, up to 4x", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    var t = 0, gaps = [], last = 0
    for (; t < 6 * 60 * MIN; t += MIN) {
        var d = A.decide(st, t, STALE)
        if (!d.seek) continue
        A.onSeekStart(st, t, d.reason)
        gps(st, HOME, t + 20000)       // the same place
        A.onSeekEnd(st, true, t + 20000)
        gaps.push((t - last) / MIN); last = t
    }
    // 15 min after the fix, then 30, then 60 from there on (a minute more
    // here: the fix comes 20 s into each check, and checks are per minute)
    var want = [15, 30, 60, 60]
    for (var i = 0; i < want.length; i++)
        assert.ok(gaps[i] >= want[i] && gaps[i] <= want[i] + 1, gaps.join(","))
    assert.ok(gaps.length <= 8, "bursts " + gaps.length)
})

test("indoors, a failed check counts as a check: no 75 s retry loop while still", function() {
    var st = A.newState()
    gps(st, HOME, 0)                   // last fix outdoors
    var seeks = []
    for (var t = 0; t < 3 * 60 * MIN; t += MIN) {
        var d = A.decide(st, t, STALE)
        if (!d.seek) continue
        seeks.push(t / MIN)
        A.onSeekStart(st, t, d.reason)
        A.onSeekEnd(st, false, t + 45000)
    }
    // old rule: 15, then every 75 s..30 min (6+ bursts in 3 h); now 15, 45, 105, 165
    assert.deepStrictEqual(seeks, [15, 45, 105, 165], seeks.join(","))
})

test("a trigger alone keeps the still interval; a fix 150 m+ away resets it", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    A.onSeekStart(st, 15 * MIN, "stale"); A.onSeekEnd(st, true, 15 * MIN)
    A.onSeekStart(st, 45 * MIN, "stale"); A.onSeekEnd(st, true, 45 * MIN)
    assert.strictEqual(A.stillStaleMs(st, STALE), 4 * STALE)
    A.onWifi(st, "Office", 46 * MIN)                   // first observation
    A.onWifi(st, "", 50 * MIN)                         // left it: a trigger
    assert.strictEqual(st.trigger, "wifi")
    assert.strictEqual(A.stillStaleMs(st, STALE), 4 * STALE)
    assert.strictEqual(A.onCell(st, "x1", 51 * MIN), "first")
    assert.strictEqual(A.onCell(st, "x2", 52 * MIN), "new")
    assert.strictEqual(A.stillStaleMs(st, STALE), 4 * STALE)
    // the trigger burst finds us where we were (GPS noise: 120 m off at
    // 30 m accuracy is not 150 m of real movement)
    A.onSeekStart(st, 52 * MIN, "wifi")
    gps(st, north(120), 52 * MIN + 10000, 30)
    assert.strictEqual(A.stillStaleMs(st, STALE), 4 * STALE)
    // a fix that shows real movement
    gps(st, north(250), 53 * MIN, 20)
    assert.strictEqual(A.stillStaleMs(st, STALE), STALE)
})

test("trigger bursts count as still checks", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    A.onCell(st, "a", 0)
    for (var i = 1; i <= 3; i++) {
        assert.strictEqual(A.onCell(st, "n" + i, i * 10 * MIN), "new")
        assert.strictEqual(A.decide(st, i * 10 * MIN, STALE).reason, "cell")
        A.onSeekStart(st, i * 10 * MIN, "cell")
        gps(st, HOME, i * 10 * MIN + 10000)
        A.onSeekEnd(st, true, i * 10 * MIN + 10000)
    }
    assert.strictEqual(st.stillChecks, 3)
    assert.strictEqual(A.stillStaleMs(st, STALE), 4 * STALE)
})

test("towers taking turns during a long stay are not a move; a new place starts over", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    A.onCell(st, "o1", 0)
    A.onCell(st, "o2", 5 * MIN)                         // new while settling in
    A.onSeekStart(st, 5 * MIN, "cell")
    A.onCell(st, "o3", 20 * MIN)
    A.onSeekStart(st, 20 * MIN, "cell")    // hours later the same three take turns: never "new"
    var res = []
    for (var t = 60 * MIN; t < 8 * 60 * MIN; t += 47 * MIN)
        res.push(A.onCell(st, ["o1", "o2", "o3"][(t / MIN) % 3], t))
    assert.ok(res.every(function(r) { return r !== "new" }), res.join(","))
    assert.strictEqual(st.trigger, "")
    // drive away and park somewhere else: that place's towers are new there
    moveTo(st, north(5000), 9 * 60 * MIN)
    assert.strictEqual(st.mode, "moving")
    for (var u = 1; u <= 6; u++)
        gps(st, north(5010), 9 * 60 * MIN + u * MIN)
    assert.strictEqual(st.mode, "still")
    assert.deepStrictEqual(Object.keys(st.stayCells), [])
})

test("a false move that stops near the old stay keeps its towers and its interval", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    A.onCell(st, "o1", 0)
    A.onCell(st, "o2", MIN)
    A.onSeekStart(st, MIN, "cell")
    A.onSeekStart(st, 20 * MIN, "stale")
    assert.strictEqual(st.stillChecks, 2)
    // two GPS fixes 450 m off (a reflection, a walk round the block)
    moveTo(st, north(450), 60 * MIN)
    assert.strictEqual(st.mode, "moving")
    // back near where we were (200 m from the stay) for 5 min
    var ch = null
    for (var u = 1; u <= 6; u++)
        ch = gps(st, north(200), 60 * MIN + u * MIN) || ch
    assert.deepStrictEqual([ch.from, ch.to, ch.samePlace], ["moving", "still", true])
    assert.deepStrictEqual(Object.keys(st.stayCells).sort(), ["o1", "o2"])
    assert.strictEqual(st.stillChecks, 2)
    assert.strictEqual(A.onCell(st, "o1", 70 * MIN), "seen")
})

test("still again after a tunnel, far from the last stay: a new stay", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    A.onCell(st, "o1", 0)
    A.onSeekStart(st, 20 * MIN, "stale")
    moveTo(st, north(5000), 60 * MIN)
    for (var i = 0; i < 3; i++) {
        A.onSeekStart(st, (62 + i) * MIN, "moving")
        var ch = A.onSeekEnd(st, false, (62 + i) * MIN + 45000)
    }
    assert.deepStrictEqual([ch.to, ch.samePlace], ["still", false])
    assert.strictEqual(st.stillChecks, 0)
    assert.strictEqual(st.stayChecks, 0)
    assert.deepStrictEqual(Object.keys(st.stayCells), [])
})

test("network fixes never change the mode", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    // cell estimates 950 m off, twice (Mlsdb and the Qt copy), then again
    assert.strictEqual(net(st, north(950), MIN), null)
    assert.strictEqual(net(st, north(950), MIN), null)
    assert.strictEqual(net(st, north(950), 2 * MIN), null)
    assert.strictEqual(st.mode, "still")
    assert.strictEqual(st.fixNote, "network")
    assert.ok(st.fixDistM >= 900, "distM " + st.fixDistM)
    assert.strictEqual(st.lastFixAtMs, 0)              // not a fix for the safety net
    // moving: a network fix where we are does not end the trip
    moveTo(st, north(3000), 10 * MIN)
    assert.strictEqual(st.mode, "moving")
    for (var t = 11 * MIN; t <= 20 * MIN; t += MIN)
        assert.strictEqual(net(st, north(3000), t), null)
    assert.strictEqual(st.mode, "moving")
})

test("still -> moving needs 2 separate GPS fixes, each 400 m beyond their accuracy", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    // 450 m off at 100 m accuracy: could be 350 m, no vote
    gps(st, north(450), MIN, 100)
    gps(st, north(460), MIN + 5000, 100)
    assert.strictEqual(st.moveVotes, 0)
    assert.strictEqual(st.mode, "still")
    // one good fix, delivered twice (hybris + Qt): one vote
    gps(st, north(600), 2 * MIN, 20)
    A.onFix(st, north(600)[0], north(600)[1], 20, "gps", 2 * MIN, 2 * MIN + 30)
    assert.strictEqual(st.moveVotes, 1)
    assert.strictEqual(st.fixNote, "copy")
    assert.strictEqual(st.mode, "still")
    // a fix back near home in between starts the count over
    gps(st, north(100), 2 * MIN + 5000, 20)
    gps(st, north(620), 2 * MIN + 10000, 20)
    assert.strictEqual(st.mode, "still")
    var ch = gps(st, north(640), 2 * MIN + 45000, 20)
    assert.deepStrictEqual([ch.from, ch.to], ["still", "moving"])
})

test("two far fixes seconds apart are no move: a bad re-acquire repeats itself", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    // after a failed burst indoors, the GPS comes back ~1 km off, twice
    gps(st, north(1005), 10 * MIN, 20)
    var ch = gps(st, north(1004), 10 * MIN + 1000, 21)
    assert.strictEqual(ch, null)
    assert.strictEqual(st.fixNote, "early")
    assert.strictEqual(st.moveVotes, 1)
    assert.strictEqual(A.wantsMoreFixes(st), true)  // the burst keeps looking
    // 30 s later the fix is back home: the vote is gone, still stays
    gps(st, north(30), 10 * MIN + 31000, 15)
    assert.strictEqual(st.moveVotes, 0)
    assert.strictEqual(st.mode, "still")
})

test("one vote asks for a confirming burst; a vote too old does not count", function() {
    var st = A.newState()
    A.onSeekStart(st, 0, "first")
    gps(st, HOME, 1000)
    A.onSeekEnd(st, true, 1000)
    A.onSeekStart(st, 20 * MIN, "stale")
    gps(st, north(800), 20 * MIN + 5000)
    A.onSeekEnd(st, true, 20 * MIN + 45000)             // no second fix before the timeout
    var d = A.decide(st, 20 * MIN + 30000, STALE)
    assert.deepStrictEqual([d.seek, d.reason], [false, "fresh"])
    d = A.decide(st, 20 * MIN + A.MOVING_SEEK_MS, STALE)
    assert.deepStrictEqual([d.seek, d.reason], [true, "confirm"])
    // nothing came of it; 6 min later a single far fix is a first vote again
    gps(st, north(820), 26 * MIN)
    assert.strictEqual(st.mode, "still")
    assert.strictEqual(st.moveVotes, 1)
    assert.notStrictEqual(A.decide(st, 40 * MIN, STALE).reason, "confirm")
})

test("cached fixes (older than 30 s) do not count as new", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    var t = 20 * MIN
    A.onSeekStart(st, t, "stale")
    // another app's fix from 90 s ago, 2 km away, surfaced twice
    assert.strictEqual(A.onFix(st, north(2000)[0], north(2000)[1], 20, "gps", t - 90000, t), null)
    assert.strictEqual(A.onFix(st, north(2000)[0], north(2000)[1], 20, "gps", t - 85000, t + 1000), null)
    assert.strictEqual(st.fixNote, "old")
    assert.strictEqual(st.moveVotes, 0)
    assert.strictEqual(st.seekGotFix, false)
    assert.strictEqual(st.lastFixAtMs, 0)
    // and a burst that found only that counts as failed
    A.onSeekEnd(st, st.seekGotFix, t + 45000)
    assert.strictEqual(st.failures, 1)
})

test("a burst that got only a network fix is a failed burst", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    moveTo(st, north(3000), MIN)
    for (var i = 0; i < 3; i++) {
        A.onSeekStart(st, (3 + i) * MIN, "moving")
        net(st, north(3000), (3 + i) * MIN + 10000)
        A.onSeekEnd(st, st.seekGotFix, (3 + i) * MIN + 45000)
    }
    assert.strictEqual(st.mode, "still")               // 3 failed bursts, as in a tunnel
})

test("moving cadence: asking again at waitMs gives a burst every ~60 s, not every 2 min", function() {
    var st = A.newState()
    gps(st, HOME, 0)
    moveTo(st, north(1000), 0)
    var tickAt = 43000                                  // stale-check ticks: 43 s, 103 s, ...
    var wakeAt = Infinity, seeks = [], m = 1000
    for (var t = 0; t < 30 * MIN; t += 250) {
        if (t < tickAt && t < wakeAt) continue
        if (t >= tickAt) tickAt += MIN
        if (t >= wakeAt) wakeAt = Infinity
        var d = A.decide(st, t, STALE)
        if (!d.seek) {
            // the wake timer (LocationReporter.qml autoWakeTimer)
            if (d.waitMs < MIN) wakeAt = t + Math.ceil(d.waitMs) + 250
            continue
        }
        seeks.push(t)
        A.onSeekStart(st, t, d.reason)
        m += 600
        gps(st, north(m), t + 6000)                     // the fix comes 6 s in
        A.onSeekEnd(st, true, t + 6000)
    }
    var gaps = []
    for (var i = 1; i < seeks.length; i++) gaps.push((seeks[i] - seeks[i - 1]) / 1000)
    assert.ok(gaps.every(function(g) { return g <= 62 }), gaps.join(","))
    assert.ok(seeks.length >= 28, "bursts " + seeks.length)
})

test("backoff ladder", function() {
    assert.strictEqual(A.backoffMs(0), 0)
    assert.strictEqual(A.backoffMs(1), 75000)
    assert.strictEqual(A.backoffMs(2), 5 * MIN)
    assert.strictEqual(A.backoffMs(3), 15 * MIN)
    assert.strictEqual(A.backoffMs(4), 30 * MIN)
    assert.strictEqual(A.backoffMs(9), 30 * MIN)
})

test("tag is short, stable and differs per cell", function() {
    assert.strictEqual(A.tag("001-01-1234-5678").length, 6)
    assert.strictEqual(A.tag("001-01-1234-5678"), A.tag("001-01-1234-5678"))
    assert.notStrictEqual(A.tag("001-01-1234-5678"), A.tag("001-01-1234-5679"))
})

var failed = 0
tests.forEach(function(t) {
    try { t[1](); console.log("ok   " + t[0]) }
    catch (e) { failed++; console.log("FAIL " + t[0] + "\n     " + e.message) }
})
console.log(failed ? failed + " failed" : "all " + tests.length + " passed")
process.exit(failed ? 1 : 0)
