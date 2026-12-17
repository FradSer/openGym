// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

// Pure semantic conversion of Hevy API payloads into openGym workout JSON.
// Port of frontend/src/lib/import-hevy.js + hevy-id-map.js + import-csv.js.
// No disk, network or UI: every field is untrusted JSON read through JSONValue.
// A bad item is skipped and counted; nothing the app cannot render reaches the
// produced workout JSON. Exercise identity is Hevy's exercise_template_id
// (pinned table) or, for the CSV / name path, an exact lowercased English
// title. Localized titles never pick a catalogue entry at runtime. Ids derive
// from content (cyrb53), so the same import on two devices merges into one.

public enum HevyImport {
    // MARK: - Public contracts

    /// Hevy always sends kg. `lb` converts into the profile's display unit.
    public enum Unit: String, Sendable { case kg, lb }

    /// Toggleable parts. Counts describe the union of the enabled parts, not
    /// their sum: one exercise in a workout and a routine is one exercise.
    public struct Options: Sendable {
        public var unit: Unit
        public var workouts: Bool
        public var routines: Bool
        public var customExercises: [JSONValue]
        public init(unit: Unit = .kg, workouts: Bool = true, routines: Bool = true, customExercises: [JSONValue] = []) {
            self.unit = unit; self.workouts = workouts; self.routines = routines
            self.customExercises = customExercises
        }
    }

    /// The four Hevy list resources after hostile validation. `workout_events`
    /// (the incremental-sync endpoint) is folded into `workouts` when present.
    public struct Envelope: Sendable, Equatable {
        public let templates: [JSONValue]
        public let workouts: [JSONValue]
        public let routines: [JSONValue]
        public let bodyMeasurements: [JSONValue]
        public var templateCount: Int { templates.count }
    }

    /// Local calendar day plus milliseconds since local midnight (localWhen).
    public struct When: Sendable, Equatable {
        public let day: String
        public let ms: Double
    }

    /// A structured, read-only preview. Counts describe what conversion would
    /// add; they never claim the rows are already sessions.
    public struct Preview: Sendable, Equatable {
        public let templateCount: Int
        public let workoutItems: Int
        public let routineItems: Int
        public let bodyMeasurementItems: Int
        public let matched: Int
        public let created: Int
        public let from: String?
        public let to: String?
        public let converted: Bool
        public let fileUnit: String
    }

    public struct Counts: Sendable, Equatable {
        public var matched = 0, matchedSets = 0, created = 0, sets = 0
        public var skipped = 0, warmups = 0, rpeSets = 0, rirSets = 0
        public var droppedSets = 0, supersets = 0, rejected = 0
    }

    /// Explicit semantic conversion result. Every value is openGym-shaped JSON;
    /// the caller owns the merge. `rejected` counts unusable items.
    public struct SemanticConversion: Sendable, Equatable {
        public let workouts: [JSONValue]
        public let routines: [JSONValue]
        public let bodyweight: [JSONValue]
        public let customExercises: [JSONValue]
        public let matchedIds: [String]
        public let unmatchedNames: [String]
        public let counts: Counts
        public let converted: Bool
        public let fileUnit: String
        public var from: String? { workouts.first?.object?["d"]?.string }
        public var to: String? { workouts.last?.object?["d"]?.string }
    }

    public static let maxEnvelopeItems = 100_000
    public static let maxSets = 500
    public static let maxExercises = 500
    static let lbToKg = 0.45359237
    static let dayMs = 86_400_000.0

    /// Convenience envelope from four item lists, rejecting non-object items and
    /// an oversized total. Use when pages were already decoded individually.
    public static func envelope(templates: [JSONValue], workouts: [JSONValue], routines: [JSONValue], bodyMeasurements: [JSONValue]) throws -> Envelope {
        let parts = [templates, workouts, routines, bodyMeasurements]
        guard parts.reduce(0, { $0 + $1.count }) <= maxEnvelopeItems else {
            throw GymError.invalidInput(GymLocalization.string("Hevy 数据总量超过上限"))
        }
        for part in parts where part.contains(where: { $0.object == nil }) {
            throw GymError.invalidInput(GymLocalization.string("Hevy 列表含非对象条目"))
        }
        return Envelope(templates: templates, workouts: workouts, routines: routines, bodyMeasurements: bodyMeasurements)
    }

