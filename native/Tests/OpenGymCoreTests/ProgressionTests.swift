// SPDX-License-Identifier: AGPL-3.0-or-later
// Swift Testing transcription of progression.test.js, progression.triple.test.js,
// progression.extra-sets.test.js, progression-copy.test.js and rep-range.test.js.
//
// Several fixtures below are exact upstream histories and expected outputs (captured from the
// JS engine). `LIFT` is 2269 (ab roller crunch, wheel roller, waist): the frontend test's
// "plainly loaded" upper-body lift. `HEAVY` is 4209 (upper legs). `CARDIO` is 4918. The
// catalogue supplies `bp`/`eq`/`n` the same way EXIDX does; configs override it (bodyweight,
// side, mode, prog, inc) exactly as upstream configs do.
import Foundation
import Testing
@testable import OpenGymCore

@Suite("Progression engine")
struct ProgressionTests {
    // MARK: - Fixtures

    /// Minimal EXIDX stand-in for the ids used below.
    func catalogue() -> Progression.Catalogue {
        Progression.Catalogue([
            ["id": .string("2269"), "n": .string("ab roller crunch"), "bp": .string("waist"), "eq": .string("wheel roller")],
            ["id": .string("4209"), "n": .string("1 to 2 jump box"), "bp": .string("upper legs"), "eq": .string("body weight")],
            ["id": .string("4918"), "n": .string("alternate high hop"), "bp": .string("cardio"), "eq": .string("body weight")],
            ["id": .string("0025"), "n": .string("barbell bench press"), "bp": .string("chest"), "eq": .string("barbell")],
            ["id": .string("5965"), "n": .string("1 2 stick drill"), "bp": .string("full body"), "eq": .string("body weight")],
            ["id": .string("0009"), "n": .string("assisted chest dip (kneeling)"), "bp": .string("chest"), "eq": .string("leverage machine")]
        ])
    }
    let lift = "2269"
    let heavy = "4209"
    let cardio = "4918"

    func n(_ x: Double) -> JSONValue { .number(x) }
    func s(_ x: String) -> JSONValue { .string(x) }
    func b(_ x: Bool) -> JSONValue { .bool(x) }
    func o(_ pairs: [String: JSONValue]) -> JSONValue { .object(pairs) }

    /// Port of the upstream `hist` test helper: rows are [weight, ...repsPerSet].
    /// A `nil` rep means the set was never checked off.
    func hist(_ id: String, _ rows: [[Double?]], _ target: JSONValue? = nil, unit: String = "kg") -> JSONValue {
        var workouts: [JSONValue] = []
        for (i, row) in rows.enumerated() {
            let w = row[0] ?? 0
            let t: JSONValue = target ?? o(["sets": n(3), "reps": n(5), "weight": n(w)])
            var sets: [JSONValue] = []
            for r in row.dropFirst() {
                if let r {
                    sets.append(o(["w": n(w), "r": n(r), "done": b(true)]))
                } else {
                    sets.append(o(["w": n(w), "r": n(0), "done": b(false)]))
                }
            }
            workouts.append(o([
                "d": s("2026-01-0\(i + 1)"),
                "entries": .array([o(["id": s(id), "target": t, "sets": .array(sets)])])
            ]))
        }
        return o(["unit": s(unit), "workouts": .array(workouts)])
    }

    /// The same history with each entry stamped with the plan it was built from (#275).
    func stamped(_ st: JSONValue, _ planned: JSONValue) -> JSONValue {
        var so = st.object!
        var ws: [JSONValue] = []
        for w in so["workouts"]!.array! {
            var wo = w.object!
            var es: [JSONValue] = []
            for e in wo["entries"]!.array! {
                var eo = e.object!; eo["planned"] = planned; es.append(.object(eo))
            }
            wo["entries"] = .array(es); ws.append(.object(wo))
        }
        so["workouts"] = .array(ws)
        return .object(so)
    }

    /// Timed history: rows are per-set seconds.
    func timeHist(_ rows: [[Double]]) -> JSONValue {
        let t = o(["sets": n(2), "sec": n(45), "mode": s("time")])
        var ws: [JSONValue] = []
        for (i, row) in rows.enumerated() {
            let sets = row.map { sec in o(["sec": n(sec), "w": n(0), "done": b(true)]) }
            ws.append(o(["d": s("2026-02-0\(i + 1)"),
                         "entries": .array([o(["id": s(lift), "target": t, "sets": .array(sets)])])]))
        }
        return o(["unit": s("kg"), "workouts": .array(ws)])
    }

