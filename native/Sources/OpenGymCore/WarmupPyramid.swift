// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Ports frontend/src/lib/pyramid.js and the warm-up generation rules exercised by the
/// warmup-invariants / warmup-seed / volume-warmups / bar-defaults / bar-nobar / bar /
/// dumbbell-inventory / plates tests. Rows and configs stay JSONValue dictionaries; the
/// only failures are malformed structures that the upstream code cannot interpret.

/// Plain JSONValue helpers shared by every reader below. JSON has no undefined, so a missing
/// key, .null and a non-numeric value all collapse to `0` the way `Number(v) || 0` does.
private enum J {
    static func number(_ v: JSONValue?) -> Double {
        guard let n = v?.number, n.isFinite else { return 0 }
        return n
    }
    /// Number(v) when finite; NaN/Infinity and junk read as 0. `Number.isFinite` gate matters
    /// for normalizePyramid, which must DROP a non-finite target rather than clamp it to 1.
    static func finite(_ v: JSONValue?) -> Double? {
        guard let v else { return nil }
        switch v {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s): return s.isEmpty ? 0 : Double(s).flatMap { $0.isFinite ? $0 : nil }
        case .bool(let b): return b ? 1 : 0
        case .null: return 0
        case .array(let a):
            if a.isEmpty { return 0 }
            return a.count == 1 ? finite(a[0]) : nil
        case .object: return nil
        }
    }
    static func isMax(_ v: JSONValue?) -> Bool { v?.string == "max" }
    /// A value that is already a JSON number (not a numeric string). JS `typeof v === 'number'
    /// && Number.isFinite(v)` gates barDefaults and other stored numeric settings.
    static func strictNumber(_ v: JSONValue?) -> Double? {
        guard case .number(let n)? = v, n.isFinite else { return nil }
        return n
    }
    /// JS `Math.round`, which rounds half toward +infinity (Swift `rounded()` is half-away-from-zero).
    static func round(_ x: Double) -> Double { floor(x + 0.5) }
    static func round2(_ x: Double) -> Double { round(x * 100) / 100 }
    static func round3(_ x: Double) -> Double { round(x * 1000) / 1000 }
    static func positive(_ values: [Double]) -> Bool { values.contains { $0 > 0 } }
}

// MARK: - Pyramid (pyramid.js)

public enum Pyramid {
    public static let max = "max"
    public static let maxSets = 10

    /// A reps exercise with a non-empty pyramid list. Anything else (time mode, a missing or
    /// empty list, a non-object config) is not a pyramid.
    public static func isPyramid(_ cfg: JSONValue?) -> Bool {
        guard let obj = cfg?.object, let list = obj["pyramid"]?.array, !list.isEmpty else { return false }
        let mode = obj["mode"] ?? .string("reps")
        if case .string(let m) = mode { return m == "reps" || m.isEmpty }
        if case .null = mode { return true }
        if case .bool(let b) = mode { return !b }
        if case .number(let n) = mode { return n == 0 }
        return false
    }

    /// Whole positive targets, "max", at most maxSets. A `stride` of 2 (per-side) rounds each
    /// numeric target up to even. Junk and non-finite values are dropped, not clamped.
    public static func normalize(_ list: JSONValue?, stride: Int = 1) -> [JSONValue] {
        guard let values = list?.array else { return [] }
        let step = stride > 0 ? stride : 1
        var out: [JSONValue] = []
        for v in values {
            if J.isMax(v) { out.append(.string(max)) }
            else if var n = J.finite(v) {
                n = Swift.max(1, J.round(n))
                n = ceil(n / Double(step)) * Double(step)
                out.append(.number(n))
            }
        }
        return Array(out.prefix(maxSets))
    }

    /// Turning it off: the set count and the first numeric target (10 when only Max sets).
    public static func flat(from list: [JSONValue]) -> (sets: Int, reps: Double) {
        let first = list.first { if case .number = $0 { return true }; return false }
            .flatMap { J.finite($0) } ?? 10
        return (list.count, first == 0 ? 10 : first)
    }

