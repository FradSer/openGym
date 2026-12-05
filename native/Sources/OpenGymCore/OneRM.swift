import Foundation

// Port of frontend/src/lib/onerm.js. Pure: it knows nothing about the exercise database.
// An estimate needs a weight AND a rep count, so cardio/timed rows drop out on their own.
// `assistedIDs` stands in for the JS isAssisted catalogue lookup: an assistance machine's
// load is the help given, so Epley on it would rise as the lifter got weaker (issue #232).
public enum OneRM {
    public static let defaultFormula = "epley"
    public static let repCap = 12
    public static let weightedRepCap = 15

    public struct BestSet: Equatable, Sendable {
        public var est: Double
        public var w: Double
        public var r: Int
        /// Previous all-time estimate; non-nil only from is1RMRecord.
        public var prev: Double?
        public init(est: Double, w: Double, r: Int, prev: Double? = nil) {
            self.est = est; self.w = w; self.r = r; self.prev = prev
        }
    }

    public struct Point: Equatable, Sendable {
        public var t: Double?
        public var d: String
        public var y: Double
        public var w: Double
        public var r: Int
        public init(t: Double?, d: String, y: Double, w: Double, r: Int) {
            self.t = t; self.d = d; self.y = y; self.w = w; self.r = r
        }
    }

    // JS Math.round rounds half up (floor(x+0.5)); Swift's rounded() rounds half away from
    // zero, which differs for negatives. Every rounding below mirrors the JS helper.
    private static func jsRound(_ x: Double) -> Double { floor(x + 0.5) }
    private static func oneDecimal(_ x: Double) -> Double { jsRound(x * 10) / 10 }

    // ── Formula suite ──────────────────────────────────────────────────────────
    private static func formula(_ name: String, _ w: Double, _ r: Double) -> Double {
        switch name {
        case "brzycki": return w * 36 / (37 - r)
        case "lombardi": return w * pow(r, 0.1)
        case "oconner": return w * (1 + r / 40)
        case "mayhew": return w * 100 / (52.2 + 41.9 * exp(-0.055 * r))
        case "wathan": return w * 100 / (48.8 + 53.8 * exp(-0.075 * r))
        case "lander": return w * 100 / (101.3 - 2.67123 * r)
        default: return w * (1 + r / 30)   // epley, also the unknown-name fallback
        }
    }
    private static let formulaNames = ["epley", "brzycki", "lombardi", "oconner", "mayhew", "wathan", "lander"]

    /// The formula a profile picked in Settings. Unknown names read as the default, so an
    /// older or newer device cannot break it. 'weighted' blends all seven.
    public static func formulaOf(_ state: [String: JSONValue]) -> String {
        let f = state["oneRmFormula"]?.string ?? ""
        return f == "weighted" || formulaNames.contains(f) ? f : defaultFormula
    }

    private static let rirPct: [Double] = [
        100, 95.5, 92.2, 89.2, 86.3, 83.7, 81.1, 78.6, 76.2, 73.9,
        71.7, 69.5, 67.5, 65.5, 63.6,
    ]
    private static func rirEstimate(_ w: Double, _ effectiveReps: Double) -> Double {
        let idx = min(max(Int(jsRound(effectiveReps)) - 1, 0), rirPct.count - 1)
        return w * 100 / rirPct[idx]
    }

    // Weight matrix: a_i absolute reliability, v_i(r) attenuation as effective reps rise.
    private struct Weight { let a, threshold, floor, decay: Double }
    private static let weights: [String: Weight] = [
        "epley":    .init(a: 0.95, threshold: 6,  floor: 0.4,  decay: 0.12),
        "brzycki":  .init(a: 1.10, threshold: 8,  floor: 0.3,  decay: 0.18),
        "lombardi": .init(a: 0.85, threshold: 5,  floor: 0.4,  decay: 0.10),
        "oconner":  .init(a: 0.90, threshold: 6,  floor: 0.4,  decay: 0.12),
        "mayhew":   .init(a: 0.95, threshold: 8,  floor: 0.5,  decay: 0.10),
        "wathan":   .init(a: 0.90, threshold: 7,  floor: 0.4,  decay: 0.12),
        "lander":   .init(a: 0.85, threshold: 7,  floor: 0.35, decay: 0.15),
        "rir":      .init(a: 1.00, threshold: 10, floor: 0.4,  decay: 0.15),
    ]
    private static func attenuation(_ p: Weight, _ r: Double) -> Double {
        r <= p.threshold ? 1 : max(p.floor, 1 - (r - p.threshold) * p.decay)
    }

