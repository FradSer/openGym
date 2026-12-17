import Foundation

public struct WorkoutSet: Equatable, Sendable {
    public let raw: [String: JSONValue]
    public init(raw: [String: JSONValue]) { self.raw = raw }
    public var weight: Double? { raw["w"]?.number }
    public var reps: Int? {
        guard let n = raw["r"]?.number, n.isFinite, n >= 0, n <= 10_000, n.rounded() == n else { return nil }
        return Int(n)
    }
    public var done: Bool { raw["done"]?.bool == true }
    public var hasCompletedWork: Bool {
        if let sides = raw["sides"]?.object, let left = sides["L"]?.object, let right = sides["R"]?.object {
            return left["done"]?.bool == true || right["done"]?.bool == true
        }
        return done
    }
    public var isEditable: Bool {
        let mode = raw["mode"]?.string ?? "reps"
        let type = raw["type"]?.string ?? "straight"
        return mode == "reps" && type == "straight" && raw["speed"] == nil && (raw["unit"] == nil || raw["unit"]?.string == "reps") && raw["sides"] == nil && raw["sec"] == nil && raw["min"] == nil && raw["seconds"] == nil && raw["durationSec"] == nil && raw["drops"] == nil && raw["clusters"] == nil && raw["planSec"] == nil
    }
    public var isWarmup: Bool {
        if let phase = raw["phase"]?.string, !phase.isEmpty { return ["warmup", "warm-up", "warm_up"].contains(phase.lowercased().trimmingCharacters(in: .whitespaces)) }
        return raw["warmup"]?.bool == true
    }
}
public struct WorkoutEntry: Equatable, Sendable {
    public let raw: [String: JSONValue]
    public init(raw: [String: JSONValue]) { self.raw = raw }
    public var id: String { raw["id"]?.string ?? "" }
    public var sets: [WorkoutSet] { (raw["sets"]?.array ?? []).compactMap { $0.object.map(WorkoutSet.init) } }
    public var isEditable: Bool {
        let target = raw["target"]?.object ?? [:]
        return (target["mode"]?.string ?? "reps") == "reps" && target["side"]?.bool != true && target["speed"] == nil && (target["unit"] == nil || target["unit"]?.string == "reps") && target["seconds"] == nil && target["durationSec"] == nil && target["sec"] == nil && target["min"] == nil && sets.allSatisfy(\.isEditable)
    }
}
public struct Workout: Equatable, Sendable, Identifiable {
    public let raw: [String: JSONValue]
    public init(raw: [String: JSONValue]) { self.raw = raw }
    public var id: String { raw["id"]?.string ?? "" }
    public var name: String { raw["name"]?.string ?? GymLocalization.string("训练") }
    public var date: String { raw["d"]?.string ?? "" }
    public var start: Double? { raw["start"]?.number }
    public var end: Double? { raw["end"]?.number }
    public var entries: [WorkoutEntry] { (raw["entries"]?.array ?? []).compactMap { $0.object.map(WorkoutEntry.init) } }
    public var isEditable: Bool { entries.allSatisfy(\.isEditable) }
    public var completedSetCount: Int { entries.reduce(0) { $0 + $1.sets.filter(\.hasCompletedWork).count } }
}

public struct OpenGymBackup: Equatable, Sendable {
    public var raw: [String: JSONValue]
    public init() { raw = ["unit": .string("kg"), "workouts": .array([]), "active": .null, "routines": .array([]), "customEx": .array([]), "restSec": .number(90)] }
    public init(raw: [String: JSONValue]) throws { try Self.validate(raw); self.raw = raw }
    public var unit: String { raw["unit"]?.string ?? "kg" }
    public var workouts: [Workout] { (raw["workouts"]?.array ?? []).compactMap { $0.object.map(Workout.init) } }
    public var active: Workout? { raw["active"]?.object.map(Workout.init) }
    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= 10 * 1024 * 1024 else { throw GymError.invalidBackup(GymLocalization.string("文件超过 10 MiB")) }
        let json: JSONValue
        do { json = try JSONDecoder().decode(JSONValue.self, from: data) }
        catch { throw GymError.invalidBackup(GymLocalization.string("不是有效 JSON")) }
        guard let raw = json.object else { throw GymError.invalidBackup(GymLocalization.string("顶层必须为对象")) }
        return try Self(raw: raw)
    }
    public func encoded() throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(raw))
    }
    static func validate(_ raw: [String: JSONValue]) throws {
        guard let workouts = raw["workouts"]?.array, workouts.count <= 20_000 else { throw GymError.invalidBackup(GymLocalization.string("workouts 必须是数组且不超过 20000 条")) }
        if let unit = raw["unit"], unit.string != "kg" && unit.string != "lb" { throw GymError.invalidBackup(GymLocalization.string("unit 必须为 kg 或 lb")) }
        var ids = Set<String>()
        for value in workouts {
            try validateWorkout(value)
            let id = value.object!["id"]!.string!
            guard ids.insert(id).inserted else { throw GymError.invalidBackup(GymLocalization.string("训练 ID 重复：\(String(describing: id))")) }
        }
        if let active = raw["active"], active != .null {
            try validateWorkout(active)
            guard !ids.contains(active.object!["id"]!.string!) else { throw GymError.invalidBackup(GymLocalization.string("进行中的训练 ID 与历史重复")) }
        }
    }
    private static func validateWorkout(_ value: JSONValue) throws {
        guard let w = value.object, let id = w["id"]?.string, !id.isEmpty,
              let entries = w["entries"]?.array, entries.count <= 500 else { throw GymError.invalidBackup(GymLocalization.string("训练缺少 id 或有效 entries")) }
        for field in ["start", "end"] {
            if let value = w[field], value != .null, value.number == nil { throw GymError.invalidBackup(GymLocalization.string("\(String(describing: field)) 必须为毫秒数字")) }
        }
        for entry in entries {
            guard let e = entry.object, let id = e["id"]?.string, !id.isEmpty, let sets = e["sets"]?.array, sets.count <= 500 else { throw GymError.invalidBackup(GymLocalization.string("动作缺少 id 或有效 sets")) }
            for row in sets {
                guard let set = row.object else { throw GymError.invalidBackup(GymLocalization.string("组必须为对象")) }
                if let done = set["done"], done.bool == nil { throw GymError.invalidBackup(GymLocalization.string("done 必须为布尔值")) }
                for field in ["w", "r", "sec", "min", "at"] {
                    if let n = set[field], n != .null, n.number == nil { throw GymError.invalidBackup(GymLocalization.string("组 \(String(describing: field)) 必须为数字")) }
                }
            }
        }
    }
}

public struct NativeState: Equatable, Sendable {
    public var backup: OpenGymBackup
    /// Wall-clock deadline in milliseconds. No background tick dependency.
    public var restDeadline: Double?
    /// The entry whose set earned the running rest: where an auto-advance starts from.
    public var restForEntry: Int?
    public init(backup: OpenGymBackup = OpenGymBackup(), restDeadline: Double? = nil, restForEntry: Int? = nil) {
        self.backup = backup; self.restDeadline = restDeadline; self.restForEntry = restForEntry
    }
}
