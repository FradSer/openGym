import Foundation

extension WorkoutRepository {
    /// Persist an ordinary profile preference or auxiliary collection. Training state has dedicated APIs.
    public func setValue(key: String, value: JSONValue) throws {
        guard !["active", "workouts", "unit"].contains(key), !key.isEmpty, key.count <= 100 else {
            throw GymError.invalidInput(GymLocalization.string("此字段必须使用专用编辑操作"))
        }
        var next = state
        next.backup.raw[key] = value
        if key == "restSound" { next.backup.raw["classicChime"] = .bool(value.string == "classic") }
        try commit(next)
    }

    public func upsert(collection: String, item: [String: JSONValue]) throws {
        guard ["routines","customEx","bodyweight","measurements","customMeasurements","equipProfiles","checkins","checkIn","cards"].contains(collection),
              let id = item["id"]?.string, !id.isEmpty else { throw GymError.invalidInput(GymLocalization.string("集合或记录 ID 无效")) }
        var next = state
        var rows = next.backup.raw[collection]?.array ?? []
        if let i = rows.firstIndex(where: { $0.object?["id"]?.string == id }) { rows[i] = .object(item) }
        else { rows.append(.object(item)) }
        guard rows.count <= 20_000 else { throw GymError.invalidInput(GymLocalization.string("记录过多")) }
        next.backup.raw[collection] = .array(rows)
        try commit(next)
    }

    public func remove(collection: String, id: String) throws {
        guard ["routines","customEx","bodyweight","measurements","customMeasurements","equipProfiles","checkins","checkIn","cards"].contains(collection) else {
            throw GymError.invalidInput(GymLocalization.string("集合无效"))
        }
        var next = state
        next.backup.raw[collection] = .array((next.backup.raw[collection]?.array ?? []).filter { $0.object?["id"]?.string != id })
        if collection == "routines" {
            for key in ["week", "dayPlan"] {
                if var plan = next.backup.raw[key]?.object {
                    for (day, value) in plan {
                        if let ids = value.array { plan[day] = .array(ids.filter { $0.string != id }) }
                        else if value.string == id { plan.removeValue(forKey: day) }
                    }
                    next.backup.raw[key] = .object(plan)
                }
            }
            if var rotation = next.backup.raw["rotation"]?.object {
                rotation["sequence"] = .array((rotation["sequence"]?.array ?? []).filter { $0.string != id })
                next.backup.raw["rotation"] = .object(rotation)
            }
            // Queue shapes vary; do not silently alter a live queue without its scheduler.
            if next.backup.raw["queue"] != nil && next.backup.raw["queue"] != .null {
                throw GymError.invalidInput(GymLocalization.string("存在轮转队列，请先清除队列后删除例程"))
            }
        }
        try commit(next)
    }

    public func deleteWorkout(id: String) throws {
        var next = state
        next.backup.raw["workouts"] = .array((next.backup.raw["workouts"]?.array ?? []).filter { $0.object?["id"]?.string != id })
        try commit(next)
    }

