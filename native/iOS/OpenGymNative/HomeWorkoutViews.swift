// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct HomeDashboardView: View {
    @EnvironmentObject private var store: TrainingStore
    @State private var showStart = false
    @State private var selectedDay = Date()
    private var workouts: [Workout] { store.backup?.workouts ?? [] }
    private var day: String { Self.dayString(selectedDay) }
    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"; return formatter.string(from: date)
    }
    var body: some View {
        List {
            if !store.ready {
                ContentUnavailableView("无法读取数据", systemImage: "externaldrive.badge.exclamationmark",
                    description: Text("原文件未被重置。请查看错误并重试。"))
                Button("重新读取") { store.reload() }
            } else {
                Section {
                    Text(Date.now.formatted(date: .complete, time: .omitted)).foregroundStyle(.secondary)
                    if let active = store.backup?.active {
                        NavigationLink { ActiveWorkoutView() } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("继续 \(active.name)", systemImage: "play.fill").font(.headline)
                                Text("\(active.completedSetCount) 组已完成 · 本机已保存").font(.subheadline)
                            }
                        }
                    } else {
                        Button { showStart = true } label: {
                            Label("开始自由训练", systemImage: "plus").frame(minWidth: 200, minHeight: 44)
                        }.modifier(NativePrimaryButtonStyle())
                        .frame(maxWidth: .infinity)
                    }
                }
                HomePlanningSection(date: selectedDay)
                HomeGoalsSection()
                HomeBodyweightCurve(store:store)
                NativeSeasonDecoration(backup:store.backup)
                Section("训练日历") {
                    TrainingActivityHeatmap(workouts:workouts,selectedDay:$selectedDay)
                    HStack { Button("前一周") { selectedDay = Calendar.current.date(byAdding: .day, value: -7, to: selectedDay) ?? selectedDay }; Spacer(); Button("后一周") { selectedDay = Calendar.current.date(byAdding: .day, value: 7, to: selectedDay) ?? selectedDay } }
                    NavigationLink("编辑当天备注") { DayNoteEditor(date: selectedDay) }
                    DatePicker("查看日期", selection: $selectedDay, displayedComponents: .date).datePickerStyle(.graphical)
                    let sessions = workouts.filter { $0.date == day }
                    if sessions.isEmpty { Text("这天没有训练记录").foregroundStyle(.secondary) }
                    ForEach(sessions) { workout in
                        NavigationLink { WorkoutReadView(workout: workout) } label: { WorkoutListLabel(workout: workout) }
                    }
                    if let note = store.backup?.raw["dayNotes"]?.object?[day] {
                        Text(note.string ?? note.object?["text"]?.string ?? note.object?["note"]?.string ?? "").font(.callout)
                    }
                }
                Section("概览") {
                    LabeledContent("已保存训练", value: "\(workouts.count) 次")
                    LabeledContent("累计完成组", value: "\(workouts.reduce(0) { $0 + $1.completedSetCount }) 组")
                    if store.backup?.raw["showWeightCard"]?.bool != false, let latest = store.backup?.raw["bodyweight"]?.array?.compactMap({ $0.object }).max(by: { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }), let weight = latest["w"]?.number {
                        LabeledContent("最近体重", value: "\(weight.formatted()) \(store.backup?.unit ?? "kg")")
                        Text(latest["d"]?.string ?? "").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("身体记录") {
                    NavigationLink("记录体重") { NativeBodyweightView(store: store) }
                    NavigationLink("进度照片") { NativeProgressPhotosView(store: store) }
                    NavigationLink("会员卡") { NativeCheckInView(store: store) }
                }
                Section("最近训练") {
                    ForEach(Array(workouts.sorted { $0.date > $1.date }.prefix(5))) { workout in
                        NavigationLink { WorkoutReadView(workout: workout) } label: { WorkoutListLabel(workout: workout) }
                    }
                    NavigationLink("查看全部历史") { NativeHistoryView() }
                }
                Section {
                    Label("仅在本机保存；未连接服务器", systemImage: "iphone")
                    Text("计划按本地日期与队列读取，自动进阶与训练建议引擎未迁移。")
                }.font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("openGym")
        .sheet(isPresented: $showStart) { StartWorkoutView() }
    }
}

struct WorkoutListLabel: View {
    let workout: Workout
    var body: some View {
        HStack {
            NativeWorkoutMediaThumbnail(workoutID:workout.id).frame(width:52,height:52).clipped().accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(workout.name).font(.headline)
                Text("\(workout.date) · \(workout.entries.count) 个动作 · \(workout.completedSetCount) 组")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(.vertical, 3)
    }
}

struct NativeHistoryView: View {
    @EnvironmentObject private var store: TrainingStore
    @State private var query = ""
    @State private var dateFilter = false
    @State private var start = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var end = Date()
    @State private var ascending = false
    @State private var showLog = false
    @State private var report = false
    private var workouts: [Workout] {
        (store.backup?.workouts ?? []).filter { workout in
            let matches = query.isEmpty || workout.name.localizedCaseInsensitiveContains(query) || workout.entries.contains { $0.id.localizedCaseInsensitiveContains(query) }
            return matches && (!dateFilter || (workout.date >= HomeDashboardView.dayString(start) && workout.date <= HomeDashboardView.dayString(end)))
        }.sorted { lhs, rhs in
            if lhs.date == rhs.date { return ascending ? (lhs.start ?? 0) < (rhs.start ?? 0) : (lhs.start ?? 0) > (rhs.start ?? 0) }
            return ascending ? lhs.date < rhs.date : lhs.date > rhs.date
        }
    }
    private var notes: [(String, String)] {
        let trained = Set((store.backup?.workouts ?? []).map(\.date))
        return (store.backup?.raw["dayNotes"]?.object ?? [:]).compactMap { key, value in
            guard !trained.contains(key), !dateFilter || (key >= HomeDashboardView.dayString(start) && key <= HomeDashboardView.dayString(end)) else { return nil }
            let text = value.string ?? value.object?["text"]?.string ?? value.object?["note"]?.string ?? ""
            guard !text.isEmpty, query.isEmpty || text.localizedCaseInsensitiveContains(query) else { return nil }
            return (key, text)
        }.sorted { ascending ? $0.0 < $1.0 : $0.0 > $1.0 }
    }
    var body: some View {
        List {
            Section("筛选") {
                Toggle("限定日期", isOn: $dateFilter)
                if dateFilter {
                    DatePicker("从", selection: $start, in: ...end, displayedComponents: .date)
                    DatePicker("至", selection: $end, in: start..., displayedComponents: .date)
                }
                Toggle("最早优先", isOn: $ascending)
            }
            Section("\(workouts.count) 次训练") {
                if workouts.isEmpty { ContentUnavailableView.search(text: query) }
                ForEach(workouts) { workout in
                    NavigationLink { WorkoutReadView(workout: workout) } label: { WorkoutListLabel(workout: workout) }
                }
            }
            if !notes.isEmpty {
                Section("休息日备注") {
                    ForEach(notes, id: \.0) { date, note in VStack(alignment: .leading) { Text(date).font(.caption); Text(note) } }
                }
            }
        }.navigationTitle("历史").searchable(text: $query, prompt: "训练名称或动作 ID")
        .toolbar { Button("图形报告",systemImage:"chart.bar.doc.horizontal"){report=true};Button("补录训练", systemImage: "plus") { showLog = true } }
        .sheet(isPresented:$report){NativeGraphicalReportView(store:store)}
        .sheet(isPresented: $showLog) { HistorySessionEditor(workout: nil) }
    }
}

/// Human-readable summary of supported fields; unknown fields remain preserved in JSON.
struct AdvancedSetSummary: View {
    let raw: [String: JSONValue]
    let unit: String
    var target: [String: JSONValue] = [:]
    private func numeric(_ key: String) -> String {
        let value = key == "sec" ? (raw["sec"] ?? raw["seconds"] ?? raw["durationSec"]) : raw[key]
        return value?.number?.formatted() ?? "—"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            let mode = SetSemantics.mode(raw, target: target)
            if mode == "time" { Text("\(numeric("w")) \(unit) · \(numeric("sec")) 秒") }
            else if mode == "cardio" { Text("\(numeric("min")) 分钟 · \(numeric("speed")) km/h（原始记录单位）") }
            else { Text("\(numeric("w")) \(unit) × \(numeric("r")) 次") }
            if raw["phase"]?.string == "warmup" || raw["warmup"]?.bool == true { Label("热身", systemImage: "flame").font(.caption) }
            if raw["failure"]?.bool == true { Text("力竭").font(.caption) }
            if let sides = raw["sides"]?.object {
                ForEach(["L", "R"], id: \.self) { key in
                    if let side = sides[key]?.object {
                        Text("\(key == "L" ? "左" : "右")：\(side["w"]?.number?.formatted() ?? "—") \(unit) × \(side["r"]?.number?.formatted() ?? "—") 次")
                    }
                }
            }
            if let drops = raw["drops"]?.array, !drops.isEmpty {
                Text("递减：" + drops.compactMap { item in
                    guard let d = item.object else { return nil }; return "\(d["w"]?.number?.formatted() ?? "—") × \(d["r"]?.number?.formatted() ?? "—")"
                }.joined(separator: " / ")).font(.caption)
            }
            if let clusters = raw["clusters"]?.array, !clusters.isEmpty {
                Text("休息暂停：" + clusters.compactMap { item in
                    guard let c = item.object else { return nil }; return "\(c["r"]?.number?.formatted() ?? "—") 次（休息 \(c["restSec"]?.number?.formatted() ?? "—") 秒）"
                }.joined(separator: " / ")).font(.caption)
            }
            if let note = raw["note"]?.string, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct SetEditorView: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    let entryIndex: Int
    let setIndex: Int?
    @State private var draft: [String: JSONValue]
    @State private var deleteConfirmation = false
    init(entryIndex: Int, setIndex: Int?, initial: [String: JSONValue], target: [String: JSONValue] = [:]) {
        self.entryIndex = entryIndex; self.setIndex = setIndex
        var normalized = initial
        if normalized["mode"] == nil { normalized["mode"] = .string(SetSemantics.mode(initial, target: target)) }
        if normalized["sec"] == nil, let seconds = initial["seconds"] ?? initial["durationSec"] { normalized["sec"] = seconds }
        _draft = State(initialValue: normalized)
    }
    var body: some View {
        Form {
            if let error = store.error { Section("未保存") { Text(error).foregroundStyle(.red) } }
            Section {
                SetFieldsView(raw: $draft, allowShape: setIndex == nil)
            }
            if let sides = draft["sides"]?.object {
                ForEach(["L", "R"], id: \.self) { side in
                    Section(side == "L" ? "左侧" : "右侧") {
                        SetFieldsView(raw: Binding(get: { draft["sides"]?.object?[side]?.object ?? [:] }, set: { value in
                            var updated = draft["sides"]?.object ?? sides; updated[side] = .object(value); draft["sides"] = .object(updated)
                        }), allowShape: false)
                    }
                }
            }
            Section {
                Text("保存保留未修改字段；复杂组按实际数据记录，计时请从组旁按钮启动；不运行自动进阶或超级组流程。单侧完成按钮明确同时完成左右两侧。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("保存") {
                    var fields = draft; fields.removeValue(forKey: "done"); fields.removeValue(forKey: "at")
                    let success = store.perform { repository in
                        if let setIndex { try repository.updateActiveSet(entryIndex: entryIndex, setIndex: setIndex, fields: fields) }
                        else { try repository.addActiveSet(entryIndex: entryIndex, fields: fields) }
                    }
                    if success { dismiss() }
                }
                if setIndex != nil { Button("删除这组", role: .destructive) { deleteConfirmation = true } }
            }
        }.navigationTitle(setIndex == nil ? "添加组" : "编辑组")
        .confirmationDialog("删除这组记录？", isPresented: $deleteConfirmation, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let setIndex, store.perform({ try $0.deleteActiveSet(entryIndex: entryIndex, setIndex: setIndex) }) { dismiss() }
            }
        }
    }
}

struct SetFieldsView: View {
    @Binding var raw: [String: JSONValue]
    let allowShape: Bool
    var target: [String: JSONValue] = [:]
    private func text(_ key: String) -> Binding<String> {
        Binding(get: { raw[key]?.string ?? raw[key]?.number.map { String($0) } ?? "" }, set: { value in
            if value.isEmpty { raw.removeValue(forKey: key) }
            else if let n = Double(value.replacingOccurrences(of: ",", with: ".")), n.isFinite { raw[key] = .number(n) }
            else { raw[key] = .string(value) }
        })
    }
    private func choice(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { raw[key]?.string ?? fallback }, set: { raw[key] = .string($0) })
    }
    var body: some View {
        Group {
            if allowShape {
                Picker("模式", selection: choice("mode", fallback: "reps")) {
                    Text("次数").tag("reps"); Text("计时").tag("time"); Text("有氧").tag("cardio")
                }
                if SetSemantics.mode(raw) == "reps" {
                    Toggle("分别记录左右侧", isOn: Binding(get: { raw["sides"] != nil }, set: { enabled in
                        if enabled { raw["sides"] = .object(["L": .object(["w": .number(0), "r": .number(8)]), "R": .object(["w": .number(0), "r": .number(8)])]) }
                        else { raw.removeValue(forKey: "sides") }
                    }))
                }
            }
            let mode = SetSemantics.mode(raw, target: target)
            if raw["sides"] == nil {
                if mode != "cardio" { TextField("重量", text: text("w")).keyboardType(.decimalPad) }
                if mode == "time" { NativeDurationField(title:"实际秒数",text:text("sec")) }
                else if mode == "cardio" {
                    TextField("实际分钟数", text: text("min")).keyboardType(.decimalPad)
                    TextField("速度（km/h）", text: text("speed")).keyboardType(.decimalPad)
                    TextField("坡度（%）", text: text("incline")).keyboardType(.decimalPad)
                } else { TextField("总次数（休息暂停含各段次数）", text: text("r")).keyboardType(.numberPad) }
                if mode == "reps" {
                    Picker("组类型", selection: choice("type", fallback: "straight")) {
                        Text("普通").tag("straight"); Text("递减").tag("dropset"); Text("休息暂停").tag("restpause")
                    }.disabled(!allowShape)
                    if raw["type"]?.string == "dropset" { ExtraSetFields(raw: $raw, key: "drops") }
                    if raw["type"]?.string == "restpause" { ExtraSetFields(raw: $raw, key: "clusters") }
                }
            }
            Picker("阶段", selection: choice("phase", fallback: raw["warmup"]?.bool == true ? "warmup" : "work")) {
                Text("正式组").tag("work"); Text("热身").tag("warmup")
            }
            NativeEffortFields(raw:$raw,cardio:mode == "cardio")
            NativeDurationField(title:"本组休息秒数（可选）",text:text("restSec"),maximum:3600)
            TextField("组备注", text: Binding(get: { raw["note"]?.string ?? "" }, set: { raw["note"] = .string($0) }), axis: .vertical)
        }
    }
}

struct ExtraSetFields: View {
    @Binding var raw: [String: JSONValue]
    let key: String
    private var rows: [JSONValue] { raw[key]?.array ?? [] }
    private func number(_ index: Int, _ field: String) -> Binding<String> {
        Binding(get: { rows[index].object?[field]?.number.map { String($0) } ?? rows[index].object?[field]?.string ?? "" }, set: { value in
            var values = rows; var item = values[index].object ?? [:]
            if let n = Double(value), n.isFinite { item[field] = .number(n) } else { item[field] = .string(value) }
            values[index] = .object(item); raw[key] = .array(values)
        })
    }
    var body: some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, _ in
            VStack(alignment: .leading) {
                Text("追加段 \(index + 1)").font(.caption)
                if key == "drops" { TextField("重量", text: number(index, "w")).keyboardType(.decimalPad) }
                TextField("次数", text: number(index, "r")).keyboardType(.numberPad)
                if key == "clusters" { TextField("短休息秒数", text: number(index, "restSec")).keyboardType(.numberPad) }
                Button("移除追加段", role: .destructive) { var values = rows; values.remove(at: index); raw[key] = .array(values) }
            }
        }
        Button(key == "drops" ? "添加递减段" : "添加短休息段") {
            raw[key] = .array(rows + [.object(key == "drops" ? ["w": .number(0), "r": .number(5)] : ["r": .number(3), "restSec": .number(15)])])
        }
    }
}

