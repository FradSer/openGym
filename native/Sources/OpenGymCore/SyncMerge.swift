// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// Field-by-field sync merge and causal stamping, ported from frontend/src/lib/sync-merge.js and
// api/sync-stamps.js. Documents are [String: JSONValue]. JSONValue is a value type: assigning a
// document copies it (copy-on-write), so every "clone" in the JS is implicit here and inputs are
// never mutated. Stamps are epoch-ms Doubles; comparisons are strict and ties are broken exactly
// as upstream (see the rule notes on each function).

// A nested alias avoids a module-wide `Doc` name that another slice could also declare.
private typealias Doc = SyncMerge.Doc

// MARK: - JSON helpers (JS `isMap`, `list`, `Number(v)||0`, `String(v)`, `JSON.stringify`)

private func obj(_ v: JSONValue?) -> Doc {
    guard let v, case .object(let d) = v else { return [:] }
    return d
}
private func arr(_ v: JSONValue?) -> [JSONValue] {
    guard let v, case .array(let a) = v else { return [] }
    return a
}
private func isMap(_ v: JSONValue?) -> Bool {
    guard let v, case .object = v else { return false }
    return true
}
private func str(_ v: JSONValue?) -> String? {
    guard let v, case .string(let s) = v else { return nil }
    return s
}
/// JS `Number(v) || 0` for the value shapes a stamp can hold.
private func num(_ v: JSONValue?) -> Double {
    guard let v else { return 0 }
    switch v {
    case .number(let n): return n.isFinite ? n : 0
    case .string(let s): return Double(s) ?? 0
    case .bool(let b): return b ? 1 : 0
    default: return 0
    }
}
/// JS `String(v)` in a template literal / map key, for the value shapes used as identifiers.
private func jsString(_ v: JSONValue?) -> String {
    guard let v else { return "undefined" }
    switch v {
    case .string(let s): return s
    case .number(let n):
        if n.isFinite && n == n.rounded() && abs(n) < 1e15 { return String(Int(n)) }
        return String(n)
    case .bool(let b): return b ? "true" : "false"
    case .null: return "null"
    case .array, .object: return jsonText(v)
    }
}
private func jsonEscape(_ s: String) -> String {
    var out = "\""
    for ch in s.unicodeScalars {
        switch ch.value {
        case 0x22: out += "\\\""
        case 0x5C: out += "\\\\"
        case 0x0A: out += "\\n"
        case 0x0D: out += "\\r"
        case 0x09: out += "\\t"
        case let c where c < 0x20: out += String(format: "\\u%04x", c)
        default: out.unicodeScalars.append(ch)
        }
    }
    return out + "\""
}
/// Deterministic compact JSON (sorted keys), used for undo markers and the Coach size guard.
private func jsonText(_ v: JSONValue) -> String {
    switch v {
    case .null: return "null"
    case .bool(let b): return b ? "true" : "false"
    case .number(let n): return jsString(.number(n))
    case .string(let s): return jsonEscape(s)
    case .array(let a): return "[" + a.map(jsonText).joined(separator: ",") + "]"
    case .object(let d):
        let keys = d.keys.sorted()
        return "{" + keys.map { jsonEscape($0) + ":" + jsonText(d[$0]!) }.joined(separator: ",") + "}"
    }
}
/// JS `JSON.stringify(x) === JSON.stringify(y)` over optional (possibly missing) values.
/// Swift object equality is key-order independent, which is a strict improvement for merge diffs.
private func sameJSON(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case (nil, _), (_, nil): return false
    case (let x?, let y?): return x == y
    }
}
private func clone(_ d: Doc) -> Doc { d }

// MARK: - SyncMerge

public enum SyncMerge {
    /// The document type used by every public helper.
    public typealias Doc = [String: JSONValue]
    // Registries (kept in lockstep with api/sync-stamps.js via the parity test upstream).
    public static let stampedMaps: [String] = ["balanceOverrides", "loadKind", "plates", "dbLoad", "dumbbells", "stackWeights", "dayNotes", "dayPhotos"]
    public static let ownMerge: Set<String> = ["_ts", "_rev", "_wid", "_wids", "_unstamped", "_prior", "active", "unit", "unitSet", "resetAt", "resetIds", "deleted", "edited", "undone", "routineOrder", "workouts", "routines", "customEx", "equipProfiles", "gymCards", "bodyweight", "measurements", "favEx", "exWeights", "balanceOverrides", "loadKind", "plates", "dbLoad", "dumbbells", "stackWeights", "dayNotes", "dayPhotos"]
    public static let perKey: Set<String> = ["week", "dayPlan", "exNotes", "barWeights", "exAliases"]
    public static let orderKey = "routineOrder"
    public static let entryMeta: Set<String> = ["id", "_ts", "_f", "_u"]
    public static let delLists: [String] = ["workouts", "routines", "customEx", "bodyweight", "measurements", "gymCards", "equipProfiles", "favEx"]
    public static let deletedMax = 5000
    public static let resetIdMax = 20000
    public static let editKeepMs = 180.0 * 86400000.0
    public static let coachCaps: [String: Int] = ["chat": 40, "log": 50, "snapshots": 3]
    public static let coachNamespaceMax = 262144

    // The catalogue's assisted-machine exercises (eq == "leverage machine" and "assist(ed)" in
    // the name). For these a smaller load is the better/harder one.
    private static let assistedIds: Set<String> = ["0009", "0015", "0017", "0019", "0572", "1027", "1431", "1432", "2364", "2749"]

    // MARK: identity / keys

    /// The later `_ts`; on a tie the first argument (callers pass local first).
    public static func newerOf(_ a: Doc?, _ b: Doc?) -> Doc? {
        return num(b?["_ts"]) > num(a?["_ts"]) ? b : a
    }
    private static func idKey(_ x: JSONValue?) -> String? {
        let d = obj(x)
        guard let id = d["id"], id != .null else { return nil }
        return jsString(id)
    }
    /// A workout's id, or its day-and-start as the identity key (legacy pre-id records).
    public static func workoutKey(_ w: JSONValue?) -> String {
        let d = obj(w)
        if let id = d["id"], id != .null { return jsString(id) }
        return jsString(d["d"]) + "|" + jsString(d["start"])
    }
    private static func keyOf(_ x: JSONValue, byWorkoutKey: Bool) -> String? {
        return byWorkoutKey ? workoutKey(x) : idKey(x)
    }
    private static func stampOf(_ v: JSONValue?) -> Double {
        return isMap(v) ? num(obj(v)["_ts"]) : 0
    }

    /// Entries of `newer` in their order, then those of `older` whose key nothing in `newer` has.
    /// Same key -> `newer`'s entry. Duplicate keys within one list are dropped (first wins).
    public static func unionById(_ newer: [JSONValue], _ older: [JSONValue], byWorkoutKey: Bool = false) -> [JSONValue] {
        var seen = Set<String>()
        var out: [JSONValue] = []
        for x in newer + older {
            guard let k = keyOf(x, byWorkoutKey: byWorkoutKey) else { out.append(x); continue }
            if seen.contains(k) { continue }
            seen.insert(k)
            out.append(x)
        }
        return out
    }

    /// unionById for a user-ordered list: an entry only `older` has goes right after its nearest
    /// earlier neighbour there (at the start when it has none).
    public static func unionByNeighbours(_ newer: [JSONValue], _ older: [JSONValue], byWorkoutKey: Bool = false) -> [JSONValue] {
        var out = unionById(newer, [], byWorkoutKey: byWorkoutKey)
        var at = Set(out.compactMap { keyOf($0, byWorkoutKey: byWorkoutKey) })
        var keyless: [JSONValue] = []
        var prev: String? = nil
        for x in older {
            guard let k = keyOf(x, byWorkoutKey: byWorkoutKey) else { keyless.append(x); continue }
            if !at.contains(k) {
                let i = prev == nil ? -1 : (out.firstIndex(where: { keyOf($0, byWorkoutKey: byWorkoutKey) == prev }) ?? -1)
                out.insert(x, at: i + 1)
                at.insert(k)
            }
            prev = k
        }
        return out + keyless
    }

    /// The kept workout's media list, then the other copy's refs whose hash it lacks.
    public static func mergeWorkoutMedia(_ kept: inout Doc, _ other: JSONValue?) {
        let mine = arr(kept["media"])
        let theirs = arr(obj(other)["media"])
        if theirs.isEmpty { return }
        var seen = Set(mine.compactMap { str(obj($0)["hash"]) })
        var extra: [JSONValue] = []
        for m in theirs {
            guard let h = str(obj(m)["hash"]) else { continue }
            if seen.contains(h) { continue }
            seen.insert(h)
            extra.append(m)
        }
        if !extra.isEmpty { kept["media"] = .array(mine + extra) }
    }

    private static func byDayStart(_ a: JSONValue, _ b: JSONValue) -> Bool {
        let da = str(obj(a)["d"]) ?? "", db = str(obj(b)["d"]) ?? ""
        if da == db { return num(obj(a)["start"]) < num(obj(b)["start"]) }
        return da < db
    }