    public func updateActive(name: String, notes: String) throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 200, notes.count <= 10_000 else {
            throw GymError.invalidInput(GymLocalization.string("名称或备注无效"))
        }
        try editActive { active in active["name"] = .string(name); active["note"] = .string(notes) }
    }

    public func addActiveEntry(exerciseID: String) throws {
        guard !exerciseID.isEmpty, exerciseID.count <= 200 else { throw GymError.invalidInput(GymLocalization.string("动作 ID 无效")) }
        try editActive { active in
            var entries = active["entries"]!.array!
            guard entries.count < 500 else { throw GymError.invalidInput(GymLocalization.string("动作过多")) }
            entries.append(.object(["id": .string(exerciseID), "sets": .array([]), "target": .object(defaultTarget(exerciseID: exerciseID))]))
            active["entries"] = .array(entries)
        }
    }
    public func removeActiveEntry(entryIndex: Int) throws {
        try editActive { active in
            var entries = active["entries"]!.array!
            guard entries.indices.contains(entryIndex) else { throw GymError.invalidInput(GymLocalization.string("动作不存在")) }
            entries.remove(at: entryIndex); active["entries"] = .array(entries)
        }
    }
    public func reorderActiveEntry(from: Int, to: Int) throws {
        try editActive { active in
            var entries = active["entries"]!.array!
            guard entries.indices.contains(from), entries.indices.contains(to) else { throw GymError.invalidInput(GymLocalization.string("动作位置无效")) }
            let row = entries.remove(at: from); entries.insert(row, at: to); active["entries"] = .array(entries)
        }
    }
    public func updateActiveEntry(entryIndex: Int, fields: [String: JSONValue]) throws {
        guard Set(fields.keys).isSubset(of: ["note","target","sg","ss","superset"]) else { throw GymError.invalidInput(GymLocalization.string("动作字段不可编辑")) }
        try editActiveEntry(entryIndex) { row in row.merge(fields) { _, new in new } }
    }
    public func addActiveSet(entryIndex: Int, fields: [String: JSONValue]) throws {
        var row = fields; row["done"] = .bool(false); row.removeValue(forKey: "at")
        try SetSemantics.validate(row, completed: false)
        try editActiveEntry(entryIndex) { entry in
            var sets = entry["sets"]!.array!
            guard sets.count < 500 else { throw GymError.invalidInput(GymLocalization.string("组数过多")) }
            sets.append(.object(row)); entry["sets"] = .array(sets)
        }
    }
    public func updateActiveSet(entryIndex: Int, setIndex: Int, fields: [String: JSONValue]) throws {
        guard fields["done"] == nil, fields["at"] == nil else { throw GymError.invalidInput(GymLocalization.string("请使用完成操作")) }
        try editActiveEntry(entryIndex) { entry in
            var sets = entry["sets"]!.array!
            guard sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
            var row = sets[setIndex].object!
            row.merge(fields) { _, new in new }
            try SetSemantics.validate(row, completed: row["done"]?.bool == true)
            sets[setIndex] = .object(row); entry["sets"] = .array(sets)
        }
    }
    public func deleteActiveSet(entryIndex: Int, setIndex: Int) throws {
        try editActiveEntry(entryIndex) { entry in
            var sets = entry["sets"]!.array!
            guard sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
            sets.remove(at: setIndex); entry["sets"] = .array(sets)
        }
    }
    public func setRest(seconds: Int, now: Date = Date()) throws {
        guard (0...3600).contains(seconds) else { throw GymError.invalidInput(GymLocalization.string("休息应为 0–3600 秒")) }
        var next = state
        next.restDeadline = seconds == 0 ? nil : now.timeIntervalSince1970 * 1000 + Double(seconds * 1000)
        // Skipping keeps the owner, so Cards and Focus still move on from the unit this rest was for.
        try commit(next)
    }
    func editActive(_ change: (inout [String: JSONValue]) throws -> Void) throws {
        guard var active = state.backup.active?.raw else { throw GymError.noActiveWorkout }
        try change(&active)
        var next = state; next.backup.raw["active"] = .object(active); try commit(next)
    }
    func editActiveEntry(_ index: Int, _ change: (inout [String: JSONValue]) throws -> Void) throws {
        try editActive { active in
            var entries = active["entries"]!.array!
            guard entries.indices.contains(index) else { throw GymError.invalidInput(GymLocalization.string("动作不存在")) }
            var entry = entries[index].object!; try change(&entry)
            entries[index] = .object(entry); active["entries"] = .array(entries)
        }
    }
}

