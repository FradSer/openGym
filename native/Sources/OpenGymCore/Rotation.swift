import Foundation

/// Pure port of the finish-time and pass-control half of frontend/src/lib/rotation.js: what a
/// finished workout does to a pass this app manages (`S.queue.rotationId === S.rotation.id`),
/// and how a pass is started over or stopped. A planner's queue is never rewritten.
///
/// Every function takes the state document, changes its `queue`, `rotation` and `dayPlan` in
/// place, and says whether it replaced the queue.
public enum Rotation {
    public typealias Doc = [String: JSONValue]
    public static let rest = "rest"

    public struct Segment: Equatable, Sendable {
        public let start: Int
        public let ids: [String]
        /// How many rest days follow it, round the end of the sequence too.
        public let rest: Int
        /// Where the next segment starts.
        public let next: Int
    }

    private static func strings(_ value: JSONValue?) -> [String] { value?.array?.compactMap(\.string) ?? [] }
    private static func number(_ value: JSONValue?) -> Double? {
        switch value {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s): return Double(s).flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }
    private static func intOf(_ value: JSONValue?) -> Int? {
        guard let n = value?.number, n.isFinite, n == n.rounded(), abs(n) < 1e15 else { return nil }
        return Int(n)
    }
    private static func addDays(_ iso: String, _ days: Int) -> String {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        guard let date = f.date(from: iso) else { return iso }
        return f.string(from: f.calendar.date(byAdding: .day, value: days, to: date) ?? date)
    }
    private static func dayAfter(_ iso: String) -> String { addDays(iso, 1) }
    private static func newPass(_ ids: [String], _ label: String, _ rotationId: String, _ startsOn: String, _ since: Double) -> Doc {
        ["ids": .array(ids.map(JSONValue.string)), "since": .number(since), "startsOn": .string(startsOn),
         "label": .string(label), "rotationId": .string(rotationId)]
    }
    private static func labelOf(_ rotation: Doc) -> String { rotation["label"]?.string ?? "" }

    // MARK: - The saved sequence

    /// The saved sequence's routines that still exist, first occurrence of each: the ids a new
    /// pass gets.
    public static func rotationIds(_ s: Doc) -> [String] {
        let known = Set(WorkoutFlow.routines(s).compactMap { $0["id"]?.string })
        var seen = Set<String>()
        return strings(s["rotation"]?.object?["sequence"]).filter { known.contains($0) && seen.insert($0).inserted }
    }

    /// The saved sequence as the loop runs it (#536): routines that still exist, repeats kept,
    /// and rest entries. Rests are never first in a run of the loop that has no session at all.
    public static func sequenceOf(_ s: Doc) -> [String] {
        let known = Set(WorkoutFlow.routines(s).compactMap { $0["id"]?.string })
        let out = strings(s["rotation"]?.object?["sequence"]).filter { $0 == rest || known.contains($0) }
        return out.contains { $0 != rest } ? out : []
    }

    /// A loop with no rest day and no routine twice: one pass of all of it.
    public static func isSimpleSequence(_ seq: [String]) -> Bool {
        !seq.contains(rest) && Set(seq).count == seq.count
    }

    /// The segment of `seq` that starts at `at` (skipping rests there): `ids` runs to the next
    /// rest, the next routine already in it, or the end of the sequence. Nil for a sequence
    /// without a session.
    public static func segmentAt(_ seq: [String], at: Int = 0) -> Segment? {
        let n = seq.count
        guard n > 0, seq.contains(where: { $0 != rest }) else { return nil }
        var start = at >= 0 && at < n ? at : 0
        while seq[start] == rest { start = (start + 1) % n }
        var ids: [String] = []
        var i = start
        while i < n, seq[i] != rest, !ids.contains(seq[i]) { ids.append(seq[i]); i += 1 }
        var restDays = 0, k = i % n, c = 0
        while c < n, seq[k] == rest { restDays += 1; k = (k + 1) % n; c += 1 }
        return Segment(start: start, ids: ids, rest: restDays, next: k)
    }

    // MARK: - Passes this app manages

    /// The running pass and the rotation that owns it, when the pass is this app's own.
    private static func managed(_ s: Doc) -> (q: WorkoutFlow.Queue, rotation: Doc, id: String)? {
        guard let q = WorkoutFlow.queueOf(s), let rotationId = q.rotationId,
              let rotation = s["rotation"]?.object, let id = rotation["id"]?.string, !id.isEmpty,
              rotationId == id else { return nil }
        return (q, rotation, id)
    }

    /// Workouts that could have credited `q`'s pass: dated on/after its startsOn, matching one of its ids.
    private static func creditWindow(_ s: Doc, _ q: WorkoutFlow.Queue) -> [Doc] {
        WorkoutFlow.workouts(s).filter { w in
            (w["d"]?.string ?? "") >= q.startsOn && WorkoutFlow.routineIDs(w).contains { q.ids.contains($0) }
        }
    }

