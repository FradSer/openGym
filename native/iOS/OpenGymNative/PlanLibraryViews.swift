// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers
import OpenGymCore

private func plObjects(_ value: JSONValue?) -> [[String: JSONValue]] { (value?.array ?? []).compactMap { $0.object } }
private func plID(_ value: [String: JSONValue]) -> String { value["id"]?.string ?? "" }
private func plName(_ value: [String: JSONValue]) -> String { value["name"]?.string ?? value["n"]?.string ?? plID(value) }
private func plRoutineSymbol(_ value: [String: JSONValue]) -> String {
    switch value["emoji"]?.string {
    case "figureRun": "figure.run"
    case "dumbbell": "dumbbell.fill"
    case "heart": "heart.fill"
    case "star": "star.fill"
    default: "figure.strengthtraining.traditional"
    }
}
private func plExerciseSymbol(_ value: [String: JSONValue]) -> String {
    switch value["eq"]?.string {
    case "body weight": "figure.strengthtraining.functional"
    case "dumbbell", "kettlebell": "dumbbell.fill"
    case "stationary bike", "bicycle": "figure.indoor.cycle"
    case "elliptical machine": "figure.elliptical"
    default: "figure.strengthtraining.traditional"
    }
}

struct NativePlanView: View {
    let store: TrainingStore
    var body: some View { PlansView().environment(store) }
}
struct NativeLibraryView: View {
    let store: TrainingStore
    var body: some View { ExerciseLibraryView().environment(store) }
}

struct PlansView: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var page = "routines"
    @State private var newName = ""
    @State private var newRoutine = false
    @State private var deleting: String?
    @State private var importing = false
    @State private var exporting = false
    @State private var exportFile: BackupFile?
    @State private var pendingBundle: NativePlanBundle?
    private var routines: [[String: JSONValue]] { plObjects(store.backup?.raw["routines"]) }

    var body: some View {
        List {
            Picker("计划视图", selection: $page) { Text("例程").tag("routines"); Text("日程").tag("schedule") }.pickerStyle(.segmented)
            if page == "routines" {
                Section {
                    VStack(alignment: .leading, spacing: 16) {
                        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(alignment: .center, spacing: 20))
                        layout {
                            NativeHealthHero(systemName: "calendar", tone: .plans, size: 80)
                            NativeHealthMetric(title: "plan.section.routines", value: String(routines.count), systemName: "list.bullet.rectangle", tone: .plans)
                        }
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(NativeHealthCardBackground(tone: .plans))
                    Button("新建例程", systemImage: "plus") { newRoutine = true }
                        .frame(minHeight: 44)
                }
                Section("plan.section.routines") {
                    ForEach(Array(routines.enumerated()), id: \.offset) { _, routine in
                        NavigationLink { RoutineDetailView(routineID: plID(routine)) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                NativeHealthIcon(systemName: plRoutineSymbol(routine), tone: .plans)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(plName(routine)).font(.headline).fixedSize(horizontal: false, vertical: true)
                                    Text("\(plObjects(routine["ex"]).count) 个动作").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }.swipeActions {
                            Button("删除", role: .destructive) { deleting = plID(routine) }
                            Button("复制") {
                                var copy = routine; copy["id"] = .string(UUID().uuidString); copy["name"] = .string(NativeLocalization.string("plan.copyName \(plName(routine))"))
                                _ = store.perform { try $0.upsert(collection: "routines", item: copy) }
                            }.tint(.blue)
                        }
                    }.onMove { from, to in
                        var moved = routines; moved.move(fromOffsets: from, toOffset: to)
                        _ = store.perform { try $0.setValue(key: "routines", value: .array(moved.map(JSONValue.object))) }
                    }
                }
                if routines.isEmpty {
                    Text("plan.routines.empty").foregroundStyle(.secondary)
                }
            } else {
                WeeklyPlanSection()
                RotationEditorSection()
                DateAssignmentSection()
            }
            Section {
                DisclosureGroup {
                    ForEach(["ppl", "upper-lower", "full-body", "5x5"], id: \.self) { key in
                        Button(LocalizedStringKey(NativePlanTransfer.starterNames[key] ?? key)) {
                            do { pendingBundle = try NativePlanTransfer.starter(key, unit: store.backup?.unit ?? "kg") }
                            catch { store.error = NativeLocalization.error(error) }
                        }
                    }
                } label: { NativeHealthSectionLabel(title: "plan.templates.title", systemName: "square.stack.3d.up", tone: .plans) }
            }
            Section {
                DisclosureGroup {
                    NavigationLink("预览、分享与打印计划") { NativePlanPrintPreview(routineID: nil) }
                    Button("导入 openGym 计划 JSON", systemImage: "square.and.arrow.down") { importing = true }
                    Button("导出 openGym 计划 JSON", systemImage: "square.and.arrow.up") {
                        do {
                            guard let backup = store.backup else { return }
                            exportFile = BackupFile(data: try NativePlanTransfer.export(backup))
                            exporting = true
                        } catch { store.error = NativeLocalization.error(error) }
                    }.disabled(routines.isEmpty)
                    Text("读取原 openGym plan v1 格式。先预览选择，再追加例程；周计划可选替换。训练历史/体重/账号不会随计划导出。").font(.caption).foregroundStyle(.secondary)
                } label: { NativeHealthSectionLabel(title: "plan.files.title", systemName: "doc.on.doc", tone: .plans) }
            }
        }.listStyle(.insetGrouped)
        .nativeNavigationTitle("计划")
        .toolbar { EditButton() }
        .sheet(isPresented: $newRoutine, onDismiss: { newName = "" }) {
            NavigationStack {
                Form {
                    Section {
                        TextField("例程名称", text: $newName, axis: .vertical)
                            .lineLimit(1...3)
                            .accessibilityIdentifier("plan.new.name")
                    }
                }
                .nativeNavigationTitle("新建例程")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消", role: .cancel) { newName = ""; newRoutine = false }
                            .accessibilityIdentifier("plan.new.cancel")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("创建") {
                            let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmed.isEmpty else { return }
                            if store.perform({ try $0.upsert(collection: "routines", item: ["id": .string(UUID().uuidString), "name": .string(trimmed), "emoji": .string("figureStrength"), "ex": .array([])]) }) {
                                newName = ""; newRoutine = false
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("plan.new.create")
                    }
                }
            }
        }
        .confirmationDialog("删除例程？日程中的引用也会清理。", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) { if let id = deleting { _ = store.perform { try $0.remove(collection: "routines", id: id) }; deleting = nil } }
        }
        .fileExporter(isPresented: $exporting, document: exportFile, contentType: .json, defaultFilename: "openGym-routines") { result in if case .failure(let error) = result { store.error = NativeLocalization.error(error) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get(); let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url); guard data.count <= 10 * 1024 * 1024 else { throw GymError.invalidInput("文件超过 10 MiB") }
                pendingBundle = try NativePlanTransfer.parse(data, destinationUnit: store.backup?.unit ?? "kg")
            } catch { store.error = NativeLocalization.error(error) }
        }
        .sheet(item: $pendingBundle) { bundle in NavigationStack { PlanImportPreview(bundle: bundle) }.environment(store) }
    }
}