    /// "12 · 8 · 6 · Max · 12"; the Max label is the English editor string.
    public static func label(_ list: [JSONValue]) -> String {
        list.map { value -> String in
            if J.isMax(value) { return "Max" }
            switch value {
            case .number(let n): return String(format: "%g", n)
            case .string(let s): return s
            case .bool(let b): return b ? "true" : "false"
            case .null: return "null"
            case .array, .object: return "[object Object]"
            }
        }.joined(separator: " · ")
    }

    /// An extra set added mid-session copies the last target. Empty list falls back to 10.
    public static func target(at i: Int, in list: [JSONValue]) -> JSONValue {
        if list.isEmpty { return .number(10) }
        if i < 0 { return .null }
        return i < list.count ? list[i] : list[list.count - 1]
    }

    /// The planned weight for pyramid work set i, or 0 when the set has none.
    public static func weight(at i: Int, in cfg: JSONValue?) -> Double {
        guard isPyramid(cfg), let list = cfg?.object?["pyramidWeight"]?.array, !list.isEmpty else { return 0 }
        return Swift.max(0, J.finite(target(at: i, in: list)) ?? 0)
    }

    /// The rest a ticked WORK row earns, counting work sets only (warm-ups excluded).
    /// `i` indexes rows, warm-ups included.
    public static func restFor(target cfg: JSONValue?, rows: [JSONValue], i: Int) -> Double {
        guard isPyramid(cfg), let list = cfg?.object?["pyramidRest"]?.array, !list.isEmpty else { return 0 }
        guard i >= 0, i < rows.count else { return 0 }
        guard !Warmup.isWarmup(rows[i]) else { return 0 }
        let k = rows.prefix(i).filter { !Warmup.isWarmup($0) }.count
        return Swift.max(0, J.finite(target(at: k, in: list)) ?? 0)
    }

    // Max sets read back from history.

    public struct MaxSet: Equatable, Sendable {
        public let w: Double, r: Double, d: String, t: Double
    }
    /// Every completed Max set of an exercise, oldest first. Done, r>0, not a warm-up.
    public static func maxSets(_ workouts: [JSONValue], exID: String) -> [MaxSet] {
        var out: [MaxSet] = []
        for w in workouts {
            let wo = w.object ?? [:]
            guard let entries = wo["entries"]?.array else { continue }
            for en in entries {
                let e = en.object ?? [:]
                guard e["id"]?.string == exID, let sets = e["sets"]?.array else { continue }
                for s in sets {
                    let row = s.object ?? [:]
                    guard row["max"]?.bool == true, row["done"]?.bool == true,
                          J.number(row["r"]) > 0, !Warmup.isWarmup(s) else { continue }
                    out.append(MaxSet(w: J.number(row["w"]), r: J.number(row["r"]),
                                      d: wo["d"]?.string ?? "", t: J.number(wo["start"])))
                }
            }
        }
        return out
    }

}

// MARK: - Bar equipment and plate split (bar.js, bar-nobar.test.js, bar-defaults.test.js)

public enum BarEquipment {
    /// Equipment values (e.eq) that put a bar in your hands.
    public static let equipment: Set<String> = ["barbell", "olympic barbell", "ez barbell", "smith machine", "trap bar"]
    public static let kgDefaults: [String: Double] = ["barbell": 20, "olympic barbell": 20, "ez barbell": 10, "smith machine": 9, "trap bar": 25]
    public static let lbDefaults: [String: Double] = ["barbell": 45, "olympic barbell": 45, "ez barbell": 25, "smith machine": 20, "trap bar": 55]
    public static let types = ["barbell", "olympic barbell", "ez barbell", "trap bar", "smith machine"]
    public static let picksKg: [Double] = [20, 15, 10, 7.5]
    public static let picksLb: [Double] = [45, 35, 25, 15]