struct ActiveSessionEditor: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("训练名称", text: $name)
                TextField("备注", text: $note, axis: .vertical)
                Button("保存") { if store.perform({ try $0.updateActive(name: name, notes: note) }) { dismiss() } }
            }.navigationTitle("训练信息")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .onAppear { name = store.backup?.active?.name ?? ""; note = store.backup?.active?.raw["note"]?.string ?? "" }
        }
    }
}

struct ActiveEntryEditor: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    let entryIndex: Int
    @State private var note = ""
    @State private var confirmDelete = false
    var body: some View {
        Form {
            ActiveEntryActions(entryIndex:entryIndex)
            TextField("动作备注", text: $note, axis: .vertical)
            Button("保存备注") { if store.perform({ try $0.updateActiveEntry(entryIndex: entryIndex, fields: ["note": .string(note)]) }) { dismiss() } }
            Button("上移") { if store.perform({ try $0.reorderActiveEntry(from: entryIndex, to: entryIndex - 1) }) { dismiss() } }.disabled(entryIndex == 0)
            Button("下移") { if store.perform({ try $0.reorderActiveEntry(from: entryIndex, to: entryIndex + 1) }) { dismiss() } }
                .disabled(entryIndex >= (store.backup?.active?.entries.count ?? 0) - 1)
            Button("移除此动作及所有组", role: .destructive) { confirmDelete = true }
        }.navigationTitle("动作信息")
        .onAppear { if let entries = store.backup?.active?.entries, entries.indices.contains(entryIndex) { note = entries[entryIndex].raw["note"]?.string ?? "" } }
        .confirmationDialog("移除动作及所有组？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移除", role: .destructive) { if store.perform({ try $0.removeActiveEntry(entryIndex: entryIndex) }) { dismiss() } }
        }
    }
}

