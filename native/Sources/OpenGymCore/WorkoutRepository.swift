import Foundation

/// A single-writer local repository. Call from one serial context (the iOS main actor).
/// Every mutation is committed to disk before it becomes visible in memory.
public final class WorkoutRepository {
    public let fileURL: URL
    public private(set) var state: NativeState
    /// Per mounted session, like upstream's progressHighWater ref: the largest number of
    /// simultaneously completed sets seen per entry, so an uncheck/re-check does not replay the
    /// flow. Never persisted; a different active workout starts it over.
    private var progressHighWater: [Int: Int] = [:]
    private var highWaterWorkoutID: String?

    public init(fileURL: URL) throws {
        self.fileURL = fileURL
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let data = try Data(contentsOf: fileURL)
            do {
                guard let envelope = try JSONDecoder().decode(JSONValue.self, from: data).object,
                      envelope["format"]?.string == "opengym-native-v1",
                      let backup = envelope["backup"]?.object else { throw GymError.corruptStore }
                if let timer = envelope["restDeadline"], timer != .null, timer.number == nil { throw GymError.corruptStore }
                if let owner = envelope["restForEntry"], owner != .null, owner.number == nil { throw GymError.corruptStore }
                state = NativeState(backup: try OpenGymBackup(raw: backup), restDeadline: envelope["restDeadline"]?.number,
                                    restForEntry: envelope["restForEntry"]?.number.flatMap { Int(exactly: $0.rounded()) })
            } catch { throw GymError.corruptStore }
        } else { state = NativeState() }
    }

    func commit(_ candidate: NativeState) throws {
        try OpenGymBackup.validate(candidate.backup.raw)
        var envelope: [String: JSONValue] = ["format": .string("opengym-native-v1"), "backup": .object(candidate.backup.raw)]
        envelope["restDeadline"] = candidate.restDeadline.map(JSONValue.number) ?? .null
        envelope["restForEntry"] = candidate.restForEntry.map { .number(Double($0)) } ?? .null
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(JSONValue.object(envelope))
        // Never write values that this repository's guarded decoder cannot recover.
        do { _ = try JSONDecoder().decode(JSONValue.self, from: data) }
        catch { throw GymError.invalidInput(GymLocalization.string("数据数值超出可安全恢复范围")) }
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

    /// Atomically adopt a whole merged state document after a 409 merge. The caller
    /// owns the merge; this only validates, persists, and then exposes the new state.
    /// `active` stays with the local caller exactly as `mergeStates` leaves it.
    public func replaceState(_ document: [String: JSONValue]) throws {
        var candidate = state
        candidate.backup.raw = document
        try commit(candidate)
    }

    public func startWorkout(name: String, exerciseIDs: [String], bodyweight:Double?=nil, now: Date = Date()) throws {
        guard state.backup.active == nil else { throw GymError.activeWorkoutExists }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let ids = exerciseIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !name.isEmpty, name.count <= 200, ids.count <= 100,
              ids.allSatisfy({ !$0.isEmpty && $0.count <= 200 }), Set(ids).count == ids.count else {
            throw GymError.invalidInput(GymLocalization.string("训练名称或动作 ID 为空、重复或过长"))
        }
        let date = DateFormatter(); date.calendar = Calendar(identifier: .gregorian); date.locale = Locale(identifier: "en_US_POSIX"); date.dateFormat = "yyyy-MM-dd"
        var next = state
        let entries = ids.map { JSONValue.object(["id": .string($0), "sets": .array([]), "target": .object(defaultTarget(exerciseID: $0))]) }
        next.backup.raw["active"] = .object([
            "id": .string(UUID().uuidString), "name": .string(name), "d": .string(date.string(from: now)),
            "start": .number(try milliseconds(now)), "routineIds": .array([]), "entries": .array(entries), "bw": try sessionBodyweight(bodyweight)
        ])
        next.restDeadline = nil; next.restForEntry = nil
        try commit(next)
    }

    public func addSet(entryIndex: Int, weight: Double, reps: Int) throws {
        guard weight.isFinite, weight >= 0, weight <= 100_000, reps > 0, reps <= 10_000 else { throw GymError.invalidInput(GymLocalization.string("重量或次数超出范围")) }
        try updateEntry(entryIndex) { entry in
            var sets = entry["sets"]!.array!
            guard sets.count < 500 else { throw GymError.invalidInput(GymLocalization.string("组数超过限制")) }
            sets.append(.object(["w": .number(weight), "r": .number(Double(reps)), "done": .bool(false)]))
            entry["sets"] = .array(sets)
        }
    }

    /// A repeated completion is a no-op, preserving the original timestamp and rest deadline.
    public func completeSet(entryIndex: Int, setIndex: Int, now: Date = Date()) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.entries.indices.contains(entryIndex), active.entries[entryIndex].sets.indices.contains(setIndex) else { throw GymError.invalidInput(GymLocalization.string("动作或组不存在")) }
        guard active.isEditable else { throw GymError.unsupportedWorkout }
        let row = active.entries[entryIndex].sets[setIndex]
        guard let w = row.weight, w.isFinite, w >= 0, let r = row.reps, r > 0 else { throw GymError.invalidInput(GymLocalization.string("组缺少有效重量或次数")) }
        if row.done { return }
        let stamp = try milliseconds(now)
        guard stamp >= (active.start ?? 0) else { throw GymError.invalidInput(GymLocalization.string("完成时间早于开始时间")) }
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
        }) else { throw GymError.invalidInput(GymLocalization.string("组时间戳不在训练时间范围内")) }
        guard end >= (active.start ?? 0) else { throw GymError.invalidInput(GymLocalization.string("结束时间早于开始时间")) }
        // A finished session is built by the pure upstream-ported reducer. It keeps unknown
        // active-session metadata, writes topW/target/routineIds/prs and tidies supersets.
        // Records are read against history that does not yet contain this session.
        let isBackfill = active.raw["backfill"] != nil && active.raw["backfill"] != .null
        let sessionEnd = WorkoutHistory.sessionEnd(active.raw, now: end)
        guard sessionEnd >= (active.start ?? 0), sessionEnd <= end else { throw GymError.invalidInput(GymLocalization.string("组时间戳不在训练时间范围内")) }
        let records: (weightIDs: [String], e1prs: [JSONValue]) = isBackfill
            ? (weightIDs: [], e1prs: [])
            : Self.recordPRs(active: active.raw, history: state.backup.raw)
        var finished = WorkoutHistory.buildCompletedWorkout(active.raw, end: sessionEnd, prs: records.weightIDs.map(JSONValue.string))
        for key in ["vol", "nativeSetTimer"] { finished.removeValue(forKey: key) }
        if let volume = Self.workoutVolume(finished) { finished["vol"] = .number(volume) }
        // Estimated-1RM records sit beside, never inside, the weight-PR id list.
        finished["e1prs"] = .array(records.e1prs)
        var next = state
        var workouts = next.backup.raw["workouts"]!.array!
        guard !next.backup.workouts.contains(where: { $0.id == active.id }) else { throw GymError.invalidInput(GymLocalization.string("训练 ID 已存在")) }
        workouts.append(.object(finished)); next.backup.raw["workouts"] = .array(workouts)
        // A rotation pass this app manages starts its next pass the moment the last session
        // lands (rotation.js); a planner's queue is left alone, to complete and wait for its
        // writer. A session redone first starts the pass over from it.
        var raw = next.backup.raw
        let day = DateFormatter(); day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX"); day.dateFormat = "yyyy-MM-dd"
        let today = day.string(from: now)
        Rotation.restartOnRedo(&raw, w: finished, today: today)
        Rotation.refillAfter(&raw, w: finished, today: today, now: end)
        next.backup.raw = raw
        if !isBackfill { Self.updateExerciseWeights(&finished, in: &next.backup.raw) }
        next.backup.raw["active"] = .null; next.backup.raw["nativeSetTimer"] = .null
        next.restDeadline = nil; next.restForEntry = nil
        try commit(next)
    }

    /// Records at Finish (sheets.jsx doFinishWorkout). Weight PRs: a completed non-warm-up
    /// row's best load beats every prior load for that exercise, with assistance machines
    /// counting less. Estimated-1RM records: OneRM.is1RMRecord against history that does not
    /// yet contain this session, using the profile's formula. A heavier estimate without a
    /// heavier top set is its own kind of progress, so it is reported separately and never
    /// read as a load PR. Unknown active-session fields survive; history is only read.
    private static func recordPRs(active: [String: JSONValue], history: [String: JSONValue]) -> ([String], [JSONValue]) {
        let pastWorkouts = (history["workouts"]?.array ?? []).compactMap(\.object)
        let customEx = (history["customEx"]?.array ?? []).compactMap(\.object)
        let activeEntries = (active["entries"]?.array ?? []).compactMap(\.object)
        let formula = OneRM.formulaOf(history)
        let assistedIDs = Self.assistedIDs(active: activeEntries, history: pastWorkouts, customEx: customEx)
        var prs: [String] = []
        var e1prs: [JSONValue] = []
        for entry in activeEntries {
            guard let id = entry["id"]?.string, !id.isEmpty else { continue }
            let assisted = Self.assisted(id: id, entry: entry, customEx: customEx)
            var best = 0.0
            for row in (entry["sets"]?.array ?? []).compactMap(\.object) {
                guard row["done"]?.bool == true, !Self.isWarmup(row),
                      let w = row["w"]?.number, w > 0 else { continue }
                best = best == 0 ? w : (assisted ? min(best, w) : max(best, w))
            }
            var prior = 0.0
            for workout in pastWorkouts {
                for old in (workout["entries"]?.array ?? []).compactMap(\.object) where old["id"]?.string == id {
                    guard let top = WorkoutHistory.bestWeightForEntry(old), top > 0 else { continue }
                    prior = prior == 0 ? top : (assisted ? min(prior, top) : max(prior, top))
                }
            }
            let beats = best > 0 && (prior <= 0 || (assisted ? best < prior : best > prior))
            if beats && !prs.contains(id) { prs.append(id) }
            // Upstream reports the estimate only when it is not already a load PR, and once
            // per exercise. Assisted shapes are excluded by their own flag or catalogue id.
            if !prs.contains(id), !e1prs.contains(where: { $0.object?["id"]?.string == id }),
               let rec = OneRM.is1RMRecord(history, entry: entry, formula: formula, assistedIDs: assistedIDs) {
                e1prs.append(.object([
                    "id": .string(id), "est": .number(rec.est), "w": .number(rec.w),
                    "r": .number(Double(rec.r)), "prev": .number(rec.prev ?? 0)
                ]))
            }
        }
        return (prs, e1prs)
    }

    /// Assist IDs that OneRM must skip: custom exercises declared `assisted: true`, plus the
    /// catalogue's assistance machines among every exercise this comparison can touch. Their
    /// load is help given, so a rising Epley estimate would mean getting weaker (issue #232).
    private static func assistedIDs(active: [[String: JSONValue]], history: [[String: JSONValue]], customEx: [[String: JSONValue]]) -> Set<String> {
        var ids = Set<String>()
        for custom in customEx where custom["assisted"]?.bool == true {
            if let id = custom["id"]?.string, !id.isEmpty { ids.insert(id) }
        }
        var seen = Set<String>()
        for entry in active + history.flatMap({ ($0["entries"]?.array ?? []).compactMap(\.object) }) {
            guard let id = entry["id"]?.string, !id.isEmpty, seen.insert(id).inserted else { continue }
            if WorkoutHistory.isAssistedCatalogueID(id) { ids.insert(id) }
        }
        return ids
    }

    private static func assisted(id: String, entry: [String: JSONValue], customEx: [[String: JSONValue]]) -> Bool {
        if let flag = entry["assisted"]?.bool { return flag }
        if let flag = entry["target"]?.object?["assisted"]?.bool { return flag }
        if let custom = customEx.first(where: { $0["id"]?.string == id }),
           let flag = custom["assisted"]?.bool { return flag }
        return WorkoutHistory.isAssistedCatalogueID(id)
    }

    private static func isWarmup(_ row: [String: JSONValue]) -> Bool {
        if let phase = row["phase"]?.string?.lowercased(), ["warmup", "warm-up", "warm_up"].contains(phase) { return true }
        return row["warmup"]?.bool == true
    }

    /// Completed work rows, excluding warm-ups, with drop-set bursts. Mirrors
    /// history.js workoutVolume without the dumbbell `volumeFactor` (the native
    /// repository has no exercise catalogue to determine per-bell semantics).
    private static func workoutVolume(_ workout: [String: JSONValue]) -> Double? {
        var total = 0.0
        for entry in (workout["entries"]?.array ?? []).compactMap(\.object) {
            for row in (entry["sets"]?.array ?? []).compactMap(\.object) where !Self.isWarmup(row) {
                total += SetSemantics.volume(row)
            }
        }
        return total
    }

    /// Confirmed best load per exercise, exactly the Finish path's exWeights update.
    private static func updateExerciseWeights(_ workout: inout [String: JSONValue], in state: inout [String: JSONValue]) {
        var weights = state["exWeights"]?.object ?? [:]
        let customEx = (state["customEx"]?.array ?? []).compactMap(\.object)
        for entry in (workout["entries"]?.array ?? []).compactMap(\.object) {
            guard let id = entry["id"]?.string, let best = WorkoutHistory.bestWeightForEntry(entry), best > 0 else { continue }
            let previous = weights[id]?.object?["w"]?.number ?? 0
            let assisted = Self.assisted(id: id, entry: entry, customEx: customEx)
            guard best > 0, previous <= 0 || (assisted ? best < previous : best > previous) else { continue }
            weights[id] = .object(["w": .number(best), "d": workout["d"] ?? .null])
        }
        state["exWeights"] = .object(weights)
    }

    /// Clears only the explicitly cancelled active session, never the history.
    public func cancelWorkout() throws {
        guard state.backup.active != nil else { throw GymError.noActiveWorkout }
        var next = state; next.backup.raw["active"] = .null; next.backup.raw["nativeSetTimer"] = .null
        next.restDeadline = nil; next.restForEntry = nil
        try commit(next)
    }
    public func restRemaining(now: Date = Date()) -> Int {
        guard let deadline = state.restDeadline, deadline.isFinite else { return 0 }
        let remaining = (deadline - now.timeIntervalSince1970 * 1000) / 1000
        guard remaining.isFinite else { return 0 }
        return Int(min(3600, max(0, ceil(remaining))))
    }

    /// The marker (`active.cur`), clamped to the entries; 0 when it was never set.
    static func marker(_ workout: Workout) -> Int {
        guard let raw = workout.raw["cur"]?.number, raw.isFinite, let value = Int(exactly: raw.rounded()) else { return 0 }
        return min(max(value, 0), max(0, workout.entries.count - 1))
    }

    /// Marks the validated, stamped `row` done, applies what the tick does to the marker and the
    /// rest (WorkoutFlow.setCompletion), and commits. Returns that decision. Callers refuse a set
    /// that was already done, so a completion is always new progress here.
    @discardableResult
    func commitCompletedSet(entryIndex: Int, setIndex: Int, row: [String: JSONValue], stamp: Double,
                            clearSetTimer: Bool = false) throws -> WorkoutFlow.SetCompletion? {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        if highWaterWorkoutID != active.id { highWaterWorkoutID = active.id; progressHighWater = [:] }
        var next = state
        var workout = active.raw
        var entries = workout["entries"]!.array!
        var entry = entries[entryIndex].object!
        var sets = entry["sets"]!.array!
        sets[setIndex] = .object(row)
        entry["sets"] = .array(sets)
        entries[entryIndex] = .object(entry)
        let profile = next.backup.raw
        // Upstream folds finished units away in the list layouts only.
        let layout = workout["workoutView"]?.string ?? profile["workoutView"]?.string ?? "list"
        let collapse = layout != "cards" && (workout["collapseCompleted"]?.bool ?? (profile["collapseCompleted"]?.bool == true))
        let cur = workout["cur"]?.number.flatMap { $0.isFinite ? Int(exactly: $0.rounded()) : nil } ?? 0
        let completion = WorkoutFlow.setCompletion(
            entries: entries.compactMap(\.object), index: entryIndex, setIndex: setIndex,
            previousHighWater: progressHighWater[entryIndex] ?? 0,
            profile: .init(restSec: profile["restSec"]?.number, warmupRestSec: profile["warmupRestSec"]?.number,
                           nextRestSec: profile["nextRestSec"]?.number, collapseCompleted: collapse),
            cur: cur, timerRunning: state.restDeadline.map { $0 > stamp } ?? false)
        if let completion {
            if let marker = completion.nextEntry { workout["cur"] = .number(Double(marker)) }
            switch completion.rest {
            case .keep: break
            case .stop: next.restDeadline = nil; next.restForEntry = nil
            case .start(let seconds, _):
                // "No timer" stops the rest that was running; nothing replaces it.
                if seconds.isFinite, seconds > 0 {
                    next.restDeadline = stamp + min(3600, seconds) * 1000
                    next.restForEntry = entryIndex
                } else {
                    next.restDeadline = nil; next.restForEntry = nil
                }
            }
        }
        workout["entries"] = .array(entries)
        next.backup.raw["active"] = .object(workout)
        if clearSetTimer { next.backup.raw["nativeSetTimer"] = .null }
        try commit(next)
        if let completion { progressHighWater[entryIndex] = completion.highWater }
        return completion
    }

    /// Where Cards and Focus move on their own once the rest for a finished unit has run out
    /// (#532, #1017): the next unit with work left, its first exercise. Returns the entry the
    /// marker moved to, or nil when it stays put: no rest owner, a rest still counting down, the
    /// unit unfinished, the screen already moved on, or the session's last unit. The caller
    /// decides when a rest has ended.
    @discardableResult
    public func advanceAfterRest(now: Date = Date()) throws -> Int? {
        guard let active = state.backup.active, let forIdx = state.restForEntry,
              active.entries.indices.contains(forIdx) else { return nil }
        if let deadline = state.restDeadline, deadline > now.timeIntervalSince1970 * 1000 { return nil }
        let entries = active.entries.map(\.raw)
        let cur = Self.marker(active)
        // #1017: with "Next exercise when the rest ends" on (the default), weighted work moves on too.
        let every = state.backup.raw["autoNextExercise"]?.bool != false
        let to = WorkoutFlow.advanceAfterTimedRest(entries, WorkoutFlow.units(entries), forIdx: forIdx, cur: cur) { idx in
            every || SetSemantics.mode([:], target: entries[idx]["target"]?.object ?? [:]) == "time"
        }
        guard let to, to != cur else { return nil }
        try editActive { $0["cur"] = .number(Double(to)) }
        return to
    }
    private func updateEntry(_ index: Int, edit: (inout [String: JSONValue]) throws -> Void) throws {
        guard let active = state.backup.active else { throw GymError.noActiveWorkout }
        guard active.isEditable else { throw GymError.unsupportedWorkout }
        guard active.entries.indices.contains(index) else { throw GymError.invalidInput(GymLocalization.string("动作不存在")) }
        var next = state; var workout = active.raw; var entries = workout["entries"]!.array!
        var entry = entries[index].object!; try edit(&entry)
        entries[index] = .object(entry); workout["entries"] = .array(entries)
        next.backup.raw["active"] = .object(workout)
        try commit(next)
    }
    private func milliseconds(_ date: Date) throws -> Double {
        let n = date.timeIntervalSince1970 * 1000
        guard n.isFinite, n >= 0 else { throw GymError.invalidInput(GymLocalization.string("时间无效")) }; return n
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
