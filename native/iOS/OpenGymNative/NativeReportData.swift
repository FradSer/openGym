// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore

enum NativeReportData {
    struct Range {let from:Date;let to:Date
        func contains(_ date:Date)->Bool {let d=Calendar.current.startOfDay(for:date);return d>=from && d<=to}
    }
    struct Session:Identifiable {let id:String;let date:Date;let name:String;let sets:Int;let minutes:Double?;let raw:Workout}
    static func range(_ kind:String,from:Date,to:Date,today:Date=Date())->Range {
        let c=Calendar.current;let end=c.startOfDay(for:today)
        if kind=="7d" || kind=="4w" {return Range(from:c.date(byAdding:.day,value:kind=="7d" ? -6 : -27,to:end)!,to:end)}
        if kind=="3m" {let prior=c.date(byAdding:.month,value:-3,to:end)!;return Range(from:c.date(byAdding:.day,value:1,to:prior)!,to:end)}
        let a=c.startOfDay(for:from),b=c.startOfDay(for:to)
        let upper=min(max(a,b),end);return Range(from:min(min(a,b),upper),to:upper)
    }
    static func completedUnits(_ row:WorkoutSet)->Int {
        guard !row.isWarmup else{return 0}
        if let sides=row.raw["sides"]?.object {return ["L","R"].filter{sides[$0]?.object?["done"]?.bool==true}.count}
        return row.done ? 1 : 0
    }
    static func safeSetFields(_ fields:[String:JSONValue])->[String:JSONValue] {
        let scalars:Set<String>=["mode","type","phase","warmup","w","r","sec","min","speed","incline","done","rpe","rir","failure"]
        var safe=fields.filter {scalars.contains($0.key) && $0.value.object == nil && $0.value.array == nil}
        for key in ["drops","clusters"] {if let rows=fields[key]?.array {safe[key] = .array(rows.compactMap{row in row.object.map{JSONValue.object(safeSetFields($0))}})}}
        if let sides=fields["sides"]?.object {safe["sides"] = .object(sides.filter{["L","R"].contains($0.key)}.mapValues{.object(safeSetFields($0.object ?? [:]))})}
        return safe
    }
    static func sessions(_ workouts:[Workout],in range:Range)->[Session] {
        workouts.compactMap{workout in
            guard let date=HomeVisualData.day(workout.date),range.contains(date) else{return nil}
            let minutes:Double?
            if let start=workout.start,let end=workout.end,start.isFinite,end.isFinite,end>=start {minutes=(end-start)/60000}else{minutes=nil}
            return Session(id:workout.id,date:date,name:workout.name,sets:workout.entries.flatMap(\.sets).reduce(0){$0+completedUnits($1)},minutes:minutes,raw:workout)
        }.sorted{$0.date<$1.date}
    }
}
