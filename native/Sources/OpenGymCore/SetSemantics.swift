import Foundation

/// Explicit logging semantics; does not implement automatic progression/PRs.
public enum SetSemantics {
    public static func mode(_ row: [String: JSONValue], target: [String: JSONValue] = [:]) -> String {
        func explicit(_ raw: [String: JSONValue]) -> String? {
            if let value = raw["mode"]?.string, ["reps","time","cardio"].contains(value) { return value }
            switch raw["unit"]?.string?.lowercased() {
            case "rep","reps","repetition","repetitions": return "reps"
            case "sec","secs","second","seconds": return "time"
            case "min","mins","minute","minutes": return "cardio"
            default: return nil
            }
        }
        func inferred(_ raw: [String: JSONValue]) -> String? {
            if let mode = explicit(raw) { return mode }
            if raw["min"] != nil || raw["speed"] != nil { return "cardio" }
            if raw["sec"] != nil || raw["seconds"] != nil || raw["durationSec"] != nil { return "time" }
            if raw["r"] != nil { return "reps" }
            return nil
        }
        return explicit(row) ?? inferred(target) ?? inferred(row) ?? "reps"
    }

    public static func validateModes(_ row: [String: JSONValue], target: [String: JSONValue] = [:]) throws {
        for source in [row, target] {
            if let mode = source["mode"], !["reps","time","cardio"].contains(mode.string ?? "") { throw GymError.unsupportedWorkout }
            if let unit = source["unit"], !["rep","reps","repetition","repetitions","sec","secs","second","seconds","min","mins","minute","minutes"].contains(unit.string?.lowercased() ?? "") { throw GymError.unsupportedWorkout }
        }
    }
    public static func validate(_ row: [String: JSONValue], completed: Bool) throws {
        try validateModes(row)
        if let mode = row["mode"]?.string, !["reps","time","cardio"].contains(mode) { throw GymError.unsupportedWorkout }
        if let type = row["type"]?.string, !["straight","dropset","restpause"].contains(type) { throw GymError.unsupportedWorkout }
        for key in ["w","r","sec","min","speed","incline","restSec","rir","rpe"] {
            if let value = row[key], value != .null {
                guard let n = value.number, n.isFinite, n >= 0, n <= 100_000 else { throw GymError.invalidInput(GymLocalization.string("组字段 \(String(describing: key)) 无效")) }
            }
        }
        if let sides = row["sides"] {
            guard let obj = sides.object, let left = obj["L"]?.object, let right = obj["R"]?.object,
                  left["sides"] == nil, right["sides"] == nil else { throw GymError.invalidInput(GymLocalization.string("单侧组必须含 L/R")) }
            try validate(left, completed: completed || left["done"]?.bool == true); try validate(right, completed: completed || right["done"]?.bool == true)
        } else if completed {
            switch mode(row) {
            case "time":
                guard (row["sec"]?.number ?? row["seconds"]?.number ?? row["durationSec"]?.number ?? 0) > 0 else { throw GymError.invalidInput(GymLocalization.string("请输入实际秒数")) }
            case "cardio":
                guard (row["min"]?.number ?? 0) > 0 else { throw GymError.invalidInput(GymLocalization.string("请输入实际分钟数")) }
            default:
                guard let reps = row["r"]?.number, reps > 0, reps <= 10_000, reps.rounded() == reps,
                      let weight = row["w"]?.number, weight >= 0 else { throw GymError.invalidInput(GymLocalization.string("请输入有效重量和整数次数")) }
            }
        }
        for key in ["drops","clusters"] {
            if let raw = row[key] {
                guard let values = raw.array, values.count <= 100 else { throw GymError.invalidInput(GymLocalization.string("追加组无效或过多")) }
                for value in values {
                    guard let item = value.object, let reps = item["r"]?.number, reps > 0, reps.rounded() == reps else { throw GymError.invalidInput(GymLocalization.string("追加组次数无效")) }
                    if key == "drops" { guard let w = item["w"]?.number, w >= 0, w <= 100_000 else { throw GymError.invalidInput(GymLocalization.string("递减重量无效")) } }
                    if let rest = item["restSec"]?.number, !(0...3600).contains(rest) { throw GymError.invalidInput(GymLocalization.string("短休息无效")) }
                }
            }
        }
    }

    public static func settingCompletion(_ raw: [String: JSONValue], done: Bool) -> [String: JSONValue] {
        var row = raw; row["done"] = .bool(done)
        if !done { row.removeValue(forKey:"at") }
        if var sides = row["sides"]?.object {
            for key in ["L","R"] { if let side = sides[key]?.object { sides[key] = .object(settingCompletion(side, done:done)) } }
            row["sides"] = .object(sides)
        }
        return row
    }
    public static func validateCompletionConsistency(_ row: [String: JSONValue]) throws {
        if let sides = row["sides"]?.object {
            let left = sides["L"]?.object?["done"]?.bool == true
            let right = sides["R"]?.object?["done"]?.bool == true
            guard (row["done"]?.bool == true) == (left && right) else {
                throw GymError.invalidInput(GymLocalization.string("左右侧完成状态不一致；请明确双方完成或保留原记录"))
            }
        }
    }

