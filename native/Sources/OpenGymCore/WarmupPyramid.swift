// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Ports frontend/src/lib/pyramid.js and the warm-up generation rules exercised by the
/// warmup-invariants / warmup-seed / volume-warmups / bar-defaults / bar-nobar / bar /
/// dumbbell-inventory / plates tests. Rows and configs stay JSONValue dictionaries; the
/// only failures are malformed structures that the upstream code cannot interpret.
public enum WarmupPyramidError: Error, Equatable {
    case unsupportedStructure(String)
}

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
    /// One-tap editor presets; the back-off pyramid contains a Max set.
    public static let presets: [[JSONValue]] = [
        [.number(12), .number(10), .number(8), .number(6)],
        [.number(6), .number(8), .number(10), .number(12)],
        [.number(12), .number(10), .number(8), .number(10), .number(12)],
        [.number(12), .number(8), .number(6), .string(max), .number(12)],
    ]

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

    /// Turning the toggle on starts from the flat sets × reps, clamped to 1...maxSets.
    public static func fromFlat(_ cfg: JSONValue?) -> [JSONValue] {
        let o = cfg?.object ?? [:]
        let n = Int(Swift.max(1, min(Double(maxSets), J.round(J.number(o["sets"])))))
        let reps = J.number(o["reps"]) > 0 ? o["reps"]! : .number(10)
        return Array(repeating: reps, count: n)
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

    /// Sized rest list, all-zero dropped so a pyramid that never set a rest keeps its shape.
    public static func normalizeRest(_ rest: JSONValue?, length: Int) -> [Double] {
        let src = rest?.array ?? []
        let out = (0..<Swift.max(0, length)).map { i -> Double in
            let raw = i < src.count ? J.finite(src[i]) ?? 0 : 0
            return Swift.max(0, J.round(raw))
        }
        return J.positive(out) ? out : []
    }

    /// Sized planned-weight list (2 decimals), all-zero dropped. Negative and junk read as 0.
    public static func normalizeWeight(_ weights: JSONValue?, length: Int) -> [Double] {
        let src = weights?.array ?? []
        let out = (0..<Swift.max(0, length)).map { i -> Double in
            let raw = i < src.count ? J.finite(src[i]) ?? 0 : 0
            return raw > 0 ? J.round2(raw) : 0
        }
        return J.positive(out) ? out : []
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

    /// The record a Max set at weight w is up against: the most reps any Max set of this
    /// exercise did at w or heavier. Ties: heavier, then first (strictly greater wins).
    public static func maxRecord(_ workouts: [JSONValue], exID: String, weight w: Double) -> MaxSet? {
        guard w.isFinite else { return nil }
        let floor = w
        var best: MaxSet?
        for s in maxSets(workouts, exID: exID) {
            if s.w < floor { continue }
            if best == nil || s.r > best!.r || (s.r == best!.r && s.w > best!.w) { best = s }
        }
        return best
    }

    /// Most reps in a Max set per workout, for the Stats chart.
    public static func maxRepsSeries(_ workouts: [JSONValue], exID: String) -> [(t: Double, y: Double, d: String, w: Double)] {
        var byWorkout: [String: (t: Double, y: Double, d: String, w: Double)] = [:]
        var order: [String] = []
        for s in maxSets(workouts, exID: exID) {
            let key = "\(s.t)|\(s.d)"
            if let cur = byWorkout[key] {
                if s.r > cur.y { byWorkout[key] = (s.t, s.r, s.d, s.w) }
            } else {
                byWorkout[key] = (s.t, s.r, s.d, s.w); order.append(key)
            }
        }
        return order.compactMap { byWorkout[$0] }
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
    /// A stored 0 is "no bar", not "unset" (issue #138); the key being absent means default.
    public static func isNoBar(_ state: JSONValue?, exID: String) -> Bool {
        state?.object?["barWeights"]?.object?[exID] == .number(0)
    }
    /// True when the user set their own bar weight for this exercise, including "no bar".
    public static func hasOverride(_ state: JSONValue?, exID: String) -> Bool {
        let own = state?.object?["barWeights"]?.object?[exID]
        return own == .number(0) || (own?.number ?? 0) > 0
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

    /// S.barDefaults with the profile unit's eq set to w; the built-in and non-positive clear.
    public static func withDefault(_ state: JSONValue?, eq: String, weight w: Double) -> [String: JSONValue] {
        let s = state?.object ?? [:]
        let unit = s["unit"]?.string == "lb" ? "lb" : "kg"
        var all: [String: JSONValue] = [:]
        if case .object(let o)? = s["barDefaults"] { all = o }
        var mine = all[unit]?.object ?? [:]
        let n = J.round2(w.isFinite ? w : 0)
        if n > 0, n != defaultWeight(eq, unit: unit) { mine[eq] = .number(n) }
        else { mine.removeValue(forKey: eq) }
        if mine.isEmpty { all.removeValue(forKey: unit) } else { all[unit] = .object(mine) }
        return all
    }
    /// S.barDefaults with the profile unit back on the built-in bars: the five BAR_TYPES are
    /// cleared for this unit, any other key and the other unit's map are kept (bar.js
    /// withStandardBars reduces withBarDefault(eq, 0) over the standard types only).
    public static func withStandardBars(_ state: JSONValue?) -> [String: JSONValue] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        var all = state?.object?["barDefaults"]?.object ?? [:]
        guard var mine = all[unit]?.object else { return all }
        for eq in types { mine.removeValue(forKey: eq) }
        if mine.isEmpty { all.removeValue(forKey: unit) } else { all[unit] = .object(mine) }
        return all
    }

    /// Plates per side: (total - bar) / 2, 2 decimals. nil when nothing sensible to show.
    /// A bar of 0 ("no bar") splits the whole total; a null bar means no bar exercise at all.
    public static func plateSplit(total: Double?, bar: Double?) -> Double? {
        guard let total, total > 0, let bar, bar >= 0, total > bar else { return nil }
        return J.round2((total - bar) / 2)
    }
}

// MARK: - Plate inventory and loading (plates.js, plateStack / rowLoad / inventoryFor)

public enum Plates {
    public static let sizes: [String: [Double]] = [
        "kg": [25, 20, 15, 10, 5, 2.5, 2, 1.5, 1.25, 1, 0.5],
        "lb": [45, 35, 25, 15, 10, 5, 2.5, 1.25, 1, 0.5],
    ]
    /// Sizes a profile without its own inventory is assumed NOT to have (the standard set).
    public static let uncommon: [String: Set<Double>] = [
        "kg": [2, 1.5, 1, 0.5], "lb": [15, 1.25, 1, 0.5],
    ]
    public static let defaultPairs = 6
    /// Stored size keys (positive numeric keys) with their raw counts. Matches plates.js
    /// sizesOf: it keeps EVERY positive key even when the count is 0, so "owning none of
    /// anything" stays distinct from "no inventory" (which falls back to the standard set).
    /// Junk values floor to 0 here; `inventory` is what drops non-positive counts.
    public static func sizesOf(_ entry: JSONValue?) throws -> [(w: Double, n: Int)] {
        guard let obj = entry?.object else { return [] }
        var out: [(w: Double, n: Int)] = []
        for (k, v) in obj {
            guard let kw = Double(k), kw.isFinite, kw > 0 else { continue }
            out.append((kw, Int(floor(J.finite(v) ?? 0))))
        }
        return out
    }
    /// Refuse a plate container that is neither an object nor null (e.g. an array or string).
    /// This is the exact rejection of an unsupported structure: it never guesses a plate set.
    public static func reject(_ entry: JSONValue?) throws {
        guard let entry else { return }
        if entry == .null { return }
        guard entry.object != nil else { throw WarmupPyramidError.unsupportedStructure("plates") }
    }
    /// Whether the profile counts its own plates for its unit (any positive size key present).
    public static func owns(_ state: JSONValue?) throws -> Bool {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        return try !sizesOf(state?.object?["plates"]?.object?[unit]).isEmpty
    }
    /// The plates this profile can load, heaviest first. Absent/empty key list -> standard set;
    /// a present list with all zero counts loads nothing (a deliberate "no plates" state).
    public static func inventory(_ state: JSONValue?) throws -> [(w: Double, n: Int)] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        let own = try sizesOf(state?.object?["plates"]?.object?[unit])
        let raw = own.isEmpty
            ? (sizes[unit] ?? []).filter { !uncommon[unit]!.contains($0) }.map { (w: $0, n: defaultPairs) }
            : own.filter { $0.n > 0 && $0.w > 0 }
        return raw.sorted { $0.w > $1.w }
    }
    public static func pairs(_ state: JSONValue?, _ w: Double) throws -> Int {
        try inventory(state).first { $0.w == w }?.n ?? 0
    }

    /// Plate stack for a per-side (or single-stack) load, in quarter-units so 1.25/2.5 stay exact.
    /// Heaviest-first greedy; returns the plates used and what is still missing.
    public static func stack(_ weight: Double, inv: [(w: Double, n: Int)]) -> (plates: [Double], missing: Double) {
        let requested = Swift.max(0, weight)
        let target = Int(floor(requested * 4))
        if target == 0 { return ([], requested) }
        let items = inv.filter { $0.w > 0 && $0.n > 0 }.sorted { $0.w > $1.w }
        var greedy: [Double] = []
        var left = target
        for p in items {
            let unit = Int(J.round(p.w * 4))
            var k = Swift.min(p.n, unit > 0 ? left / unit : 0)
            while k > 0 { greedy.append(p.w); left -= unit; k -= 1 }
        }
        let all = items.reduce(0) { $0 + Int(J.round($1.w * 4)) * $1.n }
        if left == 0 || target >= all {
            return (greedy, requested - Double(target - left) / 4)
        }
        // Exact fit with the fewest plates, biased to heavier plates on ties.
        let n = items.count, INF = 1_000_000_000
        var f = Array(repeating: Array(repeating: INF, count: target + 1), count: n + 1)
        f[n][0] = 0
        if n > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                let unit = Int(J.round(items[i].w * 4)), cap = items[i].n
                for s in 0...target {
                    var best = f[i + 1][s]
                    var k = 1
                    while k <= cap, k * unit <= s {
                        let v = f[i + 1][s - k * unit]
                        if v + k < best { best = v + k }
                        k += 1
                    }
                    f[i][s] = best
                }
            }
        }
        var sum = target
        while sum > 0, f[0][sum] >= INF { sum -= 1 }
        var plates: [Double] = []
        var s = sum
        for i in 0..<n {
            let unit = Int(J.round(items[i].w * 4)), cap = items[i].n
            var k = Swift.min(cap, unit > 0 ? s / unit : 0)
            while k >= 0 {
                if s - k * unit >= 0, f[i + 1][s - k * unit] + k == f[i][s] {
                    for _ in 0..<k { plates.append(items[i].w) }
                    s -= k * unit
                    break
                }
                k -= 1
            }
        }
        return (plates, requested - Double(sum) / 4)
    }
    /// The load line for one set row. base is the bar/sled weight already there.
    public static func rowLoad(kind: String, weight: Double, base: Double, inv: [(w: Double, n: Int)]) -> (perSide: Double, plates: [Double], missing: Double, barOnly: Bool)? {
        guard kind == "pairs" || kind == "single" else { return nil }
        guard weight > 0 else { return nil }
        let b = Swift.max(0, base)
        if weight <= b { return (0, [], 0, true) }
        let perSide = J.round2((weight - b) / (kind == "pairs" ? 2 : 1))
        let stock = kind == "single" ? inv.map { (w: $0.w, n: $0.n * 2) } : inv
        let result = stack(perSide, inv: stock)
        return (perSide, result.plates, result.missing, false)
    }
    /// S.plates with n pairs of size w for the profile unit, stamped.
    public static func withPairs(_ state: JSONValue?, w: Double, n: Double, now: Double) throws -> [String: JSONValue] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        var out = state?.object?["plates"]?.object ?? [:]
        var list: [String: JSONValue] = [:]
        let base: [(w: Double, n: Int)] = try owns(state)
            ? sizesOf(state?.object?["plates"]?.object?[unit])
            : inventory(state)
        for item in base { list[String(format: "%g", item.w)] = .number(Double(item.n)) }
        list[String(format: "%g", w)] = .number(Swift.max(0, J.round(n.isFinite ? n : 0)))
        list["_ts"] = .number(now)
        out[unit] = .object(list)
        return out
    }
    /// S.plates with the profile unit back on the standard set (a stamped list with no sizes).
    public static func withStandard(_ state: JSONValue?, now: Double) -> [String: JSONValue] {
        let unit = state?.object?["unit"]?.string == "lb" ? "lb" : "kg"
        var out = state?.object?["plates"]?.object ?? [:]
        out[unit] = .object(["_ts": .number(now)])
        return out
    }
}