struct HistorySessionEditor: View {
    @EnvironmentObject private var store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    let workout: Workout?
    @State private var name = ""
    @State private var note = ""
    @State private var date = Date().addingTimeInterval(-3600)
    @State private var minutes = 60
    @State private var initialDate = Date()
    @State private var initialMinutes = 60
    @State private var replacingID = ""
    @State private var confirmReplace = false
    @State private var entries: [[String: JSONValue]] = []
    @State private var picker = false
    @State private var discard = false
    private func sets(_ index: Int) -> [JSONValue] { entries[index]["sets"]?.array ?? [] }
    private func row(_ entry: Int, _ index: Int) -> Binding<[String: JSONValue]> {
        Binding(get: { sets(entry)[index].object ?? [:] }, set: { raw in
            var values = sets(entry); values[index] = .object(raw); entries[entry]["sets"] = .array(values)
        })
    }
    var body: some View {
        NavigationStack {
            Form {
                if let error = store.error { Text(error).foregroundStyle(.red) }
                Section("训练") {
                    TextField("名称", text: $name)
                    DatePicker("开始", selection: $date, in: ...Date.now, displayedComponents: [.date, .hourAndMinute])
                    Stepper("时长 \(minutes) 分钟", value: $minutes, in: 1...1440, step: 5)
                    if workout == nil {
                        Picker("同日已有记录时", selection: $replacingID) {
                            Text("追加一条，不替换").tag("")
                            ForEach((store.backup?.workouts ?? []).filter { $0.date == HomeDashboardView.dayString(date) }) { item in Text("替换："+item.name).tag(item.id) }
                        }
                        Text("替换只影响明确选择的记录，保留其照片索引和备注，其余同日训练不变。").font(.caption)
                    }
                    if workout != nil {
                        TextField("备注", text: $note, axis: .vertical)
                        Text("修改开始时间会平移各组完成时间；结束不能早于最后一组，也不能在未来。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(Array(entries.enumerated()), id: \.offset) { entryIndex, entry in
                    Section(ExerciseCatalogue.name(entry["id"]?.string ?? "", backup: store.backup)) {
                        ForEach(Array(sets(entryIndex).enumerated()), id: \.offset) { setIndex, _ in
                            DisclosureGroup("第 \(setIndex + 1) 组") {
                                SetFieldsView(raw: row(entryIndex, setIndex), allowShape: false, target: entry["target"]?.object ?? [:])
                                if sets(entryIndex)[setIndex].object?["sides"]?.object != nil {
                                    ForEach(["L", "R"], id: \.self) { side in
                                        DisclosureGroup(side == "L" ? "左侧字段" : "右侧字段") {
                                            SetFieldsView(raw: Binding(get: { sets(entryIndex)[setIndex].object?["sides"]?.object?[side]?.object ?? [:] }, set: { value in
                                                var rows = sets(entryIndex); var set = rows[setIndex].object ?? [:]
                                                var sides = set["sides"]?.object ?? [:]; sides[side] = .object(value)
                                                set["sides"] = .object(sides); rows[setIndex] = .object(set); entries[entryIndex]["sets"] = .array(rows)
                                            }), allowShape: false, target: entry["target"]?.object ?? [:])
                                        }
                                    }
                                }
                                Toggle("已完成", isOn: Binding(get: { sets(entryIndex)[setIndex].object?["done"]?.bool == true }, set: { value in
                                    var rows = sets(entryIndex); var set = rows[setIndex].object ?? [:]
                                    set = SetSemantics.settingCompletion(set, done:value); rows[setIndex] = .object(set); entries[entryIndex]["sets"] = .array(rows)
                                }))
                                Button("移除组", role: .destructive) {
                                    var rows = sets(entryIndex); rows.remove(at: setIndex); entries[entryIndex]["sets"] = .array(rows)
                                }
                            }
                        }
                        Button("追加普通组") { entries[entryIndex]["sets"] = .array(sets(entryIndex) + [.object(["w": .number(0), "r": .number(8), "done": .bool(true)])]) }
                        Button("移除此动作", role: .destructive) { entries.remove(at: entryIndex) }
                    }
                }
                Section {
                    Button("添加动作") { picker = true }
                    Text(workout == nil ? "默认追加；仅明确选择并确认时替换同日记录。" : "仅保存到原记录，不新增训练；取消将丢弃草稿。修改会清除过期 PR/最高重量标记，不运行进阶。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle(workout == nil ? "补录训练" : "编辑历史")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { discard = true } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") {
                    if workout == nil && !replacingID.isEmpty { confirmReplace = true } else { saveDraft() }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || entries.isEmpty) }
            }
            .sheet(isPresented: $picker) { WorkoutExercisePickerSheet { exercise in
                if let id = exercise["id"]?.string { entries.append(["id": .string(id), "sets": .array([.object(["w": .number(0), "r": .number(8), "done": .bool(true)])])]) }
                picker = false
            } }
            .confirmationDialog("明确替换所选同日记录？", isPresented: $confirmReplace) { Button("替换", role: .destructive) { saveDraft() } }
            .onChange(of: date) { _, _ in if !(store.backup?.workouts ?? []).contains(where: { $0.id == replacingID && $0.date == HomeDashboardView.dayString(date) }) { replacingID = "" } }
            .confirmationDialog("丢弃未保存的修改？", isPresented: $discard, titleVisibility: .visible) { Button("丢弃", role: .destructive) { dismiss() } }
            .interactiveDismissDisabled()
            .onAppear {
                guard name.isEmpty else { return }
                name = workout?.name ?? "补录训练"; note = workout?.raw["note"]?.string ?? ""
                entries = workout?.entries.map(\.raw) ?? []
                if let start = workout?.start { date = Date(timeIntervalSince1970: start / 1000) }
                else if let day = workout?.date {
                    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
                    date = f.date(from: day) ?? date
                }
                if let start = workout?.start, let end = workout?.end { minutes = max(1, min(1440, Int(min(1440,max(1,(end - start) / 60000))))) }
                initialDate = date; initialMinutes = minutes
            }
        }
    }
    private func saveDraft() {
        let success = store.perform { repository in
            if let workout {
                var fields: [String: JSONValue] = ["name": .string(name), "note": .string(note), "entries": .array(entries.map(JSONValue.object))]
                if date != initialDate || minutes != initialMinutes {
                    let start = date.timeIntervalSince1970 * 1000
                    let duration = minutes == initialMinutes ? max(0,(workout.end ?? start) - (workout.start ?? start)) : Double(minutes * 60_000)
                    fields["d"] = .string(HomeDashboardView.dayString(date));fields["start"] = .number(start);fields["end"] = .number(start + duration)
                }
                try repository.updateWorkout(id: workout.id, fields: fields)
            } else {
                try repository.logWorkout(name:name,date:date,durationMinutes:minutes,entries:entries,replacingID:replacingID.isEmpty ? nil : replacingID)
            }
        }
        if success { dismiss() }
    }

}

struct WorkoutExercisePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: ([String: JSONValue]) -> Void
    var body: some View {
        NavigationStack {
            ExercisePickerView(onPick: onPick)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct NativePrimaryButtonStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.buttonStyle(.glassProminent) }
        else { content.buttonStyle(.borderedProminent) }
    }
}
