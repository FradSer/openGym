// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Pure port of frontend/src/lib/supersetFlow.js and queue.ts. Entries, workouts,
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
    /// JS truthiness: null, false, 0, NaN and "" are falsy; arrays and objects are always truthy.
    private static func truthy(_ value: JSONValue?) -> Bool {
        guard let value else { return false }
        switch value {
        case .null: return false
        case .bool(let b): return b
        case .number(let n): return n != 0 && !n.isNaN
        case .string(let s): return !s.isEmpty
        case .array, .object: return true
        }
    }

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
    /// How long a timed per-side hold pauses between its two sides (Workout.jsx SWITCH_SIDES_SEC).
    public static let switchSidesSec: Double = 10
    /// The other side of a timed per-side hold (a side plank's left, then its right), or nil.
    /// Warm-up rows never pair.
    public static func timedSidePartner(_ rows: [Doc], _ index: Int, timed: Bool) -> Doc? {
        guard timed, rows.indices.contains(index), !isWarmup(rows[index]) else { return nil }
        func side(_ i: Int) -> String? { rows.indices.contains(i) && !isWarmup(rows[i]) ? rows[i]["side"]?.string : nil }
        if side(index) == "L", side(index + 1) == "R" { return rows[index + 1] }
        if side(index) == "R", side(index - 1) == "L" { return rows[index - 1] }
        return nil
    }
    /// `roundDone`: in a superset, whether this was the round's last open member. A set ticked
    /// again in the middle of a round owes no rest yet: the round's rest comes after its last
    /// member (#1623).
    public static func restOnRecheck(timerRunning: Bool, unitDone: Bool, lastUnit: Bool, roundDone: Bool = true) -> Bool {
        !timerRunning && (unitDone || roundDone) && restAfterSet(unitDone: unitDone, lastUnit: lastUnit)
    }

    /// `supersetUnits`: only adjacent entries carrying the same non-empty `sg` form one unit.
    public static func units(_ entries: [Doc]) -> Units {
        var units: Units = []
        for index in entries.indices {
            let group = entries[index]["sg"]?.string
            if index > 0, let group, !group.isEmpty, group == entries[index - 1]["sg"]?.string {
                units[units.count - 1].append(index)
            } else {
                units.append([index])
            }
        }
        return units
    }

    // MARK: - superset-meta.js

    public static let sgNameMax = 40
    /// The longest gap between members: the rest picker's own ceiling.
    public static let sgGapMax = 15 * 60

    /// A stored or imported gap as whole seconds, 0 (off) for anything that is not a positive number.
    public static func cleanSgGap(_ value: JSONValue?) -> Double {
        let raw: Double
        switch value {
        case .number(let n): raw = n
        case .string(let s): raw = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .nan
        default: return 0
        }
        let n = rounded(raw)
        return n.isFinite && n > 0 ? Swift.min(Double(sgGapMax), n) : 0
    }

    public struct SupersetMeta: Equatable, Sendable {
        public let name: String
        public let rest: Double
        public let gap: Double
    }
    /// A superset's own name, rest between rounds and short gap between members. They ride on
    /// every member (`sgName`, `sgRest`, `sgGap` on an entry's `target` once a session starts);
    /// the first member that carries a value speaks for the group.
    public static func supersetMeta(_ list: [Doc], _ unit: [Int], onTarget: Bool = false) -> SupersetMeta {
        var name = "", rest = 0.0, gap = 0.0
        for idx in unit {
            let item = list.indices.contains(idx) ? list[idx] : [:]
            let fields = onTarget ? object(item["target"]) : item
            if name.isEmpty, let raw = fields["sgName"]?.string {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { name = String(trimmed.prefix(sgNameMax)) }
            }
            if rest == 0, let n = finite(fields["sgRest"]), n > 0 { rest = rounded(n) }
            if gap == 0 { gap = cleanSgGap(fields["sgGap"]) }
        }
        return SupersetMeta(name: name, rest: rest, gap: gap)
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
        // A superset with a rest of its own (#292) rests exactly that after each round.
        if idxs.count > 1 {
            let group = supersetMeta(entries, idxs, onTarget: true).rest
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

    /// The rest after the last set of an exercise (or a superset's last round), into the next one
    /// (D#487): the exercise's own `nextRestSec` (`nextRestOff` for "No timer"), the longest
    /// across a superset; else the profile's (`profileSec`, 0 = no timer); else nil, which means
    /// "like the work sets".
    public static func transitionRestFor(_ entries: [Doc], _ unit: [Int]?, _ profileSec: Double?) -> Double? {
        let idxs = unit?.isEmpty == false ? unit! : []
        var own: Double?
        for idx in idxs {
            let target = entries.indices.contains(idx) ? object(entries[idx]["target"]) : [:]
            let v = rounded(number(target["nextRestSec"]))
            let seconds = v.isFinite ? v : 0
            if seconds > 0 { own = Swift.max(own ?? 0, seconds) }
            else if target["nextRestOff"] == .bool(true) { own = Swift.max(own ?? 0, 0) }
        }
        if let own { return own }
        guard let profileSec, profileSec.isFinite, profileSec >= 0 else { return nil }
        return rounded(profileSec)
    }

    /// `isWarmupRow`: an explicit phase wins over the legacy warmup boolean.
    public static func isWarmup(_ row: Doc) -> Bool { Warmup.isWarmup(.object(row)) }

    public static func warmupRestSecFor(_ entry: Doc?, setIdx: Int, workRestSec: Double, profileSec: Double?) -> Double {
        let sets = array(entry?["sets"]).map(object)
        guard sets.indices.contains(setIdx), isWarmup(sets[setIdx]) else { return workRestSec }
        // The next set that is still open decides: a work set there means the working rest,
        // however many ramp rows were left undone further down.
        let next = sets.dropFirst(setIdx + 1).first { $0["done"]?.bool != true }
        guard let next, isWarmup(next) else { return workRestSec }
        let target = object(entry?["target"])
        if target["warmupRestOff"] == .bool(true) { return 0 }
        let own = number(target["warmupRestSec"])
        if own > 0 { return own }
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

    /// The break between the two sides of one per-side set, or nil for none. `ownSec` is the
    /// set's own rest from its menu (#609): given, it is this one set's pause between its sides
    /// too (0 = none), before anything the exercise says (#853).
    public static func sideRestFor(_ target: Doc?, timed: Bool, restAfter: Double = 0, switchSec: Double = 0, ownSec: Double? = nil) -> Double? {
        if let ownSec, ownSec.isFinite, ownSec >= 0 { return ownSec > 0 ? rounded(ownSec) : nil }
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

    /// The superset's own short rest between its members (#1656, `sgGap`), in seconds, 0 for none:
    /// A, then 15 s, then B. A circuit times its own stations, so a gap a member still carries
    /// from before it became one does nothing there.
    public static func supersetGapFor(_ entries: [Doc], _ unit: [Int]) -> Double {
        guard unit.count >= 2 else { return 0 }
        let circuit = unit.contains { idx in
            entries.indices.contains(idx) && truthy(entries[idx]["target"]?.object?["sgCircuit"])
        }
        if circuit { return 0 }
        return supersetMeta(entries, unit, onTarget: true).gap
    }

    /// The rest a newly ticked set of member `fromIdx` earns on its way to the next member of the
    /// same round (#1656), or 0: no gap set, the round is over (its rest is the round's,
    /// restSecFor) or the whole group is done (the rest into the next exercise, transitionRestFor).
    public static func supersetGapRest(_ entries: [Doc], _ unit: [Int], _ fromIdx: Int) -> Double {
        guard let step = supersetFlowStep(entries, unit, fromIdx), !step.unitDone, !step.roundDone, step.nextIdx != nil else { return 0 }
        return supersetGapFor(entries, unit)
    }

    public enum RestKind: String, Equatable, Sendable { case exercise, superset, warmup, work }
    /// The kind of rest a ticked set starts (#165), for the sound at its end.
    public static func restKindAfter(row: Doc?, unitDone: Bool = false, superset: Bool = false) -> RestKind {
        if unitDone { return .exercise }
        if superset { return .superset }
        if let row, isWarmup(row) { return .warmup }
        return .work
    }

    // MARK: - What a ticked set does (Workout.jsx toggle)

    public enum RestDecision: Equatable, Sendable {
        /// Leave whatever rest is running exactly as it is.
        case keep
        /// Stop the running rest; nothing replaces it.
        case stop
        /// Replace it with this one. Zero seconds is "No timer", which stops the rest too.
        case start(seconds: Double, kind: RestKind)
    }

    public struct SetCompletion: Equatable, Sendable {
        /// Progress beyond this exercise's high-water mark: only then may the flow navigate.
        public let isNew: Bool
        public let highWater: Int
        public let unitDone: Bool
        public let workoutDone: Bool
        /// Where the marker (`active.cur`) goes, or nil to leave it where it is.
        public let nextEntry: Int?
        public let rest: RestDecision
    }

    public struct CompletionProfile: Equatable, Sendable {
        public var restSec: Double?
        public var warmupRestSec: Double?
        public var nextRestSec: Double?
        /// Fold finished exercises away in the list layouts, which moves the marker on.
        public var collapseCompleted: Bool
        public init(restSec: Double? = nil, warmupRestSec: Double? = nil, nextRestSec: Double? = nil, collapseCompleted: Bool = false) {
            self.restSec = restSec; self.warmupRestSec = warmupRestSec
            self.nextRestSec = nextRestSec; self.collapseCompleted = collapseCompleted
        }
    }

    /// What ticking `setIndex` of entry `index` does to the marker and the rest. `entries` must
    /// already carry the tick; `previousHighWater` is the largest number of simultaneously
    /// completed sets this session has seen on that entry, `cur` the marker and `timerRunning`
    /// whether a rest is still counting down. nil when there is no such entry.
    public static func setCompletion(entries: [Doc], index: Int, setIndex: Int, previousHighWater: Int = 0,
                                     profile: CompletionProfile = CompletionProfile(), cur: Int = 0,
                                     timerRunning: Bool = false) -> SetCompletion? {
        guard entries.indices.contains(index) else { return nil }
        let progress = setProgressHighWater(entries[index], previous: previousHighWater)
        let all = units(entries)
        let unit = all.first { $0.contains(index) } ?? [index]
        let unitDone = !unit.contains { hasWork(entries, $0) }
        let nextUnit = unitDone ? nextUnfinishedUnit(entries, all, fromIdx: index) : nil
        let workoutDone = unitDone && nextUnit == nil
        let rawSets = array(entries[index]["sets"])
        let rows = rawSets.map(object)
        let row = rows.indices.contains(setIndex) ? rows[setIndex] : nil
        let target = object(entries[index]["target"])
        // A pyramid set may carry its own rest, standing in for the exercise's.
        let setRest = (idx: index, sec: Pyramid.restFor(target: .object(target), rows: rawSets, i: setIndex))
        let workRest = restSecFor(entries, unit, profile.restSec, setRest)
        // A set given its own rest in its menu (#609) keeps it, whatever the exercise would rest.
        let ownRest = ownSetRest(row)
        var restAfter = ownRest ?? warmupRestSecFor(entries[index], setIdx: setIndex, workRestSec: workRest, profileSec: profile.warmupRestSec)
        // The exercise is done and another follows: the rest into it may be a transition of its own.
        if ownRest == nil, unitDone, nextUnit != nil, let into = transitionRestFor(entries, unit, profile.nextRestSec) {
            restAfter = into
        }
        let kind = restKindAfter(row: row, unitDone: unitDone, superset: unit.count > 1)
        var nextEntry: Int?
        var rest: RestDecision = .keep
        func done() -> SetCompletion {
            SetCompletion(isNew: progress.isNew, highWater: progress.highWater, unitDone: unitDone,
                          workoutDone: workoutDone, nextEntry: nextEntry, rest: rest)
        }

        // A re-check of finished work must not navigate; it may still owe a rest that is missing.
        if !progress.isNew {
            let roundDone = unit.count <= 1 || supersetFlowStep(entries, unit, index)?.roundDone == true
            if restOnRecheck(timerRunning: timerRunning, unitDone: unitDone, lastUnit: workoutDone, roundDone: roundDone) {
                rest = .start(seconds: restAfter, kind: kind)
            }
            return done()
        }

        // With finished exercises folding away, the marker moves on to what is left.
        if profile.collapseCompleted, unitDone, let nextUnit, unit.contains(cur) { nextEntry = nextUnit.first }
        // Between the two sides of one timed per-side hold: a short "Switch sides" pause instead
        // of the set's whole rest, which comes once both sides are held. Nothing else moves.
        if let partner = timedSidePartner(rows, setIndex, timed: SetSemantics.mode(row ?? [:], target: target) == "time"),
           partner["done"]?.bool != true {
            let pause = sideRestFor(target, timed: true, restAfter: restAfter, switchSec: switchSidesSec)
            if let pause, pause > 0 { rest = .start(seconds: pause, kind: .work); return done() }
            // "No timer" between sides: straight on to the other side, the set's rest still to come.
            if target["sideRestOff"] == .bool(true) { rest = .stop; return done() }
        }
        if unitDone { rest = .stop }
        // Singleton units are ordinary exercises: they rest between sets and after the closing one.
        guard unit.count > 1 else {
            if restAfterSet(unitDone: unitDone, lastUnit: workoutDone) { rest = .start(seconds: restAfter, kind: kind) }
            return done()
        }
        guard let step = supersetFlowStep(entries, unit, index) else { return done() }
        if step.unitDone {
            if nextUnit?.isEmpty == false { rest = .start(seconds: restAfter, kind: .exercise) }
        } else {
            if let next = step.nextIdx { nextEntry = next }
            // A round's rest announces what comes after it; between members there is no rest,
            // unless the group set a short gap of its own (#1656).
            if step.roundDone {
                rest = .start(seconds: restAfter, kind: .superset)
            } else {
                let gap = supersetGapRest(entries, unit, index)
                if gap > 0, ownRest != 0 { rest = .start(seconds: ownRest ?? gap, kind: .work) }
            }
        }
        return done()
    }

    // MARK: - queue.ts

    public struct Queue: Equatable, Sendable {
        public var ids: [String]
        /// Milliseconds since the week was applied, or nil when it carries no apply time.
        public var since: Double?
        public var startsOn: String
        public var label: String
        public var strict: Bool
        /// Set only by the in-app rotation editor: a pass this app manages and refills itself.
        public var rotationId: String?
    }
    private static func isoOf(_ epochMilliseconds: Double) -> String {
        let date = Date(timeIntervalSince1970: epochMilliseconds / 1000)
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }
    static func routines(_ state: Doc) -> [Doc] { array(state["routines"]).map(object) }
    static func workouts(_ state: Doc) -> [Doc] { array(state["workouts"]).map(object) }

    /// Tolerant reader: whole-state sync is last-writer-wins, so a half-written or older-shaped
    /// queue can arrive from another client. A bad shape reads as "no queue". A session whose
    /// routine no longer exists is dropped from the week; a queue left with no session at all
    /// reads as no queue. A missing startsOn means active since the day of the apply; with no
    /// apply time either there is no week to date, and that reads as no queue too.
    public static func queueOf(_ state: Doc) -> Queue? {
        guard let q = state["queue"]?.object, let rawIDs = q["ids"]?.array else { return nil }
        let since = finite(q["since"])
        // A strict pass counts by its clock alone, so without a positive `since` it could never
        // count a session: unreadable, not a week stuck on its first one.
        if q["strict"] == .bool(true), !((since ?? 0) > 0) { return nil }
        let known = Set(routines(state).compactMap { $0["id"]?.string })
        // First valid occurrence of each id: a repeated id would otherwise show twice in the
        // progress row and count twice in the week's tally. The persisted payload is never
        // rewritten; normalizing is a read, not a migration.
        var seen = Set<String>()
        let ids = rawIDs.compactMap(\.string).filter { known.contains($0) && seen.insert($0).inserted }
        guard !ids.isEmpty else { return nil }
        let startsOn: String
        if let stored = q["startsOn"]?.string { startsOn = stored }
        else if let since, since > 0 { startsOn = isoOf(since) }
        else { return nil }
        return Queue(ids: ids, since: since, startsOn: startsOn, label: q["label"]?.string ?? "",
                     strict: q["strict"] == .bool(true), rotationId: q["rotationId"]?.string)
    }

    static func routineIDs(_ workout: Doc) -> [String] {
        if let ids = workout["routineIds"]?.array { return ids.compactMap(\.string) }
        if let id = workout["routineId"]?.string, !id.isEmpty { return [id] }
        return []
    }
    /// Does this workout's name name this routine? A combined session joins its routines' names
    /// with ' + ', but a routine can itself be NAMED 'Push + Pull', and then splitting the name
    /// cannot tell 'Push + Pull + Core' from 'Push', 'Pull', 'Core'. So the name is looked for at
    /// a ' + ' boundary instead: whole, first, last or in the middle.
    private static func namesRoutine(_ workout: Doc, _ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        let n = workout["name"]?.string ?? ""
        return n == name || n.hasPrefix(name + " + ") || n.hasSuffix(" + " + name) || n.contains(" + " + name + " + ")
    }
    /// The DONE RULE for one workout and one session, as of `today`: a session is done when any
    /// FINISHED workout on that routine exists after the week was applied. The name clause is for
    /// a "past workout" logged with an early clock: dated inside the week, on or before today,
    /// and its name says which routines were done. `since` is a clock only while it is positive.
    private static func countsFor(_ state: Doc, _ queue: Queue, _ workout: Doc, _ id: String, _ today: String) -> Bool {
        guard routineIDs(workout).contains(id) else { return false }
        if let since = queue.since, since > 0, (finite(workout["start"]) ?? 0) >= since { return true }
        guard !queue.strict else { return false }
        let date = workout["d"]?.string ?? ""
        guard date >= queue.startsOn, date <= today else { return false }
        return namesRoutine(workout, routines(state).first { $0["id"]?.string == id }?["name"]?.string)
    }
    private static func isDone(_ state: Doc, _ queue: Queue, _ id: String, _ today: String) -> Bool {
        workouts(state).contains { countsFor(state, queue, $0, id, today) }
    }
    /// The week's sessions already done as of `today`, in slot order. `[]` without a queue.
    public static func queueDone(_ state: Doc, today: String) -> [String] {
        guard let q = queueOf(state) else { return [] }
        return q.ids.filter { isDone(state, q, $0, today) }
    }
    /// The sessions still to do as of `today`, in slot order: the first is the next one.
    public static func queueRemaining(_ state: Doc, today: String) -> [String] {
        guard let q = queueOf(state) else { return [] }
        return q.ids.filter { !isDone(state, q, $0, today) }
    }
    /// Active pins: dated picks naming a session still to do, dated today or later. A date given
    /// several routines pins every queue session in its list.
    private static func activePins(_ state: Doc, _ remaining: [String], _ today: String) -> [(iso: String, id: String)] {
        DayPlan.picks(state).filter { $0.iso >= today }.flatMap { pick in
            pick.ids.filter { remaining.contains($0) }.map { (pick.iso, $0) }
        }
    }
    /// The queue's session for the date `on`: the one pinned there, else the first undone one
    /// not pinned to another day.
    private static func nextOn(_ state: Doc, _ remaining: [String], _ on: String, _ today: String) -> String? {
        let pins = activePins(state, remaining, today)
        if let here = pins.first(where: { $0.iso == on }) { return here.id }
        return remaining.first { id in !pins.contains { $0.id == id } }
    }
    /// The queue's answer for a date: the next undone session, on exactly one day, today, or
    /// `startsOn` while that is still ahead. Every other date gets nil.
    public static func queueNext(_ state: Doc, iso: String, today: String) -> String? {
        guard let q = queueOf(state) else { return nil }
        // The one date the queue answers for is known before any workout is looked at.
        let on = today > q.startsOn ? today : q.startsOn
        guard iso == on else { return nil }
        return nextOn(state, queueRemaining(state, today: today), on, today)
    }
    /// Is `iso` the day the queue speaks for, with sessions still to do? True even when
    /// queueNext is null there because every remaining session is pinned to another day.
    public static func queueLiveOn(_ state: Doc, iso: String, today: String) -> Bool {
        guard let q = queueOf(state) else { return false }
        return iso == (today > q.startsOn ? today : q.startsOn) && !queueRemaining(state, today: today).isEmpty
    }
    /// What a per-date override pointing at `id` on the date `iso` means for the queue as of
    /// `today`: 'open' (the day trains the session), 'done' (a fulfilled pin, to be read as no
    /// override) or nil (not a queue session, or no queue). Without an `iso` a done session's pin
    /// is fulfilled, the rule for a pin before today.
    public static func pinState(_ state: Doc, id: String?, today: String, iso: String? = nil) -> String? {
        guard let q = queueOf(state), let id, q.ids.contains(id) else { return nil }
        if !isDone(state, q, id, today) { return "open" }
        guard let iso, iso >= today else { return "done" }
        // Planned for today or later: fulfilled only by training it in that day's own week, up to the day.
        let from = weekKey(iso, weekStart: weekStartOf(state))
        let fulfilled = workouts(state).contains { w in
            let date = w["d"]?.string ?? ""
            return date >= from && date <= iso && routineIDs(w).contains(id)
        }
        return fulfilled ? "done" : "open"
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
    /// Everything Home's progress row shows, derived once. `items` keep slot order; `state` is
    /// 'done', 'next' (the session for the day the queue answers on), 'pinned' (given another
    /// day, carried as `on`) or 'later'. `waiting` = the queue is sitting on a future startsOn.
    public static func queueView(_ state: Doc, today: String) -> QueueView? {
        guard let q = queueOf(state) else { return nil }
        let remaining = queueRemaining(state, today: today)
        let on = today > q.startsOn ? today : q.startsOn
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

    /// The routines of the loop this app runs (`S.rotation`), as a Set; empty for a fixed week
    /// and for a planner's queue. The whole sequence, not the running segment: a loop with rest
    /// days runs one segment at a time, and rests with none running.
    public static func loopIds(_ state: Doc) -> Set<String> {
        guard let rotation = state["rotation"]?.object, let id = rotation["id"]?.string, !id.isEmpty,
              let sequence = rotation["sequence"]?.array else { return [] }
        let inCharge: Bool
        if let q = queueOf(state) { inCharge = q.rotationId == id }
        else { inCharge = state["scheduleMode"]?.string == "rotation" }
        guard inCharge else { return [] }
        return Set(sequence.compactMap(\.string).filter { $0 != "rest" })
    }

    /// The profile's week start: Sunday (0) or Saturday (6) when it says so, Monday otherwise.
    static func weekStartOf(_ state: Doc) -> Int {
        guard let value = state["weekStart"]?.number else { return 1 }
        return value == 0 || value == 6 ? Int(value) : 1
    }
    /// The date the week `iso` falls in starts on.
    static func weekKey(_ iso: String, weekStart: Int) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: iso) else { return iso }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = weekStart == 0 ? 1 : weekStart == 6 ? 7 : 2
        let offset = (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -offset, to: date) ?? date
        return f.string(from: start)
    }

    /// The streak card's fraction, `done / planned`, for the week `today` is in. Without a queue
    /// it is the calendar week's finished workouts over the weekdays that hold a plan of
    /// routines that still exist. With an active queue the coach week is the unit, and your own
    /// training counts beside it.
    public static func weekTally(_ state: Doc, today: String) -> (done: Int, planned: Int) {
        let ws = weekStartOf(state)
        let week = weekKey(today, weekStart: ws)
        let allWorkouts = workouts(state)
        let thisWeek = allWorkouts.indices.filter { weekKey(allWorkouts[$0]["d"]?.string ?? "", weekStart: ws) == week }
        let q0 = queueOf(state)
        let q = (q0.map { today >= $0.startsOn } ?? false) ? q0 : nil
        // "Covered by the queue" is tested against the raw ids: a queue routine deleted mid-week
        // is gone from `q.ids`, but a weekday pointer to it is still not a day you planned yourself.
        let rawQueueIDs = object(state["queue"])["ids"]?.array?.compactMap(\.string) ?? []
        let known = Set(routines(state).compactMap { $0["id"]?.string })
        // A routine of the loop this app runs has no weekday of its own, whichever segment runs.
        let loop = loopIds(state)
        func unqueued(_ id: String) -> Bool { !(q != nil && rawQueueIDs.contains(id)) }
        func ownIDs(_ value: JSONValue?) -> [String] {
            let ids = value?.array?.compactMap(\.string) ?? value?.string.map { [$0] } ?? []
            return ids.filter { known.contains($0) && unqueued($0) && !loop.contains($0) }
        }
        let ownDays = object(state["week"]).values.filter { !ownIDs($0).isEmpty }.count
        guard let q else { return (thisWeek.count, ownDays) }
        func chrono(_ a: Doc, _ b: Doc) -> Bool {
            let da = a["d"]?.string ?? "", db = b["d"]?.string ?? ""
            if da != db { return da < db }
            return (finite(a["start"]) ?? 0) < (finite(b["start"]) ?? 0)
        }
        // The workout that earns each session its credit is the earliest one the DONE RULE
        // accepts (by date, not array position); every other workout this week is training on
        // top, and so is a crediting workout's own half.
        var credited = Set<Int>()
        for id in q.ids {
            let candidates = allWorkouts.indices.filter { countsFor(state, q, allWorkouts[$0], id, today) }
            if let first = candidates.min(by: { chrono(allWorkouts[$0], allWorkouts[$1]) }) { credited.insert(first) }
        }
        // Training on top stops at `today`, as the DONE RULE's name clause does.
        let other = thisWeek.filter { index in
            let workout = allWorkouts[index]
            return (workout["d"]?.string ?? "") <= today && (!credited.contains(index) || routineIDs(workout).contains(where: unqueued))
        }.count
        return (queueDone(state, today: today).count + other, q.ids.count + ownDays)
    }
}
