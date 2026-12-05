// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct SetTimerSection: View {
    @Environment(TrainingStore.self) private var store
    private var timer: [String:JSONValue]? { store.backup?.raw["nativeSetTimer"]?.object }
    var body: some View {
        if let timer {
            Section("正在计时的组") {
                TimelineView(.periodic(from:.now,by:1)) { context in
                    let elapsed=store.repository?.setTimerElapsed(now:context.date) ?? 0
                    LabeledContent("已用",value:NativeLocalization.string("duration.seconds \(String(Int(elapsed)))")).monospacedDigit()
                    LabeledContent("距计划",value:NativeLocalization.string("duration.seconds \(String(Int(max(0,(timer["plannedSec"]?.number ?? 0)-elapsed))))")).monospacedDigit()
                    if let planned=timer["plannedSec"]?.number,planned>0,elapsed>=planned {Label("计划时长已到，请确认实际时长后完成",systemImage:"timer").font(.headline).padding(8).background(Color.accentColor.opacity(0.15),in:RoundedRectangle(cornerRadius:10))}
                }
                if timer["workoutID"]?.string != store.backup?.active?.id {
                    Text("计时属于另一训练，不能写入当前组。").foregroundStyle(.red)
                } else {
                    NativeActionRow {
                        Button {
                            _ = store.perform { repo in if timer["runningSince"]?.number == nil {try repo.resumeSetTimer()}else{try repo.pauseSetTimer()} }
                        } label: {Text(timer["runningSince"]?.number == nil ? LocalizedStringKey("继续") : LocalizedStringKey("暂停")).nativeActionTarget()}
                        Button { _ = store.perform {try $0.finishSetTimer()} } label: {Text("按实际时长完成").nativeActionTarget()}
                    }.buttonStyle(.borderless).accessibilityElement(children:.contain)
                }
                Button("取消计时，不录组",role:.destructive){_ = store.perform{try $0.cancelSetTimer()}}
                Text("基于保存的开始时间，暂停/恢复可跨重启。到零不会自动完成；请确认实际时长。未实现锁屏提示。").font(.caption)
            }
        }
    }
}

struct AddRoutineSection: View {
    @Environment(TrainingStore.self) private var store
    var body: some View {
        Section("追加例程") {
            Menu("选择例程合并到当前训练") {
                ForEach(Array((store.backup?.raw["routines"]?.array ?? []).compactMap(\.object).enumerated()),id:\.offset) { _, routine in
                    if let id=routine["id"]?.string {
                        Button(routine["name"]?.string ?? id){_ = store.perform{try $0.appendRoutine(id:id)}}
                            .disabled((store.backup?.active?.raw["routineIds"]?.array ?? []).contains(.string(id)))
                    }
                }
            }
            Text("保留当前训练和完成组，追加新例程；不自动运行进阶或重排超级组。").font(.caption)
        }
    }
}

