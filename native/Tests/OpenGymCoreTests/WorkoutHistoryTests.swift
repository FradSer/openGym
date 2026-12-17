import Testing
@testable import OpenGymCore

/// Ground truth for every expected value comes from running the upstream JS helpers
/// (frontend/src/lib/history.js, workout-model.js, finish-workout.js) under Node.
struct WorkoutHistoryTests {

    // Builders: dictionary literals keep the fixtures close to the JSON shape.
    private func row(_ w: Double? = nil, _ r: Double? = nil, done: Bool = true,
                     extra: [String: JSONValue] = [:]) -> JSONValue {
        var d = extra
        if let w { d["w"] = .number(w) }
        if let r { d["r"] = .number(r) }
        d["done"] = .bool(done)
        return .object(d)
    }
    private func entry(_ id: String, _ sets: [JSONValue], extra: [String: JSONValue] = [:]) -> JSONValue {
        var d = extra
        d["id"] = .string(id); d["sets"] = .array(sets)
        return .object(d)
    }
    private func workout(_ entries: [JSONValue], extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var d = extra
        d["id"] = .string("w"); d["d"] = .string("2026-08-08"); d["start"] = .number(1000)
        d["name"] = .string("Push"); d["bw"] = .number(80); d["entries"] = .array(entries)
        return d
    }
    private func saved(_ a: [String: JSONValue], prs: [JSONValue] = [],
                       snapshot: (([String: JSONValue]) -> [String: JSONValue]?)? = nil) -> [String: JSONValue] {
        WorkoutHistory.buildCompletedWorkout(a, end: 2, prs: prs, muscleSnapshotFor: snapshot)
    }
    private func savedEntries(_ a: [String: JSONValue]) -> [[String: JSONValue]] {
        (saved(a)["entries"]?.array ?? []).compactMap(\.object)
    }

