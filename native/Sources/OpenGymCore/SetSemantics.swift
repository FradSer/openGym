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

    /// A per-side row's scalar mirror: reps are the two sides' total, weight the heavier side,
    /// and the row is done only once both sides are. Any other row is returned as it is.
    public static func syncingSides(_ row: [String: JSONValue]) -> [String: JSONValue] {
        guard let sides = row["sides"]?.object, let left = sides["L"]?.object, let right = sides["R"]?.object else { return row }
        var out = row
        out["w"] = .number(max(left["w"]?.number ?? 0, right["w"]?.number ?? 0))
        out["r"] = .number((left["r"]?.number ?? 0) + (right["r"]?.number ?? 0))
        out["done"] = .bool(left["done"]?.bool == true && right["done"]?.bool == true)
        return out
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
    /// Returns what the tick decided for the marker and the rest, or nil when the set was
    /// already done and nothing changed.
    @discardableResult
    public func completeActiveSet(entryIndex: Int, setIndex: Int, now: Date = Date()) throws -> WorkoutFlow.SetCompletion? {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.entries.indices.contains(entryIndex), active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
        var row = active.entries[entryIndex].sets[setIndex].raw
        if row["done"]?.bool == true { return nil }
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
            row = SetSemantics.syncingSides(row)
        } else {
            row["done"] = .bool(true)
        }
        row["at"] = .number(stamp)
        // supersetFlow.js: where the marker goes and which rest the set earns (group rest,
        // set-specific rest, warm-up ramp rules, transition into the next exercise).
        return try commitCompletedSet(entryIndex: entryIndex, setIndex: setIndex, row: row, stamp: stamp)
    }

    /// Ticks one side of a per-side set. The set counts done, and takes the ordinary completion
    /// path, only once both sides are; until then the first side earns the pause between sides
    /// (supersetFlow.js sideRestFor). Returns nil when that side was already done, or when the
    /// set is still open with the other side to go.
    @discardableResult
    public func completeActiveSetSide(entryIndex: Int, setIndex: Int, side: String, now: Date = Date()) throws -> WorkoutFlow.SetCompletion? {
        guard ["L", "R"].contains(side) else { throw GymError.invalidInput(GymLocalization.string("只能勾选左侧或右侧")) }
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.entries.indices.contains(entryIndex), active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
        var row = active.entries[entryIndex].sets[setIndex].raw
        guard var sides = row["sides"]?.object, var part = sides[side]?.object else {
            throw GymError.invalidInput(GymLocalization.string("这一组不是左右分别记录的组"))
        }
        if part["done"]?.bool == true { return nil }
        let target = active.entries[entryIndex].raw["target"]?.object ?? [:]
        try SetSemantics.validateModes(row, target: target)
        row["mode"] = .string(SetSemantics.mode(row, target: target))
        let stamp = now.timeIntervalSince1970 * 1000
        guard stamp.isFinite, stamp >= (active.start ?? 0) else { throw GymError.invalidInput(GymLocalization.string("时间早于开始")) }
        part["done"] = .bool(true); part["at"] = .number(stamp)
        sides[side] = .object(part)
        row["sides"] = .object(sides)
        row = SetSemantics.syncingSides(row)
        row["at"] = .number(stamp)
        try SetSemantics.validate(row, completed: row["done"]?.bool == true)
        guard row["done"]?.bool == true else {
            // One side ticked, the other still to go: the set's own rest when it has one (#853),
            // else the exercise's break between sides; none otherwise, and a rest that is
            // already running is left alone.
            var next = state
            var workout = active.raw
            var entries = workout["entries"]!.array!
            var entry = entries[entryIndex].object!
            var sets = entry["sets"]!.array!
            sets[setIndex] = .object(row); entry["sets"] = .array(sets); entries[entryIndex] = .object(entry)
            workout["entries"] = .array(entries)
            next.backup.raw["active"] = .object(workout)
            if let pause = WorkoutFlow.sideRestFor(target, timed: false, ownSec: WorkoutFlow.ownSetRest(row)), pause > 0 {
                next.restDeadline = stamp + min(3600, pause) * 1000
                next.restForEntry = entryIndex
            }
            try commit(next)
            return nil
        }
        return try commitCompletedSet(entryIndex: entryIndex, setIndex: setIndex, row: row, stamp: stamp)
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