struct ActiveEntryActions: View {
    @Environment(TrainingStore.self) private var store
    let entryIndex:Int
    @State private var group=""
    @State private var picking=false
    @State private var replacement:String?
    private var entry:WorkoutEntry? {
        guard let entries=store.backup?.active?.entries,entries.indices.contains(entryIndex) else{return nil}
        return entries[entryIndex]
    }
    var body:some View {
        if let entry {
            Section("负荷与动作") {
                NavigationLink("1RM、配重、杆重、器械档位"){NativeLoadToolsView(exerciseID:entry.id)}
                TextField("超级组标识（相同标识为同组）",text:$group)
                Button("保存超级组分组"){
                    let text=group.trimmingCharacters(in:.whitespacesAndNewlines)
                    _ = store.perform{try $0.updateActiveEntry(entryIndex:entryIndex,fields:["sg":text.isEmpty ? .null : .string(text)])}
                }
                Text("分组标识被保存与展示；自动轮流、组间休息流程尚未移植，完成不会自动勾选其他动作。").font(.caption)
                if let backups=entry.raw["target"]?.object?["subs"]?.array?.compactMap(\.string),!backups.isEmpty {
                    Menu("选择已配置的备用动作") {
                        ForEach(Array(Set(backups)).sorted(),id:\.self) {id in
                            Button(ExerciseCatalogue.name(id,backup:store.backup)){replacement=id}
                        }
                    }
                    Text("此入口使用明确替换：清除此动作组，不自动复制备用动作处方。确认前可取消。").font(.caption)
                }
                let muscle=ExerciseCatalogue.index[entry.id]?["mg"]?.string
                if let muscle {
                    Menu("同主要肌群快捷替换") {
                        ForEach(ExerciseCatalogue.exercises(backup:store.backup).filter {$0["mg"]?.string == muscle && $0["id"]?.string != entry.id}.prefix(30).compactMap {$0["id"]?.string},id:\.self) {id in
                            Button(ExerciseCatalogue.name(id,backup:store.backup)){replacement=id}
                        }
                    }
                    Text("按目录主要肌群列出前30项；非器械/难度等价推荐，其余可用完整选择器搜索。").font(.caption)
                }
                Button("替换动作…"){picking=true}
                Menu("把此动作保留到例程") {
                    ForEach(Array((store.backup?.raw["routines"]?.array ?? []).compactMap(\.object).enumerated()),id:\.offset){_,r in
                        if let id=r["id"]?.string{Button(r["name"]?.string ?? id){_ = store.perform{try $0.keepActiveEntryInRoutine(entryIndex:entryIndex,routineID:id)}}}
                    }
                }
            }
            .onAppear{group=entry.raw["sg"]?.string ?? ""}
            .sheet(isPresented:$picking){WorkoutExercisePickerSheet{item in replacement=item["id"]?.string;picking=false}}
            .confirmationDialog("替换将清除此动作现有组，是否继续？",isPresented:Binding(get:{replacement != nil},set:{if !$0{replacement=nil}})){
                Button("替换并清除此动作的组",role:.destructive){
                    if let id=replacement{_ = store.perform{try $0.replaceActiveEntry(entryIndex:entryIndex,exerciseID:id)}};replacement=nil
                }
            }
        }
    }
}