    /// One entry per day; where both have a day, the one edited later (`t`); a typed-in weigh-in
    /// (`src` absent) beats a health-hub reading (`src` present) regardless of time. Sorted by day.
    public static func mergeBodyweight(_ a: [JSONValue], _ b: [JSONValue]) -> [JSONValue] {
        var byDay: [String: JSONValue] = [:]
        for e in a + b {
            let d = obj(e)
            guard let dayValue = d["d"], dayValue != .null else { continue }
            // JS `e.d == null` is the only guard: a numeric day is a valid Map key too.
            let day = jsString(dayValue)
            let cur = byDay[day]
            let curSrc = cur.map { obj($0)["src"] != nil } ?? false
            let eSrc = d["src"] != nil
            let better: Bool
            if cur == nil { better = true }
            else if curSrc != eSrc { better = !eSrc }
            else { better = num(d["t"]) > num(obj(cur)["t"]) }
            if better { byDay[day] = e }
        }
        return byDay.values.sorted { x, y in
            let dx = obj(x)["d"], dy = obj(y)["d"]
            if let nx = dx?.number, let ny = dy?.number { return nx < ny }
            return jsString(dx) < jsString(dy)
        }
    }

    // MARK: kept loads per exercise

    private static func isAssisted(_ id: String) -> Bool { assistedIds.contains(id) }
    private static func betterWeight(_ id: String, _ a: Double, _ b: Double) -> Double {
        return isAssisted(id) ? min(a, b) : max(a, b)
    }
    private static func beatsWeight(_ id: String, _ w: Double, _ prev: Double) -> Bool {
        return w > 0 && (prev <= 0 || (isAssisted(id) ? w < prev : w > prev))
    }
    /// Key union with the better load for a key both hold (`beatsWeight` knows which way each
    /// exercise progresses).
    public static func mergeExWeights(_ n: Doc?, _ o: Doc?) -> Doc {
        var out = o ?? [:]
        for (k, v) in (n ?? [:]) { out[k] = v }
        for k in (o ?? [:]).keys {
            guard let ov = o?[k] else { continue }
            let nw = num(obj(n?[k])["w"])
            let ow = num(obj(ov)["w"])
            if beatsWeight(k, ow, nw) { out[k] = ov }
        }
        return out
    }

    /// JS `phaseForSet` / `isWarmupRow` (workout-model.js): an explicit phase wins over the
    /// legacy `warmup` boolean; anything else counts as work.
    private static func isWarmupRow(_ set: JSONValue) -> Bool {
        let d = obj(set)
        if let phase = str(d["phase"]), !phase.isEmpty {
            let t = phase.trimmingCharacters(in: .whitespaces).lowercased()
            if t == "warmup" || t == "warm-up" || t == "warm_up" { return true }
            if t == "work" { return false }
        }
        return d["warmup"] == .bool(true)
    }
    /// JS `explicitMode` (workout-model.js): an explicit `mode` or the legacy `unit` token.
    private static func explicitMode(_ source: JSONValue?) -> String? {
        let d = obj(source)
        if let m = str(d["mode"])?.trimmingCharacters(in: .whitespaces).lowercased(),
           ["reps", "time", "cardio"].contains(m) { return m }
        switch str(d["unit"])?.trimmingCharacters(in: .whitespaces).lowercased() ?? "" {
        case "rep", "reps", "repetition", "repetitions": return "reps"
        case "sec", "secs", "second", "seconds": return "time"
        case "min", "mins", "minute", "minutes": return "cardio"
        default: return nil
        }
    }
    /// JS `inferredMode` (workout-model.js).
    private static func inferredMode(_ source: JSONValue?) -> String? {
        if let m = explicitMode(source) { return m }
        let d = obj(source)
        if (str(d["mode"]) ?? "").trimmingCharacters(in: .whitespaces).lowercased() == "amrap" { return "reps" }
        if d["min"] != nil || d["speed"] != nil { return "cardio" }
        if d["sec"] != nil || d["seconds"] != nil || d["durationSec"] != nil { return "time" }
        if d["r"] != nil || d["reps"] != nil || d["actualReps"] != nil { return "reps" }
        return nil
    }
    /// JS `modeForSet(set, target)` (workout-model.js).
    private static func modeForSet(_ set: JSONValue, _ target: JSONValue?) -> String {
        explicitMode(set) ?? inferredMode(target) ?? inferredMode(set) ?? "reps"
    }
    /// Whether a row has completed work, counting either limb of a per-side row.
    private static func hasCompletedWork(_ set: JSONValue) -> Bool {
        let d = obj(set)
        let sides = obj(d["sides"])
        if sides["L"] != nil, sides["R"] != nil {
            return obj(sides["L"])["done"] == .bool(true) || obj(sides["R"])["done"] == .bool(true)
        }
        return d["done"] == .bool(true)
    }
    /// Best completed load from an entry's authoritative metric rows (history.js
    /// bestWeightForEntry / metricRowsForEntry). Reps rows take precedence over timed and cardio
    /// rows; assistance machines fold the other way. A legacy `topW` is a fallback only for an
    /// all-reps record with no completed work rows and no warm-up marker.
    private static func bestWeightForEntry(_ e: Doc) -> Double {
        let id = str(e["id"]) ?? ""
        let assisted = isAssisted(id)
        let sets = arr(e["sets"])
        let target = e["target"] ?? .object(e)
        let workRows = sets.filter { !isWarmupRow($0) }
        // JS metricRowsForEntry('reps'): completed work rows whose resolved mode is reps. When any
        // exist they are authoritative; otherwise every completed work row counts (timed holds).
        let repsRows = workRows.filter { hasCompletedWork($0) && modeForSet($0, target) == "reps" }
        let chosen = repsRows.isEmpty ? workRows.filter { hasCompletedWork($0) } : repsRows
        var best = 0.0
        var has = false
        func consider(_ w: Double) {
            if assisted && !(w > 0) { return }
            best = has ? betterWeight(id, best, w) : w
            has = true
        }
        for s in chosen {
            let d = obj(s)
            let sides = obj(d["sides"])
            if let l = sides["L"], let r = sides["R"] {
                for side in [l, r] where obj(side)["done"] == .bool(true) {
                    if let w = obj(side)["w"]?.number { consider(w) }
                }
            } else if let w = d["w"]?.number {
                consider(w)
            }
        }
        if has { return best }
        // Legacy topW fallback: only for an all-reps record, no warm-up row, no non-reps work row.
        let parentMode = modeForSet(.object(e), target)
        let hasNonReps = workRows.contains { modeForSet($0, target) != "reps" }
        let hasWarmup = sets.contains { isWarmupRow($0) }
        if parentMode == "reps", !hasNonReps, !hasWarmup, let tw = e["topW"]?.number, tw.isFinite {
            if best <= 0 || (assisted ? tw > 0 && tw < best : tw > best) { best = tw }
        }
        return best
    }

    /// The kept load of an exercise a kept workout edit touched: best of merged history and the
    /// editing copies' own kept loads. nil means the key should be removed.
    private static func correctedExWeight(_ id: String, workouts: [JSONValue], sources: [Doc?]) -> Doc? {
        var best: Doc? = nil
        func consider(_ c: Doc?) {
            guard let c, num(c["w"]) > 0 else { return }
            if best == nil || beatsWeight(id, num(c["w"]), num(best?["w"])) { best = c }
        }
        for w in workouts {
            for e in arr(obj(w)["entries"]) {
                let ed = obj(e)
                guard let eid = str(ed["id"]), eid == id else { continue }
                consider(["w": .number(bestWeightForEntry(ed)), "d": obj(w)["d"] ?? .null])
            }
        }
        for src in sources { consider(obj(src?[id])) }
        return best
    }

    /// Stamp `_ts` on a workout edited after it was logged.
    public static func stampWorkout(_ w: inout Doc, now: Double) { w["_ts"] = .number(now) }

    private static func marker(_ v: JSONValue?) -> [JSONValue]? {
        guard let v, case .array(let a) = v else { return nil }
        return a
    }

    // MARK: - The Coach's history (chat / log / snapshots)

    public static func snapshotKey(_ x: JSONValue?) -> String? {
        guard isMap(x) else { return nil }
        let d = obj(x)
        if let id = d["id"], id != .null { return jsString(id) }
        let pid: String
        if let p = d["proposalId"], p != .null { pid = jsString(p) } else { pid = "" }
        return jsString(.number(num(d["at"]))) + "|" + pid
    }
    private static func coachKey(_ field: String, _ x: JSONValue?) -> String? {
        if field == "snapshots" { return snapshotKey(x) }
        guard isMap(x), let id = obj(x)["id"], id != .null else { return nil }
        return jsString(id)
    }
    /// `xs` then `ys`, each key once (first wins), ordered by `at` then by input order. Keyless
    /// entries stay, from `xs` only.
    private static func unionInTime(_ xs: [JSONValue], _ ys: [JSONValue], field: String) -> [JSONValue] {
        struct Slot { let x: JSONValue; let at: Double; let from: Int; let i: Int }
        var seen = Set<String>()
        var out: [Slot] = []
        var i = 0
        for (from, l) in [(0, xs), (1, ys)] {
            var at = 0.0
            for x in l {
                if x == .null { continue }
                let k = coachKey(field, x)
                if let n = obj(x)["at"]?.number, n > 0 { at = n }
                if k == nil {
                    if from == 0 { out.append(Slot(x: x, at: at, from: from, i: i)); i += 1 }
                    continue
                }
                if seen.contains(k!) { continue }
                seen.insert(k!)
                out.append(Slot(x: x, at: at, from: from, i: i)); i += 1
            }
        }
        out.sort { a, b in a.at != b.at ? a.at < b.at : (a.from != b.from ? a.from < b.from : a.i < b.i) }
        return out.map { $0.x }
    }

