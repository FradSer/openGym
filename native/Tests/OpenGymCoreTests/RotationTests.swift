import Foundation
import Testing
@testable import OpenGymCore

private typealias Doc = [String: JSONValue]
private func O(_ pairs: (String, JSONValue)...) -> Doc { Doc(uniqueKeysWithValues: pairs) }
private func S(_ text: String) -> JSONValue { .string(text) }
private func N(_ value: Double) -> JSONValue { .number(value) }
private func B(_ value: Bool) -> JSONValue { .bool(value) }
private func A(_ values: [JSONValue]) -> JSONValue { .array(values) }

/// frontend/src/lib/rotation.test.js. `today` and `now` are passed straight into the functions
/// under test, so none of this needs the system clock.
struct RotationTests {
    private let routines: JSONValue = .array([
        O(("id", S("a")), ("name", S("A"))), O(("id", S("b")), ("name", S("B"))),
        O(("id", S("c")), ("name", S("C"))), O(("id", S("own")), ("name", S("Core"))),
    ].map(JSONValue.object))
    private let today = "2026-09-12"
    /// 2026-09-12T10:00:00Z.
    private let now = 1_789_207_200_000.0

    private func state(_ overrides: (String, JSONValue)...) -> Doc {
        var d: Doc = O(("routines", routines), ("workouts", A([])), ("week", .object([:])),
                       ("dayPlan", .object([:])), ("queue", .null), ("rotation", .null))
        for (key, value) in overrides { d[key] = value }
        return d
    }
    /// A finished workout on routine `id`, dated `d`. `start` defaults comfortably before `now`
    /// so a fixture sitting exactly on a new pass's `since` cannot mask an off-by-one.
    private func w(_ id: String, _ d: String, start: Double? = nil) -> Doc {
        O(("id", S("w-" + id + d)), ("d", S(d)), ("start", N(start ?? now - 1000)),
          ("routineIds", A([S(id)])), ("routineId", S(id)),
          ("name", S(["a": "A", "b": "B", "c": "C", "own": "Core"][id] ?? id)), ("entries", A([])))
    }
    private func pass(_ ids: [String], _ overrides: (String, JSONValue)...) -> JSONValue {
        var q = O(("ids", A(ids.map(S))), ("since", N(now - 86_400_000)), ("startsOn", S("2026-09-10")), ("label", S("Rotation")))
        for (key, value) in overrides { q[key] = value }
        return .object(q)
    }
    private func rotation(_ sequence: [String], id: String? = "r1", label: String = "My split", at: Double? = nil) -> JSONValue {
        var r = O(("id", id.map(S) ?? .null), ("sequence", A(sequence.map(S))), ("label", S(label)))
        if let at { r["at"] = N(at) }
        return .object(r)
    }
    private func managed(_ ids: [String], _ workouts: [Doc], rotation: JSONValue? = nil,
                         queue: JSONValue? = nil, dayPlan: Doc = [:]) -> Doc {
        state(("rotation", rotation ?? self.rotation(["a", "b", "c"])),
              ("queue", queue ?? pass(ids, ("rotationId", S("r1")))),
              ("workouts", A(workouts.map(JSONValue.object))),
              ("dayPlan", .object(dayPlan)))
    }
    private func ids(_ s: Doc) -> [String] { s["queue"]?.object?["ids"]?.array?.compactMap(\.string) ?? [] }
    private func push(_ s: inout Doc, _ workout: Doc) {
        s["workouts"] = .array((s["workouts"]?.array ?? []) + [.object(workout)])
    }

    // MARK: - Refilling a completed managed pass