extension WorkoutRepository {
    /// Starts at the routine's explicit prescription. Pyramid targets, planned warm-ups and
    /// per-set weights/rests come from the pure WarmupPyramid rules; progression still decides
    /// the work weights. Structures that would need the intensifier/back-off/legacy-warmup row
    /// builders are refused rather than flattened into ordinary reps.
    func routineWorkout(id: String, now: Date) throws -> [String: JSONValue] {
        guard let routine = (state.backup.raw["routines"]?.array ?? []).compactMap(\.object).first(where: { $0["id"]?.string == id }),
              let configs = routine["ex"]?.array, !configs.isEmpty else { throw GymError.invalidInput(GymLocalization.string("例程不存在或无动作")) }
        var entries: [JSONValue] = []
        for config in configs {
            guard let cfg = config.object, let exerciseID = cfg["id"]?.string else { throw GymError.invalidInput(GymLocalization.string("例程动作无效")) }
            try SetSemantics.validateModes(cfg)
            // Extra-row builders not carried by this port are refused, not silently dropped.
            for key in ["intensifier", "backoff", "warmup"] {
                if let value = cfg[key], value != .null, value != .array([]), value != .bool(false) {
                    throw GymError.invalidInput(GymLocalization.string("此例程含强化/递减/显式热身处方，未自动推断"))
                }
            }
            for key in ["pyramid", "pyramidWeight", "pyramidRest"] {
                if let value = cfg[key], value != .null, value.array == nil {
                    throw GymError.invalidInput(GymLocalization.string("金字塔处方格式无效，未自动推断"))
                }
            }
            let mode = SetSemantics.mode(cfg)
            let hasPyramid = (cfg["pyramid"]?.array?.isEmpty == false)
            let stride = cfg["side"]?.bool == true && mode == "reps" ? 2 : 1
            let pyramidList = hasPyramid ? Pyramid.normalize(cfg["pyramid"], stride: stride) : []
            if hasPyramid {
                // A pyramid is a reps plan; a time/cardio config carrying one is a malformed
                // structure (its rows would have no rep target), not a flat plan to guess.
                guard mode == "reps", !pyramidList.isEmpty, Pyramid.isPyramid(.object(cfg)) else {
                    throw GymError.invalidInput(GymLocalization.string("非次数组的金字塔目标无效，未自动推断"))
                }
            }
            // Upstream buildPlannedEntry: nextPrescription(S,cfg,routine) decides today's
            // weight/reps/sec/sets, then applyPrescription puts them on the planned rows.
            let plan = Progression.nextPrescription(.object(state.backup.raw), .object(cfg), .object(routine)).object ?? [:]
            let unit = state.backup.unit
            let step = mode == "reps"
                ? Progression.weightIncrement(.object(cfg), unit)
                : Progression.defaultIncrement(cfg["id"]?.string, unit)
            let assisted = WorkoutHistory.isAssistedCatalogueID(exerciseID)
                || cfg["assisted"]?.bool == true || cfg["target"]?.object?["assisted"]?.bool == true
            let eq = equipmentFor(exerciseID, cfg)
            let floor = BarEquipment.floor(.object(state.backup.raw), exID: exerciseID, eq: eq)
            let baseWeight = plan["weight"] ?? cfg["weight"] ?? .number(0)
            var workRows: [JSONValue]
            if hasPyramid {
                var built: [JSONValue] = []
                for i in pyramidList.indices {
                    let target = Pyramid.target(at: i, in: pyramidList)
                    var row: [String: JSONValue] = ["done": .bool(false), "mode": .string(mode)]
                    let plannedW = Pyramid.weight(at: i, in: .object(cfg))
                    row["w"] = plannedW > 0 ? .number(plannedW) : baseWeight
                    if target == .string(Pyramid.max) { row["r"] = .number(0); row["max"] = .bool(true) }
                    else { row["r"] = target }
                    if let rest = cfg["restSec"] { row["restSec"] = rest }
                    if cfg["restOff"]?.bool == true { row["restSec"] = .number(0) }
                    built.append(.object(row))
                }
                // pyramidRestFor counts work sets only; warm-ups are prepended below.
                for i in built.indices {
                    let own = Pyramid.restFor(target: .object(cfg), rows: built, i: i)
                    if own > 0, var row = built[i].object { row["restSec"] = .number(own); built[i] = .object(row) }
                }
                workRows = cfg["side"]?.bool == true && mode == "reps"
                    ? built.map { .object(Warmup.makeSide($0.object ?? [:])) }
                    : built
            } else {
                let decidedSets = plan["sets"]?.number
                let number = decidedSets ?? cfg["sets"]?.number ?? 3
                guard number.isFinite, number.rounded() == number, number >= 1, number <= 500 else { throw GymError.invalidInput(GymLocalization.string("计划组数无效")) }
                var row: [String: JSONValue] = ["done": .bool(false), "mode": .string(mode), "w": baseWeight]
                switch mode {
                case "time": row["sec"] = plan["sec"] ?? cfg["sec"] ?? cfg["seconds"] ?? cfg["durationSec"] ?? .number(30)
                case "cardio": row["min"] = cfg["min"] ?? .number(10); for key in ["speed", "incline"] { if let value = cfg[key] { row[key] = value } }
                default: row["r"] = plan["reps"] ?? cfg["reps"] ?? .number(8)
                }
                if let rest = cfg["restSec"] { row["restSec"] = rest }
                if cfg["restOff"]?.bool == true { row["restSec"] = .number(0) }
                if cfg["side"]?.bool == true && mode == "reps" {
                    let half = ((row["r"]?.number ?? 8) / 2).rounded()
                    let side: [String: JSONValue] = ["w": row["w"] ?? .number(0), "r": .number(half), "done": .bool(false)]
                    row["r"] = .number(half * 2)
                    row["sides"] = .object(["L": .object(side), "R": .object(side)])
                }
                if cfg["side"]?.bool == true && mode == "time" {
                    guard number <= 250 else { throw GymError.invalidInput(GymLocalization.string("左右侧计时组总数超过限制")) }
                    workRows = (0..<Int(number)).flatMap { _ in
                        ["L", "R"].map { side in var sideRow = row; sideRow["side"] = .string(side); return .object(sideRow) }
                    }
                } else {
                    workRows = Array(repeating: .object(row), count: Int(number))
                }
            }
            // An explicit mode keeps Warmup.build's cardio/time/reps choice in step with ours.
            var warmCfg = cfg; warmCfg["mode"] = .string(mode)
            let rows = Warmup.build(work: workRows, cfg: .object(warmCfg), step: .number(step), floor: floor, assisted: assisted)
            guard rows.count <= 500 else { throw GymError.invalidInput(GymLocalization.string("组数超过限制")) }
            for row in rows { try SetSemantics.validate(row.object ?? [:], completed: false) }
            var withFailure = rows
            if cfg["lastToFailure"]?.bool == true && mode != "cardio" {
                let count = cfg["side"]?.bool == true && mode == "time" ? 2 : 1
                for index in (withFailure.count - count)..<withFailure.count {
                    if var work = withFailure[index].object { work["failure"] = .bool(true); withFailure[index] = .object(work) }
                }
            }
            let prescribedRows = Progression.applyPrescription(.array(withFailure), .object(plan), step, floor, assisted).array ?? withFailure
            guard prescribedRows.count <= 500 else { throw GymError.invalidInput(GymLocalization.string("组数超过限制")) }
            let planned = Progression.plannedOf(.object(cfg)).object ?? [:]
            var target = defaultTarget(exerciseID: exerciseID, config: cfg)
            for key in ["weight", "reps", "sec", "sets", "rowReps"] {
                if let value = plan[key] { target[key] = value }
                else if key == "rowReps" { target.removeValue(forKey: key) }
            }
            var entry: [String: JSONValue] = ["id": .string(exerciseID), "target": .object(target), "planned": .object(planned), "sets": .array(prescribedRows)]
            if plan["policy"]?.string != "off" { entry["plan"] = .object(plan) }
            if let group = cfg["sg"] { entry["sg"] = group }
            if let note = cfg["note"] { entry["note"] = note }
            entries.append(.object(entry))
        }
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        let active: [String: JSONValue] = ["id": .string(UUID().uuidString), "name": routine["name"] ?? .string(GymLocalization.string("训练")), "d": .string(format.string(from: now)), "start": .number(now.timeIntervalSince1970 * 1000), "routineIds": .array([.string(id)]), "routineId": .string(id), "entries": .array(entries)]
        return active
    }