    /// The Coach namespace of two copies: `win`'s, with chat/log/snapshots joined with `other`'s.
    public static func mergeCoach(_ win: JSONValue?, _ other: JSONValue?) -> JSONValue? {
        guard isMap(win), isMap(other) else { return win }
        var out = obj(win)
        for f in ["chat", "log", "snapshots"] {
            let winArr = obj(win)[f]?.array != nil, otherArr = obj(other)[f]?.array != nil
            if !winArr && !otherArr { continue }
            out[f] = .array(unionInTime(arr(obj(win)[f]), arr(obj(other)[f]), field: f))
        }
        var used = Set<String>()
        var byProposal: [Doc] = []
        for e in arr(out["log"]) {
            let d = obj(e)
            guard str(d["kind"]) == "revert" else { continue }
            if let snap = d["snap"], snap != .null { used.insert(jsString(snap)) }
            else if let p = d["proposalId"], p != .null { byProposal.append(d) }
        }
        if let snaps = out["snapshots"]?.array {
            let kept = snaps.filter { x in
                let sk = snapshotKey(x) ?? ""
                if used.contains(sk) { return false }
                if let pid = obj(x)["proposalId"], pid != .null, byProposal.contains(where: { e in
                    e["proposalId"] == pid && num(obj(x)["at"]) <= num(e["at"])
                }) { return false }
                return true
            }
            out["snapshots"] = .array(kept)
        }
        for (f, max) in coachCaps {
            if let a = out[f]?.array, a.count > max { out[f] = .array(Array(a.suffix(max))) }
        }
        var guardCount = 0
        while jsonText(.object(out)).utf16.count > coachNamespaceMax && guardCount < 60 {
            guardCount += 1
            if arr(out["chat"]).count > 8 { out["chat"] = .array(Array(arr(out["chat"]).dropFirst())) }
            else if arr(out["snapshots"]).count > 1 { out["snapshots"] = .array(Array(arr(out["snapshots"]).dropFirst())) }
            else if arr(out["log"]).count > 1 { out["log"] = .array(Array(arr(out["log"]).dropFirst())) }
            else { break }
        }
        return .object(out)
    }

    // MARK: - Undo markers

    /// The `[base, del, at]` marker of field `k` when it still describes the value stamped `at`.
    private static func undoOf(_ marks: JSONValue?, _ k: String, _ at: Double) -> [JSONValue]? {
        guard let a = marker(obj(marks)[k]), a.count == 3, at > 0, num(a[2]) == at else { return nil }
        return a
    }
    /// Between two stamps of one field: which side's value stays ('x', 'y', '' on a tie) and the
    /// stamp it carries. An Undo wins a tie against a change made on the removal.
    private static func undoPick(_ tx: Double, _ ux: [JSONValue]?, _ ty: Double, _ uy: [JSONValue]?) -> (String, Double) {
        if tx > ty {
            if let ux, ty > num(ux[0]), ty < num(ux[1]) { return ("y", tx + 1) }
            return ("x", tx)
        }
        if ty > tx {
            if let uy, tx > num(uy[0]), tx < num(uy[1]) { return ("x", ty + 1) }
            return ("y", ty)
        }
        if ux != nil && uy == nil { return ("x", tx) }
        if uy != nil && ux == nil { return ("y", ty) }
        return ("", tx)
    }
    /// Markers brought up to date after a change stamped `now`. Returns the markers left, or nil.
    private static func settleMarks(_ marks: JSONValue?, _ stamps: Doc, _ now: Double) -> Doc? {
        guard isMap(marks) else { return nil }
        var out: Doc = [:]
        for (k, mv) in obj(marks) {
            guard let a = marker(mv) else { continue }
            let at = num(stamps[k])
            if a.count == 2 && at == now {
                out[k] = .array([.number(num(a[0])), .number(num(a[1])), .number(now)])
            } else if a.count == 3 && at > 0 && num(a[2]) == at {
                out[k] = mv
            }
        }
        return out.isEmpty ? nil : out
    }
    private static func editedValue(_ s: Doc?, _ k: String) -> JSONValue? {
        if let dot = k.firstIndex(of: ".") {
            let f = String(k[..<dot]), sub = String(k[k.index(after: dot)...])
            guard isMap(s?[f]) else { return nil }
            return obj(s?[f])[sub]
        }
        return s?[k]
    }
    /// What an Undo needs to mark: for every stamped setting/plan day that changed, its stamp
    /// before and after, and the JSON of its value before.
    public static func undoMarks(_ before: Doc?, _ after: Doc?) -> Doc {
        let eb = obj(before?["edited"]), ea = obj(after?["edited"])
        var out: Doc = [:]
        for (k, at) in ea {
            if num(at) == num(eb[k]) { continue }
            out[k] = .array([.number(num(eb[k])), .number(num(at)), .string(jsonText(editedValue(before, k) ?? .null))])
        }
        return out
    }
    /// In an Undo's draft `s`, mark settings that are now exactly what they were before.
    public static func markUndone(_ s: Doc, _ marks: Doc?) -> Doc {
        var out = s
        let ed = obj(s["edited"])
        for (k, mv) in (marks ?? [:]) {
            guard let a = marker(mv), a.count >= 3 else { continue }
            let del = num(a[1]), was = str(a[2]) ?? ""
            if num(ed[k]) != del || jsonText(editedValue(s, k) ?? .null) != was { continue }
            var u = obj(out["undone"])
            u[k] = .array([.number(num(a[0])), .number(del)])
            out["undone"] = .object(u)
        }
        return out
    }
    /// The same for one field `k` of an entry `x`.
    public static func markEntryUndone(_ x: Doc, _ k: String, base: Double, del: Double) -> Doc {
        var out = x
        guard del > 0, fieldTime(x, k) == del else { return out }
        var u = obj(out["_u"])
        u[k] = .array([.number(base), .number(del)])
        out["_u"] = .object(u)
        return out
    }

    // MARK: - Entries merged field by field

    private static func fieldTime(_ x: Doc, _ k: String) -> Double { num(obj(x["_f"])[k]) }

    /// Stamp `x` (new version of entry `old`) as edited at `now`: its `_ts`, and in `_f` every
    /// field that differs from `old`. A new entry gets its `_ts` only. Returns the stamped entry.
    public static func stampEntry(_ old: Doc?, _ x: Doc, now: Double) -> Doc {
        var out = x
        out["_ts"] = .number(now)
        guard let old else { return out }
        var f = obj(old["_f"])
        let allKeys = Set(old.keys).union(x.keys)
        for k in allKeys {
            if entryMeta.contains(k) { continue }
            if (old[k] != nil) != (out[k] != nil) || !sameJSON(old[k], out[k]) { f[k] = .number(now) }
        }
        if !f.isEmpty { out["_f"] = .object(f) } else { out.removeValue(forKey: "_f") }
        if let u = settleMarks(out["_u"], f, now) { out["_u"] = .object(u) } else { out.removeValue(forKey: "_u") }
        return out
    }

    /// Two versions of one entry: the version edited last (`_ts`; `a` on a tie), with every field
    /// the other side changed later (`_f`) taken from that side, removal included.
    public static func mergeEntry(_ a: Doc, _ b: Doc) -> Doc {
        let bNewer = num(b["_ts"]) > num(a["_ts"])
        let n = bNewer ? b : a
        let o = bNewer ? a : b
        var out = n
        var f = obj(o["_f"])
        for (k, v) in obj(n["_f"]) { if !(num(f[k]) > num(v)) { f[k] = v } }
        var u: Doc = [:]
        var bumped = 0.0
        let allKeys = Set(n.keys).union(o.keys).union(f.keys)
        for k in allKeys {
            if entryMeta.contains(k) { continue }
            let tn = fieldTime(n, k), to = fieldTime(o, k)
            let (side, at) = undoPick(tn, undoOf(n["_u"], k, tn), to, undoOf(o["_u"], k, to))
            if side == "y" {
                if let v = o[k] { out[k] = v } else { out.removeValue(forKey: k) }
            }
            if at > max(tn, to) { f[k] = .number(at); bumped = max(bumped, at) }
            let kept: [JSONValue]? = side == "y" ? undoOf(o["_u"], k, at)
                : side == "x" ? undoOf(n["_u"], k, at)
                : (undoOf(n["_u"], k, at) ?? undoOf(o["_u"], k, at))
            if let kept { u[k] = .array(kept) }
        }
        if !f.isEmpty { out["_f"] = .object(f) } else { out.removeValue(forKey: "_f") }
        if !u.isEmpty { out["_u"] = .object(u) } else { out.removeValue(forKey: "_u") }
        let ts = max(num(a["_ts"]), num(b["_ts"]), bumped)
        if ts != 0 { out["_ts"] = .number(ts) }
        return out
    }

    /// A settings map whose entries carry their own `_ts`: every key of either side, and of a
    /// shared key the entry set last. On a tie (or with `prefer`) the newer side's entry stays.
    public static func mergeStampedMap(_ newer: Doc?, _ older: Doc?, prefer: Bool = false) -> Doc {
        let n = newer ?? [:], o = older ?? [:]
        var out = o
        for (k, v) in n { out[k] = v }
        if !prefer {
            for k in o.keys {
                if n[k] != nil && stampOf(o[k]) > stampOf(n[k]) { out[k] = o[k] }
            }
        }
        return out
    }

