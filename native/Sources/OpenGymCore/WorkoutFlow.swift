// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Pure port of frontend/src/lib/supersetFlow.js and queue.js. Entries, workouts,
/// routines and the queue are JSONValue documents; this file performs no I/O and
/// never mutates its inputs.
public enum WorkoutFlow {
    public typealias Doc = [String: JSONValue]
    public typealias Units = [[Int]]

    // MARK: - JSON helpers mirroring JS Number(v), truthiness and array reads

    private static func object(_ value: JSONValue?) -> Doc { value?.object ?? [:] }
    private static func array(_ value: JSONValue?) -> [JSONValue] { value?.array ?? [] }
    private static func number(_ value: JSONValue?) -> Double {
        guard let value else { return .nan }
        switch value {
        case .number(let n): return n
        case .string(let s): return Double(s) ?? .nan
        case .bool(let b): return b ? 1 : 0
        case .null: return 0
        case .array(let a): return a.isEmpty ? 0 : (a.count == 1 ? number(a[0]) : .nan)
        case .object: return .nan
        }
    }
    private static func finite(_ value: JSONValue?) -> Double? {
        let n = number(value)
        return n.isFinite ? n : nil
    }
    private static func text(_ value: JSONValue?) -> String {
        guard let value else { return "undefined" }
        switch value {
        case .string(let s): return s
        case .number(let n): return n.isFinite && n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .array, .object: return "[object Object]"
        }
    }
    private static func rounded(_ value: Double) -> Double { floor(value + 0.5) }

    /// `hasWork`: at least one unchecked set remains on this entry.
    public static func hasWork(_ entries: [Doc], _ index: Int) -> Bool {
        guard entries.indices.contains(index) else { return false }
        return array(entries[index]["sets"]).contains { row in
            object(row)["done"]?.bool != true
        }
    }

    // MARK: - supersetFlow.js

    public static func stepUnitIndex(_ entries: [Doc], _ units: Units, from: Int, dir: Int, skipDone: Bool = false) -> Int {
        let n = from + dir
        guard n >= 0, n < units.count else { return -1 }
        guard skipDone, dir != 0 else { return n }
        var i = n
        while i >= 0, i < units.count {
            if units[i].contains(where: { hasWork(entries, $0) }) { return i }
            i += dir
        }
        return n
    }

    public static func nextUnfinishedUnit(_ entries: [Doc], _ units: Units, fromIdx: Int) -> [Int]? {
        guard !units.isEmpty else { return nil }
        let current = units.firstIndex { $0.contains(fromIdx) }
        let ordered: Units
        if let current {
            ordered = Array(units[(current + 1)...]) + Array(units[..<current])
        } else { ordered = units }
        return ordered.first { unit in unit.contains { hasWork(entries, $0) } }
    }

    public static func insertionIndexAfterCurrentUnit(_ units: Units, currentIndex: Int, entryCount: Int) -> Int {
        let length = Swift.max(0, Int(number(.number(Double(entryCount))).isFinite ? number(.number(Double(entryCount))) : 0))
        guard let unit = units.first(where: { $0.contains(currentIndex) }), !unit.isEmpty else { return length }
        return min(length, (unit.max() ?? length - 1) + 1)
    }

    public struct Progress: Equatable, Sendable {
        public let isNew: Bool
        public let highWater: Int
    }
    public static func setProgressHighWater(_ entry: Doc?, previous: Int = 0) -> Progress {
        let done = array(entry?["sets"]).reduce(0) { count, row in
            count + (object(row)["done"]?.bool == true ? 1 : 0)
        }
        return Progress(isNew: done > previous, highWater: Swift.max(previous, done))
    }

    public static func restAfterSet(unitDone: Bool, lastUnit: Bool) -> Bool { !unitDone || !lastUnit }
    public static func restOnRecheck(timerRunning: Bool, unitDone: Bool, lastUnit: Bool) -> Bool {
        !timerRunning && restAfterSet(unitDone: unitDone, lastUnit: lastUnit)
    }

