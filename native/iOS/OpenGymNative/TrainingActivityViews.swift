// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Counts recorded sessions only; not a fatigue score or automatic coaching recommendation.
struct TrainingActivityHeatmap: View {
    @EnvironmentObject private var store:TrainingStore
    @State private var muscle="all"
    let workouts: [Workout]
    @Binding var selectedDay: Date
    private let rows = Array(repeating: GridItem(.fixed(24), spacing:4), count:7)
    private var days: [Date] {
        let calendar=Calendar.current
        let today=calendar.startOfDay(for:Date())
        return (-83...0).compactMap {calendar.date(byAdding:.day,value:$0,to:today)}
    }
    private var metadata:[String:[String:JSONValue]] {Dictionary(ExerciseCatalogue.exercises(backup:store.backup).compactMap{item in item["id"]?.string.map{($0,item)}},uniquingKeysWith:{first,_ in first})}
    private var muscleNames:[String] {Array(Set(workouts.flatMap(\.entries).flatMap{NativeMusclesView.muscleIDs(metadata[$0.id] ?? [:])})).sorted()}
    private var counts:[String:Int] {
        let filtered=muscle=="all" ? workouts : workouts.filter{workout in workout.entries.contains{entry in entry.sets.contains(where:{$0.hasCompletedWork}) && NativeMusclesView.muscleIDs(metadata[entry.id] ?? [:]).contains(muscle)}}
        return Dictionary(grouping:filtered,by:{$0.date}).mapValues(\.count)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("近 12 周训练频率").font(.headline)
            Picker("肌群筛选",selection:$muscle) {Text("全部训练").tag("all");ForEach(muscleNames,id:\.self){Text($0).tag($0)}}
            if muscle != "all" {MiniBodyMap(muscles:[muscle])}
            ScrollView(.horizontal) {
                LazyHGrid(rows:rows,spacing:4) {
                    ForEach(days,id:\.self) {date in
                        let count=counts[HomeDashboardView.dayString(date)] ?? 0
                        Button {selectedDay=date} label: {
                            RoundedRectangle(cornerRadius:4)
                                .fill(count == 0 ? Color.secondary.opacity(0.12) : Color.accentColor.opacity(min(1,0.35+Double(count)*0.2)))
                                .frame(width:24,height:24)
                                .overlay(RoundedRectangle(cornerRadius:4).stroke(Calendar.current.isDate(date,inSameDayAs:selectedDay) ? Color.primary : .clear,lineWidth:2))
                        }.buttonStyle(.plain)
                        .accessibilityLabel("\(date.formatted(date:.complete,time:.omitted))，\(count) 次训练")
                        .accessibilityHint("选择这天查看记录")
                    }
                }.padding(3)
            }
            Text("每格一天，颜色按已保存训练次数加深；点选查看当天。肌群筛选包含目录主要及次要肌群，按有已完成动作的训练次数计数，不是强度或恢复建议。").font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct WorkoutMuscleOverview: View {
    @EnvironmentObject private var store:TrainingStore
    let workout:Workout
    private var muscles:[String:Int] {
        let metadata=Dictionary(ExerciseCatalogue.exercises(backup:store.backup).compactMap {item in item["id"]?.string.map{($0,item)}},uniquingKeysWith:{first,_ in first})
        var result:[String:Int]=[:]
        for entry in workout.entries where entry.sets.contains(where:{$0.hasCompletedWork}) {
            let key=metadata[entry.id]?["mg"]?.string ?? metadata[entry.id]?["tg"]?.string ?? "未分类"
            result[key,default:0] += 1
        }
        return result
    }
    var body:some View {
        Section("本次动作肌群") {
            let metadata=Dictionary(ExerciseCatalogue.exercises(backup:store.backup).compactMap{item in item["id"]?.string.map{($0,item)}},uniquingKeysWith:{first,_ in first})
            let involved=Set(workout.entries.filter{$0.sets.contains(where:{$0.hasCompletedWork})}.flatMap{NativeMusclesView.muscleIDs(metadata[$0.id] ?? [:])})
            if !involved.isEmpty {MiniBodyMap(muscles:involved,compact:false).frame(maxWidth:.infinity)}
            ForEach(muscles.keys.sorted(),id:\.self){muscle in
                LabeledContent(muscle,value:"\(muscles[muscle] ?? 0) 个动作条目")
            }
            if muscles.isEmpty {Text("没有已完成动作可统计").foregroundStyle(.secondary)}
            Text("取动作目录主要肌群，计已完成动作条目而非训练容量；未做次要肌群权重、疲劳或PR推断。不加载受限动作缩略图。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