    /// Exercise equipment needed by convBarWeights. A caller that has the generated
    /// catalogue can pass it through `exerciseCatalogue`; without one only explicit
    /// per-entry `eq` fields are used, so off-list values keep ordinary conversion.
    public nonisolated(unsafe) static var exerciseCatalogue: [String: Doc] = [:]
    private static func equipmentOf(_ exerciseID: String, in state: Doc) -> String? {
        if let eq = exerciseCatalogue[exerciseID]?["eq"]?.string { return eq }
        for key in ["routines", "customEx"] {
            for item in arr(state[key]) {
                let row = obj(item)
                if jsString(row["id"]) == exerciseID, let eq = row["eq"]?.string { return eq }
                for ex in arr(row["ex"]) where jsString(obj(ex)["id"]) == exerciseID {
                    if let eq = obj(ex)["eq"]?.string { return eq }
                }
            }
        }
        return nil
    }

    // MARK: - Units

    private static func unitOf(_ s: Doc?) -> String { str(s?["unit"]) == "lb" ? "lb" : "kg" }
    private static func unitStamp(_ s: Doc?) -> Double { num(obj(s?["unitSet"])["at"]) }
    private static let lbPerKg = 2.2046226218
    private static func convertWeight(_ v: JSONValue?, from: String, to: String) -> JSONValue? {
        guard let v, from != to, let n = v.number, n.isFinite else { return v }
        if to == "lb" { return .number((n * lbPerKg * 2).rounded() / 2) }
        return .number((n / lbPerKg * 4).rounded() / 4)
    }
    private static func convertBodyWeight(_ v: JSONValue?, from: String, to: String) -> JSONValue? {
        guard let v, from != to, let n = v.number, n.isFinite else { return v }
        return .number(((to == "lb" ? n * lbPerKg : n / lbPerKg) * 10).rounded() / 10)
    }
    private static func isSideSet(_ set: JSONValue) -> Bool {
        let sides = obj(set)["sides"]
        guard isMap(sides), obj(sides)["L"] != nil, obj(sides)["R"] != nil else { return false }
        return true
    }
    /// Recompute a per-side row's scalar mirror (`w = max(L,R)`, `r = L+R`, `done = L && R`).
    private static func syncSideAggregate(_ row: Doc) -> Doc {
        guard isSideSet(.object(row)) else { return row }
        var out = row
        let l = obj(row["sides"])["L"], r = obj(row["sides"])["R"]
        let ld = obj(l), rd = obj(r)
        var sides = obj(out["sides"])
        sides["L"] = .object(ld); sides["R"] = .object(rd)
        out["sides"] = .object(sides)
        out["r"] = .number(num(ld["r"]) + num(rd["r"]))
        out["w"] = .number(max(num(ld["w"]), num(rd["w"])))
        out["done"] = .bool(ld["done"] == .bool(true) && rd["done"] == .bool(true))
        for k in ["rir", "rpe", "drops", "clusters", "type"] { out.removeValue(forKey: k) }
        let rirs = [ld["rir"], rd["rir"]].compactMap { $0?.number }
        let rpes = [ld["rpe"], rd["rpe"]].compactMap { $0?.number }
        if !rirs.isEmpty { out["rir"] = .number(rirs.min()!) }
        else if !rpes.isEmpty { out["rpe"] = .number(rpes.max()!) }
        return out
    }
    private static func convSet(_ set: JSONValue, from: String, to: String) -> JSONValue {
        var out = obj(set)
        if isSideSet(set) {
            var sides = obj(out["sides"])
            sides["L"] = convSet(sides["L"] ?? .null, from: from, to: to)
            sides["R"] = convSet(sides["R"] ?? .null, from: from, to: to)
            out["sides"] = .object(sides)
            return .object(syncSideAggregate(out))
        }
        if let w = out["w"] { out["w"] = convertWeight(w, from: from, to: to) }
        if let drops = out["drops"]?.array {
            out["drops"] = .array(drops.map { d in
                var row = obj(d); row["w"] = convertWeight(row["w"], from: from, to: to); return .object(row)
            })
        }
        return .object(out)
    }
    private static func convTarget(_ cfg: JSONValue, from: String, to: String) -> JSONValue {
        var out = obj(cfg)
        if let w = out["weight"] { out["weight"] = convertWeight(w, from: from, to: to) }
        if num(out["inc"]) > 0 && (out["mode"] == nil || str(out["mode"]) == "reps") {
            if let inc = out["inc"] { out["inc"] = convertWeight(inc, from: from, to: to) }
        }
        if let warmups = out["warmup"]?.array {
            out["warmup"] = .array(warmups.map { w in
                var row = obj(w)
                if row["weight"] != nil { row["weight"] = convertWeight(row["weight"], from: from, to: to) }
                return .object(row)
            })
        }
        if let pw = out["pyramidWeight"]?.array {
            out["pyramidWeight"] = .array(pw.map { num($0) > 0 ? (convertWeight($0, from: from, to: to) ?? $0) : $0 })
        }
        return .object(out)
    }
    private static func convEntry(_ e: JSONValue, from: String, to: String) -> JSONValue {
        var out = obj(e)
        if let tw = out["topW"] { out["topW"] = convertWeight(tw, from: from, to: to) }
        if let t = out["target"] { out["target"] = convTarget(t, from: from, to: to) }
        if let p = out["planned"] { out["planned"] = convTarget(p, from: from, to: to) }
        if let sets = out["sets"]?.array { out["sets"] = .array(sets.map { convSet($0, from: from, to: to) }) }
        return .object(out)
    }
    /// Completed volume of a set, for recomputing a workout's cached `vol` after conversion.
    private static func completedVolumeOf(_ set: JSONValue) -> Double {
        let d = obj(set)
        if isSideSet(set) {
            let sides = obj(d["sides"])
            return completedVolumeOf(sides["L"] ?? .null) + completedVolumeOf(sides["R"] ?? .null)
        }
        guard d["done"] == .bool(true) else { return 0 }
        var v = num(d["w"]) * num(d["r"])
        if let drops = d["drops"]?.array, str(d["type"]) == "dropset" {
            for drop in drops { v += num(obj(drop)["w"]) * num(obj(drop)["r"]) }
        }
        return v
    }
    private static func workoutVolume(_ w: Doc) -> Double {
        var v = 0.0
        for e in arr(w["entries"]) {
            for s in arr(obj(e)["sets"]) {
                let d = obj(s)
                let ph = str(d["phase"])?.lowercased() ?? ""
                if ph == "warmup" || d["warmup"] == .bool(true) { continue }
                v += completedVolumeOf(s)
            }
        }
        return v
    }
    private static func convSession(_ s: JSONValue, from: String, to: String) -> JSONValue {
        var out = obj(s)
        out["entries"] = .array(arr(out["entries"]).map { convEntry($0, from: from, to: to) })
        if let bw = out["bw"] { out["bw"] = convertBodyWeight(bw, from: from, to: to) }
        if let vol = out["vol"], vol.number != nil { out["vol"] = .number(workoutVolume(out)) }
        return .object(out)
    }
    /// A copy with every weight expressed in `to`, and `unit` set to it. Per-unit inventories
    /// (plates, dumbbells, barDefaults) and the load kinds are carried over unchanged.
    public static func convertStateUnit(_ s: Doc, to: String) -> Doc {
        let from = unitOf(s)
        if from == to { return s }
        var out = s
        out["unit"] = .string(to)
        if let bw = out["bodyweight"]?.array {
            out["bodyweight"] = .array(bw.map { b in var e = obj(b); e["w"] = convertBodyWeight(e["w"], from: from, to: to); return .object(e) })
        }
        if let tw = out["targetW"] { out["targetW"] = convertBodyWeight(tw, from: from, to: to) }
        if isMap(s["rateGoal"]), str(obj(s["rateGoal"])["by"]) == "w" {
            var goal = obj(s["rateGoal"])
            for k in ["lo", "hi"] { goal[k] = .number(((to == "lb" ? num(goal[k]) * lbPerKg : num(goal[k]) / lbPerKg) * 100).rounded() / 100) }
            out["rateGoal"] = .object(goal)
        }
        if let ew = out["exWeights"]?.object {
            var m: Doc = [:]
            for (k, v) in ew {
                if var row = v.object { row["w"] = convertWeight(row["w"], from: from, to: to); m[k] = .object(row) }
                else { m[k] = convertWeight(v, from: from, to: to) ?? v }
            }
            out["exWeights"] = .object(m)
        }
        if let bw = out["barWeights"]?.object {
            // units.js convBarWeights: a bare default bar in the old unit becomes
            // that bar type's stamped default in the new unit, not a converted
            // number; an override matching the target unit's effective default is
            // redundant and is dropped. A stored 0 means "no bar" and is kept.
            var m: Doc = [:]
            for (exerciseID, value) in bw {
                guard case .number(let v) = value, v.isFinite, v >= 0 else { continue }
                if v == 0 { m[exerciseID] = .number(0); continue }
                guard let eq = Self.equipmentOf(exerciseID, in: s) else {
                    m[exerciseID] = convertWeight(value, from: from, to: to) ?? value
                    continue
                }
                let oldDefault = BarEquipment.defaultWeight(eq, unit: from)
                let newDefault = BarEquipment.defaultWeight(eq, unit: to)
                let converted: JSONValue
                if let oldDefault, oldDefault == v, let replacement = newDefault {
                    converted = .number(replacement)
                } else {
                    converted = convertWeight(value, from: from, to: to) ?? value
                }
                var targetUnit = s
                targetUnit["unit"] = .string(to)
                let effective = BarEquipment.typeWeight(.object(targetUnit), eq: eq)
                if let effective, let c = converted.number, c == effective { continue }
                m[exerciseID] = converted
            }
            out["barWeights"] = .object(m)
        }
        if let routines = out["routines"]?.array {
            out["routines"] = .array(routines.map { r in
                var row = obj(r)
                row["ex"] = .array(arr(row["ex"]).map { convTarget($0, from: from, to: to) })
                return .object(row)
            })
        }
        if let workouts = out["workouts"]?.array {
            out["workouts"] = .array(workouts.map { convSession($0, from: from, to: to) })
        }
        if let active = out["active"], active != .null, isMap(active) {
            out["active"] = convSession(active, from: from, to: to)
        }
        return out
    }
    /// `follow` in the unit of `lead`: converted, or only relabelled when `lead`'s last switch
    /// kept the numbers (`unitSet.convert === false`).
    public static func inUnitOf(_ follow: Doc?, _ lead: Doc?) -> Doc? {
        let to = unitOf(lead)
        guard let follow else { return nil }
        if unitOf(follow) == to { return follow }
        if let convert = obj(lead?["unitSet"])["convert"], convert == .bool(false) {
            var out = follow; out["unit"] = .string(to); return out
        }
        var src = follow; src["unit"] = .string(unitOf(follow))
        return convertStateUnit(src, to: to)
    }

