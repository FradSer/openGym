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

    // The DONE RULE is shared with the api's reminder copy (and any planner writing S.queue);
    // these cases are the ones every copy must agree on (frontend/src/lib/queue.test.js).
    private let routines: JSONValue = .array([
        O(("id", S("d1")), ("name", S("US W1 D1"))),
        O(("id", S("d2")), ("name", S("US W1 D2"))),
        O(("id", S("d3")), ("name", S("US W1 D3"))),
        O(("id", S("own")), ("name", S("Core"))),
    ].map(JSONValue.object))
    private let since = 1_788_768_000_000.0
    private let today = "2026-09-09"
    private var defaultQueue: JSONValue {
        .object(O(("ids", A([S("d1"), S("d2"), S("d3")])),
                  ("since", N(since)), ("startsOn", S("2026-09-07")),
                  ("label", S("US W1"))))
    }
    private func state(_ workouts: [Doc] = [], dayPlan: Doc = [:], week: Doc = [:], queue: JSONValue? = nil,
                       weekStart: JSONValue? = nil, rotation: JSONValue? = nil, scheduleMode: String? = nil,
                       dayPlanIds: Doc = [:], routines: JSONValue? = nil) -> Doc {
        var d: Doc = O(("routines", routines ?? self.routines), ("workouts", A(workouts.map { JSONValue.object($0) })),
                       ("queue", queue ?? defaultQueue),
                       ("dayPlan", .object(dayPlan)), ("week", .object(week)))
        if let weekStart { d["weekStart"] = weekStart }
        if let rotation { d["rotation"] = rotation }
        if let scheduleMode { d["scheduleMode"] = S(scheduleMode) }
        if !dayPlanIds.isEmpty { d["dayPlanIds"] = .object(dayPlanIds) }
        return d
    }
    private func workout(_ pairs: (String, JSONValue)...) -> Doc {
        var d = O(("id", S("w")), ("d", S("2026-09-08")), ("start", N(since + 3_600_000)),
                  ("routineIds", A([])), ("routineId", .null), ("name", S("")))
        for (key, value) in pairs { d[key] = value }
        return d
    }
    private func localDay(_ epochMilliseconds: Double) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: epochMilliseconds / 1000))
    }

    @Test func queueDoneRule() {
        let started = workout(("routineIds", A([S("d1")])), ("start", N(since)), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.queueDone(state([started]), today: today) == ["d1"])
        #expect(WorkoutFlow.queueRemaining(state([started]), today: today) == ["d2", "d3"])
        // A workout from before the apply is last week's, unless its name says otherwise.
        let old = workout(("routineIds", A([S("d1")])), ("start", N(since - 1)), ("name", S("Push")))
        #expect(WorkoutFlow.queueDone(state([old]), today: today).isEmpty)
        let adopted = workout(("routineIds", A([S("d1")])), ("start", N(since - 86_400_000)), ("name", S("US W1 D1 + Core")))
        #expect(WorkoutFlow.queueDone(state([adopted]), today: today) == ["d1"])
        // A past week's workout that carries this week's name does not count: the name clause
        // is bounded to the week.
        let lastMonth = workout(("routineIds", A([S("d2")])), ("start", N(since - 8 * 86_400_000)), ("d", S("2026-08-30")), ("name", S("US W1 D2")))
        #expect(WorkoutFlow.queueDone(state([lastMonth]), today: today).isEmpty)
        let backfilled = workout(("routineIds", A([S("d2")])), ("start", N(since - 86_400_000)), ("d", S("2026-09-07")), ("name", S("US W1 D2")))
        #expect(WorkoutFlow.queueDone(state([backfilled]), today: today) == ["d2"])
        // …and at the other end by today: a workout dated later has not happened yet.
        let tomorrow = workout(("routineIds", A([S("d2")])), ("start", N(since - 86_400_000)), ("d", S("2026-09-10")), ("name", S("US W1 D2")))
        let later = state([tomorrow])
        #expect(WorkoutFlow.queueDone(later, today: today).isEmpty)
        #expect(WorkoutFlow.queueRemaining(later, today: today) == ["d1", "d2", "d3"])
        #expect(WorkoutFlow.pinState(later, id: "d2", today: today) == "open")
        #expect(WorkoutFlow.queueView(later, today: today)?.items.map(\.state) == ["next", "later", "later"])
        let one = state([tomorrow], queue: .object(O(("ids", A([S("d2")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueNext(one, iso: today, today: today) == "d2")
        #expect(WorkoutFlow.queueLiveOn(one, iso: today, today: today))
        // Asked about its own date, it has happened.
        #expect(WorkoutFlow.queueDone(later, today: "2026-09-10") == ["d2"])
        #expect(WorkoutFlow.pinState(later, id: "d2", today: "2026-09-10") == "done")
        #expect(!WorkoutFlow.queueLiveOn(one, iso: "2026-09-10", today: "2026-09-10"))
        // A routine whose own name contains " + " is matched by its whole name.
        let pp = JSONValue.array([O(("id", S("pp")), ("name", S("Push + Pull"))), O(("id", S("d2")), ("name", S("US W1 D2")))].map(JSONValue.object))
        let ppQueue = JSONValue.object(O(("ids", A([S("pp"), S("d2")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("US W1"))))
        func named(_ name: String) -> [String] {
            let w = workout(("routineIds", A([S("pp")])), ("start", N(since - 1)), ("name", S(name)))
            return WorkoutFlow.queueDone(state([w], queue: ppQueue, routines: pp), today: today)
        }
        #expect(named("Push + Pull") == ["pp"])
        #expect(named("Push + Pull + Core") == ["pp"])
        #expect(named("Core + Push + Pull") == ["pp"])
        #expect(named("Core + Push + Pull + Abs") == ["pp"])
        #expect(named("Legs").isEmpty)
        #expect(named("Push + Pulling").isEmpty)
        // A since of zero is no clock, so a workout from years before the week credits nothing.
        let ancient = workout(("d", S("2020-01-02")), ("start", N(1_577_952_000_000)), ("routineIds", A([S("d1"), S("d2"), S("d3")])), ("name", S("Full body")))
        for value in [JSONValue.number(0), .null] {
            let queue = JSONValue.object(O(("ids", A([S("d1"), S("d2"), S("d3")])), ("since", value), ("startsOn", S("2026-09-07")), ("label", S("US W1"))))
            let zero = state([ancient], queue: queue)
            #expect(WorkoutFlow.queueDone(zero, today: today).isEmpty)
            #expect(WorkoutFlow.queueView(zero, today: today)?.complete == false)
            #expect(WorkoutFlow.queueNext(zero, iso: today, today: today) == "d1")
            // The name clause still credits a workout dated inside the week.
            let namedToo = state([ancient, workout(("routineIds", A([S("d2")])), ("start", N(1)), ("name", S("US W1 D2")))], queue: queue)
            #expect(WorkoutFlow.queueDone(namedToo, today: today) == ["d2"])
        }
        // A real apply time is a clock as before.
        #expect(WorkoutFlow.queueDone(state([ancient, workout(("routineIds", A([S("d1")])))]), today: today) == ["d1"])
        // A strict pass counts by its clock alone: with none it is unreadable.
        let strict = JSONValue.object(O(("ids", A([S("d1"), S("d2")])), ("since", N(0)), ("startsOn", S("2026-09-07")), ("label", S("R")), ("strict", B(true))))
        #expect(WorkoutFlow.queueOf(state(queue: strict)) == nil)
        // The routine id has to be on the workout: a name alone is not enough.
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", A([S("x")])), ("name", S("US W1 D1")))]), today: today).isEmpty)
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", A([])), ("name", S("US W1 D1")))]), today: today).isEmpty)
        // The legacy scalar routineId; an empty array is a real (freestyle) answer and wins.
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", .null), ("routineId", S("d2")))]), today: today) == ["d2"])
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", A([])), ("routineId", S("d2")))]), today: today).isEmpty)
        // A merged session counts for every routine in it.
        let merged = workout(("routineIds", A([S("d1"), S("d3")])))
        #expect(WorkoutFlow.queueDone(state([merged]), today: today) == ["d1", "d3"])
        #expect(WorkoutFlow.queueRemaining(state([merged]), today: today) == ["d2"])
        // A workout with no start (imported history) counts only through its name.
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", A([S("d1")])), ("start", .null), ("name", S("Push")))]), today: today).isEmpty)
        #expect(WorkoutFlow.queueDone(state([workout(("routineIds", A([S("d1")])), ("start", .null), ("name", S("US W1 D1")))]), today: today) == ["d1"])
        // The session in progress never counts: only finished workouts do.
        var live = state()
        live["active"] = .object(workout(("id", S("a")), ("routineIds", A([S("d1")])), ("start", N(since + 1)), ("name", S("US W1 D1"))))
        #expect(WorkoutFlow.queueDone(live, today: today).isEmpty)
        #expect(WorkoutFlow.queueRemaining(live, today: today) == ["d1", "d2", "d3"])
        // Without a queue nothing is done, nothing remains, and there is no view.
        let none = state([workout(("routineIds", A([S("d1")])))], queue: .null)
        #expect(WorkoutFlow.queueDone(none, today: today).isEmpty)
        #expect(WorkoutFlow.queueRemaining(none, today: today).isEmpty)
        #expect(WorkoutFlow.queueNext(none, iso: today, today: today) == nil)
        #expect(WorkoutFlow.queueView(none, today: today) == nil)
        // A queue of the wrong shape reads as no queue instead of throwing.
        for queue in [JSONValue.object([:]), .object(O(("ids", S("d1")))), .string("d1"), .number(7)] {
            let wrong = state(queue: queue)
            #expect(WorkoutFlow.queueRemaining(wrong, today: today).isEmpty)
            #expect(WorkoutFlow.queueNext(wrong, iso: today, today: today) == nil)
            #expect(WorkoutFlow.queueView(wrong, today: today) == nil)
        }
    }

    @Test func queueNextPinsAndView() {
        let friday = "2026-09-11"
        #expect(WorkoutFlow.queueNext(state(), iso: today, today: today) == "d1")
        #expect(WorkoutFlow.queueNext(state(), iso: "2026-09-08", today: today) == nil)
        #expect(WorkoutFlow.queueNext(state(), iso: "2026-09-10", today: today) == nil)
        let done = workout(("routineIds", A([S("d1")])))
        #expect(WorkoutFlow.queueNext(state([done]), iso: today, today: today) == "d2")
        #expect(WorkoutFlow.queueNext(state([workout(("routineIds", A([S("d2")])))]), iso: today, today: today) == "d1")
        // While the week waits on a future startsOn, the session sits on that day, not on today.
        let waiting = state(queue: .object(O(("ids", A([S("d1"), S("d2"), S("d3")])), ("since", N(since)), ("startsOn", S("2026-09-14")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueNext(waiting, iso: today, today: today) == nil)
        #expect(WorkoutFlow.queueNext(waiting, iso: "2026-09-14", today: today) == "d1")
        #expect(WorkoutFlow.queueNext(waiting, iso: "2026-09-15", today: today) == nil)
        #expect(WorkoutFlow.queueNext(state([workout(("routineIds", A([S("d1"), S("d2"), S("d3")])))]), iso: today, today: today) == nil)

        // A session pinned to another day is skipped by the floating rule until that day.
        #expect(WorkoutFlow.queueNext(state(dayPlan: [friday: S("d1")]), iso: today, today: today) == "d2")
        #expect(WorkoutFlow.queueNext(state(dayPlan: [today: S("d3")]), iso: today, today: today) == "d3")
        #expect(WorkoutFlow.queueNext(state(dayPlan: [friday: S("d1"), "2026-09-12": S("d2"), "2026-09-13": S("d3")]), iso: today, today: today) == nil)
        // A pin on a past day is stale, and a pin on a done session is fulfilled.
        #expect(WorkoutFlow.queueNext(state(dayPlan: ["2026-09-08": S("d1")]), iso: today, today: today) == "d1")
        let fulfilled = state([done], dayPlan: [friday: S("d1")])
        #expect(WorkoutFlow.queueNext(fulfilled, iso: today, today: today) == "d2")
        #expect(WorkoutFlow.pinState(fulfilled, id: "d1", today: today) == "done")
        // pinState: open for a session still to do, done once logged, null for anything else.
        #expect(WorkoutFlow.pinState(state(), id: "d2", today: today) == "open")
        #expect(WorkoutFlow.pinState(state(), id: "own", today: today) == nil)
        #expect(WorkoutFlow.pinState(state(), id: "rest", today: today) == nil)
        #expect(WorkoutFlow.pinState(state(), id: nil, today: today) == nil)
        #expect(WorkoutFlow.pinState(state(queue: .null), id: "d1", today: today) == nil)
        let withoutD1 = JSONValue.array([O(("id", S("d2")), ("name", S("US W1 D2"))), O(("id", S("d3")), ("name", S("US W1 D3"))), O(("id", S("own")), ("name", S("Core")))].map(JSONValue.object))
        #expect(WorkoutFlow.pinState(state(routines: withoutD1), id: "d1", today: today) == nil)
        // With the pin's date: a done session planned again from today on is open until it was
        // trained in that day's own week, on or before the day.
        let tue = state([done])
        #expect(WorkoutFlow.pinState(tue, id: "d1", today: today, iso: friday) == "done")
        #expect(WorkoutFlow.pinState(tue, id: "d1", today: today, iso: today) == "done")
        #expect(WorkoutFlow.pinState(tue, id: "d1", today: today, iso: "2026-09-15") == "open")
        #expect(WorkoutFlow.pinState(tue, id: "d1", today: today, iso: "2026-09-08") == "done")
        // The week starts by the profile: Sunday 09-13 is in Tuesday's week from a Monday start only.
        #expect(WorkoutFlow.pinState(tue, id: "d1", today: today, iso: "2026-09-13") == "done")
        #expect(WorkoutFlow.pinState(state([done], weekStart: N(0)), id: "d1", today: today, iso: "2026-09-13") == "open")
        // Trained after the planned day in its week does not fulfil it.
        let thu = state([workout(("routineIds", A([S("d1")])), ("d", S("2026-09-10")))])
        #expect(WorkoutFlow.pinState(thu, id: "d1", today: today, iso: today) == "open")
        #expect(WorkoutFlow.pinState(tue, id: "d2", today: today, iso: "2026-09-15") == "open")
        #expect(WorkoutFlow.pinState(tue, id: "own", today: today, iso: "2026-09-15") == nil)
        // Such a pin does not hold the floating order.
        #expect(WorkoutFlow.queueNext(state([done], dayPlan: ["2026-09-15": S("d1")]), iso: today, today: today) == "d2")
        // A pin dated between today and a future startsOn is honoured on its day, and skipped
        // on the start day.
        let between = state(dayPlan: ["2026-09-12": S("d1")], queue: .object(O(("ids", A([S("d1"), S("d2"), S("d3")])), ("since", N(since)), ("startsOn", S("2026-09-14")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueNext(between, iso: "2026-09-14", today: today) == "d2")
        #expect(WorkoutFlow.queueNext(between, iso: today, today: today) == nil)
        #expect(WorkoutFlow.pinState(between, id: "d1", today: today) == "open")

        // queueView lights the floating session and shows a pinned one with its day.
        let view = WorkoutFlow.queueView(state(dayPlan: [friday: S("d1"), "2026-09-13": S("d1")]), today: today)
        #expect(view?.items.map(\.state) == ["pinned", "next", "later"])
        #expect(view?.items.first?.on == friday)
        #expect(WorkoutFlow.queueView(state(dayPlan: [today: S("d3")]), today: today)?.items.map(\.state) == ["later", "later", "next"])
        let all = WorkoutFlow.queueView(state(dayPlan: [friday: S("d1"), "2026-09-12": S("d2"), "2026-09-13": S("d3")]), today: today)
        #expect(all?.items.map(\.state) == ["pinned", "pinned", "pinned"])
        #expect(all?.items.map(\.on) == [friday, "2026-09-12", "2026-09-13"])
        let doneView = WorkoutFlow.queueView(state([done], dayPlan: [friday: S("d1")]), today: today)
        #expect(doneView?.items.first?.state == "done")
        #expect(doneView?.items.first?.on == nil)
        #expect(WorkoutFlow.queueLiveOn(state(), iso: today, today: today))
        // Pins never change the tally.
        let tally = WorkoutFlow.weekTally(state(dayPlan: [friday: S("d1")]), today: today)
        #expect(tally.done == 0 && tally.planned == 3)
        // A date given several routines pins every queue session in its list; a list whose
        // first id is no longer the date's own pick is stale and ignored.
        let multi = state(dayPlan: ["2026-09-12": S("d1")], dayPlanIds: ["2026-09-12": A([S("d1"), S("d3"), S("own")])])
        #expect(WorkoutFlow.queueNext(multi, iso: today, today: today) == "d2")
        #expect(WorkoutFlow.queueView(multi, today: today)?.items.map(\.state) == ["pinned", "next", "pinned"])
        #expect(WorkoutFlow.queueView(multi, today: today)?.items.last?.on == "2026-09-12")
        // On its own day the list is the day's, first session of the list first.
        let multiToday = state(dayPlan: [today: S("d1")], dayPlanIds: [today: A([S("d1"), S("d3")])])
        #expect(WorkoutFlow.queueNext(multiToday, iso: today, today: today) == "d1")
        #expect(WorkoutFlow.queueView(multiToday, today: today)?.items.map(\.state) == ["next", "later", "later"])
        let stale = state(dayPlan: ["2026-09-12": S("d2")], dayPlanIds: ["2026-09-12": A([S("d1"), S("d3")])])
        #expect(WorkoutFlow.queueNext(stale, iso: today, today: today) == "d1")
    }

    @Test func queueNormalizationAndWeekTally() {
        let duplicate = state(queue: .object(O(("ids", A([S("d1"), S("d2"), S("d1"), S("gone")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueOf(duplicate)?.ids == ["d1", "d2"])
        #expect(WorkoutFlow.queueView(duplicate, today: today)?.items.map(\.id) == ["d1", "d2"])
        let gone = state(queue: .object(O(("ids", A([S("gone")])), ("since", N(since)))))
        #expect(WorkoutFlow.queueOf(gone) == nil)
        // A queue with neither startsOn nor an apply time reads as no queue, not as a finished week.
        let ancient = workout(("routineIds", A([S("d1")])), ("d", S("2020-01-02")), ("start", N(1_577_952_000_000)), ("name", S("US W1 D1")))
        let noBound = state([ancient], queue: .object(O(("ids", A([S("d1"), S("d2")])), ("label", S("US W1")))))
        #expect(WorkoutFlow.queueOf(noBound) == nil)
        #expect(WorkoutFlow.queueView(noBound, today: today) == nil)
        #expect(WorkoutFlow.queueDone(noBound, today: today).isEmpty)
        #expect(WorkoutFlow.pinState(noBound, id: "d1", today: today) == nil)
        #expect(WorkoutFlow.queueOf(state(queue: .object(O(("ids", A([S("d1")])), ("since", N(0)), ("label", S("US W1")))))) == nil)
        #expect(WorkoutFlow.queueOf(state(queue: .object(O(("ids", A([S("d1")])), ("since", S("monday")), ("label", S("US W1")))))) == nil)
        // Either bound on its own still dates the week.
        #expect(WorkoutFlow.queueOf(state(queue: .object(O(("ids", A([S("d1")])), ("since", N(since))))))?.startsOn == localDay(since))
        #expect(WorkoutFlow.queueOf(state(queue: .object(O(("ids", A([S("d1")])), ("startsOn", S("2026-09-07"))))))?.startsOn == "2026-09-07")

        func own(_ d: String) -> Doc {
            workout(("id", S("own-" + d)), ("d", S(d)), ("routineIds", A([S("own")])), ("name", S("Core")))
        }
        // Without a queue: this calendar week's workouts over the weekdays with a plan.
        let plain = state([own("2026-09-07"), own("2026-09-05")], week: ["1": A([S("own")]), "3": A([S("own"), S("d1")]), "5": A([])], queue: .null)
        #expect(WorkoutFlow.weekTally(plain, today: today).done == 1)
        #expect(WorkoutFlow.weekTally(plain, today: today).planned == 2)
        #expect(WorkoutFlow.weekTally(state(queue: .null), today: today).done == 0)
        #expect(WorkoutFlow.weekTally(state(queue: .null), today: today).planned == 0)
        // The own half of a merged session stays done after its routine is deleted; only the
        // plan forgets it.
        let noOwn = JSONValue.array([O(("id", S("d1")), ("name", S("US W1 D1"))), O(("id", S("d2")), ("name", S("US W1 D2"))), O(("id", S("d3")), ("name", S("US W1 D3")))].map(JSONValue.object))
        let merged = workout(("routineIds", A([S("d1"), S("own")])), ("name", S("US W1 D1 + Core")))
        #expect(WorkoutFlow.weekTally(state([merged], routines: noOwn), today: today).done == 2)
        #expect(WorkoutFlow.weekTally(state([merged], week: ["3": A([S("own")])], routines: noOwn), today: today).done == 2)
        #expect(WorkoutFlow.weekTally(state([merged], week: ["3": A([S("own")])], routines: noOwn), today: today).planned == 3)
        let split = [workout(("id", S("a")), ("routineIds", A([S("d1")])), ("name", S("US W1 D1"))),
                     workout(("id", S("b")), ("start", N(since + 7_200_000)), ("routineIds", A([S("own")])), ("name", S("Core")))]
        #expect(WorkoutFlow.weekTally(state(split, routines: noOwn), today: today).done == 2)
        // A weekday pointing only at a deleted routine is not a planned day.
        #expect(WorkoutFlow.weekTally(state(week: ["3": A([S("gone")])], queue: .null), today: today).planned == 0)
        #expect(WorkoutFlow.weekTally(state(week: ["3": A([S("gone"), S("own")]), "5": S("gone")], queue: .null), today: today).planned == 1)
        #expect(WorkoutFlow.weekTally(state(week: ["3": A([S("gone")])]), today: today).planned == 3)
        // A coach week alone: the queue's sessions, done by the DONE RULE, whatever calendar
        // week they fell in.
        #expect(WorkoutFlow.weekTally(state(), today: today).planned == 3)
        let one = workout(("routineIds", A([S("d1")])))
        #expect(WorkoutFlow.weekTally(state([one]), today: today).done == 1)
        #expect(WorkoutFlow.weekTally(state([one]), today: today).planned == 3)
        let longQueue = JSONValue.object(O(("ids", A([S("d1"), S("d2"), S("d3")])), ("since", N(since - 7 * 86_400_000)), ("startsOn", S("2026-08-31")), ("label", S("US W1"))))
        let ranLong = state([workout(("routineIds", A([S("d1")])), ("d", S("2026-09-04")), ("start", N(since - 5 * 86_400_000)))], queue: longQueue)
        #expect(WorkoutFlow.weekTally(ranLong, today: today).done == 1)
        // Your own weekday rides along: one more planned, and its workout this week one more done.
        let ride = state([one, own("2026-09-09")], week: ["3": A([S("own")])])
        #expect(WorkoutFlow.weekTally(ride, today: today).done == 2)
        #expect(WorkoutFlow.weekTally(ride, today: today).planned == 4)
        let lastWeek = state([own("2026-09-02")], week: ["3": A([S("own")])])
        #expect(WorkoutFlow.weekTally(lastWeek, today: today).done == 0)
        #expect(WorkoutFlow.weekTally(lastWeek, today: today).planned == 4)
        // A weekday that holds only queue routines adds no day.
        #expect(WorkoutFlow.weekTally(state(week: ["1": A([S("d1")]), "3": A([S("d2")]), "5": A([S("d3")])]), today: today).planned == 3)
        #expect(WorkoutFlow.weekTally(state(week: ["1": A([S("d1"), S("own")])]), today: today).planned == 4)
        let deleted = state(week: ["5": A([S("gone")])], queue: .object(O(("ids", A([S("d1"), S("d2"), S("gone")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("US W1")))))
        #expect(WorkoutFlow.weekTally(deleted, today: today).planned == 2)
        // A merged session counts for both sides.
        let both = state([workout(("routineIds", A([S("d1"), S("own")])), ("name", S("US W1 D1 + Core")))], week: ["3": A([S("own")])])
        #expect(WorkoutFlow.weekTally(both, today: today).done == 2)
        #expect(WorkoutFlow.weekTally(both, today: today).planned == 4)
        let week = [workout(("id", S("mon")), ("d", S("2026-09-07")), ("start", N(since + 3_600_000)), ("routineIds", A([S("d1")])), ("name", S("US W1 D1"))),
                    workout(("id", S("wed")), ("d", S("2026-09-09")), ("start", N(since + 2 * 86_400_000)), ("routineIds", A([S("d2"), S("own")])), ("name", S("US W1 D2 + Core"))),
                    workout(("id", S("fri")), ("d", S("2026-09-11")), ("start", N(since + 4 * 86_400_000)), ("routineIds", A([S("d3")])), ("name", S("US W1 D3")))]
        let full = state(week, week: ["3": A([S("own")])])
        #expect(WorkoutFlow.weekTally(full, today: "2026-09-13").done == 4)
        #expect(WorkoutFlow.weekTally(full, today: "2026-09-13").planned == 4)
        #expect(WorkoutFlow.queueDone(full, today: "2026-09-13") == ["d1", "d2", "d3"])
        // Every other workout is training on top: a redo of a done session, the earliest credit
        // whatever the array order, freestyle, a session from before the apply.
        let redo = workout(("id", S("w2")), ("d", S("2026-09-09")), ("start", N(since + 2 * 86_400_000)), ("routineIds", A([S("d1")])), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.weekTally(state([one, redo]), today: today).done == 2)
        #expect(WorkoutFlow.queueDone(state([one, redo]), today: today) == ["d1"])
        let sat = workout(("id", S("sat")), ("d", S("2026-09-05")), ("start", N(since - 2 * 86_400_000)), ("routineIds", A([S("d1")])), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.weekTally(state([sat, redo], queue: longQueue), today: today).done == 2)
        #expect(WorkoutFlow.weekTally(state([redo, sat], queue: longQueue), today: today).done == 2)
        let freestyle = workout(("routineIds", A([])), ("name", S("Freestyle")), ("d", S("2026-09-08")))
        #expect(WorkoutFlow.weekTally(state([freestyle]), today: today).done == 1)
        let before = workout(("routineIds", A([S("d1")])), ("name", S("US W3 D1")), ("d", S("2026-09-07")), ("start", N(since - 3_600_000)))
        #expect(WorkoutFlow.weekTally(state([before]), today: today).done == 1)
        #expect(WorkoutFlow.queueDone(state([before]), today: today).isEmpty)
        // A queue waiting on a future startsOn is next week's plan: the card counts this
        // calendar week alone.
        let w1 = ["2026-09-07", "2026-09-08", "2026-09-10"].enumerated().map { pair in
            workout(("id", S("w\(pair.offset)")), ("d", S(pair.element)), ("start", N(since + Double(pair.offset) * 86_400_000)),
                    ("routineIds", A([S("d\(pair.offset + 1)")])), ("name", S("US W1 D\(pair.offset + 1)")))
        }
        let w2 = JSONValue.object(O(("ids", A([S("d1"), S("d2"), S("d3"), S("own")])), ("since", N(since + 3 * 86_400_000)), ("startsOn", S("2026-09-14")), ("label", S("US W2"))))
        let waiting = state(w1, week: ["5": A([S("own")])], queue: w2)
        #expect(WorkoutFlow.weekTally(state(w1, queue: w2), today: "2026-09-11").done == 3)
        #expect(WorkoutFlow.weekTally(state(w1, queue: w2), today: "2026-09-11").planned == 0)
        #expect(WorkoutFlow.weekTally(waiting, today: "2026-09-11").planned == 1)
        #expect(WorkoutFlow.weekTally(waiting, today: "2026-09-14").done == 0)
        #expect(WorkoutFlow.weekTally(waiting, today: "2026-09-14").planned == 4)
        // Follows the week-start setting: a Sunday workout is this week's for a Sunday or
        // Saturday start, last week's for Monday.
        let sunday = state([own("2026-09-06")], week: ["0": A([S("own")])], queue: .null)
        #expect(WorkoutFlow.weekTally(sunday, today: today).done == 0)
        #expect(WorkoutFlow.weekTally(sunday, today: today).planned == 1)
        #expect(WorkoutFlow.weekTally(state([own("2026-09-06")], week: ["0": A([S("own")])], queue: .null, weekStart: N(0)), today: today).done == 1)
        #expect(WorkoutFlow.weekTally(state([own("2026-09-06")], week: ["0": A([S("own")])], queue: .null, weekStart: N(6)), today: today).done == 1)
        #expect(WorkoutFlow.weekTally(state([own("2026-09-06")], week: ["0": A([S("own")])], queue: .null, weekStart: N(1)), today: today).done == 0)
        #expect(WorkoutFlow.weekTally(state([own("2026-09-06")], week: ["0": A([S("own")])], queue: .null, weekStart: N(3)), today: today).done == 0)
        // A workout dated later this week counts from its own day on, as the progress row does.
        let thu = workout(("routineIds", A([S("d1")])), ("start", N(since - 1)), ("d", S("2026-09-10")), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.queueView(state([thu]), today: today)?.items.first?.state == "next")
        #expect(WorkoutFlow.weekTally(state([thu]), today: today).done == 0)
        #expect(WorkoutFlow.weekTally(state([thu]), today: "2026-09-10").done == 1)
        let far = workout(("routineIds", A([S("d1")])), ("start", N(since - 1)), ("d", S("2099-01-06")), ("name", S("US W1 D1")))
        #expect(WorkoutFlow.weekTally(state([far]), today: today).done == 0)
        #expect(WorkoutFlow.weekTally(state([far]), today: "2099-01-06").done == 1)

        // loopIds (#1913): the routines of the loop this app runs, the whole sequence and not
        // just the running segment.
        let rotation = JSONValue.object(O(("id", S("x")), ("sequence", A([S("d1"), S("rest"), S("d2"), S("rest")])), ("label", S("")), ("at", N(0))))
        let pass = JSONValue.object(O(("ids", A([S("d1")])), ("since", N(since)), ("startsOn", S("2026-09-10")), ("label", S("")), ("rotationId", S("x"))))
        #expect(WorkoutFlow.loopIds(state(queue: pass, rotation: rotation)) == ["d1", "d2"])
        #expect(WorkoutFlow.loopIds(state(queue: .null, rotation: rotation, scheduleMode: "rotation")) == ["d1", "d2"])
        #expect(WorkoutFlow.loopIds(state(queue: .null, rotation: rotation, scheduleMode: "week")).isEmpty)
        let planner = JSONValue.object(O(("ids", A([S("d1")])), ("since", N(since)), ("startsOn", S("2026-09-10")), ("label", S(""))))
        #expect(WorkoutFlow.loopIds(state(queue: planner, rotation: rotation)).isEmpty)
        for bad in [JSONValue.null, .number(7), .object([:]), .object(O(("id", S("x")))), .object(O(("id", S("x")), ("sequence", S("d1"))))] {
            #expect(WorkoutFlow.loopIds(state(queue: .null, rotation: bad, scheduleMode: "rotation")).isEmpty)
        }
        // The streak card plans no extra day for a routine of another segment.
        let loopWeek = ["1": A([S("d2")]), "5": A([S("own")])]
        let running = JSONValue.object(O(("ids", A([S("d1")])), ("since", N(since)), ("startsOn", S("2026-09-07")), ("label", S("")), ("rotationId", S("x"))))
        #expect(WorkoutFlow.weekTally(state(week: loopWeek, queue: running, rotation: rotation), today: today).planned == 2)
        #expect(WorkoutFlow.weekTally(state(week: loopWeek, queue: pass, rotation: rotation), today: today).planned == 1)
    }
}

extension WorkoutFlowTests {
    // #1623: a superset member ticked again in the middle of a round owes no rest yet; the
    // round's rest comes after its last member.
    @Test func recheckMidRoundOwesNoRest() {
        #expect(!WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: false, lastUnit: false, roundDone: false))
        #expect(WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: false, lastUnit: false, roundDone: true))
        #expect(WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: true, lastUnit: false, roundDone: false))
        #expect(!WorkoutFlow.restOnRecheck(timerRunning: true, unitDone: true, lastUnit: false, roundDone: true))
        #expect(!WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: true, lastUnit: true, roundDone: true))
        // A caller that does not know the round keeps the answer it had before #1623.
        #expect(WorkoutFlow.restOnRecheck(timerRunning: false, unitDone: false, lastUnit: false))
    }

    // D#487: the rest after the last set of an exercise, into the next one.
    @Test func transitionRestTakesOwnLongestThenProfile() {
        let entries: [Doc] = [
            O(("target", .object(O(("nextRestSec", N(180)))))),
            O(("target", .object(O(("nextRestSec", N(90)))))),
            O(("target", .object(O(("nextRestOff", B(true)))))),
            O(("target", .object(O()))),
        ]
        #expect(WorkoutFlow.transitionRestFor(entries, [0], 60) == 180)
        #expect(WorkoutFlow.transitionRestFor(entries, [2], 60) == 0)
        #expect(WorkoutFlow.transitionRestFor(entries, [1, 0], nil) == 180)
        #expect(WorkoutFlow.transitionRestFor(entries, [2, 1], 60) == 90)
        #expect(WorkoutFlow.transitionRestFor(entries, [3], 45) == 45)
        #expect(WorkoutFlow.transitionRestFor(entries, [3], 0) == 0)
        #expect(WorkoutFlow.transitionRestFor(entries, [3], nil) == nil)
        #expect(WorkoutFlow.transitionRestFor(entries, [3], -1) == nil)
        #expect(WorkoutFlow.transitionRestFor(entries, [3], .nan) == nil)
        #expect(WorkoutFlow.transitionRestFor(entries, [], 45) == 45)
        #expect(WorkoutFlow.transitionRestFor(entries, [9], 45) == 45)
    }

    private func member(_ done: [Bool], _ target: Doc = [:]) -> Doc {
        O(("target", .object(target)), ("sets", A(done.map { O(("done", B($0))) }.map(JSONValue.object))))
    }

    // #1656: the superset's own short rest between its members, inside one round.
    @Test func supersetGapRestsBetweenMembersOfOneRound() {
        let entries = [member([true, false], O(("sgGap", N(15)))), member([false, false], O(("sgGap", N(15))))]
        #expect(WorkoutFlow.supersetGapRest(entries, [0, 1], 0) == 15)
        // B closes the round: that rest is the round's, not the gap.
        let closed = [member([true, false], O(("sgGap", N(15)))), member([true, false], O(("sgGap", N(15))))]
        #expect(WorkoutFlow.supersetGapRest(closed, [0, 1], 1) == 0)
        // A spent member is skipped; no gap once the whole group is done.
        let skipped = [member([true, false], O(("sgGap", N(20)))), member([true], O(("sgGap", N(20)))), member([false, false], O(("sgGap", N(20))))]
        #expect(WorkoutFlow.supersetGapRest(skipped, [0, 1, 2], 0) == 20)
        let done = [member([true], O(("sgGap", N(20)))), member([true], O(("sgGap", N(20))))]
        #expect(WorkoutFlow.supersetGapRest(done, [0, 1], 0) == 0)
        // A gap of 0, junk or none at all behaves as before: no rest between members.
        for gap in [JSONValue.number(0), .null, .number(-5), .string("x")] {
            let e = [member([true, false], O(("sgGap", gap))), member([false, false], O(("sgGap", gap)))]
            #expect(WorkoutFlow.supersetGapRest(e, [0, 1], 0) == 0)
            #expect(WorkoutFlow.supersetFlowStep(e, [0, 1], 0) == .init(unitDone: false, roundDone: false, nextIdx: 1))
        }
        #expect(WorkoutFlow.supersetGapRest([member([true, false]), member([false, false])], [0, 1], 0) == 0)
        // Nothing on a lone exercise, or in a circuit, which times its own stations.
        #expect(WorkoutFlow.supersetGapFor([member([true, false], O(("sgGap", N(15))))], [0]) == 0)
        let circuit = O(("sgGap", N(15)), ("sgCircuit", .object(O(("mode", S("circuit")), ("rounds", N(3)), ("gap", N(10))))))
        #expect(WorkoutFlow.supersetGapRest([member([true, false], circuit), member([false, false], circuit)], [0, 1], 0) == 0)
        // The round rest is untouched.
        let round = [member([true, false], O(("sgGap", N(15)), ("sgRest", N(90)))), member([false, false], O(("sgGap", N(15)), ("sgRest", N(90))))]
        #expect(WorkoutFlow.restSecFor(round, [0, 1], 60) == 90)
        #expect(WorkoutFlow.cleanSgGap(N(14.6)) == 15)
        #expect(WorkoutFlow.cleanSgGap(N(901)) == 900)
        #expect(WorkoutFlow.cleanSgGap(S("20")) == 20)
        #expect(WorkoutFlow.cleanSgGap(B(true)) == 0)
        #expect(WorkoutFlow.cleanSgGap(nil) == 0)
    }

    // A superset's own name, rest and gap: the first member that carries one speaks for the group.
    @Test func supersetMetaTakesTheFirstMemberThatSpeaks() {
        let entries: [Doc] = [
            O(("target", .object(O(("sgName", S("  Pair  ")), ("sgRest", N(90)))))),
            O(("target", .object(O(("sgName", S("Other")), ("sgRest", N(30)), ("sgGap", N(15)))))),
            O(("target", .object(O(("sgGap", N(20)))))),
        ]
        let meta = WorkoutFlow.supersetMeta(entries, [0, 1, 2], onTarget: true)
        #expect(meta.name == "Pair")
        #expect(meta.rest == 90)
        #expect(meta.gap == 15)
        let later = WorkoutFlow.supersetMeta(entries, [1, 2], onTarget: true)
        #expect(later.name == "Other")
        #expect(later.rest == 30)
        #expect(later.gap == 15)
        let alone = WorkoutFlow.supersetMeta(entries, [2], onTarget: true)
        #expect(alone.name == "")
        #expect(alone.rest == 0)
        #expect(alone.gap == 20)
        let routine: [Doc] = [O(("sgName", S("A")), ("sgRest", N(60)))]
        #expect(WorkoutFlow.supersetMeta(routine, [0]).rest == 60)
        #expect(WorkoutFlow.supersetMeta(routine, [0]).name == "A")
        let long = String(repeating: "x", count: 60)
        #expect(WorkoutFlow.supersetMeta([O(("sgName", S(long)))], [0]).name.count == 40)
    }

    // #853: a set's own rest is its pause between its sides too, before anything the exercise says.
    @Test func setOwnRestIsThePauseBetweenSides() {
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false, ownSec: 45) == 45)
        #expect(WorkoutFlow.sideRestFor([:], timed: false, ownSec: 30) == 30)
        #expect(WorkoutFlow.sideRestFor(["sideRestOff": B(true)], timed: false, ownSec: 30) == 30)
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false, ownSec: 0) == nil)
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false, ownSec: nil) == 20)
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false, ownSec: .nan) == 20)
        #expect(WorkoutFlow.sideRestFor(["sideRestSec": N(20)], timed: false, ownSec: -1) == 20)
        #expect(WorkoutFlow.sideRestFor([:], timed: false, ownSec: 30.4) == 30)
    }

    // #165: the kind of rest a ticked set starts, for the sound at its end.
    @Test func restKindNamesTheRestASetStarts() {
        #expect(WorkoutFlow.restKindAfter(row: O(("w", N(60)), ("r", N(8))), unitDone: true) == .exercise)
        #expect(WorkoutFlow.restKindAfter(row: O(("w", N(60)), ("r", N(8))), superset: true) == .superset)
        #expect(WorkoutFlow.restKindAfter(row: O(("phase", S("warmup")))) == .warmup)
        #expect(WorkoutFlow.restKindAfter(row: O(("w", N(60)))) == .work)
        #expect(WorkoutFlow.restKindAfter(row: nil) == .work)
        #expect(WorkoutFlow.restKindAfter(row: O(("phase", S("work"))), unitDone: true, superset: true) == .exercise)
        #expect(WorkoutFlow.restKindAfter(row: O(("phase", S("warmup"))), superset: true) == .superset)
    }

    // The warm-up rest looks at the next UNFINISHED set, whatever it is.
    @Test func warmupRestLooksAtTheNextUnfinishedSet() {
        let sets: (Bool, Bool, Bool, Bool) -> JSONValue = { a, b, c, d in
            A([O(("phase", S("warmup")), ("done", B(a))), O(("phase", S("warmup")), ("done", B(b))),
               O(("phase", S("work")), ("done", B(c))), O(("phase", S("work")), ("done", B(d)))].map(JSONValue.object))
        }
        let ramp = O(("target", .object(O(("warmupRestSec", N(45))))), ("sets", sets(true, true, false, false)))
        // A ramp set re-checked after the work began rests the working rest.
        #expect(WorkoutFlow.warmupRestSecFor(ramp, setIdx: 0, workRestSec: 150, profileSec: nil) == 150)
        // A later ramp row left undone does not turn a work set into the next ramp set.
        let outOfOrder = O(("target", .object(O(("warmupRestSec", N(45))))),
                           ("sets", A([O(("phase", S("warmup")), ("done", B(true))), O(("done", B(false))), O(("phase", S("warmup")), ("done", B(false)))].map(JSONValue.object))))
        #expect(WorkoutFlow.warmupRestSecFor(outOfOrder, setIdx: 0, workRestSec: 150, profileSec: nil) == 150)
        let legacy = O(("target", .object(O(("warmupRestSec", N(45))))),
                       ("sets", A([O(("warmup", B(true)), ("done", B(false))), O(("warmup", B(true)), ("done", B(false))), O(("done", B(false)))].map(JSONValue.object))))
        #expect(WorkoutFlow.warmupRestSecFor(legacy, setIdx: 0, workRestSec: 120, profileSec: nil) == 45)
        #expect(WorkoutFlow.warmupRestSecFor(nil, setIdx: 0, workRestSec: 120, profileSec: nil) == 120)
        #expect(WorkoutFlow.warmupRestSecFor(O(("target", .object(O())), ("sets", A([]))), setIdx: 0, workRestSec: 120, profileSec: nil) == 120)
        #expect(WorkoutFlow.isWarmup(O(("phase", S(" Warm-Up ")))))
        #expect(!WorkoutFlow.isWarmup(O(("phase", S("top")))))
        #expect(WorkoutFlow.isWarmup(O(("warmup", B(true)))))
    }

    // MARK: - setCompletion: what a ticked set does to the marker and the rest

    private func ex(_ id: String, _ done: [Bool], target: Doc = [:], group: String? = nil) -> Doc {
        var d = O(("id", S(id)), ("target", .object(target)),
                  ("sets", A(done.map { O(("w", N(20)), ("r", N(8)), ("done", B($0))) }.map(JSONValue.object))))
        if let group { d["sg"] = S(group) }
        return d
    }
    /// Ticks `setIndex` of `index`, then resolves the flow on the entries as they are afterwards.
    private func completion(_ entries: [Doc], _ index: Int, _ setIndex: Int, previous: Int = 0,
                            profile: WorkoutFlow.CompletionProfile = .init(), cur: Int = 0,
                            timerRunning: Bool = false) -> WorkoutFlow.SetCompletion {
        var fresh = entries
        var sets = fresh[index]["sets"]!.array!
        var row = sets[setIndex].object!
        row["done"] = .bool(true)
        sets[setIndex] = .object(row)
        fresh[index]["sets"] = .array(sets)
        return WorkoutFlow.setCompletion(entries: fresh, index: index, setIndex: setIndex, previousHighWater: previous,
                                         profile: profile, cur: cur, timerRunning: timerRunning)!
    }

    @Test func unitsGroupAdjacentEqualGroupsOnly() {
        let entries = [ex("a", [false], group: "g1"), ex("b", [false], group: "g1"), ex("c", [false], group: "g2"),
                       ex("d", [false], group: "g1"), ex("e", [false])]
        #expect(WorkoutFlow.units(entries) == [[0, 1], [2], [3], [4]])
        #expect(WorkoutFlow.setCompletion(entries: [], index: 0, setIndex: 0) == nil)
    }

    // Given sg="g1" with two exercises of two sets each and the marker on exercise 0;
    // When exercise 0's first set is ticked; Then the marker moves to exercise 1 and no rest starts.
    @Test func supersetTickMovesToThePartnerWithoutRest() {
        let entries = [ex("a", [false, false], group: "g1"), ex("b", [false, false], group: "g1")]
        let c = completion(entries, 0, 0)
        #expect(c.isNew)
        #expect(c.highWater == 1)
        #expect(!c.unitDone)
        #expect(!c.workoutDone)
        #expect(c.nextEntry == 1)
        #expect(c.rest == .keep)
    }

    // When the partner's first set is ticked, the round is closed: the marker wraps to exercise 0
    // and the group rests once, for its longest member.
    @Test func closingTheRoundRestsTheGroupAndWraps() {
        let entries = [ex("a", [true, false], target: O(("restSec", N(180))), group: "g1"),
                       ex("b", [false, false], target: O(("restSec", N(45))), group: "g1")]
        let c = completion(entries, 1, 0, cur: 1)
        #expect(c.nextEntry == 0)
        #expect(c.rest == .start(seconds: 180, kind: .superset))
    }

    // A re-check of finished work never navigates again; it only fills a rest that is missing.
    @Test func recheckNeverReplaysNavigation() {
        let entries = [ex("a", [true, false], group: "g1"), ex("b", [false, false], group: "g1")]
        let mid = completion(entries, 0, 0, previous: 1)
        #expect(!mid.isNew)
        #expect(mid.highWater == 1)
        #expect(mid.nextEntry == nil)
        #expect(mid.rest == .keep)
        // A rest that is already counting down is left as it is.
        #expect(completion(entries, 0, 0, previous: 1, timerRunning: true).rest == .keep)
        // The round's last member, re-checked with no rest running: the round's rest.
        let round = completion([ex("a", [true, false], group: "g1"), ex("b", [true, false], group: "g1")],
                               1, 0, previous: 1, profile: .init(restSec: 90))
        #expect(round.nextEntry == nil)
        #expect(round.rest == .start(seconds: 90, kind: .superset))
    }

    // The last set of a superset rests into the next exercise; the last set of the session does not.
    @Test func supersetDoneRestsIntoTheNextExercise() {
        let entries = [ex("a", [true, true], target: O(("restSec", N(120))), group: "g1"),
                       ex("b", [true, true], group: "g1"), ex("c", [false])]
        let into = completion(entries, 1, 1, profile: .init(restSec: 90, nextRestSec: 200), cur: 1)
        #expect(into.unitDone)
        #expect(!into.workoutDone)
        #expect(into.nextEntry == nil)
        #expect(into.rest == .start(seconds: 200, kind: .exercise))
        // Without a transition rest of its own, the work rest.
        let plain = completion(entries, 1, 1, profile: .init(restSec: 90), cur: 1)
        #expect(plain.rest == .start(seconds: 120, kind: .exercise))
        let end = completion([ex("a", [true], group: "g1"), ex("b", [true], group: "g1")], 1, 0,
                             profile: .init(restSec: 90), cur: 1)
        #expect(end.unitDone)
        #expect(end.workoutDone)
        #expect(end.rest == .stop)
    }

    // An ordinary exercise rests between its sets and after its closing set while another follows;
    // the very last set of the session has nothing left to time.
    @Test func ordinaryExerciseRestsBetweenSetsAndIntoTheNext() {
        let entries = [ex("a", [false, false]), ex("b", [false])]
        let between = completion(entries, 0, 0, profile: .init(restSec: 90))
        #expect(!between.unitDone)
        #expect(between.nextEntry == nil)
        #expect(between.rest == .start(seconds: 90, kind: .work))
        let closing = completion([ex("a", [true, false]), ex("b", [false])], 0, 1, profile: .init(restSec: 90))
        #expect(closing.unitDone)
        #expect(closing.rest == .start(seconds: 90, kind: .exercise))
        let last = completion([ex("a", [true, false])], 0, 1, profile: .init(restSec: 90))
        #expect(last.workoutDone)
        #expect(last.rest == .stop)
        // A warm-up set names its rest.
        let warm = [O(("id", S("a")), ("target", .object(O(("restSec", N(150))))),
                     ("sets", A([O(("phase", S("warmup")), ("done", B(false))), O(("phase", S("warmup")), ("done", B(false))), O(("done", B(false)))].map(JSONValue.object))))]
        let ramp = completion(warm, 0, 0, profile: .init(restSec: 90, warmupRestSec: 30))
        #expect(ramp.rest == .start(seconds: 30, kind: .warmup))
    }

    // A finished unit folds away only when the marker is still in it and folding is on.
    @Test func collapseMovesTheMarkerOnOnlyWhenItIsInTheFinishedUnit() {
        let entries = [ex("a", [true, false]), ex("b", [false])]
        let on = completion(entries, 0, 1, profile: .init(restSec: 90, collapseCompleted: true), cur: 0)
        #expect(on.nextEntry == 1)
        #expect(completion(entries, 0, 1, profile: .init(restSec: 90, collapseCompleted: true), cur: 1).nextEntry == nil)
        #expect(completion(entries, 0, 1, profile: .init(restSec: 90), cur: 0).nextEntry == nil)
    }

    // A superset's gap is timed between members; a set's own rest replaces it, and its
    // "No timer" means no gap at all.
    @Test func gapAndOwnRestInsideARound() {
        let entries = [ex("a", [false, false], target: O(("sgGap", N(15))), group: "g1"),
                       ex("b", [false, false], target: O(("sgGap", N(15))), group: "g1")]
        let gap = completion(entries, 0, 0)
        #expect(gap.nextEntry == 1)
        #expect(gap.rest == .start(seconds: 15, kind: .work))
        var own = entries
        own[0]["sets"] = .array([O(("w", N(20)), ("r", N(8)), ("done", B(false)), ("restSec", N(40)))].map(JSONValue.object))
        #expect(completion(own, 0, 0).rest == .start(seconds: 40, kind: .work))
        var off = entries
        off[0]["sets"] = .array([O(("w", N(20)), ("r", N(8)), ("done", B(false)), ("restSec", N(0)))].map(JSONValue.object))
        #expect(completion(off, 0, 0).rest == .keep)
        // A set's own rest also stands in for an ordinary exercise's rest.
        let single = [O(("id", S("a")), ("target", .object(O(("restSec", N(150))))),
                       ("sets", A([O(("w", N(20)), ("r", N(8)), ("done", B(false)), ("restSec", N(0))), O(("w", N(20)), ("r", N(8)), ("done", B(false)))].map(JSONValue.object))))]
        #expect(completion(single, 0, 0, profile: .init(restSec: 90)).rest == .start(seconds: 0, kind: .work))
    }

    // A timed per-side hold (a side plank's left, then its right) pauses between its sides
    // instead of taking the set's whole rest, and moves nothing; the second side takes the
    // ordinary path.
    @Test func timedPerSideHoldPausesBetweenItsSides() {
        func hold(_ left: Bool, _ right: Bool, _ target: Doc = [:], group: String? = nil) -> Doc {
            var d = O(("id", S("a")), ("target", .object(target)),
                      ("sets", A([O(("mode", S("time")), ("sec", N(30)), ("side", S("L")), ("done", B(left))),
                                  O(("mode", S("time")), ("sec", N(30)), ("side", S("R")), ("done", B(right)))].map(JSONValue.object))))
            if let group { d["sg"] = S(group) }
            return d
        }
        // First side, inside a superset: the short pause, and no move to the partner member.
        let first = completion([hold(false, false, group: "g1"), ex("b", [false], group: "g1")], 0, 0, profile: .init(restSec: 90))
        #expect(first.nextEntry == nil)
        #expect(first.rest == .start(seconds: 10, kind: .work))
        // Capped by the set's rest; the exercise's own break between sides wins when it set one.
        #expect(completion([hold(false, false, O(("restSec", N(5))))], 0, 0, profile: .init(restSec: 90)).rest == .start(seconds: 5, kind: .work))
        #expect(completion([hold(false, false, O(("sideRestSec", N(20))))], 0, 0, profile: .init(restSec: 90)).rest == .start(seconds: 20, kind: .work))
        // "No timer" between sides stops whatever was running; the set's rest comes with the second side.
        #expect(completion([hold(false, false, O(("sideRestOff", B(true))))], 0, 0, profile: .init(restSec: 90)).rest == .stop)
        // The right side ticked first pairs with the left row before it.
        #expect(completion([hold(false, false)], 0, 1, profile: .init(restSec: 90)).rest == .start(seconds: 10, kind: .work))
        // Second side: the ordinary rest into the next exercise.
        let second = completion([hold(true, false), ex("b", [false])], 0, 1, previous: 1, profile: .init(restSec: 90))
        #expect(second.unitDone)
        #expect(second.rest == .start(seconds: 90, kind: .exercise))
        // A warm-up row never pairs, and a reps row with sides is not a timed hold.
        let warm = O(("id", S("a")), ("target", .object(O())),
                     ("sets", A([O(("mode", S("time")), ("sec", N(30)), ("side", S("L")), ("phase", S("warmup")), ("done", B(false))),
                                 O(("mode", S("time")), ("sec", N(30)), ("side", S("R")), ("phase", S("warmup")), ("done", B(false)))].map(JSONValue.object))))
        #expect(completion([warm], 0, 0, profile: .init(restSec: 90)).rest == .start(seconds: 90, kind: .warmup))
        #expect(WorkoutFlow.timedSidePartner([], 0, timed: true) == nil)
        #expect(WorkoutFlow.timedSidePartner([O(("side", S("L"))), O(("side", S("R")))], 0, timed: false) == nil)
    }
}