    func cfg(_ pairs: [String: JSONValue]) -> JSONValue { o(pairs) }
    func p(_ st: JSONValue, _ c: JSONValue, _ routine: JSONValue? = nil) -> [String: JSONValue] {
        Progression.nextPrescription(st, c, routine, catalogue: catalogue()).object ?? [:]
    }
    func kind(_ d: [String: JSONValue]) -> String? { d["kind"]?.string }
    func weight(_ d: [String: JSONValue]) -> Double? { d["weight"]?.number }
    func reps(_ d: [String: JSONValue]) -> Double? { d["reps"]?.number }
    func sets(_ d: [String: JSONValue]) -> Double? { d["sets"]?.number }
    func sec(_ d: [String: JSONValue]) -> Double? { d["sec"]?.number }
    func why(_ d: [String: JSONValue]) -> [JSONValue]? { d["why"]?.array }
    func whyText(_ d: [String: JSONValue]) -> String? { d["why"]?.array?.first?.string }

    // MARK: - readSession (exact upstream fixtures)

    @Test func readSessionCountsAHit() {
        let e = o(["id": s(lift), "target": o(["sets": n(3), "reps": n(5)]), "sets": .array([
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(6), "done": b(true)])
        ])])
        let d = Progression.readSession(e, nil, catalogue: catalogue()).object!
        #expect(d["ok"]?.bool == true)
        #expect(d["weight"]?.number == 60)
        #expect(d["amrap"]?.number == 6)
        #expect(d["low"]?.number == 5)
        #expect(d["reps"]?.array == [n(5), n(5), n(6)])
    }

    @Test func readSessionCountsShortRepsAsMiss() {
        let e = o(["id": s(lift), "target": o(["sets": n(3), "reps": n(5)]), "sets": .array([
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(3), "done": b(true)])
        ])])
        let d = Progression.readSession(e, nil, catalogue: catalogue()).object!
        #expect(d["ok"]?.bool == false)
        #expect(d["low"]?.number == 3)
    }

    @Test func readSessionCountsUncheckedAndShortSessionsAsMiss() {
        let target = o(["sets": n(3), "reps": n(5)])
        let unchecked = o(["id": s(lift), "target": target, "sets": .array([
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(0), "done": b(false)])
        ])])
        let u = Progression.readSession(unchecked, nil, catalogue: catalogue()).object!
        #expect(u["ok"]?.bool == false)
        #expect(u["weight"]?.number == 60)
        let short = o(["id": s(lift), "target": target, "sets": .array([
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(5), "done": b(true)])
        ])])
        #expect(Progression.readSession(short, nil, catalogue: catalogue()).object!["ok"]?.bool == false)
        let nothing = o(["id": s(lift), "target": o([:]), "sets": .array([
            o(["w": n(60), "r": n(5), "done": b(true)])
        ])])
        #expect(Progression.readSession(nothing, nil, catalogue: catalogue()).object!["ok"]?.bool == false)
    }

    @Test func readSessionTimedHoldAndWarmupRows() {
        let t = o(["sets": n(2), "sec": n(45), "mode": s("time")])
        let hit = o(["id": s(lift), "target": t, "sets": .array([
            o(["sec": n(45), "w": n(0), "done": b(true)]),
            o(["sec": n(50), "w": n(0), "done": b(true)])
        ])])
        let d = Progression.readSession(hit, nil, catalogue: catalogue()).object!
        #expect(d["mode"]?.string == "time")
        #expect(d["ok"]?.bool == true)
        #expect(d["best"]?.number == 50)
        let miss = o(["id": s(lift), "target": t, "sets": .array([
            o(["sec": n(45), "done": b(true)]), o(["sec": n(30), "done": b(true)])
        ])])
        #expect(Progression.readSession(miss, nil, catalogue: catalogue()).object!["ok"]?.bool == false)
        // Warm-up rows must not poison ok or drag low/count.
        let warm = o(["id": s(lift), "target": o(["sets": n(1), "reps": n(5)]), "sets": .array([
            o(["phase": s("warmup"), "w": n(120), "r": n(20), "done": b(true)]),
            o(["phase": s("work"), "warmup": b(true), "w": n(60), "r": n(5), "done": b(true)])
        ])])
        let wd = Progression.readSession(warm, nil, catalogue: catalogue()).object!
        #expect(wd["count"]?.number == 1)
        #expect(wd["weight"]?.number == 60)
        #expect(wd["ok"]?.bool == true)
    }

    // Extra sets (progression.extra-sets.test.js): a bonus set is not part of the prescription.
    @Test func extraSetsStayOutOfTheSessionRead() {
        let plan = o(["mode": s("reps"), "sets": n(3), "reps": n(8), "weight": n(60)])
        let set: (Double, Double) -> JSONValue = { w, r in o(["w": n(w), "r": n(r), "done": b(true)]) }
        let done = o(["id": s("0025"), "target": plan, "sets": .array([
            set(60, 8), set(60, 8), set(60, 8), set(80, 8)
        ])])
        let d = Progression.readSession(done, nil, catalogue: catalogue()).object!
        #expect(d["weight"]?.number == 60)
        #expect(d["ok"]?.bool == true)
        #expect(d["count"]?.number == 3)
        let shortRep = o(["id": s("0025"), "target": plan, "sets": .array([
            set(60, 8), set(60, 8), set(60, 8), set(80, 3)
        ])])
        let s = Progression.readSession(shortRep, nil, catalogue: catalogue()).object!
        #expect(s["ok"]?.bool == true)
        #expect(s["low"]?.number == 8)
        #expect(s["amrap"]?.number == 8)
    }

    // MARK: - stallCount (exact upstream fixtures)

    @Test func stallCountConsecutiveMisses() {
        let mk: (Bool) -> JSONValue = { ok in o(["ok": b(ok)]) }
        #expect(Progression.stallCount(.array([mk(true), mk(true)])) == 0)
        #expect(Progression.stallCount(.array([mk(true), mk(false)])) == 1)
        #expect(Progression.stallCount(.array([mk(false), mk(false), mk(false)])) == 3)
        #expect(Progression.stallCount(.array([mk(false), mk(true), mk(false)])) == 1)
        #expect(Progression.stallCount(.array([])) == 0)
    }

    @Test func stallCountDoubleProgressEscape() {
        let miss: (Double, Double) -> JSONValue = { w, low in o(["ok": b(false), "weight": n(w), "low": n(low)]) }
        let oscillating: [JSONValue] = [8, 9, 8, 9, 8].map { miss(40, $0) }
        #expect(Progression.stallCount(.array(oscillating), "double") == 3)
        let improved: [JSONValue] = [9, 9, 9, 10].map { miss(40, $0) }
        #expect(Progression.stallCount(.array(improved), "double") == 0)
    }

    // MARK: - policyFor + increments + Epley helpers (exact upstream fixtures)

    @Test func policyForDefaultsAndOverrides() {
        let c = catalogue()
        #expect(Progression.policyFor(cfg(["id": s(lift)]), nil, "reps", catalogue: c) == "linear")
        #expect(Progression.policyFor(cfg(["id": s(lift), "mode": s("time")]), nil, "time", catalogue: c) == "off")
        #expect(Progression.policyFor(cfg(["id": s(cardio)]), nil, "cardio", catalogue: c) == "off")
        #expect(Progression.policyFor(cfg(["id": s(lift)]), cfg(["prog": s("greyskull")]), "reps", catalogue: c) == "greyskull")
        #expect(Progression.policyFor(cfg(["id": s(lift), "prog": s("double")]), cfg(["prog": s("greyskull")]), "reps", catalogue: c) == "double")
        #expect(Progression.policyFor(cfg(["id": s(lift), "mode": s("time"), "prog": s("greyskull")]), nil, "time", catalogue: c) == "off")
        #expect(Progression.policiesFor["cardio"] == ["off"])
    }

    @Test func defaultAndWeightIncrement() {
        let c = catalogue()
        #expect(Progression.defaultIncrement(lift, "kg", catalogue: c) == 2.5)
        #expect(Progression.defaultIncrement(heavy, "kg", catalogue: c) == 5)
        #expect(Progression.defaultIncrement(lift, "lb", catalogue: c) == 5)
        #expect(Progression.defaultIncrement(heavy, "lb", catalogue: c) == 10)
        #expect(Progression.defaultIncrement("nope", "kg", catalogue: c) == 2.5)
        #expect(Progression.weightIncrement(cfg(["id": s(lift), "inc": n(1)]), "kg", catalogue: c) == 1)
        #expect(Progression.weightIncrement(cfg(["id": s(lift)]), "kg", catalogue: c) == 2.5)
        #expect(Progression.weightIncrement(cfg(["id": s(heavy), "inc": n(0)]), "kg", catalogue: c) == 5)
    }

    @Test func epleyAndDeloadFactor() {
        #expect(Progression.epley1RM(n(60), n(8)) == 76)
        #expect(Progression.deloadTarget1RM(n(60), n(8)) == 68.4)
        #expect(Progression.deloadTarget1RM(n(60), n(8), 0.8) == 60.8)
        #expect(Progression.deloadFactor == 0.9)
        #expect(Progression.deloadFactorOf(cfg([:])) == 0.9)
        #expect(Progression.deloadFactorOf(cfg(["deloadFactor": n(0.8)])) == 0.8)
        #expect(Progression.deloadFactorOf(cfg(["deloadFactor": n(0.1)])) == 0.9)
    }

    // MARK: - linear progression (exact upstream fixtures)

    @Test func linearFirstUpMissAndDeload() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(5), "weight": n(60), "prog": s("linear")])
        let first = p(o(["unit": s("kg"), "workouts": .array([])]), c)
        #expect(kind(first) == "first")
        #expect(weight(first) == nil)

        let up = p(hist(lift, [[60, 5, 5, 5]]), c)
        #expect(kind(up) == "up")
        #expect(weight(up) == 62.5)
        #expect(why(up) == [s("Every rep last time. {0} {1} more."), n(2.5), s("kg")])

        let miss = p(hist(lift, [[60, 5, 5, 3]]), c)
        #expect(kind(miss) == "hold")
        #expect(weight(miss) == 60)
        #expect(why(miss) == [s("Missed reps last time. Same weight again ({0} of {1} to go)."), n(2), n(3)])

        let unchecked = p(hist(lift, [[60, 5, 5, nil]]), c)
        #expect(kind(unchecked) == "hold")
        #expect(weight(unchecked) == 60)

        let deload = p(hist(lift, [[60, 5, 5, 3], [60, 5, 4, 4], [60, 5, 5, 4]]), c)
        #expect(kind(deload) == "deload")
        #expect(weight(deload) == 55)
        #expect(Progression.deloadAfter["linear"] == 3)
        #expect(deload["target1RM"]?.number == 63)
        #expect(deload["reps"]?.number == 5)
    }

    @Test func linearEpleyDeloadFromPrescribedRepsAndFactor() {
        let base = cfg(["id": s(lift), "sets": n(3), "reps": n(5), "weight": n(60), "prog": s("linear")])
        // Deload uses prescribed target reps (8), not partial actual reps (6).
        let target = o(["sets": n(3), "reps": n(8), "weight": n(60)])
        let rows: [[Double?]] = [[60, 6, 6, 6], [60, 6, 6, 6], [60, 6, 6, 6]]
        let d = p(hist(lift, rows, target), base.merging(["reps": n(8)]))
        #expect(kind(d) == "deload")
        #expect(d["target1RM"]?.number == Progression.deloadTarget1RM(n(60), n(8)))
        #expect(d["target1RM"]?.number != Progression.deloadTarget1RM(n(60), n(6)))
        #expect(reps(d) == 8)
        // Configured Epley factor.
        let f = p(hist(lift, [[60, 4, 4, 4], [60, 4, 4, 4], [60, 4, 4, 4]]),
                  base.merging(["deloadFactor": n(0.8)]))
        #expect(kind(f) == "deload")
        #expect(f["deloadFactor"]?.number == 0.8)
        #expect(f["target1RM"]?.number == 56)
        #expect(weight(f) == 47.5)
    }

    @Test func linearStreakAndIncrementBoundaries() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(5), "weight": n(60), "prog": s("linear")])
        // A good session clears the stall.
        #expect(kind(p(hist(lift, [[60, 5, 5, 3], [60, 5, 5, 5], [60, 5, 5, 3]]), c)) == "hold")
        // A deload starts a new streak.
        let stalled: [[Double?]] = [[60, 4, 4, 4], [60, 4, 4, 4], [60, 4, 4, 4]]
        let deload = p(hist(lift, stalled), c)
        #expect(kind(deload) == "deload")
        let next = p(hist(lift, stalled + [[weight(deload)!, 4, 4, 4]]), c)
        #expect(kind(next) == "hold")
        #expect(weight(next) == weight(deload))
        // Never below one increment, always lighter.
        #expect(weight(p(hist(lift, [[2.5, 1, 1, 1], [2.5, 1, 1, 1], [2.5, 1, 1, 1]]), c)) == 2.5)
        #expect(weight(p(hist(lift, [[5, 1, 1, 1], [5, 1, 1, 1], [5, 1, 1, 1]]), c))! < 5)
        // Heavier lower-body step, per-exercise override, pounds.
        #expect(weight(p(hist(heavy, [[100, 5, 5, 5]]), cfg(["id": s(heavy), "sets": n(3), "reps": n(5), "prog": s("linear")]))) == 105)
        #expect(weight(p(hist(lift, [[60, 5, 5, 5]]), c.merging(["inc": n(1)]))) == 61)
        #expect(weight(p(hist(lift, [[135, 5, 5, 5]], nil, unit: "lb"), c)) == 140)
    }

    // MARK: - bodyweight (exact upstream fixtures)

    @Test func bodyweightProgressInRepsThenSets() {
        let base = cfg(["id": s(lift), "sets": n(3), "reps": n(10), "weight": n(0), "prog": s("linear"), "bodyweight": b(true)])
        let bw: ([[Double?]]) -> JSONValue = { rows in hist(lift, rows, o(["sets": n(3), "reps": n(10)])) }
        let hold = p(bw([[0, 10, 10, 8], [0, 10, 10, 9], [0, 10, 10, 8]]), base)
        #expect(kind(hold) == "hold")
        #expect(weight(hold) == 0)
        #expect(reps(hold) == 10)
        let up = p(bw([[0, 10, 10, 10]]), base)
        #expect(kind(up) == "up")
        #expect(weight(up) == 0)
        #expect(reps(up) == 11)
        // Ceiling: add a set, go back to the bottom.
        let at15 = hist(lift, [[0, 15, 15, 15]], o(["sets": n(3), "reps": n(15)]))
        let grown = p(at15, base.merging(["reps": n(10), "repsMax": n(15)]))
        #expect(kind(grown) == "up")
        #expect(sets(grown) == 4)
        #expect(reps(grown) == 10)
        #expect(weight(grown) == 0)
        // Cap: no more sets.
        let capped = p(at15, base.merging(["sets": n(Progression.maxBWSets), "reps": n(10), "repsMax": n(15)]))
        #expect(kind(capped) == "hold")
        #expect(sets(capped) == nil)
        #expect(whyText(capped)?.contains("harder variation") == true)
        // Unilateral total steps by two.
        let at16 = hist(lift, [[0, 16, 16, 16]], o(["sets": n(3), "reps": n(16)]))
        #expect(reps(p(at16, base.merging(["reps": n(16), "side": b(true)]))) == 18)
        #expect(reps(p(at16, base.merging(["reps": n(16)]))) == 17)
    }

    // MARK: - loaded lift logged at 0 (exact upstream fixtures)

    @Test func loadedLiftLoggedAtZeroHoldsAndAsksForWeight() {
        let zero = hist("0025", [[0, 10, 10, 10]], o(["sets": n(3), "reps": n(10)]))
        let c = cfg(["id": s("0025"), "sets": n(3), "reps": n(10), "weight": n(0), "prog": s("linear")])
        let d = p(zero, c)
        #expect(kind(d) == "hold")
        #expect(reps(d) == nil)
        #expect(weight(d) == nil)
        #expect(whyText(d)?.contains("No weight logged") == true)
        let withPlan = p(zero, c.merging(["weight": n(60), "prog": s("double")]))
        #expect(kind(withPlan) == "hold")
        #expect(weight(withPlan) == 60)
    }

    // MARK: - Greyskull LP (exact upstream fixtures)

    @Test func greyskullAdvanceDoubleJumpAndReset() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(5), "weight": n(60), "prog": s("greyskull")])
        #expect(weight(p(hist(lift, [[60, 5, 5, 5]]), c)) == 62.5)
        let dbl = p(hist(lift, [[60, 5, 5, 10]]), c)
        #expect(kind(dbl) == "up")
        #expect(weight(dbl) == 65)
        #expect(whyText(dbl)?.contains("double") == true)
        #expect(why(dbl) == [s("Last set hit {0} reps, twice the target! Take a double jump of {1} {2}."), n(10), n(5), s("kg")])
        let reset = p(hist(lift, [[60, 5, 5, 3]]), c)
        #expect(kind(reset) == "deload")
        #expect(weight(reset) == 55)
        #expect(Progression.deloadAfter["greyskull"] == 1)
        #expect(weight(p(hist(lift, [[60, 5, 5, 3], [55, 5, 5, 2]]), c)) == 50)
    }

    // MARK: - double progression (exact upstream fixtures)

    @Test func doubleProgressionTopBottomAndAim() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(12), "repsMin": n(8), "weight": n(40), "prog": s("double")])
        let top = p(hist(lift, [[40, 12, 12, 12]], o(["sets": n(3), "reps": n(12)])), c)
        #expect(kind(top) == "up")
        #expect(weight(top) == 42.5)
        #expect(reps(top) == 8)
        #expect(why(top) == [s("Top of the rep range in every set. {0} {1} more, back to {2} reps."), n(2.5), s("kg"), n(8)])
        // Matching a below-top target is compliance, not "reached the top".
        let notop = p(hist(lift, [[40, 8, 8, 8]], o(["sets": n(3), "reps": n(8), "weight": n(40)])), c)
        #expect(kind(notop) != "up")
        #expect(weight(notop) == 40)
        #expect(reps(notop) == 9)
        let aim = p(hist(lift, [[40, 10, 9, 9]], o(["sets": n(3), "reps": n(12)])), c)
        #expect(kind(aim) == "hold")
        #expect(reps(aim) == 10)
        let neverMore = p(hist(lift, [[40, 12, 12, 11]], o(["sets": n(3), "reps": n(12)])), c)
        #expect(reps(neverMore)! <= 12)
    }

    @Test func doubleProgressionEpleyDeload() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(12), "repsMin": n(8), "weight": n(40), "prog": s("double")])
        let target = o(["sets": n(3), "reps": n(12)])
        let rows: [[Double?]] = [[40, 9, 9, 9], [40, 9, 9, 9], [40, 9, 9, 9]]
        let d = p(hist(lift, rows, target), c)
        #expect(kind(d) == "deload")
        #expect(reps(d) == 8)
        #expect(weight(d) == 40)
        #expect(d["target1RM"]?.number == Progression.deloadTarget1RM(n(40), n(12)))
        #expect(whyText(d)?.contains("Hold") == true)
        // A small load keeps its weight and lowers reps.
        let small = cfg(["id": s(lift), "sets": n(3), "reps": n(8), "repsMin": n(4), "weight": n(5), "inc": n(2.5), "prog": s("double")])
        let sTarget = o(["sets": n(3), "reps": n(8), "weight": n(5)])
        let sd = p(hist(lift, [[5, 6, 6, 6], [5, 6, 6, 6], [5, 6, 6, 6]], sTarget), small)
        #expect(kind(sd) == "deload")
        #expect(weight(sd) == 5)
        #expect(reps(sd) == 4)
        #expect(sd["target1RM"]?.number == Progression.deloadTarget1RM(n(5), n(8)))
    }

    @Test func doubleProgressionClimbsWideRangeWithoutCutting() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(12), "repsMin": n(8), "weight": n(40), "prog": s("double")])
        let target = o(["sets": n(3), "reps": n(12)])
        var rows: [[Double?]] = []
        var pw = 40.0, pr = 8.0
        var last: [String: JSONValue] = [:]
        for _ in 1...5 {
            rows.append([pw, pr, pr, pr])
            last = p(hist(lift, rows, target), c)
            #expect(kind(last) != "deload")
            pw = weight(last) ?? pw
            pr = reps(last) ?? pr
        }
        #expect(kind(last) == "up")
        #expect(weight(last)! > 40)
        #expect(reps(last) == 8)
    }

    // MARK: - timed progression (exact upstream fixtures)

    @Test func timedProgressionUpHoldAndDeload() {
        let c = cfg(["id": s(lift), "mode": s("time"), "sets": n(2), "sec": n(45), "prog": s("time")])
        let up = p(timeHist([[45, 45]]), c)
        #expect(kind(up) == "up")
        #expect(sec(up) == 50)
        #expect(weight(up) == nil)
        #expect(why(up) == [s("Held every set for the full time. Target goes up by {0}s."), n(5)])
        let hold = p(timeHist([[45, 38]]), c)
        #expect(kind(hold) == "hold")
        #expect(sec(hold) == 45)
        let deload = p(timeHist([[45, 30], [45, 32], [45, 31]]), c)
        #expect(kind(deload) == "deload")
        #expect(sec(deload) == 40)
        // Reps history is ignored after a switch to time.
        let repsHist = hist(lift, [[60, 5, 5, 5]])
        #expect(kind(p(repsHist, c)) == "first")
    }

    // MARK: - policy "off" and plan-copy semantics

    @Test func policyOffHasNoOpinion() {
        let c = cfg(["id": s(lift), "sets": n(3), "reps": n(5), "prog": s("off")])
        let d = p(hist(lift, [[60, 5, 5, 5]]), c)
        #expect(kind(d) == "off")
        #expect(weight(d) == nil)
        #expect(why(d) == nil)
        let card = p(o(["unit": s("kg"), "workouts": .array([])]), cfg(["id": s(cardio), "sets": n(1), "min": n(20)]))
        #expect(kind(card) == "off")
    }

    @Test func plannedOfAndPlanChanged() {
        let c = catalogue()
        let planned = Progression.plannedOf(cfg(["id": s(lift), "sets": n(2), "reps": n(10), "weight": n(60), "prog": s("linear"), "note": s("x")]), catalogue: c)
        #expect(planned == o(["sets": n(2), "reps": n(10), "weight": n(60)]))
        let timed = Progression.plannedOf(cfg(["id": s(lift), "mode": s("time"), "sets": n(2), "sec": n(45), "weight": n(0)]), catalogue: c)
        #expect(timed == o(["sets": n(2), "sec": n(45), "weight": n(0)]))
        #expect(!Progression.planChanged(planned, cfg(["id": s(lift), "sets": n(2), "reps": n(10), "weight": n(80)]), catalogue: c))
        #expect(Progression.planChanged(planned, cfg(["id": s(lift), "sets": n(2), "reps": n(12), "weight": n(60)]), catalogue: c))
        #expect(Progression.planChanged(planned, cfg(["id": s(lift), "sets": n(3), "reps": n(10), "weight": n(60)]), catalogue: c))
        #expect(!Progression.planChanged(nil, cfg(["id": s(lift), "sets": n(2), "reps": n(12)]), catalogue: c))
    }

    // MARK: - triple progression (exact upstream fixtures)

    @Test func tripleSetsOfRange() {
        let c = catalogue()
        let a = Progression.tripleSetsOf(cfg(["sets": n(3), "setsMax": n(5)]), catalogue: c)
        #expect(a.setsMin == 3 && a.setsMax == 5)
        let b = Progression.tripleSetsOf(cfg(["sets": n(3)]), catalogue: c)
        #expect(b.setsMin == 3 && b.setsMax == 3)
        let d = Progression.tripleSetsOf(cfg(["sets": n(4), "setsMax": n(2)]), catalogue: c)
        #expect(d.setsMin == 4 && d.setsMax == 4)
        let e = Progression.tripleSetsOf(cfg(["sets": n(3), "setsMax": n(99)]), catalogue: c)
        #expect(e.setsMax == 10)
        #expect(Progression.deloadAfter["triple"] == 3)
        #expect(Progression.policyName["triple"] == "Triple progression")
    }

    @Test func tripleFirstClimbAddSetThenRaise() {
        let tcfg = cfg(["id": s(lift), "sets": n(3), "setsMax": n(5), "reps": n(12), "repsMin": n(8),
                        "weight": n(60), "inc": n(2.5), "mode": s("reps"), "prog": s("triple")])
        let first = p(o(["unit": s("kg"), "workouts": .array([])]), tcfg)
        #expect(kind(first) == "first")
        #expect(reps(first) == 8)
        #expect(sets(first) == 3)
        #expect(first["rowReps"]?.array == [n(8), n(8), n(8)])

        func entry(_ w: Double, _ rows: [Double]) -> JSONValue {
            var t = tcfg.object!; t["sets"] = n(Double(rows.count)); t["reps"] = n(12)
            t["rowReps"] = .array(rows.map { n($0) })
            return o(["id": s(lift), "target": .object(t), "sets": .array(rows.map { r in o(["w": n(w), "r": n(r), "done": b(true)]) })])
        }
        func state(_ e: JSONValue) -> JSONValue {
            o(["unit": s("kg"), "workouts": .array([o(["d": s("2026-01-01"), "entries": .array([e])])])])
        }
        let climb = p(state(entry(60, [8, 8, 8])), tcfg)
        #expect(kind(climb) == "hold")
        #expect(climb["rowReps"]?.array == [n(9), n(9), n(9)])
        let add = p(state(entry(60, [12, 12, 12])), tcfg)
        #expect(kind(add) == "up")
        #expect(sets(add) == 4)
        #expect(add["rowReps"]?.array == [n(12), n(12), n(12), n(8)])
        let raise = p(state(entry(60, [12, 12, 12, 12, 12])), tcfg)
        #expect(kind(raise) == "up")
        #expect(weight(raise) == 62.5)
        #expect(raise["rowReps"]?.array == [n(8), n(8), n(8)])
    }

    // MARK: - sessionsFor exclusion + plan-copy restart

    @Test func sessionsForSkipsUnloggedAndNoProg() {
        let c = catalogue()
        let t = o(["sets": n(1), "reps": n(5)])
        let S = o(["unit": s("kg"), "workouts": .array([
            o(["d": s("2026-01-01"), "entries": .array([o(["id": s(lift), "target": t, "sets": .array([o(["w": n(60), "r": n(5), "done": b(true)])])])])]),
            o(["d": s("2026-01-02"), "entries": .array([o(["id": s(lift), "target": t, "sets": .array([o(["w": n(60), "r": n(0), "done": b(false)])])])])]),
            o(["d": s("2026-01-03"), "entries": .array([o(["id": s("other"), "target": t, "sets": .array([o(["w": n(20), "r": n(5), "done": b(true)])])])])])
        ])])
        let got = Progression.sessionsFor(S, lift, nil, nil, catalogue: c).array!
        #expect(got.count == 1)
        #expect(got[0].object?["d"]?.string == "2026-01-01")
        // A per-entry noProg is excluded from the baseline.
        let noProg = o(["unit": s("kg"), "workouts": .array([
            o(["d": s("2026-02-01"), "entries": .array([
                o(["id": s(lift), "target": t, "sets": .array([o(["w": n(60), "r": n(5), "done": b(true)])])]),
                o(["id": s("0025"), "noProg": b(true), "target": t, "sets": .array([o(["w": n(40), "r": n(5), "done": b(true)])])])
            ])])
        ])])
        #expect(Progression.sessionsFor(noProg, "0025", nil, nil, catalogue: c).array?.count == 0)
        #expect(Progression.sessionsFor(noProg, lift, nil, nil, catalogue: c).array?.count == 1)
    }

    @Test func editedPlanRestartsProgression() {
        let R = cfg(["id": s("r"), "ex": .array([])])
        let oldPlan = o(["sets": n(2), "reps": n(15), "weight": n(40)])
        let logged = o(["d": s("2026-04-01"), "routineIds": .array([s("r")]),
                        "entries": .array([o(["id": s(lift), "planned": oldPlan, "target": oldPlan,
                                              "sets": .array([o(["w": n(40), "r": n(15), "done": b(true)]), o(["w": n(40), "r": n(15), "done": b(true)])])])])])
        let S = o(["unit": s("kg"), "workouts": .array([logged])])
        let edited = cfg(["id": s(lift), "sets": n(2), "reps": n(10), "weight": n(40), "prog": s("linear")])
        let d = p(S, edited, R)
        #expect(kind(d) == "hold")
        #expect(weight(d) == 40)
        #expect(reps(d) == 10)
        #expect(whyText(d) == "Plan changed, so starting from your new target.")
        // Unchanged plan progresses as usual.
        let same = p(S, cfg(["id": s(lift), "sets": n(2), "reps": n(15), "weight": n(40), "prog": s("linear")]), R)
        #expect(kind(same) == "up")
        #expect(weight(same) == 42.5)
    }

    // MARK: - applyPrescription (exact upstream fixtures)

    @Test func applyPrescriptionRewritesOnlyOpenSets() {
        let sets: JSONValue = .array([
            o(["w": n(60), "r": n(5), "done": b(true)]),
            o(["w": n(60), "r": n(5), "done": b(false)])
        ])
        let up = Progression.applyPrescription(sets, cfg(["kind": s("up"), "weight": n(62.5)])).array!
        #expect(up[0] == o(["w": n(60), "r": n(5), "done": b(true)]))
        #expect(up[1] == o(["w": n(62.5), "r": n(5), "done": b(false)]))
        let both = Progression.applyPrescription(sets, cfg(["kind": s("up"), "weight": n(42.5), "reps": n(8)])).array!
        #expect(both[1] == o(["w": n(42.5), "r": n(8), "done": b(false)]))
        // "off" and a plain first session are identity.
        #expect(Progression.applyPrescription(sets, cfg(["kind": s("off")])) == sets)
        #expect(Progression.applyPrescription(sets, cfg(["kind": s("first")])) == sets)
        #expect(Progression.applyPrescription(sets, nil) == sets)
        // Timed set: no invented weight.
        let timed: JSONValue = .array([o(["sec": n(45), "w": n(0), "done": b(false)])])
        #expect(Progression.applyPrescription(timed, cfg(["kind": s("up"), "sec": n(50)])) ==
                .array([o(["sec": n(50), "w": n(0), "done": b(false)])]))
    }

    @Test func applyPrescriptionGrowsSetsAndRowReps() {
        let three: JSONValue = .array([0, 1, 2].map { _ in o(["w": n(0), "r": n(10), "done": b(false)]) })
        let grown = Progression.applyPrescription(three, cfg(["kind": s("up"), "weight": n(0), "reps": n(10), "sets": n(4)])).array!
        #expect(grown.count == 4)
        #expect(grown[3] == o(["w": n(0), "r": n(10), "done": b(false)]))
        // Never shrinks a session.
        #expect(Progression.applyPrescription(three, cfg(["kind": s("up"), "weight": n(60), "sets": n(1)])).array?.count == 3)
        // Triple per-set aims keep a logged row.
        let rows: JSONValue = .array([
            o(["w": n(60), "r": n(10), "done": b(true)]),
            o(["w": n(60), "r": n(8), "done": b(false)]),
            o(["w": n(60), "r": n(8), "done": b(false)])
        ])
        let out = Progression.applyPrescription(rows, cfg([
            "kind": s("hold"), "weight": n(60), "reps": n(12), "sets": n(4),
            "rowReps": .array([n(12), n(12), n(12), n(8)])
        ])).array!
        #expect(out.map { $0.object?["r"]?.number } == [10, 12, 12, 8])
    }

    @Test func applyPrescriptionKeepsUnknownFields() {
        let drop: JSONValue = .array([o([
            "type": s("dropset"), "w": n(60), "r": n(5), "done": b(false),
            "drops": .array([o(["w": n(40), "r": n(8)])]), "future": s("keep")
        ])])
        let out = Progression.applyPrescription(drop, cfg(["kind": s("up"), "weight": n(62.5)])).array!
        #expect(out[0].object?["type"]?.string == "dropset")
        #expect(out[0].object?["w"]?.number == 62.5)
        #expect(out[0].object?["drops"]?.array?.count == 1)
        #expect(out[0].object?["future"]?.string == "keep")
    }

    // MARK: - progressionGuidance (progression-copy.js)

    @Test func progressionGuidancePresentationOnly() {
        let plan = cfg(["policy": s("linear"), "kind": s("up"), "weight": n(62.5),
                        "why": .array([s("Every rep last time. {0} {1} more."), n(2.5), s("kg")])])
        let g = Progression.progressionGuidance(plan)?.object
        #expect(g?["policyLabel"]?.string == "Linear progression")
        #expect(g?["why"]?.array?.first?.string == "Every rep last time. {0} {1} more.")
        #expect(Progression.progressionGuidance(cfg(["kind": s("off")])) == nil)
        #expect(Progression.progressionGuidance(cfg(["policy": s("off"), "kind": s("off")])) == nil)
        #expect(Progression.progressionGuidance(cfg(["kind": s("up")])) == nil)
    }
}

extension JSONValue {
    /// Test-only helper: merge a few fields into an object JSONValue (like JS object spread).
    func merging(_ fields: [String: JSONValue]) -> JSONValue {
        var o = object ?? [:]
        for (k, v) in fields { o[k] = v }
        return .object(o)
    }
}
