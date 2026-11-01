// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct SetTimerSection: View {
    @EnvironmentObject private var store: TrainingStore
    private var timer: [String:JSONValue]? { store.backup?.raw["nativeSetTimer"]?.object }
    var body: some View {
        if let timer {
            Section("正在计时的组") {
                TimelineView(.periodic(from:.now,by:1)) { context in
                    let elapsed=store.repository?.setTimerElapsed(now:context.date) ?? 0
                    LabeledContent("已用",value:"\(Int(elapsed)) 秒").monospacedDigit()
                    LabeledContent("距计划",value:"\(Int(max(0,(timer["plannedSec"]?.number ?? 0)-elapsed))) 秒").monospacedDigit()
                    if let planned=timer["plannedSec"]?.number,planned>0,elapsed>=planned {Label("计划时长已到，请确认实际时长后完成",systemImage:"timer").font(.headline).padding(8).background(Color.accentColor.opacity(0.15),in:RoundedRectangle(cornerRadius:10))}
                }
                if timer["workoutID"]?.string != store.backup?.active?.id {
                    Text("计时属于另一训练，不能写入当前组。").foregroundStyle(.red)
                } else {
                    HStack {
                        Button(timer["runningSince"]?.number == nil ? "继续" : "暂停") {
                            _ = store.perform { repo in if timer["runningSince"]?.number == nil {try repo.resumeSetTimer()}else{try repo.pauseSetTimer()} }
                        }
                        Button("按实际时长完成") { _ = store.perform {try $0.finishSetTimer()} }
                    }.buttonStyle(.borderless)
                }
                Button("取消计时，不录组",role:.destructive){_ = store.perform{try $0.cancelSetTimer()}}
                Text("基于保存的开始时间，暂停/恢复可跨重启。到零不会自动完成；请确认实际时长。未实现锁屏提示。").font(.caption)
            }
        }
    }
}

struct AddRoutineSection: View {
    @EnvironmentObject private var store: TrainingStore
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
    @EnvironmentObject private var store: TrainingStore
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
    @EnvironmentObject private var store:TrainingStore
    let workout:Workout
    var body:some View {
        List {
            Section{Label("训练已保存",systemImage:"checkmark.circle.fill");Text(workout.name).font(.title2)}
            WorkoutFinishExtras(workout:workout)
            Section {
                NavigationLink("查看全部记录"){WorkoutReadView(workout:workout)}
                NavigationLink("生成训练分享卡片"){WorkoutShareView(workout:workout)}
            }
        }.navigationTitle("本次训练")
    }
}
