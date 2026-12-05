import Foundation

extension WorkoutRepository {
    /// Port of upstream units.js for stored load/bodyweight fields. Per-unit inventories stay untouched.
    /// Bar overrides require exercise/bar metadata; refuse that case rather than silently misconvert.
    public func changeUnit(to: String) throws {
        guard ["kg","lb"].contains(to) else { throw GymError.invalidInput(GymLocalization.string("单位无效")) }
        let from = state.backup.unit
        guard to != from else { return }
        guard state.backup.raw["barWeights"] == nil || state.backup.raw["barWeights"] == .null || state.backup.raw["barWeights"] == .object([:]) else {
            throw GymError.invalidInput(GymLocalization.string("含器械杆重覆盖，需先在原 openGym 转换单位后重新导入"))
        }
        for key in ["routines", "bodyweight"] {
            if let value = state.backup.raw[key], value != .null, value.array == nil { throw GymError.invalidInput(GymLocalization.string("重量集合格式未知，未转换单位")) }
        }
        for key in ["rateGoal", "exWeights"] {
            if let value = state.backup.raw[key], value != .null, value.object == nil { throw GymError.invalidInput(GymLocalization.string("重量配置格式未知，未转换单位")) }
        }
        let factor = to == "lb" ? 2.2046226218 : 1 / 2.2046226218
        func convert(_ value: JSONValue?, body: Bool = false) throws -> JSONValue? {
            guard let value, value != .null else { return value }
            guard let number = value.number, number.isFinite else { throw GymError.invalidInput(GymLocalization.string("重量格式未知，未转换单位")) }
            let grid = body ? 10.0 : (to == "lb" ? 2.0 : 4.0)
            return .number((number * factor * grid).rounded() / grid)
        }
        func target(_ value: JSONValue) throws -> JSONValue {
            guard value != .null else { return value }
            guard var v = value.object else { throw GymError.invalidInput(GymLocalization.string("处方格式未知，未转换单位")) }
            try SetSemantics.validateModes(v)
            if v["weight"] != nil { v["weight"] = try convert(v["weight"]) }
            if SetSemantics.mode(v) == "reps", v["inc"] != nil { v["inc"] = try convert(v["inc"]) }
            for key in ["warmup", "pyramidWeight"] {
                if let raw = v[key], raw != .null, raw.array == nil { throw GymError.invalidInput(GymLocalization.string("复杂处方格式未知，未转换单位")) }
            }
            if let warmups = v["warmup"]?.array { v["warmup"] = .array(try warmups.map(target)) }
            if let weights = v["pyramidWeight"]?.array { v["pyramidWeight"] = .array(try weights.map { try convert($0) ?? $0 }) }
            return .object(v)
        }
        func row(_ value: JSONValue) throws -> JSONValue {
            guard var v = value.object else { throw GymError.invalidInput(GymLocalization.string("组格式未知，未转换单位")) }
            try SetSemantics.validateModes(v)
            if let sides = v["sides"], sides != .null {
                guard let object = sides.object, object["L"]?.object != nil, object["R"]?.object != nil else { throw GymError.invalidInput(GymLocalization.string("左右侧格式未知，未转换单位")) }
            }
            if let drops = v["drops"], drops != .null, drops.array == nil { throw GymError.invalidInput(GymLocalization.string("递减组格式未知，未转换单位")) }
            if let sides = v["sides"]?.object {
                let converted = try sides.mapValues(row); v["sides"] = .object(converted)
                v["w"] = .number(max(converted["L"]?.object?["w"]?.number ?? 0, converted["R"]?.object?["w"]?.number ?? 0))
            } else if v["w"] != nil { v["w"] = try convert(v["w"]) }
            if let drops = v["drops"]?.array { v["drops"] = .array(try drops.map(row)) }
            return .object(v)
        }
        func session(_ value: JSONValue) throws -> JSONValue {
            guard var w = value.object else { return value }
            w["entries"] = .array(try (w["entries"]?.array ?? []).map { entry in
                guard var e = entry.object else { return entry }
                if e["topW"] != nil { e["topW"] = try convert(e["topW"]) }
                for key in ["target","planned"] { if let v = e[key] { e[key] = try target(v) } }
                e["sets"] = .array(try (e["sets"]?.array ?? []).map(row)); return .object(e)
            })
            if w["bw"] != nil { w["bw"] = try convert(w["bw"], body: true) }
            // Drop stale derived cache; full equipment-aware volume is not ported.
            w.removeValue(forKey: "vol")
            return .object(w)
        }
        var next = state; var raw = next.backup.raw
        raw["unit"] = .string(to)
        if raw["targetW"] != nil { raw["targetW"] = try convert(raw["targetW"], body: true) }
        if let bw = raw["bodyweight"]?.array {
            raw["bodyweight"] = .array(try bw.map { item in
                guard var v = item.object else { throw GymError.invalidInput(GymLocalization.string("体重记录格式未知，未转换单位")) }; v["w"] = try convert(v["w"], body: true); return .object(v)
            })
        }
        if var goal = raw["rateGoal"]?.object, goal["by"]?.string == "w" {
            for key in ["lo","hi"] {
                guard let number = goal[key]?.number, number.isFinite else { throw GymError.invalidInput(GymLocalization.string("体重目标范围未知，未转换单位")) }
                goal[key] = .number((number * factor * 100).rounded() / 100)
            }
            raw["rateGoal"] = .object(goal)
        }
        if let weights = raw["exWeights"]?.object {
            raw["exWeights"] = .object(try weights.mapValues { v in
                if var obj = v.object { obj["w"] = try convert(obj["w"]); return .object(obj) }
                return try convert(v) ?? v
            })
        }
        if let routines = raw["routines"]?.array {
            raw["routines"] = .array(try routines.map { value in
                guard var r = value.object else { throw GymError.invalidInput(GymLocalization.string("例程格式未知，未转换单位")) }
                guard let entries = r["ex"]?.array else { throw GymError.invalidInput(GymLocalization.string("例程动作格式未知，未转换单位")) }; r["ex"] = .array(try entries.map(target)); return .object(r)
            })
        }
        raw["workouts"] = .array(try (raw["workouts"]?.array ?? []).map(session))
        if let active = raw["active"], active != .null { raw["active"] = try session(active) }
        next.backup.raw = raw; try commit(next)
    }
}