    // MARK: - Structured preview

    public static func preview(_ envelope: Envelope, options: Options = Options()) -> Preview {
        let w = options.workouts ? parseWorkouts(envelope.workouts, envelope.templates, options: options) : nil
        let r = options.routines ? parseRoutines(envelope.routines, envelope.templates, options: options) : nil
        var matched = Set<String>(), created = Set<String>()
        if let w {
            matched.formUnion(w.matchedIds)
            created.formUnion(w.customExercises.compactMap { $0.object?["id"]?.string })
        }
        if let r {
            matched.formUnion(r.matchedIds)
            created.formUnion(r.customExercises.compactMap { $0.object?["id"]?.string })
        }
        let dates = (w?.workouts ?? []).compactMap { $0.object?["d"]?.string }.sorted()
        return Preview(
            templateCount: envelope.templateCount,
            workoutItems: envelope.workouts.count,
            routineItems: envelope.routines.count,
            bodyMeasurementItems: envelope.bodyMeasurements.count,
            matched: matched.count, created: created.count,
            from: dates.first, to: dates.last,
            converted: options.unit == .lb, fileUnit: "kg")
    }

    // MARK: - Explicit semantic conversion

    /// Convert the envelope into openGym JSON. Nothing is written to disk. The
    /// result is deterministic: stable ids derive from the content.
    public static func convert(_ envelope: Envelope, options: Options = Options()) -> SemanticConversion {
        let w = options.workouts ? parseWorkouts(envelope.workouts, envelope.templates, options: options) : nil
        let r = options.routines ? parseRoutines(envelope.routines, envelope.templates, options: options) : nil
        let b = parseBodyweight(envelope.bodyMeasurements, options: options)

        var counts = Counts()
        counts.matched = Set((w?.matchedIds ?? []) + (r?.matchedIds ?? [])).count
        counts.matchedSets = (w?.counts.matchedSets ?? 0) + (r?.counts.matchedSets ?? 0)
        counts.created = Set(((w?.customExercises ?? []) + (r?.customExercises ?? []))
            .compactMap { $0.object?["id"]?.string }).count
        counts.sets = w?.counts.sets ?? 0
        counts.skipped = (w?.counts.skipped ?? 0) + (r?.counts.skipped ?? 0) + b.skipped
        counts.warmups = w?.counts.warmups ?? 0
        counts.rpeSets = w?.counts.rpeSets ?? 0
        counts.rirSets = w?.counts.rirSets ?? 0
        counts.droppedSets = w?.counts.droppedSets ?? 0
        counts.supersets = (w?.counts.supersets ?? 0) + (r?.counts.supersets ?? 0)
        counts.rejected = (w?.counts.rejected ?? 0) + (r?.counts.rejected ?? 0) + b.rejected

        var customs: [JSONValue] = [], seen = Set<String>()
        for c in (w?.customExercises ?? []) + (r?.customExercises ?? []) {
            guard let id = c.object?["id"]?.string, seen.insert(id).inserted else { continue }
            customs.append(c)
        }
        let names = Array(Set((w?.unmatchedNames ?? []) + (r?.unmatchedNames ?? []))).sorted()
        let ids = Array(Set((w?.matchedIds ?? []) + (r?.matchedIds ?? []))).sorted()
        return SemanticConversion(
            workouts: w?.workouts ?? [], routines: r?.routines ?? [], bodyweight: b.bodyweight,
            customExercises: customs, matchedIds: ids, unmatchedNames: names, counts: counts,
            converted: options.unit == .lb, fileUnit: "kg")
    }

    // MARK: - Deterministic ids (cyrb53 / importId from import-csv.js)

    /// 53-bit cyrb53 hash in base 36, prefixed. The same payload imported on two
    /// devices yields the same id, so the merge keeps one. UTF-16 code units
    /// match JS `charCodeAt`; the result always fits in 2^53 (low 21 bits of h2
    /// times 2^32 plus the 32-bit h1), so Double arithmetic stays exact.
    public static func importId(_ prefix: String, _ text: String) -> String {
        var h1: UInt32 = 0xdeadbeef, h2: UInt32 = 0x41c6ce57
        for ch in text.utf16 {
            let c = UInt32(ch)
            h1 = (h1 ^ c) &* 2_654_435_761
            h2 = (h2 ^ c) &* 1_597_334_677
        }
        h1 = ((h1 ^ (h1 >> 16)) &* 2_246_822_507) ^ ((h2 ^ (h2 >> 13)) &* 3_266_489_909)
        h2 = ((h2 ^ (h2 >> 16)) &* 2_246_822_507) ^ ((h1 ^ (h1 >> 13)) &* 3_266_489_909)
        let result = 4_294_967_296.0 * Double(h2 & 2_097_151) + Double(h1)
        return prefix + String(UInt64(result), radix: 36)
    }

