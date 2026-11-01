// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import OpenGymCore

enum HomeVisualData {
    struct WeightPoint: Identifiable { let id:String; let date:Date; let weight:Double }
    struct Weights { let points:[WeightPoint]; let skipped:Int }
    static func day(_ value:String)->Date? {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.calendar=Calendar(identifier:.gregorian);formatter.dateFormat="yyyy-MM-dd";formatter.isLenient=false
        guard value.count==10,let date=formatter.date(from:value),formatter.string(from:date)==value else{return nil}
        return Calendar.current.date(bySettingHour:12,minute:0,second:0,of:date)
    }
    static func weights(_ rows:[JSONValue],unit:String)->Weights {
        guard ["kg","lb"].contains(unit) else{return Weights(points:[],skipped:rows.count)}
        var skipped=0;var points:[WeightPoint]=[]
        for (index,value) in rows.enumerated() {
            guard let row=value.object,let d=row["d"]?.string,let noon=day(d),let weight=row["w"]?.number,weight.isFinite,weight>0,weight<=10000 else{skipped+=1;continue}
            if let explicit=row["unit"], explicit.string == nil {skipped+=1;continue}
            let source=row["unit"]?.string ?? unit
            guard ["kg","lb"].contains(source) else{skipped+=1;continue}
            var date=noon
            if let t=row["t"]?.number,t.isFinite,t>0 {
                let candidate=Date(timeIntervalSince1970:t/1000)
                if Calendar.current.isDate(candidate,inSameDayAs:noon){date=candidate}
            }
            let normalized=source==unit ? weight : weight*(unit=="lb" ? 2.2046226218 : 0.45359237)
            points.append(.init(id:"\(d)-\(index)",date:date,weight:normalized))
        }
        return Weights(points:points.sorted{$0.date<$1.date},skipped:skipped)
    }
}
