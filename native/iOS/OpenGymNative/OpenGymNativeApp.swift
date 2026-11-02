// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers
import OpenGymCore

@main
struct OpenGymNativeApp: App {
    @StateObject private var store = TrainingStore()
    var body: some Scene {
        WindowGroup { NativeRootView().environmentObject(store).environment(\.locale,NativeLocalization.locale(store.backup?.raw["lang"]?.string)) }
    }
}

/// UI state changes only after the repository has persisted the operation.
@MainActor
final class TrainingStore: ObservableObject {
    @Published private(set) var backup: OpenGymBackup?
    @Published var error: String?
    @Published var saveNotice:UUID?
    @Published private(set) var ready = false
    private(set) var repository: WorkoutRepository?

    init() { reload() }

    func reload() {
        do {
            let directory = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("OpenGymNative", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            repository = try WorkoutRepository(fileURL: directory.appendingPathComponent("training.json"))
            backup = repository?.state.backup
            ready = true
        } catch {
            ready = false
            self.error = "无法读取本地训练数据。原文件未被重置。\n\(error.localizedDescription)"
        }
    }

    @discardableResult
    func perform(_ operation: (WorkoutRepository) throws -> Void) -> Bool {
        guard let repository, ready else { return false }
        do {
            try operation(repository)
            backup = repository.state.backup
            saveNotice=UUID()
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    func exportData() throws -> Data {
        guard let repository else { throw CocoaError(.fileReadUnknown) }
        return try repository.exportBackup()
    }

    func remaining(at date: Date) -> Int { repository?.restRemaining(now: date) ?? 0 }
}

struct BackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct TrainingHome: View {
    @EnvironmentObject private var store: TrainingStore
    @State private var selectedTab = 0
    @State private var showSettings = false
    @State private var showStartWorkout = false
    @State private var showActiveWorkout = false
    @State private var plannedRoutineIDs: [String] = []
    private var colorScheme: ColorScheme? {
        switch store.backup?.raw["theme"]?.string { case "dark": return .dark; case "light": return .light; default: return nil }
    }
    private var accent: Color {
        switch store.backup?.raw["accent"]?.string {
        case "lime": return .green
        case "purple": return .purple
        case "orange": return .orange
        case "pink": return .pink
        case "red": return .red
        case "teal": return .teal
        default: return .blue
        }
    }
    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeDashboardView(showSettings: $showSettings, showStartWorkout: $showStartWorkout, showActiveWorkout: $showActiveWorkout)
            }
            .tabItem { Label("Home", systemImage: "house") }
            .tag(0)

            NavigationStack {
                PlansView()
            }
            .tabItem { Label("Plan", systemImage: "calendar") }
            .tag(1)

            Color.clear
                .tabItem { Label("Start", systemImage: "play.circle.fill") }
                .tag(2)

            NavigationStack {
                NativeStatsView(store: store)
            }
            .tabItem { Label("Stats", systemImage: "chart.bar") }
            .tag(3)

            NavigationStack {
                ExerciseLibraryView()
            }
            .tabItem { Label("Exercises", systemImage: "dumbbell") }
            .tag(4)
        }
        .onChange(of: selectedTab) { oldTab, newTab in
            if newTab == 2 {
                selectedTab = oldTab == 2 ? 0 : oldTab
                if store.backup?.active != nil {
                    showActiveWorkout = true
                } else {
                    let planned = HomeSchedule.effective(store.backup, date: Date())
                    if planned.isEmpty {
                        showStartWorkout = true
                    } else if store.backup?.raw["weighIn"]?.bool == false {
                        if store.perform({ try $0.startRoutines(ids: planned) }) { showActiveWorkout = true }
                    } else {
                        plannedRoutineIDs = planned
                    }
                }
            }
        }
        .overlay(alignment: .top) { NativeSaveToast() }
        .preferredColorScheme(colorScheme)
        .tint(accent)
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                NativeSettingsView(store: store)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showSettings = false }
                        }
                    }
            }
        }
        .sheet(isPresented: Binding(get: { !plannedRoutineIDs.isEmpty }, set: { if !$0 { plannedRoutineIDs = [] } }), onDismiss: {
            if store.backup?.active != nil { showActiveWorkout = true }
        }) {
            NativeSessionWeighIn { weight in
                guard !plannedRoutineIDs.isEmpty, store.perform({ try $0.startRoutines(ids: plannedRoutineIDs, bodyweight: weight) }) else { return false }
                plannedRoutineIDs = []
                return true
            }
        }
        .sheet(isPresented: $showStartWorkout, onDismiss: {
            if store.backup?.active != nil { showActiveWorkout = true }
        }) {
            NativeStartChooser()
        }
        .sheet(isPresented: $showActiveWorkout) {
            NavigationStack {
                ActiveWorkoutView()
            }
        }
        .alert("操作未完成", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("好", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "请重试") }
    }
}