    /// Compact canonical JSON with sorted keys. Used as the fingerprint text for
    /// workout ids so the same semantic content yields the same id regardless of
    /// dictionary insertion order. Deterministic across devices; not byte-for-
    /// byte JSON.stringify (which keeps insertion order on the web side).
    static func canonicalJSON(_ v: JSONValue) -> String {
        switch v {
        case .object(let o):
            return "{" + o.keys.sorted().map { jsonEscape($0) + ":" + canonicalJSON(o[$0]!) }.joined(separator: ",") + "}"
        case .array(let a): return "[" + a.map(canonicalJSON).joined(separator: ",") + "]"
        case .string(let s): return jsonEscape(s)
        case .number(let n): return canonNumber(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        }
    }
    static func jsonEscape(_ s: String) -> String {
        var out = "\""
        for ch in s {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if let v = ch.unicodeScalars.first?.value, v < 0x20 { out += String(format: "\\u%04x", v) }
                else { out.append(ch) }
            }
        }
        return out + "\""
    }
    static func canonNumber(_ n: Double) -> String {
        if n.isFinite, n == n.rounded(), abs(n) < 9_007_199_254_740_992 { return String(Int64(n)) }
        return String(n)
    }

    /// Template id lookup through the pinned generated table only.
    public static func matchTemplate(_ templateId: String) -> String? {
        HevyImportContract.catalogueIDs[templateId]
    }

    /// Hevy primary_muscle_group -> openGym body part. A switch, not a string-
    /// keyed object: prototype names cannot ride into the store.
    public static func bodyPart(_ group: String?) -> String {
        switch (group ?? "").lowercased() {
        case "biceps", "triceps": return "upper arms"
        case "forearms": return "lower arms"
        case "chest": return "chest"
        case "lats", "upper_back", "lower_back", "traps": return "back"
        case "shoulders": return "shoulders"
        case "abdominals", "abs", "obliques": return "waist"
        case "quadriceps", "hamstrings", "glutes", "abductors", "adductors": return "upper legs"
        case "calves": return "lower legs"
        case "cardio": return "cardio"
        case "neck": return "neck"
        default: return "upper legs"
        }
    }

    // MARK: - Coercion helpers (hostile payloads)

