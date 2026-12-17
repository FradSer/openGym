// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore

func homeDay(_ date: Date) -> String {
    let f = DateFormatter(); f.calendar = Calendar(identifier:.gregorian); f.locale = Locale(identifier:"en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from:date)
}
func homeObjects(_ value: JSONValue?) -> [[String:JSONValue]] { value?.array?.compactMap(\.object) ?? [] }
func homeIDs(_ value: JSONValue?) -> [String] { value?.array?.compactMap(\.string) ?? value?.string.map { [$0] } ?? [] }

/// Read-only port of queue.ts and history/day-plan.ts effectiveRoutineIds, not a queue writer.
enum HomeSchedule {
    static func routines(_ backup:OpenGymBackup?) -> [[String:JSONValue]] { homeObjects(backup?.raw["routines"]) }
    /// queue.ts queueOf: normalized ids. The DONE RULE, strict mode, pins and the dated name
    /// clause are implemented in OpenGymCore.
    static func queueIDs(_ backup:OpenGymBackup?) -> [String] {
        WorkoutFlow.queueOf(backup?.raw ?? [:])?.ids ?? []
    }
    static func done(_ id:String,_ backup:OpenGymBackup?, today:String?=nil) -> Bool {
        WorkoutFlow.queueDone(backup?.raw ?? [:], today: today ?? homeDay(Date())).contains(id)
    }
    static func queueView(_ backup:OpenGymBackup?, today:String?=nil) -> WorkoutFlow.QueueView? {
        WorkoutFlow.queueView(backup?.raw ?? [:], today: today ?? homeDay(Date()))
    }
    static func weekTally(_ backup:OpenGymBackup?, today:String?=nil) -> (done:Int,planned:Int) {
        WorkoutFlow.weekTally(backup?.raw ?? [:], today: today ?? homeDay(Date()))
    }
    /// The session the queue names next for today, or nil when it has none to name: a pass that
    /// is complete, or one still waiting for its start day.
    static func nextSession(_ backup:OpenGymBackup?, today:String?=nil) -> WorkoutFlow.QueueItem? {
        guard let view = queueView(backup, today: today), !view.waiting, !view.complete else { return nil }
        return view.items.first { $0.state == "next" }
    }
    /// The routines planned for a date, in merge order (effectiveRoutineIds): the override, the
    /// coach week's next session, the weekday's own routines.
    static func effective(_ backup:OpenGymBackup?,date:Date,today:Date=Date()) -> [String] {
        let iso = homeDay(date), todayISO = homeDay(today)
        let raw = backup?.raw ?? [:]
        let override = raw["dayPlan"]?.object?[iso]?.string
        if override == "rest" { return [] }
        let known = Set(routines(backup).compactMap {$0["id"]?.string})
        // A combined pick is the day: the weekday's routines do not ride along, and a fulfilled
        // one drops out.
        if let list = DayPlan.pickList(raw, iso) {
            let left = list.filter { known.contains($0) && WorkoutFlow.pinState(raw, id: $0, today: todayISO, iso: iso) != "done" }
            if !left.isEmpty { return left }
        }
        // An override naming a queue session is a pin: the session is that day's, with the
        // weekday's own routines riding along as on any queue day.
        let pin = WorkoutFlow.pinState(raw, id: override, today: todayISO, iso: iso)
        if pin == nil, let override, known.contains(override) { return [override] }
        let weekday = String(Calendar(identifier:.gregorian).component(.weekday,from:date)-1)
        // A routine in the loop this app runs has no weekday of its own, whichever segment is running.
        let loop = WorkoutFlow.loopIds(raw)
        let own = homeIDs(raw["week"]?.object?[weekday]).filter {known.contains($0) && !loop.contains($0)}
        let q = pin == "open" ? override : WorkoutFlow.queueNext(raw, iso: iso, today: todayISO)
        // The planner's weekday pointers stay hidden on the queue's day even when it has no
        // session for it (every remaining one pinned to another day).
        let queueIDs = raw["queue"]?.object?["ids"]?.array?.compactMap(\.string) ?? []
        let rides = q != nil || WorkoutFlow.queueLiveOn(raw, iso: iso, today: todayISO)
        return (q.map {[$0]} ?? []) + (rides ? own.filter {!queueIDs.contains($0)} : own)
    }
}