    /// Equipment drives the warm-up bar floor. The generated catalogue is an iOS-layer asset,
    /// so a routine slot or custom exercise carrying `eq` is the only equipment this core sees.
    private func equipmentFor(_ id: String, _ cfg: [String: JSONValue]) -> String? {
        if let eq = cfg["eq"]?.string { return eq }
        for item in (state.backup.raw["customEx"]?.array ?? []).compactMap(\.object) where item["id"]?.string == id {
            if let eq = item["eq"]?.string { return eq }
        }
        return nil
    }
}

extension WorkoutRepository {
    public func applyProfileFields(_ fields: [String: JSONValue]) throws {
        guard !fields.keys.contains(where: { ["active","workouts","unit"].contains($0) || $0.isEmpty || $0.count > 100 }) else { throw GymError.invalidInput(GymLocalization.string("批量资料不能替换训练或单位")) }
        var next = state; next.backup.raw.merge(fields) { _, new in new }; try commit(next)
    }
    public func uncompleteActiveSet(entryIndex: Int, setIndex: Int) throws {
        guard let active = state.backup.active, active.entries.indices.contains(entryIndex),
              active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
        var next = state; var workout = active.raw; var entries = workout["entries"]!.array!
        var entry = entries[entryIndex].object!; var sets = entry["sets"]!.array!; var row = sets[setIndex].object!
        row["done"] = .bool(false); row.removeValue(forKey: "at")
        if var sides = row["sides"]?.object {
            for key in ["L","R"] { if var side = sides[key]?.object { side["done"] = .bool(false); side.removeValue(forKey: "at"); sides[key] = .object(side) } }
            row["sides"] = .object(sides)
        }
        sets[setIndex] = .object(row); entry["sets"] = .array(sets); entries[entryIndex] = .object(entry)
        // Undoing a set leaves the rest alone (supersetFlow.js: an uncheck never stops the timer).
        workout["entries"] = .array(entries); next.backup.raw["active"] = .object(workout); try commit(next)
    }
    /// Un-ticks one side of a per-side set. The other side stays as it is, and a rest that is
    /// running keeps running, as for any undo.
    public func uncompleteActiveSetSide(entryIndex: Int, setIndex: Int, side: String) throws {
        guard ["L", "R"].contains(side) else { throw GymError.invalidInput(GymLocalization.string("只能撤销左侧或右侧")) }
        guard let active = state.backup.active, active.entries.indices.contains(entryIndex),
              active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("组不存在")) }
        var next = state; var workout = active.raw; var entries = workout["entries"]!.array!
        var entry = entries[entryIndex].object!; var sets = entry["sets"]!.array!; var row = sets[setIndex].object!
        guard var sides = row["sides"]?.object, var part = sides[side]?.object else {
            throw GymError.invalidInput(GymLocalization.string("这一组不是左右分别记录的组"))
        }
        part["done"] = .bool(false); part.removeValue(forKey: "at")
        sides[side] = .object(part); row["sides"] = .object(sides)
        row = SetSemantics.syncingSides(row)
        if row["sides"]?.object?.values.allSatisfy({ $0.object?["done"]?.bool != true }) == true { row.removeValue(forKey: "at") }
        sets[setIndex] = .object(row); entry["sets"] = .array(sets); entries[entryIndex] = .object(entry)
        workout["entries"] = .array(entries); next.backup.raw["active"] = .object(workout); try commit(next)
    }
}