    // MARK: - Reset

    private static func workoutTime(_ w: JSONValue?) -> Double {
        let d = obj(w)
        let ts = num(d["_ts"])
        if ts != 0 { return ts }
        let end = num(d["end"])
        if end != 0 { return end }
        return num(d["start"])
    }
    private static func bodyweightKey(_ e: JSONValue?) -> String {
        let d = obj(e)
        return jsString(d["d"]) + "|" + (d["t"].map(jsString) ?? "")
    }
    /// The name of an entry in `resetIds`, by field.
    private static func resetKey(_ field: String, _ x: JSONValue?) -> String {
        switch field {
        case "workouts": return workoutKey(x)
        case "bodyweight", "measurements": return bodyweightKey(x)
        case "favEx": return jsString(x)
        default: return idKey(x) ?? "undefined"
        }
    }
    private static var resetLists: [String] { ["workouts", "routines", "customEx", "bodyweight", "measurements", "gymCards", "equipProfiles", "favEx"] }
    private static var resetMaps: [String] { ["exNotes", "barWeights", "exAliases"] + stampedMaps }
    private static func capIds(_ xs: [String]) -> [String] {
        xs.count > resetIdMax ? Array(xs.suffix(resetIdMax)) : xs
    }
    /// Every field's names from `a` then `b`, each once, capped at `resetIdMax`.
    public static func mergeResetIds(_ a: Doc?, _ b: Doc?) -> Doc {
        var out: Doc = [:]
        for f in resetLists + resetMaps {
            var seen = Set<String>()
            var xs: [String] = []
            for src in [a, b] {
                for x in arr(src?[f]) {
                    if x == .null { continue }
                    let k = jsString(x)
                    if seen.contains(k) { continue }
                    seen.insert(k); xs.append(k)
                }
            }
            if !xs.isEmpty { out[f] = .array(capIds(xs).map { .string($0) }) }
        }
        return out
    }
    /// The names of every entry the given copies hold — what a reset wipes.
    public static func resetIdsOf(_ copies: [Doc?]) -> Doc {
        var out: Doc = [:]
        for s in copies {
            guard let s else { continue }
            var one: Doc = [:]
            for f in resetLists {
                one[f] = .array(arr(s[f]).filter { $0 != .null }.map { .string(resetKey(f, $0)) })
            }
            for f in resetMaps {
                one[f] = .array(obj(s[f]).keys.sorted().map { .string($0) })
            }
            out = mergeResetIds(out, one)
        }
        return out
    }
    /// What a copy that has not seen a reset still contributes after it: with `ids`, everything
    /// but the wiped entries; without, only entries made after `at`. Recomputes kept loads and
    /// drops the copy's own settings stamps so the reset copy's defaults win.
    public static func sinceReset(_ s: Doc, at: Double, ids: Doc?) -> Doc {
        var out = s
        if let ids {
            for f in resetLists {
                let gone = Set(arr(ids[f]).map(jsString))
                if let list = s[f]?.array {
                    out[f] = .array(list.filter { x in x == .null || !gone.contains(resetKey(f, x)) })
                }
            }
            for f in resetMaps {
                let gone = Set(arr(ids[f]).map(jsString))
                if isMap(s[f]) {
                    var m = obj(s[f])
                    for k in Array(m.keys) { if gone.contains(k) { m.removeValue(forKey: k) } }
                    out[f] = .object(m)
                }
            }
        } else {
            let after = { (v: JSONValue?) in num(v) > at }
            out["workouts"] = .array(arr(s["workouts"]).filter { $0 != .null && after(.number(workoutTime($0))) })
            for (f, key) in [("routines", "_ts"), ("customEx", "_ts"), ("bodyweight", "t"), ("measurements", "t")] {
                out[f] = .array(arr(s[f]).filter { $0 != .null && after(obj($0)[key]) })
            }
            for f in ["equipProfiles", "gymCards", "favEx"] { out[f] = .array([]) }
            for f in ["exNotes", "exAliases", "barWeights"] { out[f] = .object([:]) }
            for f in stampedMaps {
                var m: Doc = [:]
                for (k, v) in obj(s[f]) { if after(.number(stampOf(v))) { m[k] = v } }
                out[f] = .object(m)
            }
        }
        // The kept loads of the workouts that remain.
        var ex: Doc = [:]
        for w in arr(out["workouts"]) {
            for e in arr(obj(w)["entries"]) {
                let ed = obj(e)
                guard let id = str(ed["id"]) else { continue }
                let wt = bestWeightForEntry(ed)
                if wt > 0 && (ex[id] == nil || beatsWeight(id, wt, num(obj(ex[id])["w"]))) {
                    ex[id] = .object(["w": .number(wt), "d": obj(w)["d"] ?? .null])
                }
            }
        }
        out["exWeights"] = .object(ex)
        // Coach history is joined, not replaced: only lines from after the reset stay.
        if isMap(out["coach"]) {
            var coach = obj(out["coach"])
            for f in ["chat", "log", "snapshots"] {
                if let a = coach[f]?.array { coach[f] = .array(a.filter { num(obj($0)["at"]) > at }) }
            }
            out["coach"] = .object(coach)
        }
        out.removeValue(forKey: "edited")
        out.removeValue(forKey: "undone")
        out.removeValue(forKey: "unitSet")
        return out
    }
    /// `next` replacing `cur` wholesale never takes the reset stamp back.
    public static func keepReset(_ cur: Doc?, _ next: Doc) -> Doc {
        var out = next
        let rc = num(cur?["resetAt"]), rn = num(next["resetAt"])
        if rc > rn {
            out["resetAt"] = cur?["resetAt"]
            if cur?["resetIds"] != nil { out["resetIds"] = cur?["resetIds"] }
            else { out.removeValue(forKey: "resetIds") }
        } else if rc != 0 && rc == rn && (cur?["resetIds"] != nil || out["resetIds"] != nil) {
            out["resetIds"] = .object(mergeResetIds(obj(cur?["resetIds"]), obj(out["resetIds"])))
        }
        return out
    }

    // MARK: - Deletions (`deleted`)

    /// An entry's name in the `deleted` record, by field.
    private static func delKey(_ field: String, _ x: JSONValue?) -> String {
        switch field {
        case "workouts": return workoutKey(x)
        case "bodyweight", "measurements": return jsString(obj(x)["d"])
        case "favEx": return jsString(x)
        default: return idKey(x) ?? "undefined"
        }
    }
    /// When an entry was last edited, to hold against a removal. Entries with no time of their
    /// own (favourites, and unstamped cards/profiles) count as older than any removal.
    private static func delTime(_ field: String, _ x: JSONValue?) -> Double {
        let d = obj(x)
        switch field {
        case "workouts": return workoutTime(x)
        case "routines", "customEx", "gymCards", "equipProfiles": return num(d["_ts"])
        case "bodyweight", "measurements": return num(d["t"])
        default: return 0
        }
    }
    private static func capStamps(_ m: Doc) -> Doc {
        if m.count <= deletedMax { return m }
        let ks = m.keys.sorted { abs(num(m[$0])) < abs(num(m[$1])) }
        var out = m
        for k in ks.prefix(max(0, m.count - deletedMax)) { out.removeValue(forKey: k) }
        return out
    }
    /// Record in `next.deleted` every entry `prev` had and `next` no longer has, at `now`, and
    /// mark as added back (`-now`) any entry `next` brought in again whose removal was on record.
    public static func stampDeletions(_ prev: Doc?, _ next: Doc, now: Double) -> Doc {
        var out = next
        var del = obj(out["deleted"])
        var touched = false
        for f in delLists {
            let before = arr(prev?[f]), after = arr(next[f])
            let have = Set(after.filter { $0 != .null }.map { delKey(f, $0) })
            var m = obj(del[f])
            var changed = false
            for x in before {
                if x == .null { continue }
                let k = delKey(f, x)
                if !have.contains(k) { m[k] = .number(max(now, delTime(f, x) + 1)); changed = true }
            }
            let had = Set(before.filter { $0 != .null }.map { delKey(f, $0) })
            for k in have {
                if had.contains(k) { continue }
                if let mv = m[k] { if num(mv) > 0 { m[k] = .number(-now); changed = true } }
                else if f == "favEx" { m[k] = .number(-now); changed = true }
            }
            if changed { del[f] = .object(capStamps(m)); touched = true }
        }
        if touched { out["deleted"] = .object(del) }
        return out
    }
    /// Whether removal record `v` replaces `cur`: the later stamp, and on a tie the add-back.
    private static func laterDel(_ v: JSONValue?, _ cur: JSONValue?) -> Bool {
        let x = num(v), y = num(cur)
        return abs(x) > abs(y) || (abs(x) == abs(y) && x < y)
    }
    /// Both copies' records of removals: per entry, the later stamp. nil when empty.
    public static func mergeDeletions(_ a: Doc?, _ b: Doc?) -> Doc? {
        var out: Doc = [:]
        for f in delLists {
            let x = obj(a?[f]), y = obj(b?[f])
            var m = x
            for (k, v) in y { if m[k] == nil || laterDel(v, m[k]) { m[k] = v } }
            if !m.isEmpty { out[f] = .object(capStamps(m)) }
        }
        return out.isEmpty ? nil : out
    }
    /// `s` without the entries `deleted` says were removed after they were last edited. Returns
    /// the removed workouts too (their kept loads need a second look).
    public static func applyDeletions(_ s: Doc, _ deleted: Doc?) -> (Doc, [Doc]) {
        var out = s
        var gone: [Doc] = []
        guard let deleted else { return (out, gone) }
        for f in delLists {
            let m = obj(deleted[f])
            guard !m.isEmpty, let list = s[f]?.array else { continue }
            var kept: [JSONValue] = []
            for x in list {
                if x == .null { kept.append(x); continue }
                let at = num(m[delKey(f, x)])
                let drop = at > 0 && at >= delTime(f, x)
                if drop {
                    if f == "workouts" { gone.append(obj(x)) }
                } else { kept.append(x) }
            }
            out[f] = .array(kept)
        }
        return (out, gone)
    }