    @Test func completedInOrderRefillsInTheSameOrderStartingTomorrow() {
        var s = managed(["a", "b", "c"], [w("a", "2026-09-10"), w("b", "2026-09-11"), w("c", today)])
        #expect(Rotation.refillAfter(&s, w: w("c", today), today: today, now: now))
        #expect(s["queue"]?.object == O(("ids", A([S("a"), S("b"), S("c")])), ("since", N(now)), ("startsOn", S("2026-09-13")),
                                        ("label", S("My split")), ("rotationId", S("r1"))))
    }

    @Test func theRoutineThatClosedThePassIsTheOneTheNextPassEndsWith() {
        var s = managed(["a", "b", "c"], [w("c", "2026-09-10"), w("a", "2026-09-11"), w("b", today)])
        #expect(Rotation.refillAfter(&s, w: w("b", today), today: today, now: now))
        #expect(ids(s) == ["c", "a", "b"])
        // A merged session credits every matching item; the last one in slot order sets the next pass.
        let merged = O(("id", S("m")), ("d", S(today)), ("start", N(now - 1000)), ("routineIds", A([S("a"), S("b")])), ("routineId", S("a")), ("name", S("A + B")), ("entries", A([])))
        var m = managed(["c", "a", "b"], [w("c", "2026-09-10"), merged])
        #expect(Rotation.refillAfter(&m, w: merged, today: today, now: now))
        #expect(ids(m) == ["c", "a", "b"])
    }

    @Test func anIncompletePassOrSomeoneElsesQueueIsLeftAlone() {
        let last = w("a", today)
        var open = managed(["a", "b", "c"], [last])
        #expect(!Rotation.refillAfter(&open, w: last, today: today, now: now))
        #expect(open["queue"]?.object?["since"]?.number == now - 86_400_000)
        // A queue without a matching rotationId is a planner's pass: never rewritten.
        var planner = managed(["a", "b"], [w("a", "2026-09-11"), w("b", today)], rotation: .object(O(("id", S("r1")), ("sequence", A([S("a"), S("b")])), ("label", S("My split")))), queue: pass(["a", "b"], ("label", S("US W1"))))
        #expect(!Rotation.refillAfter(&planner, w: w("b", today), today: today, now: now))
        #expect(planner["queue"]?.object?["rotationId"] == nil)
        #expect(planner["queue"]?.object?["since"]?.number == now - 86_400_000)
        // A queue and a rotation both missing their ids never match by accident.
        var noIDs = managed(["a", "b"], [w("a", "2026-09-11"), w("b", today)], rotation: .object(O(("sequence", A([S("a"), S("b")])), ("label", S("My split")))), queue: pass(["a", "b"]))
        #expect(!Rotation.refillAfter(&noIDs, w: w("b", today), today: today, now: now))
        // A managed pass that no longer matches its rotation waits for the editor.
        var stale = managed(["a", "b"], [w("a", "2026-09-11"), w("b", today)])
        #expect(!Rotation.refillAfter(&stale, w: w("b", today), today: today, now: now))
        // There is no queue to refill without one.
        var none = state()
        #expect(!Rotation.refillAfter(&none, w: w("a", today), today: today, now: now))
    }

    @Test func theNextPassStartsAfterTheLatestWorkoutThatCouldCreditTheOldOne() {
        // A backfilled finish dated before other logged workouts still starts after them.
        let backfilled = w("c", "2026-09-08")
        var s = managed(["a", "b", "c"], [w("a", "2026-09-10"), w("b", "2026-09-11"), backfilled])
        #expect(Rotation.refillAfter(&s, w: backfilled, today: today, now: now))
        #expect(s["queue"]?.object?["startsOn"]?.string == today)
        // A workout logged with a clock ahead of now does not re-credit the new pass.
        let last = w("c", today)
        let skewed = w("a", "2026-09-11", start: now + 5 * 60_000)
        var ahead = managed(["a", "b", "c"], [skewed, w("b", "2026-09-11"), last])
        #expect(Rotation.refillAfter(&ahead, w: last, today: today, now: now))
        #expect(WorkoutFlow.queueRemaining(ahead, today: today) == ["a", "b", "c"])
        #expect(WorkoutFlow.queueView(ahead, today: today)?.waiting == true)
        // A workout dated years ahead does not park the next pass on that date.
        let stray = w("a", "2099-01-01", start: 4_070_944_800_000)
        var years = managed(["a", "b", "c"], [stray, w("b", "2026-09-11"), last])
        #expect(Rotation.refillAfter(&years, w: last, today: today, now: now))
        #expect(years["queue"]?.object?["startsOn"]?.string == "2026-09-13")
        #expect(WorkoutFlow.queueRemaining(years, today: today) == ["a", "b", "c"])
        let later = ["a", "b", "c"].map { w($0, "2099-01-01", start: 4_070_944_800_000) }
        var all = managed(["a", "b", "c"], later)
        #expect(Rotation.refillAfter(&all, w: later[2], today: today, now: now))
        #expect(all["queue"]?.object?["startsOn"]?.string == today)
        // A workout dated tomorrow, from a device in a time zone ahead, still sets the boundary.
        var tomorrow = managed(["a", "b", "c"], [w("a", "2026-09-13", start: now - 3_600_000), w("b", "2026-09-11"), last])
        #expect(Rotation.refillAfter(&tomorrow, w: last, today: today, now: now))
        #expect(tomorrow["queue"]?.object?["startsOn"]?.string == "2026-09-14")
        #expect(WorkoutFlow.queueRemaining(tomorrow, today: "2026-09-14") == ["a", "b", "c"])
    }

    @Test func refillKeepsTheDaysPlannedAheadAndUsesTheRotationsOwnLabel() {
        let last = w("c", today)
        var s = managed(["a", "b", "c"], [w("a", "2026-09-10"), w("b", "2026-09-11"), last],
                        dayPlan: ["2026-09-13": S("a"), "2026-09-14": S("c"), "2026-09-09": S("b")])
        #expect(Rotation.refillAfter(&s, w: last, today: today, now: now))
        #expect(s["dayPlan"]?.object == ["2026-09-13": S("a"), "2026-09-14": S("c"), "2026-09-09": S("b")])
        // An adopted pass's planner name must not repeat on every pass after it.
        var adopted = managed(["a", "b", "c"], [w("a", "2026-09-10"), w("b", "2026-09-11"), last],
                              rotation: .object(O(("id", S("r1")), ("sequence", A([S("a"), S("b"), S("c")])), ("label", S("Rotation")))),
                              queue: pass(["a", "b", "c"], ("rotationId", S("r1")), ("label", S("US W1"))))
        #expect(Rotation.refillAfter(&adopted, w: last, today: today, now: now))
        #expect(adopted["queue"]?.object?["label"]?.string == "Rotation")
    }

    // MARK: - Redoing a session restarts the pass from it

    /// The pass began 09-10; a was done 09-10, b 09-11, c is still to do.
    private func running(_ overrides: (String, JSONValue)...) -> Doc {
        var s = managed(["a", "b", "c"], [w("a", "2026-09-10", start: now - 2 * 86_400_000), w("b", "2026-09-11", start: now - 86_400_000 + 3_600_000)])
        for (key, value) in overrides { s[key] = value }
        return s
    }
    private func finish(_ s: inout Doc, _ workout: Doc) -> Bool {
        push(&s, workout)
        return Rotation.restartOnRedo(&s, w: workout, today: today)
    }

    @Test func aRedoOfADoneSessionStartsThePassFromIt() {
        var s = running(("dayPlan", .object(["2026-09-14": S("c"), "2026-09-15": S("a")])))
        let redo = w("a", today, start: now)
        #expect(finish(&s, redo))
        #expect(s["queue"]?.object == O(("ids", A([S("a"), S("b"), S("c")])), ("since", N(now)), ("startsOn", S(today)),
                                        ("label", S("My split")), ("rotationId", S("r1")), ("strict", B(true))))
        // This workout counts for a, nothing from the old pass does.
        #expect(WorkoutFlow.queueRemaining(s, today: today) == ["b", "c"])
        #expect(s["dayPlan"]?.object == ["2026-09-14": S("c"), "2026-09-15": S("a")])
        #expect(!Rotation.refillAfter(&s, w: redo, today: today, now: now))
        // Redoing b begins the pass at b; several redone at once begin at the earliest in
        // sequence order.
        var atB = running()
        #expect(finish(&atB, w("b", today, start: now)))
        #expect(ids(atB) == ["b", "c", "a"])
        var both = running()
        var merged = w("b", today, start: now); merged["routineIds"] = A([S("b"), S("a")]); merged["name"] = S("B + A")
        #expect(finish(&both, merged))
        #expect(ids(both) == ["a", "b", "c"])
        #expect(WorkoutFlow.queueRemaining(both, today: today) == ["c"])
    }

    @Test func onlyARedoRestartsThePass() {
        // A session still to do only credits.
        var s = running()
        let before = s["queue"]
        #expect(!finish(&s, w("c", today, start: now)))
        #expect(s["queue"] == before)
        // A backdated redo older than a workout of the pass started later only credits.
        var backdated = running()
        #expect(!finish(&backdated, w("a", "2026-09-10", start: now - 86_400_000)))
        #expect(ids(backdated) == ["a", "b", "c"])
        // A planner's queue, a loop with rest days and a pass that no longer matches its
        // rotation are left alone.
        var planner = running(("queue", pass(["a", "b", "c"])))
        #expect(!finish(&planner, w("a", today, start: now)))
        var loop = running(("rotation", .object(O(("id", S("r1")), ("sequence", A([S("a"), S("b"), S("c"), S("rest")])), ("label", S("My split")), ("at", N(0))))))
        #expect(!finish(&loop, w("a", today, start: now)))
        var stale = running(("queue", pass(["a", "b"], ("rotationId", S("r1")))))
        #expect(!finish(&stale, w("a", today, start: now)))
    }

    // MARK: - Starting and stopping a pass

    @Test func startNewPassStartsNowAndNothingLoggedBeforeCounts() {
        var stale = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))),
                          ("workouts", A([w("a", "2026-09-10"), w("b", "2026-09-10")].map(JSONValue.object))))
        #expect(Rotation.startNewPass(&stale, today: today, now: now))
        #expect(stale["queue"]?.object?["startsOn"]?.string == today)
        #expect(stale["queue"]?.object?["since"]?.number == now)
        #expect(stale["queue"]?.object?["strict"]?.bool == true)
        // A logged today, then "Start new pass": the pass does not wait for tomorrow, and A
        // logged earlier today does not read as done by its name.
        var fresh = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))),
                          ("workouts", A([w("a", today)].map(JSONValue.object))))
        #expect(Rotation.startNewPass(&fresh, today: today, now: now))
        #expect(fresh["queue"]?.object?["startsOn"]?.string == today)
        #expect(WorkoutFlow.queueView(fresh, today: today)?.waiting == false)
        #expect(WorkoutFlow.queueView(fresh, today: today)?.items.map(\.state) == ["next", "later"])
        #expect(WorkoutFlow.queueNext(fresh, iso: today, today: today) == "a")
        // A session done after the start moment counts as usual.
        push(&fresh, w("a", today, start: now + 60_000))
        #expect(WorkoutFlow.queueView(fresh, today: today)?.items.map(\.state) == ["done", "next"])
    }

    @Test func startNewPassDuringARunningWorkoutKeepsThatWorkoutInThePass() {
        var s = state(("rotation", rotation(["a", "b", "c"])), ("queue", pass(["a", "b", "c"], ("rotationId", S("r1")))))
        s["active"] = .object(O(("id", S("live")), ("d", S(today)), ("start", N(now - 600_000)), ("routineIds", A([S("a")])), ("name", S("A")), ("entries", A([]))))
        #expect(Rotation.startNewPass(&s, today: today, now: now))
        #expect(s["queue"]?.object?["since"]?.number == now - 600_000)
        var finished = s["active"]!.object!; finished["end"] = N(now + 60_000)
        s["workouts"] = .array([.object(finished)]); s["active"] = .null
        #expect(WorkoutFlow.queueView(s, today: today)?.items.map(\.state) == ["done", "next", "later"])
        // A past-workout backfill is not a running session: the strict start stays now.
        var b = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))))
        b["active"] = .object(O(("id", S("bf")), ("d", S("2026-09-11")), ("start", N(now - 86_400_000)), ("routineIds", A([S("a")])), ("backfill", .object(O(("durationMin", N(60)))))))
        #expect(Rotation.startNewPass(&b, today: today, now: now))
        #expect(b["queue"]?.object?["since"]?.number == now)
        // Without a rotation, or with one whose every routine is gone, nothing starts.
        var none = state(); none["rotation"] = .null
        #expect(!Rotation.startNewPass(&none, today: today, now: now))
        var gone = state(("rotation", rotation(["rest", "gone"])))
        #expect(!Rotation.startNewPass(&gone, today: today, now: now))
    }

    @Test func startNewPassAndStopPassSweepTheOldPasssFuturePins() {
        var s = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))),
                      ("dayPlan", .object(["2026-09-13": S("b"), "2026-09-11": S("a")])))
        #expect(Rotation.startNewPass(&s, today: today, now: now))
        // Dated before today: left alone, already stale on its own.
        #expect(s["dayPlan"]?.object == ["2026-09-11": S("a")])
        // A date given several routines loses the swept session and keeps the rest.
        var multi = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))),
                          ("dayPlan", .object(["2026-09-13": S("a"), "2026-09-11": S("a")])),
                          ("dayPlanIds", .object(["2026-09-13": A([S("a"), S("own")])])))
        #expect(Rotation.startNewPass(&multi, today: today, now: now))
        #expect(multi["dayPlan"]?.object == ["2026-09-13": S("own"), "2026-09-11": S("a")])
        #expect(multi["dayPlanIds"] == nil)
        // Stopping clears the queue and its future pins, and leaves the saved sequence alone.
        var stop = state(("rotation", rotation(["a", "b"])), ("queue", pass(["a", "b"], ("rotationId", S("r1")))),
                         ("dayPlan", .object(["2026-09-13": S("a"), "2026-09-10": S("b")])))
        Rotation.stopPass(&stop, today: today)
        #expect(stop["queue"] == .null)
        #expect(stop["rotation"]?.object == O(("id", S("r1")), ("sequence", A([S("a"), S("b")])), ("label", S("My split"))))
        #expect(stop["dayPlan"]?.object == ["2026-09-10": S("b")])
        // Nothing to stop: the day plan is not this pass's business.
        var idle = state(("dayPlan", .object(["2026-09-13": S("a")])))
        Rotation.stopPass(&idle, today: today)
        #expect(idle["queue"] == .null)
        #expect(idle["dayPlan"]?.object == ["2026-09-13": S("a")])
    }

    // MARK: - Rest days and repeats (#536)

    @Test func segmentsSplitAtRestsAndRepeats() {
        let seq = ["a", "b", "c", "rest", "b", "a", "rest", "rest"]
        #expect(Rotation.segmentAt(seq, at: 0) == .init(start: 0, ids: ["a", "b", "c"], rest: 1, next: 4))
        #expect(Rotation.segmentAt(seq, at: 4) == .init(start: 4, ids: ["b", "a"], rest: 2, next: 0))
        #expect(Rotation.segmentAt(["a", "b", "c", "b", "a"], at: 0)?.ids == ["a", "b", "c"])
        #expect(Rotation.segmentAt(["a", "b", "c", "b", "a"], at: 3) == .init(start: 3, ids: ["b", "a"], rest: 0, next: 0))
        #expect(Rotation.segmentAt(["rest", "a", "b"], at: 0) == .init(start: 1, ids: ["a", "b"], rest: 1, next: 1))
        #expect(Rotation.segmentAt(["a", "a"], at: 0) == .init(start: 0, ids: ["a"], rest: 0, next: 1))
        #expect(Rotation.segmentAt(["rest"], at: 0) == nil)
        #expect(Rotation.isSimpleSequence(["a", "b", "c"]))
        #expect(!Rotation.isSimpleSequence(["a", "b", "a"]))
        #expect(!Rotation.isSimpleSequence(["a", "rest", "b"]))
        #expect(Rotation.sequenceOf(state(("rotation", rotation(["a", "rest", "gone", "b"])))) == ["a", "rest", "b"])
        #expect(Rotation.sequenceOf(state(("rotation", rotation(["rest", "gone"])))).isEmpty)
        #expect(Rotation.rotationIds(state(("rotation", rotation(["a", "a", "rest", "gone", "b"])))) == ["a", "b"])
    }

    /// A loop with rest days, its pass written the way a start would have written it.
    private func loop(_ sequence: [String], at: Double, pass ids: [String], since: Double? = nil, startsOn: String = "2026-09-10") -> Doc {
        state(("scheduleMode", S("rotation")), ("rotation", rotation(sequence, label: "Loop", at: at)),
              ("queue", pass(ids, ("rotationId", S("r1")), ("label", S("Loop")), ("since", N(since ?? now - 86_400_000)), ("startsOn", S(startsOn)))))
    }

    @Test func aRestDayAfterASegmentPushesTheNextOneBack() {
        var s = loop(["a", "b", "rest", "c"], at: 0, pass: ["a", "b"], since: now - 2 * 86_400_000, startsOn: "2026-09-11")
        let a = w("a", "2026-09-11", start: now - 2 * 86_400_000 + 1000), b = w("b", today)
        s["workouts"] = .array([a, b].map(JSONValue.object))
        s["dayPlan"] = .object(["2026-09-15": S("a")])
        #expect(Rotation.refillAfter(&s, w: b, today: today, now: now))
        #expect(ids(s) == ["c"])
        #expect(s["queue"]?.object?["startsOn"]?.string == "2026-09-14")
        #expect(s["rotation"]?.object?["at"]?.number == 3)
        #expect(s["dayPlan"]?.object == ["2026-09-15": S("a")])
        // The day in between has no session.
        #expect(WorkoutFlow.queueView(s, today: "2026-09-13")?.waiting == true)
        #expect(WorkoutFlow.queueNext(s, iso: "2026-09-13", today: "2026-09-13") == nil)
        #expect(WorkoutFlow.queueNext(s, iso: "2026-09-14", today: "2026-09-14") == "c")
        // Round the end: the rest before c was the only one, so a, b follow c straight away.
        let c = w("c", "2026-09-14", start: now + 2 * 86_400_000)
        push(&s, c)
        #expect(Rotation.refillAfter(&s, w: c, today: "2026-09-14", now: now + 2 * 86_400_000))
        #expect(ids(s) == ["a", "b"])
        #expect(s["queue"]?.object?["startsOn"]?.string == "2026-09-15")
        // Two rest days in a row push it two days.
        var two = loop(["a", "rest", "rest", "b"], at: 0, pass: ["a"], since: now - 1000, startsOn: today)
        let only = w("a", today, start: now)
        two["workouts"] = .array([.object(only)])
        #expect(Rotation.refillAfter(&two, w: only, today: today, now: now + 1))
        #expect(ids(two) == ["b"])
        #expect(two["queue"]?.object?["startsOn"]?.string == "2026-09-15")
        // A refill only takes a pass that is the segment at `at`; a mismatch waits for the editor.
        var mismatch = loop(["a", "b", "rest", "c"], at: 0, pass: ["c"], since: now - 1, startsOn: today)
        let wc = w("c", today, start: now)
        mismatch["workouts"] = .array([.object(wc)])
        #expect(!Rotation.refillAfter(&mismatch, w: wc, today: today, now: now + 1))
        // Starting the loop over begins at the first segment, strict.
        var over = loop(["a", "b", "rest", "c"], at: 3, pass: ["c"])
        #expect(Rotation.startNewPass(&over, today: today, now: now + 5))
        #expect(over["rotation"]?.object?["at"]?.number == 0)
        #expect(ids(over) == ["a", "b"])
        #expect(over["queue"]?.object?["strict"]?.bool == true)
    }

    // MARK: - The repository's finish path

    /// Given a push/pull/legs rotation this app manages; When push is finished; Then the queue
    /// names pull next. When legs and then pull are finished too; Then the pass is complete and
    /// the queue holds the next pass, starting tomorrow and ending with pull. A planner's queue
    /// is never rewritten, and a session redone starts the pass over from it.
    @Test func finishingASessionAdvancesTheAppManagedQueue() throws {
        func makeRepo(rotationId: String?) throws -> WorkoutRepository {
            let repo = try EditingTests().repository()
            let exercise = JSONValue.object(O(("id", S("0025")), ("sets", N(1)), ("reps", N(8)), ("weight", N(20))))
            let routines = ["push", "pull", "legs"].map { id in
                JSONValue.object(O(("id", S(id)), ("name", S(id.capitalized)), ("ex", .array([exercise]))))
            }
            try repo.setValue(key: "routines", value: .array(routines))
            var queue = O(("ids", A(["push", "pull", "legs"].map(S))), ("since", N(now - 86_400_000)), ("startsOn", S("2026-09-10")), ("label", S("Week 1")))
            if let rotationId { queue["rotationId"] = S(rotationId) }
            try repo.setValue(key: "queue", value: .object(queue))
            try repo.setValue(key: "rotation", value: .object(O(("id", S("r1")), ("sequence", A(["push", "pull", "legs"].map(S))), ("label", S("My split")))))
            return repo
        }
        func finish(_ repo: WorkoutRepository, _ id: String, at seconds: Double) throws {
            let started = Date(timeIntervalSince1970: seconds)
            try repo.startRoutine(id: id, now: started)
            try repo.completeActiveSet(entryIndex: 0, setIndex: 0, now: started.addingTimeInterval(60))
            try repo.finishRecordedWorkout(now: started.addingTimeInterval(120))
        }
        let repo = try makeRepo(rotationId: "r1")
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try finish(repo, "push", at: now / 1000 - 3600)
        var raw = repo.state.backup.raw
        #expect(WorkoutFlow.queueNext(raw, iso: today, today: today) == "pull")
        #expect(WorkoutFlow.queueView(raw, today: today)?.items.map(\.state) == ["done", "next", "later"])
        try finish(repo, "legs", at: now / 1000 - 2700)
        // Slot order, not the order they were trained in: pull is still the next one.
        #expect(WorkoutFlow.queueNext(repo.state.backup.raw, iso: today, today: today) == "pull")
        try finish(repo, "pull", at: now / 1000 - 1800)
        raw = repo.state.backup.raw
        // Closed by pull: the next pass ends with it and starts the day after the finish.
        #expect(WorkoutFlow.queueOf(raw)?.ids == ["legs", "push", "pull"])
        #expect(WorkoutFlow.queueOf(raw)?.startsOn == "2026-09-13")
        #expect(WorkoutFlow.queueOf(raw)?.label == "My split")
        #expect(WorkoutFlow.queueNext(raw, iso: today, today: today) == nil)
        #expect(WorkoutFlow.queueView(raw, today: today)?.waiting == true)
        #expect(WorkoutFlow.queueNext(raw, iso: "2026-09-13", today: "2026-09-13") == "legs")
        #expect(try WorkoutRepository(fileURL: repo.fileURL).state.backup.raw["queue"] == raw["queue"])

        // A planner's queue completes and waits for its writer.
        let planner = try makeRepo(rotationId: nil)
        defer { try? FileManager.default.removeItem(at: planner.fileURL.deletingLastPathComponent()) }
        for (index, id) in ["push", "pull", "legs"].enumerated() {
            try finish(planner, id, at: now / 1000 - 3600 + Double(index) * 600)
        }
        let untouched = planner.state.backup.raw
        #expect(WorkoutFlow.queueOf(untouched)?.ids == ["push", "pull", "legs"])
        #expect(WorkoutFlow.queueOf(untouched)?.since == now - 86_400_000)
        #expect(WorkoutFlow.queueView(untouched, today: today)?.complete == true)

        // A session redone starts the pass over from it, strict from that workout.
        let again = try makeRepo(rotationId: "r1")
        defer { try? FileManager.default.removeItem(at: again.fileURL.deletingLastPathComponent()) }
        try finish(again, "push", at: now / 1000 - 7200)
        try finish(again, "pull", at: now / 1000 - 3600)
        try finish(again, "push", at: now / 1000 - 60)
        let restarted = again.state.backup.raw
        #expect(WorkoutFlow.queueOf(restarted)?.ids == ["push", "pull", "legs"])
        #expect(WorkoutFlow.queueOf(restarted)?.strict == true)
        #expect(WorkoutFlow.queueOf(restarted)?.startsOn == today)
        #expect(WorkoutFlow.queueOf(restarted)?.since == (now / 1000 - 60) * 1000)
        #expect(WorkoutFlow.queueRemaining(restarted, today: today) == ["pull", "legs"])
    }
}