struct StartWorkoutView: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var exerciseIDs = ""
    @State private var pickExercise = false
    @State private var weighing=false
    @State private var started = false
    private func start(_ weight:Double?)->Bool {
        guard store.perform({try $0.startWorkout(name:name.trimmingCharacters(in:.whitespacesAndNewlines),exerciseIDs:ids,bodyweight:weight)}) else { return false }
        started = true
        if !weighing { dismiss() }
        return true
    }

    private var ids: [String] {
        exerciseIDs.split(whereSeparator: { $0 == "\n" || $0 == "," })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    var body: some View {
        NavigationStack {
            Form {
                if let error = store.error {
                    Section("操作未完成") { Text(error).foregroundStyle(.red) }
                }
                Section("训练") { TextField("训练名称", text: $name) }
                Section {
                    TextField("动作 ID，每行一个", text: $exerciseIDs, axis: .vertical)
                        .lineLimit(3...8).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("动作") } footer: {
                    Text("从动作库选择，或输入原备份中的动作 ID。")
                }
                Section {
                    Button("从动作库添加", systemImage: "magnifyingglass") { pickExercise = true }
                    ForEach(Array(ids.enumerated()), id: \.offset) { _, id in Text(ExerciseCatalogue.name(id, backup: store.backup)) }
                    Text("每次操作保存成功后更新界面。可以关闭应用后继续。")
                }
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle("新训练").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $pickExercise) {
                WorkoutExercisePickerSheet { item in
                    if let id = item["id"]?.string { exerciseIDs += (exerciseIDs.isEmpty ? "" : "\n") + id }
                    pickExercise = false
                }
            }
            .sheet(isPresented:$weighing, onDismiss: { if started { dismiss() } }) { NativeSessionWeighIn(start:start) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始") {
                        if store.backup?.raw["weighIn"]?.bool == false {_ = start(nil)}else{weighing=true}
                    }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.backup?.active != nil)
                }
            }
        }
    }
}

