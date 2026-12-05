// SPDX-License-Identifier: AGPL-3.0-or-later
// Pure port of frontend/src/lib/progression.js (and progression-copy.js, rep-range.js).
//
// The engine is a pure function of the workout history. Nothing writes back into a finished
// workout: the log is what happened, and the next prescription is derived every time. The shared
// policy interface is the `policy` string: `policyFor` selects it, `DELOAD_AFTER` gives its
// failure budget, and `nextPrescription` dispatches on it. Every rule (linear, greyskull, double,
// triple, time) reads sessions through `readSession`, counts consecutive misses with `stallCount`,
// and returns a `why` template plus args so the suggestion stays auditable.
//
// ## Primary entry point
//
//     Progression.nextPrescription(state, config, routine, catalogue:)
//
// mirrors the JS `nextPrescription(S, cfg, routine)`. `state`, `config` and `routine` are
// JSONValue objects with exactly the upstream field names (unknown fields are preserved and
// ignored). The result is a JSONValue object `{ policy, kind, weight?, reps?, sets?, sec?,
// rowReps?, target1RM?, deloadFactor?, why }`; a field the policy has no opinion on is omitted,
// which is the Swift equivalent of the JS `undefined`. `why` is `[template, ...args]`.
//
// `catalogue` supplies the exercise facts the upstream helpers look up in EXIDX by id
// (`bp`, `eq`, `n`). The iOS `ExerciseCatalogue.all` is the natural source; pass a small map in
// tests. A missing entry behaves exactly like an unknown upstream exercise (upper-body step,
// no cardio, reps climb at zero load). Config-level flags (`mode`, `side`, `bodyweight`,
// `assisted`, `inc`, `prog`, `pyramid`) override the catalogue the same way upstream does.
//
// Other exported JS helpers (readSession, sessionsFor, stallCount, plannedOf, planChanged,
// policyFor, weightIncrement, applyPrescription, the Epley/deload helpers and the constants) are
// reproduced as public static members so callers can audit every step. No UIKit/SwiftUI.
import Foundation

public enum Progression {
    // MARK: - Constants (JS module exports)

    public static let policies: [String] = ["off", "linear", "greyskull", "double", "triple", "time"]
    public static let policiesFor: [String: [String]] = [
        "reps": ["off", "linear", "greyskull", "double", "triple"],
        "time": ["off", "time"],
        "cardio": ["off"]
    ]
    public static let policyName: [String: String] = [
        "off": "No automatic progression", "linear": "Linear progression",
        "greyskull": "Greyskull LP", "double": "Double progression",
        "triple": "Triple progression", "time": "Add time"
    ]
    public static let policyDesc: [String: String] = [
        "off": "Targets stay where you set them.",
        "linear": "Hit every rep in every set and the weight goes up. Repeated misses trigger a deload.",
        "greyskull": "Two straight sets plus a final set taken to failure. Beat the target on that set and the weight goes up (twice as much if you double the reps). One failure resets 10 %.",
        "double": "Work up through a rep range at the same weight. Reach the top of the range in every set and the weight goes up, reps back to the bottom.",
        "triple": "Reps climb to the top of the range, then a set is added, up to your most sets. All of them at the top and the weight goes up, back to your first sets and reps.",
        "time": "Hold every set for the full duration and the target goes up."
    ]
    public static let deloadFactor: Double = 0.9
    public static let deloadAfter: [String: Double] = ["linear": 3, "greyskull": 1, "double": 3, "triple": 3, "time": 3]
    public static let deloadFactorMin: Double = 0.5
    public static let deloadFactorMax: Double = 0.95
    public static let defaultSecIncrement: Double = 5
    public static let maxBWSets: Double = 6
    public static let maxTripleSets: Double = 10

    // MARK: - JSONValue coercion helpers

    /// Build an object, dropping nil values (JS `undefined` fields are omitted).
    static func obj(_ pairs: [String: JSONValue?]) -> JSONValue {
        var out: [String: JSONValue] = [:]
        for (k, v) in pairs { if let v { out[k] = v } }
        return .object(out)
    }
    static func why(_ template: String, _ args: JSONValue...) -> JSONValue {
        .array([.string(template)] + args)
    }
    static func why(_ template: String, _ args: [JSONValue]) -> JSONValue {
        .array([.string(template)] + args)
    }
    /// JS `Number(value)`: undefined -> NaN, null -> 0, numeric strings parse.
    static func jsNumber(_ v: JSONValue?) -> Double {
        guard let v else { return .nan }
        switch v {
        case .number(let x): return x
        case .null: return 0
        case .bool(let b): return b ? 1 : 0
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? 0 : (Double(t) ?? .nan)
        case .array(let a):
            if a.isEmpty { return 0 }
            if a.count == 1 { return jsNumber(a[0]) }
            return .nan
        case .object: return .nan
        }
    }
    /// JS `Number(x) || 0` / `+x || 0`.
    static func numOrZero(_ v: JSONValue?) -> Double {
        let x = jsNumber(v)
        return x.isNaN ? 0 : x
    }
    /// JS truthiness, used by every `||` chain.
    static func truthy(_ v: JSONValue?) -> Bool {
        guard let v else { return false }
        switch v {
        case .null: return false
        case .bool(let b): return b
        case .number(let x): return !x.isNaN && x != 0
        case .string(let s): return !s.isEmpty
        case .array, .object: return true
        }
    }
    /// JS `a || fallback` for numeric reads.
    static func jsOr(_ a: JSONValue?, _ fallback: Double) -> Double {
        truthy(a) ? numOrZero(a) : fallback
    }
    /// JS `Math.round` (half toward +infinity), not Swift's `.rounded()`.
    static func jsRound(_ x: Double) -> Double { (x + 0.5).rounded(.down) }
    static func round1(_ v: Double) -> Double { jsRound(v * 10) / 10 }

    // MARK: - Exercise catalogue classification

    /// The per-id exercise facts upstream reads from EXIDX. `byID` maps an id to
    /// `{"bp": String, "eq": String, "n": String}`; build it from ExerciseCatalogue.all.
    public struct Catalogue: Sendable {
        public var byID: [String: [String: JSONValue]]
        public init(byID: [String: [String: JSONValue]] = [:]) { self.byID = byID }
        public init(_ rows: [[String: JSONValue]]) {
            var map: [String: [String: JSONValue]] = [:]
            for row in rows { if let id = row["id"]?.string { map[id] = row } }
            self.byID = map
        }
    }

    static let heavyBodyParts: Set<String> = ["upper legs", "lower legs", "back", "hips", "glutes"]
    static let bodyweightEquipment: Set<String> = ["body weight", "band", "resistance band"]
    static let loadedEquipment: Set<String> = [
        "barbell", "ez barbell", "olympic barbell", "trap bar", "dumbbell", "kettlebell",
        "clubbell", "macebell", "cable", "leverage machine", "smith machine", "sled machine", "weighted"
    ]

    struct Ctx {
        let catalogue: Catalogue?
        func ex(_ id: String?) -> [String: JSONValue]? {
            guard let id else { return nil }
            return catalogue?.byID[id]
        }
        func eq(_ id: String?) -> String? { ex(id)?["eq"]?.string }
        func bp(_ id: String?) -> String? { ex(id)?["bp"]?.string }
        func name(_ id: String?) -> String? { ex(id)?["n"]?.string }
        func isCardio(_ id: String?) -> Bool { bp(id) == "cardio" }
        func isBodyweightEq(_ id: String?) -> Bool { bodyweightEquipment.contains(eq(id) ?? "") }
        func isLoadedEq(_ id: String?) -> Bool { loadedEquipment.contains(eq(id) ?? "") }
        func isHeavy(_ id: String?) -> Bool { heavyBodyParts.contains(bp(id) ?? "") }

