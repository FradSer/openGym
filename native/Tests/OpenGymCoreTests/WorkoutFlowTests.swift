import Foundation
import Testing
@testable import OpenGymCore

private typealias Doc = [String: JSONValue]
private func O(_ pairs: (String, JSONValue)...) -> Doc { Doc(uniqueKeysWithValues: pairs) }
private func S(_ text: String) -> JSONValue { .string(text) }
private func N(_ value: Double) -> JSONValue { .number(value) }
private func B(_ value: Bool) -> JSONValue { .bool(value) }
private func A(_ values: [JSONValue]) -> JSONValue { .array(values) }

private func entry(_ done: [Bool]) -> Doc {
    O(("sets", A(done.map { O(("done", B($0))) }.map(JSONValue.object))))
}
private func workout(_ pairs: (String, JSONValue)...) -> Doc {
    var d = O(("id", S("w")), ("d", S("2026-09-08")), ("start", N(1_800_000_000_000)),
              ("routineIds", A([])), ("routineId", .null), ("name", S("")))
    for (key, value) in pairs { d[key] = value }
    return d
}

struct WorkoutFlowTests {
    @Test func restAfterSetAndRecheck() {
        #expect(WorkoutFlow.restAfterSet(unitDone: false, lastUnit: false))
        #expect(WorkoutFlow.restAfterSet(unitDone: false, lastUnit: true))
        #expect(WorkoutFlow.restAfterSet(unitDone: true, lastUnit: false))
        #expect(!WorkoutFlow.restAfterSet(unitDone: true, lastUnit: true))
        #expect(WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: false, lastUnit: false))
        #expect(!WorkoutFlow.restOnRecheck(timerRunning: true, unitDone: false, lastUnit: false))
        #expect(!WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: true, lastUnit: true))
    }

    @Test func supersetFlowStepUsesLastActiveMemberAsRoundBoundary() throws {
        let entries = [entry([true, true, false]), entry([true])]
        #expect(WorkoutFlow.supersetFlowStep(entries, [0], 0) == nil)
        let step = try #require(WorkoutFlow.supersetFlowStep(entries, [0, 1], 0))
        #expect(!step.unitDone)
        #expect(step.roundDone)
        #expect(step.nextIdx == 0)
        let wrapped = [entry([true, false, false]), entry([true])]
        let boundary = try #require(WorkoutFlow.supersetFlowStep(wrapped, [0, 1], 1))
        #expect(boundary.roundDone)
        #expect(boundary.nextIdx == 0)
    }

    @Test func highWaterAndUnitOrdering() {
        let finished = entry([true, true, true])
        #expect(WorkoutFlow.setProgressHighWater(finished, previous: 3) == .init(isNew: false, highWater: 3))
        #expect(WorkoutFlow.setProgressHighWater(finished, previous: 2) == .init(isNew: true, highWater: 3))
        #expect(WorkoutFlow.insertionIndexAfterCurrentUnit([[0, 1], [2]], currentIndex: 0, entryCount: 3) == 2)
        #expect(WorkoutFlow.insertionIndexAfterCurrentUnit([], currentIndex: 0, entryCount: 0) == 0)
        let entries = [entry([false]), entry([true]), entry([false]), entry([true])]
        #expect(WorkoutFlow.nextUnfinishedUnit(entries, [[0], [1], [2, 3]], fromIdx: 0) == [2, 3])
        #expect(WorkoutFlow.nextUnfinishedUnit(entries, [[0], [1], [2, 3]], fromIdx: 2) == [0])
        #expect(WorkoutFlow.nextUnfinishedUnit([entry([true]), entry([true])], [[0], [1]], fromIdx: 1) == nil)
    }

