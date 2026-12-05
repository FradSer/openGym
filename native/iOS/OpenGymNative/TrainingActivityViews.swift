// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Counts recorded sessions only; not a fatigue score or automatic coaching recommendation.
struct TrainingActivityHeatmap: View {
    @Environment(TrainingStore.self) private var store
    @ScaledMetric(relativeTo: .caption) private var scaledDaySpacing: CGFloat = 8
    private var daySpacing: CGFloat { max(8, scaledDaySpacing) }
    @State private var muscle="all"
    let workouts: [Workout]
    @Binding var selectedDay: Date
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
        let dates = days
        let dayCounts = counts
        VStack(alignment:.leading,spacing:8) {
            Text("近 12 周训练频率").font(.headline)
            Menu {
                Picker("肌群筛选", selection: $muscle) {
                    Text("全部训练").tag("all")
                    ForEach(muscleNames, id: \.self) { Text(NativeLocalization.taxonomy($0)).tag($0) }
                }
            } label: {
                HStack {
                    if muscle == "all" { Text("全部训练") } else { Text(NativeLocalization.taxonomy(muscle)) }
                    Image(systemName: "chevron.up.chevron.down").accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .leading)
            }
            .accessibilityIdentifier("activity.muscleFilter")
            .accessibilityLabel("肌群筛选")
            .accessibilityValue(muscle == "all" ? Text("全部训练") : Text(NativeLocalization.taxonomy(muscle)))
            if muscle != "all" {MiniBodyMap(muscles:[muscle],bodyStyle:store.backup?.raw["body"]?.string ?? "male")}
            Text("activity.frequencyGuide")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("activity.guide")
            HStack(spacing: 8) {
                ForEach(0..<4) { count in
                    VStack(spacing: 4) {
                        TrainingActivityMark(count: count)
                        Text(count == 3 ? "3+" : count.formatted())
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("activity.frequencyLegend")
            .accessibilityIdentifier("activity.legend")
            activityGrid(days: dates, counts: dayCounts)
            Divider().padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedDay, format: .dateTime.year().month().day())
                Text("activity.selectedWorkoutCount \(dayCounts[HomeDashboardView.dayString(selectedDay)] ?? 0)")
            }
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("activity.selection")
            DisclosureGroup("activity.countingDetails") {
                Text("activity.countingExplanation")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.heatmap")
    }

    private func activityGrid(days: [Date], counts: [String: Int]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: daySpacing)], spacing: daySpacing) {
            ForEach(days, id: \.self) { date in
                let day = HomeDashboardView.dayString(date)
                let count = counts[day] ?? 0
                let selected = Calendar.current.isDate(date, inSameDayAs: selectedDay)
                Button { selectedDay = date } label: {
                    TrainingActivityDayLabel(count: count, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity.day.\(day)")
                .accessibilityLabel(Text("activity.day.summary \(date.formatted(.dateTime.year().month(.wide).day().weekday(.wide).locale(NativeLocalization.currentLocale))) \(String(count))"))
                .accessibilityValue(selected ? "选中" : "未选中")
                .accessibilityHint("选择这天查看记录")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("activity.grid")
    }
}

struct WorkoutMuscleOverview: View {
    @Environment(TrainingStore.self) private var store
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
        Section {
            let metadata=Dictionary(ExerciseCatalogue.exercises(backup:store.backup).compactMap{item in item["id"]?.string.map{($0,item)}},uniquingKeysWith:{first,_ in first})
            let involved=Set(workout.entries.filter{$0.sets.contains(where:{$0.hasCompletedWork})}.flatMap{NativeMusclesView.muscleIDs(metadata[$0.id] ?? [:])})
            if !involved.isEmpty {MiniBodyMap(muscles:involved,compact:false,bodyStyle:store.backup?.raw["body"]?.string ?? "male").frame(maxWidth:.infinity)}
            ForEach(muscles.keys.sorted(),id:\.self){muscle in
                LabeledContent { Text("activity.muscleEntries \(String(muscles[muscle] ?? 0))") } label: { Text(NativeLocalization.taxonomy(muscle)) }
            }
            if muscles.isEmpty {Text("没有已完成动作可统计").foregroundStyle(.secondary)}
            Text("取动作目录主要肌群，计已完成动作条目而非训练容量；未做次要肌群权重、疲劳或PR推断。不加载受限动作缩略图。").font(.caption).foregroundStyle(.secondary)
        } header: {
            NativeHealthSectionLabel(title: "本次动作肌群", systemName: "figure.stand", tone: .body)
        }
    }
}