    public static func picks(_ unit: String) -> [Double] { unit == "lb" ? picksLb : picksKg }
    /// The default bar weight for an equipment type in a unit; nil off the list.
    public static func defaultWeight(_ eq: String, unit: String) -> Double? {
        (unit == "lb" ? lbDefaults : kgDefaults)[eq]
    }
    public static func usesBar(_ eq: String?) -> Bool { eq.map { equipment.contains($0) } ?? false }

    /// Your own weight for a bar type (S.barDefaults[unit][eq]); nil when junk/negative/absent.
    public static func ownDefault(_ state: JSONValue?, eq: String) -> Double? {
        guard equipment.contains(eq), let s = state?.object else { return nil }
        let unit = s["unit"]?.string == "lb" ? "lb" : "kg"
        guard let v = s["barDefaults"]?.object?[unit]?.object?[eq], let n = J.strictNumber(v), n > 0 else { return nil }
        return n
    }
    /// Yours for the type, else the built-in; nil when the equipment is not a bar.
    public static func typeWeight(_ state: JSONValue?, eq: String) -> Double? {
        guard equipment.contains(eq) else { return nil }
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        return ownDefault(state, eq: eq) ?? defaultWeight(eq, unit: unit)
    }
    /// Effective bar weight, in the profile unit. Precedence: exercise override (0 stays 0),
    /// then your bar for the type, then the built-in. nil off the bar equipment list.
    public static func weightFor(_ state: JSONValue?, exID: String, eq: String?) -> Double? {
        guard usesBar(eq) else { return nil }
        if let own = state?.object?["barWeights"]?.object?[exID] {
            if own == .number(0) { return 0 }
            if let n = J.finite(own), n > 0 { return n }
        }
        return typeWeight(state, eq: eq!)
    }
    /// barFloor: the lightest warm-up a lift can have; 0 for anything without a bar.
    public static func floor(_ state: JSONValue?, exID: String, eq: String?) -> Double {
        weightFor(state, exID: exID, eq: eq) ?? 0
    }

}

// MARK: - Dumbbell inventory (dumbbells.js, dumbbell-inventory.test.js)

public enum Dumbbells {
    /// Sorted, de-duplicated, positive finite weights out of anything list-shaped.
    public static func cleanWeights(_ list: JSONValue?) -> [Double] {
        guard let arr = list?.array else { return [] }
        var seen = Set<Double>()
        var out: [Double] = []
        for v in arr {
            guard let n = J.finite(v), n > 0, n < 10000 else { continue }
            let t = J.round3(n)
            if seen.insert(t).inserted { out.append(t) }
        }
        return out.sorted()
    }
    /// The dumbbells this profile owns for its unit, lightest first.
    public static func of(_ state: JSONValue?) -> [Double] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        return cleanWeights(state?.object?["dumbbells"]?.object?[unit]?.object?["weights"])
    }
    public static func owns(_ state: JSONValue?) -> Bool { !of(state).isEmpty }
    /// S.dumbbells with the profile unit set to weights, stamped.
    public static func with(_ state: JSONValue?, _ weights: [JSONValue], now: Double) -> [String: JSONValue] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        var out: [String: JSONValue] = [:]
        if case .object(let o)? = state?.object?["dumbbells"] { out = o }
        out[unit] = .object(["weights": .array(cleanWeights(.array(weights)).map { .number($0) }), "_ts": .number(now)])
        return out
    }
    private static let eps = 1e-6
    /// The n-th owned weight above w (nearest for an off-list weight); nil past the heaviest.
    public static func up(_ ws: [Double], _ w: Double, n: Int = 1) -> Double? {
        let above = ws.filter { $0 > w + eps }
        guard !above.isEmpty else { return nil }
        return above[min(Swift.max(1, n), above.count) - 1]
    }
    /// The nearest owned weight below w; nil under the lightest.
    public static func down(_ ws: [Double], _ w: Double) -> Double? {
        ws.filter { $0 < w - eps }.last
    }
    /// The heaviest owned weight at or under x, else the lightest you have.
    public static func floor(_ ws: [Double], _ x: Double) -> Double {
        ws.filter { $0 <= x + eps }.last ?? ws.first ?? 0
    }
    /// One tap of a stepper over owned weights; stops at either end.
    public static func step(_ ws: [Double], _ v: Double, dir: Int) -> Double {
        (dir > 0 ? up(ws, v) : down(ws, v)) ?? (v.isFinite ? v : 0)
    }
    /// The owned weights either side of ideal, never above max (or at it, when strict).
    public static func around(_ ideal: Double, _ ws: [Double], max: Double, strict: Bool) -> [Double] {
        guard ideal > 0, max > 0 else { return [] }
        let ok = ws.filter { $0 > 0 && $0 <= max + 1e-9 && (!strict || $0 < max - 1e-9) }
        let low = ok.filter { $0 <= ideal + eps }.last
        let high = ok.first { $0 >= ideal - eps }
        var out: [Double] = []
        for v in [low, high].compactMap({ $0 }) where !out.contains(v) { out.append(v) }
        return out.sorted()
    }
}