    /// Coefficient of variation across the seven formula estimates (scale-invariant).
    private static func ensembleCV(_ w: Double, _ effectiveReps: Double) -> Double {
        let vals = formulaNames.map { formula($0, w, effectiveReps) }
        let mean = vals.reduce(0, +) / Double(vals.count)
        let variance = vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count)
        return sqrt(variance) / mean
    }

    /// Weighted average of all formula estimates and the RIR %1RM map. Unrounded so internal
    /// consumers keep the precise blend; estimate1RM applies display rounding.
    public static func weightedEstimate(_ weight: Double, _ effectiveReps: Double) -> Double {
        var total = 0.0
        var wsum = 0.0
        for name in formulaNames {
            let p = weights[name]!
            let wt = p.a * attenuation(p, effectiveReps)
            total += formula(name, weight, effectiveReps) * wt
            wsum += wt
        }
        let rp = weights["rir"]!
        let rirWt = rp.a * attenuation(rp, effectiveReps)
        total += rirEstimate(weight, effectiveReps) * rirWt
        wsum += rirWt
        return total / wsum
    }

    /// Estimate a 1RM from one set. Returns nil for anything it cannot honestly answer.
    /// A single rep to failure is a measurement, not an estimate, and comes back unchanged.
    public static func estimate1RM(weight: Double?, reps: Double?, formula: String = defaultFormula, rir: Double? = nil) -> Double? {
        guard let w = weight, let r = reps, w.isFinite, r.isFinite, w > 0, r >= 1 else { return nil }
        // JS: rir != null && Number(rir) >= 0. NaN fails >= 0; Infinity passes it, which
        // then overflows the weighted effective-reps cap. Match that exactly.
        let validRir = rir.map { !$0.isNaN && $0 >= 0 } ?? false
        if r == 1 && (!validRir || rir == 0) { return oneDecimal(w) }

        if formula == "weighted" {
            let effectiveReps = validRir ? r + rir! : r
            guard effectiveReps <= Double(weightedRepCap) else { return nil }
            let est = weightedEstimate(w, effectiveReps)
            guard est.isFinite, est > 0 else { return nil }
            return oneDecimal(est)
        }

        guard r <= Double(repCap) else { return nil }
        let est = r == 1 ? w : formulaFn(formula, w, jsRound(r))
        guard est.isFinite, est > 0 else { return nil }
        return oneDecimal(est)
    }
    // Resolve an unknown formula name to epley, matching FORMULAS[formula] || FORMULAS[DEFAULT].
    private static func formulaFn(_ name: String, _ w: Double, _ r: Double) -> Double {
        formulaNames.contains(name) ? formula(name, w, r) : formula(defaultFormula, w, r)
    }

    // ── Row scanning ───────────────────────────────────────────────────────────
    // Only completed, non-warm-up, reps-mode work rows carry both w and r (history.js
    // metricRowsForEntry / modeForSet). `topW` is ignored: it has no rep count.
    private static func explicitMode(_ o: [String: JSONValue]) -> String? {
        if let m = o["mode"]?.string?.trimmingCharacters(in: .whitespaces).lowercased(),
           ["reps", "time", "cardio"].contains(m) { return m }
        switch o["unit"]?.string?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "rep", "reps", "repetition", "repetitions": return "reps"
        case "sec", "secs", "second", "seconds": return "time"
        case "min", "mins", "minute", "minutes": return "cardio"
        default: return nil
        }
    }
    private static func inferredMode(_ o: [String: JSONValue]) -> String? {
        if let e = explicitMode(o) { return e }
        if (o["mode"]?.string ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "amrap" { return "reps" }
        if o["min"] != nil || o["speed"] != nil { return "cardio" }
        if o["sec"] != nil || o["seconds"] != nil || o["durationSec"] != nil { return "time" }
        if o["r"] != nil || o["reps"] != nil || o["actualReps"] != nil { return "reps" }
        return nil
    }
    private static func modeOf(_ set: [String: JSONValue], _ target: [String: JSONValue]) -> String {
        explicitMode(set) ?? inferredMode(target) ?? inferredMode(set) ?? "reps"
    }
    private static func isWarmup(_ set: [String: JSONValue]) -> Bool {
        if let phase = set["phase"]?.string, !phase.isEmpty {
            return ["warmup", "warm-up", "warm_up"].contains(phase.lowercased().trimmingCharacters(in: .whitespaces))
        }
        return set["warmup"]?.bool == true
    }
    private static func isSideSet(_ set: [String: JSONValue]) -> Bool {
        guard let sides = set["sides"]?.object, sides["L"]?.object != nil, sides["R"]?.object != nil else { return false }
        return true
    }
    private static func hasCompletedWork(_ set: [String: JSONValue]) -> Bool {
        if let sides = set["sides"]?.object {
            return sides["L"]?.object?["done"]?.bool == true || sides["R"]?.object?["done"]?.bool == true
        }
        return set["done"]?.bool == true
    }
    private static func num(_ set: [String: JSONValue], _ key: String) -> Double? {
        // JS Number(undefined) is NaN; only a .number carries a usable value.
        set[key]?.number
    }

    /// Completed reps rows of one entry (history.js metricRowsForEntry(entry, 'reps')).
    private static func repsRows(_ entry: [String: JSONValue]) -> [[String: JSONValue]] {
        // history.js workRowsForMode: objectOf(source.target || source) — the entry itself
        // is the fallback target when there is no target object.
        let target = entry["target"]?.object ?? entry
        return (entry["sets"]?.array ?? []).compactMap { value in
            guard let set = value.object else { return nil }
            guard !isWarmup(set), modeOf(set, target) == "reps", hasCompletedWork(set) else { return nil }
            return set
        }
    }

    /// Best estimate out of one workout entry's completed sets. Assisted IDs are skipped.
    public static func bestSetOf(_ entry: [String: JSONValue], formula: String = defaultFormula, assistedIDs: Set<String> = []) -> BestSet? {
        let id = entry["id"]?.string
        if let id, assistedIDs.contains(id) { return nil }
        // assisted shape overrides: an `assisted` bool on the entry or its target.
        if entry["assisted"]?.bool == true { return nil }
        if entry["target"]?.object?["assisted"]?.bool == true { return nil }
        var best: BestSet?
        for row in repsRows(entry) {
            let sets: [[String: JSONValue]]
            if isSideSet(row), let sides = row["sides"]?.object {
                sets = ["L", "R"].compactMap { key in
                    guard let side = sides[key]?.object, side["done"]?.bool == true else { return nil }
                    return side
                }
            } else { sets = [row] }
            for set in sets {
                guard let est = estimate1RM(weight: num(set, "w"), reps: num(set, "r"), formula: formula, rir: num(set, "rir")) else { continue }
                if best == nil || est > best!.est {
                    // JS Math.round(Number(set.r)) — floor(x+0.5), then Int truncation.
                    let r = Int(jsRound(num(set, "r") ?? 0))
                    best = BestSet(est: est, w: num(set, "w") ?? 0, r: r)
                }
            }
        }
        return best
    }

    /// When a workout happened, as epoch ms (history.js workoutAt): its own recorded start,
    /// else noon local on its calendar day, else nil. Noon survives every zone and DST shift.
    public static func workoutAt(_ workout: [String: JSONValue]) -> Double? {
        if let start = workout["start"]?.number, start.isFinite { return start }
        guard let day = workout["d"]?.string, day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let comps = DateComponents(calendar: calendar, timeZone: calendar.timeZone, year: parts[0], month: parts[1], day: parts[2], hour: 12)
        guard let date = calendar.date(from: comps) else { return nil }
        return date.timeIntervalSince1970 * 1000
    }

    /// One point per workout in which the exercise produced an estimate, chronological.
    public static func e1rmSeries(_ state: [String: JSONValue], exerciseID: String, formula: String = defaultFormula, assistedIDs: Set<String> = []) -> [Point] {
        if assistedIDs.contains(exerciseID) { return [] }
        var pts: [Point] = []
        for value in state["workouts"]?.array ?? [] {
            guard let workout = value.object else { continue }
            var best: BestSet?
            for entryValue in workout["entries"]?.array ?? [] {
                guard let entry = entryValue.object, entry["id"]?.string == exerciseID else { continue }
                // workoutAs(w, exId, as): dumbbell-meaning normalisation is a no-op for the
                // stored weights when the caller passes no `as`; weights are read as logged.
                let candidate = bestSetOf(entry, formula: formula, assistedIDs: assistedIDs)
                if let candidate, best == nil || candidate.est > best!.est { best = candidate }
            }
            if let best {
                pts.append(Point(t: workoutAt(workout), d: workout["d"]?.string ?? "", y: best.est, w: best.w, r: best.r))
            }
        }
        return pts
    }

    /// All-time best estimate for an exercise, with the set and date it came from.
    public static func best1RM(_ state: [String: JSONValue], exerciseID: String, formula: String = defaultFormula, assistedIDs: Set<String> = []) -> Point? {
        var best: Point?
        for p in e1rmSeries(state, exerciseID: exerciseID, formula: formula, assistedIDs: assistedIDs) {
            if best == nil || p.y > best!.y { best = p }
        }
        return best
    }

    /// Did this workout beat every estimate that came before it? Compares against history
    /// that does not yet contain the entry. Returns the new best with `prev` set, else nil.
    public static func is1RMRecord(_ state: [String: JSONValue], entry: [String: JSONValue], formula: String = defaultFormula, assistedIDs: Set<String> = []) -> BestSet? {
        let exerciseID = entry["id"]?.string ?? ""
        guard let now = bestSetOf(entry, formula: formula, assistedIDs: assistedIDs) else { return nil }
        let prev = best1RM(state, exerciseID: exerciseID, formula: formula, assistedIDs: assistedIDs)
        guard prev == nil || now.est > prev!.y else { return nil }
        return BestSet(est: now.est, w: now.w, r: now.r, prev: prev?.y ?? 0)
    }

    /// Confidence index (0–1). Accounts for rep-count decay, RIR subjectivity, and (for the
    /// weighted ensemble) inter-formula disagreement.
    public static func calculate1RMAccuracy(reps: Double?, rir: Double? = nil, formula: String = "weighted") -> Double {
        guard let raw = reps, raw.isFinite, raw >= 1 else { return 0 }
        if raw == 1 && rir == 0 { return 1 }
        guard raw <= Double(weightedRepCap) else { return 0 }
        let repFactor = raw == 1 ? 1 : 1 - 0.5 * (raw - 1) / (Double(weightedRepCap) - 1)
        // JS: Number(rir); rir != null && isFinite && > 0 → 0.92. nil Number() is NaN → 1.
        let rirVal = rir ?? .nan
        let rirFactor = rir != nil && rirVal.isFinite && rirVal > 0 ? 0.92 : 1
        var spreadFactor = 1.0
        if formula == "weighted" && raw >= 2 {
            let cv = ensembleCV(100, raw)
            spreadFactor = max(0.5, 1 - cv / 0.15 * 0.5)
        }
        return jsRound(repFactor * rirFactor * spreadFactor * 100) / 100
    }
}
