import Foundation

extension WorkoutRepository {
    public func repeatWorkout(id: String, bodyweight:Double?=nil, now: Date = Date()) throws {
        guard state.backup.active == nil else { throw GymError.activeWorkoutExists }
        guard let source = state.backup.workouts.first(where: { $0.id == id }) else { throw GymError.invalidInput(GymLocalization.string("历史训练不存在")) }
        var copy = source.raw
        copy["bw"] = try sessionBodyweight(bodyweight)
        copy["id"] = .string(UUID().uuidString); copy["start"] = .number(now.timeIntervalSince1970 * 1000)
        let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd"; format.locale = Locale(identifier: "en_US_POSIX")
        copy["d"] = .string(format.string(from: now))
        for key in ["end","prs","vol"] { copy.removeValue(forKey: key) }
        func reset(_ row: JSONValue) -> JSONValue {
            guard var raw = row.object else { return row }; raw["done"] = .bool(false); raw.removeValue(forKey: "at")
            if let sides = raw["sides"]?.object { raw["sides"] = .object(sides.mapValues(reset)) }
            return .object(raw)
        }
        copy["entries"] = .array(source.entries.map { e in
            var raw = e.raw; raw["sets"] = .array(e.sets.map { reset(.object($0.raw)) }); raw["topW"] = .null; return .object(raw)
        })
        var next = state; next.backup.raw["active"] = .object(copy); next.restDeadline = nil; next.restForEntry = nil; try commit(next)
    }
    /// Edit existing history, not a new workout. Caller holds a draft until Save.
    public func updateWorkout(id: String, fields: [String: JSONValue]) throws {
        guard Set(fields.keys).isSubset(of: ["name","note","d","entries","start","end","bw"]) else { throw GymError.invalidInput(GymLocalization.string("历史字段不可编辑")) }
        var next = state; var rows = next.backup.raw["workouts"]!.array!
        guard let index = rows.firstIndex(where: { $0.object?["id"]?.string == id }) else { throw GymError.invalidInput(GymLocalization.string("历史训练不存在")) }
        var workout = rows[index].object!
        let oldStart = workout["start"]?.number
        workout.merge(fields) { _, new in new }
        if let oldStart, let newStart = workout["start"]?.number, newStart != oldStart {
            let delta = newStart - oldStart
            func shift(_ value: JSONValue) -> JSONValue {
                switch value {
                case .array(let rows): return .array(rows.map(shift))
                case .object(var raw):
                    for (key, value) in raw {
                        if key == "at", let tick = value.number { raw[key] = .number(tick + delta) }
                        else { raw[key] = shift(value) }
                    }
                    return .object(raw)
                default: return value
                }
            }
            if let entries = workout["entries"] { workout["entries"] = shift(entries) }
        }
        try validateHistory(workout)
        workout["prs"] = .array([]); workout.removeValue(forKey: "vol")
        if let entries = workout["entries"]?.array { workout["entries"] = .array(entries.map { value in
            guard var row = value.object else { return value }; row["topW"] = .null; return .object(row)
        }) }
        rows[index] = .object(workout); next.backup.raw["workouts"] = .array(rows); try commit(next)
    }
    /// Explicit append only: same-day workouts are never overwritten implicitly.
    public func logWorkout(name: String, date: Date, durationMinutes: Int, entries: [[String: JSONValue]], replacingID: String? = nil, now: Date = Date()) throws {
        guard date <= now, (1...1440).contains(durationMinutes), !name.isEmpty, !entries.isEmpty else { throw GymError.invalidInput(GymLocalization.string("补录日期、时长或内容无效")) }
        let start = date.timeIntervalSince1970 * 1000
        guard start + Double(durationMinutes * 60_000) <= now.timeIntervalSince1970 * 1000 else { throw GymError.invalidInput(GymLocalization.string("补录结束时间不能在未来")) }
        let format = DateFormatter(); format.dateFormat = "yyyy-MM-dd"; format.locale = Locale(identifier: "en_US_POSIX")
        var workout: [String: JSONValue] = ["id": .string(UUID().uuidString), "name": .string(name), "d": .string(format.string(from: date)), "start": .number(start), "end": .number(start + Double(durationMinutes * 60_000)), "entries": .array(entries.map(JSONValue.object)), "routineIds": .array([]), "routineId": .null, "prs": .array([])]
        var next = state; var rows = next.backup.raw["workouts"]!.array!
        if let replacingID {
            guard let old = state.backup.workouts.first(where: { $0.id == replacingID }), old.date == workout["d"]?.string else { throw GymError.invalidInput(GymLocalization.string("只能明确替换同日仍存在的记录")) }
            workout["id"] = .string(replacingID) // Preserve LocalMedia owner workout:<id>.
            for key in ["media","note"] { if let value = old.raw[key] { workout[key] = value } }
            rows.removeAll { $0.object?["id"]?.string == replacingID }
        }
        try validateHistory(workout)
        rows.append(.object(workout)); next.backup.raw["workouts"] = .array(rows); try commit(next)
    }
    private func validateHistory(_ workout: [String: JSONValue]) throws {
        guard let name = workout["name"]?.string, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 200,
              let day = workout["d"]?.string else { throw GymError.invalidInput(GymLocalization.string("名称或日期无效")) }
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
        guard let date = format.date(from: day), format.string(from: date) == day else { throw GymError.invalidInput(GymLocalization.string("日期必须是有效 yyyy-MM-dd")) }
        let start = workout["start"]?.number ?? date.timeIntervalSince1970 * 1000
        let end = workout["end"]?.number ?? start
        guard start.isFinite, end.isFinite, start >= 0, end >= start, end <= Date().timeIntervalSince1970 * 1000 else { throw GymError.invalidInput(GymLocalization.string("训练开始或结束时间无效")) }
        func validateTicks(_ value: JSONValue) throws {
            if let raw = value.object {
                if let tick = raw["at"]?.number, tick < start || tick > end { throw GymError.invalidInput(GymLocalization.string("完成时间不在训练时间内")) }
                for v in raw.values { try validateTicks(v) }
            } else if let values = value.array { for v in values { try validateTicks(v) } }
        }
        if let entries = workout["entries"] { try validateTicks(entries) }
        for value in workout["entries"]?.array ?? [] {
            guard let entry = value.object else { throw GymError.invalidInput(GymLocalization.string("动作格式无效")) }
            for set in entry["sets"]?.array ?? [] {
                guard var raw = set.object else { throw GymError.invalidInput(GymLocalization.string("组格式无效")) }
                try SetSemantics.validateModes(raw, target: entry["target"]?.object ?? [:])
                raw["mode"] = .string(SetSemantics.mode(raw, target: entry["target"]?.object ?? [:]))
                try SetSemantics.validateCompletionConsistency(raw)
                try SetSemantics.validate(raw, completed: raw["done"]?.bool == true)
            }
        }
    }
}