    /// `now`, or later still when a workout already in the credit window would otherwise
    /// re-credit the new pass. The done rule's first clause has no date bound of its own, so
    /// `since` is the only thing keeping an old pass's own workouts from also ticking the new one.
    private static func sinceAfter(_ s: Doc, _ q: WorkoutFlow.Queue, _ now: Double) -> Double {
        creditWindow(s, q).reduce(now) { Swift.max($0, (number($1["start"]) ?? 0) + 1) }
    }

    /// The latest day a workout could have credited the current pass, or nil. A day of slack is
    /// left for a device in a time zone ahead of this one.
    private static func lastCreditDay(_ s: Doc, _ today: String) -> String? {
        guard let q = WorkoutFlow.queueOf(s) else { return nil }
        let latest = dayAfter(today)
        return creditWindow(s, q).compactMap { $0["d"]?.string }.filter { $0 <= latest }.sorted().last
    }

    /// Clears dayPlan pins dated `today` or later that name one of `ids`: a pass no longer owns
    /// them, so a leftover pin never resurfaces as an open pin on a session that is not this
    /// pass's any more. A refill does not call it: a day planned ahead for a session of the
    /// rotation is the user's plan for the next round too.
    private static func sweepPins(_ s: inout Doc, _ ids: [String], _ today: String) {
        guard !ids.isEmpty else { return }
        for iso in (s["dayPlan"]?.object ?? [:]).keys.sorted() where iso >= today {
            let pick = DayPlan.pick(s, iso)
            if pick.contains(where: { ids.contains($0) }) { DayPlan.set(&s, iso: iso, pick: pick.filter { !ids.contains($0) }) }
        }
    }

    /// The ids an explicit stop or restart sweeps: the pass's own, and for a pass this app
    /// manages every routine of its loop.
    private static func ownedIds(_ s: Doc, _ q: WorkoutFlow.Queue) -> [String] {
        guard let rotationId = q.rotationId, let id = s["rotation"]?.object?["id"]?.string, !id.isEmpty, rotationId == id else { return q.ids }
        var seen = Set<String>()
        return (q.ids + rotationIds(s)).filter { seen.insert($0).inserted }
    }

    private static func isCircular(_ ids: [String], _ seq: [String]) -> Bool {
        guard !ids.isEmpty, ids.count == seq.count, let i = seq.firstIndex(of: ids[0]) else { return false }
        return ids.enumerated().allSatisfy { seq[(i + $0.offset) % seq.count] == $0.element }
    }

    /// `seq` rotated to begin just after `after`; unchanged when the id is not in it.
    private static func rotate(_ seq: [String], after: String?) -> [String] {
        guard let after, let i = seq.firstIndex(of: after) else { return seq }
        return Array(seq[(i + 1)...]) + Array(seq[...i])
    }

    /// The next segment of a loop with rest days or repeats, after `q`; `bound` is the day it closed.
    private static func advanceLoop(_ s: inout Doc, q: WorkoutFlow.Queue, bound: String?, today: String, now: Double) {
        let seq = sequenceOf(s)
        var rotation = s["rotation"]!.object!
        let seg = segmentAt(seq, at: intOf(rotation["at"]) ?? 0)!
        let next = segmentAt(seq, at: seg.next)!
        rotation["at"] = .number(Double(next.start))
        s["rotation"] = .object(rotation)
        let startsOn = addDays(bound.map(dayAfter) ?? today, seg.rest)
        s["queue"] = .object(newPass(next.ids, labelOf(rotation), rotation["id"]?.string ?? "", startsOn, sinceAfter(s, q, now)))
    }

    // MARK: - What a finished workout does

    /// Called with the state a finished workout has just been written into. A workout on a
    /// session the running pass this app manages already counted done (a redo) starts the pass
    /// over from that session: the rotation rotated to begin with it, strict from this workout's
    /// start and dated from its day, so this workout counts for its first session and nothing
    /// logged before it does. Plans are kept. Returns true when it replaced the queue.
    @discardableResult
    public static func restartOnRedo(_ s: inout Doc, w: Doc, today: String) -> Bool {
        guard let (q, rotation, id) = managed(s), isSimpleSequence(sequenceOf(s)) else { return false }
        let seq = rotationIds(s)
        guard isCircular(q.ids, seq), let start = w["start"]?.number, start.isFinite,
              let date = w["d"]?.string, !date.isEmpty else { return false }
        let workoutID = w["id"]?.string
        let others = WorkoutFlow.workouts(s).filter { x in
            if x == w { return false }
            if let workoutID { return x["id"]?.string != workoutID }
            return true
        }
        // The new pass counts by clock from this start, so a workout of the pass started after it
        // would count for it too: a backdated redo like that only credits.
        guard !others.contains(where: { x in
            (number(x["start"]) ?? 0) >= start && WorkoutFlow.routineIDs(x).contains { q.ids.contains($0) }
        }) else { return false }
        var without = s
        without["workouts"] = .array(others.map(JSONValue.object))
        let before = WorkoutFlow.queueDone(without, today: date > today ? date : today)
        let credited = WorkoutFlow.routineIDs(w)
        guard let redo = seq.first(where: { credited.contains($0) && before.contains($0) }) else { return false }
        let i = seq.firstIndex(of: redo)!
        var pass = newPass(Array(seq[i...]) + Array(seq[..<i]), labelOf(rotation), id, date, start)
        pass["strict"] = .bool(true)
        s["queue"] = .object(pass)
        return true
    }