    // MARK: - Edit stamps (`edited`)

    /// Whether two lists hold the routines both have in a different order.
    public static func orderMoved(_ a: [JSONValue], _ b: [JSONValue]) -> Bool {
        let ia = a.compactMap { idKey($0) }, ib = b.compactMap { idKey($0) }
        let inA = Set(ia), inB = Set(ib)
        return ia.filter { inB.contains($0) } != ib.filter { inA.contains($0) }
    }
    /// Stamp in `next.edited` every field (and plan day, note, bar weight) that differs from
    /// `prev`, at `now`. Drops per-key stamps for keys neither copy holds after 180 days.
    public static func stampEdits(_ prev: Doc?, _ next: Doc, now: Double) -> Doc {
        var out = next
        var ed = obj(out["edited"])
        var touched = false
        let allKeys = Set((prev ?? [:]).keys).union(next.keys)
        for k in allKeys {
            if ownMerge.contains(k) { continue }
            let p = prev?[k], n = next[k]
            if perKey.contains(k) {
                let pm = obj(p), nm = obj(n)
                if sameJSON(p, n) { continue }
                for sub in Set(pm.keys).union(nm.keys) {
                    if (pm[sub] != nil) != (nm[sub] != nil) || !sameJSON(pm[sub], nm[sub]) {
                        ed["\(k).\(sub)"] = .number(now); touched = true
                    }
                }
            } else if !sameJSON(p, n) { ed[k] = .number(now); touched = true }
        }
        if let prev, !sameJSON(prev["routines"], next["routines"]), orderMoved(arr(prev["routines"]), arr(next["routines"])) {
            ed[orderKey] = .number(now); touched = true
        }
        // An own accent colour is one choice made in two fields.
        if touched && str(next["accent"]) == "custom" &&
            ((ed["accent"] != nil && num(ed["accent"]) == now) || (ed["accentCustom"] != nil && num(ed["accentCustom"]) == now)) {
            ed["accent"] = .number(now); ed["accentCustom"] = .number(now)
        }
        if touched {
            for (k, at) in ed {
                guard let dot = k.firstIndex(of: "."), now - num(at) >= editKeepMs else { continue }
                let f = String(k[..<dot]), sub = String(k[k.index(after: dot)...])
                if isMap(next[f]), obj(next[f])[sub] == nil { ed.removeValue(forKey: k) }
            }
            out["edited"] = .object(ed)
        }
        if out["undone"] != nil {
            if let u = settleMarks(out["undone"], ed, now) { out["undone"] = .object(u) }
            else { out.removeValue(forKey: "undone") }
        }
        return out
    }
    /// Both copies' edit stamps: per key, the later one. `a` wins a tie. nil when empty.
    public static func mergeEdits(_ a: Doc?, _ b: Doc?) -> Doc? {
        var out = a ?? [:]
        for (k, v) in (b ?? [:]) { if !(num(out[k]) >= num(v)) { out[k] = v } }
        return out.isEmpty ? nil : out
    }
    /// Into `out` (built from `n`, the newer copy), every stamped field/plan day from the copy
    /// that changed it last, removal included. Returns the stamps an Undo bumped forward.
    private static func applyEdits(_ out: inout Doc, _ n: Doc, _ o: Doc) -> Doc {
        let en = obj(n["edited"]), eo = obj(o["edited"])
        var bumps: Doc = [:]
        for k in Set(en.keys).union(eo.keys) {
            let tn = num(en[k]), to = num(eo[k])
            let un = undoOf(n["undone"], k, tn), uo = undoOf(o["undone"], k, to)
            if tn == to && (un == nil) == (uo == nil) { continue }
            let (side, at) = undoPick(tn, un, to, uo)
            if at > max(tn, to) { bumps[k] = .number(at) }
            let src = side == "y" ? o : n
            if let dot = k.firstIndex(of: ".") {
                let f = String(k[..<dot]), sub = String(k[k.index(after: dot)...])
                guard perKey.contains(f) else { continue }
                let from = obj(src[f])
                var into = obj(out[f])
                if let v = from[sub] { into[sub] = v } else { into.removeValue(forKey: sub) }
                out[f] = .object(into)
            } else {
                if ownMerge.contains(k) || perKey.contains(k) { continue }
                if let v = src[k] { out[k] = v } else { out.removeValue(forKey: k) }
            }
        }
        return bumps
    }

    // MARK: - Accent sanitising

    private static func cleanHex(_ v: JSONValue?) -> String? {
        guard let s = str(v)?.trimmingCharacters(in: .whitespaces) else { return nil }
        guard s.count == 7, s.hasPrefix("#"), s.dropFirst().allSatisfy({ $0.isHexDigit }) else { return nil }
        return s.lowercased()
    }
    /// The accent fields end up in CSS: whatever either copy brought, only clean values go on.
    private static func sanitizeAccent(_ s: inout Doc) {
        if s["accentCustom"] != nil {
            if let hex = cleanHex(s["accentCustom"]) { s["accentCustom"] = .string(hex) }
            else { s.removeValue(forKey: "accentCustom") }
        }
        if let accent = s["accent"] {
            let ok = str(accent).map { k in
                k.count >= 1 && k.count <= 24 && (k.first?.isLowercase == true)
                    && k.allSatisfy { $0.isLowercase || $0.isNumber || $0 == "-" }
            } ?? false
            if !ok { s["accent"] = .string("lime") }
        }
    }

    // MARK: - The full merge