    /// `supersetMeta(list, unit, {onTarget:true})`: first group member that carries
    /// an sgRest speaks for the whole group.
    private static func supersetRest(_ entries: [Doc], _ unit: [Int]) -> Double {
        for idx in unit {
            let fields = entries.indices.contains(idx) ? object(entries[idx]["target"]) : [:]
            if let n = finite(fields["sgRest"]), n > 0 { return rounded(n) }
        }
        return 0
    }

    public static func ownExerciseRest(_ target: Doc?) -> Double? {
        let v = rounded(number(target?["restSec"]))
        if v.isFinite, v > 0 { return v }
        return target?["restOff"] == .bool(true) ? 0 : nil
    }

    public static func restSecFor(_ entries: [Doc], _ unit: [Int]?, _ defaultRestSec: Double?, _ setRest: (idx: Int, sec: Double)? = nil) -> Double {
        let fallback = (defaultRestSec ?? .nan) > 0 ? (defaultRestSec ?? 0) : 0
        let idxs = unit?.isEmpty == false ? unit! : []
        guard !idxs.isEmpty else { return fallback }
        if idxs.count > 1 {
            let group = supersetRest(entries, idxs)
            if group > 0 { return group }
        }
        return idxs.reduce(0.0) { longest, idx in
            let own: Double
            if let setRest, setRest.idx == idx, setRest.sec > 0 {
                own = setRest.sec
            } else {
                own = ownExerciseRest(entries.indices.contains(idx) ? object(entries[idx]["target"]) : nil) ?? fallback
            }
            return Swift.max(longest, own)
        }
    }

    public static func isWarmup(_ row: Doc) -> Bool {
        if let phase = row["phase"]?.string, !phase.isEmpty {
            return ["warmup", "warm-up", "warm_up"].contains(phase.lowercased())
        }
        return row["warmup"]?.bool == true
    }

    public static func warmupRestSecFor(_ entry: Doc?, setIdx: Int, workRestSec: Double, profileSec: Double?) -> Double {
        let sets = array(entry?["sets"]).map(object)
        guard sets.indices.contains(setIdx), isWarmup(sets[setIdx]) else { return workRestSec }
        let next = sets.dropFirst(setIdx + 1).first { isWarmup($0) && $0["done"]?.bool != true }
        guard let next, isWarmup(next) else { return workRestSec }
        let target = object(entry?["target"])
        if target["warmupRestOff"] == .bool(true) { return 0 }
        if let own = finite(target["warmupRestSec"]), own > 0 { return own }
        if let all = profileSec, all.isFinite {
            let r = rounded(all)
            if r == 0 { return 0 }
            if r > 0 { return r }
        }
        return workRestSec
    }

    public static func ownSetRest(_ row: Doc?) -> Double? {
        guard let row, case .number(let v)? = row["restSec"], v.isFinite, v >= 0 else { return nil }
        return rounded(v)
    }

    public static func sideRestFor(_ target: Doc?, timed: Bool, restAfter: Double = 0, switchSec: Double = 0) -> Double? {
        if target?["sideRestOff"] == .bool(true) { return nil }
        let own = rounded(number(target?["sideRestSec"]))
        if own.isFinite, own > 0 { return own }
        if timed, restAfter > 0 { return min(switchSec, restAfter) }
        return nil
    }

    public struct Step: Equatable, Sendable {
        public let unitDone: Bool
        public let roundDone: Bool
        public let nextIdx: Int?
    }
    public static func supersetFlowStep(_ entries: [Doc], _ unit: [Int], _ fromIdx: Int) -> Step? {
        guard unit.count > 1, let pos = unit.firstIndex(of: fromIdx) else { return nil }
        let unitDone = !unit.contains { hasWork(entries, $0) }
        if unitDone { return Step(unitDone: true, roundDone: false, nextIdx: nil) }
        let wrapped = Array(unit[(pos + 1)...]) + Array(unit[...pos])
        let nextIdx = wrapped.first { hasWork(entries, $0) }
        let roundDone = !unit.dropFirst(pos + 1).contains { hasWork(entries, $0) }
        return Step(unitDone: false, roundDone: roundDone, nextIdx: nextIdx)
    }

