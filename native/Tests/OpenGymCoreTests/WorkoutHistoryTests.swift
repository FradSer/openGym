import Foundation
import Testing
@testable import OpenGymCore

/// Ground truth for every expected value comes from running the upstream JS helpers
/// (frontend/src/lib/history.js, workout-model.js, finish-workout.js) under Node.
struct WorkoutHistoryTests {

    // MARK: - builders (dictionary literals keep the fixtures close to the JSON shape)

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
        d["id"] = .string(id)
        d["sets"] = .array(sets)
        return .object(d)
    }
    private func workout(_ entries: [JSONValue], extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var d = extra
        d["id"] = .string("w")
        d["d"] = .string("2026-08-08")
        d["start"] = .number(1000)
        d["name"] = .string("Push")
        d["bw"] = .number(80)
        d["entries"] = .array(entries)
        return d
    }
    private func active(_ entries: [JSONValue], _ extra: [String: JSONValue] = [:]) -> [String: JSONValue] {
        workout(entries, extra: extra)
    }
    private func saved(_ a: [String: JSONValue], end: Double = 2,
                       prs: [JSONValue] = [],
                       snapshot: (([String: JSONValue]) -> [String: JSONValue]?)? = nil) -> [String: JSONValue] {
        WorkoutHistory.buildCompletedWorkout(a, end: end, prs: prs, muscleSnapshotFor: snapshot)
    }
    private func savedEntries(_ a: [String: JSONValue]) -> [[String: JSONValue]] {
        (saved(a)["entries"]?.array ?? []).compactMap(\.object)
    }

    // MARK: - bestWeightForEntry: straight reps, warm-ups, legacy topW

    @Test func bestWeightReadsHighestCompletedWorkSet() {
        let e: [String: JSONValue] = [
            "id": .string("0025"),
            "sets": .array([row(60, 8), row(80, 5), row(100, 8, done: false)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 80)
    }

    @Test func warmupsAreExcludedAndStaleTopWNeverWins() {
        let warm = row(120, 8, extra: ["phase": .string("warmup")])
        let e: [String: JSONValue] = [
            "id": .string("0025"), "topW": .number(80),
            "sets": .array([warm, row(75, 8), row(85, 7)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 85)
        var withBigger = e; withBigger["topW"] = .number(120)
        #expect(WorkoutHistory.bestWeightForEntry(withBigger) == 85)
    }

    @Test func legacyTopWIsTheFallbackOnlyWithoutWarmupMarkers() {
        let legacy: [String: JSONValue] = [
            "id": .string("0025"), "topW": .number(60), "sets": .array([row(nil, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(legacy) == 60)
        let warm = row(120, 8, extra: ["phase": .string("warmup")])
        let withWarm: [String: JSONValue] = [
            "id": .string("0025"), "topW": .number(60), "sets": .array([row(nil, 8), warm])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(withWarm) == 0)
        let explicitZero: [String: JSONValue] = [
            "id": .string("0025"), "topW": .number(60), "sets": .array([row(0, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(explicitZero) == 0)
    }

    // MARK: - bestWeightForEntry: time / cardio / mixed modes

    @Test func timedEntryUsesCompletedWorkRowsNotWarmups() {
        let e: [String: JSONValue] = [
            "target": .object(["mode": .string("time")]), "topW": .number(200),
            "sets": .array([
                .object(["phase": .string("warmup"), "sec": .number(30), "w": .number(30), "done": .bool(true)]),
                .object(["phase": .string("work"), "sec": .number(60), "w": .number(20), "done": .bool(true)]),
                .object(["phase": .string("work"), "sec": .number(75), "w": .number(25), "done": .bool(true)]),
                .object(["phase": .string("work"), "sec": .number(90), "w": .number(40), "done": .bool(false)])
            ])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 25)
    }

    @Test func mixedEntryLetsRepsRowsBeAuthoritative() {
        // A time target reads a reps-shaped row as timed; no reps rows resolve, so the timed row wins.
        let e: [String: JSONValue] = [
            "target": .object(["mode": .string("time")]),
            "sets": .array([
                row(50, 8),
                .object(["sec": .number(60), "w": .number(999), "done": .bool(true)])
            ])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 999)
        // An explicit row mode of 'reps' makes those reps rows authoritative over timed rows.
        let explicit: [String: JSONValue] = [
            "target": .object(["mode": .string("time")]),
            "sets": .array([
                row(50, 8, extra: ["mode": .string("reps")]),
                .object(["sec": .number(60), "w": .number(999), "done": .bool(true)])
            ])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(explicit) == 50)
    }

    // MARK: - bestWeightForEntry: side sets

    @Test func sideSetCountsOnlyCompletedLimbs() {
        let partial: JSONValue = .object([
            "phase": .string("work"), "w": .number(200), "r": .number(10), "done": .bool(false),
            "sides": .object([
                "L": .object(["w": .number(100), "r": .number(5), "done": .bool(true)]),
                "R": .object(["w": .number(200), "r": .number(5), "done": .bool(false)])
            ])
        ])
        let e: [String: JSONValue] = [
            "id": .string("0025"),
            "target": .object(["mode": .string("reps"), "side": .bool(true)]),
            "sets": .array([partial])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 100)
    }

    @Test func sideSetFoldsBothCompletedSides() {
        let full: JSONValue = .object([
            "w": .number(17.5), "r": .number(16), "done": .bool(true),
            "sides": .object([
                "L": .object(["w": .number(15), "r": .number(8), "done": .bool(true)]),
                "R": .object(["w": .number(17.5), "r": .number(8), "done": .bool(true)])
            ])
        ])
        let e: [String: JSONValue] = [
            "id": .string("0025"), "target": .object(["side": .bool(true)]), "sets": .array([full])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(e) == 17.5)
    }

    // MARK: - bestWeightForEntry: assistance machines

    @Test func assistanceMachineFoldsTheLightestLoad() {
        let assisted: [String: JSONValue] = [
            "id": .string("0017"), "sets": .array([row(30, 8), row(20, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(assisted) == 20)
        let plain: [String: JSONValue] = [
            "id": .string("0025"), "sets": .array([row(30, 8), row(20, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(plain) == 30)
    }

    @Test func assistanceMachineIgnoresAnUnloggedZero() {
        let mixed: [String: JSONValue] = [
            "id": .string("0017"), "sets": .array([row(0, 8), row(25, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(mixed) == 25)
        let allZero: [String: JSONValue] = [
            "id": .string("0017"), "sets": .array([row(0, 8)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(allZero) == 0)
    }

    @Test func emptyEntryHasNoBestWeight() {
        let unfinished: [String: JSONValue] = [
            "id": .string("0025"), "sets": .array([row(60, 8, done: false)])
        ]
        #expect(WorkoutHistory.bestWeightForEntry(unfinished) == 0)
        #expect(WorkoutHistory.bestWeightForEntry([:]) == 0)
    }

    // MARK: - cleanupSg

    @Test func cleanupSgKeepsAdjacentGroupsAndDropsLonelyTags() {
        var entries: [[String: JSONValue]] = [
            ["id": .string("a"), "sg": .string("sg1")],
            ["id": .string("b"), "sg": .string("sg1")],
            ["id": .string("c"), "sg": .string("sg1")],
            ["id": .string("d"), "sg": .string("sg2")],
            ["id": .string("e"), "sg": .string("sg3")]
        ]
        WorkoutHistory.cleanupSg(&entries)
        #expect(entries[0]["sg"] == .string("sg1"))
        #expect(entries[1]["sg"] == .string("sg1"))
        #expect(entries[2]["sg"] == .string("sg1"))
        #expect(entries[3]["sg"] == nil)
        #expect(entries[4]["sg"] == nil)
    }

    @Test func cleanupSgSyncsGroupMetaAndClearsItOnLonelyMembers() {
        var entries: [[String: JSONValue]] = [
            ["id": .string("a"), "sg": .string("g"), "sgName": .string("  Arms  "), "sgRest": .number(0)],
            ["id": .string("b"), "sg": .string("g"), "sgRest": .number(89.6)],
            ["id": .string("c"), "sg": .string("solo"), "sgName": .string("N"), "sgRest": .number(60)]
        ]
        WorkoutHistory.cleanupSg(&entries)
        #expect(entries[0]["sgName"] == .string("Arms"))
        #expect(entries[1]["sgName"] == .string("Arms"))
        #expect(entries[0]["sgRest"] == .number(90))
        #expect(entries[1]["sgRest"] == .number(90))
        #expect(entries[2]["sg"] == nil)
        #expect(entries[2]["sgName"] == nil)
        #expect(entries[2]["sgRest"] == nil)
    }

    // MARK: - finishedRow

    @Test func finishedRowPassesThroughRowsWithNothingToStrip() {
        let set: [String: JSONValue] = ["done": .bool(true), "sec": .number(30), "w": .number(0)]
        let out = WorkoutHistory.finishedRow(set)
        #expect(out == set)
        #expect(out["planSec"] == nil)
    }

    @Test func unfinishedPlannedHoldGoesBackToItsPlan() {
        let out = WorkoutHistory.finishedRow([
            "done": .bool(false), "sec": .number(3), "planSec": .number(30), "w": .number(0)
        ])
        #expect(out["sec"] == .number(30))
        #expect(out["planSec"] == nil)
    }

    @Test func finishedRowDropsSessionOnlyFieldsAndKeepsEverythingElse() {
        let out = WorkoutHistory.finishedRow([
            "done": .bool(true), "sec": .number(28), "planSec": .number(45), "w": .number(0),
            "restSec": .number(90), "weightOrigin": .string("manual"), "foo": .string("bar"), "rir": .number(2)
        ])
        #expect(out["sec"] == .number(28))
        #expect(out["planSec"] == nil)
        #expect(out["weightOrigin"] == nil)
        #expect(out["restSec"] == nil)
        #expect(out["foo"] == .string("bar"))
        #expect(out["rir"] == .number(2))
    }

    @Test func finishedRowStripsPerSideWeightOrigin() {
        let set: [String: JSONValue] = [
            "done": .bool(true), "w": .number(20), "r": .number(8),
            "sides": .object([
                "L": .object(["w": .number(20), "r": .number(8), "done": .bool(true), "weightOrigin": .string("manual")]),
                "R": .object(["w": .number(20), "r": .number(8), "done": .bool(true)])
            ])
        ]
        let out = WorkoutHistory.finishedRow(set)
        #expect(out["sides"]?.object?["L"]?.object?["weightOrigin"] == nil)
        #expect(out["sides"]?.object?["L"]?.object?["done"] == .bool(true))
        #expect(out["sides"]?.object?["R"]?.object?["w"] == .number(20))
    }

    // MARK: - rowLengthMs

    @Test func rowLengthMsCountsCardioHoldAndBothSides() {
        #expect(WorkoutHistory.rowLengthMs(["min": .number(30)]) == 1_800_000)
        #expect(WorkoutHistory.rowLengthMs(["sec": .number(300)]) == 300_000)
        let side: [String: JSONValue] = ["sides": .object([
            "L": .object(["sec": .number(330)]),
            "R": .object(["sec": .number(330)])
        ])]
        #expect(WorkoutHistory.rowLengthMs(side) == 660_000)
        #expect(WorkoutHistory.rowLengthMs(["min": .number(-5), "sec": .number(0)]) == 0)
    }

    // MARK: - sessionEnd

    private let MIN = 60_000.0
    private let T0 = 1_000_000_000_000.0
    private func ticked(_ mins: [Double]) -> [String: JSONValue] {
        let rows: [JSONValue] = mins.map { m in
            .object(["done": .bool(true), "w": .number(50), "r": .number(8), "at": .number(T0 + m * MIN)])
        }
        return workout([entry("x", rows)])
    }

    @Test func sessionEndKeepsTheTapAfterTheLastSet() {
        #expect(WorkoutHistory.sessionEnd(ticked([0, 15, 30, 45]), now: T0 + 50 * MIN) == T0 + 50 * MIN)
    }

    @Test func sessionEndEndsAtTheLastSetWhenForgotten() {
        #expect(WorkoutHistory.sessionEnd(ticked([0, 15, 30, 45]), now: T0 + 30 * 60 * MIN) == T0 + 45 * MIN)
        #expect(WorkoutHistory.sessionEnd(ticked([0, 15, 30, 45, 24 * 60]), now: T0 + 24 * 60 * MIN + 1) == T0 + 45 * MIN)
    }

    @Test func sessionEndWithoutStampedSetsKeepsNow() {
        #expect(WorkoutHistory.sessionEnd(workout([entry("x", [row(50, 8)])]), now: 42) == 42)
    }

    @Test func sessionEndCreditsALongCardioRowsOwnLength() {
        let bench: [JSONValue] = [0, 20, 40].map { m in
            .object(["done": .bool(true), "w": .number(50), "r": .number(8), "at": .number(T0 + m * MIN)])
        }
        let run = entry("run", [.object([
            "done": .bool(true), "min": .number(30), "speed": .number(10), "at": .number(T0 + 72 * MIN)
        ])])
        #expect(WorkoutHistory.sessionEnd(workout([entry("x", bench), run]), now: T0 + 73 * MIN) == T0 + 73 * MIN)
    }

    // MARK: - buildCompletedWorkout: exact legacy shape and purity

    @Test func buildCompletedWorkoutMatchesTheLegacyShapeAndIsPure() {
        let a = workout(
            [entry("0025", [row(60, 8)], extra: [
                "topW": .number(60),
                "target": .object(["sets": .number(1), "reps": .number(8)])
            ])],
            extra: ["routineIds": .array([.string("routine-1")])]
        )
        let before = a
        let out = WorkoutHistory.buildCompletedWorkout(a, end: 2000)
        #expect(a == before)
        #expect(out["id"] == .string("w"))
        #expect(out["d"] == .string("2026-08-08"))
        #expect(out["start"] == .number(1000))
        #expect(out["end"] == .number(2000))
        #expect(out["routineIds"] == .array([.string("routine-1")]))
        #expect(out["routineId"] == .string("routine-1"))
        #expect(out["name"] == .string("Push"))
        #expect(out["bw"] == .number(80))
        #expect(out["prs"] == .array([]))
        let entries = out["entries"]?.array ?? []
        #expect(entries.count == 1)
        let e = entries[0].object ?? [:]
        #expect(e["id"] == .string("0025"))
        #expect(e["sets"] == .array([row(60, 8)]))
        #expect(e["topW"] == .number(60))
        #expect(e["target"] == .object(["sets": .number(1), "reps": .number(8)]))
        #expect(e["note"] == nil)
        #expect(out["note"] == nil)
        #expect(out["excludeFromProgression"] == nil)
    }

    @Test func buildCompletedWorkoutKeepsUnknownEntryFields() {
        let a = workout([entry("0025", [row(60, 8)], extra: [
            "customField": .string("keep me"),
            "target": .object(["sets": .number(1)])
        ])])
        #expect(savedEntries(a)[0]["customField"] == .string("keep me"))
    }

    @Test func buildCompletedWorkoutDropsEntriesWithoutCompletedWork() {
        let a = workout([
            entry("trained", [row(60, 8)]),
            entry("untouched", [row(60, 8, done: false)])
        ])
        let entries = savedEntries(a)
        #expect(entries.count == 1)
        #expect(entries[0]["id"] == .string("trained"))
    }

    // MARK: - buildCompletedWorkout: optional fields, notes, exclusions

    @Test func optionalFieldsAreWrittenOnlyWhenSet() {
        let a = workout([
            entry("0025", [row(60, 8)], extra: [
                "rid": .string("strength"),
                "planned": .object(["sets": .number(2)]),
                "note": .string("  narrower grip next time  "),
                "notePin": .bool(true)
            ])
        ], extra: ["note": .string("slept badly")])
        let out = saved(a)
        #expect(out["note"] == .string("slept badly"))
        let e = out["entries"]?.array?[0].object ?? [:]
        #expect(e["rid"] == .string("strength"))
        #expect(e["planned"] == .object(["sets": .number(2)]))
        #expect(e["note"] == .string("narrower grip next time"))
        #expect(e["notePin"] == .bool(true))
        #expect(e["noProg"] == nil)
    }

    @Test func blankNotesAndFalsyFlagsAreNotWritten() {
        let a = workout([entry("0025", [row(60, 8)], extra: [
            "note": .string("   "), "notePin": .bool(true)
        ])])
        let e = savedEntries(a)[0]
        #expect(e["note"] == nil)
        #expect(e["notePin"] == nil)
    }

    @Test func excludeFromProgressionOnlyWhenAllEntriesAreNoProg() {
        let all = workout([
            entry("0025", [row(30, 8)], extra: ["noProg": .bool(true)]),
            entry("0031", [row(10, 12)], extra: ["noProg": .bool(true)])
        ])
        #expect(saved(all)["excludeFromProgression"] == .bool(true))
        let mixed = workout([
            entry("0025", [row(30, 8)], extra: ["noProg": .bool(true)]),
            entry("0031", [row(10, 12)])
        ])
        #expect(saved(mixed)["excludeFromProgression"] == nil)
        let none = workout([entry("0025", [row(30, 8)]), entry("0031", [row(10, 12)])])
        #expect(saved(none)["excludeFromProgression"] == nil)
    }

    @Test func routineIdsMirrorAndLegacyScalarTolerated() {
        let combined = saved(workout([entry("0025", [row(60, 8)])],
                                     extra: ["routineIds": .array([.string("a"), .string("b")])]))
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
        let a = workout([
            entry("catalogue", [row()]),
            entry("custom", [row()])
        ])
        let out = saved(a, snapshot: { e in
            e["id"] == .string("custom")
                ? ["n": .string("Custom lift"), "muscleWeights": .object(["chest": .number(1)])]
                : nil
        })
        let entries = out["entries"]?.array ?? []
        #expect(entries[0].object?["muscleSnapshot"] == nil)
        #expect(entries[1].object?["muscleSnapshot"] == .object([
            "n": .string("Custom lift"), "muscleWeights": .object(["chest": .number(1)])
        ]))
    }

    @Test func prsAreCarriedThrough() {
        let a = workout([entry("0025", [row(60, 8)])])
        let prs: [JSONValue] = [.object(["id": .string("0025"), "w": .number(60)])]
        #expect(saved(a, prs: prs)["prs"] == .array(prs))
    }

    // MARK: - buildCompletedWorkout: supersets, finished rows, topW

    @Test func supersetTagSurvivesOnlyWhenAPartnerWasTrained() {
        let a = workout([
            entry("a", [row(40, 10)], extra: ["sg": .string("sg1"), "target": .object([:])]),
            entry("b", [row(40, 10, done: false)], extra: ["sg": .string("sg1"), "target": .object([:])]),
            entry("c", [row(40, 10)], extra: ["target": .object([:])])
        ])
        let before = a
        let entries = savedEntries(a)
        #expect(a == before)
        #expect(entries.map { $0["id"] } == [.string("a"), .string("c")])
        #expect(entries[0]["sg"] == nil)
    }

    @Test func topWIsDerivedFromWorkSetsNotStaleEntryData() {
        let warm = row(120, 8, extra: ["phase": .string("warmup")])
        let a = workout([entry("0025", [warm, row(75, 8), row(85, 7), row(100, 8, done: false)], extra: [
            "topW": .number(80),
            "target": .object(["mode": .string("reps"), "sets": .number(2), "reps": .number(8)])
        ])])
        #expect(savedEntries(a)[0]["topW"] == .number(85))
    }

    @Test func legacyTopWIsKeptWhenRowsHaveNoLoad() {
        let a = workout([entry("0025", [row(nil, 8)], extra: ["topW": .number(60)])])
        #expect(savedEntries(a)[0]["topW"] == .number(60))
    }
}