    @Test func stepUnitIndexSkipsCompletedExercises() {
        let entries = [entry([true]), entry([true, true]), entry([false]), entry([true]), entry([false, true])]
        let units = [[0], [1], [2], [3], [4]]
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 0, dir: 1) == 1)
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 0, dir: -1) == -1)
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 0, dir: 1, skipDone: true) == 2)
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 2, dir: 1, skipDone: true) == 4)
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 4, dir: -1, skipDone: true) == 2)
        #expect(WorkoutFlow.stepUnitIndex(entries, units, from: 2, dir: -1, skipDone: true) == 1)
    }

    @Test func restSecForPrefersSupersetLongestAndHonoursNoTimer() {
        let entries: [Doc] = [
            O(("id", S("a")), ("target", .object(O(("mode", S("reps")))))),
            O(("id", S("b")), ("target", .object(O(("restSec", N(180)))))),
            O(("id", S("c")), ("target", .object(O(("restSec", N(45)))))),
        ]
        #expect(WorkoutFlow.restSecFor(entries, [1], 90) == 180)
        #expect(WorkoutFlow.restSecFor(entries, [2], 90) == 45)
        #expect(WorkoutFlow.restSecFor(entries, [0], 90) == 90)
        #expect(WorkoutFlow.restSecFor(entries, [1, 2], 90) == 180)
        #expect(WorkoutFlow.restSecFor(entries, [0, 2], 90) == 90)
        #expect(WorkoutFlow.restSecFor(entries, [1], 0) == 180)
        #expect(WorkoutFlow.restSecFor(entries, [0], 0) == 0)
        #expect(WorkoutFlow.restSecFor(entries, nil, 90) == 90)
        #expect(WorkoutFlow.restSecFor(entries, [0], 120, (idx: 0, sec: 180)) == 180)
        let withOwn = [O(("target", .object(O(("restSec", N(90)))))), O(("target", .object(O(("restSec", N(60))))))]
        #expect(WorkoutFlow.restSecFor(withOwn, [0], 120, (idx: 0, sec: 0)) == 90)
        #expect(WorkoutFlow.restSecFor(withOwn, [0, 1], 120, (idx: 1, sec: 200)) == 200)
        let off = [O(("target", .object(O(("restOff", B(true))))))]
        #expect(WorkoutFlow.restSecFor(off, [0], 90) == 0)
        #expect(WorkoutFlow.ownExerciseRest(["restOff": B(true), "restSec": N(120)]) == 120)
        #expect(WorkoutFlow.ownExerciseRest(["restOff": B(true)]) == 0)
        #expect(WorkoutFlow.ownExerciseRest(["restOff": S("yes")]) == nil)
    }

    @Test func warmupAndSideRests() {
        let ramp: Doc = O(("target", .object(O(("warmupRestSec", N(45)), ("restSec", N(150))))),
                          ("sets", A([O(("phase", S("warmup")), ("done", B(false))),
                                      O(("phase", S("warmup")), ("done", B(false))),
                                      O(("done", B(false))),
                                      O(("done", B(false)))].map(JSONValue.object))))
        #expect(WorkoutFlow.warmupRestSecFor(ramp, setIdx: 0, workRestSec: 150, profileSec: nil) == 45)
        #expect(WorkoutFlow.warmupRestSecFor(ramp, setIdx: 1, workRestSec: 150, profileSec: nil) == 150)
        #expect(WorkoutFlow.warmupRestSecFor(ramp, setIdx: 2, workRestSec: 150, profileSec: nil) == 150)
        #expect(WorkoutFlow.warmupRestSecFor(ramp, setIdx: 0, workRestSec: 150, profileSec: 30) == 45)
        let noField: Doc = O(("target", .object(O())), ("sets", ramp["sets"]!))
        #expect(WorkoutFlow.warmupRestSecFor(noField, setIdx: 0, workRestSec: 150, profileSec: 30) == 30)
        #expect(WorkoutFlow.warmupRestSecFor(noField, setIdx: 0, workRestSec: 150, profileSec: 0) == 0)
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false) == 20)
        #expect(WorkoutFlow.sideRestFor(nil, timed: true, restAfter: 90, switchSec: 10) == 10)
        #expect(WorkoutFlow.sideRestFor(["sideRestOff": B(true)], timed: true, restAfter: 90, switchSec: 10) == nil)
        #expect(WorkoutFlow.ownSetRest(["restSec": N(0)]) == 0)
        #expect(WorkoutFlow.ownSetRest(["restSec": N(90.4)]) == 90)
        #expect(WorkoutFlow.ownSetRest(["restSec": S("60")]) == nil)
    }

    @Test func advanceAfterTimedRest() {
        let entries = [entry([true, true]), entry([true]), entry([false])]
        let units = [[0], [1], [2]]
        #expect(WorkoutFlow.advanceAfterTimedRest(entries, units, forIdx: 0, cur: 0, isTimed: { $0 == 0 }) == 2)
        #expect(WorkoutFlow.advanceAfterTimedRest(entries, units, forIdx: 0, cur: 0, isTimed: { _ in false }) == nil)
        #expect(WorkoutFlow.advanceAfterTimedRest(entries, units, forIdx: 0, cur: 1, isTimed: { $0 == 0 }) == nil)
    }

    private let routines: JSONValue = .array([
        O(("id", S("d1")), ("name", S("US W1 D1"))),
        O(("id", S("d2")), ("name", S("US W1 D2"))),
        O(("id", S("d3")), ("name", S("US W1 D3"))),
        O(("id", S("own")), ("name", S("Core"))),
    ].map(JSONValue.object))
    private let since = 1_800_000_000_000.0
    private let today = "2026-09-09"
    private var defaultQueue: JSONValue {
        .object(O(("ids", A([S("d1"), S("d2"), S("d3")])),
                  ("since", N(since)), ("startsOn", S("2026-09-07")),
                  ("label", S("US W1"))))
    }
    private func state(_ workouts: [Doc] = [], dayPlan: Doc = [:], week: Doc = [:], queue: JSONValue? = nil, weekStart: JSONValue? = nil) -> Doc {
        var d: Doc = O(("routines", routines), ("workouts", A(workouts.map { JSONValue.object($0) })),
                       ("queue", queue ?? defaultQueue),
                       ("dayPlan", .object(dayPlan)), ("week", .object(week)))
        if let weekStart { d["weekStart"] = weekStart }
        return d
    }

    @Test func queueDoneRule() {
        let started = workout(("routineIds", A([S("d1")])), ("start", N(since)), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.queueDone(state([started])) == ["d1"])
        #expect(WorkoutFlow.queueRemaining(state([started])) == ["d2", "d3"])
        let old = workout(("routineIds", A([S("d1")])), ("start", N(since - 1)), ("name", S("Push")))
        #expect(WorkoutFlow.queueDone(state([old])).isEmpty)
        let adopted = workout(("routineIds", A([S("d1")])), ("start", N(since - 86_400_000)), ("name", S("US W1 D1 + Core")))
        #expect(WorkoutFlow.queueDone(state([adopted])) == ["d1"])
        let lastMonth = workout(("routineIds", A([S("d2")])), ("start", N(since - 8 * 86_400_000)), ("d", S("2026-08-30")), ("name", S("US W1 D2")))
        #expect(WorkoutFlow.queueDone(state([lastMonth])).isEmpty)
        let backfilled = workout(("routineIds", A([S("d2")])), ("start", N(since - 86_400_000)), ("d", S("2026-09-07")), ("name", S("US W1 D2")))
        #expect(WorkoutFlow.queueDone(state([backfilled])) == ["d2"])
        let merged = workout(("routineIds", A([S("d1"), S("d3")])))
        #expect(WorkoutFlow.queueDone(state([merged])) == ["d1", "d3"])
        let legacy = workout(("routineIds", .null), ("routineId", S("d2")))
        #expect(WorkoutFlow.queueDone(state([legacy])) == ["d2"])
        let emptyArray = workout(("routineIds", A([])), ("routineId", S("d2")))
        #expect(WorkoutFlow.queueDone(state([emptyArray])).isEmpty)
        #expect(WorkoutFlow.queueRemaining(state(queue: .null)).isEmpty)
    }

    @Test func queueNextPinsAndView() {
        #expect(WorkoutFlow.queueNext(state(), iso: today, today: today) == "d1")
        #expect(WorkoutFlow.queueNext(state(), iso: "2026-09-08", today: today) == nil)
        let done = workout(("routineIds", A([S("d1")])))
        #expect(WorkoutFlow.queueNext(state([done]), iso: today, today: today) == "d2")
        let pinned = state(dayPlan: ["2026-09-11": S("d1")])
        #expect(WorkoutFlow.queueNext(pinned, iso: today, today: today) == "d2")
        #expect(WorkoutFlow.queueNext(pinned, iso: "2026-09-11", today: today) == nil)
        #expect(WorkoutFlow.queueView(pinned, today: today)?.items.first?.state == "pinned")
        let stale = state(dayPlan: ["2026-09-08": S("d1")])
        #expect(WorkoutFlow.queueNext(stale, iso: today, today: today) == "d1")
        #expect(WorkoutFlow.pinState(pinned, id: "d2") == "open")
        #expect(WorkoutFlow.pinState(state([done]), id: "d1") == "done")
        #expect(WorkoutFlow.pinState(state(), id: "own") == nil)
        let future = state(queue: .object(O(("ids", A([S("d1")])), ("since", N(since)), ("startsOn", S("2026-09-14")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueNext(future, iso: "2026-09-14", today: today) == "d1")
        let view = WorkoutFlow.queueView(state(dayPlan: ["2026-09-11": S("d1"), "2026-09-13": S("d1")]), today: today)
        #expect(view?.items.map(\.state) == ["pinned", "next", "later"])
        #expect(view?.items.first?.on == "2026-09-11")
        #expect(WorkoutFlow.queueLiveOn(state(), iso: today, today: today))
    }

    @Test func queueNormalizationAndWeekTally() {
        let duplicate = state(queue: .object(O(("ids", A([S("d1"), S("d2"), S("d1"), S("gone")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueOf(duplicate)?.ids == ["d1", "d2"])
        #expect(WorkoutFlow.queueView(duplicate, today: today)?.items.map(\.id) == ["d1", "d2"])
        let gone = state(queue: .object(O(("ids", A([S("gone")])), ("since", N(since)))))
        #expect(WorkoutFlow.queueOf(gone) == nil)
        let noQueue = state(week: ["1": A([S("own")]), "3": A([S("own"), S("d1")]), "5": A([])], queue: .null)
        let ownMonday = workout(("id", S("ownMon")), ("d", S("2026-09-07")), ("routineIds", A([S("own")])), ("name", S("Core")))
        let ownSaturday = workout(("id", S("ownSat")), ("d", S("2026-09-05")), ("routineIds", A([S("own")])), ("name", S("Core")))
        let plain = state([ownMonday, ownSaturday], week: ["1": A([S("own")]), "3": A([S("own"), S("d1")]), "5": A([])], queue: .null)
        #expect(WorkoutFlow.weekTally(plain, today: today).done == 1)
        #expect(WorkoutFlow.weekTally(plain, today: today).planned == 2)
        #expect(WorkoutFlow.weekTally(noQueue, today: today).done == 0)
        #expect(WorkoutFlow.weekTally(state(), today: today).planned == 3)
        let one = workout(("routineIds", A([S("d1")])))
        #expect(WorkoutFlow.weekTally(state([one]), today: today).done == 1)
        #expect(WorkoutFlow.weekTally(state([one]), today: today).planned == 3)
        let merged = workout(("routineIds", A([S("d1"), S("own")])), ("name", S("US W1 D1 + Core")))
        let withWeek = state([merged], week: ["3": A([S("own")])])
        #expect(WorkoutFlow.weekTally(withWeek, today: today).done == 2)
        #expect(WorkoutFlow.weekTally(withWeek, today: today).planned == 4)
        let sunday = state([workout(("id", S("sun")), ("d", S("2026-09-06")), ("routineIds", A([S("own")])), ("name", S("Core")))], week: ["0": A([S("own")])], queue: .null, weekStart: N(0))
        #expect(WorkoutFlow.weekTally(sunday, today: today).done == 1)
    }
}
