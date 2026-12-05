import Foundation

// Pure CSV and body-measurement transfer, ported from frontend/src/lib/export-csv.js,
// import-csv.js and the CSV half of measurements.js. No UI, no catalogue assets, no state
// mutation. The exercise database and the Hevy title map are injected, never bundled or
// guessed. Unknown columns are reported with a precise error instead of being reinterpreted.

public enum CSVTransferError: Error, Equatable, Sendable, LocalizedError {
    case empty
    case unrecognised(String)
    case unknownColumn(String)
    case invalidValue(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return GymLocalization.string("CSV 文件为空或只有表头。")
        case .unrecognised(let why): return GymLocalization.string("无法识别 CSV：\(String(describing: why))")
        case .unknownColumn(let name): return GymLocalization.string("CSV 含未知列：\(String(describing: name))")
        case .invalidValue(let why): return GymLocalization.string("CSV 数值无效：\(String(describing: why))")
        }
    }
}

public struct CSVWhen: Equatable, Sendable {
    public let day: String
    public let milliseconds: Int?          // ms since midnight; nil when there is no clock
    public init(day: String, milliseconds: Int?) { self.day = day; self.milliseconds = milliseconds }
}

public struct CSVCustomColumn: Equatable, Sendable {
    public let name: String
    public let unit: String?               // nil = legacy length in cm; "none" = untyped score
    public init(name: String, unit: String?) { self.name = name; self.unit = unit }
}

public struct CSVMeasurementField: Equatable, Sendable {
    public let key: String, label: String, group: String
    public let optional: Bool, percent: Bool
    public init(_ key: String, _ label: String, _ group: String, optional: Bool = false, percent: Bool = false) {
        self.key = key; self.label = label; self.group = group; self.optional = optional; self.percent = percent
    }
}

public struct CSVCatalogueExercise: Equatable, Sendable {
    public let id: String, name: String, bp: String?
    public init(id: String, name: String, bp: String? = nil) { self.id = id; self.name = name; self.bp = bp }
}

public struct CSVCustomReading: Equatable, Sendable {
    public let name: String, unit: String?, value: Double
    public init(name: String, unit: String?, value: Double) { self.name = name; self.unit = unit; self.value = value }
}

public struct CSVDayMeasurements: Equatable, Sendable {
    public let day: String
    public var values: [String: Double]
    public var other: [CSVCustomReading]
    public init(day: String, values: [String: Double] = [:], other: [CSVCustomReading] = []) {
        self.day = day; self.values = values; self.other = other
    }
}

public struct CSVSet: Equatable, Sendable {
    public var w: Double?, r: Double?, min: Double?, speed: Double?, sec: Double?, incline: Double?
    public var done: Bool = true, phase: String?, failure: Bool?, rpe: Double?, rir: Double?
    public var sides: [String: CSVSet]?, drops: [CSVSet]?, u: String?   // raw-row unit marker
    public var type: String?, _no: String?, _sides: [String]?           // import bookkeeping
    public init() {}
}
public struct CSVEntry: Equatable, Sendable {
    public var id: String, sets: [CSVSet], note: String?, sg: String?, topW: Double?
}
public struct CSVWorkout: Equatable, Sendable {
    public var id: String, day: String, start: Double, end: Double, name: String, note: String?
    public var entries: [CSVEntry], vol: Double
}
public struct CSVCustomExercise: Equatable, Sendable {
    public var id: String, name: String, bp: String
}
public struct CSVWorkoutResult: Equatable, Sendable {
    public var source: String?, own: Bool
    public var workouts: [CSVWorkout], customExercises: [CSVCustomExercise]
    public var sets: Int, skipped: Int, warmups: Int, rpeSets: Int, rirSets: Int, created: Int
    public var fileUnit: String, mixedUnits: Bool, converted: Bool
    public var from: String?, to: String?, unmatchedNames: [String]
}
public struct CSVWeighIn: Equatable, Sendable {
    public let day: String, w: Double
    public init(_ day: String, _ w: Double) { self.day = day; self.w = w }
}
public struct CSVBodyResult: Equatable, Sendable {
    public var source: String, bodyweight: [CSVWeighIn], measurements: [CSVDayMeasurements]
    public var fileUnit: String, converted: Bool, from: String?, to: String?
}

// Typed inputs for the export (mirrors the shape export-csv.js reads from state).
public struct CSVDrop: Equatable, Sendable { public var w: Double?, r: Double?; public init(_ w: Double?, _ r: Double?) { self.w = w; self.r = r } }
public struct CSVExportSide: Equatable, Sendable {
    public var w: Double?, r: Double?, done: Bool, rir: Double?, rpe: Double?, drops: [CSVDrop]?
    public init(w: Double? = nil, r: Double? = nil, done: Bool = false, rir: Double? = nil, rpe: Double? = nil, drops: [CSVDrop]? = nil) {
        self.w = w; self.r = r; self.done = done; self.rir = rir; self.rpe = rpe; self.drops = drops
    }
}
public struct CSVExportSet: Equatable, Sendable {
    public var w: Double?, r: Double?, min: Double?, speed: Double?, sec: Double?, incline: Double?
    public var done: Bool, phase: String?, failure: Bool?, rpe: Double?, rir: Double?, type: String?
    public var drops: [CSVDrop]?, sides: [String: CSVExportSide]?
    public init() { done = false }
}
public struct CSVExportEntry: Equatable, Sendable {
    public var id: String, note: String?, sg: String?, sets: [CSVExportSet]
    public init(id: String, note: String? = nil, sg: String? = nil, sets: [CSVExportSet] = []) {
        self.id = id; self.note = note; self.sg = sg; self.sets = sets
    }
}
public struct CSVExportWorkout: Equatable, Sendable {
    public var id: String, d: String, start: Double, end: Double, name: String, note: String?, entries: [CSVExportEntry]
    public init(id: String, d: String, start: Double, end: Double, name: String, note: String? = nil, entries: [CSVExportEntry] = []) {
        self.id = id; self.d = d; self.start = start; self.end = end; self.name = name; self.note = note; self.entries = entries
    }
}
public struct CSVExportCustomEx: Equatable, Sendable { public var id: String, n: String, bp: String? }
public struct CSVExportBodyweight: Equatable, Sendable { public var d: String, w: Double? }
public struct CSVExportCustomMeasurement: Equatable, Sendable { public var id: String, name: String, unit: String? }
public struct CSVExportReading: Equatable, Sendable { public var id: String, name: String?, value: Double?, unit: String? }
public struct CSVExportMeasurement: Equatable, Sendable {
    public var d: String, builtin: [String: Double], other: [CSVExportReading]
    public init(d: String, builtin: [String: Double] = [:], other: [CSVExportReading] = []) {
        self.d = d; self.builtin = builtin; self.other = other
    }
}
public struct CSVExportState: Equatable, Sendable {
    public var unit: String, workouts: [CSVExportWorkout], customEx: [CSVExportCustomEx]
    public var catalogue: [CSVCatalogueExercise], bodyweight: [CSVExportBodyweight]
    public var measurements: [CSVExportMeasurement], customMeasurements: [CSVExportCustomMeasurement]
    public init(unit: String = "kg", workouts: [CSVExportWorkout] = [], customEx: [CSVExportCustomEx] = [],
                catalogue: [CSVCatalogueExercise] = [], bodyweight: [CSVExportBodyweight] = [],
                measurements: [CSVExportMeasurement] = [], customMeasurements: [CSVExportCustomMeasurement] = []) {
        self.unit = unit; self.workouts = workouts; self.customEx = customEx; self.catalogue = catalogue
        self.bodyweight = bodyweight; self.measurements = measurements; self.customMeasurements = customMeasurements
    }
}
public struct CSVCounts: Equatable, Sendable { public let workouts: Int, sets: Int, weighIns: Int, measurements: Int }

// Internal building blocks for the importer (value-semantic, deterministic).
private struct CSVDropBuild { var w: Double, r: Double }
private struct CSVEntryBuild {
    var id: String, sets: [CSVSet] = [], notes: [String] = [], sg: String? = nil
    var pendingNo: String? = nil, pendingSides: Set<String> = []   // the open per-side row
}
private struct CSVDayBuild {
    var d: String, start: Int?, end: Double?, name: String, note: String?
    var entries: [String: CSVEntryBuild] = [:], order: [String] = [], groups: [String: String] = [:]
}

// MARK: - Small numeric / string helpers (export-csv.js, import-csv.js, measurements.js)

