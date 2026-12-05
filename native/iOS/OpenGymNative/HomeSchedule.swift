// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore

func homeDay(_ date: Date) -> String {
    let f = DateFormatter(); f.calendar = Calendar(identifier:.gregorian); f.locale = Locale(identifier:"en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from:date)
}
func homeObjects(_ value: JSONValue?) -> [[String:JSONValue]] { value?.array?.compactMap(\.object) ?? [] }
func homeIDs(_ value: JSONValue?) -> [String] { value?.array?.compactMap(\.string) ?? value?.string.map { [$0] } ?? [] }

/// Read-only port of queue.js done/pin/next and history.js effectiveRoutineIds, not a queue writer.
enum HomeSchedule {
    static func routines(_ backup:OpenGymBackup?) -> [[String:JSONValue]] { homeObjects(backup?.raw["routines"]) }
    /// queue.js queueOf / queueDone / queueRemaining: normalized ids, DONE RULE,
    /// strict mode and the dated name clause are implemented in OpenGymCore.
    static func queueIDs(_ backup:OpenGymBackup?) -> [String] {
        WorkoutFlow.queueOf(backup?.raw ?? [:])?.ids ?? []
    }
    static func done(_ id:String,_ backup:OpenGymBackup?) -> Bool {
        WorkoutFlow.queueDone(backup?.raw ?? [:]).contains(id)
    }
    static func queueView(_ backup:OpenGymBackup?, today:String?=nil) -> WorkoutFlow.QueueView? {
        WorkoutFlow.queueView(backup?.raw ?? [:], today:today ?? homeDay(Date()))
    }
    static func weekTally(_ backup:OpenGymBackup?, today:String?=nil) -> (done:Int,planned:Int) {
        WorkoutFlow.weekTally(backup?.raw ?? [:], today:today ?? homeDay(Date()))
    }
    static func effective(_ backup:OpenGymBackup?,date:Date,today:Date=Date()) -> [String] {
        let iso = homeDay(date), todayISO = homeDay(today)
        let raw = backup?.raw ?? [:], plan = raw["dayPlan"]?.object ?? [:]
        let override = plan[iso]?.string
        if override == "rest" { return [] }
        let known = Set(routines(backup).compactMap {$0["id"]?.string})
        let queue = queueIDs(backup), remaining = queue.filter {!done($0,backup)}
        let isPin = override.map { queue.contains($0) } ?? false
        if let override, !isPin, known.contains(override) { return [override] }
        let weekday = String(Calendar(identifier:.gregorian).component(.weekday,from:date)-1)
        var own = homeIDs(raw["week"]?.object?[weekday]).filter {known.contains($0)}
        let q = WorkoutFlow.queueOf(raw)
        let starts = q?.startsOn ?? homeDay(Date(timeIntervalSince1970:(raw["queue"]?.object?["since"]?.number ?? 0)/1000))
        let on = max(todayISO,starts)
        var next: String?
        // A per-date pin names a session on its own day even in strict mode; the
        // strict flag only disables the dated *name* clause for DONE RULE.
        if let override, isPin, remaining.contains(override) { next = override }
        else if iso == on {
            let pins = plan.compactMap { day,value -> (String,String)? in guard day >= todayISO, let id = value.string, remaining.contains(id) else {return nil};return(day,id) }.sorted {$0.0 < $1.0}
            next = pins.first {$0.0 == on}?.1 ?? remaining.first { id in !pins.contains {$0.1 == id} }
        }
        if next != nil || (!queue.isEmpty && iso == on && !remaining.isEmpty) { own.removeAll {queue.contains($0)} }
        var seen = Set<String>(); return ((next.map {[$0]} ?? [])+own).filter {seen.insert($0).inserted}
    }
}

