// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum WorkoutNavigation {
    public static func previous(exerciseID:String,before workout:Workout,in history:[Workout])->Workout? {
        guard let start=workout.start,start.isFinite,start>0 else{return nil}
        return history.filter {candidate in
            guard candidate.id != workout.id,let previous=candidate.start,previous.isFinite,previous>0,previous<start else{return false}
            return candidate.entries.contains{$0.id==exerciseID && $0.sets.contains(where:\.hasCompletedWork)}
        }.max{($0.start ?? 0)<($1.start ?? 0)}
    }
    public struct Chip:Identifiable,Equatable,Sendable {
        public let entries:[Int]
        public let state:String
        public var id:String {entries.map(String.init).joined(separator:"-")}
    }
    public static func progress(_ entry:WorkoutEntry)->String {
        let work=entry.sets.filter{!$0.isWarmup}
        if !work.isEmpty && work.allSatisfy(\.done){return "done"}
        return entry.sets.contains {row in row.done || (row.raw["sides"]?.object?.values.contains{$0.object?["done"]?.bool == true} ?? false)} ? "partial":"todo"
    }
    /// Matches upstream supersetUnits: only adjacent equal nonempty group IDs form one unit.
    public static func chips(_ entries:[WorkoutEntry])->[Chip] {
        var units:[[Int]]=[]
        for index in entries.indices {
            if index>0,let group=entries[index].raw["sg"]?.string,!group.isEmpty,group==entries[index-1].raw["sg"]?.string {units[units.count-1].append(index)}
            else{units.append([index])}
        }
        return units.map {unit in
            let values=unit.map{progress(entries[$0])}
            return Chip(entries:unit,state:values.allSatisfy{$0=="done"} ? "done":values.contains{$0 != "todo"} ? "partial":"todo")
        }
    }
}