extension WorkoutRepository {
    public func startRoutine(id: String, bodyweight:Double?=nil, now: Date = Date()) throws {
        try startRoutines(ids: [id], bodyweight: bodyweight, now: now)
    }
    public func startRoutines(ids: [String], bodyweight: Double? = nil, now: Date = Date()) throws {
        guard state.backup.active == nil else { throw GymError.activeWorkoutExists }
        guard !ids.isEmpty, Set(ids).count == ids.count else { throw GymError.invalidInput(GymLocalization.string("例程为空或重复")) }
        let routines = try ids.map { try routineWorkout(id: $0, now: now) }
        var active = routines[0]
        let entries: [JSONValue] = zip(ids, routines).flatMap { id, routine in
            (routine["entries"]?.array ?? []).map { value in
                guard ids.count > 1, var entry = value.object else { return value }
                entry["rid"] = .string(id)
                return .object(entry)
            }
        }
        guard entries.count <= 500 else { throw GymError.invalidInput(GymLocalization.string("合并后动作过多")) }
        active["entries"] = .array(entries)
        active["routineIds"] = .array(ids.map(JSONValue.string))
        active["name"] = .string(routines.map { $0["name"]?.string ?? GymLocalization.string("训练") }.joined(separator: " + "))
        active["bw"] = try sessionBodyweight(bodyweight)
        var next = state; next.backup.raw["active"] = .object(active); next.restDeadline = nil; next.restForEntry = nil; try commit(next)
    }
    public func appendRoutine(id: String, now: Date = Date()) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        let addition = try routineWorkout(id: id, now: now)
        guard !(active.raw["routineIds"]?.array ?? []).contains(.string(id)) else { throw GymError.invalidInput(GymLocalization.string("本次已包含此例程")) }
        try editActive { workout in
            let old = workout["entries"]?.array ?? []
            let added = addition["entries"]?.array ?? []
            guard old.count + added.count <= 500 else { throw GymError.invalidInput(GymLocalization.string("合并后动作过多")) }
            workout["entries"] = .array(old + added)
            workout["routineIds"] = .array((workout["routineIds"]?.array ?? []) + [.string(id)])
            workout["name"] = .string((workout["name"]?.string ?? GymLocalization.string("训练")) + " + " + (addition["name"]?.string ?? GymLocalization.string("例程")))
        }
    }
    /// Replacement is explicit and clears only the confirmed entry's sets.
    public func replaceActiveEntry(entryIndex: Int, exerciseID: String) throws {
        guard !exerciseID.isEmpty, exerciseID.count <= 200 else { throw GymError.invalidInput(GymLocalization.string("动作 ID 无效")) }
        try editActiveEntry(entryIndex) { entry in
            let group = entry["sg"]
            entry = ["id": .string(exerciseID), "sets": .array([]), "target": .object(defaultTarget(exerciseID: exerciseID))]
            if let group { entry["sg"] = group }
        }
    }
    public func keepActiveEntryInRoutine(entryIndex: Int, routineID: String) throws {
        guard let active = state.backup.active, active.entries.indices.contains(entryIndex) else { throw GymError.invalidInput(GymLocalization.string("动作不存在")) }
        guard var routine = (state.backup.raw["routines"]?.array ?? []).compactMap(\.object).first(where: { $0["id"]?.string == routineID }) else { throw GymError.invalidInput(GymLocalization.string("例程不存在")) }
        let entry = active.entries[entryIndex]
        let config = try routineConfig(from: entry)
        var list = routine["ex"]?.array ?? []
        guard !list.contains(where: { $0.object?["id"]?.string == entry.id }) else { throw GymError.invalidInput(GymLocalization.string("例程已有此动作，请在计划中编辑")) }
        list.append(.object(config)); routine["ex"] = .array(list); try upsert(collection: "routines", item: routine)
    }
}