private func csvRound(_ x: Double, _ places: Double) -> Double {
    let f = pow(10, places)
    return (x * f).rounded() / f
}
// parseFloat semantics: leading whitespace then the longest numeric prefix, NaN/Infinity/text = 0.
private func csvNum(_ raw: String?) -> Double {
    guard let s = raw else { return 0 }
    let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
    if t.isEmpty { return 0 }
    var i = t.startIndex
    if t[i] == "-" || t[i] == "+" { i = t.index(after: i) }
    var digits = false, dot = false
    while i < t.endIndex {
        let c = t[i]
        if c.isNumber { digits = true; i = t.index(after: i) }
        else if c == "." && !dot { dot = true; i = t.index(after: i) }
        else { break }
    }
    guard digits else { return 0 }
    // parseFloat also reads an exponent ("1e308"); a broken cell like that must stay huge so
    // the importer's size guard skips it rather than reading a leading "1" as a real weight.
    var end = i
    if end < t.endIndex && (t[end] == "e" || t[end] == "E") {
        var j = t.index(after: end)
        if j < t.endIndex && (t[j] == "+" || t[j] == "-") { j = t.index(after: j) }
        if j < t.endIndex && t[j].isNumber {
            while j < t.endIndex && t[j].isNumber { j = t.index(after: j) }
            end = j
        }
    }
    guard let n = Double(t[t.startIndex..<end]) else { return 0 }
    return n.isFinite ? n : 0
}
private func csvEffort(_ raw: String?, zeroRated: Bool) -> Double? {
    guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    let t = s.replacingOccurrences(of: ",", with: ".")
    guard let n = Double(t), n.isFinite, n >= 0 else { return nil }
    if n == 0 && !zeroRated { return nil }
    return min(10, (n * 100).rounded() / 100)
}
private let LB_TO_KG = 0.45359237
private let LB_PER_KG = 2.2046226218
private func csvRoundWeight(_ w: Double) -> Double { (w * 100).rounded() / 100 }
private func csvNumberString(_ v: Double?) -> String {
    guard let v, v.isFinite else { return "" }
    let r = (v * 1_000_000).rounded() / 1_000_000
    if r == r.rounded() && abs(r) < 1e15 { return String(Int(r)) }
    return String(r)
}
private func csvP2(_ n: Int) -> String { String(format: "%02d", n) }
private func csvSnake(_ key: String) -> String {
    var out = ""
    for ch in key { if ch.isUppercase { out += "_" + ch.lowercased() } else { out.append(ch) } }
    return out
}
private func csvCapWords(_ s: String) -> String {
    var out = "", cap = true
    for ch in s {
        if cap, ch.isLowercase { out.append(String(ch).uppercased()); cap = false }
        else { out.append(ch); cap = " (\\-/".contains(ch) }
    }
    return out
}
private func csvHevyNote(_ s: String) -> String {
    s.replacingOccurrences(of: "\\r\\n", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
}
private func csvFirstMatch(_ pattern: String, in text: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: []),
          let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
    var groups: [String] = []
    for i in 0..<match.numberOfRanges {
        guard let r = Range(match.range(at: i), in: text) else { groups.append(""); continue }
        groups.append(String(text[r]))
    }
    return groups
}
private func csvIsValidFileId(_ s: String) -> Bool {
    // /^[A-Za-z0-9][\w.-]{0,63}$/
    guard let m = csvFirstMatch(#"^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$"#, in: s) else { return false }
    return m[0] == s
}
private func csvIncline(_ v: Double) -> Double? {
    guard v.isFinite, v > 0 else { return nil }
    return min(40, max(0, (v / 0.5).rounded() * 0.5))
}
private func csvDayComponents(_ s: String) -> (Int, Int, Int)? {
    guard s.count == 10 else { return nil }
    let p = s.split(separator: "-").map { Int($0) }
    guard p.count == 3, let y = p[0], let m = p[1], let d = p[2] else { return nil }
    return (y, m, d)
}

// MARK: - The CSVTransfer enum

public enum CSVTransfer {

    // Exact header and column order from export-csv.js WORKOUT_COLUMNS.
    public static let workoutColumns: [String] = [
        "date", "start_time", "end_time", "workout", "workout_note", "exercise", "exercise_id", "body_part",
        "superset_id", "set", "set_type", "side", "weight", "unit", "reps", "rpe", "rir", "distance_km",
        "seconds", "incline", "note",
    ]

    public static let measurementFields: [CSVMeasurementField] = [
        .init("neck", "Neck", "Torso"), .init("shoulders", "Shoulders", "Torso"),
        .init("chest", "Chest", "Torso"), .init("waist", "Waist", "Torso"),
        .init("hips", "Hips", "Torso"), .init("abdomen", "Abdomen", "Torso", optional: true),
        .init("upperArmLeft", "Left upper arm", "Arms"), .init("upperArmRight", "Right upper arm", "Arms"),
        .init("forearmLeft", "Left forearm", "Arms"), .init("forearmRight", "Right forearm", "Arms"),
        .init("wristLeft", "Left wrist", "Arms", optional: true), .init("wristRight", "Right wrist", "Arms", optional: true),
        .init("thighLeft", "Left thigh", "Legs"), .init("thighRight", "Right thigh", "Legs"),
        .init("calfLeft", "Left calf", "Legs"), .init("calfRight", "Right calf", "Legs"),
        .init("ankleLeft", "Left ankle", "Legs", optional: true), .init("ankleRight", "Right ankle", "Legs", optional: true),
        .init("bodyFat", "Body fat", "Other", optional: true, percent: true),
    ]
    public static let customMeasurementUnits: [String] = ["cm", "in", "%", "kg", "lb", "none"]

    /// One CSV field, RFC 4180. A name starting with = + - @ (or a tab / CR) is a formula to a
    /// spreadsheet and came from someone else; prefix an apostrophe. Negative numbers are left alone.
    /// The value is quoted when it holds a comma, a quote, a line break, or leading/trailing space.
    public static func csvField(_ value: String?) -> String {
        guard let v = value else { return "" }
        var s = v
        if let first = s.first, "=+-@\t\r".contains(first), !csvFieldNegativeNumber(s) {
            s = "'" + s
        }
        let needsQuote = s.unicodeScalars.contains(where: { "\" ,\r\n".unicodeScalars.contains($0) })
            || (s.first?.isWhitespace == true || s.last?.isWhitespace == true)
        if needsQuote { return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        return s
    }
    private static func csvFieldNegativeNumber(_ s: String) -> Bool {
        var i = s.startIndex
        if s[i] == "-" { i = s.index(after: i); guard i < s.endIndex else { return false } }
        return s[i].isNumber
    }

    /// Drop the formula guard our own export added (import-csv.js `cell`, own header only).
    public static func dropFormulaGuard(_ value: String, own: Bool) -> String {
        guard own, value.count >= 2, value.first == "'",
              let second = value.dropFirst().first, "=+-@\t\r".contains(second) else { return value }
        return String(value.dropFirst())
    }

    public static func csvText(_ header: [String], _ rows: [[String]]) -> String {
        let lines = [csvLine(header)] + rows.map(csvLine)
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }
    public static func csvLine(_ cells: [String]) -> String { cells.map { csvField($0) }.joined(separator: ",") }

    /// A real CSV reader: quotes, embedded commas and newlines, doubled quotes, BOM, CRLF and a
    /// ';' delimiter chosen from the header. Blank lines are dropped (import-csv.js parseCSV).
    public static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let s = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let chars = Array(s.unicodeScalars)
        let sep = delimiter(of: chars)
        var i = 0
        func emitField() { row.append(field); field = "" }
        func emitRow() {
            emitField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
        }
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 }
                    else { quoted = false }
                } else { field.unicodeScalars.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == sep { emitField() }
            else if c == "\n" || c == "\r" {
                if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                emitRow()
            } else { field.unicodeScalars.append(c) }
            i += 1
        }
        emitRow()
        return rows
    }
    private static func delimiter(of chars: [Unicode.Scalar]) -> Unicode.Scalar {
        var head = "", inQuote = false
        for c in chars {
            if c == "\n" || c == "\r" { break }
            if c == "\"" { inQuote = !inQuote; continue }
            if !inQuote { head.unicodeScalars.append(c) }
        }
        return head.unicodeScalars.filter { $0 == ";" }.count > head.unicodeScalars.filter { $0 == "," }.count ? ";" : ","
    }

    /// Normalize a header: '#' reads as "no", punctuation becomes a space (import-csv.js `norm`).
    public static func norm(_ h: String) -> String {
        var out = "", pendingSpace = false
        for c in h.lowercased() {
            if c == "#" { if !out.isEmpty && !out.hasSuffix(" ") { out += " " }; out += "no "; pendingSpace = false }
            else if c.isLetter || c.isNumber { if pendingSpace && !out.isEmpty { out += " " }; out.append(c); pendingSpace = false }
            else { pendingSpace = true }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    public static let columnAliases: [(String, [String])] = [
        ("exercise", ["exercise", "exercise name", "exercise title"]),
        ("exerciseId", ["exercise id"]), ("date", ["date", "workout date"]),
        ("startTime", ["start time", "start date"]), ("endTime", ["end time"]),
        ("workoutNo", ["workout no"]), ("workoutName", ["workout name", "title", "workout"]),
        ("category", ["category", "body part", "muscle group", "muscle"]),
        ("weightKg", ["weight kg"]), ("weightLb", ["weight lbs", "weight lb"]), ("weight", ["weight"]),
        ("weightUnit", ["weight unit", "unit"]), ("reps", ["reps", "repetitions"]),
        ("rpe", ["rpe", "rpe rating"]), ("rir", ["rir", "reps in reserve"]),
        ("distanceKm", ["distance km"]), ("distanceM", ["distance meters", "distance m", "distance metres"]),
        ("distance", ["distance"]), ("distanceUnit", ["distance unit"]),
        ("incline", ["incline", "incline percent"]),
        ("seconds", ["seconds", "duration seconds", "set duration sec", "duration s"]),
        ("time", ["time", "duration"]), ("durationSec", ["duration sec", "duration secs"]),
        ("setType", ["set type"]), ("setNo", ["set", "set order", "set index"]), ("side", ["side"]),
        ("superset", ["superset id"]), ("workoutNote", ["workout notes", "workout note", "description"]),
        ("measurementType", ["measurement type"]), ("value", ["value"]),
        ("note", ["comment", "comments", "notes", "note", "exercise notes"]),
    ]

    public static func mapHeader(_ header: [String]) -> [String: Int] {
        var map: [String: Int] = [:]
        for (i, h) in header.enumerated() {
            let n = norm(h)
            for (field, names) in columnAliases where map[field] == nil {
                if names.contains(n) { map[field] = i; break }
            }
        }
        return map
    }

    public static func detectSource(_ header: [String]) -> String? {
        let h = Set(header.map(norm))
        if h.contains("exercise id") && h.contains("set type") { return "openGym" }
        if h.contains("exercise") && h.contains("est 1rm kg") { return "GymMane" }
        if h.contains("exercise title") && h.contains("set index") { return "Hevy" }
        if h.contains("exercise name") && h.contains("set order") { return "Strong" }
        if h.contains("exercise") && h.contains("kind") { return "FitNotes (iOS)" }
        if h.contains("exercise") && h.contains("weight unit") { return "FitNotes" }
        if h.contains("exercise") && h.contains("category") { return "FitNotes" }
        return nil
    }

    // MARK: - Exercise matching (import-csv.js wordsOf / matchExercise / ALIAS_EX)

    private static let synonyms: [(String, String)] = [
        ("bb", "barbell"), ("db", "dumbbell"), ("kb", "kettlebell"), ("ohp", "overhead press"),
        ("bw", "body weight"), ("bodyweight", "body weight"), ("smith machine", "smith"),
        ("machine", "lever"), ("ez bar", "ez barbell"), ("pull ups?", "pull up"),
        ("chin ups?", "chin up"), ("push ups?", "push up"), ("sit ups?", "sit up"),
        ("dips?", "dip"), ("raises?", "raise"), ("curls?", "curl"), ("presses", "press"),
        ("extensions?", "extension"), ("cables?", "cable"), ("seated", "seated"), ("assisted", "assisted"),
    ]
    private static let filler: Set<String> = ["the", "a", "with", "and", "v", "variation", "version", "pulley", "weighted"]

    public static func wordsOf(_ name: String) -> [String] {
        var k = name.lowercased()
            .replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "[", with: " ").replacingOccurrences(of: "]", with: " ")
        for (from, to) in synonyms {
            k = k.replacingOccurrences(of: #"\b"# + from + #"\b"#, with: to, options: .regularExpression)
        }
        return k.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !filler.contains($0) }
    }
    public static func keyOf(_ name: String) -> String { wordsOf(name).sorted().joined(separator: " ") }

    public static let aliasExercises: [String: String] = [
        "bench press": "0025", "barbell bench press": "0025", "flat bench press": "0025", "flat barbell bench press": "0025",
        "incline bench press": "0047", "decline bench press": "0033", "close grip bench press": "0030", "close-grip bench press": "0030",
        "squat": "0043", "back squat": "0043", "barbell squat": "0043", "front squat": "0042",
        "deadlift": "0032", "romanian deadlift": "0085", "rdl": "0085", "sumo deadlift": "0117",
        "lat pulldown": "2330", "lat pull down": "2330", "pulldown": "2330", "shrug": "0095", "shrugs": "0095",
        "overhead press": "0091", "military press": "0091", "shoulder press": "0091", "ohp": "0091",
        "barbell row": "0027", "bent over row": "0027", "bent-over row": "0027", "dumbbell row": "0292", "one arm dumbbell row": "0292",
        "leg curl": "0586", "lying leg curl": "0586", "seated leg curl": "0599", "leg press": "0739", "leg extension": "0585",
        "calf raise": "1372", "standing calf raise": "1372", "seated calf raise": "0088",
        "lateral raise": "0334", "side raise": "0334", "reverse fly": "0348", "rear delt fly": "0348",
        "bicep curl": "0294", "biceps curl": "0294", "dumbbell curl": "0294", "preacher curl": "0070", "barbell curl": "0031",
        "tricep pushdown": "0241", "triceps pushdown": "0241", "pushdown": "0241", "skullcrusher": "0060", "skull crusher": "0060", "lying triceps extension": "0061",
        "lunge": "0054", "lunges": "0054", "cable crossover": "1269", "cable cross over": "1269",
        "goblet squat": "1760", "dumbbell goblet squat": "1760", "kettlebell goblet squat": "0534",
        "treadmill": "3666", "treadmill walk": "3666", "treadmill run": "3666", "cycling": "2331",
        "cross trainer": "2331", "elliptical": "2141", "stationary bike": "2138", "exercise bike": "2138", "stepmill": "2311",
        "pallof press": "0979", "cable pallof press": "0979", "vertical pallof press": "1015", "cable core pallof press": "0979", "core pallof press": "0979",
        "bicep curl (dumbbell)": "0294", "bicep curl (cable)": "0868", "bicep curl (barbell)": "0031",
        "chest fly (dumbbell)": "0308", "chest fly (machine)": "0596", "butterfly (pec deck)": "0596",
        "incline chest fly (dumbbell)": "0319", "cable fly crossovers": "1269",
        "rear delt reverse fly (dumbbell)": "0383", "rear delt reverse fly (machine)": "0602",
        "chest supported reverse fly (dumbbell)": "0383", "bench press (smith machine)": "0748", "overhead press (smith machine)": "0766",
        "hack squat (machine)": "0743", "iso-lateral row (machine)": "0571", "seated cable row - bar grip": "0218", "reverse grip lat pulldown (cable)": "0673",
        "single arm lateral raise (cable)": "0192", "plate front raise": "0310", "back extension (weighted hyperextension)": "0573",
        "behind the back bicep wrist curl (barbell)": "0104", "face pull": "0203", "lu raises": "10858",
        "dumbbell squeeze press": "3681", "triceps kickback (dumbbell)": "0333", "single arm lat pulldown": "1204",
        "lateral band walks": "6607", "frog pumps (dumbbell)": "3182", "rear delt reverse fly (cable)": "0225",
        "single arm cross cable extension": "8614", "bayesian curl": "2656", "floor press (dumbbell)": "3668",
        "clamshell": "2461", "single leg romanian deadlift (dumbbell)": "1757", "jumping jack": "3220",
        "jumping jacks": "3220", "battle ropes": "0128", "stair machine (steps)": "2311", "stair machine": "2311",
    ]
    private static let aliasIndex: [String: String] = {
        var out: [String: String] = [:]
        for (k, v) in aliasExercises { out[wordsOf(k).sorted().joined(separator: " ")] = v }
        return out
    }()

    public static func matchExercise(_ name: String, catalogue: [CSVCatalogueExercise],
                                     hevyTitles: [String: String] = [:], source: String? = nil) -> String? {
        let w = wordsOf(name)
        guard !w.isEmpty else { return nil }
        let sorted = w.sorted().joined(separator: " ")
        if source == "Hevy", let id = hevyTitles[name.trimmingCharacters(in: .whitespaces).lowercased()],
           catalogue.contains(where: { $0.id == id }) { return id }
        if let aliased = aliasIndex[sorted], catalogue.contains(where: { $0.id == aliased }) { return aliased }
        var exact: String?
        var all: [(id: String, set: Set<String>, n: Int)] = []
        for e in catalogue {
            let words = wordsOf(e.name)
            if exact == nil && words.sorted().joined(separator: " ") == sorted { exact = e.id }
            all.append((e.id, Set(words), words.count))
        }
        if let exact { return exact }
        let q = Set(w)
        var best: String?, bestExtra = Int.max, ties = 0
        for c in all {
            guard q.isSubset(of: c.set) else { continue }
            let extra = c.n - q.count
            if extra > 2 { continue }
            if extra < bestExtra { best = c.id; bestExtra = extra; ties = 1 }
            else if extra == bestExtra { ties += 1 }
        }
        return ties == 1 ? best : nil
    }

    public static func bpFromName(_ raw: String) -> String? {
        let n = raw.lowercased()
            .replacingOccurrences(of: #"[-_/]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let rules: [(String, String)] = [
            (#"\b(wrist|forearm|forearms|reverse curl)\b"#, "lower arms"),
            (#"\b(leg curl|leg curls|hamstring curl|nordic)\b"#, "upper legs"),
            (#"\b(romanian|rdl|stiff leg|stiff legged|straight leg)\b.*\bdeadlifts?\b|\brdl\b"#, "upper legs"),
            (#"\b(curl|curls|bicep|biceps|tricep|triceps|skullcrusher|pushdown)\b"#, "upper arms"),
            (#"\bchest supported\b"#, "back"),
            (#"\b(bench|chest|pec|fly|flye|crossover|crossovers|dip)\b"#, "chest"),
            (#"\b(row|rows|pulldown|pullup|pull up|chin up|lat|lats|back|deadlift|deadlifts|shrug)\b"#, "back"),
            (#"\b(shoulder|delt|delts|overhead|lateral raise|front raise|face pull|press up)\b"#, "shoulders"),
            (#"\b(calf|calves)\b"#, "lower legs"),
            (#"\b(squat|lunge|leg|glute|hamstring|quad|hip thrust)\b"#, "upper legs"),
            (#"\b(ab|abs|core|plank|crunch|sit up|oblique|russian twist)\b"#, "waist"),
            (#"\b(run|running|jog|bike|cycling|rope|ropes|jump|jacks|burpee|sprint|treadmill|stair)\b"#, "cardio"),
            (#"\bneck\b"#, "neck"), (#"\bgrip\b"#, "lower arms"),
        ]
        for (pattern, bp) in rules where n.range(of: pattern, options: .regularExpression) != nil { return bp }
        return nil
    }

    public static let categoryBodyParts: [String: String] = [
        "chest": "chest", "back": "back", "lats": "back", "shoulders": "shoulders", "delts": "shoulders",
        "legs": "upper legs", "quads": "upper legs", "hamstrings": "upper legs", "glutes": "upper legs",
        "calves": "lower legs", "abs": "waist", "core": "waist", "obliques": "waist",
        "arms": "upper arms", "biceps": "upper arms", "triceps": "upper arms", "forearms": "lower arms",
        "cardio": "cardio", "full body": "upper legs", "olympic": "upper legs", "neck": "neck",
        "upper legs": "upper legs", "lower legs": "lower legs", "upper arms": "upper arms",
        "lower arms": "lower arms", "waist": "waist",
    ]

    // MARK: - Date parsing (import-csv.js parseWhen / monthOf / calendarDay)

    private static let months: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "may": 5, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "oct": 10, "nov": 11, "dec": 12,
        "janv": 1, "fevr": 2, "mars": 3, "avri": 4, "avr": 4, "mai": 5, "juin": 6, "juil": 7, "aout": 8,
        "sept": 9, "octo": 10, "nove": 11, "dece": 12, "ene": 1, "fev": 2, "abr": 4, "ago": 8, "set": 9, "out": 10, "dic": 12,
        "mrz": 3, "mei": 5, "okt": 10, "dez": 12, "maart": 3, "mrt": 3, "gen": 1, "mag": 5, "giu": 6, "lug": 7, "ott": 10,
    ]
    private static func monthOf(_ word: String) -> Int? {
        let k = word.folding(options: .diacriticInsensitive, locale: nil).lowercased()
        return months[k] ?? months[String(k.prefix(4))] ?? months[String(k.prefix(3))]
    }

    public static func daysBetween(_ a: String, _ b: String) -> Int {
        guard let da = csvDayComponents(a), let db = csvDayComponents(b) else { return 0 }
        var c = DateComponents(); c.calendar = Calendar(identifier: .gregorian); c.year = da.0; c.month = da.1; c.day = da.2; c.timeZone = TimeZone(secondsFromGMT: 0)
        var d = DateComponents(); d.calendar = Calendar(identifier: .gregorian); d.year = db.0; d.month = db.1; d.day = db.2; d.timeZone = TimeZone(secondsFromGMT: 0)
        guard let from = c.date, let to = d.date else { return 0 }
        let n = Int(to.timeIntervalSince(from) / 86400)
        return n > 0 && n < 2 ? n : 0
    }

    public static func parseWhen(_ raw: String, now: Date = Date()) -> CSVWhen? {
        let v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { return nil }
        if let m = csvFirstMatch(#"^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[T ](\d{1,2}):(\d{2}))?"#, in: v) {
            return calendarDay(m[1], m[2], m[3], opt(m, 4), opt(m, 5), now: now)
        }
        if let m = csvFirstMatch(#"^(\d{1,2})\s+([\p{L}]{3,})\.?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#, in: v),
           let mon = monthOf(m[2]) {
            return calendarDay(m[3], String(mon), m[1], opt(m, 4), opt(m, 5), now: now)
        }
        if let m = csvFirstMatch(#"^([\p{L}]{3,})\.?\s+(\d{1,2}),?\s+(\d{4})(?:,?\s+(\d{1,2}):(\d{2}))?"#, in: v),
           let mon = monthOf(m[1]) {
            return calendarDay(m[3], String(mon), m[2], opt(m, 4), opt(m, 5), now: now)
        }
        if let m = csvFirstMatch(#"^(\d{1,2})[/.](\d{1,2})[/.](\d{4})(?:[, ]+(\d{1,2}):(\d{2}))?"#, in: v) {
            let a = Int(m[1]) ?? 0, b = Int(m[2]) ?? 0
            let day = a > 12 ? m[1] : b > 12 ? m[2] : m[1]
            let mon = day == m[1] ? m[2] : m[1]
            return calendarDay(m[3], mon, day, opt(m, 4), opt(m, 5), now: now)
        }
        return nil
    }
    private static func opt(_ m: [String], _ i: Int) -> String? { i < m.count && !m[i].isEmpty ? m[i] : nil }
    private static func calendarDay(_ y: String, _ mo: String, _ d: String, _ h: String?, _ mi: String?, now: Date) -> CSVWhen? {
        guard let year = Int(y), let month = Int(mo), let day = Int(d) else { return nil }
        var comps = DateComponents(); comps.calendar = Calendar(identifier: .gregorian)
        comps.year = year; comps.month = month; comps.day = day
        comps.timeZone = TimeZone(secondsFromGMT: 0)
        guard let date = comps.date, year >= 1900 else { return nil }
        let dc = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: date)
        guard dc.year == year, dc.month == month, dc.day == day else { return nil }
        if let h, let mi { guard let hh = Int(h), let mm = Int(mi), hh <= 23, mm <= 59 else { return nil } }
        let tomorrow = Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: now) ?? now
        guard date <= tomorrow else { return nil }
        let ms: Int? = {
            guard let h, let mi, let hh = Int(h), let mm = Int(mi) else { return nil }
            return hh * 3_600_000 + mm * 60_000
        }()
        return CSVWhen(day: "\(y)-\(csvP2(month))-\(csvP2(day))", milliseconds: ms)
    }

    public static func toMinutes(_ raw: String?) -> Double {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return 0 }
        if s.contains(":") {
            let p = s.split(separator: ":").map { Int($0) ?? 0 }
            let sec = p.count == 3 ? p[0] * 3600 + p[1] * 60 + p[2] : p[0] * 60 + (p.count > 1 ? p[1] : 0)
            return (Double(sec) / 60 * 10).rounded() / 10
        }
        let h = csvFirstMatch(#"(\d+)\s*h"#, in: s), m = csvFirstMatch(#"(\d+)\s*m"#, in: s)
        if h != nil || m != nil {
            return (h.flatMap { Double($0[1]) }.map { $0 * 60 } ?? 0) + (m.flatMap { Double($0[1]) } ?? 0)
        }
        return (csvNum(s) * 10).rounded() / 10
    }
    private static let kmFactors: [String: Double] = ["m": 0.001, "km": 1, "cm": 0.00001, "in": 0.0000254, "ft": 0.0003048, "yd": 0.0009144, "mi": 1.609344]
    public static func toKm(_ value: String?, unit: String?) -> Double {
        let factor = kmFactors[(unit ?? "km").lowercased().trimmingCharacters(in: .whitespaces)] ?? 1
        return csvNum(value) * factor
    }

    // MARK: - Workout CSV export (export-csv.js workoutRows / workoutsCSV / csvCounts)

    private static func workoutDay(_ w: CSVExportWorkout) -> String? {
        if w.d.count == 10, csvDayComponents(w.d) != nil { return w.d }
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: w.start / 1000))
        guard let y = c.year, let m = c.month, let d = c.day else { return nil }
        return "\(y)-\(csvP2(m))-\(csvP2(d))"
    }
    private static func inRange(_ day: String?, from: String?, to: String?) -> Bool {
        guard let day else { return false }
        return (from == nil || day >= from!) && (to == nil || day <= to!)
    }
    private static func stamp(_ ms: Double) -> String {
        guard ms.isFinite, ms != 0 else { return "" }
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: Date(timeIntervalSince1970: ms / 1000))
        guard let y = c.year, let m = c.month, let d = c.day, let h = c.hour, let mi = c.minute else { return "" }
        return "\(y)-\(csvP2(m))-\(csvP2(d)) \(csvP2(h)):\(csvP2(mi))"
    }
    private static func distanceKm(_ s: CSVExportSet) -> String {
        let min = s.min ?? 0, speed = s.speed ?? 0
        let km = speed * min / 60
        guard km > 0 else { return "0" }
        let target = (speed * 100).rounded()
        for d in 2..<6 {
            let r = csvRound(km, Double(d))
            if (r / (min / 60) * 100).rounded() == target { return csvNumberString(r) }
        }
        return csvNumberString(csvRound(km, 6))
    }
    private static func exerciseName(_ state: CSVExportState, id: String) -> (bp: String?, name: String) {
        if let mine = state.customEx.first(where: { $0.id == id }) { return (mine.bp, mine.n) }
        if let ex = state.catalogue.first(where: { $0.id == id }) { return (ex.bp, csvCapWords(ex.name)) }
        return (nil, id)
    }

    /// Rows of the workout file, one per completed set. `from`/`to` limit it to a stretch of days.
    public static func workoutRows(_ state: CSVExportState, from: String? = nil, to: String? = nil) -> [[String]] {
        let unit = state.unit == "lb" ? "lb" : "kg"
        let workouts = state.workouts
            .filter { inRange(workoutDay($0), from: from, to: to) }
            .sorted { a, b in
                let da = workoutDay(a) ?? "", db = workoutDay(b) ?? ""
                return da == db ? a.start < b.start : da < db
            }
        var rows: [[String]] = []
        for w in workouts {
            let day = workoutDay(w) ?? ""
            var groups: [String: Int] = [:]
            let head = [day, stamp(w.start), w.end > w.start ? stamp(w.end) : "", w.name, w.note ?? ""]
            for e in w.entries {
                let ex = exerciseName(state, id: e.id)
                if let sg = e.sg, groups[sg] == nil { groups[sg] = groups.count + 1 }
                let exCells = [ex.name, e.id, ex.bp ?? "", e.sg.flatMap { groups[$0] }.map { csvNumberString(Double($0)) } ?? ""]
                var no = 0, noteLeft = e.note ?? ""
                func push(_ cells: [String]) { rows.append(head + exCells + cells + [noteLeft]); noteLeft = "" }
                for s in e.sets {
                    let cardio = !(s.r ?? 0 > 0) && ((s.min ?? 0 > 0) || (s.speed ?? 0 > 0))
                    let completed = s.sides != nil
                        ? (s.sides?["L"]?.done == true || s.sides?["R"]?.done == true)
                        : s.done
                    guard completed else { continue }
                    no += 1
                    let warmup = s.phase == "warmup" || s.phase == "warm-up" || s.phase == "warm_up"
                    let failure = s.failure == true && !warmup
                    let type = warmup ? "warmup" : failure ? "failure" : "normal"
                    if cardio {
                        push([csvNumberString(Double(no)), type, "", "", unit, "", "", "", distanceKm(s),
                              csvNumberString((s.min ?? 0) * 60), s.incline.map(csvNumberString) ?? ""])
                        continue
                    }
                    func one(_ xw: Double?, _ xr: Double?, _ xsec: Double?, _ xrpe: Double?, _ xrir: Double?,
                             _ xdrops: [CSVDrop]?, _ side: String) {
                        let timed = (xsec ?? 0) > 0 && !(xr ?? 0 > 0)
                        push([csvNumberString(Double(no)), type, side, csvNumberString(xw ?? 0), unit,
                              timed ? "" : csvNumberString(xr ?? 0),
                              xrpe.map(csvNumberString) ?? "", xrir.map(csvNumberString) ?? "", "",
                              timed ? csvNumberString(xsec ?? 0) : "", ""])
                        for d in xdrops ?? [] {
                            push([csvNumberString(Double(no)), "drop", side, csvNumberString(d.w ?? 0), unit,
                                  csvNumberString(d.r ?? 0), "", "", "", "", ""])
                        }
                    }
                    if let sides = s.sides {
                        for side in ["L", "R"] {
                            let h = sides[side]
                            guard h?.done == true else { continue }
                            one(h?.w, h?.r, s.sec, h?.rpe, h?.rir, h?.drops, side)
                        }
                    } else {
                        one(s.w, s.r, s.sec, s.rpe, s.rir, s.type == "dropset" ? s.drops : nil, "")
                    }
                }
            }
        }
        return rows
    }
    public static func workoutsCSV(_ state: CSVExportState, from: String? = nil, to: String? = nil) -> String {
        csvText(workoutColumns, workoutRows(state, from: from, to: to))
    }
    public static func csvCounts(_ state: CSVExportState, from: String? = nil, to: String? = nil) -> CSVCounts {
        CSVCounts(
            workouts: state.workouts.filter { inRange(workoutDay($0), from: from, to: to) }.count,
            sets: workoutRows(state, from: from, to: to).count,
            weighIns: state.bodyweight.filter { inRange($0.d, from: from, to: to) && ($0.w ?? 0) > 0 }.count,
            measurements: state.measurements.filter { inRange($0.d, from: from, to: to) }.count
        )
    }

    // MARK: - Measurement column helpers (measurements.js CSV half)

    public static func builtinCsvColumn(_ f: CSVMeasurementField) -> String {
        f.percent ? "body_fat_percent" : csvSnake(f.key) + "_cm"
    }
    public static func customCsvColumn(name: String, unit: String?) -> String {
        if unit == "none" { return name }
        let u = (customMeasurementUnits.contains(unit ?? "") ? unit : nil) ?? "cm"
        return "\(name) (\(u))"
    }
    public static func parseCustomCsvColumn(_ header: String) -> CSVCustomColumn {
        let h = header.trimmingCharacters(in: .whitespaces)
        if let m = csvFirstMatch(#"^(.*\S)\s*\((cm|in|%|kg|lb)\)$"#, in: h) {
            return CSVCustomColumn(name: m[1], unit: m[2])
        }
        return CSVCustomColumn(name: h, unit: "none")
    }
    public static func fromCsvUnit(_ v: Double, unit: String?) -> Double {
        unit == "in" ? v * 2.54 : unit == "lb" ? v / LB_PER_KG : v
    }
    public static func unitKind(_ unit: String?) -> String {
        switch unit {
        case "%": return "percent"
        case "none": return "none"
        case "kg", "lb": return "mass"
        default: return "length"
        }
    }
    public static func sameMeasurementKind(_ a: String?, _ b: String?) -> Bool { unitKind(a) == unitKind(b) }
    public static func customDisplayValue(_ value: Double, unit: String?) -> Double {
        guard let u = unit, customMeasurementUnits.contains(u) else { return value }
        if u == "lb" { return csvRound(value * LB_PER_KG, 1) }
        if u == "in" { return csvRound(value / 2.54, 1) }
        return value
    }
    public static func validMeasurement(_ value: Double?, unit: String?) -> Double? {
        guard let v = value, v.isFinite else { return nil }
        let ok: Bool
        switch unit {
        case "%": ok = v >= 0 && v <= 100
        case "none": ok = v >= 0
        default: ok = v > 0
        }
        guard ok else { return nil }
        return (unit == "kg" || unit == "lb") ? csvRound(v, 3) : csvRound(v, 1)
    }

    // MARK: - Body CSV export (export-csv.js bodyCSV)

    public static func bodyCSV(_ state: CSVExportState, from: String? = nil, to: String? = nil) -> String {
        let unit = state.unit == "lb" ? "lb" : "kg"
        struct Day { var w: Double?, m: CSVExportMeasurement? }
        var days: [String: Day] = [:]
        func at(_ d: String) -> Day {
            if days[d] == nil { days[d] = Day(w: nil, m: nil) }
            return days[d]!
        }
        for b in state.bodyweight where inRange(b.d, from: from, to: to) && (b.w ?? 0) > 0 {
            var v = at(b.d); v.w = b.w; days[b.d] = v
        }
        for m in state.measurements where inRange(m.d, from: from, to: to) {
            var v = at(m.d); v.m = m; days[m.d] = v
        }
        let fields = measurementFields.filter { f in days.values.contains { $0.m?.builtin[f.key] != nil } }
        let defs: [String: CSVExportCustomMeasurement] = Dictionary(
            state.customMeasurements.filter { !$0.id.isEmpty }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var custom: [(id: String, name: String, unit: String?)] = []
        var seen = Set<String>()
        for v in days.values {
            for o in v.m?.other ?? [] {
                guard !o.id.isEmpty, o.value != nil, !seen.contains(o.id) else { continue }
                seen.insert(o.id)
                let def = defs[o.id]
                custom.append((o.id, def?.name ?? o.name ?? "Other", def?.unit ?? o.unit))
            }
        }
        let header = ["date", "weight_" + unit] + fields.map(builtinCsvColumn)
            + custom.map { customCsvColumn(name: $0.name, unit: $0.unit) }
        let rows = days.keys.sorted().map { d -> [String] in
            let v = days[d]!
            let builtins = fields.map { f -> String in (v.m?.builtin[f.key]).map(csvNumberString) ?? "" }
            let customs = custom.map { c -> String in
                guard let o = v.m?.other.first(where: { $0.id == c.id }), let value = o.value else { return "" }
                return csvNumberString(customDisplayValue(value, unit: c.unit))
            }
            return [d, v.w.map(csvNumberString) ?? ""] + builtins + customs
        }
        return csvText(header, rows)
    }

    // MARK: - Import ids and custom-exercise lookup

    /// Deterministic id from what is imported, not at random (import-csv.js importId, cyrb53).
    public static func importId(_ prefix: String, _ text: String) -> String {
        var h1: UInt32 = 0xdeadbeef, h2: UInt32 = 0x41c6ce57
        for unit in text.utf16 {
            let ch = UInt32(unit)
            h1 = (h1 ^ ch) &* 2654435761
            h2 = (h2 ^ ch) &* 1597334677
        }
        h1 = ((h1 ^ (h1 >> 16)) &* 2246822507) ^ ((h2 ^ (h2 >> 13)) &* 3266489909)
        h2 = ((h2 ^ (h2 >> 16)) &* 2246822507) ^ ((h1 ^ (h1 >> 13)) &* 3266489909)
        let value = UInt64(4294967296) * UInt64(h2 & 2097151) + UInt64(h1)
        return prefix + String(value, radix: 36)
    }
    private static func nameKey(_ n: String) -> String {
        n.lowercased().split(whereSeparator: { $0 == " " }).filter { !$0.isEmpty }.joined(separator: " ")
    }
    public static func priorCustom(_ customEx: [CSVCustomExercise], id: String, name: String) -> CSVCustomExercise? {
        let list = customEx.filter { !$0.id.isEmpty }
        return list.first { $0.id == id } ?? list.first { nameKey($0.name) == nameKey(name) }
    }
    private static func isWarmup(_ s: CSVSet) -> Bool { s.phase == "warmup" }
    private static func completedVolume(_ s: CSVSet) -> Double {
        if let sides = s.sides { return (sides["L"].map(completedVolume) ?? 0) + (sides["R"].map(completedVolume) ?? 0) }
        guard s.done else { return 0 }
        return (s.w ?? 0) * (s.r ?? 0) + (s.drops ?? []).reduce(0) { $0 + ($1.w ?? 0) * ($1.r ?? 0) }
    }
    private static func syncSideAggregate(_ row: inout CSVSet) {
        guard let sides = row.sides, let l = sides["L"], let r = sides["R"] else { return }
        row.w = max(l.w ?? 0, r.w ?? 0); row.r = (l.r ?? 0) + (r.r ?? 0); row.done = l.done && r.done
        let rirs = [l.rir, r.rir].compactMap { $0 }, rpes = [l.rpe, r.rpe].compactMap { $0 }
        row.rir = rirs.isEmpty ? nil : rirs.min()
        row.rpe = rpes.isEmpty ? nil : rpes.max()
    }

    private static let MAX_KG = 2000.0, MAX_REPS = 1000.0, MAX_KM = 1000.0, MAX_BODY_KG = 650.0

    /// Read an export into workouts WITHOUT touching state. Bad rows are counted in `skipped`.
    public static func parseWorkoutCSV(
        _ text: String, unit: String = "kg", customEx: [CSVCustomExercise] = [],
        catalogue: [CSVCatalogueExercise] = [], hevyTitles: [String: String] = [:],
        isCardio: (String) -> Bool = { _ in false }, now: Date = Date()
    ) throws -> CSVWorkoutResult {
        let rows = parseCSV(text)
        guard rows.count >= 2 else { throw CSVTransferError.empty }
        var map = mapHeader(rows[0])
        let source = detectSource(rows[0])
        let own = source == "openGym"
        let dateCol: String? = map["date"] != nil ? "date" : map["startTime"] != nil ? "startTime" : nil
        guard dateCol != nil, map["exercise"] != nil else {
            throw CSVTransferError.unrecognised(GymLocalization.string("缺少日期或动作名称列"))
        }
        var workoutDurationIdx: Int? = nil, workoutDurationSecIdx: Int? = nil
        if source == "Strong", let idx = map["time"] { workoutDurationIdx = idx; map.removeValue(forKey: "time") }
        if let d = map["durationSec"] {
            if source == "Strong" { workoutDurationSecIdx = d }
            else if map["seconds"] == nil { map["seconds"] = d }
            map.removeValue(forKey: "durationSec")
        }
        let catalogueIDs = Set(catalogue.map(\.id))
        let prototypeNames: Set<String> = ["constructor", "__proto__", "tostring", "valueof", "hasownproperty", "prototype"]

        func cell(_ r: [String], _ f: String) -> String {
            guard let i = map[f], i < r.count else { return "" }
            let v = r[i].trimmingCharacters(in: .whitespacesAndNewlines)
            return own ? dropFormulaGuard(v, own: own) : v
        }
        func col(_ r: [String], _ key: String) -> String {
            guard let i = map[key], i < r.count else { return "" }
            return r[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var resolved: [String: String?] = [:]
        var days: [String: CSVDayBuild] = [:]
        var created: [String: CSVCustomExercise] = [:]
        var unmatched = Set<String>()
        var sets = 0, skipped = 0, warmups = 0, rpeSets = 0, rirSets = 0
        var sawLb = false, sawKg = false

        for r in rows.dropFirst() {
            let name = cell(r, "exercise")
            guard !name.isEmpty, var when = parseWhen(col(r, dateCol!), now: now) else { skipped += 1; continue }
            if own, map["startTime"] != nil, let st = parseWhen(col(r, "startTime"), now: now), let t = st.milliseconds {
                when = CSVWhen(day: when.day, milliseconds: t)
            }
            var w = 0.0, rowUnit = ""
            let kgCell = col(r, "weightKg"), lbCell = col(r, "weightLb")
            if map["weightKg"] != nil, !kgCell.isEmpty { w = csvNum(kgCell); rowUnit = "kg" }
            else if map["weightLb"] != nil, !lbCell.isEmpty { w = csvNum(lbCell); rowUnit = "lb" }
            else {
                w = csvNum(cell(r, "weight"))
                let u = cell(r, "weightUnit").lowercased()
                rowUnit = u.hasPrefix("lb") ? "lb" : u.hasPrefix("kg") ? "kg" : ""
            }
            if rowUnit == "lb" { sawLb = true }
            if rowUnit == "kg" { sawKg = true }
            let reps = csvNum(cell(r, "reps")).rounded()
            let secs = csvNum(cell(r, "seconds"))
            let setNoteRaw = cell(r, "note")
            let setNote = source == "Hevy" ? csvHevyNote(setNoteRaw) : setNoteRaw
            let mins = secs > 0 ? csvRound(secs / 60, own ? 2 : 1) : toMinutes(cell(r, "time"))
            let km: Double
            if map["distanceKm"] != nil, !col(r, "distanceKm").isEmpty { km = csvNum(col(r, "distanceKm")) }
            else if map["distanceM"] != nil, !col(r, "distanceM").isEmpty { km = toKm(col(r, "distanceM"), unit: "m") }
            else { km = toKm(cell(r, "distance"), unit: cell(r, "distanceUnit")) }
            if w == 0 && reps == 0 && mins == 0 && km == 0 { skipped += 1; continue }
            let maxW = rowUnit == "lb" || (rowUnit.isEmpty && unit == "lb") ? MAX_KG / LB_TO_KG : MAX_KG
            if w < 0 || reps < 0 || secs < 0 || mins < 0 || km < 0 || w > maxW || reps > MAX_REPS || mins > 24 * 60 || km > MAX_KM {
                skipped += 1; continue
            }
            let setType = cell(r, "setType")
            let warmup = setType.range(of: "warm", options: .caseInsensitive) != nil
            if warmup { warmups += 1 }

            let rawId = own ? cell(r, "exerciseId") : ""
            let fileId = csvIsValidFileId(rawId) && !prototypeNames.contains(rawId.lowercased()) ? rawId : ""
            let key = fileId.isEmpty ? keyOf(name) : "id:" + fileId
            let exact = fileId.isEmpty ? name.trimmingCharacters(in: .whitespaces).lowercased() : fileId
            let id: String?
            if let cached = resolved[exact] { id = cached }
            else {
                var value: String? = nil
                if !fileId.isEmpty, catalogueIDs.contains(fileId) { value = fileId }
                else {
                    let mine = priorCustom(customEx, id: fileId.isEmpty ? importId("im", (source ?? "") + "|" + name.lowercased()) : fileId, name: name)
                    if let mine { value = mine.id }
                    else if fileId.isEmpty { value = matchExercise(name, catalogue: catalogue, hevyTitles: hevyTitles, source: source) }
                }
                resolved[exact] = value
                id = value
            }
            var usedId = id ?? ""
            if id == nil {
                if created[key] == nil {
                    let categoryBP = categoryBodyParts[cell(r, "category").lowercased()]
                    let nameBP = bpFromName(name.lowercased())
                    let bp = categoryBP ?? (km > 0 ? "cardio" : nil)
                        ?? (mins > 0 && reps == 0 ? (secs > 0 ? nameBP : nil) ?? "cardio" : nil)
                        ?? nameBP ?? "upper legs"
                    created[key] = CSVCustomExercise(
                        id: fileId.isEmpty ? importId("im", (source ?? "") + "|" + name.lowercased()) : fileId,
                        name: own ? name : name.lowercased(), bp: bp)
                    unmatched.insert(name)
                }
                usedId = created[key]!.id
            }

            let nameBP = bpFromName(name.lowercased())
            let exCardio = isCardio(usedId) || created[key]?.bp == "cardio" || nameBP == "cardio"
            let ownCardio = own && !col(r, "distanceKm").isEmpty
            let timed = own ? secs > 0 && reps == 0 && !ownCardio
                : secs > 0 && km == 0 && reps == 0 && !exCardio && (source == "Strong" || nameBP != nil)
            let isCardioSet = own ? ownCardio && !timed : !timed && (km > 0 || mins > 0) && reps == 0

            var set = CSVSet()
            set.u = rowUnit.isEmpty ? nil : rowUnit
            set.phase = warmup ? "warmup" : nil
            if timed { set.sec = secs.rounded(); set.w = w }
            else if isCardioSet {
                set.min = mins
                set.speed = mins > 0 ? csvRound(km / (mins / 60), own ? 2 : 1) : 0
                if let inc = csvIncline(csvNum(cell(r, "incline"))) { set.incline = inc }
            } else { set.w = w; set.r = reps }
            if !warmup && !isCardioSet, ["f", "fail", "failure"].contains(setType.lowercased()) { set.failure = true }
            if !isCardioSet && !timed {
                if let rir = csvEffort(cell(r, "rir"), zeroRated: true) { set.rir = rir; rirSets += 1 }
                else if let rpe = csvEffort(cell(r, "rpe"), zeroRated: false) { set.rpe = rpe; rpeSets += 1 }
            }

            let workoutName = cell(r, "workoutName")
            let sessionKey = (source == "Strong" || source == "Hevy" || own) && when.milliseconds != nil
                ? when.day + "|" + String(when.milliseconds!) + "|" + workoutName : when.day
            if days[sessionKey] == nil {
                days[sessionKey] = CSVDayBuild(d: when.day, start: when.milliseconds, end: nil, name: workoutName, note: nil)
            }
            var day = days[sessionKey]!
            if day.name.isEmpty { day.name = workoutName }
            if day.note == nil {
                let n = cell(r, "workoutNote")
                day.note = source == "Hevy" ? csvHevyNote(n) : n
            }
            let endTime = col(r, "endTime")
            if map["endTime"] != nil, !endTime.isEmpty, let e = parseWhen(endTime, now: now), let et = e.milliseconds {
                day.end = Double(et) + Double(daysBetween(when.day, e.day)) * 86_400_000
            } else if day.end == nil, workoutDurationIdx != nil || workoutDurationSecIdx != nil {
                func raw(_ idx: Int?) -> String { idx.flatMap { $0 < r.count ? r[$0] : nil } ?? "" }
                let len = workoutDurationSecIdx != nil ? csvNum(raw(workoutDurationSecIdx)) / 60
                    : toMinutes(raw(workoutDurationIdx))
                if len > 0 { day.end = Double(day.start ?? 18 * 3_600_000) + (len * 60_000).rounded() }
            }
            if day.entries[usedId] == nil {
                day.entries[usedId] = CSVEntryBuild(id: usedId)
                day.order.append(usedId)
            }
            var entry = day.entries[usedId]!

            let side = own ? cell(r, "side").uppercased() : ""
            let setNo = cell(r, "setNo")
            // A drop is a row of its own in our file, under the set it belongs to (and its side).
            if own, setType.lowercased() == "drop", !isCardioSet, !timed, !entry.sets.isEmpty {
                var prev = entry.sets[entry.sets.count - 1]
                var drop = CSVSet(); drop.w = w; drop.r = reps
                if (side == "L" || side == "R"), var half = prev.sides?[side] {
                    half.drops = (half.drops ?? []) + [drop]
                    prev.sides?[side] = half
                } else {
                    prev.type = "dropset"
                    prev.drops = (prev.drops ?? []) + [drop]
                }
                entry.sets[entry.sets.count - 1] = prev
                day.entries[usedId] = entry
                days[sessionKey] = day
                continue
            }
            if own, (side == "L" || side == "R"), !isCardioSet, !timed {
                var half = CSVSet(); half.w = w; half.r = reps; half.done = true
                half.rir = set.rir; half.rpe = set.rpe
                if entry.pendingNo == setNo, !entry.pendingSides.contains(side), !entry.sets.isEmpty {
                    var prev = entry.sets[entry.sets.count - 1]
                    prev.sides?[side] = half
                    entry.pendingSides.insert(side)
                    entry.sets[entry.sets.count - 1] = prev
                } else {
                    var blank = CSVSet(); blank.w = 0; blank.r = 0; blank.done = false
                    var row = CSVSet(); row.done = true; row.u = rowUnit.isEmpty ? nil : rowUnit
                    row.sides = ["L": blank, "R": blank]
                    row.sides?[side] = half
                    row.phase = set.phase; row.failure = set.failure
                    entry.sets.append(row)
                    entry.pendingNo = setNo; entry.pendingSides = [side]
                }
            } else {
                entry.sets.append(set)
                entry.pendingNo = nil; entry.pendingSides = []
            }
            if !setNote.isEmpty, !entry.notes.contains(setNote) { entry.notes.append(setNote) }
            let ss = cell(r, "superset")
            if !ss.isEmpty, entry.sg == nil {
                if day.groups[ss] == nil { day.groups[ss] = importId("is", sessionKey + "|" + ss) }
                entry.sg = day.groups[ss]
            }
            day.entries[usedId] = entry
            days[sessionKey] = day
            sets += 1
        }

        // lb -> kg only where a row disagrees with the profile; per row, since a file can mix units.
        let fileUnit = sawLb && !sawKg ? "lb" : sawKg && !sawLb ? "kg" : ""
        let mixedUnits = sawLb && sawKg
        func convRow(_ w: Double, _ u: String?) -> Double {
            let src = u ?? fileUnit
            if src.isEmpty || src == unit { return w }
            return src == "lb" ? csvRoundWeight(w * LB_TO_KG) : csvRoundWeight(w / LB_TO_KG)
        }
        func convSet(_ s: CSVSet) -> CSVSet {
            var out = s
            if let sides = out.sides {
                var next: [String: CSVSet] = [:]
                for (k, v) in sides {
                    var h = v
                    h.w = convRow(v.w ?? 0, s.u)
                    h.drops = v.drops?.map { d -> CSVSet in var x = d; x.w = convRow(d.w ?? 0, s.u); return x }
                    next[k] = h
                }
                out.sides = next
                syncSideAggregate(&out)
            } else {
                if out.w != nil { out.w = convRow(out.w ?? 0, s.u) }
                out.drops = out.drops?.map { d -> CSVSet in var x = d; x.w = convRow(d.w ?? 0, s.u); return x }
            }
            out.u = nil
            return out
        }
        let converted = (!fileUnit.isEmpty && fileUnit != unit) || mixedUnits

        // By day, and within a day by start, the order the history keeps.
        let sortedDays = days.values.sorted { a, b in a.d == b.d ? (a.start ?? 0) < (b.start ?? 0) : a.d < b.d }
        let dates = sortedDays.map(\.d)
        var workouts: [CSVWorkout] = []
        for day in sortedDays {
            var entries: [CSVEntry] = []
            var vol = 0.0
            for id in day.order {
                let build = day.entries[id]!
                let sets = build.sets.map(convSet)
                let mx = sets.filter { !isWarmup($0) }.map { $0.w ?? 0 }.max() ?? 0
                let note = build.notes.joined(separator: " \u{00B7} ")
                entries.append(CSVEntry(id: id, sets: sets, note: note.isEmpty ? nil : String(note.prefix(280)),
                                        sg: build.sg, topW: mx > 0 ? mx : nil))
                vol += sets.reduce(0) { $0 + (isWarmup($1) ? 0 : completedVolume($1)) }
            }
            // A superset needs a neighbour sharing its tag.
            for i in entries.indices where entries[i].sg != nil {
                let tag = entries[i].sg
                if (i == 0 || entries[i - 1].sg != tag) && (i + 1 == entries.count || entries[i + 1].sg != tag) {
                    entries[i].sg = nil
                }
            }
            let base = dayStart(day.d) ?? 0
            let start = base + Double(day.start ?? 18 * 3_600_000)
            let end = day.end.map { base + $0 } ?? start
            let name = day.name.isEmpty ? "Imported" : day.name
            let id = importId("iw", stableKey(day, entries))
            workouts.append(CSVWorkout(id: id, day: day.d, start: start, end: max(end, start), name: name,
                                       note: day.note, entries: entries, vol: vol))
        }
        return CSVWorkoutResult(
            source: source, own: own, workouts: workouts, customExercises: Array(created.values),
            sets: sets, skipped: skipped, warmups: warmups, rpeSets: rpeSets, rirSets: rirSets,
            created: created.count, fileUnit: fileUnit, mixedUnits: mixedUnits, converted: converted,
            from: dates.first, to: dates.last, unmatchedNames: unmatched.sorted())
    }
    private static func dayStart(_ d: String) -> Double? {
        guard let c = csvDayComponents(d) else { return nil }
        var comps = DateComponents(); comps.year = c.0; comps.month = c.1; comps.day = c.2
        comps.calendar = Calendar(identifier: .gregorian)
        return comps.date.map { $0.timeIntervalSince1970 * 1000 }
    }
    private static func stableKey(_ day: CSVDayBuild, _ entries: [CSVEntry]) -> String {
        // Deterministic: source, day, start, name and every entry's id and sets (not random ids).
        var parts = [day.d, String(day.start ?? 0), day.name]
        for e in entries {
            parts.append(e.id)
            for s in e.sets {
                parts.append([csvNumberString(s.w), csvNumberString(s.r), csvNumberString(s.min),
                              csvNumberString(s.sec), csvNumberString(s.speed)].joined(separator: ":"))
            }
        }
        return parts.joined(separator: "|")
    }

    // MARK: - Body-weight CSV / Apple Health (import-csv.js parseBodyweight / bodyCsvMeasurements)

    private static func bodyOk(_ w: Double, _ u: String) -> Bool {
        w > 0 && w <= (u == "lb" ? MAX_BODY_KG / LB_TO_KG : MAX_BODY_KG)
    }

    /// Our own body CSV carries the measurements too. Only a file with our exact header shape is
    /// read this way, so another app's Notes column never turns into a measurement. Values stay
    /// in their column's unit; mergeMeasurements files them. Unknown columns are an error.
    private static func bodyCsvMeasurements(_ rows: [[String]]) throws -> [CSVDayMeasurements] {
        let head = rows[0].map { $0.trimmingCharacters(in: .whitespaces) }
        guard head.count >= 2, head[0].lowercased() == "date",
              csvFirstMatch(#"^weight_(kg|lb)$"#, in: head[1]) != nil else { return [] }
        let builtin: [String: String] = Dictionary(measurementFields.map { (builtinCsvColumn($0), $0.key) },
                                                   uniquingKeysWith: { a, _ in a })
        var cols: [(index: Int, key: String?, column: CSVCustomColumn)] = []
        for (offset, h) in head.dropFirst(2).enumerated() {
            let i = offset + 2
            if let key = builtin[h] { cols.append((i, key, CSVCustomColumn(name: h, unit: nil))) }
            else {
                // Only a file with our own header shape reaches here: every extra column is
                // one of our custom fields. Empty names are refused rather than filed as a reading.
                let c = parseCustomCsvColumn(h)
                let knownBuiltin = measurementFields.contains { builtinCsvColumn($0).lowercased() == h.lowercased() }
                guard knownBuiltin || h.contains("(") || c.unit == "none", !h.isEmpty else {
                    throw CSVTransferError.unknownColumn(h)
                }
                cols.append((i, nil, c))
            }
        }
        var days: [CSVDayMeasurements] = []
        for r in rows.dropFirst() {
            guard let when = parseWhen(r[0]) else { continue }
            var values: [String: Double] = [:], other: [CSVCustomReading] = []
            for c in cols {
                let raw = c.index < r.count ? r[c.index].trimmingCharacters(in: .whitespaces) : ""
                guard !raw.isEmpty else { continue }
                let t = raw.replacingOccurrences(of: ",", with: ".")
                guard let v = Double(t), v.isFinite else { continue }
                if let key = c.key { values[key] = v }
                else { other.append(CSVCustomReading(name: c.column.name, unit: c.column.unit, value: v)) }
            }
            if !values.isEmpty || !other.isEmpty {
                days.append(CSVDayMeasurements(day: when.day, values: values, other: other))
            }
        }
        return days
    }

    /// Body-weight history from a CSV (or an Apple Health XML scan). Existing days are not checked
    /// here; mergeImport does that. Returns a precise error for an empty or unrecognised file.
    public static func parseBodyweight(_ text: String, unit: String = "kg", now: Date = Date()) throws -> CSVBodyResult {
        let rows = parseCSV(text)
        guard rows.count >= 2 else { throw CSVTransferError.empty }
        let map = mapHeader(rows[0])
        // Strong's measurements export: one row per measurement.
        if map["measurementType"] != nil, map["value"] != nil, map["date"] != nil {
            var out: [String: (w: Double, u: String)] = [:]
            for r in rows.dropFirst() {
                let kind = map["measurementType"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                guard kind.trimmingCharacters(in: .whitespaces).lowercased() == "weight" else { continue }
                let d = map["date"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                guard let when = parseWhen(d, now: now) else { continue }
                let w = csvNum(map["value"].flatMap { $0 < r.count ? r[$0] : nil } ?? "")
                let uRaw = (map["weightUnit"].flatMap { $0 < r.count ? r[$0] : nil } ?? "").lowercased()
                let recUnit = uRaw.hasPrefix("lb") ? "lb" : uRaw.hasPrefix("kg") ? "kg" : ""
                guard w > 0, bodyOk(w, recUnit.isEmpty ? unit : recUnit) else { continue }
                out[when.day] = (w, recUnit)
            }
            return try finishBodyweight(out, unit: unit, source: "Strong", measurements: [])
        }
        // A weight-only CSV: whichever weight column it has.
        guard let wCol = map["weightKg"] ?? map["weightLb"] ?? map["weight"],
              let dCol = map["date"] ?? map["startTime"] else {
            throw CSVTransferError.unrecognised(GymLocalization.string("缺少日期或体重列"))
        }
        let measurements = try bodyCsvMeasurements(rows)
        let fileUnit = map["weightKg"] != nil ? "kg" : map["weightLb"] != nil ? "lb" : ""
        var out: [String: (w: Double, u: String)] = [:]
        for r in rows.dropFirst() {
            guard let when = parseWhen(dCol < r.count ? r[dCol] : "", now: now) else { continue }
            let w = csvNum(wCol < r.count ? r[wCol] : "")
            guard w > 0, bodyOk(w, fileUnit.isEmpty ? unit : fileUnit) else { continue }
            out[when.day] = (w, fileUnit)
        }
        return try finishBodyweight(out, unit: unit, source: "Apple Health", fileUnit: fileUnit, measurements: measurements)
    }

    private static func finishBodyweight(_ out: [String: (w: Double, u: String)], unit: String,
                                         source: String, fileUnit: String = "",
                                         measurements: [CSVDayMeasurements] = []) throws -> CSVBodyResult {
        guard !out.isEmpty || !measurements.isEmpty else { throw CSVTransferError.unrecognised(GymLocalization.string("没有有效体重或测量记录")) }
        let units = Set(out.values.map { $0.u.isEmpty ? fileUnit : $0.u }.filter { !$0.isEmpty }).sorted()
        let unitLabel = units.joined(separator: " / ")
        let converted = units.contains { $0 != unit }
        func convert(_ b: (w: Double, u: String)) -> Double {
            let src = b.u.isEmpty ? fileUnit : b.u
            let w = !src.isEmpty && src != unit ? (src == "lb" ? b.w * LB_TO_KG : b.w / LB_TO_KG) : b.w
            return csvRoundWeight(w)
        }
        let dates = out.keys.sorted()
        let all = Set(dates + measurements.map(\.day)).sorted()
        return CSVBodyResult(
            source: source,
            bodyweight: dates.map { CSVWeighIn($0, convert(out[$0]!)) },
            measurements: measurements,
            fileUnit: unitLabel, converted: converted, from: all.first, to: all.last)
    }

    /// Apple Health's XML body-mass records: scan for Record tags, read value/date/unit per record.
    public static func parseAppleHealthBodyweight(_ text: String, unit: String = "kg", now: Date = Date()) throws -> CSVBodyResult {
        guard text.contains("HKQuantityTypeIdentifierBodyMass") else {
            throw CSVTransferError.unrecognised(GymLocalization.string("不是 Apple Health 体重记录"))
        }
        let tagPattern = #"<Record[^>]*type="HKQuantityTypeIdentifierBodyMass"[^>]*>"#
        guard let re = try? NSRegularExpression(pattern: tagPattern, options: []) else {
            throw CSVTransferError.unrecognised(GymLocalization.string("Apple Health 记录无法解析"))
        }
        let ns = text as NSString
        var out: [String: (w: Double, u: String)] = [:]
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range)
            let val = csvFirstMatch(#"value="([\d.]+)""#, in: tag)?[1] ?? ""
            let dt = csvFirstMatch(#"startDate="([^"]+)""#, in: tag)?[1] ?? csvFirstMatch(#"creationDate="([^"]+)""#, in: tag)?[1] ?? ""
            let u = csvFirstMatch(#"unit="([^"]+)""#, in: tag)?[1] ?? ""
            guard let when = parseWhen(dt, now: now) else { continue }
            let w = Double(val) ?? 0
            let recUnit = u.range(of: "lb", options: .caseInsensitive) != nil ? "lb" : !u.isEmpty ? "kg" : ""
            guard w > 0, bodyOk(w, recUnit.isEmpty ? unit : recUnit) else { continue }
            out[when.day] = (w, recUnit)
        }
        return try finishBodyweight(out, unit: unit, source: "Apple Health", measurements: [])
    }

    /// Sniff the file and parse it as whatever it is.
    public static func parseImport(_ text: String, unit: String = "kg", now: Date = Date(),
                                   catalogue: [CSVCatalogueExercise] = [], hevyTitles: [String: String] = [:],
                                   customEx: [CSVCustomExercise] = []) throws -> ImportResult {
        if text.contains("HKQuantityTypeIdentifier") || text.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
            return .bodyweight(try parseAppleHealthBodyweight(text, unit: unit, now: now))
        }
        do {
            return .workouts(try parseWorkoutCSV(text, unit: unit, customEx: customEx, catalogue: catalogue,
                                                hevyTitles: hevyTitles, now: now))
        } catch {
            let body = try? parseBodyweight(text, unit: unit, now: now)
            if let body { return .bodyweight(body) }
            throw error
        }
    }
    public enum ImportResult: Equatable, Sendable {
        case workouts(CSVWorkoutResult), bodyweight(CSVBodyResult)
    }

    // MARK: - Merge (import-csv.js mergeImport): existing days win, importing twice never duplicates

    public struct CSVMergeResult: Equatable, Sendable { public let added: Int, skipped: Int }
    /// Existing days win. A day the file has two sessions on brings both; a day already in the
    /// history brings neither. Custom exercises are matched by name so a re-import does not split.
    public static func mergeWorkoutImport(existingDays: Set<String>, parsed: CSVWorkoutResult) -> (result: CSVMergeResult, workouts: [CSVWorkout], customExercises: [CSVCustomExercise]) {
        let fresh = parsed.workouts.filter { !existingDays.contains($0.day) }
        let used = Set(fresh.flatMap { $0.entries.map(\.id) })
        let customs = parsed.customExercises.filter { used.contains($0.id) }
        return (CSVMergeResult(added: fresh.count, skipped: parsed.workouts.count - fresh.count), fresh, customs)
    }
    public static func mergeBodyweightImport(existingDays: Set<String>, parsed: CSVBodyResult) -> (result: CSVMergeResult, bodyweight: [CSVWeighIn]) {
        let fresh = parsed.bodyweight.filter { !existingDays.contains($0.day) }
        return (CSVMergeResult(added: fresh.count, skipped: parsed.bodyweight.count - fresh.count), fresh)
    }

    /// Merge measurements from our own body CSV into a set of existing days (import-csv.js
    /// mergeMeasurements). A custom column goes to the field of the same name; one whose unit is
    /// another kind than that field's is left out rather than relabelled. Returns the days kept.
    public static func mergeMeasurements(parsed: [CSVDayMeasurements], existingDays: Set<String>,
                                         customFields: [(name: String, unit: String?)]) -> [CSVDayMeasurements] {
        let fresh = parsed.filter { !existingDays.contains($0.day) }
        var fields = customFields
        for m in fresh {
            for o in m.other where !fields.contains(where: { $0.name.lowercased() == o.name.lowercased() }) {
                fields.append((o.name, o.unit))
            }
        }
        var kept: [CSVDayMeasurements] = []
        for m in fresh {
            var values: [String: Double] = [:]
            for (key, v) in m.values {
                let unit: String? = key == "bodyFat" ? "%" : nil
                if let valid = validMeasurement(v, unit: unit) { values[key] = valid }
            }
            var other: [CSVCustomReading] = []
            for o in m.other {
                guard let field = fields.first(where: { $0.name.lowercased() == o.name.lowercased() }),
                      sameMeasurementKind(field.unit, o.unit) else { continue }
                if let valid = validMeasurement(fromCsvUnit(o.value, unit: o.unit), unit: o.unit) {
                    other.append(CSVCustomReading(name: o.name, unit: o.unit, value: valid))
                }
            }
            if !values.isEmpty || !other.isEmpty {
                kept.append(CSVDayMeasurements(day: m.day, values: values, other: other))
            }
        }
        return kept
    }
}   // end enum CSVTransfer
