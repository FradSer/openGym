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

    public static let maxPayloadBytes = 8 * 1024 * 1024
    public static let maxEnvelopeItems = 100_000
    public static let maxSets = 500
    public static let maxExercises = 500
    static let lbToKg = 0.45359237
    static let dayMs = 86_400_000.0

    // MARK: - Pagination envelope parsing

    /// Decode and validate one Hevy list page. Delegates to the pinned host
    /// contract so page/page_count/early-empty-page rules stay in parity, with
    /// an explicit byte cap on the raw payload first.
    public static func parsePage(_ data: Data, resource: HevyResource, page: Int) throws -> HevyPage {
        guard data.count <= maxPayloadBytes else { throw GymError.invalidInput(GymLocalization.string("单页 Hevy 数据过大；读取未完成")) }
        return try HevyImportContract.decode(data: data, status: 200, resource: resource, page: page)
    }

    /// Append decoded pages in order, enforcing resource, sequence and a stable
    /// page count through HevyPageCollection. Returns the completed collection.
    public static func assemble(_ pages: [HevyPage], resource: HevyResource) throws -> HevyPageCollection {
        var collection = HevyPageCollection(resource: resource)
        for page in pages { try collection.append(page) }
        return collection
    }

    /// Decode a top-level account envelope. Accepts either `workouts` or the
    /// `workout_events` incremental-sync list (mapped through mapWorkoutEvents).
    /// A present-but-wrong-typed list, a non-object item or an oversized payload
    /// is rejected rather than partially read.
    public static func parseEnvelope(_ data: Data) throws -> Envelope {
        guard data.count <= maxPayloadBytes else { throw GymError.invalidInput(GymLocalization.string("Hevy 数据过大；读取未完成")) }
        let value: JSONValue
        do { value = try JSONDecoder().decode(JSONValue.self, from: data) }
        catch { throw GymError.invalidInput(GymLocalization.string("Hevy 数据不是有效 JSON")) }
        guard let o = value.object else { throw GymError.invalidInput(GymLocalization.string("Hevy 数据顶层必须为对象")) }
        func checked(_ key: String, required: Bool) throws -> [JSONValue] {
            guard let v = o[key] else {
                if required { throw GymError.invalidInput(GymLocalization.string("Hevy \(String(describing: key)) 缺失")) }
                return []
            }
            guard case .array(let a) = v, a.count <= maxEnvelopeItems,
                  a.allSatisfy({ $0.object != nil }) else {
                throw GymError.invalidInput(GymLocalization.string("Hevy \(String(describing: key)) 必须是对象数组且不超过上限"))
            }
            return a
        }
        let workouts: [JSONValue]
        if let events = o["workout_events"] {
            guard case .array(let a) = events, a.count <= maxEnvelopeItems else {
                throw GymError.invalidInput(GymLocalization.string("Hevy workout_events 必须是数组"))
            }
            workouts = mapWorkoutEvents(a)
        } else {
            workouts = try checked("workouts", required: true)
        }
        return Envelope(
            templates: try checked("exercise_templates", required: false),
            workouts: workouts,
            routines: try checked("routines", required: false),
            bodyMeasurements: try checked("body_measurements", required: false))
    }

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

    /// Event/workout mapping: Hevy's incremental endpoint wraps each workout in
    /// {id, type, workout}. "delete" is a tombstone and is dropped; other types
    /// contribute their embedded workout. Scalar / null events are skipped.
    public static func mapWorkoutEvents(_ events: [JSONValue]) -> [JSONValue] {
        var out: [JSONValue] = []
        for event in events.prefix(maxEnvelopeItems) {
            guard let o = event.object else { continue }
            if o["type"]?.string?.lowercased() == "delete" { continue }
            if let w = o["workout"], w.object != nil { out.append(w) }
            else if o["start_time"] != nil { out.append(event) } // bare workout-shaped event
        }
        return out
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

    /// Exact title lookup (CSV / name path). Nothing localized is guessed.
    public static func matchTitle(_ name: String) -> String? {
        titleIDs[name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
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
    static func stringOf(_ v: JSONValue?) -> String? { v?.string }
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
    /// Pinned lowercased English Hevy title -> openGym catalogue id (297 entries).
    /// Regenerated from frontend/src/lib/hevy-id-map.js; exact lookup, no guessing.
    public static let titleIDs: [String: String] = [
        "ab wheel": "0857",
        "air bike": "3893",
        "arnold press (dumbbell)": "2137",
        "around the world": "2143",
        "back extension (hyperextension)": "1860",
        "back extension (machine)": "0573",
        "back extension (weighted hyperextension)": "5035",
        "band pullaparts": "4568",
        "battle ropes": "0128",
        "bear crawl": "3360",
        "behind the back curl (cable)": "4838",
        "bench dip": "0830",
        "bench press (barbell)": "0025",
        "bench press (cable)": "0151",
        "bench press (dumbbell)": "0289",
        "bench press (smith machine)": "0748",
        "bench press - close grip (barbell)": "0030",
        "bench press - wide grip (barbell)": "1258",
        "bent over row (band)": "0027",
        "bent over row (barbell)": "0027",
        "bent over row (dumbbell)": "0293",
        "bent over row (smith machine)": "1359",
        "bicep curl (barbell)": "0031",
        "bicep curl (cable)": "0868",
        "bicep curl (dumbbell)": "0294",
        "bicep curl (machine)": "0575",
        "bicep curl (suspension)": "0294",
        "bicycle crunch": "0972",
        "boxing": "2271",
        "bulgarian split squat (barbell)": "0099",
        "bulgarian split squat (dumbbell)": "0410",
        "burpee": "1160",
        "butterfly (pec deck)": "1030",
        "cable core pallof press": "0979",
        "cable crunch": "0175",
        "cable fly crossovers": "1269",
        "cable pull through": "0196",
        "cable twist (down to up)": "0243",
        "cable twist (up to down)": "0243",
        "calf extension (machine)": "2315",
        "calf press (machine)": "0738",
        "chest dip (assisted)": "0009",
        "chest dip (weighted)": "1755",
        "chest dip": "0251",
        "chest fly (dumbbell)": "0308",
        "chest fly (machine)": "0596",
        "chest press (band)": "3780",
        "chest press (machine)": "0577",
        "chest supported incline row (dumbbell)": "0327",
        "chest supported reverse fly (dumbbell)": "0383",
        "chin up (assisted)": "0572",
        "chin up (weighted)": "0572",
        "chin up": "1326",
        "clap push ups": "1273",
        "clean and press": "0028",
        "clean": "0028",
        "concentration curl": "0297",
        "cross body hammer curl": "0298",
        "crunch (machine)": "1452",
        "crunch (weighted)": "0832",
        "crunch": "0274",
        "cycling": "2331",
        "dead bug": "0276",
        "deadlift (band)": "0032",
        "deadlift (barbell)": "0032",
        "deadlift (dumbbell)": "0300",
        "deadlift (smith machine)": "0752",
        "deadlift (trap bar)": "0811",
        "decline bench press (barbell)": "0033",
        "decline bench press (dumbbell)": "0301",
        "decline bench press (machine)": "0033",
        "decline bench press (smith machine)": "0753",
        "decline crunch (weighted)": "0277",
        "decline crunch": "0277",
        "decline push up": "0279",
        "diamond push up": "0283",
        "drag curl": "0038",
        "dumbbell row": "0292",
        "dumbbell snatch": "3888",
        "dumbbell step up": "0431",
        "elbow to knee": "0443",
        "elliptical trainer": "2141",
        "ez bar biceps curl": "0447",
        "face pull": "7744",
        "farmers walk": "2133",
        "floor press (barbell)": "0065",
        "floor triceps dip": "0815",
        "flutter kicks": "0459",
        "front raise (band)": "0978",
        "front raise (barbell)": "0041",
        "front raise (cable)": "0162",
        "front raise (dumbbell)": "0310",
        "front raise (suspension)": "0834",
        "front squat": "0042",
        "full squat": "0043",
        "glute bridge (barbell)": "1409",
        "glute ham raise": "3193",
        "goblet squat": "1760",
        "good morning (barbell)": "0044",
        "hack squat (machine)": "0743",
        "hack squat": "0046",
        "hammer curl (band)": "0313",
        "hammer curl (cable)": "0165",
        "hammer curl (dumbbell)": "0312",
        "handstand push up": "0471",
        "hang clean": "0535",
        "hanging knee raise": "9819",
        "hanging leg raise": "0472",
        "high knees": "3655",
        "hip abduction (cable)": "0597",
        "hip abduction (machine)": "0597",
        "hip adduction (cable)": "0168",
        "hip adduction (machine)": "0598",
        "incline bench press (barbell)": "0047",
        "incline bench press (dumbbell)": "0314",
        "incline bench press (smith machine)": "0757",
        "incline chest fly (dumbbell)": "0319",
        "incline chest press (machine)": "1299",
        "incline push ups": "0493",
        "inverted row": "0499",
        "iso-lateral chest press (machine)": "0576",
        "iso-lateral high row (machine)": "0581",
        "iso-lateral low row": "4214",
        "iso-lateral row (machine)": "0571",
        "jackknife sit up": "0507",
        "jm press (barbell)": "0052",
        "jump rope": "2612",
        "jump squat": "0514",
        "jumping jack": "3220",
        "kettlebell clean": "0535",
        "kettlebell goblet squat": "0534",
        "kettlebell high pull": "0548",
        "kettlebell snatch": "0529",
        "kettlebell swing": "0549",
        "kettlebell turkish get up": "0551",
        "knee raise parallel bars": "0826",
        "kneeling pulldown (band)": "0983",
        "kneeling push up": "3211",
        "landmine 180": "0562",
        "lat pulldown (band)": "2330",
        "lat pulldown (cable)": "0150",
        "lat pulldown (machine)": "0579",
        "lat pulldown - close grip (cable)": "6392",
        "lateral lunge": "1410",
        "lateral raise (band)": "0977",
        "lateral raise (cable)": "0178",
        "lateral raise (dumbbell)": "0334",
        "lateral raise (machine)": "0584",
        "leg extension (machine)": "0585",
        "leg press (machine)": "0739",
        "leg press horizontal (machine)": "2611",
        "leg raise parallel bars": "0826",
        "low row (suspension)": "0180",
        "lunge (barbell)": "0054",
        "lunge (dumbbell)": "0336",
        "lunge": "0054",
        "lying leg curl (machine)": "0586",
        "lying leg raise": "0865",
        "lying neck curls": "10780",
        "mountain climber": "0630",
        "muscle up": "0631",
        "nordic hamstrings curls": "7746",
        "oblique crunch": "1495",
        "overhead curl (cable)": "1636",
        "overhead press (barbell)": "1165",
        "overhead press (dumbbell)": "0405",
        "overhead press (smith machine)": "0766",
        "overhead squat": "0069",
        "overhead triceps extension (cable)": "0194",
        "pendlay row (barbell)": "3017",
        "pistol squat": "0544",
        "plank": "0463",
        "plate front raise": "0310",
        "power clean": "0648",
        "preacher curl (barbell)": "0070",
        "preacher curl (dumbbell)": "0402",
        "preacher curl (machine)": "0592",
        "pull up (assisted)": "0017",
        "pull up (band)": "0970",
        "pull up (weighted)": "0652",
        "pull up": "0652",
        "pullover (dumbbell)": "0375",
        "pullover (machine)": "2285",
        "push press": "1700",
        "push up (weighted)": "0662",
        "push up - close grip": "0259",
        "push up": "0662",
        "rack pull": "0074",
        "rear delt reverse fly (dumbbell)": "0380",
        "rear delt reverse fly (machine)": "0602",
        "renegade row (dumbbell)": "0521",
        "reverse crunch": "0872",
        "reverse curl (barbell)": "0080",
        "reverse curl (cable)": "0206",
        "reverse grip lat pulldown (cable)": "0208",
        "reverse hyperextension": "0593",
        "reverse lunge (barbell)": "0078",
        "reverse lunge (dumbbell)": "0381",
        "reverse plank": "3663",
        "reverse wrist curl (dumbbell)": "0385",
        "ring dips": "0677",
        "romanian deadlift (barbell)": "0085",
        "romanian deadlift (dumbbell)": "1459",
        "romanian deadlift (smith machine)": "1597",
        "rope cable curl": "0165",
        "rope straight arm pulldown": "0237",
        "russian twist (bodyweight)": "0687",
        "russian twist (weighted)": "0687",
        "scapular pull ups": "0688",
        "seated cable row - bar grip": "0180",
        "seated cable row - bar wide grip": "0218",
        "seated cable row - v grip (cable)": "2661",
        "seated calf raise": "0594",
        "seated dip machine": "1451",
        "seated incline curl (dumbbell)": "0318",
        "seated lateral raise (dumbbell)": "0396",
        "seated leg curl (machine)": "0599",
        "seated overhead press (barbell)": "0091",
        "seated overhead press (dumbbell)": "0290",
        "seated palms up wrist curl": "0401",
        "seated row (machine)": "1350",
        "seated shoulder press (machine)": "1454",
        "seated wrist curl (barbell)": "1426",
        "shoulder press (dumbbell)": "0405",
        "shoulder press (machine plates)": "0587",
        "shrug (barbell)": "0095",
        "shrug (cable)": "0220",
        "shrug (dumbbell)": "0406",
        "shrug (machine)": "0604",
        "shrug (smith machine)": "0767",
        "side bend (dumbbell)": "0407",
        "single arm cable row": "7564",
        "single arm curl (cable)": "0190",
        "single arm lateral raise (cable)": "0192",
        "single arm tricep extension (dumbbell)": "0362",
        "single leg extensions": "7108",
        "single leg standing calf raise (machine)": "0605",
        "single leg standing calf raise": "5052",
        "sissy squat (weighted)": "0851",
        "skullcrusher (barbell)": "0060",
        "skullcrusher (dumbbell)": "0351",
        "snatch": "0067",
        "spider curl (dumbbell)": "1675",
        "split squat (dumbbell)": "0809",
        "sprints": "0858",
        "squat (band)": "1004",
        "squat (barbell)": "0043",
        "squat (bodyweight)": "3543",
        "squat (dumbbell)": "0413",
        "squat (smith machine)": "0770",
        "squat (suspension)": "0043",
        "squat row": "1003",
        "stair machine (floors)": "2311",
        "stair machine (steps)": "2311",
        "standing calf raise (barbell)": "1372",
        "standing calf raise (dumbbell)": "0417",
        "standing calf raise (machine)": "0605",
        "standing calf raise (smith)": "1164",
        "standing calf raise": "1372",
        "standing leg curls": "4347",
        "standing military press (barbell)": "1457",
        "straight arm lat pulldown (cable)": "0238",
        "straight leg deadlift": "0116",
        "sumo deadlift": "0117",
        "sumo squat (barbell)": "3142",
        "sumo squat (dumbbell)": "3142",
        "sumo squat (kettlebell)": "3142",
        "sumo squat": "3142",
        "superman": "0803",
        "t bar row": "0606",
        "thruster (barbell)": "3305",
        "thruster (kettlebell)": "0550",
        "treadmill": "3666",
        "triceps dip (assisted)": "0019",
        "triceps dip (weighted)": "1755",
        "triceps dip": "0814",
        "triceps extension (barbell)": "0607",
        "triceps extension (cable)": "0149",
        "triceps extension (dumbbell)": "0430",
        "triceps extension (machine)": "0607",
        "triceps extension (suspension)": "0607",
        "triceps pressdown": "1605",
        "triceps pushdown": "0201",
        "triceps rope pushdown": "0200",
        "upright row (barbell)": "0121",
        "upright row (cable)": "0246",
        "upright row (dumbbell)": "0437",
        "waiter curl (dumbbell)": "5201",
        "walking lunge (dumbbell)": "1460",
        "walking lunge (sandbag)": "1460",
        "walking lunge": "1460",
        "walking": "2258",
        "wall sit": "0624",
        "wide pull up": "1429",
        "yoga": "1494",
        "zercher squat": "0127",
        "zottman curl (dumbbell)": "0439",
    ]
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