    public static func advanceAfterTimedRest(_ entries: [Doc], _ units: Units, forIdx: Int?, cur: Int, isTimed: (Int) -> Bool) -> Int? {
        guard let forIdx, let unit = units.first(where: { $0.contains(forIdx) }), unit.contains(cur) else { return nil }
        let allTimedDone = unit.allSatisfy { idx in
            isTimed(idx) && !array(entries.indices.contains(idx) ? entries[idx]["sets"] : nil).isEmpty && !hasWork(entries, idx)
        }
        guard allTimedDone else { return nil }
        return nextUnfinishedUnit(entries, units, fromIdx: forIdx)?.first
    }

    // MARK: - queue.js

    public struct Queue: Equatable, Sendable {
        public var ids: [String]
        public var since: Double
        public var startsOn: String
        public var label: String
        public var strict: Bool
    }
    private static func isoOf(_ epochMilliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: epochMilliseconds / 1000)
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    private static func routines(_ state: Doc) -> [Doc] { array(state["routines"]).map(object) }
    private static func workouts(_ state: Doc) -> [Doc] { array(state["workouts"]).map(object) }

    public static func queueOf(_ state: Doc) -> Queue? {
        guard let q = state["queue"]?.object, let rawIDs = q["ids"]?.array else { return nil }
        let known = Set(routines(state).compactMap { $0["id"]?.string })
        var seen = Set<String>()
        let ids = rawIDs.compactMap(\.string).filter { known.contains($0) && seen.insert($0).inserted }
        guard !ids.isEmpty else { return nil }
        let since = finite(q["since"]) ?? .infinity
        return Queue(ids: ids,
                     since: since,
                     startsOn: q["startsOn"]?.string ?? isoOf(since),
                     label: q["label"]?.string ?? "",
                     strict: q["strict"] == .bool(true))
    }

    private static func routineIDs(_ workout: Doc) -> [String] {
        if let ids = workout["routineIds"]?.array { return ids.compactMap(\.string) }
        return workout["routineId"]?.string.map { [$0] } ?? []
    }
    private static func countsFor(_ state: Doc, _ queue: Queue, _ workout: Doc, _ id: String) -> Bool {
        guard routineIDs(workout).contains(id) else { return false }
        let start = finite(workout["start"]) ?? 0
        if start >= queue.since { return true }
        guard !queue.strict, let date = workout["d"]?.string, date >= queue.startsOn else { return false }
        let name = routines(state).first { $0["id"]?.string == id }?["name"]?.string
        guard let name else { return false }
        return (workout["name"]?.string ?? "").components(separatedBy: " + ").contains(name)
    }
    private static func isDone(_ state: Doc, _ queue: Queue, _ id: String) -> Bool {
        workouts(state).contains { countsFor(state, queue, $0, id) }
    }
    public static func queueDone(_ state: Doc) -> [String] {
        guard let q = queueOf(state) else { return [] }
        return q.ids.filter { isDone(state, q, $0) }
    }
    public static func queueRemaining(_ state: Doc) -> [String] {
        guard let q = queueOf(state) else { return [] }
        return q.ids.filter { !isDone(state, q, $0) }
    }
    private static func activePins(_ state: Doc, _ remaining: [String], _ today: String) -> [(iso: String, id: String)] {
        object(state["dayPlan"]).compactMap { iso, value in
            guard iso >= today, let id = value.string, remaining.contains(id) else { return nil }
            return (iso, id)
        }.sorted { $0.iso < $1.iso }
    }
    private static func nextOn(_ state: Doc, _ remaining: [String], _ on: String, _ today: String) -> String? {
        let pins = activePins(state, remaining, today)
        if let here = pins.first(where: { $0.iso == on }) { return here.id }
        return remaining.first { id in !pins.contains { $0.id == id } }
    }
    public static func queueNext(_ state: Doc, iso: String, today: String) -> String? {
        guard let q = queueOf(state) else { return nil }
        let on = max(today, q.startsOn)
        guard iso == on else { return nil }
        return nextOn(state, queueRemaining(state), on, today)
    }
    public static func queueLiveOn(_ state: Doc, iso: String, today: String) -> Bool {
        guard let q = queueOf(state) else { return false }
        return iso == max(today, q.startsOn) && !queueRemaining(state).isEmpty
    }
    public static func pinState(_ state: Doc, id: String?) -> String? {
        guard let q = queueOf(state), let id, q.ids.contains(id) else { return nil }
        return isDone(state, q, id) ? "done" : "open"
    }