// MARK: - Volume / warm-up switch (history.js workoutVolume, countsWarmups, volume-warmups.test.js)

public enum Volume {
    /// A row is a warm-up when its phase resolves to warmup (explicit phase wins over the
    /// legacy warmup boolean). Mirrors workout-model.js phaseForSet/isWarmupRow.
    public static func isWarmup(_ row: JSONValue?) -> Bool { Warmup.isWarmup(row) }
    /// Actual completed load x reps, including drops; per-side rows count each side.
    public static func completedVolume(_ row: JSONValue?) -> Double {
        guard let o = row?.object else { return 0 }
        if let sides = o["sides"]?.object {
            return ["L", "R"].reduce(0) { $0 + completedVolume(sides[$1]) }
        }
        guard o["done"]?.bool == true else { return 0 }
        let main = J.number(o["w"]) * J.number(o["r"])
        let drops = o["type"]?.string == "dropset" ? (o["drops"]?.array ?? []).reduce(0.0) {
            $0 + J.number($1.object?["w"]) * J.number($1.object?["r"])
        } : 0
        return main + drops
    }
    /// What one logged kilo of this entry is worth: 2 for an "each" load on two bells, else 1.
    public static func factor(_ entry: JSONValue?) -> Double {
        let e = entry?.object ?? [:]
        let load = e["target"]?.object?["dbLoad"]?.string ?? "as"
        let oneArm = e["side"]?.bool == true || e["target"]?.object?["side"]?.bool == true
        return load == "each" ? (oneArm ? 1 : 2) : 1
    }
    /// Sum of done sets, warm-ups left out unless the switch counts them.
    public static func workout(_ w: JSONValue?, warmups: Bool = false) -> Double {
        let entries = w?.object?["entries"]?.array ?? []
        var v = 0.0
        for e in entries {
            let f = factor(e)
            for s in e.object?["sets"]?.array ?? [] {
                if warmups || !isWarmup(s) { v += completedVolume(s) * f }
            }
        }
        return v
    }
    /// Settings > Units "Count warm-ups in volume": off unless the key is exactly true.
    public static func countsWarmups(_ state: JSONValue?) -> Bool {
        state?.object?["volumeWarmups"]?.bool == true
    }
    /// The volume a screen shows; a legacy record without entries keeps its cached `vol`.
    public static func session(_ w: JSONValue?, state: JSONValue?) -> Double {
        if w?.object?["entries"]?.array != nil {
            return Swift.max(0, workout(w, warmups: countsWarmups(state)))
        }
        let v = J.finite(w?.object?["vol"])
        return v.map { Swift.max(0, $0) } ?? 0
    }
}

