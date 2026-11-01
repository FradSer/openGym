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
    static func queueIDs(_ backup:OpenGymBackup?) -> [String] {
        let valid = Set(routines(backup).compactMap {$0["id"]?.string}); var seen = Set<String>()
        return homeIDs(backup?.raw["queue"]?.object?["ids"]).filter { valid.contains($0) && seen.insert($0).inserted }
    }
    static func done(_ id:String,_ backup:OpenGymBackup?) -> Bool {
        guard let q = backup?.raw["queue"]?.object, let since = q["since"]?.number else { return false }
        let starts = q["startsOn"]?.string ?? homeDay(Date(timeIntervalSince1970:since/1000))
        let name = routines(backup).first {$0["id"]?.string == id}?["name"]?.string
        return (backup?.workouts ?? []).contains { w in
            let ids = homeIDs(w.raw["routineIds"] ?? w.raw["routineId"])
            return ids.contains(id) && ((w.start ?? 0) >= since || (q["strict"]?.bool != true && w.date >= starts && name.map { w.name.components(separatedBy:" + ").contains($0) } == true))
        }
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
        let q = raw["queue"]?.object ?? [:]
        let starts = q["startsOn"]?.string ?? homeDay(Date(timeIntervalSince1970:(q["since"]?.number ?? 0)/1000))
        let on = max(todayISO,starts)
        var next: String?
        if let override, isPin, remaining.contains(override) { next = override }
        else if iso == on {
            let pins = plan.compactMap { day,value -> (String,String)? in guard day >= todayISO, let id = value.string, remaining.contains(id) else {return nil};return(day,id) }.sorted {$0.0 < $1.0}
            next = pins.first {$0.0 == on}?.1 ?? remaining.first { id in !pins.contains {$0.1 == id} }
        }
        if next != nil || (!queue.isEmpty && iso == on && !remaining.isEmpty) { own.removeAll {queue.contains($0)} }
        var seen = Set<String>(); return ((next.map {[$0]} ?? [])+own).filter {seen.insert($0).inserted}
    }
}