extension WorkoutRepository {
    func defaultTarget(exerciseID: String, config: [String: JSONValue] = [:]) -> [String: JSONValue] {
        var target = config
        if target["dbLoad"] == nil, let mode = state.backup.raw["dbLoad"]?.object?[exerciseID]?.object?["mode"]?.string,
           ["as","each","total"].contains(mode) {
            target["dbLoad"] = .string(mode)
        }
        return target
    }
}

extension WorkoutRepository {
    public func keepWorkoutEntryInRoutine(workoutID: String, entryIndex: Int, routineID: String) throws {
        guard let workout = state.backup.workouts.first(where: { $0.id == workoutID }), workout.entries.indices.contains(entryIndex) else { throw GymError.invalidInput(GymLocalization.string("已保存训练动作不存在")) }
        guard var routine = (state.backup.raw["routines"]?.array ?? []).compactMap(\.object).first(where: { $0["id"]?.string == routineID }) else { throw GymError.invalidInput(GymLocalization.string("例程不存在")) }
        let entry = workout.entries[entryIndex]
        let config = try routineConfig(from: entry)
        var list = routine["ex"]?.array ?? []
        guard !list.contains(where: { $0.object?["id"]?.string == entry.id }) else { throw GymError.invalidInput(GymLocalization.string("例程已有此动作")) }
        list.append(.object(config));routine["ex"] = .array(list);try upsert(collection:"routines",item:routine)
    }
}