// MARK: - Warm-up generation (history.js insertWarmupRow / buildSets)

public enum Warmup {
    public static let maxPlanned = 5
    /// phaseForSet: an explicit phase wins over the legacy warmup boolean; unknown token -> work.
    public static func isWarmup(_ row: JSONValue?) -> Bool {
        guard let o = row?.object else { return false }
        if let p = o["phase"], p != .null, let s = p.string, s != "" {
            let token = s.trimmingCharacters(in: .whitespaces).lowercased()
            return ["warmup", "warm-up", "warm_up"].contains(token)
        }
        return o["warmup"]?.bool == true
    }
    /// modeOf: explicit mode, else min/speed -> cardio, else reps. Timed holds stay scalar.
    public static func mode(_ cfg: JSONValue?) -> String {
        let o = cfg?.object ?? [:]
        if let m = o["mode"]?.string, ["reps", "time", "cardio"].contains(m) { return m }
        let cardio = [o["min"], o["speed"]].contains { value in
            guard let value else { return false }
            return value != .null
        }
        if cardio { return "cardio" }
        return "reps"
    }

    /// rungDown: rounded down to the step's grid, or the heaviest owned bell at or under it.
    public static func rungDown(_ x: Double, step: JSONValue?) -> Double {
        if let arr = step?.array { return Dumbbells.floor(arr.compactMap { $0.number }, x) }
        let s = step?.number ?? 2.5
        guard s > 0 else { return 0 }
        return floor(x / s) * s
    }
    /// an assisted machine ramps from MORE help: first at 2x the work weight, halves down,
    /// rounded UP to the step (1e-9 keeps 37.5/2.5 at 15, not 16).
    public static func assistedRung(from: Double, to: Double, step: JSONValue?) -> Double {
        let top = from > 0 ? from : 2 * to
        guard top > to else { return to }
        let x = to + (top - to) / 2
        if step?.array != nil { return x }
        let s = step?.number ?? 2.5
        guard s > 0 else { return to }
        return Swift.max(to, ceil(x / s - 1e-9) * s)
    }

    /// The weight a new warm-up rungs to: half the gap left to the work weight, rounded DOWN
    /// to a loadable rung, clamped to [floor, to]. Never outweighs the work set.
    public static func rampTo(from: Double, to: Double, step: JSONValue?, floor: Double, assisted: Bool) -> Double {
        guard to > 0 else { return 0 }
        if assisted { return assistedRung(from: from, to: to, step: step) }
        if to <= from { return to }
        return min(to, Swift.max(0, floor, rungDown(from + (to - from) / 2, step: step)))
    }

    /// makeSideSet: split combined reps across L/R at the same weight, no effort on the row.
    public static func makeSide(_ row: [String: JSONValue]) -> [String: JSONValue] {
        let half = J.round(J.number(row["r"]) / 2)
        let w = J.number(row["w"])
        var out = row
        out.removeValue(forKey: "rir"); out.removeValue(forKey: "rpe")
        let side: [String: JSONValue] = ["w": .number(w), "r": .number(half), "done": .bool(false)]
        out["sides"] = .object(["L": .object(side), "R": .object(side)])
        return syncSide(out)
    }
    /// syncSideAggregate: recompute the scalar mirror (r = L+R, w = max, done = L&&R).
    public static func syncSide(_ row: [String: JSONValue]) -> [String: JSONValue] {
        guard let sides = row["sides"]?.object, let L = sides["L"]?.object, let R = sides["R"]?.object else { return row }
        var out = row
        let lw = J.number(L["w"]), rw = J.number(R["w"]), lr = J.number(L["r"]), rr = J.number(R["r"])
        out["w"] = .number(Swift.max(lw, rw)); out["r"] = .number(lr + rr)
        out["done"] = .bool(L["done"]?.bool == true && R["done"]?.bool == true)
        for k in ["rir", "rpe", "drops", "clusters", "type"] { out.removeValue(forKey: k) }
        let rirs = [L["rir"], R["rir"]].compactMap { $0?.number }
        let rpes = [L["rpe"], R["rpe"]].compactMap { $0?.number }
        if let rir = rirs.min() { out["rir"] = .number(rir) }
        else if let rpe = rpes.max() { out["rpe"] = .number(rpe) }
        func sideType(_ side: [String: JSONValue]) -> String? {
            let type = side["type"]?.string ?? ""
            if type == "dropset" || type == "restpause" { return type }
            if side["drops"]?.array?.isEmpty == false { return "dropset" }
            if side["clusters"]?.array?.isEmpty == false { return "restpause" }
            return nil
        }
        if let type = sideType(L) ?? sideType(R) { out["type"] = .string(type) }
        return out
    }

