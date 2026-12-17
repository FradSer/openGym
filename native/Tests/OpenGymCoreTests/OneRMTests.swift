import Foundation
import Testing
@testable import OpenGymCore

struct OneRMTests {
    // JSON builders
    private func obj(_ pairs: [(String, JSONValue)]) -> JSONValue { .object(dict(pairs)) }
    private func dict(_ pairs: [(String, JSONValue)]) -> [String: JSONValue] { Dictionary(uniqueKeysWithValues: pairs) }
    private func set(_ w: Double, _ r: Double, _ done: Bool) -> JSONValue {
        obj([("w", .number(w)), ("r", .number(r)), ("done", .bool(done))])
    }
    private func entry(_ id: String, _ sets: [JSONValue]) -> [String: JSONValue] {
        dict([("id", .string(id)), ("sets", .array(sets))])
    }
    private func ex(_ id: String, _ sets: [JSONValue]) -> JSONValue { .object(entry(id, sets)) }
    private func workout(_ d: String, _ start: Double?, _ entries: [JSONValue]) -> JSONValue {
        var pairs: [(String, JSONValue)] = [("d", .string(d)), ("entries", .array(entries))]
        if let s = start { pairs.append(("start", .number(s))) }
        return obj(pairs)
    }

    // estimate1RM
    @Test func singleRepIsAMeasurementNotAnEstimate() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 1) == 100)
        #expect(OneRM.estimate1RM(weight: 100, reps: 1, formula: "weighted", rir: 0) == 100)
    }

    @Test func epleyMatchesHandCalculationAndRoundsToOneDecimal() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5) == 116.7)   // 100 * (1 + 5/30)
        #expect(OneRM.estimate1RM(weight: 101.25, reps: 7) == 124.9)
    }

    @Test func refusesRepCapAndInvalidInput() {
        #expect(OneRM.estimate1RM(weight: 100, reps: Double(OneRM.repCap)) != nil)
        let refused: [(Double?, Double?)] = [(100, Double(OneRM.repCap + 1)), (0, 5), (-100, 5), (100, 0), (100, -3),
                                             (nil, 5), (100, nil), (Double.nan, 5), (Double.infinity, 5)]
        for (w, r) in refused { #expect(OneRM.estimate1RM(weight: w, reps: r) == nil) }
    }

    @Test func allSevenFormulasMatchHandCalculation() {
        let expected: [String: Double] = ["brzycki": 112.5, "lombardi": 117.5, "oconner": 112.5, "mayhew": 119,
                                          "wathan": 116.6, "lander": 113.7,
                                          // Unknown names read as the default, so a newer device cannot break history.
                                          "nope": 116.7, "toString": 116.7]
        for (name, value) in expected { #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: name) == value) }
    }

    // weighted ensemble
    @Test func weightedEstimateIsTheUnroundedBlend() {
        #expect(abs(OneRM.weightedEstimate(100, 1) - 102.1590655520125) < 1e-9)
        #expect(abs(OneRM.weightedEstimate(100, 15) - 148.91986477004733) < 1e-9)
    }

    @Test func weightedEstimate1RMAndItsCap() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted") == 115.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 15, formula: "weighted") == 148.9)
        #expect(OneRM.estimate1RM(weight: 100, reps: Double(OneRM.weightedRepCap + 1), formula: "weighted") == nil)
        // The blend accepts more reps than a single formula does.
        #expect(OneRM.estimate1RM(weight: 100, reps: 13, formula: "epley") == nil)
    }

    @Test func weightedRIRFeedsEffectiveReps() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: 2) == 121.9)
        // 13 reps + RIR 3 = 16 > weighted cap
        #expect(OneRM.estimate1RM(weight: 100, reps: 13, formula: "weighted", rir: 3) == nil)
        // Negative RIR is ignored; individual formulas ignore RIR entirely.
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: -1) == 115.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "epley", rir: 2) == 116.7)
    }

    @Test func nonFiniteRIRMatchesJSNumberCoercion() {
        // JS Number(rir) >= 0: NaN fails (ignored), Infinity passes and overflows the cap.
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: .nan) == 115.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: .infinity) == nil)
        // A single rep still reads as a measurement whatever the invalid RIR.
        #expect(OneRM.estimate1RM(weight: 100, reps: 1, formula: "epley", rir: .nan) == 100)
        #expect(OneRM.estimate1RM(weight: 100, reps: 1, formula: "epley", rir: .infinity) == 100)
    }

    // bestSetOf
    @Test func bestSetPicksHighestEstimateNotHeaviestSet() {
        let e = dict([("sets", .array([set(100, 5, true), set(110, 3, true), set(120, 1, true)]))])
        #expect(OneRM.bestSetOf(e) == OneRM.BestSet(est: 121, w: 110, r: 3))
    }

    @Test func bestSetIgnoresUndoneSetsAndTopW() {
        #expect(OneRM.bestSetOf(dict([("sets", .array([set(100, 5, true), set(200, 5, false)]))]))?.w == 100)
        #expect(OneRM.bestSetOf(dict([("topW", .number(200)), ("sets", .array([set(100, 5, true)]))]))?.est == 116.7)
    }

    @Test func bestSetDropsCardioTimedAndEmptyEntries() {
        let dropped: [[String: JSONValue]] = [
            dict([("sets", .array([obj([("min", .number(20)), ("speed", .number(9)), ("done", .bool(true))])]))]),
            dict([("sets", .array([obj([("sec", .number(60)), ("w", .number(20)), ("done", .bool(true))])]))]),
            dict([("sets", .array([]))]),
            [:],
            // An explicit time target excludes a row that otherwise carries w and r.
            dict([("target", obj([("mode", .string("time"))])),
                  ("sets", .array([obj([("sec", .number(60)), ("w", .number(200)), ("r", .number(5)), ("done", .bool(true))])]))]),
        ]
        for entry in dropped { #expect(OneRM.bestSetOf(entry) == nil) }
    }

    @Test func bestSetSkipsWarmupsAndReadsOnlyMainWeightReps() {
        let warmup = dict([("sets", .array([
            obj([("w", .number(20)), ("r", .number(8)), ("done", .bool(true)), ("warmup", .bool(true))]),
            set(80, 5, true)]))])
        #expect(OneRM.bestSetOf(warmup)?.est == 93.3)
        // A drop-set or rest-pause row counts only its main weight and reps.
        for (type, extra, w, r, est) in [("dropset", "drops", 100.0, 5.0, 116.7), ("restpause", "clusters", 60.0, 8.0, 76.0)] {
            let entry = dict([("sets", .array([obj([
                ("type", .string(type)), ("w", .number(w)), ("r", .number(r)), ("done", .bool(true)),
                (extra, .array([obj([("w", .number(80)), ("r", .number(5))])]))])]))])
            #expect(OneRM.bestSetOf(entry)?.est == est)
        }
        // A planned rest-pause total above REP_CAP is refused like any high-rep set.
        #expect(OneRM.bestSetOf(dict([("sets", .array([set(60, 20, true)]))])) == nil)
    }

    /// A per-side row: the left limb ticked off, the right one not.
    private var sideEntry: [String: JSONValue] {
        dict([("id", .string("bench")), ("target", obj([("mode", .string("reps")), ("side", .bool(true))])),
              ("sets", .array([obj([
                  ("w", .number(100)), ("r", .number(10)), ("done", .bool(false)),
                  ("sides", obj([("L", obj([("w", .number(100)), ("r", .number(5)), ("done", .bool(true))])),
                                 ("R", obj([("w", .number(90)), ("r", .number(5)), ("done", .bool(false))]))]))])]))])
    }

    @Test func bestSetEstimatesEachCompletedPerSideLimb() {
        #expect(OneRM.bestSetOf(sideEntry) == OneRM.BestSet(est: 116.7, w: 100, r: 5))
    }

    @Test func assistedExercisesProduceNoEstimate() {
        let e = entry("assist", [set(100, 5, true)])
        #expect(OneRM.bestSetOf(e, assistedIDs: ["assist"]) == nil)
        #expect(OneRM.bestSetOf(e)?.est == 116.7)
        #expect(OneRM.bestSetOf(dict([("assisted", .bool(true)), ("sets", .array([set(100, 5, true)]))])) == nil)
    }

    // series / best / record
    private var historyState: [String: JSONValue] {
        ["workouts": .array([
            workout("2026-01-01", 1, [ex("bench", [set(80, 5, true)])]),
            workout("2026-01-08", 2, [ex("squat", [set(100, 5, true)])]),
            workout("2026-01-15", 3, [ex("bench", [set(90, 5, true), set(90, 3, false)])]),
            workout("2026-01-22", 4, [ex("bench", [set(85, 5, true)])]),
            workout("2026-01-29", 5, [ex("run", [obj([("min", .number(30)), ("speed", .number(10)), ("done", .bool(true))])])]),
        ])]
    }

    @Test func seriesIsChronologicalWithOnePointPerWorkout() {
        #expect(OneRM.e1rmSeries(historyState, exerciseID: "bench") == [
            OneRM.Point(t: 1, d: "2026-01-01", y: 93.3, w: 80, r: 5),
            OneRM.Point(t: 3, d: "2026-01-15", y: 105, w: 90, r: 5),
            OneRM.Point(t: 4, d: "2026-01-22", y: 99.2, w: 85, r: 5)])
    }

    @Test func best1RMReportsTheSetAndDateBehindIt() {
        #expect(OneRM.best1RM(historyState, exerciseID: "bench") == OneRM.Point(t: 3, d: "2026-01-15", y: 105, w: 90, r: 5))
        #expect(OneRM.best1RM([:], exerciseID: "bench") == nil)
    }

    @Test func seriesHasNothingForCardioOrUnknownAndTakesStrongestDuplicate() {
        for id in ["run", "nope"] { #expect(OneRM.e1rmSeries(historyState, exerciseID: id).isEmpty) }
        let dup: [String: JSONValue] = ["workouts": .array([
            workout("2026-02-01", 1, [ex("bench", [set(60, 5, true)]), ex("bench", [set(100, 5, true)])])])]
        #expect(OneRM.e1rmSeries(dup, exerciseID: "bench") == [OneRM.Point(t: 1, d: "2026-02-01", y: 116.7, w: 100, r: 5)])
    }

    @Test func perSideAndTimedRowsAreHandledInTheSeries() {
        let state: [String: JSONValue] = ["workouts": .array([workout("2026-02-01", 1, [.object(sideEntry)])])]
        #expect(OneRM.e1rmSeries(state, exerciseID: "bench") == [OneRM.Point(t: 1, d: "2026-02-01", y: 116.7, w: 100, r: 5)])
        let timed: [String: JSONValue] = ["workouts": .array([workout("2026-02-01", 1, [ex("hold", [obj([
            ("sec", .number(60)), ("w", .number(200)), ("r", .number(5)), ("done", .bool(true)), ("mode", .string("time"))])])])])]
        #expect(OneRM.e1rmSeries(timed, exerciseID: "hold").isEmpty)
    }

    @Test func is1RMRecordComparesAgainstPriorHistory() {
        #expect(OneRM.is1RMRecord(historyState, entry: entry("bench", [set(95, 5, true)])) == OneRM.BestSet(est: 110.8, w: 95, r: 5, prev: 105))
        #expect(OneRM.is1RMRecord(historyState, entry: entry("bench", [set(90, 5, true)])) == nil)
        #expect(OneRM.is1RMRecord(historyState, entry: entry("deadlift", [set(140, 3, true)])) == OneRM.BestSet(est: 154, w: 140, r: 3, prev: 0))
        #expect(OneRM.is1RMRecord(historyState, entry: entry("plank", [obj([("sec", .number(90)), ("done", .bool(true))])])) == nil)
        #expect(OneRM.is1RMRecord(historyState, entry: entry("bench", [set(200, 5, false)])) == nil)
    }

    // formula of the profile
    @Test func formulaOfReadsTheProfileDefaultSafely() {
        #expect(OneRM.formulaOf([:]) == "epley")
        #expect(OneRM.formulaOf(["oneRmFormula": .string("toString")]) == "epley")
        #expect(OneRM.formulaOf(["oneRmFormula": .string("brzycki")]) == "brzycki")
        #expect(OneRM.formulaOf(["oneRmFormula": .string("weighted")]) == "weighted")
    }

    @Test func theStoredFormulaDrivesBest1RM() {
        let s = ["workouts": .array([workout("2026-10-01", nil, [ex("x", [set(100, 8, true)])])])] as [String: JSONValue]
        #expect(OneRM.best1RM(s, exerciseID: "x", formula: "epley")?.y == 126.7)
        #expect(OneRM.best1RM(s, exerciseID: "x", formula: "brzycki")?.y == 124.1)
    }

    // workoutAt / assisted series
    @Test func workoutAtUsesStartElseNoonLocalOnItsCalendarDay() {
        #expect(OneRM.workoutAt(dict([("start", .number(0)), ("d", .string("2026-01-01"))])) == 0)
        // Noon local, which survives negative UTC offsets and DST shifts (history.js workoutAt).
        var cal = Calendar(identifier: .gregorian); cal.timeZone = .current
        let noon = cal.date(from: DateComponents(calendar: cal, timeZone: cal.timeZone, year: 2026, month: 3, day: 1, hour: 12))!.timeIntervalSince1970 * 1000
        #expect(OneRM.e1rmSeries(["workouts": .array([workout("2026-03-01", nil, [ex("x", [set(100, 5, true)])])])], exerciseID: "x").first?.t == noon)
        // Neither a start nor a usable day: no timestamp, still an estimate point.
        #expect(OneRM.workoutAt(dict([("d", .string("bad"))])) == nil)
        #expect(OneRM.e1rmSeries(["workouts": .array([obj([("entries", .array([ex("x", [set(100, 5, true)])]))])])], exerciseID: "x").first?.t == nil)
    }

    @Test func assistedSeriesIsEmpty() {
        #expect(OneRM.e1rmSeries(historyState, exerciseID: "bench", assistedIDs: ["bench"]).isEmpty)
    }

    // finish summary records (WorkoutRepository)
    /// A history workout that passes OpenGymBackup.validate (which requires an id).
    private func identifiedWorkout(_ id: String, _ d: String, _ entries: [JSONValue]) -> JSONValue {
        obj([("id", .string(id)), ("d", .string(d)), ("entries", .array(entries))])
    }
    /// A repository holding `json` in a throwaway directory of its own: the active session is
    /// already recorded, so the guarded path can finish it without mutable set edits.
    private func makeRepo(_ json: JSONValue) throws -> WorkoutRepository {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let repo = try WorkoutRepository(fileURL: root.appendingPathComponent("state.json"))
        try repo.replaceState(json.object!)
        return repo
    }

    /// A synthetic repository: history has a 100x5 bench (116.7 Epley); the new session does
    /// 100x8 at the SAME weight (126.7 Epley). That is a heavier estimate with no heavier load,
    /// so it belongs in `e1prs`, never in the weight-PR `prs` id list.
    @Test func finishWritesE1prsForAHigherEstimateAtTheSameWeight() throws {
        let repo = try makeRepo(obj([
            ("workouts", .array([identifiedWorkout("old1", "2026-10-01", [ex("bench", [set(100, 5, true), set(100, 3, false)])])])),
            ("active", obj([
                ("id", .string("new")), ("d", .string("2026-10-08")), ("start", .number(1000)), ("bw", .number(80)),
                ("entries", .array([obj([
                    ("id", .string("bench")), ("unknownEntryField", .string("keep me")),
                    ("sets", .array([obj([
                        ("w", .number(100)), ("r", .number(8)), ("done", .bool(true)),
                        ("at", .number(2000)), ("unknownSetField", .bool(true)),
                    ])])),
                ])])),
            ])),
            ("oneRmFormula", .string("epley")),
        ]))
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        let historyBefore = repo.state.backup.workouts
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        let saved = repo.state.backup.workouts.last!
        // Weight PRs stay a plain array of ids; there is none here (100 vs 100).
        #expect(saved.raw["prs"]?.array == [])
        #expect(saved.raw["e1prs"]?.array == [obj([
            ("id", .string("bench")), ("est", .number(126.7)), ("w", .number(100)), ("r", .number(8)), ("prev", .number(116.7))])])
        // History is untouched; the finished session keeps its bodyweight and the unknown
        // fields on its entries and sets (buildCompletedWorkout preserves those).
        #expect(repo.state.backup.workouts.map(\.raw) == [historyBefore[0].raw, saved.raw])
        #expect(saved.raw["bw"]?.number == 80)
        let savedEntry = saved.raw["entries"]?.array?.first?.object
        #expect(savedEntry?["unknownEntryField"]?.string == "keep me")
        #expect(savedEntry?["sets"]?.array?.first?.object?["unknownSetField"]?.bool == true)
    }

    @Test func finishUsesTheProfileFormulaForE1prsAndSkipsAssistedExercises() throws {
        // brzycki: 100x8 -> 124.1, but history 100x5 -> 112.5. epley would give 126.7 / 116.7.
        let repo = try makeRepo(obj([
            ("workouts", .array([identifiedWorkout("old2", "2026-10-01", [ex("bench", [set(100, 5, true)])])])),
            ("active", obj([
                ("id", .string("new2")), ("d", .string("2026-10-08")), ("start", .number(1000)),
                ("entries", .array([
                    ex("bench", [obj([("w", .number(100)), ("r", .number(8)), ("done", .bool(true)), ("at", .number(2000))])]),
                    ex("0017", [obj([("w", .number(20)), ("r", .number(8)), ("done", .bool(true)), ("at", .number(2000))])]),
                ])),
            ])),
            ("oneRmFormula", .string("brzycki")),
        ]))
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        // 0017 is an assistance machine: no estimate record is fabricated for it.
        #expect(repo.state.backup.workouts.last?.raw["e1prs"]?.array == [obj([
            ("id", .string("bench")), ("est", .number(124.1)), ("w", .number(100)), ("r", .number(8)), ("prev", .number(112.5))])])
    }

    @Test func finishReportsNoRecordsWhenTheEstimateDoesNotBeatHistory() throws {
        let repo = try makeRepo(obj([
            ("workouts", .array([identifiedWorkout("old3", "2026-10-01", [ex("bench", [set(100, 5, true)])])])),
            ("active", obj([
                ("id", .string("new3")), ("d", .string("2026-10-08")), ("start", .number(1000)),
                ("entries", .array([ex("bench", [obj([
                    ("w", .number(90)), ("r", .number(5)), ("done", .bool(true)), ("at", .number(2000))])])])),
            ])),
        ]))
        defer { try? FileManager.default.removeItem(at: repo.fileURL.deletingLastPathComponent()) }
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        // 90x5 (105.0) is below the 116.7 history best: no weight PR, no estimate record.
        let saved = repo.state.backup.workouts.last!.raw
        #expect(saved["prs"]?.array == [])
        #expect(saved["e1prs"]?.array == [])
    }
}