    /// Called with the state a finished workout has just been written into. Replaces a COMPLETE
    /// pass this app manages with the next one and returns true; returns false, leaving the
    /// queue untouched, for an incomplete pass, a queue with no matching `rotationId`, or a
    /// managed pass that no longer matches its rotation.
    ///
    /// The next pass is the rotation, rotated so it begins after the final queue id this workout
    /// credited: `[A,B,C]` closed by C repeats as `[A,B,C]`, closed by B becomes `[C,A,B]`.
    @discardableResult
    public static func refillAfter(_ s: inout Doc, w: Doc, today: String, now: Double) -> Bool {
        guard let (q, rotation, id) = managed(s), WorkoutFlow.queueView(s, today: today)?.complete == true else { return false }
        let full = sequenceOf(s)
        if !full.isEmpty, !isSimpleSequence(full) {
            // A loop with rest days or repeats: the pass must be the segment at `at`, or the
            // editor resyncs it on its next save.
            guard let seg = segmentAt(full, at: intOf(rotation["at"]) ?? 0), seg.ids == q.ids else { return false }
            let bound = [w["d"]?.string, lastCreditDay(s, today)].compactMap { $0 }.filter { !$0.isEmpty }.sorted().last
            advanceLoop(&s, q: q, bound: bound, today: today, now: now)
            return true
        }
        let seq = rotationIds(s)
        guard isCircular(q.ids, seq) else { return false }
        let credited = WorkoutFlow.routineIDs(w)
        let last = q.ids.last { credited.contains($0) }
        // The same dates as lastCreditDay; with none of them left, the next pass starts today.
        let latest = dayAfter(today)
        let bound = [w["d"]?.string, lastCreditDay(s, today)].compactMap { $0 }.filter { !$0.isEmpty && $0 <= latest }.sorted().last
        // The rotation's own label only, never the closing pass's.
        s["queue"] = .object(newPass(rotate(seq, after: last), labelOf(rotation), id, bound.map(dayAfter) ?? today, sinceAfter(s, q, now)))
        return true
    }

    // MARK: - Starting over and stopping

    /// "Start new pass": throw the current pass away and begin the saved sequence again, right
    /// now. Today is its first day, and nothing logged before this moment counts for it
    /// (`strict`). A live workout on one of the loop's routines, already running when the loop
    /// is started over, belongs to the new pass. Returns true when it replaced the queue.
    @discardableResult
    public static func startNewPass(_ s: inout Doc, today: String, now: Double) -> Bool {
        guard var rotation = s["rotation"]?.object else { return false }
        let seq = sequenceOf(s)
        // A loop with rest days or repeats starts over from its first segment.
        let loop = (!seq.isEmpty && !isSimpleSequence(seq)) ? segmentAt(seq, at: 0) : nil
        if let loop { rotation["at"] = .number(Double(loop.start)) }
        let ids = loop?.ids ?? rotationIds(s)
        guard !ids.isEmpty else { return false }
        let q = WorkoutFlow.queueOf(s)
        if let q { sweepPins(&s, ownedIds(s, q), today) }
        let since: Double
        if let active = s["active"]?.object, active["backfill"] == nil, let start = number(active["start"]), start <= now,
           WorkoutFlow.routineIDs(active).contains(where: { ids.contains($0) }) {
            since = q.map { sinceAfter(s, $0, start) } ?? start
        } else {
            since = q.map { sinceAfter(s, $0, now) } ?? now
        }
        var pass = newPass(ids, labelOf(rotation), rotation["id"]?.string ?? "", today, since)
        pass["strict"] = .bool(true)
        s["rotation"] = .object(rotation)
        s["queue"] = .object(pass)
        return true
    }

    /// Ends the current pass without touching the saved sequence. Sweeps the pass's future pins,
    /// so a dropped pass never resurfaces as a plain routine override once the weekday plan is
    /// back in charge.
    public static func stopPass(_ s: inout Doc, today: String) {
        if let q = WorkoutFlow.queueOf(s) { sweepPins(&s, ownedIds(s, q), today) }
        s["queue"] = .null
    }
}