private struct PlanImportPreview: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let initialBundle: NativePlanBundle
    @State private var fittedBundle: NativePlanBundle?
    @State private var equipmentProfileID = ""
    private var bundle: NativePlanBundle { fittedBundle ?? initialBundle }
    init(bundle: NativePlanBundle) { initialBundle = bundle }
    @State private var selected = Set<String>()
    @State private var schedule = false
    @State private var confirm = false
    var body: some View {
        List {
            Section {
                Text(bundle.name).font(.headline)
                Text("计划单位：\(bundle.sourceUnit ?? NativeLocalization.lookup("未声明")) → \(bundle.destinationUnit)")
                ForEach(bundle.warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
            }
            if initialBundle.starterKey != nil {
                Section("按器械适配") {
                    Picker("器械配置", selection: $equipmentProfileID) {
                        Text("按原模板").tag("")
                        ForEach(Array(plObjects(store.backup?.raw["equipProfiles"]).enumerated()), id: \.offset) { _, profile in
                            Text(plName(profile)).tag(plID(profile))
                        }
                    }
                    Text("切换配置会重新计算模板并重置例程选择；替换与移除数量会显示在上方。").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("选择要添加的例程") {
                ForEach(Array(bundle.routines.enumerated()), id: \.offset) { _, routine in
                    let rid = plID(routine)
                    Toggle(isOn: Binding(get: { selected.contains(rid) }, set: { value in if value { selected.insert(rid) } else { selected.remove(rid) } })) {
                        VStack(alignment: .leading) {
                            Text(plName(routine))
                            Text("\(plObjects(routine["ex"]).count) 个动作").font(.caption).foregroundStyle(.secondary)
                            if plObjects(store.backup?.raw["routines"]).contains(where: { $0["name"] == routine["name"] }) {
                                Text(LocalizedStringKey(bundle.starterKey == nil ? "已有同名例程：会使用新 ID 追加，不覆盖。" : "相同名称和动作顺序的既有模板会复用。")).font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    DisclosureGroup("查看动作与目标") {
                        ForEach(Array(plObjects(routine["ex"]).enumerated()), id: \.offset) { _, entry in
                            Text(ExerciseCatalogue.name(plID(entry), backup: store.backup) + " · \(Int(entry["sets"]?.number ?? 0)) × \(Int(entry["reps"]?.number ?? 0))")
                        }
                    }
                }
            }
            Section {
                Toggle(LocalizedStringKey(bundle.starterKey == nil ? "替换整周日程" : "应用模板所选日程"), isOn: $schedule)
                Text(LocalizedStringKey(bundle.starterKey == nil ? "默认保留日程。打开后，文件未安排或未选中的星期变为休息日。" : "仅替换模板用到的星期，其余星期保留。已有例程不会删除。")).font(.caption).foregroundStyle(.secondary)
                Text("同名且同部位的自定义动作将复用；其他自定义动作使用新 ID。未知动作或单位会拒绝整个文件，不会静默跳过。").font(.caption).foregroundStyle(.secondary)
            }
        }.nativeNavigationTitle("导入预览")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("应用") { confirm = true }.disabled(selected.isEmpty) }
        }
        .onAppear { selected = Set(bundle.routines.map(plID)) }
        .onChange(of: equipmentProfileID) { _, id in
            guard let key = initialBundle.starterKey else { return }
            let profile = plObjects(store.backup?.raw["equipProfiles"]).first { plID($0) == id }
            do {
                let next = try NativePlanTransfer.starter(key, unit: store.backup?.unit ?? "kg", equipment: profile.map(NativeEquipmentFilter.equipment))
                fittedBundle = next; selected = Set(next.routines.map(plID))
            } catch { store.error = NativeLocalization.error(error) }
        }
        .confirmationDialog("应用所选计划？", isPresented: $confirm, titleVisibility: .visible) {
            Button("添加所选例程") {
                guard let backup = store.backup else { return }
                do {
                    let fields = try NativePlanTransfer.merged(bundle, backup: backup, selected: selected, applySchedule: schedule)
                    if store.perform({ try $0.applyProfileFields(fields) }) { dismiss() }
                } catch { store.error = NativeLocalization.error(error) }
            }
        } message: { Text(LocalizedStringKey(schedule ? "这会更改日程，训练历史和既有例程仍保留。" : "只追加例程和必要的自定义动作，保留当前日程。")) }
    }
}

private struct WeeklyPlanSection: View {
    @Environment(TrainingStore.self) private var store
    private let days = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
    var body: some View {
        Section("固定周计划") {
            ForEach(0..<7) { day in
                NavigationLink { RoutineAssignmentView(key: "week", dateKey: String(day), title: days[day]) } label: {
                    let ids = NativePlanTransfer.strings(store.backup?.raw["week"]?.object?[String(day)])
                    let names = plObjects(store.backup?.raw["routines"]).filter { ids.contains(plID($0)) }.map(plName)
                    VStack(alignment: .leading) { Text(LocalizedStringKey(days[day])); Text(names.isEmpty ? NativeLocalization.lookup("休息") : names.joined(separator: " + ")).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }
}
private struct RoutineAssignmentView: View {
    @Environment(TrainingStore.self) private var store
    let key: String
    let dateKey: String
    let title: String
    private var assigned: [String] {
        let v = store.backup?.raw[key]?.object?[dateKey]
        return v?.array?.compactMap { $0.string } ?? v?.string.map { [$0] } ?? []
    }
    var body: some View {
        List {
            ForEach(Array(plObjects(store.backup?.raw["routines"]).enumerated()), id: \.offset) { _, routine in
                let id = plID(routine)
                Button {
                    var values = assigned
                    if values.contains(id) { values.removeAll { $0 == id } } else { values.append(id) }
                    var assignments = store.backup?.raw[key]?.object ?? [:]; assignments[dateKey] = key == "dayPlan" ? .string(id) : .array(values.map(JSONValue.string))
                    _ = store.perform { try $0.setValue(key: key, value: .object(assignments)) }
                } label: { HStack { Text(plName(routine)); Spacer(); if assigned.contains(id) { Image(systemName: "checkmark") } } }
            }
            Button("设为休息日") {
                var assignments = store.backup?.raw[key]?.object ?? [:]; assignments[dateKey] = key == "dayPlan" ? .string("rest") : .array([])
                _ = store.perform { try $0.setValue(key: key, value: .object(assignments)) }
            }
            if key == "dayPlan" {
                Button("清除当天覆盖，使用周计划") {
                    var assignments = store.backup?.raw[key]?.object ?? [:]; assignments.removeValue(forKey: dateKey)
                    _ = store.perform { try $0.setValue(key: key, value: .object(assignments)) }
                }
            }
        }.nativeNavigationTitle(title)
    }
}
private struct DateAssignmentSection: View {
    @State private var date = Date()
    private var iso: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: date) }
    var body: some View {
        Section("单日调整") {
            DatePicker("日期", selection: $date, displayedComponents: .date)
            NavigationLink("调整 \(iso)") { RoutineAssignmentView(key: "dayPlan", dateKey: iso, title: iso) }
        }
    }
}
private struct RotationEditorSection: View {
    @Environment(TrainingStore.self) private var store
    @State private var confirmRestart = false
    @State private var confirmStop = false
    @State private var showActive = false
    private var rotation: [String: JSONValue] { store.backup?.raw["rotation"]?.object ?? [:] }
    private var sequence: [String] { rotation["sequence"]?.array?.compactMap { $0.string } ?? [] }
    private func save(_ sequence: [String]) {
        var value = rotation; value["id"] = value["id"] ?? .string(UUID().uuidString); value["sequence"] = .array(sequence.map(JSONValue.string)); value["label"] = value["label"] ?? .string(NativeLocalization.lookup("我的轮换"))
        _ = store.perform { try $0.setValue(key: "rotation", value: .object(value)) }
    }
    var body: some View {
        Section("轮换定义") {
            ForEach(Array(sequence.enumerated()), id: \.offset) { index, id in
                Text("\(index + 1). " + (id == "rest" ? NativeLocalization.lookup("休息日") : plObjects(store.backup?.raw["routines"]).first(where: { plID($0) == id }).map(plName) ?? id))
            }.onDelete { offsets in var next = sequence; next.remove(atOffsets: offsets); save(next) }
                .onMove { from, to in var next = sequence; next.move(fromOffsets: from, toOffset: to); save(next) }
            Menu("添加轮换步骤") {
                ForEach(Array(plObjects(store.backup?.raw["routines"]).enumerated()), id: \.offset) { _, routine in Button(plName(routine)) { save(sequence + [plID(routine)]) } }
                Button("休息日") { save(sequence + ["rest"]) }
            }
            Button("开始新轮（从第一阶段重开）", systemImage: "arrow.clockwise") { confirmRestart = true }.disabled(sequence.filter { $0 != "rest" }.isEmpty)
            if let backup = store.backup, backup.raw["queue"]?.object != nil {
                let ids = NativePlanTransfer.queueIDs(backup)
                let done = NativePlanTransfer.queueDone(backup)
                Text("当前轮：\(done.count) / \(ids.count) 已完成").font(.headline)
                ForEach(ids, id: \.self) { id in
                    NativeRoutineStartButton(routineID:id,title:plObjects(store.backup?.raw["routines"]).first(where:{plID($0)==id}).map(plName) ?? id,localizesTitle:false){showActive=true}
                    .disabled(done.contains(id) || backup.active != nil || (backup.raw["queue"]?.object?["startsOn"]?.string ?? "") > NativePlanTransfer.iso())
                }
                Text("plan.effectiveDate \(backup.raw["queue"]?.object?["startsOn"]?.string ?? NativeLocalization.lookup("未知"))").font(.caption)
                Button("停止当前轮，回到固定周计划", role: .destructive) { confirmStop = true }
            }
            Text("新轮按真实 queue 格式写入，重复/休息日将分段；本页显示当前段的真实完成记录。自动跨段推进尚未移植；重开按钮从第一段开始，不冒充下一段。修改定义不自动重写正在执行的轮次。").font(.caption).foregroundStyle(.secondary)
        }
        .navigationDestination(isPresented: $showActive) { ActiveWorkoutView() }
        .confirmationDialog("开始新轮？", isPresented: $confirmRestart, titleVisibility: .visible) {
            Button("确认重开", role: .destructive) {
                guard let backup = store.backup else { return }
                do { let fields = try NativePlanTransfer.startNewPass(backup); _ = store.perform { try $0.applyProfileFields(fields) } }
                catch { store.error = NativeLocalization.error(error) }
            }
        } message: { Text("会重置本轮完成窗口，替换当前 queue（包括教练写入的队列），清理旧轮未来日期固定安排。历史记录不删除。训练进行中不可重开。") }
        .confirmationDialog("停止当前轮？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止轮次", role: .destructive) {
                guard let backup = store.backup else { return }
                let ids = NativePlanTransfer.queueIDs(backup); var days = backup.raw["dayPlan"]?.object ?? [:]
                for (day, value) in days where day >= NativePlanTransfer.iso() && ids.contains(value.string ?? "") { days.removeValue(forKey: day) }
                _ = store.perform { try $0.applyProfileFields(["queue": .null, "scheduleMode": .string("week"), "dayPlan": .object(days)]) }
            }
        } message: { Text("保留轮换定义、历史与固定周计划，清除当前轮和它的未来固定日期。") }
    }
}

private struct RoutineTargetSummary: View {
    let entry: [String: JSONValue]
    let unit: String
    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
    var body: some View {
        let sets = Int(min(100, max(1, entry["sets"]?.number ?? 3)))
        let weight = number(entry["weight"]?.number ?? 0)
        let mode = SetSemantics.mode(entry)
        if let pyramid = entry["pyramid"]?.array, !pyramid.isEmpty {
            Text("plan.target.variable.summary \(pyramid.count)")
        } else if mode == "reps" {
            let reps = Int(min(1000, max(1, entry["reps"]?.number ?? 10)))
            Text("plan.target.reps.summary \(sets) \(reps) \(weight) \(unit)")
        } else if mode == "time" {
            let seconds = number(entry["sec"]?.number ?? entry["seconds"]?.number ?? entry["durationSec"]?.number ?? 45)
            Text("plan.target.time.summary \(sets) \(seconds) \(weight) \(unit)")
        } else if mode == "cardio" {
            let minutes = number(entry["min"]?.number ?? 20)
            let speed = number(entry["speed"]?.number ?? 8)
            Text("plan.target.cardio.summary \(sets) \(minutes) \(speed)")
        } else {
            Label("plan.target.unsupported", systemImage: "exclamationmark.triangle")
        }
    }
}

struct RoutineDetailView: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let routineID: String
    @State private var picking = false
    @State private var rename = false
    @State private var showActive = false
    @State private var name = ""
    private var routine: [String: JSONValue]? { plObjects(store.backup?.raw["routines"]).first { plID($0) == routineID } }
    private var entries: [[String: JSONValue]] { plObjects(routine?["ex"]) }
    private let policies = ["off", "linear", "greyskull", "double", "triple"]
    private func policyTitle(_ policy: String) -> LocalizedStringKey {
        switch policy {
        case "off": "plan.progression.off"
        case "linear": "plan.progression.linear"
        case "greyskull": "plan.progression.greyskull"
        case "double": "plan.progression.double"
        case "triple": "plan.progression.triple"
        default: "plan.progression.other"
        }
    }
    private func saveEntries(_ values: [[String: JSONValue]]) {
        guard var next = routine else { return }; next["ex"] = .array(values.map(JSONValue.object))
        _ = store.perform { try $0.upsert(collection: "routines", item: next) }
    }
    var body: some View {
        List {
            if let routine {
                Section {
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 20))
                    layout {
                        NativeHealthHero(systemName: plRoutineSymbol(routine), tone: .plans, size: 80)
                        Text(plName(routine)).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                    .listRowBackground(NativeHealthCardBackground(tone: .plans))
                    if let active = store.backup?.active {
                        Button { showActive = true } label: {
                            Label("plan.action.resume", systemImage: "play.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(.rect)
                        }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .accessibilityIdentifier("plan.resume")
                        Text(active.name).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        NativeRoutineStartButton(routineID: routineID,
                            title: "plan.action.start",
                            accessibilityIdentifier: "plan.start") { showActive = true }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .disabled(entries.isEmpty)
                    }
                    Text(entries.isEmpty ? LocalizedStringKey("plan.start.empty") : LocalizedStringKey("plan.start.hint"))
                        .font(.footnote).foregroundStyle(.secondary)
                    DisclosureGroup("plan.start.details.title") {
                        Text("plan.start.details.body").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                        NavigationLink { RoutineEntryEditor(routineID: routineID, entryIndex: index) } label: {
                            HStack(alignment: .top, spacing: 12) {
                                NativeHealthIcon(systemName: "dumbbell.fill", tone: .strength)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(ExerciseCatalogue.name(plID(entry), backup: store.backup))
                                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                                    RoutineTargetSummary(entry: entry, unit: store.backup?.unit ?? "kg")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                    if entry["side"]?.bool == true {
                                        Text("plan.target.bilateral").font(.caption).foregroundStyle(.secondary)
                                    }
                                    if entry["sg"]?.string != nil {
                                        Label("plan.target.superset", systemImage: "link").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }.swipeActions(edge: .leading) {
                            if index > 0 { Button("合并超级组") {
                                var values = entries; let group = values[index - 1]["sg"] ?? .string(UUID().uuidString)
                                values[index - 1]["sg"] = group; values[index]["sg"] = group; saveEntries(values)
                            } }
                            Button("取消分组") { var values = entries; values[index].removeValue(forKey: "sg"); saveEntries(values) }
                        }
                    }.onDelete { offsets in var next = entries; next.remove(atOffsets: offsets); saveEntries(next) }
                        .onMove { from, to in var next = entries; next.move(fromOffsets: from, toOffset: to); saveEntries(next) }
                    Button("添加动作", systemImage: "plus") { picking = true }
                        .accessibilityIdentifier("plan.exercise.add")
                } header: {
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                    layout {
                        NativeHealthSectionLabel(title: "plan.section.exercises", systemName: "dumbbell.fill", tone: .strength)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                        MiniRoutineBodyMap(routines: [routine], backup: store.backup)
                    }
                } footer: {
                    Text("plan.targets.hint")
                }
                Section {
                    DisclosureGroup {
                        Picker("图标", selection: Binding(get: { routine["emoji"]?.string ?? "figureStrength" }, set: { icon in
                            var value = routine; value["emoji"] = .string(icon)
                            _ = store.perform { try $0.upsert(collection: "routines", item: value) }
                        })) {
                            Text("力量").tag("figureStrength"); Text("跑步").tag("figureRun"); Text("哑铃").tag("dumbbell"); Text("心脏").tag("heart"); Text("星星").tag("star")
                        }
                        Picker("plan.progression.title", selection: Binding(get: { routine["prog"]?.string ?? "linear" }, set: { policy in
                            var value = routine; value["prog"] = .string(policy)
                            _ = store.perform { try $0.upsert(collection: "routines", item: value) }
                        })) {
                            ForEach(policies, id: \.self) { policy in Text(policyTitle(policy)).tag(policy) }
                            if let policy = routine["prog"]?.string, !policies.contains(policy) {
                                Text("plan.progression.other").tag(policy)
                            }
                        }
                        .accessibilityIdentifier("plan.progression")
                        Toggle("减量例程：不参与进阶基线", isOn: Binding(get: { routine["excludeFromProgression"]?.bool ?? false }, set: { enabled in
                            var value = routine; value["excludeFromProgression"] = .bool(enabled)
                            _ = store.perform { try $0.upsert(collection: "routines", item: value) }
                        }))
                        Text("plan.progression.hint").font(.footnote).foregroundStyle(.secondary)
                        Button("重命名") { name = plName(routine); rename = true }
                        NavigationLink("预览、分享与打印例程") { NativePlanPrintPreview(routineID: routineID) }
                    } label: { NativeHealthSectionLabel(title: "plan.options.title", systemName: "slider.horizontal.3", tone: .plans) }
                }
            } else { ContentUnavailableView("例程不存在", systemImage: "list.bullet") }
        }.listStyle(.insetGrouped)
        .navigationTitle(routine.map(plName) ?? NativeLocalization.lookup("例程"))
            .navigationDestination(isPresented: $showActive) { ActiveWorkoutView() }
            .toolbar { EditButton() }
            .sheet(isPresented: $picking) { NavigationStack { ExercisePickerView { item in
                saveEntries(entries + [["id": item["id"] ?? .string(""), "sets": .number(3), "reps": .number(10), "weight": .number(0), "mode": .string("reps")]])
                picking = false
            } }.environment(store) }
            .alert("重命名", isPresented: $rename) {
                TextField("名称", text: $name); Button("取消", role: .cancel) {}
                Button("保存") { if var next = routine, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { next["name"] = .string(name); _ = store.perform { try $0.upsert(collection: "routines", item: next) } } }
            }
    }
}
private struct RoutineEntryEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let routineID: String
    let entryIndex: Int
    @State private var mode = "reps"
    @State private var sets = 3
    @State private var reps = 10
    @State private var weight = 0.0
    @State private var seconds = 45.0
    @State private var minutes = 20.0
    @State private var rest = 90.0
    @State private var restMode = "default"
    @State private var speed = 8.0
    @State private var side = false
    @State private var note = ""
    @State private var replacing = false
    @State private var replacement: String?
    @State private var loaded = false
    @State private var warmups = 0
    @State private var substitutions: [String] = []
    @State private var pickingSubstitute = false
    private var routine: [String: JSONValue]? { plObjects(store.backup?.raw["routines"]).first { plID($0) == routineID } }
    private var entry: [String: JSONValue]? { let values = plObjects(routine?["ex"]); return values.indices.contains(entryIndex) ? values[entryIndex] : nil }
    private var supported: Bool { guard let entry else { return false }; return (try? SetSemantics.validateModes(entry)) != nil }
    var body: some View {
        Form {
            Section {
                HStack(alignment: .top, spacing: 12) {
                    NativeHealthIcon(systemName: "scope", tone: .strength)
                    Text(ExerciseCatalogue.name(replacement ?? entry?["id"]?.string ?? "", backup: store.backup))
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                }
                Button("plan.action.replace") { replacing = true }
            }
            Section("plan.target.basics") {
                Picker("plan.target.mode", selection: $mode) {
                    Text("plan.target.mode.reps").tag("reps")
                    Text("plan.target.mode.time").tag("time")
                    Text("plan.target.mode.cardio").tag("cardio")
                }.accessibilityIdentifier("plan.target.mode")
                Stepper("plan.target.sets \(sets)", value: $sets, in: 1...100)
                    .accessibilityIdentifier("plan.target.sets")
                if mode == "reps" {
                    Stepper("plan.target.reps \(reps)", value: $reps, in: 1...1000)
                        .accessibilityIdentifier("plan.target.reps")
                    if side { Text("plan.target.bilateral.hint").font(.footnote).foregroundStyle(.secondary) }
                }
                if mode == "time" {
                    TextField("plan.target.seconds", value: $seconds, format: .number).keyboardType(.decimalPad)
                }
                if mode == "cardio" {
                    TextField("plan.target.minutes", value: $minutes, format: .number).keyboardType(.decimalPad)
                    TextField("plan.target.speed", value: $speed, format: .number).keyboardType(.decimalPad)
                } else {
                    TextField("plan.target.weight \(store.backup?.unit ?? "kg")", value: $weight, format: .number)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("plan.target.weight")
                }
            }
            Section("plan.target.rest") {
                Picker("plan.target.rest.mode", selection: $restMode) {
                    Text("plan.target.rest.default").tag("default")
                    Text("plan.target.rest.off").tag("off")
                    Text("plan.target.rest.custom").tag("custom")
                }
                if restMode == "custom" {
                    TextField("plan.target.rest.seconds", value: $rest, format: .number).keyboardType(.decimalPad)
                }
            }
            Section("plan.target.notes") {
                TextField("plan.target.notes.placeholder", text: $note, axis: .vertical)
            }
            Section {
                DisclosureGroup("plan.target.substitutes") {
                    ForEach(substitutions, id: \.self) { id in
                        HStack {
                            Text(ExerciseCatalogue.name(id, backup: store.backup))
                            Spacer()
                            Button { substitutions.removeAll { $0 == id } } label: { Text("plan.action.remove").nativeActionTarget() }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button("plan.target.substitutes.add") { pickingSubstitute = true }.disabled(substitutions.count >= 8)
                }
                DisclosureGroup("plan.target.more") {
                    if mode != "cardio" { Toggle("plan.target.bilateral", isOn: $side) }
                    Stepper("plan.target.warmups \(warmups)", value: $warmups, in: 0...5)
                    if let entry {
                        NavigationLink("plan.target.advanced") {
                            RoutineAdvancedEditor(entry: entry) { changed in
                                guard var r = routine else { return false }
                                var values = plObjects(r["ex"]); guard values.indices.contains(entryIndex) else { return false }
                                var next = values[entryIndex]
                                for key in ["prog","inc","repsMin","repsMax","setsMax","deloadFactor","backoff","lastToFailure","bodyweight","dbLoad","warmupRestSec","warmupRestOff","sideRestSec","sideRestOff","sgName","sgRest","pyramid","pyramidWeight","pyramidRest","intensifier"] { next[key] = changed[key] }
                                if let pyramid = changed["pyramid"]?.array, !pyramid.isEmpty { next["sets"] = .number(Double(pyramid.count)) }
                                values[entryIndex] = next; r["ex"] = .array(values.map(JSONValue.object))
                                let saved = store.perform { try $0.upsert(collection: "routines", item: r) }
                                if saved, let pyramid = changed["pyramid"]?.array, !pyramid.isEmpty { sets = pyramid.count }
                                return saved
                            }
                        }
                    }
                    Text("plan.target.advanced.hint").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !supported { Text("未知模式或单位：为防止损坏，此动作配置只读。").foregroundStyle(.orange) }
        }.nativeNavigationTitle("动作目标")
        .toolbar { Button("保存") {
            guard supported, var routine, var value = entry,
                  [weight, seconds, minutes, rest, speed].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 100_000 }),
                  rest <= 3600, mode != "time" || seconds > 0, mode != "cardio" || minutes > 0 else { store.error = "目标必须有效且不超过 100000；时长大于 0、休息不超过 3600 秒"; return }
            if side && mode == "reps" && reps % 2 != 0 { store.error = "左右侧的合计次数须为偶数"; return }
            if mode != SetSemantics.mode(value), value["pyramid"] != nil { store.error = "含金字塔配置，暂不支持更改记录类型"; return }
            value["id"] = .string(replacement ?? value["id"]?.string ?? "")
            value["mode"] = .string(mode); value["sets"] = .number(Double(sets)); value.removeValue(forKey: "restSec"); value.removeValue(forKey: "restOff")
            if restMode == "custom" && rest > 0 { value["restSec"] = .number(rest) }
            else if restMode == "off" || (restMode == "custom" && rest == 0) { value["restOff"] = .bool(true) }
            value["note"] = .string(String(note.prefix(500))); value["warmupSets"] = .number(Double(warmups)); value["subs"] = .array(substitutions.map(JSONValue.string))
            for key in ["reps", "sec", "min", "speed", "weight", "side", "unit", "seconds", "durationSec"] { value.removeValue(forKey: key) }
            if mode == "reps" { value["reps"] = .number(Double(reps)) }
            if mode == "time" { value["sec"] = .number(seconds) }
            if mode == "cardio" { value["min"] = .number(minutes); value["speed"] = .number(speed) }
            else { value["weight"] = .number(weight); value["side"] = .bool(side) }
            var entries = plObjects(routine["ex"]); guard entries.indices.contains(entryIndex) else { return }
            entries[entryIndex] = value; routine["ex"] = .array(entries.map(JSONValue.object))
            if store.perform({ try $0.upsert(collection: "routines", item: routine) }) { dismiss() }
        } }
        .onAppear {
            guard !loaded, let e = entry else { return }; loaded = true
            warmups = min(5, max(0, Int(e["warmupSets"]?.number ?? 0))); substitutions = e["subs"]?.array?.compactMap { $0.string } ?? []
            mode = SetSemantics.mode(e)
            sets = min(100, max(1, Int(e["sets"]?.number ?? 3))); reps = min(1000, max(1, Int(e["reps"]?.number ?? 10)))
            weight = e["weight"]?.number ?? 0; seconds = e["sec"]?.number ?? e["seconds"]?.number ?? e["durationSec"]?.number ?? 45; minutes = e["min"]?.number ?? 20
            speed = e["speed"]?.number ?? 8; rest = e["restSec"]?.number ?? 90; restMode = e["restSec"]?.number != nil ? "custom" : e["restOff"]?.bool == true ? "off" : "default"; side = e["side"]?.bool ?? false; note = e["note"]?.string ?? ""
        }
        .sheet(isPresented: $replacing) { NavigationStack { ExercisePickerView { replacement = plID($0); replacing = false } }.environment(store) }
        .sheet(isPresented: $pickingSubstitute) { NavigationStack { ExercisePickerView { value in
            let id = plID(value)
            if id != (replacement ?? entry?["id"]?.string), !substitutions.contains(id) { substitutions.append(id) }
            pickingSubstitute = false
        } }.environment(store) }
    }
}

struct ExerciseLibraryView: View {
    @Environment(TrainingStore.self) private var store
    @State private var creating = false
    var body: some View {
        ExerciseBrowser(onPick: nil)
            .nativeNavigationTitle("动作库")
            .toolbar { Button("自定义动作", systemImage: "plus") { creating = true } }
            .sheet(isPresented: $creating) { NavigationStack { CustomExerciseEditor(existing: nil) }.environment(store) }
    }
}
struct ExercisePickerView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: ([String: JSONValue]) -> Void
    var body: some View {
        ExerciseBrowser(onPick: onPick).nativeNavigationTitle("选择动作")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
    }
}
private struct ExerciseBrowser: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let onPick: (([String: JSONValue]) -> Void)?
    @State private var query = ""
    @State private var bodyPart = ""
    @State private var equipment = ""
    @State private var category = ""
    @State private var onlyFavorites = false
    @State private var showAllEquipment = false
    @State private var limit = 100
    private var all: [[String: JSONValue]] { ExerciseCatalogue.exercises(backup: store.backup) }
    private var favorites: Set<String> { Set(store.backup?.raw["favEx"]?.array?.compactMap { $0.string } ?? []) }
    private func options(_ key: String) -> [String] { Array(Set(all.compactMap { $0[key]?.string })).sorted() }
    private var filtered: [[String: JSONValue]] {
        all.filter { item in
            let aliases = NativePlanTransfer.strings(store.backup?.raw["exAliases"]?.object?[plID(item)] ?? item["aliases"])
            let text = ([ExerciseCatalogue.name(plID(item),backup:store.backup), item["n"]?.string, item["id"]?.string, item["tg"]?.string, item["bp"]?.string].compactMap { $0 } + aliases).joined(separator: " ")
            return (query.isEmpty || text.localizedCaseInsensitiveContains(query)) &&
                (bodyPart.isEmpty || item["bp"]?.string == bodyPart) &&
                (equipment.isEmpty || item["eq"]?.string == equipment) &&
                (category.isEmpty || item["cat"]?.string == category) &&
                (!onlyFavorites || favorites.contains(plID(item))) &&
                (showAllEquipment || NativeEquipmentFilter.available(item, backup: store.backup))
        }.sorted { a, b in
            let af = favorites.contains(plID(a)); let bf = favorites.contains(plID(b))
            return af != bf ? af : plName(a).localizedCaseInsensitiveCompare(plName(b)) == .orderedAscending
        }
    }
    var body: some View {
        List {
            Section {
                NavigationLink { NativeMusclesView(store: store) } label: {
                    let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 16))
                    layout {
                        NativeHealthHero(systemName: "figure.stand", tone: .body, size: 72)
                        Text("按肌群探索").font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                }
                .listRowBackground(NativeHealthCardBackground(tone: .body))
                DisclosureGroup {
                    Picker("身体部位", selection: $bodyPart) { Text("全部").tag(""); ForEach(options("bp"), id: \.self) { Text(NativeLocalization.taxonomy($0)).tag($0) } }
                    Picker("器械", selection: $equipment) { Text("全部").tag(""); ForEach(options("eq"), id: \.self) { Text(NativeLocalization.taxonomy($0)).tag($0) } }
                    Picker("类型", selection: $category) { Text("全部").tag(""); ForEach(options("cat"), id: \.self) { Text(NativeLocalization.taxonomy($0)).tag($0) } }
                    Picker("显示", selection: Binding(get: { store.backup?.raw["exerciseView"]?.string ?? "list" }, set: { value in
                        _ = store.perform { try $0.setValue(key: "exerciseView", value: .string(value)) }
                    })) { Text("列表").tag("list"); Text("卡片").tag("cards") }.pickerStyle(.segmented)
                    Toggle("只看收藏", isOn: $onlyFavorites)
                    if let profile = NativeEquipmentFilter.activeProfile(store.backup) { Text("plan.equipmentProfile \(profile["name"]?.string ?? NativeLocalization.lookup("当前配置"))").font(.caption) }
                    Toggle("忽略器械配置，显示全部", isOn: $showAllEquipment)
                    Button("清除筛选") { query = ""; bodyPart = ""; equipment = ""; category = ""; onlyFavorites = false }
                } label: { NativeHealthSectionLabel(title: "筛选", systemName: "line.3.horizontal.decrease", tone: .library) }
            }
            Section("\(filtered.count) 个结果") {
                if store.backup?.raw["exerciseView"]?.string == "cards" {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 12) {
                        ForEach(Array(filtered.prefix(limit).enumerated()), id: \.offset) { _, item in
                            if let onPick {
                                Button { onPick(item) } label: { exerciseLabel(item).padding().frame(maxWidth: .infinity, minHeight: 100, alignment: .leading).nativeHealthCard(.library) }
                            } else {
                                NavigationLink { ExerciseDetailView(exerciseID: plID(item)) } label: { exerciseLabel(item).padding().frame(maxWidth: .infinity, minHeight: 100, alignment: .leading).nativeHealthCard(.library) }
                            }
                        }
                    }.buttonStyle(.plain)
                } else {
                ForEach(Array(filtered.prefix(limit).enumerated()), id: \.offset) { _, item in
                    if let onPick {
                        Button { onPick(item) } label: { exerciseLabel(item) }
                    } else {
                        NavigationLink { ExerciseDetailView(exerciseID: plID(item)) } label: { exerciseLabel(item) }
                    }
                }
                }
                if filtered.count > limit { Button("加载更多") { limit += 100 } }
                if filtered.isEmpty { ContentUnavailableView.search(text: query) }
            }
            Section { Text("包含上游 5,632 条动作文本元数据及自定义动作，不含受单独许可的图片/视频。搜索包含别名且联动当前器械配置；可按肌群探索，暂不提供模糊拼写纠错。").font(.caption).foregroundStyle(.secondary) }
        }.listStyle(.insetGrouped)
            .nativeSearchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "名称、肌肉或 ID")
            .onChange(of: query) { _, _ in limit = 100 }
    }
    private func exerciseLabel(_ item: [String: JSONValue]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            NativeHealthIcon(systemName: plExerciseSymbol(item), tone: .library)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(ExerciseCatalogue.name(plID(item),backup:store.backup)).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if favorites.contains(plID(item)) { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }
                Text([item["tg"]?.string, item["eq"]?.string].compactMap { $0 }.map { NativeLocalization.taxonomy($0) }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ExerciseDetailView: View {
    @Environment(TrainingStore.self) private var store
    let exerciseID: String
    @State private var adding = false
    @State private var editing = false
    @State private var deleteConfirm = false
    @State private var aliasesText = ""
    @State private var noteText = ""
    private var item: [String: JSONValue]? { ExerciseCatalogue.exercises(backup: store.backup).first { plID($0) == exerciseID } }
    private var custom: Bool { plObjects(store.backup?.raw["customEx"]).contains { plID($0) == exerciseID } }
    private var favorites: [String] { store.backup?.raw["favEx"]?.array?.compactMap { $0.string } ?? [] }
    private var history: [Workout] { (store.backup?.workouts ?? []).filter { $0.entries.contains { $0.id == exerciseID } }.reversed() }
    var body: some View {
        List {
            if let item {
                Section("动作") {
                    HStack(alignment: .top, spacing: 12) {
                        NativeHealthIcon(systemName: plExerciseSymbol(item), tone: .library)
                        LabeledContent("名称", value: ExerciseCatalogue.name(exerciseID, backup: store.backup))
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(NativeHealthCardBackground(tone: .library))
                    LabeledContent("ID", value: exerciseID)
                    LabeledContent("部位", value: item["bp"]?.string.map { NativeLocalization.taxonomy($0) } ?? NativeLocalization.lookup("未指定"))
                    LabeledContent("器械", value: item["eq"]?.string.map { NativeLocalization.taxonomy($0) } ?? NativeLocalization.lookup("未指定"))
                    LabeledContent("主要肌肉", value: item["tg"]?.string.map { NativeLocalization.taxonomy($0) } ?? NativeLocalization.lookup("未指定"))
                    if let secondary = item["sm"]?.array { Text("exercise.secondaryMuscles \(secondary.compactMap { $0.string }.map { NativeLocalization.taxonomy($0) }.formatted(.list(type: .and).locale(NativeLocalization.locale(nil))))") }
                    if let description = ExerciseCatalogue.description(exerciseID, backup: store.backup), !description.isEmpty { Text(description) }
                    let steps = ExerciseCatalogue.instructions(exerciseID, backup: store.backup)
                    if !steps.isEmpty {
                        ForEach(Array(steps.enumerated()), id: \.offset) { index, text in Text("\(index + 1). \(text)") }
                    }
                    let originalDescription = ExerciseCatalogue.originalEnglishDescription(exerciseID, backup: store.backup)
                    let originalInstructions = ExerciseCatalogue.originalEnglishInstructions(exerciseID, backup: store.backup)
                    if originalDescription != nil || !originalInstructions.isEmpty {
                        DisclosureGroup("exercises.originalEnglish") {
                            Text("exercises.translationAvailability").font(.caption).foregroundStyle(.secondary)
                            if let originalDescription { Text(originalDescription) }
                            ForEach(Array(originalInstructions.enumerated()), id: \.offset) { index, text in Text("\(index + 1). \(text)") }
                        }
                    }
                    Text("动作文字取自固定版本上游；未复制训练媒体。").font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button(LocalizedStringKey(favorites.contains(exerciseID) ? "取消收藏" : "收藏"), systemImage: favorites.contains(exerciseID) ? "star.slash" : "star") {
                        let values = favorites.contains(exerciseID) ? favorites.filter { $0 != exerciseID } : favorites + [exerciseID]
                        _ = store.perform { try $0.setValue(key: "favEx", value: .array(values.map(JSONValue.string))) }
                    }
                    Button("加入例程", systemImage: "plus") { adding = true }
                    NavigationLink("重量工具、1RM 与器械档位") { NativeLoadToolsView(exerciseID: exerciseID) }.accessibilityIdentifier("exercise.loadTools")
                    if custom { Button("编辑自定义动作") { editing = true }; Button("删除自定义动作", role: .destructive) { deleteConfirm = true } }
                }
                Section("别名与备注") {
                    TextField("别名，用逗号分隔", text: $aliasesText, axis: .vertical)
                    TextField("个人动作备注", text: $noteText, axis: .vertical)
                    Button("保存别名与备注") {
                        var seen = Set<String>()
                        let values = aliasesText.components(separatedBy: CharacterSet(charactersIn: ",，\n"))
                            .map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)) }
                            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.prefix(20)
                        var aliases = store.backup?.raw["exAliases"]?.object ?? [:]; aliases[exerciseID] = .array(values.map(JSONValue.string))
                        var notes = store.backup?.raw["exNotes"]?.object ?? [:]; notes[exerciseID] = .string(noteText)
                        _ = store.perform { try $0.applyProfileFields(["exAliases": .object(aliases), "exNotes": .object(notes)]) }
                    }
                }
                Section("训练历史") {
                    let estimates = history.flatMap(\.entries).filter { $0.id == exerciseID }.flatMap(\.sets).filter { $0.done && !$0.isWarmup && ($0.raw["type"]?.string ?? "straight") == "straight" && SetSemantics.mode($0.raw) == "reps" && $0.raw["sides"] == nil && $0.raw["drops"] == nil && $0.raw["clusters"] == nil }.compactMap { row -> Double? in
                        guard let w = row.weight, let r = row.reps, w > 0, r > 0, r <= 30 else { return nil }
                        return w * (1 + Double(r) / 30)
                    }
                    if item["eq"]?.string != "assisted", let best = estimates.max() { Text("普通次数组 Epley 估算 1RM：\(best, specifier: "%.1f") \(store.backup?.unit ?? "kg")").font(.caption) }
                    Text("估算不含复杂/热身组，不是实测最大重量；辅助器械不适用。").font(.caption).foregroundStyle(.secondary)
                    if history.isEmpty { Text("还没有这个动作的训练记录").foregroundStyle(.secondary) }
                    ForEach(history) { workout in
                        VStack(alignment: .leading) {
                            Text(workout.date + " · " + workout.name).font(.headline)
                            ForEach(Array(workout.entries.filter { $0.id == exerciseID }.enumerated()), id: \.offset) { _, entry in
                                Text(entry.sets.filter(\.done).map { "\(($0.weight ?? 0).formatted(.number.precision(.fractionLength(1)).grouping(.never))) × \($0.reps ?? 0)" }.joined(separator: " · "))
                            }
                        }
                    }
                }
            } else { ContentUnavailableView("动作不存在", systemImage: "figure.strengthtraining.traditional") }
            Section("本机媒体") {
                if custom {NativeExerciseMediaThumbnail(exerciseID:exerciseID).frame(height:160).clipped()}
                NavigationLink("自定义动作照片与视频"){NativeExerciseMediaView(exerciseID:exerciseID)}
                Text("仅自定义且已保存的动作可添加；不下载上游受限媒体。").font(.caption)
            }
        }.listStyle(.insetGrouped)
        .nativeNavigationTitle("动作详情")
        .onAppear {
            aliasesText = NativePlanTransfer.strings(store.backup?.raw["exAliases"]?.object?[exerciseID] ?? item?["aliases"]).joined(separator: ", ")
            noteText = store.backup?.raw["exNotes"]?.object?[exerciseID]?.string ?? ""
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                List {
                    ForEach(Array(plObjects(store.backup?.raw["routines"]).enumerated()), id: \.offset) { _, routine in
                        Button(plName(routine)) {
                            var next = routine; var entries = plObjects(next["ex"])
                            entries.append(["id": .string(exerciseID), "sets": .number(3), "reps": .number(10), "weight": .number(0), "mode": .string("reps")])
                            next["ex"] = .array(entries.map(JSONValue.object))
                            if store.perform({ try $0.upsert(collection: "routines", item: next) }) { adding = false }
                        }
                    }
                    if plObjects(store.backup?.raw["routines"]).isEmpty { Text("请先在计划中新建例程。") }
                }.nativeNavigationTitle("加入例程").toolbar { Button("取消") { adding = false } }
            }
        }
        .sheet(isPresented: $editing) { NavigationStack { CustomExerciseEditor(existing: item) }.environment(store) }
        .confirmationDialog("删除自定义动作？已有历史保留，之后可能只显示 ID。", isPresented: $deleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) { _ = store.perform { try $0.remove(collection: "customEx", id: exerciseID) } }
        }
    }
}
private struct CustomExerciseEditor: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let existing: [String: JSONValue]?
    @State private var name = ""
    @State private var part = ""
    @State private var equipment = ""
    @State private var target = ""
    @State private var description = ""
    @State private var loaded = false
    var body: some View {
        Form {
            TextField("名称", text: $name)
            TextField("身体部位", text: $part)
            TextField("器械", text: $equipment)
            TextField("主要肌肉", text: $target)
            TextField("说明", text: $description, axis: .vertical)
            Text("只保存文字元数据，不上传任何照片或健康数据。").font(.caption).foregroundStyle(.secondary)
        }.nativeNavigationTitle(existing == nil ? "自定义动作" : "编辑动作")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存") {
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      !equipment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { store.error = "请填写名称、部位和器械"; return }
                let duplicate = ExerciseCatalogue.exercises(backup: store.backup).contains {
                    $0["n"]?.string?.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame && plID($0) != existing?["id"]?.string
                }
                guard !duplicate else { store.error = "同名动作已存在"; return }
                var value = existing ?? [:]
                value["id"] = value["id"] ?? .string("custom-" + UUID().uuidString)
                value["n"] = .string(name.trimmingCharacters(in: .whitespacesAndNewlines)); value["bp"] = .string(part); value["eq"] = .string(equipment)
                value["tg"] = .string(target); value["desc"] = .string(String(description.prefix(1000))); value["custom"] = .bool(true)
                if store.perform({ try $0.upsert(collection: "customEx", item: value) }) { dismiss() }
            }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }.onAppear {
            guard !loaded else { return }; loaded = true
            name = existing?["n"]?.string ?? ""; part = existing?["bp"]?.string ?? ""
            equipment = existing?["eq"]?.string ?? ""; target = existing?["tg"]?.string ?? ""; description = existing?["desc"]?.string ?? ""
        }
    }
}


