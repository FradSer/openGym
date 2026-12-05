import Foundation
import Testing
@testable import OpenGymCore

struct OneRMTests {
    // MARK: - JSON builders

    private func obj(_ pairs: [(String, JSONValue)]) -> JSONValue { .object(Dictionary(uniqueKeysWithValues: pairs)) }
    private func dict(_ pairs: [(String, JSONValue)]) -> [String: JSONValue] { Dictionary(uniqueKeysWithValues: pairs) }
    private func row(_ pairs: [(String, JSONValue)]) -> JSONValue { obj(pairs) }
    private func set(_ w: Double, _ r: Double, _ done: Bool) -> JSONValue {
        row([("w", .number(w)), ("r", .number(r)), ("done", .bool(done))])
    }
    private func ex(_ id: String, _ sets: [JSONValue]) -> JSONValue {
        row([("id", .string(id)), ("sets", .array(sets))])
    }
    private func workout(_ d: String, _ start: Double?, _ entries: [JSONValue]) -> JSONValue {
        var pairs: [(String, JSONValue)] = [("d", .string(d)), ("entries", .array(entries))]
        if let s = start { pairs.append(("start", .number(s))) }
        return row(pairs)
    }

    // MARK: - estimate1RM

    @Test func singleRepIsAMeasurementNotAnEstimate() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 1) == 100)
        #expect(OneRM.estimate1RM(weight: 62.5, reps: 1) == 62.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 1, formula: "weighted", rir: 0) == 100)
        #expect(OneRM.estimate1RM(weight: 80, reps: 1, formula: "epley", rir: 0) == 80)
    }

    @Test func epleyMatchesHandCalculationAndRoundsToOneDecimal() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5) == 116.7)   // 100 * (1 + 5/30)
        #expect(OneRM.estimate1RM(weight: 100, reps: 10) == 133.3)
        #expect(OneRM.estimate1RM(weight: 80, reps: 8) == 101.3)
        #expect(OneRM.estimate1RM(weight: 60, reps: 3) == 66)
        #expect(OneRM.estimate1RM(weight: 101.25, reps: 7) == 124.9)
        let v = OneRM.estimate1RM(weight: 100, reps: 3)!
        #expect((v * 10).rounded() == v * 10)
    }

    @Test func refusesRepCapAndInvalidInput() {
        #expect(OneRM.estimate1RM(weight: 100, reps: Double(OneRM.repCap)) != nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: Double(OneRM.repCap + 1)) == nil)
        #expect(OneRM.estimate1RM(weight: 60, reps: 30) == nil)
        #expect(OneRM.estimate1RM(weight: 0, reps: 5) == nil)
        #expect(OneRM.estimate1RM(weight: -100, reps: 5) == nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: 0) == nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: -3) == nil)
        #expect(OneRM.estimate1RM(weight: nil, reps: 5) == nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: nil) == nil)
        #expect(OneRM.estimate1RM(weight: .nan, reps: 5) == nil)
        #expect(OneRM.estimate1RM(weight: .infinity, reps: 5) == nil)
    }

    @Test func allSevenFormulasMatchHandCalculation() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "brzycki") == 112.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "lombardi") == 117.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "oconner") == 112.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "mayhew") == 119)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "wathan") == 116.6)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "lander") == 113.7)
        // Unknown formula names read as the default, so a newer device cannot break history.
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "nope") == 116.7)
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "toString") == 116.7)
    }

    // MARK: - weighted ensemble

    @Test func weightedEstimateIsTheUnroundedBlend() {
        #expect(abs(OneRM.weightedEstimate(100, 1) - 102.1590655520125) < 1e-9)
        #expect(abs(OneRM.weightedEstimate(100, 5) - 115.49170398268998) < 1e-9)
        #expect(abs(OneRM.weightedEstimate(100, 7) - 121.87865332228152) < 1e-9)
        #expect(abs(OneRM.weightedEstimate(100, 10) - 132.16011889820226) < 1e-9)
        #expect(abs(OneRM.weightedEstimate(100, 15) - 148.91986477004733) < 1e-9)
    }

    @Test func weightedEstimate1RMAndItsCap() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted") == 115.5)
        #expect(OneRM.estimate1RM(weight: 100, reps: 1, formula: "weighted") == 100)
        #expect(OneRM.estimate1RM(weight: 100, reps: 8, formula: "weighted") == 125.2)
        #expect(OneRM.estimate1RM(weight: 100, reps: 12, formula: "weighted") == 138.7)
        #expect(OneRM.estimate1RM(weight: 100, reps: 13, formula: "weighted") != nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: 13, formula: "epley") == nil)
        #expect(OneRM.estimate1RM(weight: 100, reps: 15, formula: "weighted") == 148.9)
        #expect(OneRM.estimate1RM(weight: 100, reps: Double(OneRM.weightedRepCap + 1), formula: "weighted") == nil)
    }

    @Test func weightedRIRFeedsEffectiveReps() {
        #expect(OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: 2) == 121.9)
        let withRIR = OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted", rir: 2)!
        let without = OneRM.estimate1RM(weight: 100, reps: 5, formula: "weighted")!
        #expect(withRIR > without)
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

    // MARK: - calculate1RMAccuracy

    @Test func accuracyIsExactAgainstRepCapAndRIR() {
        #expect(OneRM.calculate1RMAccuracy(reps: 1, rir: 0) == 1)
        #expect(OneRM.calculate1RMAccuracy(reps: 2) == 0.89)
        #expect(OneRM.calculate1RMAccuracy(reps: 3) == 0.85)
        #expect(OneRM.calculate1RMAccuracy(reps: 5) == 0.8)
        #expect(OneRM.calculate1RMAccuracy(reps: 8) == 0.7)
        #expect(OneRM.calculate1RMAccuracy(reps: 13) == 0.47)
        #expect(OneRM.calculate1RMAccuracy(reps: 15) == 0.37)
        #expect(OneRM.calculate1RMAccuracy(reps: Double(OneRM.weightedRepCap + 1)) == 0)
        #expect(OneRM.calculate1RMAccuracy(reps: 0) == 0)
        #expect(OneRM.calculate1RMAccuracy(reps: -1) == 0)
        #expect(OneRM.calculate1RMAccuracy(reps: .nan) == 0)
        #expect(OneRM.calculate1RMAccuracy(reps: nil) == 0)
    }

    @Test func accuracyPenalisesRIRAndInterFormulaSpread() {
        #expect(OneRM.calculate1RMAccuracy(reps: 5, rir: 2) == 0.73)
        #expect(OneRM.calculate1RMAccuracy(reps: 5, rir: 0) == 0.8)
        #expect(OneRM.calculate1RMAccuracy(reps: 8, formula: "weighted") == 0.7)
        #expect(OneRM.calculate1RMAccuracy(reps: 8, formula: "epley") == 0.75)
        #expect(OneRM.calculate1RMAccuracy(reps: 8, formula: "weighted") <= OneRM.calculate1RMAccuracy(reps: 8, formula: "epley"))
        for r in 1...OneRM.weightedRepCap {
            let a = OneRM.calculate1RMAccuracy(reps: Double(r))
            #expect(a >= 0 && a <= 1)
        }
    }

    // MARK: - bestSetOf

    @Test func bestSetPicksHighestEstimateNotHeaviestSet() {
        let e = dict([
            ("id", .string("x")),
            ("sets", .array([set(100, 5, true), set(110, 3, true), set(120, 1, true)])),
        ])
        let got = OneRM.bestSetOf(e)
        #expect(got?.est == 121)
        #expect(got?.w == 110)
        #expect(got?.r == 3)
    }

    @Test func bestSetIgnoresUndoneSetsAndTopW() {
        let undone = dict([
            ("id", .string("x")),
            ("sets", .array([set(100, 5, true), set(200, 5, false)])),
        ])
        #expect(OneRM.bestSetOf(undone)?.w == 100)
        let topW = dict([
            ("id", .string("x")), ("topW", .number(200)),
            ("sets", .array([set(100, 5, true)])),
        ])
        #expect(OneRM.bestSetOf(topW)?.est == 116.7)
    }

    @Test func bestSetDropsCardioTimedAndEmptyEntries() {
        #expect(OneRM.bestSetOf(dict([
            ("id", .string("c")),
            ("sets", .array([row([("min", .number(20)), ("speed", .number(9)), ("done", .bool(true))])])),
        ])) == nil)
        #expect(OneRM.bestSetOf(dict([
            ("id", .string("p")),
            ("sets", .array([row([("sec", .number(60)), ("w", .number(20)), ("done", .bool(true))])])),
        ])) == nil)
        #expect(OneRM.bestSetOf(dict([("sets", .array([]))])) == nil)
        #expect(OneRM.bestSetOf([:]) == nil)
        // An explicit time target excludes a row that otherwise carries w and r.
        #expect(OneRM.bestSetOf(dict([
            ("id", .string("hold")), ("target", obj([("mode", .string("time"))])),
            ("sets", .array([row([("sec", .number(60)), ("w", .number(200)), ("r", .number(5)), ("done", .bool(true))])])),
        ])) == nil)
    }

    @Test func bestSetSkipsWarmupsAndReadsOnlyMainWeightReps() {
        let warmup = dict([
            ("id", .string("w")),
            ("sets", .array([
                row([("w", .number(20)), ("r", .number(8)), ("done", .bool(true)), ("warmup", .bool(true))]),
                set(80, 5, true),
            ])),
        ])
        #expect(OneRM.bestSetOf(warmup)?.est == 93.3)
        let dropset = dict([
            ("id", .string("x")),
            ("sets", .array([row([
                ("type", .string("dropset")), ("w", .number(100)), ("r", .number(5)), ("done", .bool(true)),
                ("drops", .array([row([("w", .number(80)), ("r", .number(5))])])),
            ])])),
        ])
        #expect(OneRM.bestSetOf(dropset)?.est == 116.7)
        let restpause = dict([
            ("id", .string("x")),
            ("sets", .array([row([
                ("type", .string("restpause")), ("w", .number(60)), ("r", .number(8)), ("done", .bool(true)),
                ("clusters", .array([row([("r", .number(4)), ("restSec", .number(15))])])),
            ])])),
        ])
        #expect(OneRM.bestSetOf(restpause)?.est == 76)
        // A planned rest-pause total above REP_CAP is refused like any high-rep set.
        let high = dict([
            ("id", .string("x")), ("sets", .array([set(60, 20, true)])),
        ])
        #expect(OneRM.bestSetOf(high) == nil)
    }

    @Test func bestSetEstimatesEachCompletedPerSideLimb() {
        let sides = dict([
            ("id", .string("bench")), ("target", obj([("mode", .string("reps")), ("side", .bool(true))])),
            ("sets", .array([row([
                ("w", .number(100)), ("r", .number(10)), ("done", .bool(false)),
                ("sides", obj([
                    ("L", row([("w", .number(100)), ("r", .number(5)), ("done", .bool(true))])),
                    ("R", row([("w", .number(90)), ("r", .number(5)), ("done", .bool(false))])),
                ])),
            ])])),
        ])
        let got = OneRM.bestSetOf(sides)
        #expect(got?.est == 116.7)
        #expect(got?.w == 100)
        #expect(got?.r == 5)
    }

    @Test func assistedExercisesProduceNoEstimate() {
        let e = dict([("id", .string("assist")), ("sets", .array([set(100, 5, true)]))])
        #expect(OneRM.bestSetOf(e, assistedIDs: ["assist"]) == nil)
        #expect(OneRM.bestSetOf(e, assistedIDs: [])?.est == 116.7)
        let flagged = dict([("id", .string("x")), ("assisted", .bool(true)), ("sets", .array([set(100, 5, true)]))])
        #expect(OneRM.bestSetOf(flagged) == nil)
    }

    // MARK: - series / best / record

    private var historyState: [String: JSONValue] {
        ["workouts": .array([
            workout("2026-01-01", 1, [ex("bench", [set(80, 5, true)])]),
            workout("2026-01-08", 2, [ex("squat", [set(100, 5, true)])]),
            workout("2026-01-15", 3, [ex("bench", [set(90, 5, true), set(90, 3, false)])]),
            workout("2026-01-22", 4, [ex("bench", [set(85, 5, true)])]),
            workout("2026-01-29", 5, [ex("run", [row([("min", .number(30)), ("speed", .number(10)), ("done", .bool(true))])])]),
        ])]
    }

    @Test func seriesIsChronologicalWithOnePointPerWorkout() {
        let pts = OneRM.e1rmSeries(historyState, exerciseID: "bench")
        #expect(pts.map(\.d) == ["2026-01-01", "2026-01-15", "2026-01-22"])
        #expect(pts.map(\.y) == [93.3, 105, 99.2])
        #expect(pts.map(\.w) == [80, 90, 85])
        #expect(pts.map(\.r) == [5, 5, 5])
        #expect(pts.map(\.t) == [1, 3, 4])
    }

    @Test func best1RMReportsTheSetAndDateBehindIt() {
        let b = OneRM.best1RM(historyState, exerciseID: "bench")
        #expect(b?.y == 105)
        #expect(b?.w == 90)
        #expect(b?.r == 5)
        #expect(b?.d == "2026-01-15")
        #expect(b?.t == 3)
        #expect(OneRM.best1RM(historyState, exerciseID: "run") == nil)
        #expect(OneRM.best1RM(historyState, exerciseID: "nope") == nil)
        #expect(OneRM.best1RM(["workouts": .array([])], exerciseID: "bench") == nil)
        #expect(OneRM.best1RM([:], exerciseID: "bench") == nil)
    }

    @Test func seriesHasNothingForCardioOrUnknownAndTakesStrongestDuplicate() {
        #expect(OneRM.e1rmSeries(historyState, exerciseID: "run").isEmpty)
        let dup: [String: JSONValue] = ["workouts": .array([
            workout("2026-02-01", 1, [ex("bench", [set(60, 5, true)]), ex("bench", [set(100, 5, true)])]),
        ])]
        let pts = OneRM.e1rmSeries(dup, exerciseID: "bench")
        #expect(pts.count == 1)
        #expect(pts.first?.y == 116.7)
        #expect(pts.first?.w == 100)
        #expect(pts.first?.r == 5)
        #expect(OneRM.best1RM(dup, exerciseID: "bench")?.y == 116.7)
    }

    @Test func perSideAndTimedRowsAreHandledInTheSeries() {
        let sides = dict([
            ("id", .string("bench")), ("target", obj([("mode", .string("reps")), ("side", .bool(true))])),
            ("sets", .array([row([
                ("w", .number(100)), ("r", .number(10)), ("done", .bool(false)),
                ("sides", obj([
                    ("L", row([("w", .number(100)), ("r", .number(5)), ("done", .bool(true))])),
                    ("R", row([("w", .number(90)), ("r", .number(5)), ("done", .bool(false))])),
                ])),
            ])])),
        ])
        let state: [String: JSONValue] = ["workouts": .array([workout("2026-02-01", 1, [.object(sides)])])]
        let pts = OneRM.e1rmSeries(state, exerciseID: "bench")
        #expect(pts.count == 1)
        #expect(pts.first?.y == 116.7)
        #expect(pts.first?.t == 1)

        let timedEntry = ex("hold", [row([
            ("sec", .number(60)), ("w", .number(200)), ("r", .number(5)), ("done", .bool(true)),
            ("mode", .string("time")),
        ])])
        let timed: [String: JSONValue] = ["workouts": .array([workout("2026-02-01", 1, [timedEntry])])]
        #expect(OneRM.e1rmSeries(timed, exerciseID: "hold").isEmpty)
    }

    @Test func is1RMRecordComparesAgainstPriorHistory() {
        let flag = OneRM.is1RMRecord(historyState, entry: dict([
            ("id", .string("bench")), ("sets", .array([set(95, 5, true)])),
        ]))
        #expect(flag?.est == 110.8)
        #expect(flag?.w == 95)
        #expect(flag?.r == 5)
        #expect(flag?.prev == 105)
        #expect(OneRM.is1RMRecord(historyState, entry: dict([
            ("id", .string("bench")), ("sets", .array([set(90, 5, true)])),
        ])) == nil)
        let first = OneRM.is1RMRecord(historyState, entry: dict([
            ("id", .string("deadlift")), ("sets", .array([set(140, 3, true)])),
        ]))
        #expect(first?.prev == 0)
        #expect(first?.est == 154)
        #expect(OneRM.is1RMRecord(historyState, entry: dict([
            ("id", .string("plank")), ("sets", .array([row([("sec", .number(90)), ("done", .bool(true))])])),
        ])) == nil)
        #expect(OneRM.is1RMRecord(historyState, entry: dict([
            ("id", .string("bench")), ("sets", .array([set(200, 5, false)])),
        ])) == nil)
    }

    // MARK: - formula of the profile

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
        #expect(OneRM.best1RM(s, exerciseID: "x", formula: "brzycki")!.y < OneRM.best1RM(s, exerciseID: "x", formula: "epley")!.y)
    }

    // MARK: - workoutAt / assisted series

    @Test func workoutAtUsesStartElseNoonLocalOnItsCalendarDay() {
        #expect(OneRM.workoutAt(dict([("start", .number(0)), ("d", .string("2026-01-01"))])) == 0)
        #expect(OneRM.workoutAt(dict([("start", .number(123)), ("d", .string("2026-01-01"))])) == 123)
        // Noon local, which survives negative UTC offsets and DST shifts (history.js workoutAt).
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone.current
        let comps = DateComponents(calendar: cal, timeZone: cal.timeZone, year: 2026, month: 3, day: 1, hour: 12)
        let expected = cal.date(from: comps)!.timeIntervalSince1970 * 1000
        let got = OneRM.e1rmSeries(["workouts": .array([workout("2026-03-01", nil, [ex("x", [set(100, 5, true)])])])], exerciseID: "x")
        #expect(got.first?.t == expected)
        // Neither a start nor a usable day: no timestamp, still an estimate point.
        #expect(OneRM.workoutAt(dict([("d", .string("bad"))])) == nil)
        #expect(OneRM.e1rmSeries(["workouts": .array([row([("entries", .array([ex("x", [set(100, 5, true)])]))])])], exerciseID: "x").first?.t == nil)
    }

    @Test func assistedSeriesIsEmpty() {
        #expect(OneRM.e1rmSeries(historyState, exerciseID: "bench", assistedIDs: ["bench"]).isEmpty)
        #expect(OneRM.best1RM(historyState, exerciseID: "bench", assistedIDs: ["bench"]) == nil)
    }

    // MARK: - finish summary records (WorkoutRepository)

    private func repoFile() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("state.json")
    }
    /// A history workout that passes OpenGymBackup.validate (which requires an id).
    private func identifiedWorkout(_ id:String, _ d:String, _ entries:[JSONValue]) -> JSONValue {
        row([("id", .string(id)), ("d", .string(d)), ("entries", .array(entries))])
    }

    /// A synthetic repository: history has a 100x5 bench (116.7 Epley); the new session does
    /// 100x8 at the SAME weight (126.7 Epley). That is a heavier estimate with no heavier load,
    /// so it belongs in `e1prs`, never in the weight-PR `prs` id list.
    @Test func finishWritesE1prsForAHigherEstimateAtTheSameWeight() throws {
        let url = try repoFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let historyEntry = ex("bench", [set(100, 5, true), set(100, 3, false)])
        let json = obj([
            ("workouts", .array([identifiedWorkout("old1", "2026-10-01", [historyEntry])])),
            ("active", obj([
                ("id", .string("new")), ("name", .string("Push")),
                ("d", .string("2026-10-08")), ("start", .number(1000)),
                ("bw", .number(80)), ("unknownSessionField", .string("dropped by the reducer")),
                ("entries", .array([row([
                    ("id", .string("bench")), ("unknownEntryField", .string("keep me")),
                    ("sets", .array([row([
                        ("w", .number(100)), ("r", .number(8)), ("done", .bool(true)),
                        ("at", .number(2000)), ("unknownSetField", .bool(true)),
                    ])])),
                ])])),
            ])),
            ("customEx", .array([])),
            ("restSec", .number(90)),
            ("oneRmFormula", .string("epley")),
        ])
        // Import as a raw backup document; the active session is already recorded so the
        // guarded repository path can finish it without mutable set edits.
        try repo.replaceState(json.object!)
        let historyBefore = repo.state.backup.workouts
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        let saved = repo.state.backup.workouts.last!
        // Weight PRs stay a plain array of ids; there is none here (100 vs 100).
        #expect(saved.raw["prs"]?.array == [])
        let e1 = (saved.raw["e1prs"]?.array ?? []).compactMap(\.object)
        #expect(e1.count == 1)
        #expect(e1.first?["id"]?.string == "bench")
        #expect(e1.first?["est"]?.number == 126.7)
        #expect(e1.first?["w"]?.number == 100)
        #expect(e1.first?["r"]?.number == 8)
        #expect(e1.first?["prev"]?.number == 116.7)
        // History is untouched; the finished session keeps its bodyweight and the unknown
        // fields on its entries and sets (buildCompletedWorkout preserves those).
        #expect(repo.state.backup.workouts.first?.raw == historyBefore.first?.raw)
        #expect(repo.state.backup.workouts.count == 2)
        #expect(saved.raw["bw"]?.number == 80)
        let savedEntry = saved.raw["entries"]?.array?.first?.object
        #expect(savedEntry?["unknownEntryField"]?.string == "keep me")
        #expect(savedEntry?["sets"]?.array?.first?.object?["unknownSetField"]?.bool == true)
    }

    @Test func finishUsesTheProfileFormulaForE1prsAndSkipsAssistedExercises() throws {
        let url = try repoFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        // brzycki: 100x8 -> 124.1, but history 100x5 -> 112.5. epley would give 126.7 / 116.7.
        let json = obj([
            ("workouts", .array([identifiedWorkout("old2", "2026-10-01", [ex("bench", [set(100, 5, true)])])])),
            ("active", obj([
                ("id", .string("new2")), ("name", .string("Push")),
                ("d", .string("2026-10-08")), ("start", .number(1000)),
                ("entries", .array([
                    ex("bench", [row([("w", .number(100)), ("r", .number(8)), ("done", .bool(true)), ("at", .number(2000))])]),
                    ex("0017", [row([("w", .number(20)), ("r", .number(8)), ("done", .bool(true)), ("at", .number(2000))])]),
                ])),
            ])),
            ("customEx", .array([])),
            ("oneRmFormula", .string("brzycki")),
        ])
        try repo.replaceState(json.object!)
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        let e1 = (repo.state.backup.workouts.last?.raw["e1prs"]?.array ?? []).compactMap(\.object)
        #expect(e1.count == 1)
        #expect(e1.first?["id"]?.string == "bench")
        #expect(e1.first?["est"]?.number == 124.1)
        #expect(e1.first?["prev"]?.number == 112.5)
        // 0017 is an assistance machine: no estimate record is fabricated for it.
        #expect(!e1.contains { $0["id"]?.string == "0017" })
    }

    @Test func finishReportsNoRecordsWhenTheEstimateDoesNotBeatHistory() throws {
        let url = try repoFile(); defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let repo = try WorkoutRepository(fileURL: url)
        let json = obj([
            ("workouts", .array([identifiedWorkout("old3", "2026-10-01", [ex("bench", [set(100, 5, true)])])])),
            ("active", obj([
                ("id", .string("new3")), ("name", .string("Push")),
                ("d", .string("2026-10-08")), ("start", .number(1000)),
                ("entries", .array([ex("bench", [row([
                    ("w", .number(90)), ("r", .number(5)), ("done", .bool(true)), ("at", .number(2000)),
                ])])])),
            ])),
            ("customEx", .array([])),
        ])
        try repo.replaceState(json.object!)
        try repo.finishRecordedWorkout(now: Date(timeIntervalSince1970: 3))
        let saved = repo.state.backup.workouts.last!
        // 90x5 (105.0) is below the 116.7 history best: no weight PR, no estimate record.
        #expect(saved.raw["prs"]?.array == [])
        #expect(saved.raw["e1prs"]?.array == [])
    }
}
