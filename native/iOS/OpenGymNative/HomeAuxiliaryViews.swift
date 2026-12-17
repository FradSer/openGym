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
                    Text("本周 \(tally.done) / \(tally.planned)；按已完成训练判断，不将进行中训练算作完成。本应用管理的轮次在完训后自动进入下一轮；教练写入的队列不会被改写。").font(.caption).foregroundStyle(.secondary)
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