struct NativePlanPrintPreview: View {
    @Environment(TrainingStore.self) private var store
    let routineID: String?
    @State private var printPDF: NativeRenderedDocument?
    private var text: String {
        guard let backup = store.backup else { return "" }
        let routines = NativePlanTransfer.objects(backup.raw["routines"]).filter { routineID == nil || NativePlanTransfer.id($0) == routineID }
        var lines = [NativeLocalization.lookup("openGym 训练计划"), NativeLocalization.string("plan.print.unit \(backup.unit)"), ""]
        for routine in routines {
            lines.append(routine["name"]?.string ?? NativeLocalization.lookup("例程"))
            for (index, entry) in NativePlanTransfer.objects(routine["ex"]).enumerated() {
                let id = NativePlanTransfer.id(entry); let mode = SetSemantics.mode(entry)
                let count = Int(entry["sets"]?.number ?? 3)
                let target = mode == "time" ? NativeLocalization.string("duration.seconds \(String(entry["sec"]?.number ?? 0))") : mode == "cardio" ? NativeLocalization.string("duration.minutes \(String(entry["min"]?.number ?? 0))") : NativeLocalization.string("plan.print.reps \(String(Int(entry["reps"]?.number ?? 0)))")
                lines.append(NativeLocalization.string("plan.print.exercise \(String(index + 1)) \(ExerciseCatalogue.name(id, backup: backup)) \(String(count)) \(target) \(String(entry["weight"]?.number ?? 0)) \(backup.unit)"))
                if let note = entry["note"]?.string, !note.isEmpty { lines.append(NativeLocalization.string("plan.print.notes \(note)")) }
                if entry["pyramid"] != nil { lines.append(NativeLocalization.lookup("含金字塔目标，完整参数请参考例程编辑或计划 JSON。")) }
                if let group = entry["sg"]?.string { lines.append(NativeLocalization.string("plan.print.superset \(entry["sgName"]?.string ?? group)")) }
            }
            lines.append("")
        }
        if routineID == nil {
            lines.append(NativeLocalization.lookup("固定周计划"))
            for day in 0...6 {
                let names = NativePlanTransfer.strings(backup.raw["week"]?.object?[String(day)]).compactMap { id in
                    routines.first { NativePlanTransfer.id($0) == id }?["name"]?.string
                }
                lines.append(NativeLocalization.string("plan.print.day \(NativeLocalization.lookup(["周日","周一","周二","周三","周四","周五","周六"][day])) \(names.isEmpty ? NativeLocalization.lookup("休息") : names.joined(separator: " + "))"))
            }
        }
        return lines.joined(separator: "\n")
    }
    var body: some View {
        ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading).padding().textSelection(.enabled) }
            .nativeNavigationTitle("计划预览")
            .toolbar {
                ShareLink(item: text) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("plan.action.share")
                Button("生成可打印 PDF", systemImage: "printer") { makePrintPDF() }
            }
            .sheet(item: $printPDF) { NativeDocumentPreview(document: $0) }
    }

    /// Builds a PDF and previews the same SwiftUI pages. Sharing the actual
    /// PDF exposes the system Print action. No UIKit print
    /// controller, formatter or view-controller representable is involved.
    @MainActor private func makePrintPDF() {
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let url = URL.temporaryDirectory.appending(path: "openGym-plan-\(UUID().uuidString).pdf")
        do {
            let pages = try NativeRender.textPages(lines: paragraphs)
            try NativeRender.writePDF(to: url, pages: pages)
            printPDF = NativeRenderedDocument(url: url, pages: pages)
        }
        catch { store.error = NativeLocalization.string("error.printPDF \(NativeLocalization.error(error))") }
    }
}