struct ActiveWorkoutView: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmFinish = false
    @State private var confirmCancel = false
    @State private var showPicker = false
    @State private var editSession = false
    @State private var focus = false
    @State private var selectedEntry = 0
    @State private var completedWorkout: Workout?
    @State private var expandedCompleted:Set<Int>=[]
    @State private var priorIdleTimer:Bool?
    private func layout(_ workout: Workout) -> String { workout.raw["workoutView"]?.string ?? store.backup?.raw["workoutView"]?.string ?? "list" }

    private func move(_ direction:Int,workout:Workout) {
        var candidate=selectedEntry+direction
        while workout.entries.indices.contains(candidate) {
            if store.backup?.raw["skipCompleted"]?.bool != true || WorkoutNavigation.progress(workout.entries[candidate]) != "done" {selectedEntry=candidate;return}
            candidate += direction
        }
    }
    var body: some View {
        Group {
            if let workout = store.backup?.active {
                ScrollViewReader { proxy in
                List {
                    NativeSeasonDecoration(backup:store.backup,workout:true)
                    SetTimerSection()
                    if store.backup?.raw["wc"]?.object?["exerciseChips"]?.bool == true {
                        NativeWorkoutChips(workout:workout,selected:selectedEntry){index in selectedEntry=index;withAnimation{proxy.scrollTo("entry-\(index)",anchor:.top)}}
                    }
                    if store.backup?.raw["wc"]?.object?["muscleMap"]?.bool == true {WorkoutMuscleOverview(workout:workout)}
                    Section {
                        NativeRestControls()
                        NavigationLink("训练即时设置"){NativeWorkoutPreferences()}
                        Picker("训练布局", selection: Binding(get: { workout.raw["workoutView"]?.string ?? store.backup?.raw["workoutView"]?.string ?? "list" }, set: { layout in _ = store.perform { try $0.setWorkoutLayout(layout) } })) {
                            Text("卡片").tag("cards"); Text("列表").tag("list"); Text("紧凑").tag("compact")
                        }
                        Toggle("专注单个动作", isOn: $focus)
                        if (focus || layout(workout) == "cards") && !workout.entries.isEmpty {
                            Picker("当前动作", selection: $selectedEntry) {
                                ForEach(Array(workout.entries.enumerated()), id: \.offset) { index, entry in
                                    Text(ExerciseCatalogue.name(entry.id, backup: store.backup)).tag(index)
                                }
                            }
                        }
                    } footer: { Text("计时使用保存的截止时间；未实现后台提醒、Live Activity 和自动超级组推进。") }
                    if !workout.entries.isEmpty {
                        Section {
                            HStack {
                                Button("上个动作"){move(-1,workout:workout);withAnimation{proxy.scrollTo("entry-\(selectedEntry)",anchor:.top)}}.disabled(selectedEntry==0)
                                Spacer()
                                Text("\(selectedEntry+1) / \(workout.entries.count)").monospacedDigit()
                                Spacer()
                                Button("下个动作"){move(1,workout:workout);withAnimation{proxy.scrollTo("entry-\(selectedEntry)",anchor:.top)}}.disabled(selectedEntry>=workout.entries.count-1)
                            }.buttonStyle(.borderless)
                            if focus || layout(workout) == "cards" {Text("左右滑动可切换动作；不会自动完成组或推进超级组。").font(.caption)}
                        }
                    }
                    ForEach(Array(workout.entries.enumerated()), id: \.offset) { entryIndex, entry in
                        if (!focus && layout(workout) != "cards") || selectedEntry == entryIndex {
                            Section {
                                if layout(workout) != "compact", let note = entry.raw["note"]?.string, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                                if let group = entry.raw["sg"]?.string, !group.isEmpty { Label("超级组："+group,systemImage:"link").font(.caption) }
                                let collapsed=store.backup?.raw["collapseCompleted"]?.bool == true && WorkoutNavigation.progress(entry)=="done" && !expandedCompleted.contains(entryIndex)
                                if WorkoutNavigation.progress(entry)=="done",store.backup?.raw["collapseCompleted"]?.bool == true {
                                    Button(collapsed ? "已完成 · 展开组":"折叠已完成组"){if collapsed{expandedCompleted.insert(entryIndex)}else{expandedCompleted.remove(entryIndex)}}
                                }
                                if !collapsed {
                                ForEach(Array(entry.sets.enumerated()), id: \.offset) { setIndex, set in
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            NavigationLink {
                                                SetEditorView(entryIndex: entryIndex, setIndex: setIndex, initial: set.raw, target: entry.raw["target"]?.object ?? [:])
                                            } label: {
                                                VStack(alignment: .leading) {
                                                    Text("第 \(setIndex + 1) 组")
                                                    SetSummary(set: set, unit: store.backup?.unit ?? "kg", target: entry.raw["target"]?.object ?? [:])
                                                }
                                            }
                                            if !set.done {
                                                Button(set.raw["sides"] == nil ? "完成" : "双侧完成") {
                                                    store.perform { try $0.completeActiveSet(entryIndex: entryIndex, setIndex: setIndex) }
                                                }.buttonStyle(.borderless).frame(minHeight: 44)
                                            } else {
                                                Button("撤销完成"){_ = store.perform{try $0.uncompleteActiveSet(entryIndex:entryIndex,setIndex:setIndex)}}.buttonStyle(.borderless)
                                            }
                                            if !set.done, ["time","cardio"].contains(SetSemantics.mode(set.raw,target:entry.raw["target"]?.object ?? [:])) {
                                                Button("开始计时"){_ = store.perform{try $0.beginSetTimer(entryIndex:entryIndex,setIndex:setIndex)}}.buttonStyle(.borderless)
                                            }
                                        }
                                    }
                                }
                                }
                                NavigationLink("添加组") { SetEditorView(entryIndex: entryIndex, setIndex: nil, initial: ["mode": .string(SetSemantics.mode([:], target: entry.raw["target"]?.object ?? [:])), "w": .number(0), "r": .number(8)]) }
                                NavigationLink("动作备注与排序") { ActiveEntryEditor(entryIndex: entryIndex) }
                            } header: { Text(ExerciseCatalogue.name(entry.id, backup: store.backup)) }
                            .id("entry-\(entryIndex)")
                        }
                    }
                    AddRoutineSection()
                    Section {
                        Button("添加动作", systemImage: "plus") { showPicker = true }
                        Button("训练名称与备注") { editSession = true }
                        Button("结束并保存训练") { confirmFinish = true }
                        Button("放弃这次训练", role: .destructive) { confirmCancel = true }
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance:50).onEnded {gesture in
                    guard focus || layout(workout) == "cards",abs(gesture.translation.width)>abs(gesture.translation.height)*1.5 else{return}
                    move(gesture.translation.width<0 ? 1:-1,workout:workout)
                })
                }.navigationTitle(workout.name).navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("当前没有进行中的训练", systemImage: "checkmark.circle")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {if priorIdleTimer==nil {priorIdleTimer=UIApplication.shared.isIdleTimerDisabled};if store.backup?.raw["keepAwake"]?.bool != false {UIApplication.shared.isIdleTimerDisabled=true}}
        .onDisappear {if let priorIdleTimer {UIApplication.shared.isIdleTimerDisabled=priorIdleTimer};priorIdleTimer=nil}
        .onChange(of:store.backup?.raw["keepAwake"]?.bool){_,enabled in if let original=priorIdleTimer{UIApplication.shared.isIdleTimerDisabled=enabled != false ? true : original}}
        .onChange(of: store.backup?.active?.entries.count) { _, count in selectedEntry = min(selectedEntry,max(0,(count ?? 0)-1)) }
        .sheet(isPresented: $showPicker) { WorkoutExercisePickerSheet { item in
            if let id = item["id"]?.string, store.perform({ try $0.addActiveEntry(exerciseID: id) }) { showPicker = false }
        } }
        .sheet(isPresented: $editSession) { ActiveSessionEditor() }
        .sheet(item: $completedWorkout, onDismiss: { dismiss() }) { workout in
            NavigationStack {
                WorkoutCompletionView(workout: workout)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { completedWorkout = nil } } }
            }
        }
        .confirmationDialog("结束这次训练？", isPresented: $confirmFinish, titleVisibility: .visible) {
            Button("结束并保存") {
                let id = store.backup?.active?.id
                if store.perform({ try $0.finishRecordedWorkout() }) {
                    completedWorkout = store.backup?.workouts.first { $0.id == id }
                    if completedWorkout == nil { dismiss() }
                }
            }
            Button("继续训练", role: .cancel) { }
        } message: { Text("仅有已完成组的动作会存入历史。不会运行自动进阶或更新计划。") }
        .confirmationDialog("放弃这次训练？", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("放弃训练", role: .destructive) { if store.perform({ try $0.cancelWorkout() }) { dismiss() } }
            Button("继续训练", role: .cancel) { }
        } message: { Text("只移除当前训练，历史不变。需要保留时请取消并进入设置 → 数据与备份，先导出完整 JSON。") }
    }
}