    /// Number, numeric string, finite; else nil. JS `Number()` / global
    /// `isFinite` semantics: "52.5" reads as 52.5, "abc" as NaN -> nil.
    static func number(_ v: JSONValue?) -> Double? {
        switch v {
        case .number(let n)?: return n.isFinite ? n : nil
        case .string(let s)?: return Double(s.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }
    static func round2(_ n: Double) -> Double { (n * 100).rounded() / 100 }
    static func round1(_ n: Double) -> Double { (n * 10).rounded() / 10 }
    /// Bounded Int from a hostile number. `Int(Double)` aborts the process for a
    /// finite value outside Int's range (e.g. the numeric string "9e23", which
    /// JSONValue's number guard does not catch because it arrives as a string).
    /// `Int(exactly:)` returns nil instead, so an oversized reading becomes 0
    /// and the set is skipped or filed with a benign value rather than a crash.
    static func boundedInt(_ n: Double) -> Int { Int(exactly: n.rounded()) ?? 0 }
    static func toProfileWeight(_ kg: Double?, unit: Unit) -> Double {
        guard let kg, kg.isFinite else { return 0 }
        return round2(unit == .lb ? kg / lbToKg : kg)
    }
    static func idString(_ v: JSONValue?) -> String? {
        switch v {
        case .string(let s)?: return s.isEmpty ? nil : s
        case .number(let n)?: return canonNumber(n)
        case .bool(let b)?: return b ? "true" : "false"
        default: return nil
        }
    }
    static func isWarmup(_ type: String?) -> Bool { (type ?? "").lowercased().contains("warm") }
    static func isFailure(_ type: String?) -> Bool { (type ?? "").lowercased().contains("fail") }
    static func isDrop(_ type: String?) -> Bool { (type ?? "").lowercased().contains("drop") }

    /// Effort rating: RIR 0 means failure and is kept; RPE has no 0. Values are
    /// capped at 10 and rounded to the hundredth. JS effortNum (import-csv).
    static func effort(_ v: JSONValue?, zeroMeansRated: Bool) -> Double? {
        let s: String
        switch v {
        case .number(let n)?: s = canonNumber(n)
        case .string(let str)?: s = str.trimmingCharacters(in: .whitespaces)
        default: return nil
        }
        guard !s.isEmpty, let n = Double(s.replacingOccurrences(of: ",", with: ".")), n.isFinite, n >= 0 else { return nil }
        if n == 0 && !zeroMeansRated { return nil }
        return min(10, round2(n))
    }

    /// ISO 8601 -> local calendar day + ms since local midnight. GMT-based so
    /// the result is deterministic across devices. A non-string or unparsable
    /// value is nil (in particular: never the epoch for null).
    public static func localWhen(_ iso: String?) -> When? {
        guard let iso, !iso.isEmpty else { return nil }
        var date: Date?
        let full = ISO8601DateFormatter(); full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        date = full.date(from: iso)
        if date == nil {
            let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
            date = plain.date(from: iso)
        }
        if date == nil {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
            f.isLenient = false
            date = f.date(from: iso)
        }
        guard let date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard let y = c.year, let mo = c.month, let d = c.day, y >= 1900, y <= 9999 else { return nil }
        let day = String(format: "%04d-%02d-%02d", y, mo, d)
        let ms = Double((c.hour ?? 0) * 3_600_000 + (c.minute ?? 0) * 60_000 + (c.second ?? 0) * 1000)
        return When(day: day, ms: ms)
    }

    /// Milliseconds at GMT midnight of a real YYYY-MM-DD day; nil for impossible
    /// dates (31 February, month 13).
    static func midnightMs(_ day: String) -> Double? {
        guard day.count == 10 else { return nil }
        let parts = day.split(separator: "-", omittingEmptySubsequences: false).compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard let date = calendar.date(from: comps),
              calendar.component(.year, from: date) == parts[0],
              calendar.component(.month, from: date) == parts[1],
              calendar.component(.day, from: date) == parts[2] else { return nil }
        return date.timeIntervalSince1970 * 1000
    }
    /// Whole days from one day to the next; only a next-day end adds a day, so a
    /// session past midnight keeps its length (import-csv.js daysBetween).
    static func daysBetween(_ a: String, _ b: String) -> Double {
        guard let am = midnightMs(a), let bm = midnightMs(b) else { return 0 }
        let n = (bm - am) / dayMs
        return n.isFinite && n > 0 && n < 2 ? n : 0
    }
}


extension HevyImport {
}


extension HevyImport {
    /// Internal parse result for one part.
    struct PartResult {
        var workouts: [JSONValue] = []
        var routines: [JSONValue] = []
        var customExercises: [JSONValue] = []
        var matchedIds: [String] = []
        var unmatchedNames: [String] = []
        var counts = Counts()
    }

    /// Resolves template ids (and title fallbacks) to catalogue ids or one
    /// deterministic custom exercise per Hevy template. An existing custom from
    /// a prior import keeps its id (priorCustom). Only exercises that actually
    /// landed a set are reported, so an empty exercise is not invented.
    struct Resolver {
        let byId: [String: [String: JSONValue]]
        let options: Options
        var created: [String: JSONValue] = [:]        // custom id -> definition
        var titleOf: [String: String] = [:]          // custom id -> Hevy title
        var matchedIds: Set<String> = []

        init(templates: [JSONValue], options: Options) {
            var byId: [String: [String: JSONValue]] = [:]
            for t in templates {
                guard let o = t.object, let id = o["id"]?.string, !id.isEmpty else { continue }
                byId[id] = o
            }
            self.byId = byId; self.options = options
        }

        func nameKey(_ s: String) -> String {
            s.lowercased().split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                .filter { !$0.isEmpty }.joined(separator: " ")
        }

        /// The custom exercise the user already has: the same generated id,
        /// else the same normalized name.
        func priorCustom(_ generatedId: String, _ name: String) -> String? {
            let list = options.customExercises.compactMap { $0.object }.filter { $0["id"]?.string != nil }
            if let hit = list.first(where: { $0["id"]?.string == generatedId }) { return hit["id"]?.string }
            let key = nameKey(name)
            if !key.isEmpty, let hit = list.first(where: { nameKey($0["n"]?.string ?? "") == key }) { return hit["id"]?.string }
            return nil
        }

        mutating func resolve(templateId: String?, fallbackTitle: String?) -> String? {
            let key: String
            if let tid = templateId, !tid.isEmpty { key = tid }
            else if let title = fallbackTitle, !title.isEmpty { key = title.lowercased() }
            else { return nil }
            let t = templateId.flatMap { byId[$0] }
            let shownTitle = t?["title"]?.string ?? fallbackTitle
            let generatedId = importId("im", "Hevy|\(key)")
            if let own = priorCustom(generatedId, shownTitle ?? "") { return own }
            if let tid = templateId, let pinned = matchTemplate(tid) {
                matchedIds.insert(pinned)
                return pinned
            }
            if created[generatedId] == nil {
                let name = (shownTitle ?? "exercise").lowercased()
                var bp = bodyPart(t?["primary_muscle_group"]?.string)
                let type = t?["type"]?.string
                if type == "distance_duration" || type == "duration" { bp = "cardio" }
                created[generatedId] = .object([
                    "id": .string(generatedId), "n": .string(name), "custom": .bool(true),
                    "eq": .string("custom"), "tg": .string(""), "desc": .string(""),
                    "bp": .string(bp),
                ])
                titleOf[generatedId] = shownTitle ?? name
            }
            return generatedId
        }

        func used(_ ids: Set<String>) -> (customs: [JSONValue], names: [String], matched: [String]) {
            let kept = created.filter { ids.contains($0.key) }
            let names = Array(Set(kept.keys.compactMap { titleOf[$0] })).sorted()
            let matched = matchedIds.filter { ids.contains($0) }.sorted()
            return (Array(kept.values).sorted { ($0.object?["id"]?.string ?? "") < ($1.object?["id"]?.string ?? "") }, names, matched)
        }
    }

    // MARK: - Workouts

    /// Hevy workouts -> openGym workout JSON. One session per Hevy workout (a
    /// morning and an evening session stay two). Mapping is by template id.
    static func parseWorkouts(_ workouts: [JSONValue], _ templates: [JSONValue], options: Options) -> PartResult {
        var result = PartResult()
        var resolver = Resolver(templates: templates, options: options)
        struct Day {
            let d: String
            var name: String
            let start: Double
            var end: Double?
            var entries: [String: [JSONValue]] = [:]   // exercise id -> sets
            var order: [String] = []                   // insertion order of ids
            var sg: [String: String] = [:]             // exercise id -> superset token
        }
        var days: [String: Day] = [:], dayKeys: [String] = []

        for w in workouts.prefix(maxEnvelopeItems) {
            guard let o = w.object else { result.counts.rejected += 1; continue }
            guard let start = localWhen(o["start_time"]?.string) else {
                result.counts.skipped += 1; continue
            }
            let end = localWhen(o["end_time"]?.string)
            let title = o["title"]?.string ?? ""   // only text may become the name
            let key: String
            if let id = idString(o["id"]) { key = "id|\(id)" }
            else { key = "\(start.day)|\(start.ms)|\(title)" }
            if days[key] == nil {
                days[key] = Day(d: start.day, name: title, start: start.ms, end: end?.ms)
                dayKeys.append(key)
            } else {
                if days[key]!.name.isEmpty && !title.isEmpty { days[key]!.name = title }
            }
            if let e = end {
                days[key]!.end = e.ms + daysBetween(start.day, e.day) * dayMs
            }

            // Exercises must be an array of objects; a string / number is hostile.
            guard let exercises = o["exercises"]?.array, exercises.count <= maxExercises else {
                result.counts.rejected += 1; continue
            }
            var sgMap: [String: String] = [:]
            for ex in exercises {
                guard let eo = ex.object else { result.counts.rejected += 1; continue }
                let tid = eo["exercise_template_id"]?.string
                let fallback = eo["title"]?.string
                guard let id = resolver.resolve(templateId: tid, fallbackTitle: fallback) else {
                    result.counts.skipped += 1; continue
                }
                if matchTemplate(tid ?? "") != nil { result.counts.matchedSets += 1 }
                // Superset id: stable token per Hevy superset_id, shared by neighbours.
                if let sid = idString(eo["superset_id"]) {
                    if sgMap[sid] == nil { sgMap[sid] = importId("is", key + "|" + sid) }
                    days[key]!.sg[id] = sgMap[sid]
                }
                guard let sets = eo["sets"]?.array, sets.count <= maxSets else {
                    result.counts.rejected += 1; continue
                }
                if days[key]!.entries[id] == nil { days[key]!.entries[id] = []; days[key]!.order.append(id) }

                for s in sets {
                    guard let so = s.object else { result.counts.rejected += 1; continue }
                    let type = so["type"]?.string
                    let warm = isWarmup(type)
                    if warm { result.counts.warmups += 1 }
                    let reps = boundedInt(number(so["reps"]) ?? 0)
                    let wgt = toProfileWeight(number(so["weight_kg"]), unit: options.unit)
                    let secs = number(so["duration_seconds"]) ?? 0
                    let dist = number(so["distance_meters"]) ?? 0
                    let km = dist / 1000
                    if wgt == 0 && reps == 0 && secs == 0 && km == 0 {
                        result.counts.skipped += 1; continue
                    }
                    let isCardio = (km > 0 || secs > 0) && reps == 0
                    let mins = secs > 0 ? round1(secs / 60) : 0
                    var set: [String: JSONValue]
                    if isCardio {
                        set = ["min": .number(mins),
                               "speed": .number(mins > 0 ? round1(km / (mins / 60)) : 0),
                               "done": .bool(true)]
                    } else {
                        set = ["w": .number(wgt), "r": .number(Double(reps)), "done": .bool(true)]
                    }
                    if warm { set["phase"] = .string("warmup") }
                    if !isCardio && !warm && isFailure(type) { set["failure"] = .bool(true) }
                    // A drop set rides on the previous work set as `drops`, the
                    // shape the session read-back understands (import-csv.js).
                    if !isCardio && isDrop(type),
                       let prev = days[key]!.entries[id]?.last, prev.object != nil {
                        var p = prev.object!
                        var drops = p["drops"]?.array ?? []
                        if drops.count < 100 { drops.append(.object(["w": .number(wgt), "r": .number(Double(reps))])) }
                        p["type"] = .string("dropset"); p["drops"] = .array(drops)
                        if let idx = days[key]!.entries[id]!.indices.last { days[key]!.entries[id]![idx] = .object(p) }
                        result.counts.droppedSets += 1
                        continue
                    }
                    // Effort rides only on weighted rep sets; RIR wins over RPE.
                    if !isCardio {
                        if let rir = effort(so["rir"], zeroMeansRated: true) {
                            set["rir"] = .number(rir); result.counts.rirSets += 1
                        } else if let rpe = effort(so["rpe"], zeroMeansRated: false) {
                            set["rpe"] = .number(rpe); result.counts.rpeSets += 1
                        }
                    }
                    days[key]!.entries[id]!.append(.object(set))
                    result.counts.sets += 1
                }
                // Filed only once a set landed; remove empty entries.
                if days[key]!.entries[id]?.isEmpty == true {
                    days[key]!.entries.removeValue(forKey: id)
                    days[key]!.order.removeAll { $0 == id }
                }
            }
        }

        // Only days with at least one measured entry become workouts, sorted by
        // date then start (the order history keeps).
        let sortedKeys = dayKeys.filter { !days[$0]!.entries.isEmpty }.sorted {
            let a = days[$0]!, b = days[$1]!
            return a.d == b.d ? a.start < b.start : a.d < b.d
        }
        for key in sortedKeys {
            let day = days[key]!
            var entries: [JSONValue] = []
            var fingerprintEntries: [JSONValue] = []
            for id in day.order {
                guard let sets = day.entries[id], !sets.isEmpty else { continue }
                let top = sets.compactMap { $0.object }.filter { !isWarmupSet($0) }.map { $0["w"]?.number ?? 0 }.max() ?? 0
                var entry: [String: JSONValue] = ["id": .string(id), "sets": .array(sets), "topW": top > 0 ? .number(top) : .null]
                if let sg = day.sg[id] { entry["sg"] = .string(sg) }
                entries.append(.object(entry))
                fingerprintEntries.append(.array([.string(id), .array(sets)]))
            }
            // A superset is only real when a neighbour shares its tag.
            for (i, entry) in entries.enumerated() {
                guard var e = entry.object, let sg = e["sg"]?.string else { continue }
                let prev = i > 0 ? entries[i - 1].object?["sg"]?.string : nil
                let next = i + 1 < entries.count ? entries[i + 1].object?["sg"]?.string : nil
                if prev != sg && next != sg { e.removeValue(forKey: "sg"); entries[i] = .object(e) }
                else { result.counts.supersets += 1 }
            }
            guard let base = midnightMs(day.d) else { result.counts.rejected += 1; continue }
            let startMs = base + day.start
            let endMs = day.end.map { base + $0 } ?? startMs
            let name = day.name.isEmpty ? "Imported" : day.name
            // Stable id from the semantic content (importId('iw', ...) on the web).
            let fp: JSONValue = .array([.string("Hevy"), .string(day.d), .number(startMs), .string(name), .array(fingerprintEntries)])
            let wid = importId("iw", canonicalJSON(fp))
            var workout: [String: JSONValue] = [
                "id": .string(wid), "d": .string(day.d),
                "start": .number(startMs), "end": .number(max(endMs, startMs)),
                "routineId": .null, "name": .string(name), "entries": .array(entries), "prs": .array([]),
            ]
            // Work sets only, the number workoutVolume gives a finished session.
            workout["vol"] = .number(entries.reduce(0.0) { a, e in
                a + (e.object?["sets"]?.array ?? []).reduce(0.0) { b, s in
                    // Reps sets carry w/r; cardio sets carry min/speed and add no load.
                    guard let o = s.object, !isWarmupSet(o), o["r"] != nil,
                          o["min"] == nil, o["speed"] == nil else { return b }
                    return b + (o["w"]?.number ?? 0) * (o["r"]?.number ?? 0)
                }
            })
            result.workouts.append(.object(workout))
        }
        let used = Set(result.workouts.flatMap { ($0.object?["entries"]?.array ?? []).compactMap { $0.object?["id"]?.string } })
        let u = resolver.used(used)
        result.customExercises = u.customs
        result.unmatchedNames = u.names
        result.matchedIds = u.matched
        result.counts.matched = u.matched.count
        result.counts.created = u.customs.count
        return result
    }

    static func isWarmupSet(_ o: [String: JSONValue]) -> Bool {
        if let p = o["phase"]?.string { return p.lowercased() == "warmup" }
        return o["warmup"]?.bool == true
    }

    // MARK: - Routines

    /// Hevy routine -> openGym routine config JSON. Work sets become
    /// sets x reps/weight; warm-ups become warmupSets; supersets keep adjacency
    /// via `sg`. Always imported as new routines.
    static func parseRoutines(_ routines: [JSONValue], _ templates: [JSONValue], options: Options) -> PartResult {
        var result = PartResult()
        var resolver = Resolver(templates: templates, options: options)
        for (rIndex, r) in routines.prefix(maxEnvelopeItems).enumerated() {
            guard let ro = r.object else { result.counts.rejected += 1; continue }
            guard let exercises = ro["exercises"]?.array, exercises.count <= maxExercises else {
                result.counts.rejected += 1; continue
            }
            var ex: [JSONValue] = [], sgMap: [String: String] = [:]
            for he in exercises {
                guard let eo = he.object else { result.counts.rejected += 1; continue }
                guard let id = resolver.resolve(templateId: eo["exercise_template_id"]?.string,
                                                fallbackTitle: eo["title"]?.string) else { continue }
                if matchTemplate(eo["exercise_template_id"]?.string ?? "") != nil { result.counts.matchedSets += 1 }
                guard let sets = eo["sets"]?.array, sets.count <= maxSets else { continue }
                var warm = 0, work: [[String: JSONValue]] = []
                for s in sets {
                    guard let so = s.object else { continue }
                    if isWarmup(so["type"]?.string) { warm += 1 } else { work.append(so) }
                }
                if work.isEmpty && warm == 0 { continue }
                let sample = work.first ?? sets.compactMap { $0.object }.first ?? [:]
                let reps = boundedInt(number(sample["reps"]) ?? 0)
                let secs = number(sample["duration_seconds"]) ?? 0
                let km = (number(sample["distance_meters"]) ?? 0) / 1000
                let wgt = toProfileWeight(number(sample["weight_kg"]), unit: options.unit)
                let nWork = max(1, work.count)
                var cfg: [String: JSONValue]
                if km > 0 && reps == 0 {
                    let mins = secs > 0 ? round1(secs / 60) : 20
                    cfg = ["id": .string(id), "sets": .number(Double(nWork)), "min": .number(mins),
                           "speed": .number(mins > 0 ? round1(km / (mins / 60)) : 0)]
                } else if secs > 0 && reps == 0 && wgt == 0 {
                    cfg = ["id": .string(id), "sets": .number(Double(nWork)),
                           "sec": .number(secs.rounded()), "weight": .number(0), "mode": .string("time")]
                } else {
                    cfg = ["id": .string(id), "sets": .number(Double(nWork)),
                           "reps": .number(Double(reps > 0 ? reps : 10)), "weight": .number(wgt), "mode": .string("reps")]
                }
                if warm > 0 { cfg["warmupSets"] = .number(Double(min(5, warm))) }
                if let note = eo["notes"]?.string { cfg["note"] = .string(String(note.prefix(280))) }
                if let sid = idString(eo["superset_id"]) {
                    if sgMap[sid] == nil { sgMap[sid] = importId("is", "r|\(rIndex)|\(sid)") }
                    cfg["sg"] = .string(sgMap[sid]!)
                }
                ex.append(.object(cfg))
            }
            guard !ex.isEmpty else { continue }
            for (i, cfg) in ex.enumerated() {
                guard var e = cfg.object, let sg = e["sg"]?.string else { continue }
                let prev = i > 0 ? ex[i - 1].object?["sg"]?.string : nil
                let next = i + 1 < ex.count ? ex[i + 1].object?["sg"]?.string : nil
                if prev != sg && next != sg { e.removeValue(forKey: "sg"); ex[i] = .object(e) }
                else { result.counts.supersets += 1 }
            }
            let name = (ro["title"]?.string ?? "Imported").trimmingCharacters(in: .whitespacesAndNewlines)
            result.routines.append(.object([
                "id": .string("hr" + importId("hr", "r|\(rIndex)|\(name)")),
                "name": .string(name.isEmpty ? "Imported" : name),
                "emoji": .string("figureStrength"),
                "hevyId": idString(ro["id"]).map { .string($0) } ?? .null,
                "ex": .array(ex),
            ]))
        }
        let used = Set(result.routines.flatMap { ($0.object?["ex"]?.array ?? []).compactMap { $0.object?["id"]?.string } })
        let u = resolver.used(used)
        result.customExercises = u.customs
        result.unmatchedNames = u.names
        result.matchedIds = u.matched
        result.counts.matched = u.matched.count
        result.counts.created = u.customs.count
        return result
    }

    // MARK: - Bodyweight

    static func parseBodyweight(_ measurements: [JSONValue], options: Options) -> (bodyweight: [JSONValue], skipped: Int, rejected: Int) {
        var byDay: [String: JSONValue] = [:], skipped = 0, rejected = 0
        for m in measurements.prefix(maxEnvelopeItems) {
            guard let o = m.object else { rejected += 1; continue }
            let d: String
            if let date = o["date"]?.string { d = String(date.prefix(10)) }
            else if let created = o["created_at"]?.string { d = String(created.prefix(10)) }
            else { skipped += 1; continue }
            guard d.count == 10, midnightMs(d) != nil else { skipped += 1; continue }
            guard let kg = number(o["weight_kg"]), kg.isFinite, kg > 0 else { skipped += 1; continue }
            let w = toProfileWeight(kg, unit: options.unit)
            let noon = (midnightMs(d) ?? 0) + 12 * 3_600_000
            var t = noon
            if let when = localWhen(o["created_at"]?.string), let base = midnightMs(when.day) { t = base + when.ms }
            if !t.isFinite { t = noon }
            byDay[d] = .object(["d": .string(d), "w": .number(w), "t": .number(t)]) // last reading wins
        }
        let bodyweight = byDay.keys.sorted().compactMap { byDay[$0] }
        return (bodyweight, skipped, rejected)
    }
}