        static func matches(_ pattern: String, _ text: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        func assistedShape(_ o: [String: JSONValue]?) -> Bool {
            guard let o else { return false }
            if let a = o["assisted"]?.bool { return a }
            return o["eq"]?.string == "leverage machine"
                && Ctx.matches(#"\bassist(ed)?\b"#, o["n"]?.string ?? "")
        }
        /// JS `isAssisted(cfg)`: config overrides, else catalogue by id, else the config itself.
        func isAssisted(_ cfg: JSONValue?) -> Bool {
            guard let o = cfg?.object else { return false }
            if let a = o["assisted"]?.bool { return a }
            if let t = o["target"]?.object, let a = t["assisted"]?.bool { return a }
            return assistedShape(ex(o["id"]?.string) ?? o)
        }
        func isAssistedID(_ id: String?) -> Bool { assistedShape(ex(id)) }
        func defaultIncrement(_ id: String?, _ unit: String) -> Double {
            let heavy = isHeavy(id)
            if unit == "lb" { return heavy ? 10 : 5 }
            return heavy ? 5 : 2.5
        }
    }

    static func modeOf(_ cfg: JSONValue?, _ ctx: Ctx) -> String {
        let o = cfg?.object ?? [:]
        if let m = o["mode"]?.string, ["reps", "time", "cardio"].contains(m) { return m }
        if let v = o["min"], v != .null { return "cardio" }
        if let v = o["speed"], v != .null { return "cardio" }
        return ctx.isCardio(o["id"]?.string) ? "cardio" : "reps"
    }
    static func isPerSide(_ cfg: JSONValue?) -> Bool { truthy(cfg?.object?["side"]) }
    static func repStep(_ cfg: JSONValue?) -> Double { isPerSide(cfg) ? 2 : 1 }
    static func isBw(_ cfg: JSONValue?, _ ctx: Ctx) -> Bool {
        let o = cfg?.object ?? [:]
        if let bw = o["bodyweight"] { return truthy(bw) }
        return ctx.isBodyweightEq(o["id"]?.string)
    }
    static func isPyramid(_ cfg: JSONValue?) -> Bool {
        let o = cfg?.object ?? [:]
        guard let list = o["pyramid"]?.array, !list.isEmpty else { return false }
        return (o["mode"]?.string ?? "reps") == "reps"
    }
    /// Bodyweight / no-load / assistance equipment climbs reps at zero load.
    static func climbsReps(_ cfg: JSONValue?, _ ctx: Ctx) -> Bool {
        isBw(cfg, ctx) || !ctx.isLoadedEq(cfg?.object?["id"]?.string) || ctx.isAssisted(cfg)
    }

    // MARK: - Public helpers mirroring JS module exports

    public static func defaultIncrement(_ id: String?, _ unit: String = "kg", catalogue: Catalogue? = nil) -> Double {
        Ctx(catalogue: catalogue).defaultIncrement(id, unit)
    }
    public static func weightIncrement(_ cfg: JSONValue?, _ unit: String = "kg", catalogue: Catalogue? = nil) -> Double {
        let o = cfg?.object ?? [:]
        let inc = numOrZero(o["inc"])
        return inc > 0 ? inc : Ctx(catalogue: catalogue).defaultIncrement(o["id"]?.string, unit)
    }
    public static func policyFor(_ cfg: JSONValue?, _ routine: JSONValue? = nil, _ mode: String? = nil, catalogue: Catalogue? = nil) -> String {
        let ctx = Ctx(catalogue: catalogue)
        if isPyramid(cfg) { return "off" }
        let m = mode ?? modeOf(cfg, ctx)
        let allowed = policiesFor[m] ?? ["off"]
        // JS `(cfg && cfg.prog) || (routine && routine.prog) || default`: a truthy but
        // nonsensical override (e.g. a number) is preserved as an unmatched pick -> "off".
        let pick: String
        if truthy(cfg?.object?["prog"]) { pick = cfg?.object?["prog"]?.string ?? "" }
        else if truthy(routine?.object?["prog"]) { pick = routine?.object?["prog"]?.string ?? "" }
        else { pick = m == "reps" ? "linear" : "off" }
        return allowed.contains(pick) ? pick : "off"
    }

    public static func isValidDeloadFactor(_ value: JSONValue?) -> Bool {
        let f = jsNumber(value)
        return f.isFinite && f >= deloadFactorMin && f <= deloadFactorMax
    }
    public static func deloadFactorOf(_ cfg: JSONValue?) -> Double {
        let v = cfg?.object?["deloadFactor"]
        return isValidDeloadFactor(v) ? jsNumber(v) : deloadFactor
    }
    public static func epley1RM(_ weight: JSONValue?, _ reps: JSONValue?) -> Double? {
        let w = jsNumber(weight), r = jsNumber(reps)
        guard w.isFinite, r.isFinite, w > 0, r >= 1 else { return nil }
        let result = w * (1 + r / 30)
        return result.isFinite && result > 0 ? round1(result) : nil
    }
    public static func deloadTarget1RM(_ weight: JSONValue?, _ reps: JSONValue?, _ factor: Double = 0.9, perSide: Bool = false) -> Double? {
        let base = epley1RM(weight, perSide ? .number(jsNumber(reps) / 2) : reps)
        let f = isValidDeloadFactor(.number(factor)) ? factor : deloadFactor
        guard let base else { return nil }
        return round1(base * f)
    }

    public static func snapWeight(_ v: Double, _ step: Double) -> Double {
        step > 0 ? round1(jsRound(v / step) * step) : round1(v)
    }
    public static func addStep(_ w: JSONValue?, _ step: Double, _ inc: Double) -> Double {
        let v = numOrZero(w)
        let onGrid = inc > 0 && abs(v - jsRound(v / inc) * inc) <= 0.1
        let next = v + step
        return max(0, onGrid ? snapWeight(next, inc) : round1(next))
    }
    public static func stepWeight(_ value: JSONValue?, _ step: Double, _ direction: Double) -> Double {
        addStep(.number(numOrZero(value)), direction * step, step)
    }
    public static func deloadTo(_ cur: Double, _ step: Double, _ factor: Double = deloadFactor) -> Double {
        var next = snapWeight(cur * factor, step)
        if next >= cur { next = snapWeight(cur - step, step) }
        return max(step, next)
    }

    /// Port of lib/rep-range.js normalizeRepRange.
    static func normalizeRepRange(_ reps: JSONValue?, _ repsMin: JSONValue?, _ stride: Double = 1) -> (reps: Double, repsMin: Double) {
        let step = (stride == stride.rounded() && stride > 0) ? stride : 1
        func positiveInt(_ v: JSONValue?, _ fallback: Double) -> Double {
            let x = jsNumber(v)
            return x.isFinite && x > 0 ? max(1, jsRound(x)) : fallback
        }
        func align(_ value: Double, _ s: Double) -> Double {
            max(s, (value / s).rounded(.up) * s)
        }
        let upper = align(positiveInt(reps, 10), step)
        let lower = align(positiveInt(repsMin, max(1, upper - 2)), step)
        return lower >= upper ? (lower + step, lower) : (upper, lower)
    }

    static func positiveGridAround(_ ideal: Double, _ step: Double, _ maxWeight: Double, _ strictLower: Bool) -> [Double] {
        guard ideal > 0, step > 0, maxWeight > 0 else { return [] }
        let low = (ideal / step).rounded(.down) * step
        let high = (ideal / step).rounded(.up) * step
        var seen = Set<Double>(); var values: [Double] = []
        for v in [low, high] {
            let s = snapWeight(v, step)
            if seen.insert(s).inserted { values.append(s) }
        }
        return values.filter { v in
            v > 0 && v <= maxWeight + 1e-9 && (!strictLower || v < maxWeight - 1e-9)
        }.sorted()
    }

    // MARK: - Owned weights (lib/dumbbells.js)

    static func tidy(_ w: Double) -> Double { jsRound(w * 1000) / 1000 }
    static func cleanWeights(_ list: JSONValue?) -> [Double] {
        guard let arr = list?.array else { return [] }
        var seen = Set<Double>()
        for v in arr {
            let x = jsNumber(v)
            if x.isFinite && x > 0 && x < 10_000 { seen.insert(tidy(x)) }
        }
        return seen.sorted()
    }
    static func unitOf(_ S: JSONValue?) -> String { S?.object?["unit"]?.string == "lb" ? "lb" : "kg" }
    static func dumbbellsOf(_ S: JSONValue?) -> [Double] {
        cleanWeights(S?.object?["dumbbells"]?.object?[unitOf(S)]?.object?["weights"])
    }
    static let lbKg: Double = 0.45359237
    static func stackOf(_ S: JSONValue?, _ exId: String?) -> [Double] {
        guard let exId, let e = S?.object?["stackWeights"]?.object?[exId]?.object else { return [] }
        let ws = cleanWeights(e["weights"])
        let from = e["unit"]?.string == "lb" ? "lb" : "kg", to = unitOf(S)
        if from == to { return ws }
        let factor = to == "lb" ? 1 / lbKg : lbKg
        var seen = Set<Double>()
        for w in ws { seen.insert(tidy(jsRound(w * factor * 10) / 10)) }
        return seen.sorted()
    }
    static func dbLoadOf(_ value: JSONValue?) -> String? {
        let m = value?.object?["mode"]?.string ?? value?.string
        return ["each", "total", "as"].contains(m ?? "") ? m : nil
    }
    static func dbLoadFor(_ S: JSONValue?, _ cfg: JSONValue?) -> String {
        let id = cfg?.object?["id"]?.string
        return dbLoadOf(cfg?.object?["dbLoad"])
            ?? dbLoadOf(S?.object?["dbLoad"]?.object?[id ?? ""])
            ?? "as"
    }
    static func bellsIn(_ cfg: JSONValue?, _ ctx: Ctx) -> Int {
        if isPerSide(cfg) { return 1 }
        if Ctx.matches("\\b(one|single)[- ]?(arm|hand|handed)\\b", ctx.name(cfg?.object?["id"]?.string) ?? "") { return 1 }
        return 2
    }
    static func ownedWeightsFor(_ S: JSONValue?, _ cfg: JSONValue?, _ ctx: Ctx) -> [Double]? {
        let o = cfg?.object ?? [:]
        let bw = o["bodyweight"] != nil ? truthy(o["bodyweight"]!) : ctx.isBodyweightEq(o["id"]?.string)
        if bw { return nil }
        let stack = ctx.isAssisted(cfg) ? [] : stackOf(S, o["id"]?.string)
        if !stack.isEmpty { return stack }
        if ctx.eq(o["id"]?.string) != "dumbbell" { return nil }
        let ws = dumbbellsOf(S)
        if ws.isEmpty { return nil }
        return dbLoadFor(S, cfg) == "total" && bellsIn(cfg, ctx) == 2 ? ws.map { tidy($0 * 2) } : ws
    }
    static func ownedKindFor(_ S: JSONValue?, _ cfg: JSONValue?, _ ctx: Ctx) -> String? {
        guard ownedWeightsFor(S, cfg, ctx) != nil else { return nil }
        return stackOf(S, cfg?.object?["id"]?.string).isEmpty ? "dumbbells" : "stack"
    }
    static func ownedUp(_ ws: [Double]?, _ w: Double, _ n: Int = 1) -> Double? {
        let above = (ws ?? []).filter { $0 > numOrZero(.number(w)) + 1e-6 }
        guard !above.isEmpty else { return nil }
        return above[min(n, above.count) - 1]
    }
    static func ownedDeload(_ ws: [Double]?, _ w: Double, _ factor: Double) -> Double {
        let below = (ws ?? []).filter { $0 < w - 1e-6 }
        guard !below.isEmpty else { return w }
        let ideal = w * factor
        return below.reduce(below[0]) { best, x in
            let dx = abs(x - ideal), db = abs(best - ideal)
            return dx < db - 1e-6 || (dx <= db + 1e-6 && x > best) ? x : best
        }
    }
    static func ownedAround(_ ideal: Double, _ ws: [Double]?, _ max: Double, _ strict: Bool) -> [Double] {
        guard ideal > 0, max > 0 else { return [] }
        let ok = (ws ?? []).filter { x in x > 0 && x <= max + 1e-9 && (!strict || x < max - 1e-9) }
        let low = ok.filter { $0 <= ideal + 1e-6 }.last
        let high = ok.first { $0 >= ideal - 1e-6 }
        var seen = Set<Double>(); var out: [Double] = []
        for x in [low, high].compactMap({ $0 }) where seen.insert(x).inserted { out.append(x) }
        return out.sorted()
    }

    // MARK: - Epley deload candidate selector

    struct DeloadSelection {
        let weight: Double, reps: Double, target1RM: Double, factor: Double, upper: Double, bottom: Double
    }
    /// Bounded load/reps pair nearest an Epley target. Lexicographic: hard constraints, closest
    /// 1RM, fewest rep changes, greater load. `owned` replaces the step grid with owned bells.
    static func selectDeloadCandidate(
        currentWeight: Double, targetWeight: JSONValue?, targetReps: JSONValue?, step: Double,
        factor: Double, reps: JSONValue?, repsMin: JSONValue?, perSide: Bool, owned: [Double]?
    ) -> DeloadSelection? {
        let current = currentWeight
        let baseWeight = numOrZero(targetWeight)
        let baseReps = numOrZero(targetReps)
        let stride = perSide ? 2.0 : 1.0
        let upper = max(stride, (baseReps / stride).rounded(.up) * stride)
        let range = repsMin != nil ? normalizeRepRange(reps, repsMin, stride) : nil
        let top = range.map { min($0.reps, max($0.repsMin, upper)) } ?? upper
        let bottom = range?.repsMin ?? top
        var repValues: [Double] = []
        var r = top
        while r >= bottom { repValues.append(r); r -= stride }
        let target1RM = deloadTarget1RM(.number(baseWeight), .number(upper), factor, perSide: perSide)
        guard current > 0, let t1 = target1RM, !repValues.isEmpty, step > 0 else { return nil }

        struct C { let weight: Double, reps: Double, epley: Double, error: Double, repChange: Double, fallback: Bool }
        var candidates: [C] = []
        for cr in repValues {
            let ideal = t1 / (1 + (perSide ? cr / 2 : cr) / 30)
            let allowCurrent = repsMin != nil && cr < upper
            var grid = owned != nil
                ? ownedAround(ideal, owned, current, !allowCurrent)
                : positiveGridAround(ideal, step, current, !allowCurrent)
            if allowCurrent && !grid.contains(current) { grid.append(current) }
            for cw in grid {
                let e = epley1RM(.number(cw), .number(perSide ? cr / 2 : cr)) ?? 0
                candidates.append(C(weight: cw, reps: cr, epley: e, error: abs(e - t1),
                                    repChange: abs(cr - upper), fallback: false))
            }
        }
        if candidates.isEmpty {
            for cr in repValues {
                let e = epley1RM(.number(current), .number(perSide ? cr / 2 : cr)) ?? 0
                candidates.append(C(weight: current, reps: cr, epley: e, error: abs(e - t1),
                                    repChange: abs(cr - upper), fallback: true))
            }
        }
        guard !candidates.isEmpty else { return nil }
        let best = candidates.sorted { a, b in
            if a.error != b.error { return a.error < b.error }
            if a.repChange != b.repChange { return a.repChange < b.repChange }
            if a.weight != b.weight { return a.weight > b.weight }
            return a.reps > b.reps
        }[0]
        return DeloadSelection(weight: best.weight, reps: best.reps, target1RM: t1,
                               factor: deloadFactorOf(.object(["deloadFactor": .number(factor)])),
                               upper: upper, bottom: bottom)
    }

    // MARK: - Plan stamping (issue #275)

    static let planKeys = ["sets", "reps", "repsMin", "sec", "setsMax"]
    /// What a routine asks for, stamped on every entry a session builds.
    public static func plannedOf(_ cfg: JSONValue?, catalogue: Catalogue? = nil) -> JSONValue {
        let o = cfg?.object ?? [:]
        let mode = modeOf(cfg, Ctx(catalogue: catalogue))
        var out: [String: JSONValue] = ["sets": .number(max(1, jsOr(o["sets"], 1)))]
        if mode == "reps" && jsNumber(o["reps"]) > 0 { out["reps"] = o["reps"] }
        if mode == "reps" && jsNumber(o["repsMin"]) > 0 { out["repsMin"] = o["repsMin"] }
        if mode == "time" && jsNumber(o["sec"]) > 0 { out["sec"] = o["sec"] }
        if mode == "reps" && jsNumber(o["setsMax"]) > 0 { out["setsMax"] = o["setsMax"] }
        if let w = o["weight"] { out["weight"] = w }
        return .object(out)
    }
    static func samePlan(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
        let ao = a?.object ?? [:], bo = b?.object ?? [:]
        return planKeys.allSatisfy { k in (ao[k] ?? .null) == (bo[k] ?? .null) }
    }
    public static func planChanged(_ planned: JSONValue?, _ cfg: JSONValue?, catalogue: Catalogue? = nil) -> Bool {
        guard let planned, planned != .null else { return false }
        return !samePlan(planned, plannedOf(cfg, catalogue: catalogue))
    }
    /// Presentation-only view (progression-copy.js).
    public static func progressionGuidance(_ plan: JSONValue?) -> JSONValue? {
        guard let p = plan?.object, let whyValue = p["why"], p["kind"]?.string != "off",
              p["policy"]?.string != "off", let policy = p["policy"]?.string,
              let label = policyName[policy] else { return nil }
        return .object(["policyLabel": .string(label), "why": whyValue])
    }

    // MARK: - Row/session semantics (workout-model.js, backoff.js, history.js)

    /// Explicit phase wins over the legacy warmup boolean (workout-model.js phaseForSet).
    static func isWarmupRow(_ s: JSONValue?) -> Bool {
        let o = s?.object ?? [:]
        if let phase = o["phase"], phase != .null, !(phase.string?.isEmpty ?? true) {
            let token = (phase.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return ["warmup", "warm-up", "warm_up"].contains(token)
        }
        return o["warmup"]?.bool == true
    }
    /// backoff.js backoffAt: weight of work set k below a top set, snapped to the grid.
    static func backoffAt(_ top: Double, _ k: Double, _ step: Double) -> Double {
        let t = numOrZero(.number(top)), s = numOrZero(.number(step))
        guard t > 0, s > 0, k > 0 else { return t }
        let raw = t - k * s
        let onGrid = abs(t - jsRound(t / s) * s) <= 0.1
        let v = onGrid ? round1(jsRound(raw / s) * s) : round1(raw)
        return max(min(t, s), v)
    }
    /// The load a session is judged by: least help on an assistance machine, else the max.
    static func loadOf(_ entry: JSONValue?, _ sets: [JSONValue], _ ctx: Ctx) -> Double {
        let done = sets.filter { $0.object?["done"]?.bool == true }.map { numOrZero($0.object?["w"]) }
        let eo = entry?.object ?? [:]
        let subject: JSONValue? = (eo["id"]?.string) != nil ? .object(["id": eo["id"]!]) : entry
        if !ctx.isAssisted(subject) { return max(0, done.max() ?? 0) }
        let loaded = done.filter { $0 > 0 }
        return loaded.isEmpty ? 0 : loaded.min()!
    }

    /// Reduce one finished workout entry to what a policy needs to judge it.
    /// An entry without its own `target` is judged against `fallback`, the exercise's current plan.
    public static func readSession(_ entry: JSONValue?, _ fallback: JSONValue? = nil, catalogue: Catalogue? = nil) -> JSONValue {
        .object(readSessionDict(entry, fallback, Ctx(catalogue: catalogue)))
    }

    static func readSessionDict(_ entry: JSONValue?, _ fallback: JSONValue?, _ ctx: Ctx) -> [String: JSONValue] {
        let eo = entry?.object ?? [:]
        let ownTarget = eo["target"]?.object
        let target: [String: JSONValue] = ownTarget ?? (fallback?.object ?? [:])
        var modeCfg = target
        if let id = eo["id"] { modeCfg["id"] = id }
        let mode = modeOf(.object(modeCfg), ctx)
        let logged = (eo["sets"]?.array ?? []).filter { !isWarmupRow($0) }

        var rowGoals: [Double]? = nil
        if mode == "reps", ownTarget != nil, let rg = target["rowReps"]?.array, !rg.isEmpty {
            rowGoals = rg.map { max(0, numOrZero($0)) }
        }
        let plannedRows = rowGoals.map { Double($0.count) }
            ?? jsOr(target["sets"], Double(logged.count))
        let planned = mode == "time" && isPerSide(.object(target)) ? plannedRows * 2 : plannedRows
        let enough = Double(logged.count) >= planned
        let sets: [JSONValue] = ownTarget != nil
            ? Array(logged.prefix(Int(max(1, planned))))
            : logged

        if mode == "time" {
            let goal = jsOr(target["sec"], 0)
            let held = sets.map { s -> Double in
                s.object?["done"]?.bool == true ? jsOr(s.object?["sec"], 0) : 0
            }
            return [
                "mode": .string(mode), "target": .object(target), "goal": .number(goal),
                "held": .array(held.map { .number($0) }),
                "weight": .number(loadOf(entry, sets, ctx)),
                "best": .number(max(0, held.max() ?? 0)),
                "ok": .bool(goal > 0 && enough && !held.isEmpty && held.allSatisfy { $0 >= goal })
            ]
        }
        let goal = rowGoals.map { $0.max() ?? 0 } ?? jsOr(target["reps"], 0)
        let step = ownTarget != nil ? numOrZero(target["backoffStep"]) : 0
        let top = step > 0 && !sets.isEmpty ? numOrZero(sets[0].object?["w"]) : 0
        func heavyEnough(_ s: JSONValue, _ k: Int) -> Bool {
            !(top > 0) || k == 0 || numOrZero(s.object?["w"]) >= backoffAt(top, Double(k), step) - 0.05
        }
        let reps = sets.enumerated().map { (k, s) -> Double in
            (s.object?["done"]?.bool == true && heavyEnough(s, k)) ? jsOr(s.object?["r"], 0) : 0
        }
        let goals = rowGoals
        return [
            "mode": .string(mode), "target": .object(target), "goal": .number(goal),
            "reps": .array(reps.map { .number($0) }),
            "weight": .number(loadOf(entry, sets, ctx)),
            "count": .number(Double(reps.count)),
            "low": .number(reps.isEmpty ? 0 : reps.min()!),
            "amrap": .number(reps.isEmpty ? 0 : reps[reps.count - 1]),
            "ok": .bool(goal > 0 && enough && !reps.isEmpty && reps.enumerated().allSatisfy { (k, r) in
                let g = goals.map { k < $0.count ? $0[k] : goal } ?? goal
                return r >= g
            })
        ]
    }

    // MARK: - Session history (sessionsFor, issue #216/#275, entryExcluded)

    static func entryExcluded(_ w: JSONValue?, _ entry: JSONValue?) -> Bool {
        w?.object?["excludeFromProgression"]?.bool == true || entry?.object?["noProg"]?.bool == true
    }
    static func entryRoutineId(_ w: JSONValue?, _ en: JSONValue?) -> String? {
        let wo = w?.object ?? [:], eo = en?.object ?? [:]
        if truthy(eo["rid"]) { return eo["rid"]?.string }
        let entries = wo["entries"]?.array ?? []
        if entries.contains(where: { truthy($0.object?["rid"]) }) { return nil }
        if let ids = wo["routineIds"]?.array { return ids.first?.string }
        if let single = wo["routineIds"]?.string { return single }
        return wo["routineId"]?.string
    }
    static func lastAcrossRoutines(_ S: JSONValue?) -> Bool { S?.object?["lastFrom"]?.string == "any" }

    public static func sessionsFor(_ S: JSONValue?, _ exId: String, _ fallback: JSONValue? = nil, _ rid: String? = nil, catalogue: Catalogue? = nil) -> JSONValue {
        .array(sessionsForDicts(S, exId, fallback, rid, Ctx(catalogue: catalogue)).map { .object($0) })
    }

    static func sessionsForDicts(_ S: JSONValue?, _ exId: String, _ fallback: JSONValue?, _ rid: String?, _ ctx: Ctx) -> [[String: JSONValue]] {
        let ctx = ctx
        if let rid, !lastAcrossRoutines(S) {
            let own = sessionsIn(S, exId, fallback, rid, ctx)
            if !own.isEmpty { return own }
        }
        return sessionsIn(S, exId, fallback, nil, ctx)
    }
    static func sessionsIn(_ S: JSONValue?, _ exId: String, _ fallback: JSONValue?, _ rid: String?, _ ctx: Ctx) -> [[String: JSONValue]] {
        var out: [[String: JSONValue]] = []
        for w in (S?.object?["workouts"]?.array ?? []) {
            let wo = w.object ?? [:]
            guard let entry = (wo["entries"]?.array ?? []).first(where: { e in
                guard let o = e.object, o["id"]?.string == exId else { return false }
                return rid == nil || entryRoutineId(w, e) == rid
            }) else { continue }
            if entryExcluded(w, entry) { continue }
            let hasDone = (entry.object?["sets"]?.array ?? []).contains { s in
                s.object?["done"]?.bool == true && !isWarmupRow(s)
            }
            guard hasDone else { continue }
            var s = readSessionDict(entry, fallback, ctx)
            s["d"] = wo["d"] ?? .null
            if let slot = entryRoutineId(w, entry), truthy(.string(slot)) { s["rid"] = .string(slot) }
            if let planned = entry.object?["planned"], truthy(planned) { s["planned"] = planned }
            out.append(s)
        }
        return out
    }

    // MARK: - Stall counting

    static func sameRows(_ a: [String: JSONValue], _ b: [String: JSONValue]) -> Bool {
        let ra = a["target"]?.object?["rowReps"] ?? .null
        let rb = b["target"]?.object?["rowReps"] ?? .null
        return ra == rb
    }
    static func tripleActive(_ s: [String: JSONValue]) -> Double {
        let rows = s["target"]?.object?["rowReps"]?.array
        let reps = s["reps"]?.array ?? []
        guard let rows, !rows.isEmpty else { return jsOr(s["low"], 0) }
        let allEqual = rows.allSatisfy { $0 == rows[0] }
        if allEqual {
            return (0..<rows.count).map { k in numOrZero(k < reps.count ? reps[k] : nil) }.min() ?? 0
        }
        return numOrZero(rows.count - 1 < reps.count ? reps[rows.count - 1] : nil)
    }
    static func stallCountDicts(_ sessions: [[String: JSONValue]], _ policy: String?) -> Double {
        var n = 0.0
        let count = sessions.count
        var i = count - 1
        while i >= 0 {
            if sessions[i]["ok"]?.bool == true { break }
            if i < count - 1 && sessions[i]["weight"] != sessions[i + 1]["weight"] { break }
            if i < count - 1, let pa = sessions[i]["planned"], let pb = sessions[i + 1]["planned"],
               truthy(pa), truthy(pb), !samePlan(pa, pb) { break }
            if policy == "double" {
                var run: [Double] = []
                var j = i - 1
                while j >= 0 && sessions[j]["weight"] == sessions[i]["weight"] {
                    run.append(jsOr(sessions[j]["low"], 0)); j -= 1
                }
                if !run.isEmpty && jsOr(sessions[i]["low"], 0) > (run.max() ?? 0) { break }
            }
            if policy == "triple" {
                var run: [Double] = []
                var j = i - 1
                while j >= 0 && sessions[j]["weight"] == sessions[i]["weight"] && sameRows(sessions[j], sessions[i]) {
                    run.append(tripleActive(sessions[j])); j -= 1
                }
                if !run.isEmpty && tripleActive(sessions[i]) > (run.max() ?? 0) { break }
            }
            n += 1
            i -= 1
        }
        return n
    }
    public static func stallCount(_ sessions: JSONValue?, _ policy: String? = nil) -> Double {
        stallCountDicts((sessions?.array ?? []).compactMap { $0.object }, policy)
    }

    // MARK: - Triple helpers

    /// JS `Math.round(Number(x)) || fallback` (0 and NaN lose to the fallback).
    static func roundOr(_ v: JSONValue?, _ fallback: Double) -> Double {
        let r = jsRound(jsNumber(v))
        return r.isNaN || r == 0 ? fallback : r
    }
    public static func tripleSetsOf(_ cfg: JSONValue?, catalogue: Catalogue? = nil) -> (setsMin: Double, setsMax: Double) {
        let o = cfg?.object ?? [:]
        let setsMin = max(1, roundOr(o["sets"], 1))
        let setsMax = max(setsMin, min(maxTripleSets, roundOr(o["setsMax"], setsMin)))
        return (setsMin, setsMax)
    }
    static func tripleRowsOf(_ session: [String: JSONValue], _ setsMin: Double, _ setsMax: Double, _ range: (reps: Double, repsMin: Double)) -> [Double] {
        let t = session["target"]?.object ?? [:]
        if let own = t["rowReps"]?.array, !own.isEmpty {
            return own.map { max(0, numOrZero($0)) }
        }
        let n = min(setsMax, max(setsMin, jsOr(t["sets"], setsMin)))
        let raw = jsOr(t["reps"], jsOr(session["goal"], range.repsMin))
        let reps = min(range.reps, max(range.repsMin, raw))
        return Array(repeating: reps, count: Int(n))
    }

    // MARK: - nextPrescription

    /// The next prescription for one exercise. See the top-of-file doc for the full contract.
    /// Mirrors JS `nextPrescription(S, cfg, routine)`.
    public static func nextPrescription(_ S: JSONValue?, _ cfg: JSONValue?, _ routine: JSONValue? = nil, catalogue: Catalogue? = nil) -> JSONValue {
        .object(nextPrescriptionDict(S, cfg, routine, Ctx(catalogue: catalogue)))
    }

    static func nextPrescriptionDict(_ S: JSONValue?, _ cfg: JSONValue?, _ routine: JSONValue?, _ ctx: Ctx) -> [String: JSONValue] {
        let cfg = cfg
        let cfgO = cfg?.object ?? [:]
        let mode = modeOf(cfg, ctx)
        let policy = policyFor(cfg, routine, mode, catalogue: ctx.catalogue)
        let unit = S?.object?["unit"]?.string ?? "kg"
        let inc = mode == "time"
            ? (numOrZero(cfgO["inc"]) > 0 ? numOrZero(cfgO["inc"]) : defaultSecIncrement)
            : weightIncrement(cfg, unit, catalogue: ctx.catalogue)
        let result = { (_ kind: String, _ fields: [String: JSONValue?], _ why: JSONValue) -> [String: JSONValue] in
            var o: [String: JSONValue] = ["policy": .string(policy), "kind": .string(kind)]
            for (k, v) in fields { if let v { o[k] = v } }
            o["why"] = why
            return o
        }
        if policy == "off" { return ["policy": .string(policy), "kind": .string("off")] }

        // Assistance machines progress downwards; owned bells/stacks walk their list.
        let assisted = ctx.isAssisted(cfg)
        let owned: [Double]? = mode == "reps" && !assisted ? ownedWeightsFor(S, cfg, ctx) : nil
        func harder(_ weight: Double, _ step: Double) -> Double {
            if assisted { return max(0, addStep(.number(weight), -step, inc)) }
            if let owned { return ownedUp(owned, weight, step > inc ? 2 : 1) ?? weight }
            return addStep(.number(weight), step, inc)
        }
        func easier(_ weight: Double) -> Double {
            if assisted { return addStep(.number(weight), inc, inc) }
            if let owned { return ownedDeload(owned, weight, deloadFactor) }
            return deloadTo(weight, inc)
        }
        func topped(_ weight: Double) -> Bool {
            guard let owned else { return false }
            return ownedUp(owned, weight) == nil
        }
        let onStack = owned != nil && ownedKindFor(S, cfg, ctx) == "stack"
        func toppedOut(_ weight: Double, _ extra: [String: JSONValue?] = [:]) -> [String: JSONValue] {
            var fields = extra; fields["weight"] = .number(weight)
            return result("hold", fields, why(onStack
                ? "That’s the whole stack: {0} {1} is the heaviest it goes, so the weight stays."
                : "You’ve outgrown the rack: {0} {1} is your heaviest dumbbell, so the weight stays.",
                .number(weight), .string(unit)))
        }

        // The routine's own sessions, or the exercise's whole history when it has none.
        let exId = cfgO["id"]?.string ?? ""
        let all = sessionsForDicts(S, exId, cfg, routine?.object?["id"]?.string, ctx)
            .filter { $0["mode"]?.string == mode }
        let last = all.last
        let triple = policy == "triple" && mode == "reps"
        let range3 = triple ? normalizeRepRange(cfgO["reps"] ?? .number(10), cfgO["repsMin"], repStep(cfg)) : nil
        let sets3 = triple ? tripleSetsOf(cfg, catalogue: ctx.catalogue) : nil
        func startRows(_ reps: Double) -> [Double] { Array(repeating: reps, count: Int(sets3!.setsMin)) }

        guard let last else {
            if triple {
                let rr = startRows(range3!.repsMin)
                return result("first", [
                    "reps": .number(range3!.repsMin), "sets": .number(sets3!.setsMin),
                    "rowReps": .array(rr.map { .number($0) })
                ], why("Nothing logged yet, so this session sets the baseline."))
            }
            return result("first", [:], why("Nothing logged yet, so this session sets the baseline."))
        }

        // Restart from the plan when the last session was built from a different one (edited plan
        // or a session borrowed from another routine).
        let across = lastAcrossRoutines(S)
        let lastRid = last["rid"]?.string
        let rid = routine?.object?["id"]?.string
        let borrowed = rid != nil && !across && lastRid != rid
        let ownPlan = !across || rid == nil || lastRid == rid
        let lastPlanned = last["planned"]
        let changed = (truthy(lastPlanned) && ownPlan)
            ? planChanged(lastPlanned, cfg, catalogue: ctx.catalogue)
            : borrowed
        if changed {
            let whyText = borrowed
                ? "First time in this routine, so starting from its own target."
                : "Plan changed, so starting from your new target."
            let planWeight = numOrZero(cfgO["weight"])
            let plannedWeight = lastPlanned?.object?["weight"]
            let weightWasEdited = planWeight > 0 && truthy(lastPlanned)
                && (plannedWeight ?? .null) != cfgO["weight"]
            var setFields: [String: JSONValue?] = [:]
            if weightWasEdited { setFields["weight"] = cfgO["weight"]! }
            let w = why(whyText)
            if mode == "time" {
                var f = setFields
                f["sec"] = jsOr(cfgO["sec"], jsOr(last["goal"], 0)) > 0
                    ? .number(jsOr(cfgO["sec"], jsOr(last["goal"], 0))) : nil
                return result("hold", f, w)
            }
            let lastWeight = jsOr(last["weight"], 0)
            if setFields["weight"] == nil && lastWeight <= 0 && climbsReps(cfg, ctx) {
                return result("hold", ["weight": .number(0), "reps": cfgO["reps"].flatMap { jsNumber($0) > 0 ? $0 : nil }], w)
            }
            var held = setFields
            if held["weight"] == nil {
                if lastWeight > 0 { held["weight"] = .number(lastWeight) }
                else if planWeight > 0 { held["weight"] = .number(planWeight) }
            }
            if triple {
                let aim = setFields["weight"] != nil ? range3!.repsMin
                    : min(range3!.reps, max(range3!.repsMin, jsOr(last["low"], 0) + repStep(cfg)))
                held["reps"] = .number(aim); held["sets"] = .number(sets3!.setsMin)
                held["rowReps"] = .array(startRows(aim).map { .number($0) })
                return result("hold", held, w)
            }
            if policy == "double" {
                let range = normalizeRepRange(cfgO["reps"] ?? last["goal"] ?? .number(10), cfgO["repsMin"], repStep(cfg))
                let aim = setFields["weight"] != nil ? range.repsMin
                    : min(range.reps, max(range.repsMin, jsOr(last["low"], 0) + repStep(cfg)))
                held["reps"] = .number(aim)
                return result("hold", held, w)
            }
            held["reps"] = cfgO["reps"].flatMap { jsNumber($0) > 0 ? $0 : nil }
            return result("hold", held, w)
        }

        let stalls = stallCountDicts(all, policy)
        let deloadAt = deloadAfter[policy] ?? 3

        // Time-based progression: hold every set for the goal, then add seconds.
        if mode == "time" {
            let goal = jsOr(last["goal"], jsOr(cfgO["sec"], 0))
            if last["ok"]?.bool == true {
                return result("up", ["sec": .number(goal + inc)],
                              why("Held every set for the full time. Target goes up by {0}s.", .number(inc)))
            }
            if stalls >= deloadAt {
                let sec = deloadTo(goal, 5)
                return result("deload", ["sec": .number(sec)],
                              why("Short {0} sessions in a row. Back off to {1}s and build up again.", .number(stalls), .number(sec)))
            }
            return result("hold", ["sec": .number(goal)], why("Came up short last time. Same target again."))
        }

        let w = jsOr(last["weight"], 0)
        // Bodyweight / no-load work climbs reps, then sets; never invents a weight to deload.
        if w <= 0 && climbsReps(cfg, ctx) {
            let goal = jsOr(last["goal"], jsOr(cfgO["reps"], 0))
            let planSets = max(1, jsOr(cfgO["sets"], 1))
            let reached = truthy(lastPlanned)
                ? max(planSets, jsOr(last["target"]?.object?["sets"], 0)) : planSets
            let keep: [String: JSONValue?] = reached > planSets ? ["sets": .number(reached)] : [:]
            if last["ok"]?.bool != true || goal <= 0 {
                var f = keep; f["weight"] = .number(0); f["reps"] = goal > 0 ? .number(goal) : nil
                return result("hold", f, why("Bodyweight: same target again until every set is clean."))
            }
            let top = jsOr(cfgO["repsMax"], 0)
            if top > 0 && goal >= top {
                let sets = reached + 1
                let bottom = max(1, min(jsOr(cfgO["reps"], top), top))
                if sets <= maxBWSets {
                    return result("up", ["weight": .number(0), "reps": .number(bottom), "sets": .number(sets)],
                                  why("{0} reps in every set! Add a set and go back to {1}.", .number(goal), .number(bottom)))
                }
                var f = keep; f["weight"] = .number(0); f["reps"] = .number(goal)
                return result("hold", f, why("{0} sets of {1}. Time to add weight or try a harder variation.", .number(sets - 1), .number(goal)))
            }
            let next = goal + repStep(cfg)
            var f = keep; f["weight"] = .number(0); f["reps"] = .number(next)
            return result("up", f, why("Bodyweight: every rep last time, so go for {0} this time.", .number(next)))
        }
        // A loaded lift logged at 0 had its weight never typed in.
        if w <= 0 {
            let f: [String: JSONValue?] = numOrZero(cfgO["weight"]) > 0 ? ["weight": cfgO["weight"]] : [:]
            return result("hold", f, why("No weight logged last time. Enter what you lift and progression takes it from there."))
        }

        // Epley deload candidate (linear + double loaded rep work only).
        func epleyDeload() -> [String: JSONValue]? {
            if assisted { return nil }
            if mode != "reps" || (policy != "linear" && policy != "double") { return nil }
            let previous = last["target"]?.object ?? [:]
            var target: [String: JSONValue] = cfgO
            for (k, v) in previous { target[k] = v }
            target["weight"] = previous["weight"] ?? cfgO["weight"]
            target["reps"] = previous["reps"] ?? cfgO["reps"]
            target["repsMin"] = previous["repsMin"] ?? cfgO["repsMin"]
            target["sets"] = cfgO["sets"] ?? previous["sets"]
            for k in ["bodyweight", "side", "intensifier"] { target[k] = previous[k] ?? cfgO[k] }
            let tcfg: JSONValue = .object(target)
            if isBw(tcfg, ctx) || target["intensifier"]?.object?["type"]?.string == "restpause" { return nil }
            guard let candidate = selectDeloadCandidate(
                currentWeight: w, targetWeight: target["weight"], targetReps: target["reps"],
                step: inc, factor: deloadFactorOf(cfg), reps: target["reps"],
                repsMin: policy == "double" ? target["repsMin"] : nil,
                perSide: isPerSide(tcfg), owned: owned) else { return nil }
            let held = candidate.weight >= w
            var o: [String: JSONValue] = [
                "policy": .string(policy), "kind": .string("deload"),
                "weight": .number(candidate.weight), "reps": .number(candidate.reps),
                "target1RM": .number(candidate.target1RM), "deloadFactor": .number(candidate.factor),
                "why": why(held
                    ? "Stuck for {0} sessions. Hold {1} {2} and use {3} reps."
                    : "Stuck for {0} sessions. Epley deload to {1} {2} for {3} reps.",
                    .number(stalls), .number(candidate.weight), .string(unit), .number(candidate.reps))
            ]
            if let s = target["sets"] { o["sets"] = s }
            return o
        }

        // Triple progression: reps, then sets, then load.
        if triple {
            let top = range3!.reps, bottom = range3!.repsMin
            let setsMin = sets3!.setsMin, setsMax = sets3!.setsMax
            let step = repStep(cfg)
            let rows = tripleRowsOf(last, setsMin, setsMax, range3!)
            func out(_ kind: String, _ weight: Double, _ next: [Double], _ why: JSONValue) -> [String: JSONValue] {
                let o: [String: JSONValue] = [
                    "policy": .string(policy), "kind": .string(kind), "weight": .number(weight),
                    "reps": .number(next[0]), "sets": .number(Double(next.count)),
                    "rowReps": .array(next.map { .number($0) }), "why": why
                ]
                return o
            }
            if stalls >= deloadAt {
                var dw: Double? = nil
                if !assisted {
                    let perSide = isPerSide(cfg)
                    if let t1 = deloadTarget1RM(.number(w), .number(rows.max() ?? 0), deloadFactorOf(cfg), perSide: perSide) {
                        let ideal = t1 / (1 + (perSide ? bottom / 2 : bottom) / 30)
                        let grid = positiveGridAround(ideal, inc, w, true)
                        if !grid.isEmpty { dw = grid.reduce(grid[0]) { a, b in abs(b - ideal) < abs(a - ideal) ? b : a } }
                    }
                }
                let d = dw ?? easier(w)
                return out("deload", d, startRows(bottom), why(assisted
                    ? "Stuck for {0} sessions. Back to {1} {2} of help, start again at {3} sets of {4}."
                    : "Stuck for {0} sessions. Deload to {1} {2} and start again at {3} sets of {4}.",
                    .number(stalls), .number(d), .string(unit), .number(setsMin), .number(bottom)))
            }
            if last["ok"]?.bool != true {
                return out("hold", w, rows, stalls == 0
                    ? why("Short of the target, but more reps than before. Same sets and reps again.")
                    : why("Missed reps last time. Same sets and reps again ({0} of {1} to go).", .number(deloadAt - stalls), .number(deloadAt)))
            }
            let lastReps = last["reps"]?.array ?? []
            let got = rows.enumerated().map { (k, r) in
                min(top, max(r, numOrZero(k < lastReps.count ? lastReps[k] : nil)))
            }
            func climb(_ v: Double) -> Double { min(top, max(bottom, v + step)) }
            let n = got.count
            let baseLow = got.prefix(min(n, Int(setsMin))).min() ?? 0
            if Double(n) <= setsMin && baseLow < top {
                let aim = climb(baseLow)
                return out("hold", w, Array(repeating: aim, count: max(n, Int(setsMin))),
                           why("Same weight, aim for {0} reps in every set.", .number(aim)))
            }
            let active = got[n - 1]
            if Double(n) > setsMin && active < top {
                let aim = climb(active)
                var next = Array(repeating: top, count: n - 1); next.append(aim)
                return out("hold", w, next, why("Same weight, aim for {0} reps on the last set.", .number(aim)))
            }
            if Double(n) < setsMax {
                var next = Array(repeating: top, count: n); next.append(bottom)
                return out("up", w, next, why("{0} reps in every set! Add a set at {1} reps.", .number(top), .number(bottom)))
            }
            return out("up", harder(w, inc), startRows(bottom), why(assisted
                ? "Top of the range on all {0} sets. {1} {2} less help, back to {3} sets of {4}."
                : "Top of the range on all {0} sets. {1} {2} more, back to {3} sets of {4}.",
                .number(Double(n)), .number(inc), .string(unit), .number(setsMin), .number(bottom)))
        }

        // Double progression.
        if policy == "double" {
            let range = normalizeRepRange(cfgO["reps"] ?? last["goal"] ?? .number(10), cfgO["repsMin"], repStep(cfg))
            let top = range.reps, bottom = range.repsMin
            if last["ok"]?.bool == true && jsOr(last["low"], 0) >= top {
                if topped(w) { return toppedOut(w, ["reps": .number(top)]) }
                let up = harder(w, inc)
                let by = owned != nil ? round1((up - w) * 100) / 100 : inc
                return result("up", ["weight": .number(up), "reps": .number(bottom)],
                              why(assisted
                                ? "Top of the rep range in every set. {0} {1} less help, back to {2} reps."
                                : "Top of the rep range in every set. {0} {1} more, back to {2} reps.",
                                .number(assisted ? inc : by), .string(unit), .number(bottom)))
            }
            if stalls >= deloadAt {
                if let selected = epleyDeload() { return selected }
                let dw = easier(w)
                return result("deload", ["weight": .number(dw), "reps": .number(bottom)],
                              why(assisted
                                ? "Stuck for {0} sessions. Back to {1} {2} of help, then build up again."
                                : "Stuck for {0} sessions. Deload to {1} {2}.",
                                .number(stalls), .number(dw), .string(unit)))
            }
            let aim = min(top, max(bottom, jsOr(last["low"], 0) + repStep(cfg)))
            return result("hold", ["weight": .number(w), "reps": .number(aim)],
                          why("Same weight, aim for {0} reps this time.", .number(aim)))
        }

        // Linear + Greyskull.
        if last["ok"]?.bool == true {
            let dbl = policy == "greyskull" && jsOr(last["goal"], 0) > 0
                && jsOr(last["amrap"], 0) >= jsOr(last["goal"], 0) * 2
            if topped(w) { return toppedOut(w) }
            let up = harder(w, dbl ? inc * 2 : inc)
            let step = owned != nil ? round1((up - w) * 100) / 100 : (dbl ? inc * 2 : inc)
            let whyText = dbl
                ? "Last set hit {0} reps, twice the target! Take a double jump of {1} {2}."
                : assisted ? "Every rep last time. {0} {1} less help." : "Every rep last time. {0} {1} more."
            let args: [JSONValue] = dbl
                ? [.number(jsOr(last["amrap"], 0)), .number(step), .string(unit)]
                : [.number(step), .string(unit)]
            return result("up", ["weight": .number(up)], why(whyText, args))
        }
        if stalls >= deloadAt {
            if let selected = epleyDeload() { return selected }
            let dw = easier(w)
            let whyText: String
            var args: [JSONValue] = [.number(dw), .string(unit)]
            if assisted { whyText = "Missed reps. {0} {1} of help while you build back up." }
            else if stalls > 1 {
                whyText = "Missed reps {0} sessions running. Reset to {1} {2} and work back up."
                args = [.number(stalls), .number(dw), .string(unit)]
            } else { whyText = "Missed reps. Reset to {0} {1} and work back up." }
            return result("deload", ["weight": .number(dw)], why(whyText, args))
        }
        return result("hold", ["weight": .number(w)],
                      why("Missed reps last time. Same weight again ({0} of {1} to go).", .number(deloadAt - stalls), .number(deloadAt)))
    }

    // MARK: - applyPrescription (and rerampWarmups from history.js)

    static func isSideSet(_ s: JSONValue?) -> Bool {
        guard let sides = s?.object?["sides"]?.object else { return false }
        return sides["L"] != nil && sides["R"] != nil
    }
    static func sideOf(_ v: JSONValue?) -> [String: JSONValue] {
        var out: [String: JSONValue] = [
            "w": .number(numOrZero(v?.object?["w"])),
            "r": .number(numOrZero(v?.object?["r"])),
            "done": .bool(v?.object?["done"]?.bool == true)
        ]
        for k in ["rir", "rpe", "weightOrigin"] { if let x = v?.object?[k] { out[k] = x } }
        for k in ["type", "drops", "clusters"] {
            if let x = v?.object?[k], (k != "type" || ["dropset", "restpause"].contains(x.string ?? "")) { out[k] = x }
        }
        return out
    }
    static func syncSideAggregate(_ row: JSONValue?) -> JSONValue {
        let base = row?.object ?? [:]
        guard isSideSet(row) else { return .object(base) }
        let sides = base["sides"]?.object ?? [:]
        let L = sideOf(sides["L"]), R = sideOf(sides["R"])
        var out = base
        out["sides"] = .object(["L": .object(L), "R": .object(R)])
        out["r"] = .number(numOrZero(L["r"]) + numOrZero(R["r"]))
        out["w"] = .number(max(numOrZero(L["w"]), numOrZero(R["w"])))
        out["done"] = .bool(L["done"]?.bool == true && R["done"]?.bool == true)
        out.removeValue(forKey: "rir"); out.removeValue(forKey: "rpe")
        let rirs = [L["rir"], R["rir"]].compactMap { $0?.number }
        let rpes = [L["rpe"], R["rpe"]].compactMap { $0?.number }
        if !rirs.isEmpty { out["rir"] = .number(rirs.min()!) }
        else if !rpes.isEmpty { out["rpe"] = .number(rpes.max()!) }
        out.removeValue(forKey: "drops"); out.removeValue(forKey: "clusters"); out.removeValue(forKey: "type")
        let lt = L["type"]?.string ?? "", rt = R["type"]?.string ?? ""
        let sideType = ["dropset", "restpause"].contains(lt) ? lt : (["dropset", "restpause"].contains(rt) ? rt : "straight")
        if sideType != "straight" { out["type"] = .string(sideType) }
        return .object(out)
    }
    static func makeSideSet(_ row: JSONValue?) -> JSONValue {
        let base = row?.object ?? [:]
        let half = jsRound(numOrZero(base["r"]) / 2)
        let w = numOrZero(base["w"])
        let side: [String: JSONValue] = ["w": .number(w), "r": .number(half), "done": .bool(false)]
        var next = base
        next["sides"] = .object(["L": .object(side), "R": .object(side)])
        next.removeValue(forKey: "rir"); next.removeValue(forKey: "rpe")
        return syncSideAggregate(.object(next))
    }
    /// history.js rerampWarmups: ramp the open warm-up block toward the first work weight.
    static func rerampWarmups(_ rows: [JSONValue], _ step: Double, _ floor: Double, _ assisted: Bool) -> [JSONValue] {
        guard let firstWork = rows.firstIndex(where: { !isWarmupRow($0) }), firstWork > 0 else { return rows }
        let target = numOrZero(rows[firstWork].object?["w"])
        guard target > 0 else { return rows }
        var out = rows
        var from = 0.0
        for i in 0..<firstWork {
            if out[i].object?["done"]?.bool == true { from = numOrZero(out[i].object?["w"]); continue }
            let w: Double
            if assisted {
                let top = from > 0 ? from : 2 * target
                w = top > target ? (target + (top - target) / 2) : target
                // Assisted rung rounds UP to the step (handled below for the array case omitted).
            } else if target > from {
                let x = from + (target - from) / 2
                w = min(target, max(0, floor, (x / step).rounded(.down) * step))
            } else { w = target }
            if isSideSet(out[i]) {
                var sides = out[i].object?["sides"]?.object ?? [:]
                for side in ["L", "R"] {
                    var s = sides[side]?.object ?? [:]; s["w"] = .number(w); sides[side] = .object(s)
                }
                var row = out[i].object ?? [:]; row["sides"] = .object(sides)
                out[i] = syncSideAggregate(.object(row))
            } else {
                var row = out[i].object ?? [:]; row["w"] = .number(w); out[i] = .object(row)
            }
            from = w
        }
        return out
    }

    /// Apply a prescription to freshly built sets. Only fields the policy decided are touched,
    /// and only on sets not logged yet. Unknown fields on every row are preserved.
    public static func applyPrescription(_ sets: JSONValue?, _ p: JSONValue?, _ step: Double = 2.5, _ floor: Double = 0, _ assisted: Bool = false) -> JSONValue {
        let input = sets?.array ?? []
        let po = p?.object ?? [:]
        let kind = po["kind"]?.string
        if p == nil || kind == "off" || (kind == "first" && po["rowReps"] == nil) {
            return .array(input)
        }
        var out = input.map { (s: JSONValue) -> JSONValue in
            let o = s.object ?? [:]
            if o["done"]?.bool == true { return s }
            if isWarmupRow(s) {
                if let reps = po["reps"], o["r"] != nil { var x = o; x["r"] = reps; return .object(x) }
                if let sec = po["sec"], o["sec"] != nil { var x = o; x["sec"] = sec; return .object(x) }
                return s
            }
            if isSideSet(s) {
                var sides = o["sides"]?.object ?? [:]
                for side in ["L", "R"] {
                    let row = sides[side]
                    if row?.object?["done"]?.bool == true { continue }
                    var child = row?.object ?? [:]
                    if let w = po["weight"] { child["w"] = w }
                    if let reps = po["reps"] { child["r"] = .number(numOrZero(reps) / 2) }
                    sides[side] = .object(child)
                }
                var row = o; row["sides"] = .object(sides)
                return syncSideAggregate(.object(row))
            }
            var x = o
            if let w = po["weight"] { x["w"] = w }
            if let reps = po["reps"] { x["r"] = reps }
            if let sec = po["sec"] { x["sec"] = sec }
            return .object(x)
        }
        // Grow the work rows when the policy added sets (bodyweight / triple).
        let workRows = out.filter { !isWarmupRow($0) }
        let targetSets = po["sets"].flatMap { $0.number }
        if let ts = targetSets, ts > Double(workRows.count) {
            if workRows.isEmpty { return .array(rerampWarmups(out, step, floor, assisted)) }
            let seed = workRows[workRows.count - 1]
            var plainSeed = seed.object ?? [:]
            plainSeed.removeValue(forKey: "drops"); plainSeed.removeValue(forKey: "clusters")
            while Double(out.filter { !isWarmupRow($0) }.count) < ts {
                if isSideSet(seed) {
                    let row: [String: JSONValue] = [
                        "w": po["weight"] ?? (seed.object?["w"] ?? .number(0)),
                        "r": po["reps"] ?? (seed.object?["r"] ?? .number(0))
                    ]
                    out.append(makeSideSet(.object(row)))
                } else {
                    var row = plainSeed; row["done"] = .bool(false)
                    out.append(.object(row))
                }
            }
        }
        // Triple's per-set aims, one per open work row in order.
        if let rowReps = po["rowReps"]?.array {
            var k = -1
            for i in 0..<out.count {
                if isWarmupRow(out[i]) { continue }
                k += 1
                guard k < rowReps.count, jsNumber(rowReps[k]) > 0 else { continue }
                let r = rowReps[k]
                if out[i].object?["done"]?.bool == true { continue }
                if isSideSet(out[i]) {
                    var sides = out[i].object?["sides"]?.object ?? [:]
                    for side in ["L", "R"] {
                        if sides[side]?.object?["done"]?.bool == true { continue }
                        var child = sides[side]?.object ?? [:]
                        child["r"] = .number(numOrZero(r) / 2)
                        sides[side] = .object(child)
                    }
                    var row = out[i].object ?? [:]; row["sides"] = .object(sides)
                    out[i] = syncSideAggregate(.object(row))
                } else {
                    var row = out[i].object ?? [:]; row["r"] = r; out[i] = .object(row)
                }
            }
        }
        _ = workRows
        return .array(rerampWarmups(out, step, floor, assisted))
    }
}
