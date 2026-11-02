import Foundation

/// A single-writer local repository. Call from one serial context (the iOS main actor).
/// Every mutation is committed to disk before it becomes visible in memory.
public final class WorkoutRepository {
    public let fileURL: URL
    public private(set) var state: NativeState

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            do {
                guard let envelope = try JSONDecoder().decode(JSONValue.self, from: data).object,
                      envelope["format"]?.string == "opengym-native-v1",
                      let backup = envelope["backup"]?.object else { throw GymError.corruptStore }
                if let timer = envelope["restDeadline"], timer != .null, timer.number == nil { throw GymError.corruptStore }
                state = NativeState(backup: try OpenGymBackup(raw: backup), restDeadline: envelope["restDeadline"]?.number)
            } catch { throw GymError.corruptStore }
        } else { state = NativeState() }
    }

    func commit(_ candidate: NativeState) throws {
        try OpenGymBackup.validate(candidate.backup.raw)
        var envelope: [String: JSONValue] = ["format": .string("opengym-native-v1"), "backup": .object(candidate.backup.raw)]
        envelope["restDeadline"] = candidate.restDeadline.map(JSONValue.number) ?? .null
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(JSONValue.object(envelope))
        // Never write values that this repository's guarded decoder cannot recover.
        do { _ = try JSONDecoder().decode(JSONValue.self, from: data) }
        catch { throw GymError.invalidInput("数据数值超出可安全恢复范围") }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: fileURL, options: [.atomic])
        state = candidate
    }

    /// Replaces the local backup only after full validation. Does not merge server data.
    public func importBackup(_ data: Data) throws {
        guard state.backup.active == nil else { throw GymError.activeWorkoutExists }
        var backup = try OpenGymBackup.decode(data)
        backup.raw.removeValue(forKey: "nativeSetTimer")
        try commit(NativeState(backup: backup))
    }
    public func exportBackup() throws -> Data { try state.backup.encoded() }

    public func startWorkout(name: String, exerciseIDs: [String], bodyweight:Double?=nil, now: Date = Date()) throws {
        guard state.backup.active == nil else { throw GymError.activeWorkoutExists }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = exerciseIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !name.isEmpty, name.count <= 200, ids.count <= 100,
              ids.allSatisfy({ !$0.isEmpty && $0.count <= 200 }), Set(ids).count == ids.count else {
            throw GymError.invalidInput("训练名称或动作 ID 为空、重复或过长")
        }
        let date = DateFormatter(); date.calendar = Calendar(identifier: .gregorian); date.locale = Locale(identifier: "en_US_POSIX"); date.dateFormat = "yyyy-MM-dd"
        var next = state
        let entries = ids.map { JSONValue.object(["id": .string($0), "sets": .array([]), "target": .object(defaultTarget(exerciseID: $0))]) }
        next.backup.raw["active"] = .object([
            "id": .string(UUID().uuidString), "name": .string(name), "d": .string(date.string(from: now)),
            "start": .number(try milliseconds(now)), "routineIds": .array([]), "entries": .array(entries), "bw": try sessionBodyweight(bodyweight)
        ])
        next.restDeadline = nil
        try commit(next)
    }

    public func addSet(entryIndex: Int, weight: Double, reps: Int) throws {
        guard weight.isFinite, weight >= 0, weight <= 100_000, reps > 0, reps <= 10_000 else { throw GymError.invalidInput("重量或次数超出范围") }
        try updateEntry(entryIndex) { entry in
            var sets = entry["sets"]!.array!
            guard sets.count < 500 else { throw GymError.invalidInput("组数超过限制") }
            sets.append(.object(["w": .number(weight), "r": .number(Double(reps)), "done": .bool(false)]))
            entry["sets"] = .array(sets)
        }
    }

    /// A repeated completion is a no-op, preserving the original timestamp and rest deadline.
    public func completeSet(entryIndex: Int, setIndex: Int, now: Date = Date()) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.entries.indices.contains(entryIndex), active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput("动作或组不存在") }
        guard active.isEditable else { throw GymError.unsupportedWorkout }
        let row = active.entries[entryIndex].sets[setIndex]
        guard let w = row.weight, w.isFinite, w >= 0, let r = row.reps, r > 0 else { throw GymError.invalidInput("组缺少有效重量或次数") }
        if row.done { return }
        let stamp = try milliseconds(now)
        guard stamp >= (active.start ?? 0) else { throw GymError.invalidInput("完成时间早于开始时间") }
        var next = state
        var workout = active.raw
        var entries = workout["entries"]!.array!
        var entry = entries[entryIndex].object!
        var sets = entry["sets"]!.array!
        var set = sets[setIndex].object!
        set["done"] = .bool(true); set["at"] = .number(stamp)
        sets[setIndex] = .object(set); entry["sets"] = .array(sets); entries[entryIndex] = .object(entry)
        workout["entries"] = .array(entries); next.backup.raw["active"] = .object(workout)
        let seconds = min(3600, max(0, row.raw["restSec"]?.number ?? next.backup.raw["restSec"]?.number ?? 90))
        next.restDeadline = stamp + seconds * 1000
        try commit(next)
    }

    public func finishWorkout(now: Date = Date()) throws { try finishWorkoutImpl(now: now, allowRecordedModes: false) }

    func finishWorkoutImpl(now: Date, allowRecordedModes: Bool) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.isEditable || allowRecordedModes else { throw GymError.unsupportedWorkout }
        guard active.completedSetCount > 0 else { throw GymError.noCompletedSets }
        let end = try milliseconds(now)
        guard active.entries.flatMap(\.sets).filter(\.hasCompletedWork).allSatisfy({ row in
            guard let tick = row.raw["at"]?.number else { return true }; return tick >= (active.start ?? 0) && tick <= end
        }) else { throw GymError.invalidInput("组时间戳不在训练时间范围内") }
        guard end >= (active.start ?? 0) else { throw GymError.invalidInput("结束时间早于开始时间") }
        var finished = active.raw
        // Preserve metadata and every historical row, including unfinished rows, like upstream.
        var entries: [JSONValue] = active.entries.filter { $0.sets.contains(where: \.hasCompletedWork) }.map { entry in
            var value = entry.raw
            value["sets"] = .array(entry.sets.map { row in
                var raw = row.raw
                if let planned = raw.removeValue(forKey: "planSec"), planned != .null, !row.done { raw["sec"] = planned }
                raw.removeValue(forKey: "weightOrigin"); raw.removeValue(forKey: "restSec")
                if var sides = raw["sides"]?.object {
                    for key in ["L", "R"] {
                        if var side = sides[key]?.object { side.removeValue(forKey: "weightOrigin"); sides[key] = .object(side) }
                    }
                    raw["sides"] = .object(sides)
                }
                return .object(raw)
            })
            // Exercise-aware best-weight/assistance semantics are not ported.
            value["topW"] = .null
            value["target"] = value["target"] ?? .null
            return .object(value)
        }
        let groups = entries.map { $0.object?["sg"]?.string }
        for index in entries.indices {
            guard var entry = entries[index].object else { continue }
            if let group = groups[index], !group.isEmpty {
                let adjacent = (index > 0 && groups[index - 1] == group) || (index + 1 < groups.count && groups[index + 1] == group)
                if !adjacent { entry.removeValue(forKey: "sg") }
            }
            if entry["sg"]?.string?.isEmpty != false { entry.removeValue(forKey: "sgName"); entry.removeValue(forKey: "sgRest") }
            entries[index] = .object(entry)
        }
        let routineIDs = finished["routineIds"]?.array ?? finished["routineId"]?.string.map { [.string($0)] } ?? []
        finished["routineIds"] = .array(routineIDs); finished["routineId"] = routineIDs.first ?? .null
        let sessionEnd = Self.sessionEnd(active, now: end)
        guard sessionEnd >= (active.start ?? 0), sessionEnd <= end else { throw GymError.invalidInput("组时间戳不在训练时间范围内") }
        finished["entries"] = .array(entries); finished["end"] = .number(sessionEnd)
        finished["prs"] = .array([]) // PR/progression engine is intentionally not ported in this slice.
        var next = state
        var workouts = next.backup.raw["workouts"]!.array!
        guard !next.backup.workouts.contains(where: { $0.id == active.id }) else { throw GymError.invalidInput("训练 ID 已存在") }
        workouts.append(.object(finished)); next.backup.raw["workouts"] = .array(workouts)
        next.backup.raw["active"] = .null; next.backup.raw["nativeSetTimer"] = .null; next.restDeadline = nil
        try commit(next)
    }

    /// Clears only the explicitly cancelled active session, never the history.
    public func cancelWorkout() throws {
        guard state.backup.active != nil else { throw GymError.noActiveWorkout }
        var next = state; next.backup.raw["active"] = .null; next.backup.raw["nativeSetTimer"] = .null; next.restDeadline = nil
        try commit(next)
    }
    public func restRemaining(now: Date = Date()) -> Int {
        guard let deadline = state.restDeadline, deadline.isFinite else { return 0 }
        let remaining = (deadline - now.timeIntervalSince1970 * 1000) / 1000
        guard remaining.isFinite else { return 0 }
        return Int(min(3600, max(0, ceil(remaining))))
    }
    private func updateEntry(_ index: Int, edit: (inout [String: JSONValue]) throws -> Void) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.isEditable else { throw GymError.unsupportedWorkout }
        guard active.entries.indices.contains(index) else { throw GymError.invalidInput("动作不存在") }
        var next = state; var workout = active.raw; var entries = workout["entries"]!.array!
        var entry = entries[index].object!; try edit(&entry)
        entries[index] = .object(entry); workout["entries"] = .array(entries)
        next.backup.raw["active"] = .object(workout)
        try commit(next)
    }
    private func milliseconds(_ date: Date) throws -> Double {
        let n = date.timeIntervalSince1970 * 1000
        guard n.isFinite, n >= 0 else { throw GymError.invalidInput("时间无效") }; return n
    }
    /// Port of upstream finish-workout.js including the time/cardio row reach.
    static func sessionEnd(_ workout: Workout, now: Double) -> Double {
        func positive(_ value: JSONValue?) -> Double { max(0,value?.number ?? 0) }
        let ticks: [(at:Double,len:Double)] = workout.entries.flatMap(\.sets).filter(\.hasCompletedWork).compactMap { row in
            guard let at=row.raw["at"]?.number else{return nil}
            let length:Double
            if let sides=row.raw["sides"]?.object {
                length=(positive(sides["L"]?.object?["sec"])+positive(sides["R"]?.object?["sec"]))*1000
            } else {length=positive(row.raw["min"])*60000+positive(row.raw["sec"])*1000}
            return (at,length)
        }.sorted{$0.at<$1.at}
        guard let first=ticks.first else{return now}
        var reach=first.at+first.len
        for tick in ticks.dropFirst(){if tick.at-tick.len-reach>1_200_000{break};reach=max(reach,tick.at+tick.len)}
        return now-reach>1_200_000 ? reach : now
    }
}