    /// Insert one warm-up row at the end of the warm-up block. `rows` are JSONValue objects;
    /// the first WORK row's weight is the ramp target. Timed/cardio warm-ups stay scalar; only
    /// reps-mode per-side targets split. Returns the new rows array.
    public static func insert(rows: [JSONValue], mode: String, cfg: JSONValue?, step: JSONValue? = .number(2.5), floor: Double = 0, assisted: Bool = false) -> [JSONValue] {
        let firstWork = rows.firstIndex { !isWarmup($0) }
        let at = firstWork ?? rows.count
        let c = cfg?.object ?? [:]
        let prev = at > 0 ? rows[at - 1].object : nil
        let work = firstWork.flatMap { rows[$0].object }
        let from = prev.map { J.number($0["w"]) } ?? 0
        let to: Double
        if mode == "reps" || mode == "time" {
            to = work.map { J.number($0["w"]) } ?? J.number(c["weight"])
        } else { to = 0 }
        let weight = rampTo(from: from, to: to, step: step, floor: floor, assisted: assisted)

        var warm: [String: JSONValue]
        switch mode {
        case "cardio":
            warm = [
                "min": prev?["min"] ?? work?["min"] ?? (c["min"] ?? .number(20)),
                "speed": prev?["speed"] ?? work?["speed"] ?? (c["speed"] ?? .number(8)),
                "done": .bool(false), "phase": .string("warmup"), "warmup": .bool(true),
            ]
            if let ref = prev ?? work, let incline = ref["incline"] { warm["incline"] = incline }
        case "time":
            warm = [
                "sec": prev?["sec"] ?? work?["sec"] ?? (c["sec"] ?? .number(45)),
                "w": .number(weight), "done": .bool(false), "phase": .string("warmup"), "warmup": .bool(true),
            ]
        default:
            warm = [
                "w": .number(weight),
                "r": work?["r"] ?? prev?["r"] ?? (c["reps"] ?? .number(10)),
                "done": .bool(false), "phase": .string("warmup"), "warmup": .bool(true),
            ]
        }
        let perSide = mode == "reps" && (c["side"]?.bool == true)
        let warmRow: JSONValue = .object(perSide ? makeSide(warm) : warm)
        var next = rows
        next.insert(warmRow, at: at)
        return next
    }

    /// buildSets: work rows preceded by cfg.warmupSets (0...maxPlanned) ramped warm-ups.
    /// `work` is the already-built work rows (from history). Each warm-up stacks on the last.
    public static func build(work rows: [JSONValue], cfg: JSONValue?, step: JSONValue? = .number(2.5), floor: Double = 0, assisted: Bool = false) -> [JSONValue] {
        let c = cfg?.object ?? [:]
        let raw = J.round(J.number(c["warmupSets"]))
        let n = Int(Swift.max(0, min(Double(maxPlanned), raw)))
        guard n > 0 else { return rows }
        let mode = Warmup.mode(cfg)
        var out = rows
        for _ in 0..<n { out = insert(rows: out, mode: mode, cfg: cfg, step: step, floor: floor, assisted: assisted) }
        return out
    }
}