    public static func volume(_ row: [String: JSONValue]) -> Double {
        if let sides = row["sides"]?.object {
            return ["L","R"].reduce(0) { $0 + volume(sides[$1]?.object ?? [:]) }
        }
        guard row["done"]?.bool == true, mode(row) == "reps" else { return 0 }
        let main = (row["w"]?.number ?? 0) * (row["r"]?.number ?? 0)
        let drops = row["type"]?.string == "dropset" ? (row["drops"]?.array ?? []).reduce(0.0) {
            $0 + ($1.object?["w"]?.number ?? 0) * ($1.object?["r"]?.number ?? 0)
        } : 0
        // Rest-pause row.r already contains burst repetitions; don't double count clusters.
        return main + drops
    }
}

extension WorkoutRepository {
    /// Completes explicit reps/time/cardio/drops/rest-pause/both-side records atomically.
    /// Both-side completion means the user explicitly confirms BOTH sides, not one limb.
    public func completeActiveSet(entryIndex: Int, setIndex: Int, now: Date = Date()) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.entries.indices.contains(entryIndex), active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
        var row = active.entries[entryIndex].sets[setIndex].raw
        if row["done"]?.bool == true { return }
        let target = active.entries[entryIndex].raw["target"]?.object ?? [:]
        try SetSemantics.validateModes(row, target: target)
        row["mode"] = .string(SetSemantics.mode(row, target: target))
        try SetSemantics.validate(row, completed: true)
        let stamp = now.timeIntervalSince1970 * 1000
        guard stamp.isFinite, stamp >= (active.start ?? 0) else { throw GymError.invalidInput(GymLocalization.string("时间早于开始")) }
        if var sides = row["sides"]?.object {
            for key in ["L","R"] {
                var side = sides[key]!.object!; side["done"] = .bool(true); side["at"] = .number(stamp); sides[key] = .object(side)
            }
            row["sides"] = .object(sides)
            row["w"] = .number(max(sides["L"]!.object!["w"]?.number ?? 0, sides["R"]!.object!["w"]?.number ?? 0))
            row["r"] = .number((sides["L"]!.object!["r"]?.number ?? 0) + (sides["R"]!.object!["r"]?.number ?? 0))
        }
        row["done"] = .bool(true); row["at"] = .number(stamp)
        var next = state
        var workout = active.raw; var entries = workout["entries"]!.array!; var entry = entries[entryIndex].object!
        var sets = entry["sets"]!.array!; sets[setIndex] = .object(row); entry["sets"] = .array(sets); entries[entryIndex] = .object(entry)
        workout["entries"] = .array(entries); next.backup.raw["active"] = .object(workout)
        // supersetFlow.js: group rest (longest member / sgRest), set-specific rest,
        // then the warm-up ramp rules into the first work set.
        let flowEntries = active.entries.map(\.raw)
        let units = WorkoutNavigation.chips(active.entries).map(\.entries)
        let unit = units.first { $0.contains(entryIndex) } ?? [entryIndex]
        let defaultRest = next.backup.raw["restSec"]?.number
        let ownRow = WorkoutFlow.ownSetRest(row)
        let setRest = row["restSec"]?.number.map { (idx: entryIndex, sec: $0) }
        let workRest = ownRow ?? WorkoutFlow.restSecFor(flowEntries, unit, defaultRest, setRest)
        let profileRest = next.backup.raw["warmupRestSec"]?.number
        let seconds = ownRow ?? WorkoutFlow.warmupRestSecFor(active.entries[entryIndex].raw,
                                                             setIdx: setIndex,
                                                             workRestSec: workRest,
                                                             profileSec: profileRest)
        next.restDeadline = stamp + min(3600, max(0, seconds)) * 1000
        try commit(next)
    }

    public func finishRecordedWorkout(now: Date = Date()) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        for entry in active.entries {
            for set in entry.sets {
                var raw = set.raw
                try SetSemantics.validateModes(raw, target: entry.raw["target"]?.object ?? [:])
                raw["mode"] = .string(SetSemantics.mode(raw, target: entry.raw["target"]?.object ?? [:]))
                try SetSemantics.validateCompletionConsistency(raw)
                try SetSemantics.validate(raw, completed: set.done)
            }
        }
        try finishWorkoutImpl(now: now, allowRecordedModes: true)
    }
}
