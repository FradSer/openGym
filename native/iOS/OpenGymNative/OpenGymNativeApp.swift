// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Observation
import UniformTypeIdentifiers
import OpenGymCore

@main
struct OpenGymNativeApp: App {
    @State private var store = TrainingStore()
    var body: some Scene {
        WindowGroup {
            NativeRootView()
                .environment(store)
                .environment(\.locale,NativeLocalization.locale(store.backup?.raw["lang"]?.string))
                .duoCoverAccessory()
        }
    }
}

/// UI state changes only after the repository has persisted the operation.
@MainActor
@Observable
final class TrainingStore {
    private(set) var backup: OpenGymBackup?
    var error: String?
    var saveNotice:UUID?
    private(set) var ready = false
    @ObservationIgnored private(set) var repository: WorkoutRepository?

    init() { reload() }

    func reload() {
        NativeLocalization.configure(language: backup?.raw["lang"]?.string)
        do {
            let directory = URL.applicationSupportDirectory
                .appending(path: "OpenGymNative", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            repository = try WorkoutRepository(fileURL: directory.appending(path: "training.json"))
            backup = repository?.state.backup
            NativeLocalization.configure(language: backup?.raw["lang"]?.string)
            ready = true
        } catch {
            ready = false
            self.error = NativeLocalization.string("无法读取本地训练数据。原文件未被重置。\n\(NativeLocalization.error(error))")
        }
    }

    @discardableResult
    func perform(_ operation: (WorkoutRepository) throws -> Void) -> Bool {
        guard let repository, ready else { return false }
        do {
            try operation(repository)
            backup = repository.state.backup
            NativeLocalization.configure(language: backup?.raw["lang"]?.string)
            saveNotice=UUID()
            return true
        } catch {
            self.error = NativeLocalization.error(error)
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
    private enum Destination: Hashable { case today, plans, progress, exercises, settings }
    @Environment(TrainingStore.self) private var store
    @State private var selectedTab = Destination.today
    @State private var showSettings = false
    @State private var showStartWorkout = false
    @State private var showActiveWorkout = false
    /// Width of the active fold/camera reserved region. The system supplies the
    /// fold geometry; only a standard `safeAreaPadding` is applied. No pose or
    /// device-model branch exists, so folding keeps every tab and navigation
    /// stack because `selectedTab` lives outside any conditional.
    @State private var reservedRegionWidth: CGFloat = 0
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
    @ViewBuilder private var compactLayout: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeDashboardView(showSettings: $showSettings, showStartWorkout: $showStartWorkout, showActiveWorkout: $showActiveWorkout)
            }
            .tabItem { Label("app.tab.today", systemImage: "house.fill") }
            .tag(Destination.today)

            NavigationStack {
                PlansView()
            }
            .tabItem { Label("app.tab.plans", systemImage: "calendar") }
            .tag(Destination.plans)

            NavigationStack {
                NativeProgressHub(store: store)
            }
            .tabItem { Label("app.tab.progress", systemImage: "chart.xyaxis.line") }
            .tag(Destination.progress)

            NavigationStack {
                ExerciseLibraryView()
            }
            .tabItem { Label("app.tab.exercises", systemImage: "dumbbell.fill") }
            .tag(Destination.exercises)

            NavigationStack {
                NativeSettingsView(store: store)
            }
            .tabItem { Label("app.tab.settings", systemImage: "gearshape.fill") }
            .tag(Destination.settings)
        }
    }

    /// A single system `TabView` in every pose, matching the zero-Duo-code
    /// `DuoReference` app. The system docks the tab bar on the vertical edge,
    /// insets content from the hinge, and keeps navigation state across folding.
    /// There is no pose branch, custom sidebar or split arrangement here.
    var body: some View {
        compactLayout
        .duoSystemTabBar()
        .duoReservedRegions(reservedRegionWidth)
        .duoRegionReader(width: $reservedRegionWidth)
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
        } message: { Text(store.error.map { NativeLocalization.lookup($0) } ?? NativeLocalization.string("请重试")) }
    }
}