    @Test func bestWeightForEntryFollowsUpstreamRowRules() {
        let warm = row(120, 8, extra: ["phase": .string("warmup")])
        func timed(_ w: Double, _ done: Bool) -> JSONValue {
            .object(["phase": .string("work"), "sec": .number(60), "w": .number(w), "done": .bool(done)])
        }
        func sideSet(_ left: Double, _ right: Double, rightDone: Bool = true) -> JSONValue {
            .object(["w": .number(max(left, right)), "r": .number(16), "done": .bool(rightDone), "sides": .object([
                "L": .object(["w": .number(left), "r": .number(8), "done": .bool(true)]),
                "R": .object(["w": .number(right), "r": .number(8), "done": .bool(rightDone)])])])
        }
        let cases: [([String: JSONValue], Double)] = [
            // The heaviest completed work set; an unticked set does not count.
            (["id": .string("0025"), "sets": .array([row(60, 8), row(80, 5), row(100, 8, done: false)])], 80),
            // Warm-ups never count, so a stale topW cannot win.
            (["id": .string("0025"), "topW": .number(120), "sets": .array([warm, row(75, 8), row(85, 7)])], 85),
            // Legacy topW is the fallback only without a usable load and without warm-up markers.
            (["id": .string("0025"), "topW": .number(60), "sets": .array([row(nil, 8)])], 60),
            (["id": .string("0025"), "topW": .number(60), "sets": .array([row(nil, 8), warm])], 0),
            (["id": .string("0025"), "topW": .number(60), "sets": .array([row(0, 8)])], 0),
            (["id": .string("0025"), "sets": .array([row(60, 8, done: false)])], 0),
            // An assistance machine folds to the lightest load; a 0 is an unlogged load.
            (["id": .string("0017"), "sets": .array([row(30, 8), row(20, 8)])], 20),
            (["id": .string("0025"), "sets": .array([row(30, 8), row(20, 8)])], 30),
            (["id": .string("0017"), "sets": .array([row(0, 8), row(25, 8)])], 25),
            // A timed entry counts completed work rows only.
            (["target": .object(["mode": .string("time")]), "topW": .number(200), "sets": .array([
                .object(["phase": .string("warmup"), "sec": .number(30), "w": .number(30), "done": .bool(true)]),
                timed(20, true), timed(25, true), timed(40, false)])], 25),
            // A time target reads a reps-shaped row as timed; an explicit reps row is authoritative.
            (["target": .object(["mode": .string("time")]), "sets": .array([row(50, 8), timed(999, true)])], 999),
            (["target": .object(["mode": .string("time")]),
              "sets": .array([row(50, 8, extra: ["mode": .string("reps")]), timed(999, true)])], 50),
            // A side set reads only its completed limbs.
            (["id": .string("0025"), "sets": .array([sideSet(100, 200, rightDone: false)])], 100),
            (["id": .string("0025"), "sets": .array([sideSet(15, 17.5)])], 17.5)
        ]
        for (input, expected) in cases { #expect(WorkoutHistory.bestWeightForEntry(input) == expected) }
    }

    @Test func cleanupSgKeepsAdjacentGroupsAndSyncsGroupMeta() {
        var entries: [[String: JSONValue]] = [
            ["id": .string("a"), "sg": .string("g"), "sgName": .string("  Arms  "), "sgRest": .number(0)],
            ["id": .string("b"), "sg": .string("g"), "sgRest": .number(89.6)],
            ["id": .string("c"), "sg": .string("solo"), "sgName": .string("N"), "sgRest": .number(60)],
            ["id": .string("d"), "sg": .string("h")],
            ["id": .string("e"), "sg": .string("h")]
        ]
        WorkoutHistory.cleanupSg(&entries)
        #expect(entries.map { $0["sg"] } == [.string("g"), .string("g"), nil, .string("h"), .string("h")])
        #expect(entries[0]["sgName"] == .string("Arms")); #expect(entries[1]["sgName"] == .string("Arms"))
        #expect(entries[0]["sgRest"] == .number(90)); #expect(entries[1]["sgRest"] == .number(90))
        #expect(entries[2]["sgName"] == nil); #expect(entries[2]["sgRest"] == nil)
        #expect(entries[3]["sgName"] == nil); #expect(entries[3]["sgRest"] == nil)
    }

    @Test func finishedRowKeepsLoggedRowsAndStripsSessionBookkeeping() {
        let plain: [String: JSONValue] = ["done": .bool(true), "sec": .number(30), "w": .number(0)]
        let cases: [([String: JSONValue], [String: JSONValue])] = [
            (plain, plain),
            // An unfinished planned hold goes back to its plan.
            (["done": .bool(false), "sec": .number(3), "planSec": .number(30), "w": .number(0)],
             ["done": .bool(false), "sec": .number(30), "w": .number(0)]),
            // A finished row keeps what it logged; unknown fields survive, session-only fields do not.
            (["done": .bool(true), "sec": .number(28), "planSec": .number(45), "w": .number(0),
              "restSec": .number(90), "weightOrigin": .string("manual"), "foo": .string("bar"), "rir": .number(2)],
             ["done": .bool(true), "sec": .number(28), "w": .number(0), "foo": .string("bar"), "rir": .number(2)]),
            // A per-side weightOrigin is session-only too.
            (["done": .bool(true), "w": .number(20), "r": .number(8), "sides": .object([
                "L": .object(["w": .number(20), "r": .number(8), "done": .bool(true), "weightOrigin": .string("manual")]),
                "R": .object(["w": .number(20), "r": .number(8), "done": .bool(true)])])],
             ["done": .bool(true), "w": .number(20), "r": .number(8), "sides": .object([
                "L": .object(["w": .number(20), "r": .number(8), "done": .bool(true)]),
                "R": .object(["w": .number(20), "r": .number(8), "done": .bool(true)])])])
        ]
        for (input, expected) in cases { #expect(WorkoutHistory.finishedRow(input) == expected) }
    }

    @Test func rowLengthMsCountsCardioHoldAndBothSides() {
        #expect(WorkoutHistory.rowLengthMs(["min": .number(30)]) == 1_800_000)
        #expect(WorkoutHistory.rowLengthMs(["sec": .number(300)]) == 300_000)
        let side: [String: JSONValue] = ["sides": .object(["L": .object(["sec": .number(330)]), "R": .object(["sec": .number(330)])])]
        #expect(WorkoutHistory.rowLengthMs(side) == 660_000)
        #expect(WorkoutHistory.rowLengthMs(["min": .number(-5), "sec": .number(0)]) == 0)
    }

    private let MIN = 60_000.0
    private let T0 = 1_000_000_000_000.0
    private func ticks(_ mins: [Double]) -> [JSONValue] {
        mins.map { .object(["done": .bool(true), "at": .number(T0 + $0 * MIN)]) }
    }

    @Test func sessionEndEndsAtTheLastTickOrTheTap() {
        let run = entry("run", [.object(["done": .bool(true), "min": .number(30), "speed": .number(10), "at": .number(T0 + 72 * MIN)])])
        let cases: [([String: JSONValue], Double, Double)] = [
            (workout([entry("x", ticks([0, 15, 30, 45]))]), T0 + 50 * MIN, T0 + 50 * MIN),
            (workout([entry("x", ticks([0, 15, 30, 45]))]), T0 + 30 * 60 * MIN, T0 + 45 * MIN),
            (workout([entry("x", ticks([0, 15, 30, 45, 24 * 60]))]), T0 + 24 * 60 * MIN + 1, T0 + 45 * MIN),
            (workout([entry("x", [row(50, 8)])]), 42, 42),
            // A long cardio row reaches past its own tick, so the tap after it still counts.
            (workout([entry("x", ticks([0, 20, 40])), run]), T0 + 73 * MIN, T0 + 73 * MIN)
        ]
        for (active, now, expected) in cases { #expect(WorkoutHistory.sessionEnd(active, now: now) == expected) }
    }

    @Test func buildCompletedWorkoutMatchesTheLegacyShapeAndIsPure() {
        let a = workout(
            [entry("0025", [row(60, 8)], extra: [
                "topW": .number(60), "customField": .string("keep me"),
                "target": .object(["sets": .number(1), "reps": .number(8)])
            ])],
            extra: ["routineIds": .array([.string("routine-1")])]
        )
        let before = a
        #expect(WorkoutHistory.buildCompletedWorkout(a, end: 2000) == [
            "id": .string("w"), "d": .string("2026-08-08"), "start": .number(1000), "end": .number(2000),
            "routineIds": .array([.string("routine-1")]), "routineId": .string("routine-1"),
            "name": .string("Push"), "bw": .number(80), "prs": .array([]),
            "entries": .array([.object([
                "id": .string("0025"), "sets": .array([row(60, 8)]), "topW": .number(60),
                "target": .object(["sets": .number(1), "reps": .number(8)]),
                "customField": .string("keep me")])])
        ])
        #expect(a == before)
        let prs: [JSONValue] = [.object(["id": .string("0025"), "w": .number(60)])]
        #expect(saved(a, prs: prs)["prs"] == .array(prs))
    }

    @Test func notesAndOptionalFieldsAreWrittenOnlyWhenSet() {
        let out = saved(workout([
            entry("0025", [row(60, 8)], extra: [
                "rid": .string("strength"), "planned": .object(["sets": .number(2)]),
                "note": .string("  narrower grip next time  "), "notePin": .bool(true)
            ])
        ], extra: ["note": .string("slept badly")]))
        #expect(out["note"] == .string("slept badly"))
        let e = out["entries"]?.array?[0].object ?? [:]
        #expect(e["rid"] == .string("strength"))
        #expect(e["planned"] == .object(["sets": .number(2)]))
        #expect(e["note"] == .string("narrower grip next time"))
        #expect(e["notePin"] == .bool(true))
        #expect(e["noProg"] == nil)
        let blank = savedEntries(workout([entry("0025", [row(60, 8)], extra: ["note": .string("   "), "notePin": .bool(true)])]))[0]
        #expect(blank["note"] == nil); #expect(blank["notePin"] == nil)
    }

    @Test func excludeFromProgressionOnlyWhenAllEntriesAreNoProg() {
        let noProg: [String: JSONValue] = ["noProg": .bool(true)]
        let all = workout([entry("0025", [row(30, 8)], extra: noProg), entry("0031", [row(10, 12)], extra: noProg)])
        #expect(saved(all)["excludeFromProgression"] == .bool(true))
        let mixed = workout([entry("0025", [row(30, 8)], extra: noProg), entry("0031", [row(10, 12)])])
        #expect(saved(mixed)["excludeFromProgression"] == nil)
    }

    @Test func routineIdsMirrorAndLegacyScalarTolerated() {
        let combined = saved(workout([entry("0025", [row(60, 8)])], extra: ["routineIds": .array([.string("a"), .string("b")])]))
        #expect(combined["routineIds"] == .array([.string("a"), .string("b")]))
        #expect(combined["routineId"] == .string("a"))
        let legacy = saved(workout([entry("0025", [row(60, 8)])], extra: ["routineId": .string("only")]))
        #expect(legacy["routineIds"] == .array([.string("only")]))
        #expect(legacy["routineId"] == .string("only"))
        let free = saved(workout([entry("0025", [row(60, 8)])]))
        #expect(free["routineIds"] == .array([]))
        #expect(free["routineId"] == .null)
    }

    @Test func muscleSnapshotIsKeptOnlyWhenSupplied() {
        let snapshot: [String: JSONValue] = ["n": .string("Custom lift"), "muscleWeights": .object(["chest": .number(1)])]
        let entries = saved(workout([entry("catalogue", [row()]), entry("custom", [row()])]),
                            snapshot: { $0["id"] == .string("custom") ? snapshot : nil })["entries"]?.array ?? []
        #expect(entries[0].object?["muscleSnapshot"] == nil)
        #expect(entries[1].object?["muscleSnapshot"] == .object(snapshot))
    }

    @Test func supersetTagSurvivesOnlyWhenAPartnerWasTrained() {
        let entries = savedEntries(workout([
            entry("a", [row(40, 10)], extra: ["sg": .string("sg1")]),
            entry("b", [row(40, 10, done: false)], extra: ["sg": .string("sg1")]),
            entry("c", [row(40, 10)])
        ]))
        #expect(entries.map { $0["id"] } == [.string("a"), .string("c")])
        #expect(entries[0]["sg"] == nil)
    }

    @Test func savedTopWComesFromWorkSetsOrLegacyData() {
        let warm = row(120, 8, extra: ["phase": .string("warmup")])
        let derived = workout([entry("0025", [warm, row(75, 8), row(85, 7), row(100, 8, done: false)],
                                      extra: ["topW": .number(80)])])
        #expect(savedEntries(derived)[0]["topW"] == .number(85))
        let legacy = workout([entry("0025", [row(nil, 8)], extra: ["topW": .number(60)])])
        #expect(savedEntries(legacy)[0]["topW"] == .number(60))
    }
}
