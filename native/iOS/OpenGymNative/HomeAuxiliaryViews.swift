// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import CoreGraphics
import OpenGymCore

struct HomePlanningSection: View {
    @Environment(TrainingStore.self) private var store
    let date: Date
    @State private var showActive = false
    private var planned: [String] { HomeSchedule.effective(store.backup,date:date) }
    var body: some View {
        Section("\(homeDay(date)) 的安排") {
            MiniRoutineBodyMap(routines:HomeSchedule.routines(store.backup).filter{planned.contains($0["id"]?.string ?? "")},backup:store.backup)
            if planned.isEmpty { Text("这一天没有安排训练。").foregroundStyle(.secondary) }
            ForEach(planned,id:\.self) { id in
                VStack(alignment:.leading,spacing:6) {
                    NavigationLink { RoutineDetailView(routineID:id) } label: { Text(HomeSchedule.routines(store.backup).first {$0["id"]?.string == id}?["name"]?.string ?? id) }
                    NativeRoutineStartButton(routineID:id,title:"现在开始此例程"){showActive=true}
                }
            }
            if store.backup?.active != nil { NavigationLink("继续进行中的训练") { ActiveWorkoutView() } }
            if let queue = HomeSchedule.queueView(store.backup) {
                DisclosureGroup(queue.label.isEmpty ? NativeLocalization.lookup("轮转进度") : queue.label) {
                    ForEach(queue.items,id:\.id) { item in
                        Label(item.name,
                              systemImage:item.state == "done" ? "checkmark.circle.fill" : item.state == "next" ? "arrow.right.circle.fill" : item.state == "pinned" ? "calendar" : "circle")
                        .foregroundStyle(item.state == "next" ? Color.accentColor : Color.secondary)
                    }
                    let tally = HomeSchedule.weekTally(store.backup)
                    Text("本周 \(tally.done) / \(tally.planned)；按已完成训练判断，不将进行中训练算作完成。这里不自动改写轮转队列。").font(.caption).foregroundStyle(.secondary)
                }
            }
            NavigationLink("编辑日程") { PlansView() }
        }.navigationDestination(isPresented:$showActive) { ActiveWorkoutView() }
    }
}

struct HomeGoalsSection: View {
    @Environment(TrainingStore.self) private var store
    @State private var editing = false
    @State private var target = ""
    @State private var dir = "hold"
    @State private var by = "%"
    @State private var low = "0"
    @State private var high = ""
    var body: some View {
        Section("体重目标") {
            if let goal = store.backup?.raw["targetW"]?.number { LabeledContent("目标体重",value:"\((goal).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(store.backup?.unit ?? "kg")") }
            else { Text("尚未设置目标体重").foregroundStyle(.secondary) }
            if let goal = store.backup?.raw["rateGoal"]?.object {
                LabeledContent("每周变化范围",value:NativeLocalization.string("goal.rateRange \(NativeLocalization.lookup(["lose":"减少", "gain":"增加", "hold":"维持"][goal["dir"]?.string ?? ""] ?? "方向")) \(String(goal["lo"]?.number ?? 0)) \(String(goal["hi"]?.number ?? 0)) \(goal["by"]?.string == "w" ? store.backup?.unit ?? "kg" : "%")"))
            }
            Button("编辑目标") {
                target = store.backup?.raw["targetW"]?.number.map {String($0)} ?? ""
                let rate = store.backup?.raw["rateGoal"]?.object ?? [:]
                let storedDirection = rate["dir"]?.string ?? "hold"; dir = ["lose","gain","hold"].contains(storedDirection) ? storedDirection : "hold"; by = rate["by"]?.string == "w" ? "w" : "%"; low = String(rate["lo"]?.number ?? 0); high = rate["hi"]?.number.map {String($0)} ?? ""; editing = true
            }
            NavigationLink("体重记录与趋势") { NativeBodyweightView(store:store) }
        }.sheet(isPresented:$editing) {
            NavigationStack { Form {
                Section("目标体重（\(store.backup?.unit ?? "kg")）") {
                    TextField("目标体重",text:$target).keyboardType(.decimalPad)
                    Button("保存体重目标") {
                        guard let n = Double(target),n.isFinite,n > 0,n <= 1000 else {store.error = "请输入有效目标体重。";return}
                        if store.perform({try $0.setValue(key:"targetW",value:.number((n*10).rounded()/10))}) {editing = false}
                    }
                    Button("移除体重目标",role:.destructive) {if store.perform({try $0.setValue(key:"targetW",value:.null)}) {editing = false}}
                }
                Section("每周变化范围（你自行设定，不是健康建议）") {
                    Picker("方向",selection:$dir) {Text("减少").tag("lose");Text("增加").tag("gain");Text("维持").tag("hold")}
                    Picker("单位",selection:$by) {Text("体重百分比").tag("%");Text(store.backup?.unit ?? "kg").tag("w")}
                    if dir != "hold" {TextField("下限",text:$low).keyboardType(.decimalPad)}
                    TextField(LocalizedStringKey(dir == "hold" ? "允许正负范围" : "上限"),text:$high).keyboardType(.decimalPad)
                    Button("保存变化范围") {
                        guard let hi = Double(high),hi.isFinite,hi > 0,hi <= 1000, let lo = Double(dir == "hold" ? "0" : low),lo.isFinite,lo >= 0,lo <= hi else {store.error = "范围无效；上限须大于0且不小于下限。";return}
                        let value:JSONValue = .object(["dir":.string(dir),"by":.string(by),"lo":.number(lo),"hi":.number(hi)])
                        if store.perform({try $0.setValue(key:"rateGoal",value:value)}) {editing = false}
                    }
                    Button("移除变化范围",role:.destructive) {if store.perform({try $0.setValue(key:"rateGoal",value:.null)}) {editing = false}}
                }
            }.nativeNavigationTitle("目标").toolbar {Button("取消") {editing = false}} }
        }
    }
}