    /// Merge two copies of the account state. `prefer` ("a"/"b") names the side whose settings,
    /// plan, unit and reset stamp win regardless of `_ts` (used on sign-in).
    public static func mergeStates(_ a0: Doc?, _ b0: Doc?, prefer: String? = nil) -> Doc? {
        guard let a0 else { return b0.map(clone) }
        guard let b0 else { return clone(a0) }
        var a = a0, b = b0
        let hasPrefer = prefer == "a" || prefer == "b"
        // newerOf returns b only when b._ts > a._ts; on a tie a wins (first argument).
        var side = hasPrefer ? prefer! : (num(b["_ts"]) > num(a["_ts"]) ? "b" : "a")
        let ra = num(a["resetAt"]), rb = num(b["resetAt"])
        if !hasPrefer {
            if ra > rb { b = sinceReset(b, at: ra, ids: a["resetIds"].map { obj($0) }); side = "a" }
            else if rb > ra { a = sinceReset(a, at: rb, ids: b["resetIds"].map { obj($0) }); side = "b" }
        }
        let resetAt: Double = hasPrefer ? (prefer == "a" ? ra : rb) : max(ra, rb)
        var resetIds: Doc? = nil
        if hasPrefer {
            let chosen = prefer == "a" ? a0 : b0
            if chosen["resetIds"] != nil { resetIds = obj(chosen["resetIds"]) }
        } else if ra == rb {
            if a0["resetIds"] != nil || b0["resetIds"] != nil { resetIds = mergeResetIds(obj(a0["resetIds"]), obj(b0["resetIds"])) }
        } else {
            let chosen = ra > rb ? a0 : b0
            if chosen["resetIds"] != nil { resetIds = obj(chosen["resetIds"]) }
        }
        // One unit before anything is compared.
        var lead: Doc? = nil
        var leadIsA = false
        if unitOf(a) != unitOf(b) {
            let sameUnitStamp = unitStamp(a) == unitStamp(b)
            leadIsA = (hasPrefer || sameUnitStamp) ? (side == "a") : (unitStamp(a) > unitStamp(b))
            lead = leadIsA ? a : b
            if leadIsA { b = inUnitOf(b, a) ?? b }
            else { a = inUnitOf(a, b) ?? a }
        }
        let n = side == "a" ? a : b
        let o = side == "a" ? b : a
        var out = n
        let unitBy = lead ?? (unitStamp(a) >= unitStamp(b) ? a : b)
        if unitBy["unitSet"] != nil { out["unitSet"] = unitBy["unitSet"] }

        // Workouts: union by id/day-start, with the version edited last kept field by field.
        var workouts = unionById(arr(n["workouts"]), arr(o["workouts"]), byWorkoutKey: true)
        // Per exercise, the exWeights docs of the copies whose workout edit was kept. A serialised
        // string is the set key so distinct docs stay distinct; the id is the first element.
        var editedBy: [String: [Doc]] = [:]
        if !hasPrefer {
            let mine = Set(arr(n["workouts"]).map(workoutKey))
            var other: [String: Doc] = [:]
            for w in arr(o["workouts"]) { other[workoutKey(w)] = obj(w) }
            workouts = workouts.map { w in
                let k = workoutKey(w)
                guard mine.contains(k), let alt = other[k] else { return w }
                let kept = mergeEntry(obj(w), alt)
                let lastTs = num(alt["_ts"]) > num(obj(w)["_ts"])
                let last = lastTs ? alt : obj(w), first = lastTs ? obj(w) : alt
                let byLast: Doc? = lastTs ? o : n, byFirst: Doc? = lastTs ? n : o
                if num(last["_ts"]) != num(first["_ts"]) && !sameJSON(last["entries"], first["entries"]) {
                    let by = sameJSON(kept["entries"], first["entries"]) ? byFirst : byLast
                    let src = obj(by?["exWeights"])
                    for e in arr(kept["entries"]) + arr(obj(w)["entries"]) + arr(alt["entries"]) {
                        guard let eid = str(obj(e)["id"]) else { continue }
                        if editedBy[eid] == nil { editedBy[eid] = [] }
                        let text = jsonText(.object(src))
                        if !editedBy[eid]!.contains(where: { jsonText(.object($0)) == text }) { editedBy[eid]!.append(src) }
                    }
                }
                return .object(kept)
            }
        }
        // Of a workout both copies have, the kept version gains the other copy's media extras.
        var nBy: [String: Doc] = [:], oBy: [String: Doc] = [:]
        for w in arr(n["workouts"]) { nBy[workoutKey(w)] = obj(w) }
        for w in arr(o["workouts"]) { oBy[workoutKey(w)] = obj(w) }
        for i in workouts.indices {
            let k = workoutKey(workouts[i])
            if nBy[k] != nil && oBy[k] != nil {
                var w = obj(workouts[i])
                mergeWorkoutMedia(&w, nBy[k].map { JSONValue.object($0) })
                mergeWorkoutMedia(&w, oBy[k].map { JSONValue.object($0) })
                workouts[i] = .object(w)
            }
        }
        out["workouts"] = .array(workouts.sorted(by: byDayStart))

        // Routines, custom exercises, equipment profiles, gym cards.
        for f in ["routines", "customEx", "equipProfiles", "gymCards"] {
            if !arr(n[f]).isEmpty || !arr(o[f]).isEmpty {
                out[f] = .array(f == "routines"
                    ? unionByNeighbours(arr(n[f]), arr(o[f]))
                    : unionById(arr(n[f]), arr(o[f])))
            }
        }
        // The routines in the order chosen last (`edited.routineOrder`).
        if !hasPrefer, out["routines"] != nil, num(obj(o["edited"])[orderKey]) > num(obj(n["edited"])[orderKey]) {
            var mine: [String: Doc] = [:]
            for r in arr(n["routines"]) { if let id = idKey(r) { mine[id] = obj(r) } }
            let merged = unionByNeighbours(arr(o["routines"]), arr(n["routines"])).map { r -> JSONValue in
                if let id = idKey(r), let mineR = mine[id] { return .object(mineR) }
                return r
            }
            out["routines"] = .array(merged)
        }
        // A routine/custom exercise/card/profile edited on both sides keeps both edits.
        if !hasPrefer {
            for f in ["routines", "customEx", "equipProfiles", "gymCards"] {
                guard let list = out[f]?.array else { continue }
                var other: [String: Doc] = [:]
                for x in arr(o[f]) { if let id = idKey(x) { other[id] = obj(x) } }
                out[f] = .array(list.map { x in
                    guard let id = idKey(x), let alt = other[id] else { return x }
                    return .object(mergeEntry(obj(x), alt))
                })
            }
        }
        out["bodyweight"] = .array(mergeBodyweight(arr(n["bodyweight"]), arr(o["bodyweight"])))
        if !arr(n["measurements"]).isEmpty || !arr(o["measurements"]).isEmpty {
            out["measurements"] = .array(mergeBodyweight(arr(n["measurements"]), arr(o["measurements"])))
        }
        if !arr(n["favEx"]).isEmpty || !arr(o["favEx"]).isEmpty {
            var seen = Set<String>()
            var fav: [JSONValue] = []
            for x in arr(n["favEx"]) + arr(o["favEx"]) {
                // JS `new Set` uses reference identity for objects: two equal literals are still
                // two entries. Scalars dedup by value AND type (1 and "1" are different keys).
                switch x {
                case .object, .array: fav.append(x); continue
                default: break
                }
                let k: String
                switch x {
                case .string(let v): k = "s:" + v
                case .number(let v): k = "n:" + jsString(.number(v))
                case .bool(let v): k = "b:" + (v ? "1" : "0")
                case .null: k = "z"
                default: k = "o:" + jsString(x)
                }
                if seen.contains(k) { continue }
                seen.insert(k); fav.append(x)
            }
            out["favEx"] = .array(fav)
        }

        // Removals. With `prefer`, only the preferred side's removals count.
        let deleted: Doc? = hasPrefer
            ? mergeDeletions(obj(prefer == "a" ? a["deleted"] : b["deleted"]), nil)
            : mergeDeletions(obj(a["deleted"]), obj(b["deleted"]))
        let (afterDel, goneWorkouts) = applyDeletions(out, deleted)
        out = afterDel
        for w in goneWorkouts {
            let k = workoutKey(.object(w))
            var sources: [Doc] = []
            for s in [n, o] {
                if num(obj(obj(s["deleted"])["workouts"])[k]) > 0, let ew = s["exWeights"] { sources.append(obj(ew)) }
            }
            for e in arr(w["entries"]) {
                guard let eid = str(obj(e)["id"]) else { continue }
                if editedBy[eid] == nil { editedBy[eid] = [] }
                for src in sources {
                    let text = jsonText(.object(src))
                    if !editedBy[eid]!.contains(where: { jsonText(.object($0)) == text }) { editedBy[eid]!.append(src) }
                }
            }
        }
        var exWeights = mergeExWeights(obj(n["exWeights"]), obj(o["exWeights"]))
        for (id, sources) in editedBy {
            let kept = correctedExWeight(id, workouts: arr(out["workouts"]), sources: sources.map { $0 as Doc? })
            if let kept { exWeights[id] = .object(kept) }
            else { exWeights.removeValue(forKey: id) }
        }
        out["exWeights"] = .object(exWeights)

        // Key unions for per-exercise config.
        for f in ["exNotes", "barWeights", "exAliases"] {
            if n[f] != nil || o[f] != nil {
                var m = obj(o[f])
                for (k, v) in obj(n[f]) { m[k] = v }
                out[f] = .object(m)
            }
        }
        // Stamped settings maps: per key the entry set last.
        for f in stampedMaps {
            if n[f] != nil || o[f] != nil {
                out[f] = .object(mergeStampedMap(obj(n[f]), obj(o[f]), prefer: hasPrefer))
            }
        }
        // Each stamped setting and plan day from the copy that changed it last.
        if !hasPrefer {
            let bumps = applyEdits(&out, n, o)
            var edited = mergeEdits(obj(n["edited"]), obj(o["edited"])) ?? [:]
            for (k, v) in bumps { edited[k] = v }
            if !edited.isEmpty { out["edited"] = .object(edited) }
            else { out.removeValue(forKey: "edited") }
            var undone: Doc = [:]
            for k in Set(obj(n["undone"]).keys).union(obj(o["undone"]).keys) {
                let at = num(edited[k])
                if let m = undoOf(n["undone"], k, at) ?? undoOf(o["undone"], k, at), bumps[k] == nil {
                    undone[k] = .array(m)
                }
            }
            if !undone.isEmpty { out["undone"] = .object(undone) }
            else { out.removeValue(forKey: "undone") }
            // The Coach's conversation from both copies, whichever changed `coach` last.
            if isMap(out["coach"]) {
                let other = sameJSON(out["coach"], n["coach"]) ? o["coach"] : n["coach"]
                if isMap(other) { out["coach"] = mergeCoach(out["coach"], other) }
            }
        }
        if let deleted { out["deleted"] = .object(deleted) }
        else { out.removeValue(forKey: "deleted") }
        out["_ts"] = .number(max(num(a["_ts"]), num(b["_ts"])))
        if resetAt != 0 { out["resetAt"] = .number(resetAt) }
        else { out.removeValue(forKey: "resetAt") }
        if let resetIds { out["resetIds"] = .object(resetIds) }
        else { out.removeValue(forKey: "resetIds") }
        for k in ["_rev", "_wid", "_wids", "_unstamped", "_prior"] { out.removeValue(forKey: k) }
        sanitizeAccent(&out)
        return out
    }

    // MARK: - Restored backups