    public struct QueueItem: Equatable, Sendable {
        public let id: String
        public let name: String
        public let state: String
        public let on: String?
    }
    public struct QueueView: Equatable, Sendable {
        public let label: String
        public let items: [QueueItem]
        public let remaining: [String]
        public let complete: Bool
        public let startsOn: String
        public let waiting: Bool
    }
    public static func queueView(_ state: Doc, today: String) -> QueueView? {
        guard let q = queueOf(state) else { return nil }
        let remaining = queueRemaining(state)
        let on = max(today, q.startsOn)
        let next = nextOn(state, remaining, on, today)
        let pins = activePins(state, remaining, today)
        let known = routines(state)
        let items = q.ids.map { id -> QueueItem in
            let pin = id != next ? pins.first { $0.id == id && $0.iso != on } : nil
            let state = !remaining.contains(id) ? "done" : id == next ? "next" : pin != nil ? "pinned" : "later"
            return QueueItem(id: id,
                             name: known.first { $0["id"]?.string == id }?["name"]?.string ?? id,
                             state: state,
                             on: pin?.iso)
        }
        return QueueView(label: q.label, items: items, remaining: remaining,
                         complete: remaining.isEmpty, startsOn: q.startsOn, waiting: today < q.startsOn)
    }

    private static func weekKey(_ iso: String, weekStart: Int) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: iso) else { return iso }
        var calendar = Calendar(identifier: .gregorian); calendar.firstWeekday = weekStart == 0 ? 1 : 2
        let weekday = calendar.component(.weekday, from: date)
        let offset = (weekday - (weekStart == 0 ? 1 : 2) + 7) % 7
        let start = calendar.date(byAdding: .day, value: -offset, to: date) ?? date
        return f.string(from: start)
    }
    public static func weekTally(_ state: Doc, today: String) -> (done: Int, planned: Int) {
        let ws = finite(state["weekStart"]) == 0 ? 0 : 1
        let week = weekKey(today, weekStart: ws)
        let allWorkouts = workouts(state)
        let thisWeek = allWorkouts.filter { weekKey($0["d"]?.string ?? "", weekStart: ws) == week }
        let q0 = queueOf(state)
        let q = (q0.map { today >= $0.startsOn } ?? false) ? q0 : nil
        let rawQueueIDs = object(state["queue"])["ids"]?.array?.compactMap(\.string) ?? []
        let known = Set(routines(state).compactMap { $0["id"]?.string })
        func unqueued(_ id: String) -> Bool { !(q != nil && rawQueueIDs.contains(id)) }
        let ownDays = object(state["week"]).values.filter { value in
            let ids = value.array?.compactMap(\.string) ?? value.string.map { [$0] } ?? []
            return ids.contains { known.contains($0) && unqueued($0) }
        }.count
        guard let q else { return (thisWeek.count, ownDays) }
        func chrono(_ a: Doc, _ b: Doc) -> Bool {
            let da = a["d"]?.string ?? "", db = b["d"]?.string ?? ""
            if da != db { return da < db }
            return (finite(a["start"]) ?? 0) < (finite(b["start"]) ?? 0)
        }
        var credited = Set<Int>()
        for id in q.ids {
            if let first = allWorkouts.enumerated().filter({ countsFor(state, q, $0.element, id) })
                .sorted(by: { chrono($0.element, $1.element) }).first {
                credited.insert(first.offset)
            }
        }
        let other = thisWeek.enumerated().filter { _, workout in
            // Set membership uses workout identity by index in the original array.
            let index = allWorkouts.firstIndex { $0 == workout } ?? -1
            return !credited.contains(index) || routineIDs(workout).contains(where: unqueued)
        }.count
        return (queueDone(state).count + other, q.ids.count + ownDays)
    }
}