struct SetSummary: View {
    let set: WorkoutSet
    let unit: String
    var target: [String: JSONValue] = [:]
    var body: some View { AdvancedSetSummary(raw: set.raw, unit: unit, target: target) }

}

struct WorkoutReadView: View {
    @EnvironmentObject private var store: TrainingStore
    let workout: Workout
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var editHistory = false
    @State private var continueRepeated = false
    @State private var weighing=false
    private func repeatNow(_ weight:Double?)->Bool {if store.perform({try $0.repeatWorkout(id:workout.id,bodyweight:weight)}){continueRepeated=true;return true};return false}
    private var current: Workout { store.backup?.workouts.first { $0.id == workout.id } ?? workout }
    var body: some View {
        List {
            Section {
                NavigationLink("分享训练卡片"){WorkoutShareView(workout:current)}
                NavigationLink("本次训练照片与视频"){NativeWorkoutMediaView(workoutID:current.id)}
                Button("编辑这次记录") { editHistory = true }
                Button("重复这次训练") {if store.backup?.raw["weighIn"]?.bool == false{_ = repeatNow(nil)}else{weighing=true}}
                    .disabled(store.backup?.active != nil)
                Button("删除历史记录", role: .destructive) { confirmDelete = true }
            }
            Section {
                LabeledContent("日期", value: current.date)
                LabeledContent("完成组数", value: "\(current.completedSetCount)")
                if let start = current.start, let end = current.end, end >= start {
                    LabeledContent("时长", value: "\(Int((end - start) / 60000)) 分钟")
                }
                if let note = current.raw["note"]?.string, !note.isEmpty { Text(note) }
            }
            WorkoutMuscleOverview(workout:current)
            ForEach(Array(current.entries.enumerated()), id: \.offset) { _, entry in
                Section(ExerciseCatalogue.name(entry.id, backup: store.backup)) {
                    if workout.raw["workoutView"]?.string != "compact", let note = entry.raw["note"]?.string, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                                if let group = entry.raw["sg"]?.string, !group.isEmpty { Label("超级组："+group,systemImage:"link").font(.caption) }
                    ForEach(Array(entry.sets.enumerated()), id: \.offset) { index, set in
                        HStack {
                            Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                            SetSummary(set: set, unit: store.backup?.unit ?? "kg", target: entry.raw["target"]?.object ?? [:])
                            Spacer()
                            if set.done { Image(systemName: "checkmark").accessibilityLabel("已完成") }
                        }
                    }
                }
            }
        }
        .navigationTitle(current.name).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editHistory) { HistorySessionEditor(workout: current) }
        .sheet(isPresented:$weighing){NativeSessionWeighIn(start:repeatNow)}
        .navigationDestination(isPresented: $continueRepeated) { ActiveWorkoutView() }
        .confirmationDialog("删除历史记录？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { if store.perform({ try $0.deleteWorkout(id: workout.id) }) { dismiss() } }
        }
    }
}