extension WorkoutRepository {
    public func setWorkoutLayout(_ layout:String) throws {
        guard ["cards","list","compact"].contains(layout) else {throw GymError.invalidInput(GymLocalization.string("布局无效"))}
        try editActive{$0["workoutView"] = .string(layout)}
    }
}


extension WorkoutRepository {
    /// Both active and saved entries use the same explicit prescription conversion.
    /// Unsupported complex records are refused rather than flattened into ordinary reps.
    private func routineConfig(from entry: WorkoutEntry) throws -> [String: JSONValue] {
        if let raw = entry.raw["target"], raw != .null, raw.object == nil { throw GymError.unsupportedWorkout }
        var config = entry.raw["target"]?.object ?? [:]
        try SetSemantics.validateModes(config)
        config["id"] = .string(entry.id)
        config["sets"] = config["sets"] ?? .number(Double(max(1, entry.sets.count)))
        guard let first = entry.sets.first else { return config }
        for set in entry.sets {
            try SetSemantics.validateModes(set.raw, target: config)
            try SetSemantics.validate(set.raw, completed: set.done)
        }
        guard entry.sets.allSatisfy({ SetSemantics.mode($0.raw, target: config) == SetSemantics.mode(first.raw, target: config) }),
              entry.sets.allSatisfy({ $0.raw["drops"] == nil && $0.raw["clusters"] == nil && ($0.raw["type"] == nil || $0.raw["type"]?.string == "straight") }) else {
            throw GymError.invalidInput(GymLocalization.string("混合模式或复杂追加组不能简化为例程；请在计划中明确编辑处方"))
        }
        let mode = SetSemantics.mode(first.raw, target: config)
        config["mode"] = .string(mode)
        config["weight"] = config["weight"] ?? first.raw["w"]
        if mode == "time" {
            config["sec"] = config["sec"] ?? config["seconds"] ?? config["durationSec"] ?? first.raw["sec"] ?? first.raw["seconds"] ?? first.raw["durationSec"]
        } else if mode == "cardio" {
            for key in ["min", "speed", "incline"] { config[key] = config[key] ?? first.raw[key] }
        } else {
            config["reps"] = config["reps"] ?? first.raw["r"]
        }
        if let sides = first.raw["sides"]?.object {
            guard mode == "reps", let left = sides["L"]?.object, let right = sides["R"]?.object,
                  let reps = left["r"]?.number, reps == right["r"]?.number,
                  let weight = left["w"]?.number, weight == right["w"]?.number else {
                throw GymError.invalidInput(GymLocalization.string("不对称左右侧不能简化为例程；请手动编辑处方"))
            }
            config["side"] = .bool(true)
            config["reps"] = .number(reps * 2)
            config["weight"] = .number(weight)
        }
        return config
    }
}