struct WorkoutCompletionView:View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var minimumMetricWidth: CGFloat = 200
    let workout:Workout
    @State private var entryIndex = 0
    @State private var routineID = ""
    @State private var saved = false
    @State private var confirmKeep = false

    private var unit:String { store.backup?.unit ?? "kg" }
    private var routines:[[String:JSONValue]] { HomeSchedule.routines(store.backup) }
    private var nextDate:Date? {
        for offset in 1...7 {
            if let date = Calendar.current.date(byAdding:.day,value:offset,to:Date()),!HomeSchedule.effective(store.backup,date:date).isEmpty {return date}
        };return nil
    }
    /// Weight PRs are stored as exercise ids; estimated-1RM records as objects. Both are read
    /// straight from the finished workout, so older records without these keys read as empty.
    private var weightPRIDs:[String] { (workout.raw["prs"]?.array ?? []).compactMap(\.string) }
    private struct E1Record:Identifiable {
        let id:String, est:Double, w:Double, r:Double, prev:Double
    }
    private var e1Records:[E1Record] {
        (workout.raw["e1prs"]?.array ?? []).compactMap { value in
            guard let o = value.object, let id = o["id"]?.string, let est = o["est"]?.number else { return nil }
            return E1Record(id:id, est:est, w:o["w"]?.number ?? 0, r:o["r"]?.number ?? 0, prev:o["prev"]?.number ?? 0)
        }
    }
    private var recordCount:Int { weightPRIDs.count + e1Records.count }

    /// A forward-looking hint is echoed ONLY when the workout actually carries one. Native does
    /// not compute a next prescription at finish, so nothing is predicted or fabricated here.
    private var nextPrescriptionHint:String? {
        for key in ["nextPrescription", "next"] {
            guard let value = workout.raw[key] else { continue }
            if let text = value.string, !text.isEmpty { return text }
            if let o = value.object {
                if let text = o["text"]?.string ?? o["hint"]?.string ?? o["note"]?.string, !text.isEmpty { return text }
                var parts:[String] = []
                if let w = o["weight"]?.number ?? o["w"]?.number { parts.append("\((w).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(unit)") }
                if let r = o["reps"]?.number ?? o["r"]?.number { parts.append("× \(Int(r))") }
                if let kind = o["kind"]?.string, !kind.isEmpty { parts.append(kind) }
                if !parts.isEmpty { return parts.joined(separator:" ") }
            }
        }
        return nil
    }
    private func fmt(_ v:Double)->String {
        v.formatted(.number.precision(.fractionLength(0...1)).grouping(.never))
    }
    private func name(_ id:String)->String { ExerciseCatalogue.name(id,backup:store.backup) }
    // Local copies of the finish-summary figures. Kept here so the completion screen no longer
    // renders the stale "PRs not computed" caption that used to sit beside them.
    private var completionDuration:String {
        guard let start = workout.start,let end = workout.end,start.isFinite,end.isFinite,end >= start else {return NativeLocalization.lookup("duration.incomplete")}
        return NativeLocalization.string("duration.minutes \(((end-start)/60_000).formatted(.number.precision(.fractionLength(0)).grouping(.never)))")
    }
    private var completionVolume:Double {
        workout.entries.filter(\.isEditable).flatMap(\.sets).filter {$0.done && !$0.isWarmup && $0.isEditable}.reduce(0) {$0 + ($1.weight ?? 0)*Double($1.reps ?? 0)}
    }

    var body:some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 20) {
                    NativeHealthHero(systemName: "checkmark.seal.fill", tone: .saved)
                        .frame(maxWidth: .infinity)
                    Text("训练已保存").font(.title2.bold())
                    Text(workout.name).font(.headline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 20) { completionMetrics }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumMetricWidth), spacing: 16,
                                                     alignment: .topLeading)],
                                  alignment: .leading, spacing: 20) { completionMetrics }
                    }
                    DisclosureGroup("workout.summary.calculation") {
                        Text("容量仅普通工作组，不含复杂组、自重及辅助器械折算；下次负荷由例程决定，未自动推算。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("workout.summary.calculation")
                }
                .padding(.vertical, 12)
                .listRowBackground(NativeHealthCardBackground(tone: .saved))
                .listRowSeparator(.hidden)
            }
            // Real PRs come from the finished workout. No trophy or badge is invented when absent.
            Section {
                DisclosureGroup {
                if recordCount == 0 {
                    Text("本次没有新纪录").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(weightPRIDs.enumerated()),id:\.offset) { _,id in
                        HStack(alignment:.top,spacing:8) {
                            NativeHealthIcon(systemName: "trophy.fill", tone: .progress)
                            VStack(alignment:.leading,spacing:2) {
                                Text("workout.summary.weightRecord").font(.caption).foregroundStyle(.secondary)
                                Text(name(id))
                            }
                        }
                    }
                    ForEach(Array(e1Records.enumerated()),id:\.offset) { _,rec in
                        HStack(alignment:.top,spacing:8) {
                            NativeHealthIcon(systemName: "chart.xyaxis.line", tone: .strength)
                            VStack(alignment:.leading,spacing:2) {
                                Text("workout.summary.estimatedRecord").font(.caption).foregroundStyle(.secondary)
                                Text("\(name(rec.id)) · \(fmt(rec.est)) \(unit)")
                                Text(rec.prev > 0
                                     ? NativeLocalization.string("workout.record.previous \(fmt(rec.w)) \(unit) \(String(Int(rec.r))) \(fmt(rec.prev)) \(unit)")
                                     : NativeLocalization.string("workout.record.first \(fmt(rec.w)) \(unit) \(String(Int(rec.r)))"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                } label: {
                    HStack(spacing: 12) {
                        NativeHealthIcon(systemName: "trophy.fill", tone: recordCount > 0 ? .progress : .neutral)
                        LabeledContent("workout.summary.records", value: String(recordCount))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityIdentifier("workout.summary.records")
            }
            if let hint = nextPrescriptionHint {
                Section {
                    DisclosureGroup {
                        Text(hint)
                        Text("处方来自已保存数据；未自动推算下次负荷。")
                            .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        HStack(spacing: 12) {
                            NativeHealthIcon(systemName: "arrow.right", tone: .plans)
                            Text("workout.summary.nextTarget")
                        }.frame(minHeight: 44)
                    }
                }
            }
            NativeLastAndNext(workout:workout)
            if !routines.isEmpty && !workout.entries.isEmpty {
                Section {
                    DisclosureGroup {
                    Picker("动作",selection:$entryIndex) {ForEach(Array(workout.entries.enumerated()),id:\.offset) { index,entry in Text(name(entry.id)).tag(index)}}
                    Picker("例程",selection:$routineID) {
                        Text("请选择例程").tag("")
                        ForEach(Array(routines.enumerated()),id:\.offset) { _,routine in Text(routine["name"]?.string ?? NativeLocalization.lookup("例程")).tag(routine["id"]?.string ?? "")}
                    }
                    Button("保留到例程") {confirmKeep = true}.disabled(routineID.isEmpty || !workout.entries.indices.contains(entryIndex))
                    if saved {Label("动作已加入例程",systemImage:"checkmark.circle.fill")}
                    Text("保留动作目标/组配置，不复制本次完成状态；例程已有该动作时拒绝重复。").font(.caption).foregroundStyle(.secondary)
                    } label: {
                        HStack(spacing: 12) {
                            NativeHealthIcon(systemName: "calendar.badge.plus", tone: .plans)
                            Text("workout.summary.keepInPlan")
                        }.frame(minHeight: 44)
                    }
                }.onChange(of:entryIndex) {_,_ in saved = false}.onChange(of:routineID) {_,_ in saved = false}
                .confirmationDialog("将所选动作加入该例程？",isPresented:$confirmKeep,titleVisibility:.visible) {
                    Button("加入") {saved = store.perform {try $0.keepWorkoutEntryInRoutine(workoutID:workout.id,entryIndex:entryIndex,routineID:routineID)}}
                }
            }
            if let nextDate {HomePlanningSection(date:nextDate)}
            else {Section("下一次安排") {Text("未来7天没有已排定例程。");NavigationLink("安排下一次训练") {PlansView()}}}
            if let next = HomeSchedule.queueIDs(store.backup).first(where:{!HomeSchedule.done($0,store.backup)}) {
                Section("轮转仍待完成") {NavigationLink(HomeSchedule.routines(store.backup).first {$0["id"]?.string == next}?["name"]?.string ?? next) {RoutineDetailView(routineID:next)}}
            }
            Section {
                NavigationLink { WorkoutReadView(workout: workout) } label: {
                    HStack(spacing: 12) {
                        NativeHealthIcon(systemName: "list.bullet.rectangle", tone: .progress)
                        Text("查看全部记录")
                    }.frame(minHeight: 44)
                }
                NavigationLink { WorkoutShareView(workout: workout) } label: {
                    HStack(spacing: 12) {
                        NativeHealthIcon(systemName: "square.and.arrow.up", tone: .library)
                        Text("生成训练分享卡片")
                    }.frame(minHeight: 44)
                }
            }
        }.nativeNavigationTitle("本次训练")
        .listStyle(.insetGrouped)
    }

    @ViewBuilder private var completionMetrics: some View {
        NativeHealthMetric(title: "时长", value: completionDuration, systemName: "timer", tone: .training)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workout.summary.duration")
        NativeHealthMetric(title: "完成组", value: String(workout.completedSetCount),
                           systemName: "checkmark.rectangle.fill", tone: .saved)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workout.summary.sets")
        NativeHealthMetric(title: "普通工作组容量",
                           value: completionVolume.formatted(.number.precision(.fractionLength(1)).grouping(.never)),
                           unit: NativeLocalization.string("volume.unit \(unit)"), systemName: "dumbbell.fill", tone: .strength)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("workout.summary.volume")
    }
}