// MARK: - Dumbbell inventory (dumbbells.js, dumbbell-inventory.test.js)

public enum Dumbbells {
    /// Quick lists: 2-50 kg in 2s (25), 5-100 lb in 5s (20).
    public static func presetWeights(_ unit: String) -> [Double] {
        let p = unit == "lb" ? (from: 5.0, to: 100.0, step: 5.0) : (from: 2.0, to: 50.0, step: 2.0)
        var out: [Double] = []
        var w = p.from
        while w <= p.to + 1e-9 { out.append(J.round3(w)); w += p.step }
        return out
    }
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
    /// The loads this exercise can be done at with the bells you own; nil when the inventory
    /// does not apply. A "total" load on two bells moves in pairs (2 x each weight).
    public static func ownedWeights(_ state: JSONValue?, eq: String?, load: String = "as", bells: Int = 2, bodyweight: Bool = false) -> [Double]? {
        if bodyweight { return nil }
        guard eq == "dumbbell" else { return nil }
        let ws = of(state)
        guard !ws.isEmpty else { return nil }
        if load == "total", bells == 2 { return ws.map { J.round3($0 * 2) } }
        return ws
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
    /// Deload: the owned weight nearest w*factor that is lighter than w, heavier on a tie.
    public static func deload(_ ws: [Double], _ w: Double, factor: Double) -> Double {
        let below = ws.filter { $0 < w - eps }
        guard let first = below.first else { return w }
        let ideal = w * factor
        return below.reduce(first) { best, x in
            let dx = abs(x - ideal), db = abs(best - ideal)
            if dx < db - eps || (dx <= db + eps && x > best) { return x }
            return best
        }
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
    /// Next drop weight: pct% lighter than prev, on the owned-bell grid, a loadable step, or .5.
    public static func nextDrop(_ prev: Double, pct: Double = 20, grid: JSONValue?) -> Double {
        let p = min(90, Swift.max(1, pct.isFinite && pct != 0 ? pct : 20))
        let base = Swift.max(0, prev.isFinite ? prev : 0)
        let raw = base * (1 - p / 100)
        if let arr = grid?.array {
            return J.round3(floor(arr.compactMap { $0.number }, raw))
        }
        if let step = grid?.number, step > 0 {
            var w = J.round(raw / step) * step
            if base > 0, w >= base { w = base - step }
            return J.round3(Swift.max(0, w))
        }
        return J.round(raw * 2) / 2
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
    /// Everything ever lifted, each session counted the way it shows.
    public static func lifetime(_ state: JSONValue?) -> Double {
        (state?.object?["workouts"]?.array ?? []).reduce(0) { $0 + session($1, state: state) }
    }
}

// MARK: - Warm-up generation (history.js insertWarmupRow / rerampWarmups / buildSets)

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
    public static func isSide(_ row: JSONValue?) -> Bool {
        row?.object?["sides"]?.object?["L"]?.object != nil && row?.object?["sides"]?.object?["R"]?.object != nil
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

    /// Recompute the warm-up block toward the weight the work rows ACTUALLY carry (a deload or
    /// bump rewrote them). Done warm-ups keep their weight; nothing to ramp toward -> untouched.
    public static func reramp(_ rows: [JSONValue], step: JSONValue? = .number(2.5), floor: Double = 0, assisted: Bool = false) -> [JSONValue] {
        guard let firstWork = rows.firstIndex(where: { !isWarmup($0) }), firstWork > 0 else { return rows }
        let target = J.number(rows[firstWork].object?["w"])
        guard target > 0 else { return rows }
        var out = rows
        var from = 0.0
        for i in 0..<firstWork {
            let row = out[i].object ?? [:]
            if row["done"]?.bool == true { from = J.number(row["w"]); continue }
            let w = assisted
                ? assistedRung(from: from, to: target, step: step)
                : (target > from
                   ? min(target, Swift.max(0, floor, rungDown(from + (target - from) / 2, step: step)))
                   : target)
            if isSide(out[i]) {
                var sides = row["sides"]?.object ?? [:]
                for key in ["L", "R"] {
                    if var s = sides[key]?.object { s["w"] = .number(w); sides[key] = .object(s) }
                }
                var patched = row; patched["sides"] = .object(sides)
                out[i] = .object(syncSide(patched))
            } else {
                var patched = row; patched["w"] = .number(w); out[i] = .object(patched)
            }
            from = w
        }
        return out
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