struct StartWorkoutView: View {
    @Environment(TrainingStore.self) private var store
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
                    Section("操作未完成") { Text(NativeLocalization.lookup(error)).foregroundStyle(.red) }
                }
                Section("训练") { TextField("训练名称", text: $name) }
                Section("动作") {
                    ForEach(Array(ids.enumerated()), id: \.offset) { _, id in Text(ExerciseCatalogue.name(id, backup: store.backup)) }
                    Button("从动作库添加", systemImage: "magnifyingglass") { pickExercise = true }
                    DisclosureGroup("workout.enterExerciseIDs") {
                        TextField("动作 ID，每行一个", text: $exerciseIDs, axis: .vertical)
                            .lineLimit(3...8).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Text("从动作库选择，或输入原备份中的动作 ID。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .nativeNavigationTitle("新训练").navigationBarTitleDisplayMode(.inline)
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
    @Environment(TrainingStore.self) private var store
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
    /// The marker the flow moves on its own (`active.cur`), clamped to the entries.
    private func marker(_ workout: Workout) -> Int {
        guard let raw = workout.raw["cur"]?.number, raw.isFinite else { return 0 }
        return min(max(Int(raw.rounded()), 0), max(0, workout.entries.count - 1))
    }
    /// Cards and Focus move on by themselves when a rest ends; list and compact show every exercise.
    private func advanceAfterRest(_ workout: Workout) {
        guard focus || layout(workout) == "cards" else { return }
        _ = store.perform { try $0.advanceAfterRest() }
    }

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
                    Section {
                        HStack(spacing: 16) {
                            NativeHealthHero(systemName: "figure.strengthtraining.traditional", size: 56)
                            NativeHealthMetric(title: "完成组数", value: workout.completedSetCount.formatted(), systemName: "checkmark.circle.fill")
                        }
                        .padding(.vertical, 4)
                        .listRowBackground(NativeHealthCardBackground(tone: .training))
                        .listRowSeparator(.hidden)
                    }
                    SetTimerSection()
                    if store.backup?.raw["wc"]?.object?["exerciseChips"]?.bool == true {
                        NativeWorkoutChips(workout:workout,selected:selectedEntry){index in selectedEntry=index;withAnimation{proxy.scrollTo("entry-\(index)",anchor:.top)}}
                    }
                    if store.backup?.raw["wc"]?.object?["muscleMap"]?.bool == true {WorkoutMuscleOverview(workout:workout)}
                    if store.remaining(at: .now) > 0 {
                        Section { NativeRestControls().accessibilityIdentifier("workout.rest") } header: {
                            NativeHealthSectionLabel(title: "workout.rest", systemName: "timer", tone: .strength)
                        }
                    }
                    if workout.entries.count > 1 {
                        Section {
                            NativeActionRow {
                                Button {move(-1,workout:workout);withAnimation{proxy.scrollTo("entry-\(selectedEntry)",anchor:.top)}} label: {Text("上个动作").nativeActionTarget()}.disabled(selectedEntry==0)
                                Text("\(selectedEntry+1) / \(workout.entries.count)").monospacedDigit().accessibilityIdentifier("workout.marker")
                                Button {move(1,workout:workout);withAnimation{proxy.scrollTo("entry-\(selectedEntry)",anchor:.top)}} label: {Text("下个动作").nativeActionTarget()}.disabled(selectedEntry>=workout.entries.count-1)
                            }.buttonStyle(.borderless)
                            if focus || layout(workout) == "cards" {Text("左右滑动可切换动作；勾组后自动轮到超级组搭档，休息结束自动进入下一个动作。").font(.caption)}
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
                                    ActiveWorkoutSetRow(entryIndex: entryIndex, setIndex: setIndex, set: set,
                                                        target: entry.raw["target"]?.object ?? [:])
                                }
                                }
                                NavigationLink("添加组") { SetEditorView(entryIndex: entryIndex, setIndex: nil, initial: ["mode": .string(SetSemantics.mode([:], target: entry.raw["target"]?.object ?? [:])), "w": .number(0), "r": .number(8)]) }
                                    .accessibilityIdentifier("workout.entry.\(entryIndex).addSet")
                                NavigationLink("动作备注与排序") { ActiveEntryEditor(entryIndex: entryIndex) }
                                    .accessibilityIdentifier("workout.entry.\(entryIndex).edit")
                            } header: {
                                HStack(spacing: 8) {
                                    NativeHealthIcon(systemName: "dumbbell.fill", tone: .strength, size: 26)
                                    Text(ExerciseCatalogue.name(entry.id, backup: store.backup))
                                        .font(.headline).foregroundStyle(.primary)
                                }.textCase(nil)
                            }
                            .id("entry-\(entryIndex)")
                        }
                    }
                    AddRoutineSection()
                    Section {
                        DisclosureGroup("workout.displayOptions") {
                            NavigationLink("训练即时设置"){NativeWorkoutPreferences()}
                            Picker("训练布局", selection: Binding(get: { workout.raw["workoutView"]?.string ?? store.backup?.raw["workoutView"]?.string ?? "list" }, set: { layout in _ = store.perform { try $0.setWorkoutLayout(layout) } })) {
                                Text("卡片").tag("cards"); Text("列表").tag("list"); Text("紧凑").tag("compact")
                            }
                            // The switch is what VoiceOver and Switch Control use; the label beside
                            // it is its visible twin, so a tap on the words toggles too.
                            HStack {
                                Button { focus.toggle() } label: {
                                    Text("专注单个动作").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityHidden(true)
                                Toggle("专注单个动作", isOn: $focus).labelsHidden().accessibilityLabel("专注单个动作")
                            }
                            if (focus || layout(workout) == "cards") && !workout.entries.isEmpty {
                                Picker("workout.currentExercise", selection: $selectedEntry) {
                                    ForEach(Array(workout.entries.enumerated()), id: \.offset) { index, entry in Text(ExerciseCatalogue.name(entry.id, backup: store.backup)).tag(index) }
                                }
                            }
                            NativeRestControls()
                            Text("计时使用保存的截止时间；未实现后台提醒和 Live Activity。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        Button("添加动作", systemImage: "plus") { showPicker = true }
                        Button("训练名称与备注") { editSession = true }
                        Button { confirmFinish = true } label: {
                            Text("结束并保存训练").frame(maxWidth:.infinity,minHeight:44)
                        }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("workout.finish")
                        Button("放弃这次训练", role: .destructive) { confirmCancel = true }
                    }
                }
                .simultaneousGesture(DragGesture(minimumDistance:50).onEnded {gesture in
                    guard focus || layout(workout) == "cards",abs(gesture.translation.width)>abs(gesture.translation.height)*1.5 else{return}
                    move(gesture.translation.width<0 ? 1:-1,workout:workout)
                })
                .onChange(of: workout.raw["cur"]?.number) { _, _ in
                    guard let live = store.backup?.active else { return }
                    let target = marker(live)
                    guard target != selectedEntry else { return }
                    withAnimation { selectedEntry = target }
                    proxy.scrollTo("entry-\(target)", anchor: .top)
                }
                .background { RestEndObserver { advanceAfterRest(workout) } }
                }.navigationTitle(workout.name).navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("当前没有进行中的训练", systemImage: "checkmark.circle")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .onAppear {if priorIdleTimer==nil {priorIdleTimer=UIApplication.shared.isIdleTimerDisabled};if store.backup?.raw["keepAwake"]?.bool != false {UIApplication.shared.isIdleTimerDisabled=true};if let workout=store.backup?.active {selectedEntry=marker(workout)}}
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
                    .toolbar { ToolbarItem(placement: .confirmationAction) {
                        Button("app.action.done") { completedWorkout = nil }
                            .accessibilityIdentifier("workout.summary.done")
                    } }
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

/// Fires once when a running rest reaches zero, the moment Cards and Focus move on by themselves.
private struct RestEndObserver: View {
    @Environment(TrainingStore.self) private var store
    let onEnded: () -> Void
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Color.clear.onChange(of: store.remaining(at: context.date)) { old, new in
                if old > 0 && new == 0 { onEnded() }
            }
        }
    }
}