struct DayNoteEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let date: Date
    @State private var tag = ""
    @State private var text = ""
    @State private var loaded = false
    private let tags = [("","无标签"),("sick","生病"),("travel","旅行"),("rest","休息"),("injured","受伤")]
    private var allowed: Bool {homeDay(date) <= homeDay(Date())}
    var body: some View {
        Form {
            Text(homeDay(date)).font(.headline)
            if !allowed {Text("未来日期不可填写缺席说明。").foregroundStyle(.secondary)}
            Picker("标签",selection:$tag) {ForEach(tags,id:\.0) {Text(LocalizedStringKey($0.1)).tag($0.0)}}.disabled(!allowed)
            TextEditor(text:$text).frame(minHeight:130).disabled(!allowed)
            Text("\(text.count)/500").font(.caption).foregroundStyle(text.count > 500 ? .red : .secondary)
            Button("保存") {write(clear:false)}.disabled(!allowed || text.count > 500)
            Button("移除备注",role:.destructive) {write(clear:true)}.disabled(!allowed)
        }.nativeNavigationTitle("日期备注").toolbar {Button("取消") {dismiss()}}
        .onAppear {
            guard !loaded else {return};loaded = true
            let old = store.backup?.raw["dayNotes"]?.object?[homeDay(date)]?.object ?? [:]
            tag = old["tag"]?.string ?? "";text = old["text"]?.string ?? ""
        }
    }
    private func write(clear:Bool) {
        guard allowed,(clear || text.count <= 500) else {return}
        if store.perform({try $0.setDayNote(day:homeDay(date), tag:tag, text:text, clear:clear)}) {dismiss()}
    }
}

private func ordinaryVolume(_ workout:Workout) -> Double {
    workout.entries.filter(\.isEditable).flatMap(\.sets).filter {$0.done && !$0.isWarmup && $0.isEditable}.reduce(0) {$0 + ($1.weight ?? 0)*Double($1.reps ?? 0)}
}
private func durationText(_ workout:Workout) -> String {
    guard let start = workout.start,let end = workout.end,start.isFinite,end.isFinite,end >= start else {return NativeLocalization.lookup("duration.incomplete")}
    return NativeLocalization.string("duration.minutes \(((end-start)/60_000).formatted(.number.precision(.fractionLength(0)).grouping(.never)))")
}

