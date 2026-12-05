import Foundation

/// Pure port of the upstream finish-workout boundary: best weight, PR-record rows, notes.
/// Mirrors frontend/src/lib/history.js (bestWeightForEntry, cleanupSg, mode/phase readers),
/// workout-model.js (isSideSet, hasCompletedWork) and finish-workout.js (finishedRow,
/// rowLengthMs, sessionEnd, buildCompletedWorkout). Never mutates its input.
public enum WorkoutHistory {

    // MARK: - JSON helpers

    /// JS `Number(v)`: 0 for null/false/empty string, nil for NaN/undefined-like values.
    private static func jsNumber(_ value: JSONValue?) -> Double? {
        guard let value else { return nil }
        switch value {
        case .number(let n): return n.isFinite ? n : nil
        case .null: return 0
        case .bool(let b): return b ? 1 : 0
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return 0 }
            guard let d = Double(t), d.isFinite else { return nil }
            return d
        case .object, .array: return nil
        }
    }

    /// JS truthiness (Boolean(v)) for the shapes the upstream helpers branch on.
    private static func truthy(_ value: JSONValue?) -> Bool {
        guard let value else { return false }
        switch value {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .string(let s): return !s.isEmpty
        case .object, .array: return true
        }
    }

    /// `v == null`: absent (undefined) or JSON null.
    private static func isNullOrAbsent(_ object: [String: JSONValue], _ key: String) -> Bool {
        guard let value = object[key] else { return true }
        return value == .null
    }

    private static func trimmedLower(_ value: JSONValue?) -> String {
        guard case .string(let s)? = value else { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func trimmed(_ value: JSONValue?) -> String {
        guard case .string(let s)? = value else { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - workout-model.js

    /// `isSideSet`: an object with truthy `sides.L` and `sides.R`.
    private static func isSideSet(_ set: [String: JSONValue]) -> Bool {
        guard let sides = set["sides"]?.object else { return false }
        return sides["L"]?.object != nil && sides["R"]?.object != nil
    }

    private static func sides(_ set: [String: JSONValue]) -> [String: JSONValue] {
        set["sides"]?.object ?? [:]
    }

    /// `phaseForSet` with the upstream default fallback of 'work'.
    private static func phase(_ set: [String: JSONValue]) -> String {
        let explicit: Bool = {
            guard let value = set["phase"] else { return false }
            if value == .null { return false }
            if case .string(let s) = value, s.isEmpty { return false }
            return true
        }()
        if explicit {
            let token = trimmedLower(set["phase"])
            if token == "warmup" || token == "warm-up" || token == "warm_up" { return "warmup" }
            return "work"
        }
        return set["warmup"]?.bool == true ? "warmup" : "work"
    }

    private static func isWarmup(_ set: [String: JSONValue]) -> Bool { phase(set) == "warmup" }

    /// `hasCompletedWork`: a per-side row counts one completed limb; a straight row needs `done`.
    private static func hasCompletedWork(_ set: [String: JSONValue]) -> Bool {
        if isSideSet(set) {
            let s = sides(set)
            return s["L"]?.object?["done"]?.bool == true || s["R"]?.object?["done"]?.bool == true
        }
        return set["done"]?.bool == true
    }

    // MARK: - workout-model.js mode readers (needed by bestWeightForEntry)

    private static let modes = ["reps", "time", "cardio"]

    private static func modeFromUnit(_ value: JSONValue?) -> String? {
        switch trimmedLower(value) {
        case "rep", "reps", "repetition", "repetitions": return "reps"
        case "sec", "secs", "second", "seconds": return "time"
        case "min", "mins", "minute", "minutes": return "cardio"
        default: return nil
        }
    }

    /// `explicitMode`: a valid `mode`, else a `unit` that maps to one.
    private static func explicitMode(_ source: [String: JSONValue]) -> String? {
        let token = trimmedLower(source["mode"])
        if modes.contains(token) { return token }
        return modeFromUnit(source["unit"])
    }

    private static func hasValue(_ source: [String: JSONValue], _ key: String) -> Bool {
        guard let value = source[key] else { return false }
        return value != .null
    }

    /// `inferredMode`: explicit, then AMRAP, then legacy result fields.
    private static func inferredMode(_ source: [String: JSONValue]) -> String? {
        if let mode = explicitMode(source) { return mode }
        if trimmedLower(source["mode"]) == "amrap" { return "reps" }
        if hasValue(source, "min") || hasValue(source, "speed") { return "cardio" }
        if hasValue(source, "sec") || hasValue(source, "seconds") || hasValue(source, "durationSec") { return "time" }
        if hasValue(source, "r") || hasValue(source, "reps") || hasValue(source, "actualReps") { return "reps" }
        return nil
    }

    /// `modeForSet(set, target)`: explicit row, parent target, then legacy fields.
    private static func modeForSet(_ set: [String: JSONValue], _ target: [String: JSONValue]) -> String {
        explicitMode(set) ?? inferredMode(target) ?? inferredMode(set) ?? "reps"
    }

    /// `objectOf(entry.target || entry)`.
    private static func targetOf(_ entry: [String: JSONValue]) -> [String: JSONValue] {
        guard let value = entry["target"] else { return entry }
        if value == .null { return entry }
        if case .bool(let b) = value, !b { return entry }
        if case .number(let n) = value, n == 0 { return entry }
        if case .string(let s) = value, s.isEmpty { return entry }
        return value.object ?? [:]
    }

    // MARK: - exercises.js isAssisted

    // The Swift core has no exercise catalogue. These are exactly the catalogue IDs for which
    // upstream isAssisted(id) is true (leverage machine + an "assist(ed)" name), from the
    // generated exercises-data.js. Custom exercises declared `assisted: true` in EXIDX cannot
    // be resolved here; their per-entry `assisted`/`target.assisted` flags are still honoured.
    private static let assistedIDs: Set<String> = [
        "0009", "0015", "0017", "0019", "0572", "1027", "1431", "1432", "2364", "2749"
    ]

    private static func assistName(_ name: String) -> Bool {
        name.range(of: #"\bassist(ed)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Catalogue-only assisted IDs, exposed so a repository that has custom exercises
    /// can combine the generated catalogue with its own `assisted` flags.
    public static func isAssistedCatalogueID(_ id: String) -> Bool {
        assistedIDs.contains(id)
    }

    /// `isAssisted` for a string id (or nil/undefined).
    private static func isAssisted(id: String?) -> Bool {
        guard let id, !id.isEmpty else { return false }
        return assistedIDs.contains(id)
    }

    /// `isAssisted` for an object: its own flag, its target's flag, EXIDX[id], else its eq/name.
    private static func isAssisted(object o: [String: JSONValue]) -> Bool {
        if let flag = o["assisted"]?.bool { return flag }
        if let flag = o["target"]?.object?["assisted"]?.bool { return flag }
        if let id = o["id"]?.string, !id.isEmpty { return assistedIDs.contains(id) }
        return o["eq"]?.string == "leverage machine" && assistName(o["n"]?.string ?? "")
    }

    /// `betterWeight`: less assistance is better, otherwise more weight is.
    private static func betterWeight(_ assisted: Bool, _ a: Double, _ b: Double) -> Double {
        assisted ? min(a, b) : max(a, b)
    }

    // MARK: - history.js bestWeightForEntry

    /// Historical best load for one entry. Mirrors upstream's numeric result: 0 means "nothing
    /// logged yet" (assistance machines fold the other way, side sets read only completed limbs).
    /// The optional mirrors the `topW = best || null` boundary; it is never nil here.
    public static func bestWeightForEntry(_ entry: [String: JSONValue]) -> Double? {
        let target = targetOf(entry)
        let allSets = (entry["sets"]?.array ?? []).compactMap(\.object)
        let workRows = allSets.filter { phase($0) == "work" }

        // Reps rows are authoritative for a mixed entry; otherwise every completed work row counts
        // (a weighted timed hold carries a load too). workRowsForMode + hasCompletedWork + warmup.
        let repsRows = allSets
            .filter { phase($0) == "work" && modeForSet($0, target) == "reps" }
            .filter { hasCompletedWork($0) && !isWarmup($0) }
        let completedRows = repsRows.isEmpty
            ? workRows.filter { hasCompletedWork($0) && !isWarmup($0) }
            : repsRows

        // Upstream calls isAssisted twice: once on {id: entry.id}/entry (zero-skip and topW),
        // and once on entry.id (folding direction via betterWeight). Keep both to stay faithful.
        let assisted: Bool
        if let id = entry["id"]?.string, !id.isEmpty {
            assisted = isAssisted(object: ["id": .string(id)])
        } else {
            assisted = isAssisted(object: entry)
        }
        let foldAssisted = isAssisted(id: entry["id"]?.string)

        var best = 0.0
        var hasUsableWeight = false
        for set in completedRows {
            let completedSets: [[String: JSONValue]]
            if isSideSet(set) {
                let s = sides(set)
                completedSets = [s["L"]?.object, s["R"]?.object]
                    .compactMap { $0 }
                    .filter { $0["done"]?.bool == true }
            } else {
                completedSets = [set]
            }
            for completed in completedSets {
                guard let weight = jsNumber(completed["w"]) else { continue }
                // A 0 on an assistance machine is an unlogged load, not the least help ever.
                if assisted && !(weight > 0) { continue }
                best = hasUsableWeight ? betterWeight(foldAssisted, best, weight) : weight
                hasUsableWeight = true
            }
        }
        if hasUsableWeight { return best }

        // Legacy topW fallback: only for all-reps, warmup-free records with a finite topW.
        let parentMode = modeForSet([:], target)
        let hasNonRepsWorkRow = workRows.contains { modeForSet($0, target) != "reps" }
        let hasWarmupRow = allSets.contains(where: isWarmup)
        if parentMode == "reps", !hasNonRepsWorkRow, !hasWarmupRow,
           let topWeight = jsNumber(entry["topW"]), topWeight.isFinite,
           (best <= 0 || (assisted ? (topWeight > 0 && topWeight < best) : topWeight > best)) {
            best = topWeight
        }
        return best
    }

    // MARK: - history.js cleanupSg / superset-meta.js syncSupersetMeta

    private static let sgNameMax = 40

    /// A truthy `sg` value, or nil (mirrors `e.sg && ...`).
    private static func truthySg(_ entry: [String: JSONValue]) -> JSONValue? {
        guard let sg = entry["sg"], truthy(sg) else { return nil }
        return sg
    }

    /// Clear `sg` on entries left with no adjacent same-group neighbour, then sync group meta.
    /// Upstream mutates in place; the caller owns the array, so finished-workout copies stay pure.
    public static func cleanupSg(_ entries: inout [[String: JSONValue]]) {
        for i in entries.indices {
            let sg = truthySg(entries[i])
            if sg == nil { continue }
            let prev = i > 0 ? truthySg(entries[i - 1]) : nil
            let next = i + 1 < entries.count ? truthySg(entries[i + 1]) : nil
            if !(prev == sg || next == sg) { entries[i].removeValue(forKey: "sg") }
        }
        syncSupersetMeta(&entries)
    }

    /// JS `String(v).trim()`: the upstream meta sync stringifies a truthy name of any type.
    private static func stringifiedTrim(_ value: JSONValue?) -> String {
        guard let value else { return "" }
        switch value {
        case .null: return ""
        case .bool(let b): return b ? "true" : "false"
        case .number(let n): return String(n)
        case .string(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case .object, .array: return "[object Object]"
        }
    }

    /// `syncSupersetMeta`: the first member's name/rest speak for the whole group.
    private static func syncSupersetMeta(_ entries: inout [[String: JSONValue]]) {
        struct Group { var key: JSONValue?; var name: String; var rest: Double }
        var groups: [Group] = []
        for i in entries.indices {
            let sg = truthySg(entries[i])
            if sg == nil {
                entries[i].removeValue(forKey: "sgName")
                entries[i].removeValue(forKey: "sgRest")
                continue
            }
            let idx: Int
            if let found = groups.firstIndex(where: { $0.key == sg }) { idx = found }
            else { groups.append(Group(key: sg, name: "", rest: 0)); idx = groups.count - 1 }
            if groups[idx].name.isEmpty, let raw = entries[i]["sgName"], truthy(raw) {
                let v = stringifiedTrim(raw)
                if !v.isEmpty { groups[idx].name = v }
            }
            if groups[idx].rest == 0, let rest = jsNumber(entries[i]["sgRest"]), rest > 0 {
                groups[idx].rest = rest
            }
        }
        for g in groups {
            let clean = String(g.name.prefix(sgNameMax))
            let sec = g.rest > 0 ? g.rest.rounded() : 0
            for i in entries.indices where truthySg(entries[i]) == g.key {
                if !clean.isEmpty { entries[i]["sgName"] = .string(clean) }
                else { entries[i].removeValue(forKey: "sgName") }
                if sec > 0 { entries[i]["sgRest"] = .number(sec) }
                else { entries[i].removeValue(forKey: "sgRest") }
            }
        }
    }

    // MARK: - finish-workout.js

    /// Persisted shape of one logged row: drop session-only bookkeeping, restore an unfinished
    /// planned hold's `sec` from `planSec`, keep everything else untouched.
    public static func finishedRow(_ set: [String: JSONValue]) -> [String: JSONValue] {
        var sideMarked = false
        if isSideSet(set) {
            let s = sides(set)
            sideMarked = !isNullOrAbsent(s["L"]?.object ?? [:], "weightOrigin")
                || !isNullOrAbsent(s["R"]?.object ?? [:], "weightOrigin")
        }
        // `restSec === undefined` is an absent key only; a null restSec still gets stripped.
        if isNullOrAbsent(set, "planSec"), isNullOrAbsent(set, "weightOrigin"),
           set["restSec"] == nil, !sideMarked { return set }

        var rest = set
        rest.removeValue(forKey: "planSec")
        rest.removeValue(forKey: "weightOrigin")
        rest.removeValue(forKey: "restSec")
        if sideMarked {
            var s = rest["sides"]?.object ?? [:]
            for key in ["L", "R"] {
                if var side = s[key]?.object {
                    side.removeValue(forKey: "weightOrigin")
                    s[key] = .object(side)
                }
            }
            rest["sides"] = .object(s)
        }
        // A finished row keeps what it logged; an unfinished planned hold goes back to its plan.
        if let planned = set["planSec"], planned != .null, !truthy(set["done"]) {
            rest["sec"] = planned
        }
        return rest
    }

    /// How long a ticked row itself took, in ms: minutes for cardio, seconds for a hold
    /// (both sides of a per-side hold), else zero.
    public static func rowLengthMs(_ set: [String: JSONValue]) -> Double {
        func n(_ value: JSONValue?) -> Double {
            guard let d = jsNumber(value), d > 0 else { return 0 }
            return d
        }
        if isSideSet(set) {
            let s = sides(set)
            return (n(s["L"]?.object?["sec"]) + n(s["R"]?.object?["sec"])) * 1000
        }
        return n(set["min"]) * 60_000 + n(set["sec"]) * 1000
    }

    /// End of the unbroken run of work: a Finish tap long after a gap uses the last tick's reach.
    /// The stable tiebreaker matches V8's stable sort on equal `at` values.
    public static func sessionEnd(_ active: [String: JSONValue], now: Double, gap: Double = 1_200_000) -> Double {
        let entries = (active["entries"]?.array ?? []).compactMap(\.object)
        let sets = entries.flatMap { ($0["sets"]?.array ?? []).compactMap(\.object) }
        let ticks: [(at: Double, len: Double, order: Int)] = sets.enumerated().compactMap { pair in
            let (order, set) = pair
            guard hasCompletedWork(set), let at = set["at"]?.number, at.isFinite else { return nil }
            return (at, rowLengthMs(set), order)
        }.sorted { l, r in l.at == r.at ? l.order < r.order : l.at < r.at }
        guard let first = ticks.first else { return now }
        var reach = first.at + first.len
        for tick in ticks.dropFirst() {
            if tick.at - tick.len - reach > gap { break }
            reach = max(reach, tick.at + tick.len)
        }
        return now - reach > gap ? reach : now
    }

    /// Build the saved workout from an active session. Unknown fields on each entry survive;
    /// the whitelisted fields are (re)written from the session data. Pure: `active` is never
    /// mutated; only the freshly built entry copies are tidied by cleanupSg.
    public static func buildCompletedWorkout(
        _ active: [String: JSONValue],
        end: Double,
        prs: [JSONValue] = [],
        muscleSnapshotFor: (([String: JSONValue]) -> [String: JSONValue]?)? = nil
    ) -> [String: JSONValue] {
        var built: [[String: JSONValue]] = []
        for entry in (active["entries"]?.array ?? []).compactMap(\.object) {
            // Start from the entry so unknown fields survive; clear every conditionally-written
            // key first so a stale/falsy value cannot leak into the saved record.
            var completed = entry
            for key in ["rid", "noProg", "planned", "sg", "note", "notePin", "muscleSnapshot"] {
                completed.removeValue(forKey: key)
            }
            completed["id"] = entry["id"] ?? .null
            completed["sets"] = .array((entry["sets"]?.array ?? []).compactMap(\.object).map { JSONValue.object(finishedRow($0)) })
            let best = bestWeightForEntry(entry) ?? 0
            completed["topW"] = best == 0 ? .null : .number(best)
            if let target = entry["target"], truthy(target) { completed["target"] = target }
            else { completed["target"] = .null }
            if let rid = entry["rid"], truthy(rid) { completed["rid"] = rid }
            if entry["noProg"] == .bool(true) { completed["noProg"] = .bool(true) }
            if let planned = entry["planned"], truthy(planned) { completed["planned"] = planned }
            if let sg = entry["sg"], truthy(sg) { completed["sg"] = sg }
            if let snapshot = muscleSnapshotFor?(entry), !snapshot.isEmpty {
                completed["muscleSnapshot"] = .object(snapshot)
            }
            let note = trimmed(entry["note"])
            if !note.isEmpty {
                completed["note"] = .string(note)
                if let pin = entry["notePin"], truthy(pin) { completed["notePin"] = .bool(true) }
            }
            let savedSets = completed["sets"]?.array ?? []
            if savedSets.contains(where: { $0.object.map(hasCompletedWork) == true }) { built.append(completed) }
        }
        cleanupSg(&built)

        let sessionNote = trimmed(active["note"])
        let routineIds: [JSONValue]
        if let value = active["routineIds"], value != .null {
            if case .array(let a) = value { routineIds = a } else { routineIds = [value] }
        } else if let rid = active["routineId"], truthy(rid) {
            routineIds = [rid]
        } else {
            routineIds = []
        }
        let allNoProg = !built.isEmpty && built.allSatisfy { $0["noProg"] == .bool(true) }

        var result: [String: JSONValue] = [
            "id": active["id"] ?? .null,
            "d": active["d"] ?? .null,
            "start": active["start"] ?? .null,
            "end": .number(end),
            "routineIds": .array(routineIds),
            "routineId": routineIds.first ?? .null,
            "name": active["name"] ?? .null,
            "bw": active["bw"] ?? .null,
            "entries": .array(built.map(JSONValue.object)),
            "prs": .array(prs)
        ]
        if allNoProg { result["excludeFromProgression"] = .bool(true) }
        if !sessionNote.isEmpty { result["note"] = .string(sessionNote) }
        return result
    }
}