    /// Stamp `next`, a restored backup, as a deliberate add-back of every entry whose removal is
    /// on record, and of its settings, plan days and plans. `others` are the copies it replaces.
    public static func stampRestore(_ next: Doc, others: [Doc?] = [], now: Double) -> Doc {
        var out = next
        var del = mergeDeletions(obj(out["deleted"]), nil) ?? [:]
        for o in others { del = mergeDeletions(del, obj(o?["deleted"])) ?? [:] }
        for f in delLists {
            var m = obj(del[f])
            for x in arr(out[f]) {
                if x == .null { continue }
                let k = delKey(f, x)
                if num(m[k]) > 0 { m[k] = .number(-now) }
            }
            if !m.isEmpty { del[f] = .object(m) }
        }
        if !del.isEmpty { out["deleted"] = .object(del) }
        else { out.removeValue(forKey: "deleted") }
        var ed = obj(out["edited"])
        for k in out.keys { if !ownMerge.contains(k) && !perKey.contains(k) { ed[k] = .number(now) } }
        for f in perKey {
            for s in [out] + others.compactMap({ $0 }) {
                for sub in obj(s[f]).keys { ed["\(f).\(sub)"] = .number(now) }
            }
        }
        ed[orderKey] = .number(now)
        out["edited"] = .object(ed)
        for f in ["routines", "customEx"] {
            guard let list = out[f]?.array else { continue }
            out[f] = .array(list.map { x in var d = obj(x); d["_ts"] = .number(now); return .object(d) })
        }
        return out
    }
    /// A backup that replaces the profile: every entry `others` held that the backup lacks is
    /// recorded as removed, and every field of an entry the backup holds in another version is
    /// stamped at `now`.
    public static func stampReplace(_ next: Doc, others: [Doc?] = [], now: Double) -> Doc {
        var out = next
        var known: [String: [JSONValue]] = [:]
        for f in delLists { known[f] = others.flatMap { arr($0?[f]) }.filter { $0 != .null } }
        var knownDoc: Doc = [:]
        for (f, list) in known { knownDoc[f] = .array(list) }
        out = stampDeletions(knownDoc, out, now: now)
        for f in ["workouts", "routines", "customEx", "equipProfiles", "gymCards"] {
            var versions: [String: [Doc]] = [:]
            for o in others {
                for x in arr(o?[f]) {
                    if isMap(x), let id = idKey(x) { versions[id, default: []].append(obj(x)) }
                }
            }
            guard let list = out[f]?.array else { continue }
            out[f] = .array(list.map { x -> JSONValue in
                var row = obj(x)
                guard let id = idKey(x), let oldVersions = versions[id] else { return x }
                var fields = obj(row["_f"])
                var moved = false
                for old in oldVersions {
                    for k in Set(old.keys).union(row.keys) {
                        if entryMeta.contains(k) { continue }
                        if (old[k] != nil) != (row[k] != nil) || !sameJSON(old[k], row[k]) {
                            fields[k] = .number(now); moved = true
                        }
                    }
                }
                if !moved { return x }
                row["_f"] = .object(fields)
                row.removeValue(forKey: "_u")
                row["_ts"] = .number(max(num(row["_ts"]), now))
                return .object(row)
            })
        }
        for f in stampedMaps {
            guard isMap(out[f]) else { continue }
            var m = obj(out[f])
            for (k, v) in m {
                guard isMap(v) else { continue }
                var entry = obj(v)
                let differs = others.contains { o in
                    guard let otherV = obj(o?[f])[k], isMap(otherV) else { return false }
                    var ov = obj(otherV); ov["_ts"] = .number(0)
                    var nv = entry; nv["_ts"] = .number(0)
                    return !sameJSON(.object(ov), .object(nv))
                }
                if differs { entry["_ts"] = .number(max(stampOf(v), now)); m[k] = .object(entry) }
            }
            out[f] = .object(m)
        }
        return out
    }

    // MARK: - One causal time per change

    /// The latest stamp a copy carries: its `_ts`, every setting, removal and entry stamp.
    public static func highestStamp(_ s: Doc?) -> Double {
        guard let s else { return 0 }
        var m = 0.0
        func see(_ v: JSONValue?) { let n = abs(num(v)); if n > m { m = n } }
        see(s["_ts"]); see(obj(s["unitSet"])["at"]); see(s["resetAt"])
        for v in obj(s["edited"]).values { see(v) }
        for f in obj(s["deleted"]).values { for v in obj(f).values { see(v) } }
        for f in ["workouts", "routines", "customEx", "equipProfiles", "gymCards"] {
            for x in arr(s[f]) {
                if !isMap(x) { continue }
                see(obj(x)["_ts"])
                for v in obj(obj(x)["_f"]).values { see(v) }
            }
        }
        for f in stampedMaps { for v in obj(s[f]).values { see(.number(stampOf(v))) } }
        for f in ["bodyweight", "measurements"] { for e in arr(s[f]) { if isMap(e) { see(obj(e)["t"]) } } }
        return m
    }
    private static func sameEntry(_ a: JSONValue?, _ b: JSONValue?) -> Bool {
        var aa = obj(a), bb = obj(b)
        for k in ["_ts", "_f", "_u"] { aa[k] = .number(0); bb[k] = .number(0) }
        return sameJSON(.object(aa), .object(bb))
    }
    private static func stampEntryList(_ prev: [JSONValue], _ next: [JSONValue], now: Double, putBack: (Doc) -> Bool = { _ in false }) -> [JSONValue] {
        var before: [String: Doc] = [:]
        for r in prev { if let id = idKey(r) { before[id] = obj(r) } }
        return next.map { x -> JSONValue in
            guard let id = idKey(x) else { return x }
            let old = before[id]
            if old == nil && putBack(obj(x)) { return x }
            if old == nil || !sameEntry(.object(old!), x) { return .object(stampEntry(old, obj(x), now: now)) }
            return x
        }
    }
    /// Stamp everything the change from `prev` to `next` touched, at one time after every stamp
    /// `prev` carries (and `wall`). `next` is stamped in place; returns the time used.
    public static func stampChange(_ prev: Doc?, _ next: inout Doc, wall: Double) -> Double {
        let now = max(wall, highestStamp(prev) + 1)
        var out = next
        // Workouts a screen re-stamped.
        var beforeW: [String: Doc] = [:]
        for w in arr(prev?["workouts"]) { if let id = idKey(w) { beforeW[id] = obj(w) } }
        if let list = out["workouts"]?.array {
            out["workouts"] = .array(list.map { w -> JSONValue in
                var row = obj(w)
                guard let id = idKey(w), row["_ts"] != nil, let old = beforeW[id] else { return w }
                if num(row["_ts"]) != num(old["_ts"]) { row = stampEntry(old, row, now: now) }
                return .object(row)
            })
        }
        // Settings maps whose entries carry their own stamp.
        for f in stampedMaps {
            guard isMap(out[f]) else { continue }
            var m = obj(out[f])
            for (k, v) in m {
                guard isMap(v), obj(v)["_ts"] != nil else { continue }
                if stampOf(v) != stampOf(obj(prev?[f])[k]) { var e = obj(v); e["_ts"] = .number(now); m[k] = .object(e) }
            }
            out[f] = .object(m)
        }
        // A weigh-in logged or corrected takes the change's time.
        for f in ["bodyweight", "measurements"] {
            var before: [String: Doc] = [:]
            for e in arr(prev?[f]) { if let d = str(obj(e)["d"]) { before[d] = obj(e) } }
            guard let list = out[f]?.array else { continue }
            out[f] = .array(list.map { e -> JSONValue in
                var row = obj(e)
                guard let d = str(row["d"]), row["t"] != nil else { return e }
                let old = before[d]
                if old == nil || num(old?["t"]) != num(row["t"]) { row["t"] = .number(max(num(row["t"]), now)) }
                return .object(row)
            })
        }
        // Routines put back by an Undo keep the edit time they had.
        let gone = obj(obj(prev?["deleted"])["routines"])
        let putBack = { (r: Doc) -> Bool in
            guard let id = str(r["id"]) else { return false }
            return num(gone[id]) > 0 && (!(num(r["_ts"]) > 0) || num(r["_ts"]) < num(gone[id]))
                && !arr(prev?["routines"]).contains(where: { str(obj($0)["id"]) == id })
        }
        for f in ["routines", "customEx", "equipProfiles", "gymCards"] {
            guard let list = out[f]?.array else { continue }
            out[f] = .array(stampEntryList(arr(prev?[f]), list, now: now, putBack: f == "routines" ? putBack : { _ in false }))
        }
        out = stampDeletions(prev, out, now: now)
        out = stampEdits(prev, out, now: now)
        next = out
        return now
    }

    /// Stamps `_ts` on every routine of `next` that is new or differs from its version in `prev`.
    public static func stampRoutines(_ prev: [JSONValue], _ next: [JSONValue], now: Double, putBack: (Doc) -> Bool = { _ in false }) -> [JSONValue] {
        stampEntryList(prev, next, now: now, putBack: putBack)
    }
    /// stampRoutines for custom exercises (and any list of entries with ids).
    public static func stampCustomEx(_ prev: [JSONValue], _ next: [JSONValue], now: Double) -> [JSONValue] {
        stampEntryList(prev, next, now: now)
    }
    public static func stampEntries(_ prev: [JSONValue], _ next: [JSONValue], now: Double) -> [JSONValue] {
        stampCustomEx(prev, next, now: now)
    }
}