/// The editor remains the same navigation destination when large text moves actions below it.
private struct ActiveWorkoutSetRow: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entryIndex: Int
    let setIndex: Int
    let set: WorkoutSet
    let target: [String: JSONValue]

    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
    }
    /// A timed per-side hold is two rows, left then right, that read as one set.
    private var sideTag: String? {
        switch set.raw["side"]?.string {
        case "L": return NativeLocalization.lookup("set.side.left")
        case "R": return NativeLocalization.lookup("set.side.right")
        default: return nil
        }
    }

    var body: some View {
        layout {
            NavigationLink {
                SetEditorView(entryIndex: entryIndex, setIndex: setIndex, initial: set.raw, target: target)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: set.done ? "checkmark.circle.fill" : set.hasCompletedWork ? "circle.lefthalf.filled" : "circle")
                        .foregroundStyle(set.done ? Color.green : Color.secondary)
                        .font(.title3).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("第 \(setIndex + 1) 组" + (sideTag.map { " · \($0)" } ?? "")).font(.headline)
                        SetSummary(set: set, unit: store.backup?.unit ?? "kg", target: target)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            if let sides = set.raw["sides"]?.object {
                // A per-side set is ticked one side at a time; it counts done once both sides are.
                ForEach(["L", "R"], id: \.self) { side in
                    let done = sides[side]?.object?["done"]?.bool == true
                    let sideName = NativeLocalization.lookup(side == "L" ? "set.side.left" : "set.side.right")
                    Button {
                        _ = store.perform { repo in
                            if done { try repo.uncompleteActiveSetSide(entryIndex: entryIndex, setIndex: setIndex, side: side) }
                            else { try repo.completeActiveSetSide(entryIndex: entryIndex, setIndex: setIndex, side: side) }
                        }
                    } label: {
                        Label(sideName, systemImage: done ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(done ? Color.green : Color.accentColor)
                            .nativeActionTarget()
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(NativeLocalization.lookup(done ? "workout.set.undo" : "workout.set.complete")) \(sideName)")
                    .accessibilityIdentifier("workout.set.\(done ? "undo" : "complete").\(entryIndex).\(setIndex).\(side)")
                }
            } else if !set.done {
                Button {
                    _ = store.perform { try $0.completeActiveSet(entryIndex: entryIndex, setIndex: setIndex) }
                } label: {Text("workout.set.complete").nativeActionTarget()}
                    .buttonStyle(.borderless).accessibilityIdentifier("workout.set.complete.\(entryIndex).\(setIndex)")
            } else {
                Button {
                    _ = store.perform { try $0.uncompleteActiveSet(entryIndex: entryIndex, setIndex: setIndex) }
                } label: {Text("workout.set.undo").nativeActionTarget()}
                    .buttonStyle(.borderless).accessibilityIdentifier("workout.set.undo.\(entryIndex).\(setIndex)")
            }
            if !set.done, ["time", "cardio"].contains(SetSemantics.mode(set.raw, target: target)) {
                Button {
                    _ = store.perform { try $0.beginSetTimer(entryIndex: entryIndex, setIndex: setIndex) }
                } label: {Text("开始计时").nativeActionTarget()}.buttonStyle(.borderless)
            }
        }
    }
}

struct SetSummary: View {
    let set: WorkoutSet
    let unit: String
    var target: [String: JSONValue] = [:]
    var body: some View { AdvancedSetSummary(raw: set.raw, unit: unit, target: target) }

}

struct WorkoutReadView: View {
    @Environment(TrainingStore.self) private var store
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
                VStack(alignment: .leading, spacing: 16) {
                    NativeHealthHero(systemName: "figure.strengthtraining.traditional", size: 88)
                        .frame(maxWidth: .infinity)
                    Text(current.name).font(.title2.bold())
                    NativeHealthMetric(title: "完成组数", value: current.completedSetCount.formatted(),
                                       systemName: "checkmark.circle.fill")
                }
                .padding(.vertical, 8)
                .listRowBackground(NativeHealthCardBackground(tone: .training))
                .listRowSeparator(.hidden)
                LabeledContent("日期", value: current.date)
                if let start = current.start, let end = current.end, end >= start {
                    LabeledContent("时长", value: NativeLocalization.string("\(String(Int((end - start) / 60000))) 分钟"))
                }
                if let note = current.raw["note"]?.string, !note.isEmpty { Text(note) }
            }
            WorkoutMuscleOverview(workout:current)
            ForEach(Array(current.entries.enumerated()), id: \.offset) { _, entry in
                Section {
                    if workout.raw["workoutView"]?.string != "compact", let note = entry.raw["note"]?.string, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                                if let group = entry.raw["sg"]?.string, !group.isEmpty { Label("超级组："+group,systemImage:"link").font(.caption) }
                    ForEach(Array(entry.sets.enumerated()), id: \.offset) { index, set in
                        HStack {
                            Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                            SetSummary(set: set, unit: store.backup?.unit ?? "kg", target: entry.raw["target"]?.object ?? [:])
                            Spacer()
                            if set.done { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("已完成") }
                        }
                    }
                } header: {
                    HStack(spacing: 8) {
                        NativeHealthIcon(systemName: "dumbbell.fill", tone: .strength, size: 26)
                        Text(ExerciseCatalogue.name(entry.id, backup: store.backup))
                            .font(.headline).foregroundStyle(.primary)
                    }.textCase(nil)
                }
            }
            Section {
                NavigationLink { WorkoutShareView(workout: current) } label: {
                    Label("分享训练卡片", systemImage: "square.and.arrow.up")
                }
                NavigationLink { NativeWorkoutMediaView(workoutID: current.id) } label: {
                    Label("本次训练照片与视频", systemImage: "photo.on.rectangle")
                }
                Button("编辑这次记录", systemImage: "square.and.pencil") { editHistory = true }
                Button("重复这次训练", systemImage: "arrow.clockwise") {
                    if store.backup?.raw["weighIn"]?.bool == false { _ = repeatNow(nil) } else { weighing = true }
                }.disabled(store.backup?.active != nil)
                Button("删除历史记录", role: .destructive) { confirmDelete = true }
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
