import Foundation

/// A read-only CSV preview. Does not invent an exercise mapping or alter training data.
public struct ExternalCSVPreview:Equatable,Sendable {
    public let headers:[String]
    public let rows:[[String]]
    public var exerciseNames:[String] {
        guard let index=headers.firstIndex(where:{["exercise_title","exercise","exercise name"].contains($0.lowercased())}) else{return []}
        return Array(Set(rows.map{$0[index]})).sorted()
    }
    public static func parse(_ data:Data)throws->Self {
        guard data.count<=10*1024*1024,var text=String(data:data,encoding:.utf8) else{throw GymError.invalidInput(GymLocalization.string("CSV 必须为 UTF-8 且不超过 10 MiB"))}
        if text.hasPrefix("\u{FEFF}"){text.removeFirst()}
        var records:[[String]]=[];var row:[String]=[];var field="";var quoted=false;var closed=false
        var i=text.startIndex
        func emitField(){row.append(field);field="";closed=false}
        func emitRow()throws{emitField();if !(row.count==1 && row[0].isEmpty){records.append(row)};row=[];guard records.count<=100_001 else{throw GymError.invalidInput(GymLocalization.string("CSV 行数超过限制"))}}
        while i<text.endIndex {
            let c=text[i];let next=text.index(after:i)
            if quoted {
                if c=="\"" {if next<text.endIndex && text[next]=="\""{field.append("\"");i=text.index(after:next);continue}else{quoted=false;closed=true}}
                else{field.append(c)}
            } else if c==","{emitField()}
            else if c=="\n" || c=="\r\n" || c=="\r"{try emitRow()}
            else if c=="\""{guard field.isEmpty,!closed else{throw GymError.invalidInput(GymLocalization.string("CSV 引号位置无效"))};quoted=true}
            else{guard !closed else{throw GymError.invalidInput(GymLocalization.string("CSV 闭合引号之后出现额外字符"))};field.append(c)}
            i=next
        }
        guard !quoted else{throw GymError.invalidInput(GymLocalization.string("CSV 引号未闭合"))}
        if !field.isEmpty || !row.isEmpty || closed {try emitRow()}
        guard let headers=records.first,!headers.isEmpty,headers.allSatisfy({!$0.isEmpty}),Set(headers).count==headers.count else{throw GymError.invalidInput(GymLocalization.string("CSV 缺少唯一表头"))}
        let rows=Array(records.dropFirst());guard rows.allSatisfy({$0.count==headers.count}) else{throw GymError.invalidInput(GymLocalization.string("CSV 列数与表头不一致"))}
        return .init(headers:headers,rows:rows)
    }
}

public enum CSVExport {
    /// Quote a text cell and neutralize spreadsheet formula-leading values.
    public static func textCell(_ text:String)->String {
        let check=text.trimmingCharacters(in:.whitespacesAndNewlines)
        let risky=["=","+","-","@"].contains(where:check.hasPrefix) || text.hasPrefix("\t") || text.hasPrefix("\r")
        let safe=risky ? "'"+text : text
        return "\""+safe.replacingOccurrences(of:"\"",with:"\"\"")+"\""
    }
}

/// Counts describe replacement, never the upstream CSV merge policy.
public struct BackupImportSummary: Sendable {
    public let workouts:Int, sets:Int, completedSets:Int, routines:Int, customExercises:Int, bodyweight:Int, measurements:Int
    public let matchingIDs:Int, removedIDs:Int, matchingDates:Int, invalidDates:Int
    public let dateRange:String, unit:String, hasActive:Bool
    public init(incoming:OpenGymBackup,current:OpenGymBackup?) {
        workouts=incoming.workouts.count;sets=incoming.workouts.reduce(0){$0+$1.entries.reduce(0){$0+$1.sets.count}};completedSets=incoming.workouts.reduce(0){$0+$1.completedSetCount}
        routines=incoming.raw["routines"]?.array?.count ?? 0;customExercises=incoming.raw["customEx"]?.array?.count ?? 0;bodyweight=incoming.raw["bodyweight"]?.array?.count ?? 0;measurements=incoming.raw["measurements"]?.array?.count ?? 0
        let old=Set(current?.workouts.map(\.id) ?? []),new=Set(incoming.workouts.map(\.id));matchingIDs=old.intersection(new).count;removedIDs=old.subtracting(new).count
        let dates=incoming.workouts.map(\.date).filter(Self.validDate).sorted();invalidDates=workouts-dates.count
        matchingDates=Set(dates).intersection(Set(current?.workouts.map(\.date).filter(Self.validDate) ?? [])).count
        dateRange=dates.first.map{$0+" — "+(dates.last ?? $0)} ?? "无有效 YYYY-MM-DD 日期";unit=incoming.unit;hasActive=incoming.active != nil
    }
    static func validDate(_ value:String)->Bool {
        let f=DateFormatter();f.locale=Locale(identifier:"en_US_POSIX");f.timeZone=TimeZone(secondsFromGMT:0);f.dateFormat="yyyy-MM-dd";f.isLenient=false
        return value.count==10 && f.date(from:value).map{f.string(from:$0)==value} == true
    }
}

public struct CSVFieldPreview:Sendable,Identifiable {
    public var id:String {field}; public let field:String, column:String?, samples:[String]
}
public extension ExternalCSVPreview {
    /// Header suggestions only. Does not resolve exercise identity, convert units or infer sessions.
    var fieldMapping:[CSVFieldPreview] {
        let aliases:[(String,[String])]=[("动作名称",["exercise","exercise name","exercise title"]),("动作 ID",["exercise id"]),("日期/开始时间",["date","workout date","start time","start date"]),("训练名称",["workout name","title","workout"]),("公斤重量",["weight kg"]),("磅重量",["weight lbs","weight lb"]),("未注明单位的重量",["weight"]),("重量单位",["weight unit","unit"]),("次数",["reps","repetitions"]),("时长（秒）",["seconds","duration seconds","set duration sec","duration s"]),("组类型",["set type"]),("RPE",["rpe","rpe rating"]),("RIR",["rir","reps in reserve"])]
        func norm(_ s:String)->String {s.lowercased().components(separatedBy:CharacterSet.alphanumerics.inverted).filter{ !$0.isEmpty }.joined(separator:" ")}
        return aliases.map {name,keys in let index=headers.firstIndex{keys.contains(norm($0))};return CSVFieldPreview(field:name,column:index.map{headers[$0]},samples:index.map{i in Array(rows.prefix(3).map{$0[i]})} ?? [])}
    }
    var duplicateRowCount:Int {rows.count-Set(rows).count}
    var emptyRowCount:Int {rows.filter{$0.allSatisfy{$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty}}.count}
    var numericIssueCount:Int {
        let fields=Set(["公斤重量","磅重量","未注明单位的重量","次数","时长（秒）","RPE","RIR"])
        let indices=fieldMapping.filter{fields.contains($0.field)}.compactMap{$0.column.flatMap{headers.firstIndex(of:$0)}}
        return rows.filter {row in indices.contains {i in let s=row[i].trimmingCharacters(in:.whitespaces);if s.isEmpty{return false};guard let n=Double(s),n.isFinite else{return true};return n<0 || n>1_000_000}}.count
    }
}