struct WorkoutShareView: View {
    @Environment(TrainingStore.self) private var store
    let workout: Workout
    @State private var file: URL?
    @State private var image: CGImage?
    @State private var rendering = false
    private var card: some View {
        VStack(alignment:.leading,spacing:16) {
            Text("openGym").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text(workout.name).font(.largeTitle.bold()).lineLimit(3)
            Text(workout.date + " · " + durationText(workout)).foregroundStyle(.secondary)
            HStack {
                VStack(alignment:.leading) {Text("\(workout.completedSetCount)").font(.title.bold());Text("完成组").font(.caption)}
                Spacer()
                VStack(alignment:.trailing) {Text((ordinaryVolume(workout)).formatted(.number.precision(.fractionLength(0)).grouping(.never))).font(.title.bold());Text("workout.share.volumeUnit \(store.backup?.unit ?? "kg")").font(.caption)}
            }
            Divider()
            ForEach(Array(workout.entries.prefix(10).enumerated()),id:\.offset) { _,entry in
                HStack {Text(ExerciseCatalogue.name(entry.id,backup:store.backup)).lineLimit(2);Spacer();Text("\(entry.sets.filter(\.done).count) 组").monospacedDigit()}
            }
            if workout.entries.count > 10 {Text("另有 \(workout.entries.count-10) 个动作未在卡片列出").font(.caption)}
            Text("容量仅普通工作组，不含自重/辅助等折算。未计算新PR。").font(.caption2).foregroundStyle(.secondary)
        }.padding(28).frame(width:390).background(Color.white).foregroundStyle(Color.black).environment(\.colorScheme,.light).environment(\.locale, NativeLocalization.locale(nil))
    }
    var body: some View {
        ScrollView {
            VStack(spacing:18) {
                card
                Text("只导出这次训练的名称、日期、时长、组数、容量与动作名称；不含备注、体重、照片或会员卡。分享前请检查预览。").font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                Button(LocalizedStringKey(rendering ? "正在生成…" : "生成分享图片"),systemImage:"photo") {render()}.disabled(rendering)
                if let image {Image(decorative: image, scale: 2).resizable().scaledToFit().frame(maxWidth:390).accessibilityLabel("实际生成的分享图片")}
                if let file {ShareLink("分享PNG图片",item:file)}
            }.padding(.vertical)
        }.nativeNavigationTitle("分享训练")
    }
    @MainActor private func render() {
        rendering = true;defer {rendering = false};file = nil;image = nil
        let renderer = ImageRenderer(content:card);renderer.scale = 2
        guard let rendered = renderer.cgImage,let data = NativeRender.png(rendered) else {store.error = "图片渲染失败，尚未生成可分享文件。";return}
        let url = URL.temporaryDirectory.appending(path: "openGym-workout-"+UUID().uuidString+".png")
        do {try data.write(to:url,options:.atomic);image = rendered;file = url}
        catch {store.error = NativeLocalization.string("error.shareImage \(NativeLocalization.error(error))")}
    }
}

struct WorkoutFinishExtras: View {
    @Environment(TrainingStore.self) private var store
    let workout: Workout
    @State private var entryIndex = 0
    @State private var routineID = ""
    @State private var saved = false
    @State private var confirmKeep = false
    private var routines:[[String:JSONValue]] {HomeSchedule.routines(store.backup)}
    private var nextDate:Date? {
        for offset in 1...7 {
            if let date = Calendar.current.date(byAdding:.day,value:offset,to:Date()),!HomeSchedule.effective(store.backup,date:date).isEmpty {return date}
        };return nil
    }
    var body: some View {
        Section("已保存训练总结") {
            LabeledContent("时长",value:durationText(workout))
            LabeledContent("完成组",value:String(workout.completedSetCount))
            LabeledContent("普通工作组容量",value:NativeLocalization.string("workout.volume \((ordinaryVolume(workout)).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(store.backup?.unit ?? "kg")"))
            Text("容量未做复杂组、自重及辅助器械折算；新PR/进阶建议未计算，不声称创纪录。").font(.caption).foregroundStyle(.secondary)
            NavigationLink("生成分享卡片") {WorkoutShareView(workout:workout)}
        }
        NativeLastAndNext(workout:workout)
        if !routines.isEmpty && !workout.entries.isEmpty {
            Section("将本次动作保留到例程") {
                Picker("动作",selection:$entryIndex) {ForEach(Array(workout.entries.enumerated()),id:\.offset) { index,entry in Text(ExerciseCatalogue.name(entry.id,backup:store.backup)).tag(index)}}
                Picker("例程",selection:$routineID) {
                    Text("请选择例程").tag("")
                    ForEach(Array(routines.enumerated()),id:\.offset) { _,routine in Text(routine["name"]?.string ?? NativeLocalization.lookup("例程")).tag(routine["id"]?.string ?? "")}
                }
                Button("保留到例程") {confirmKeep = true}.disabled(routineID.isEmpty || !workout.entries.indices.contains(entryIndex))
                if saved {Label("动作已加入例程",systemImage:"checkmark.circle.fill")}
                Text("保留动作目标/组配置，不复制本次完成状态；例程已有该动作时拒绝重复。").font(.caption).foregroundStyle(.secondary)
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
    }
}
