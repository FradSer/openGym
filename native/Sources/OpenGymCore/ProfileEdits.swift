import Foundation

extension WorkoutRepository {
    private func editableObject(_ value: JSONValue?) throws -> [String: JSONValue] {
        guard let value, value != .null else { return [:] }
        guard let object = value.object else { throw GymError.invalidInput(GymLocalization.string("原字段格式不受支持，已保留且未修改")) }
        return object
    }
    public func setDayNote(day: String, tag: String, text: String, clear: Bool = false, now: Date = Date()) throws {
        let format = DateFormatter(); format.locale = Locale(identifier:"en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
        guard let date = format.date(from: day), format.string(from: date) == day, day <= format.string(from: now),
              text.count <= 500, ["", "sick", "travel", "rest", "injured"].contains(tag) else { throw GymError.invalidInput(GymLocalization.string("日期备注无效")) }
        var notes = try editableObject(state.backup.raw["dayNotes"])
        var value = try editableObject(notes[day])
        value.removeValue(forKey:"tag"); value.removeValue(forKey:"text")
        if !clear {
            if !tag.isEmpty { value["tag"] = .string(tag) }
            let clean = text.trimmingCharacters(in:.whitespacesAndNewlines)
            if !clean.isEmpty { value["text"] = .string(clean) }
        }
        value["_ts"] = .number(now.timeIntervalSince1970 * 1000)
        notes[day] = .object(value)
        try setValue(key:"dayNotes", value:.object(notes))
    }
    public func setExerciseBarWeight(exerciseID: String, weight: Double?) throws {
        guard !exerciseID.isEmpty, weight == nil || (weight!.isFinite && (0...1000).contains(weight!)) else { throw GymError.invalidInput(GymLocalization.string("杆重无效")) }
        var values = try editableObject(state.backup.raw["barWeights"])
        if let old = values[exerciseID], old != .null, old.number == nil { throw GymError.invalidInput(GymLocalization.string("原杆重格式未知，未修改")) }
        values[exerciseID] = weight.map(JSONValue.number)
        try setValue(key:"barWeights", value:.object(values))
    }
    public func setExerciseDumbbellLoad(exerciseID: String, mode: String, now: Date = Date()) throws {
        guard !exerciseID.isEmpty, ["as","each","total"].contains(mode) else { throw GymError.invalidInput(GymLocalization.string("哑铃含义无效")) }
        var values = try editableObject(state.backup.raw["dbLoad"])
        var value = try editableObject(values[exerciseID])
        value["mode"] = .string(mode); value["_ts"] = .number(now.timeIntervalSince1970 * 1000)
        values[exerciseID] = .object(value)
        try setValue(key:"dbLoad", value:.object(values))
    }
}


/// Independent photo index validation; never drop unknown rows with compactMap before a write.
public enum ProgressPhotoIndex {
    public static func validated(_ value: JSONValue?) throws -> [[String: JSONValue]] {
        guard let value, value != .null else { return [] }
        guard let rows = value.array else { throw GymError.invalidInput(GymLocalization.string("照片索引格式未知，已保留并禁止增删")) }
        var seen = Set<String>()
        return try rows.map { row in
            guard let object = row.object, let id = object["id"]?.string,
                  UUID(uuidString:id) != nil, seen.insert(id).inserted else { throw GymError.invalidInput(GymLocalization.string("照片索引含未知记录或重复ID，已保留并禁止增删")) }
            return object
        }
    }
}
