// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Charts
import PhotosUI
import Vision
import VisionKit
import AVFoundation
import CoreImage.CIFilterBuiltins
import UIKit
import PDFKit
import OpenGymCore

@MainActor private func bodyRows(_ store: TrainingStore, _ key: String) -> [[String: JSONValue]] {
    (store.backup?.raw[key]?.array ?? []).compactMap(\.object)
}
private func dayString(_ date: Date) -> String {
    let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f.string(from: date)
}
private func parsedDay(_ string: String) -> Date? {
    let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
    guard let date = f.date(from:string), f.string(from:date) == string else { return nil }; return date
}
private func dayDate(_ string: String) -> Date { parsedDay(string) ?? Date() }
private struct StatPoint: Identifiable { var id: String; var date: Date; var value: Double; var series = "" }

struct NativeStatsView: View {
    @ObservedObject var store: TrainingStore
    @State private var days = 30
    @State private var selectedExercise = ""
    @State private var metric = "volume"
    @State private var setMetric: PerSetProgress.Metric = .weight
    @State private var reportURL: URL?
    @State private var showReport = false
    @State private var showGraphReport = false
    private let metrics = [("volume","容量"),("top","最大重量"),("e1rm","估算1RM"),("relative","1RM/体重"),("max","Max组次数"),("effort","平均RIR"),("weekly","每周组数"),("sets","每组次数")]
    private var workouts: [Workout] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
        return (store.backup?.workouts ?? []).filter { workout in
            guard let date = parsedDay(workout.date) else { return false }; return days == 0 || date >= cutoff
        }
    }
    private var ids: [String] { Array(Set(workouts.flatMap(\.entries).map(\.id))).sorted() }
    private var metricUnit: String {
        switch metric {
        case "volume": (store.backup?.unit ?? "kg") + "·次"
        case "top", "e1rm": store.backup?.unit ?? "kg"
        case "relative": "倍体重"
        case "max": "次"
        case "sets": setMetric == .reps ? "次" : (store.backup?.unit ?? "kg")
        case "effort": "RIR"
        case "weekly": "组"
        default: ""
        }
    }
    private var points: [StatPoint] {
        if metric == "sets" {
            guard !selectedExercise.isEmpty else { return [] }
            return PerSetProgress.points(workouts: workouts.sorted { $0.date < $1.date }, exerciseID: selectedExercise, metric: setMetric, formula: store.backup?.raw["oneRmFormula"]?.string ?? "epley").compactMap { point in
                guard let date = parsedDay(point.date) else { return nil }
                return StatPoint(id: point.workoutID + ":" + String(point.number), date: date, value: point.value, series: "第 \(point.number) 组")
            }
        }
        if metric == "weekly" {
            var calendar = Calendar(identifier: .gregorian); calendar.firstWeekday = store.backup?.raw["weekStart"]?.number == 0 ? 1 : 2
            var totals: [Date:Double] = [:]
            for workout in workouts {
                let start = calendar.dateInterval(of: .weekOfYear, for: dayDate(workout.date))?.start ?? dayDate(workout.date)
                totals[start, default: 0] += Double(workout.entries.filter { selectedExercise.isEmpty || $0.id == selectedExercise }.flatMap(\.sets).filter { $0.hasCompletedWork && !$0.isWarmup }.count)
            }
            return totals.map { StatPoint(id:dayString($0.key),date:$0.key,value:$0.value) }.sorted { $0.date < $1.date }
        }
        return workouts.sorted { $0.date < $1.date }.compactMap { w in
            let entries = w.entries.filter { $0.isEditable && (selectedExercise.isEmpty || $0.id == selectedExercise) }
            let rows = entries.flatMap(\.sets).filter { $0.done && !$0.isWarmup && $0.isEditable }
            var result: Double?
            switch metric {
            case "volume": result = rows.reduce(0.0) { $0 + ($1.weight ?? 0) * Double($1.reps ?? 0) }
            case "max": result = rows.filter { $0.raw["failure"]?.bool == true }.compactMap(\.reps).max().map(Double.init)
            case "effort":
                let ratings = rows.compactMap { row -> Double? in
                    let n = row.raw["rir"]?.number ?? row.raw["rpe"]?.number.map { 10 - $0 } ?? (row.raw["failure"]?.bool == true ? 0 : nil)
                    return n.flatMap { $0.isFinite && $0 >= 0 && $0 <= 10 ? $0 : nil }
                }
                if ratings.count >= 5 { result = ratings.reduce(0,+) / Double(ratings.count) }
            default:
                // Do not combine unknown/different load semantics into an apparently precise strength estimate.
                guard !selectedExercise.isEmpty else { return nil }
                let catalogue = ExerciseCatalogue.exercises(backup:store.backup)
                let values = entries.filter { entry in
                    guard let ex = catalogue.first(where: { $0["id"]?.string == entry.id }),
                          ["barbell","dumbbell","cable","kettlebell","ez barbell","smith machine"].contains(ex["eq"]?.string ?? ""),
                          ex["assisted"]?.bool != true, !(ex["n"]?.string ?? "").lowercased().contains("assisted"),
                          entry.raw["bodyweight"]?.bool != true, entry.raw["assisted"]?.bool != true,
                          entry.raw["target"]?.object?["bodyweight"]?.bool != true,
                          entry.raw["target"]?.object?["assisted"]?.bool != true else { return false }
                    let mode = entry.raw["target"]?.object?["dbLoad"]?.string
                    return mode == nil || mode == "as"
                }.flatMap(\.sets).filter { $0.done && !$0.isWarmup && $0.isEditable }.compactMap { row -> Double? in
                    guard let weight = row.weight, weight > 0 else { return nil }
                    if metric == "top" { return weight }
                    guard let reps = row.reps, reps > 0, reps <= 12 else { return nil }
                    return reps == 1 ? weight : weight * (1 + Double(reps) / 30)
                }
                result = values.max()
                if metric == "relative" {
                    let previous = bodyRows(store,"bodyweight").filter { parsedDay($0["d"]?.string ?? "") != nil && ($0["d"]?.string ?? "") <= w.date }.sorted { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }.last?["w"]?.number
                    guard let weight = w.raw["bw"]?.number ?? previous, weight > 0 else { return nil }
                    result = result.map { $0 / weight }
                }
            }
            guard let result, result.isFinite else { return nil }
            return StatPoint(id:w.id,date:dayDate(w.date),value:result)
        }
    }
    var body: some View {
        List {
            Section {
                Picker("时间范围", selection: $days) { Text("1月").tag(30); Text("3月").tag(90); Text("1年").tag(365); Text("全部").tag(0) }.pickerStyle(.segmented)
                LabeledContent("训练次数", value: "\(workouts.count)")
                LabeledContent("完成组数", value: "\(workouts.reduce(0) { $0 + $1.completedSetCount })")
                LabeledContent("范围", value: days == 0 ? "全部历史" : "最近 \(days) 天")
            }
            Section("训练趋势") {
                Picker("指标", selection: $metric) { ForEach(metrics,id:\.0) { Text($0.1).tag($0.0) } }
                Text("单位：" + metricUnit + "；日期无效的记录不纳入趋势。").font(.caption).foregroundStyle(.secondary)
                Picker("动作", selection: $selectedExercise) { Text("全部动作").tag(""); ForEach(ids, id: \.self) { Text(ExerciseCatalogue.name($0, backup: store.backup)).tag($0) } }
                if metric == "sets" {
                    Picker("每组指标", selection: $setMetric) {
                        Text("重量").tag(PerSetProgress.Metric.weight)
                        Text("次数").tag(PerSetProgress.Metric.reps)
                        Text("估算 1RM").tag(PerSetProgress.Metric.oneRM)
                    }.pickerStyle(.segmented)
                    Text("最多显示前五个普通工作组；其他组类型暂未纳入。请先选择动作。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if points.isEmpty { ContentUnavailableView("暂无训练记录", systemImage: "chart.xyaxis.line") }
                else { Chart(points) { p in
                    if metric == "sets" { LineMark(x:.value("日期",p.date),y:.value(metricUnit,p.value)).foregroundStyle(by:.value("组",p.series)); PointMark(x:.value("日期",p.date),y:.value(metricUnit,p.value)).foregroundStyle(by:.value("组",p.series)) }
                    else { BarMark(x: .value("日期", p.date), y: .value(metrics.first { $0.0 == metric }?.1 ?? "值", p.value)) }
                }.frame(height: 190) }
                Text("力量指标需先选择动作；只计算已确认普通负重含义，排除自重/辅助及 each/total 哑铃含义。1RM使用Epley且≤12次；相对体重使用当次或此前最近体重。Max只读failure组；每次平均RIR至少5条评分（RPE转10−RPE）。这些是有边界的计算，不是完整上游算法。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("身体记录") {
                NavigationLink("体重") { NativeBodyweightView(store: store) }
                NavigationLink("围度与身体成分") { NativeMeasurementsView(store: store) }
                NavigationLink("进度照片") { NativeProgressPhotosView(store: store) }
            }
            Section("训练分布") {
                NavigationLink("肌群平衡、恢复与力量") { NativeRecoveryView(store:store) }
                NavigationLink("探索肌群") { NativeMusclesView(store: store) }
                NavigationLink("动作训练分布") { NativeTrainingDistributionView(store: store, workouts: workouts) }
                NavigationLink("结构平衡参考") { NativeStructuralBalanceView(store: store) }
                NavigationLink("会员卡") { NativeCheckInView(store: store) }
            }
        }.navigationTitle("统计")
        .toolbar { Menu("导出报告",systemImage:"doc.richtext") { Button("图形报告与日期范围") { showGraphReport=true }; Button("当前指标文字PDF") { makeReport() } } }
        .sheet(isPresented:$showGraphReport){NativeGraphicalReportView(store:store)}
        .sheet(isPresented:$showReport) {
            NavigationStack {
                if let reportURL {
                    NativePDFPreview(url:reportURL).navigationTitle("训练报告预览").toolbar {
                        ToolbarItem(placement:.cancellationAction) { Button("完成") { showReport = false } }
                        ToolbarItem(placement:.confirmationAction) { ShareLink(item:reportURL) }
                    }
                }
            }
        }
        .onChange(of: days) { _, _ in if !ids.contains(selectedExercise) { selectedExercise = "" } }
    }
    private func makeReport() {
        let title = metrics.first { $0.0 == metric }?.1 ?? "训练"
        var lines = ["openGym 原生训练报告", "生成：" + dayString(Date()), "范围：" + (days == 0 ? "全部" : "最近 \(days) 天"), "指标：" + title + "（" + metricUnit + "）", "动作：" + (selectedExercise.isEmpty ? "全部" : ExerciseCatalogue.name(selectedExercise,backup:store.backup)), "训练次数：\(workouts.count)", "以下为本机记录计算；简化算法，不是医疗建议。", ""]
        lines += points.map { dayString($0.date) + "  " + $0.series + "  " + String(format:"%.2f",$0.value) + " " + metricUnit }
        lines += ["", "边界：普通组；力量排除辅助/自重与哑铃含义转换。", "1RM：Epley≤12次；RIR：至少5条评分。", "照片和敏感会员卡不包含在本报告。"]
        let renderer = UIGraphicsPDFRenderer(bounds:CGRect(x:0,y:0,width:595,height:842))
        let data = renderer.pdfData { context in
            var y: CGFloat = 50
            context.beginPage()
            for line in lines {
                let text = String(line.prefix(1000)) as NSString
                let attributes: [NSAttributedString.Key:Any] = [.font:UIFont.systemFont(ofSize:12),.foregroundColor:UIColor.black]
                let measured = text.boundingRect(with:CGSize(width:515,height:720),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:attributes,context:nil)
                let height = max(22,ceil(measured.height)+10)
                if y + height > 790 { context.beginPage(); y = 50 }
                text.draw(in:CGRect(x:40,y:y,width:515,height:height),withAttributes:attributes)
                y += height
            }
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("openGym-report-" + UUID().uuidString + ".pdf")
        do { try data.write(to:url,options:.atomic); reportURL = url; showReport = true }
        catch { store.error = "报告保存失败：" + error.localizedDescription }
    }
}

private struct NativePDFPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView { let view = PDFView(); view.autoScales = true; view.document = PDFDocument(url:url); return view }
    func updateUIView(_ view: PDFView, context: Context) { if view.document?.documentURL != url { view.document = PDFDocument(url:url) } }
}

struct NativeBodyweightView: View {
    @ObservedObject var store: TrainingStore
    @State private var editing = false
    @State private var date = Date()
    @State private var value = ""
    @State private var originalDate: String?
    @State private var deletion: String?
    private var rows: [[String: JSONValue]] { bodyRows(store, "bodyweight").sorted { ($0["d"]?.string ?? "") > ($1["d"]?.string ?? "") } }
    var body: some View {
        List {
            if !rows.isEmpty {
                Chart(Array(rows.enumerated()), id: \.offset) { _, row in
                    if let w = row["w"]?.number, let date = parsedDay(row["d"]?.string ?? "") { LineMark(x: .value("日期", date), y: .value("体重", w)) }
                }.frame(height: 190)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                Button { originalDate = row["d"]?.string; date = dayDate(originalDate ?? ""); value = row["w"]?.number.map { String($0) } ?? ""; editing = true } label: {
                    LabeledContent(row["d"]?.string ?? "", value: String(format: "%.1f %@", row["w"]?.number ?? 0, store.backup?.unit ?? "kg"))
                }.swipeActions { Button("删除", role: .destructive) { deletion = row["d"]?.string } }
            }
        }.navigationTitle("体重")
        .toolbar { Button("记录", systemImage: "plus") { originalDate = nil; date = Date(); value = ""; editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack { Form {
                DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
                TextField("体重 (\(store.backup?.unit ?? "kg"))", text: $value).keyboardType(.decimalPad)
            }.navigationTitle(originalDate == nil ? "记录体重" : "编辑体重")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(Double(value).map { !$0.isFinite || $0 <= 0 || $0 > 1000 } ?? true) }
                }
            }
        }.confirmationDialog("删除这次体重记录？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) { let next = rows.filter { $0["d"]?.string != deletion }; if store.perform({ try $0.setValue(key: "bodyweight", value: .array(next.map(JSONValue.object))) }) { deletion = nil } }
        }
    }
    private func save() {
        guard let w = Double(value), w.isFinite, w > 0, w <= 1000 else { return }
        let day = dayString(date)
        guard !rows.contains(where: { $0["d"]?.string == day && day != originalDate }) else { store.error = "该日期已有体重记录，请编辑原记录。"; return }
        var row = rows.first { $0["d"]?.string == originalDate } ?? [:]
        row["d"] = .string(day); row["w"] = .number(w); row["t"] = .number(Date().timeIntervalSince1970 * 1000); row.removeValue(forKey: "src")
        var next = rows.filter { $0["d"]?.string != originalDate }; next.append(row); next.sort { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }
        if store.perform({ try $0.setValue(key: "bodyweight", value: .array(next.map(JSONValue.object))) }) { editing = false }
    }
}

private struct MeasurementField: Identifiable {
    var id: String; var label: String; var unit: String
    static let builtins: [(String,String)] = [("neck","颈围"),("shoulders","肩围"),("chest","胸围"),("waist","腰围"),("hips","臀围"),("abdomen","腹围"),("upperArmLeft","左上臂"),("upperArmRight","右上臂"),("forearmLeft","左前臂"),("forearmRight","右前臂"),("wristLeft","左腕"),("wristRight","右腕"),("thighLeft","左大腿"),("thighRight","右大腿"),("calfLeft","左小腿"),("calfRight","右小腿"),("ankleLeft","左踝"),("ankleRight","右踝"),("bodyFat","体脂")]
}
struct NativeMeasurementsView: View {
    @ObservedObject var store: TrainingStore
    @State private var editing = false
    @State private var managing = false
    @State private var date = Date()
    @State private var originalDate: String?
    @State private var inputs: [String: String] = [:]
    @State private var selected = "waist"
    @State private var deletion: String?
    @State private var customName = ""
    @State private var customUnit = "cm"
    @State private var renameID: String?
    @State private var renameText = ""
    @State private var customDeletion: String?
    private var rows: [[String: JSONValue]] { bodyRows(store, "measurements").sorted { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") } }
    private var fields: [MeasurementField] {
        var result = MeasurementField.builtins.map { MeasurementField(id: $0.0, label: $0.1, unit: $0.0 == "bodyFat" ? "%" : store.backup?.unit == "lb" ? "in" : "cm") }
        for row in bodyRows(store,"customMeasurements") {
            if let id = row["id"]?.string { result.append(MeasurementField(id:"other:"+id,label:row["name"]?.string ?? id,unit:row["unit"]?.string ?? (store.backup?.unit == "lb" ? "in" : "cm"))) }
        }
        for item in rows.flatMap({ $0["other"]?.array?.compactMap(\.object) ?? [] }) {
            if let id = item["id"]?.string, !result.contains(where: { $0.id == "other:"+id }) {
                result.append(MeasurementField(id:"other:"+id,label:item["name"]?.string ?? id,unit:item["unit"]?.string ?? "cm"))
            }
        }
        return result
    }
    private func customEnabled(_ field: MeasurementField) -> Bool {
        guard let definition = bodyRows(store,"customMeasurements").first(where:{ "other:" + ($0["id"]?.string ?? "") == field.id }) else { return false }
        return definition["enabled"]?.bool != false
    }
    private func updateCustom(_ id: String, field: String, value: JSONValue) {
        if field == "unit", !allowedUnits(id).contains(value.string ?? "") { store.error = "已有测量不能改变单位类型。"; return }
        var definitions = bodyRows(store,"customMeasurements")
        guard let index = definitions.firstIndex(where: { $0["id"]?.string == id }) else { store.error = "该自定义指标已移除。"; return }
        definitions[index][field] = value
        _ = store.perform { try $0.setValue(key:"customMeasurements",value:.array(definitions.map(JSONValue.object))) }
    }
    private func allowedUnits(_ id: String) -> [String] {
        func kind(_ unit:String) -> String { ["kg","lb"].contains(unit) ? "mass" : unit == "%" ? "percent" : unit == "none" ? "none" : "length" }
        let fallback = bodyRows(store,"customMeasurements").first { $0["id"]?.string == id }?["unit"]?.string ?? "cm"
        let used = Set(rows.flatMap { $0["other"]?.array?.compactMap(\.object) ?? [] }.filter { $0["id"]?.string == id && $0["value"]?.number != nil }.map { kind($0["unit"]?.string ?? fallback) })
        return ["cm","in","%","kg","lb","none"].filter { unit in used.isEmpty || used.allSatisfy { $0 == kind(unit) } }
    }
    private var enabled: [String] { store.backup?.raw["measurementEnabled"]?.array?.compactMap(\.string) ?? MeasurementField.builtins.map(\.0) }
    private func unitKind(_ unit:String) -> String { ["kg","lb"].contains(unit) ? "mass" : unit == "%" ? "percent" : unit == "none" ? "none" : "length" }
    private func conflicts(_ row: [String:JSONValue]) -> [[String:JSONValue]] {
        (row["other"]?.array?.compactMap(\.object) ?? []).filter { item in
            guard let id = item["id"]?.string, item["value"]?.number != nil, let field = fields.first(where:{$0.id == "other:"+id}) else { return false }
            return unitKind(item["unit"]?.string ?? field.unit) != unitKind(field.unit)
        }
    }
    private func rawValue(_ row: [String: JSONValue], _ field: MeasurementField) -> Double? {
        if field.id.hasPrefix("other:") {
            guard let item = row["other"]?.array?.compactMap(\.object).first(where:{ $0["id"]?.string == String(field.id.dropFirst(6)) }),
                  unitKind(item["unit"]?.string ?? field.unit) == unitKind(field.unit) else { return nil }
            return item["value"]?.number
        }
        return row[field.id]?.number
    }
    private func display(_ n: Double, _ unit: String) -> Double { unit == "in" ? n / 2.54 : unit == "lb" ? n * 2.2046226218 : n }
    var body: some View {
        List {
            Section("趋势") {
                Picker("指标", selection: $selected) { ForEach(fields) { f in Text(f.label).tag(f.id) } }
                if let field = fields.first(where: { $0.id == selected }) {
                    Chart(Array(rows.enumerated()), id: \.offset) { _, row in
                        if let n = rawValue(row, field), let date = parsedDay(row["d"]?.string ?? "") { LineMark(x: .value("日期", date), y: .value(field.unit, display(n, field.unit))) }
                    }.frame(height: 180)
                }
            }
            ForEach(Array(rows.reversed().enumerated()), id: \.offset) { _, row in
                Button { begin(row) } label: {
                    VStack(alignment: .leading) { Text(row["d"]?.string ?? ""); if !conflicts(row).isEmpty { Label("含单位类型冲突值，原样保留，未纳入趋势",systemImage:"exclamationmark.triangle").font(.caption) }; Text(fields.compactMap { f in rawValue(row, f).map { "\(f.label) \(String(format: "%.1f", display($0, f.unit))) \(f.unit)" } }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                }.swipeActions { Button("删除", role: .destructive) { deletion = row["d"]?.string } }
            }
        }.navigationTitle("围度与身体成分")
        .toolbar { Button("管理", systemImage: "slider.horizontal.3") { managing = true }; Button("记录", systemImage: "plus") { begin(nil) } }
        .sheet(isPresented: $editing) {
            NavigationStack { Form {
                DatePicker("日期", selection: $date, in: ...Date(), displayedComponents: .date)
                if let originalDate, let source = rows.first(where:{$0["d"]?.string == originalDate}), !conflicts(source).isEmpty {
                    Section("单位类型冲突 · 只读保留") {
                        ForEach(Array(conflicts(source).enumerated()),id:\.offset) { _,item in
                            Text((item["name"]?.string ?? "历史值") + ": 原始 value=" + String(item["value"]?.number ?? 0) + " [unit 标记 " + (item["unit"]?.string ?? "未知") + "]")
                        }
                        Text("历史值单位类型与当前定义冲突，不会显示成当前单位，也不会重写；请保留原备份后在原应用核实。") .font(.caption)
                    }
                }
                ForEach(fields.filter { field in
                    let source = rows.first {$0["d"]?.string == originalDate} ?? [:]
                    let conflicting = conflicts(source).contains { "other:" + ($0["id"]?.string ?? "") == field.id }
                    return !conflicting && (enabled.contains(field.id) || customEnabled(field) || !(inputs[field.id] ?? "").isEmpty)
                }) { f in
                    HStack { Text(f.label); TextField(f.unit, text: Binding(get: { inputs[f.id] ?? "" }, set: { inputs[f.id] = $0 })).keyboardType(.decimalPad).multilineTextAlignment(.trailing); Text(f.unit == "none" ? "" : f.unit).foregroundStyle(.secondary) }
                }
            }.navigationTitle("记录测量").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save) }
            } }
        }
        .sheet(isPresented: $managing) {
            NavigationStack { Form {
                Section("显示指标") { ForEach(fields.filter { !$0.id.hasPrefix("other:") }) { f in Toggle(f.label, isOn: Binding(get: { enabled.contains(f.id) }, set: { on in var next = enabled.filter { $0 != f.id }; if on { next.append(f.id) }; _ = store.perform { try $0.setValue(key: "measurementEnabled", value: .array(next.map(JSONValue.string))) } })) } }
                Section("新增自定义指标") {
                    TextField("名称", text: $customName)
                    Picker("单位", selection: $customUnit) { ForEach(["cm","in","%","kg","lb","none"], id: \.self) { Text($0).tag($0) } }
                    Button("添加") { addCustom() }.disabled(customName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section("已有自定义指标") {
                    ForEach(Array(bodyRows(store,"customMeasurements").enumerated()),id:\.offset) { _,definition in
                        if let id = definition["id"]?.string {
                            VStack(alignment:.leading) {
                                Toggle(definition["name"]?.string ?? id,isOn:Binding(get:{definition["enabled"]?.bool != false},set:{ updateCustom(id,field:"enabled",value:.bool($0)) }))
                                Picker("显示单位",selection:Binding(get:{definition["unit"]?.string ?? "cm"},set:{ updateCustom(id,field:"unit",value:.string($0)) })) {
                                    ForEach(allowedUnits(id),id:\.self) { Text($0).tag($0) }
                                }
                                HStack {
                                    Button("重命名") { renameID = id; renameText = definition["name"]?.string ?? "" }
                                    Button("删除定义",role:.destructive) { customDeletion = id }
                                }.buttonStyle(.borderless)
                            }
                        }
                    }
                    Text("已有值以原始类型保存，只允许同类型单位转换。删除定义不会删除历史值，旧记录仍可查看和编辑。") .font(.caption)
                }
            }.navigationTitle("测量选项").toolbar { Button("完成") { managing = false } }
                .alert("重命名指标",isPresented:Binding(get:{renameID != nil},set:{if !$0 { renameID = nil }})) {
                    TextField("名称",text:$renameText)
                    Button("取消",role:.cancel) { renameID = nil }
                    Button("保存") {
                        let name = renameText.trimmingCharacters(in:.whitespacesAndNewlines)
                        guard let id = renameID, !name.isEmpty, name.count <= 60 else { store.error = "名称为空或过长。"; return }
                        guard !fields.contains(where:{ $0.id != "other:"+id && $0.label.caseInsensitiveCompare(name) == .orderedSame }) else { store.error = "名称已存在。"; return }
                        updateCustom(id,field:"name",value:.string(name)); renameID = nil
                    }
                }
                .confirmationDialog("仅删除指标定义？历史值会保留。",isPresented:Binding(get:{customDeletion != nil},set:{if !$0 {customDeletion = nil}}),titleVisibility:.visible) {
                    Button("删除定义",role:.destructive) {
                        let next = bodyRows(store,"customMeasurements").filter { $0["id"]?.string != customDeletion }
                        if store.perform({try $0.setValue(key:"customMeasurements",value:.array(next.map(JSONValue.object)))}) {customDeletion = nil}
                    }
                }
            }
        }
        .confirmationDialog("删除这一天的测量？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })) {
            Button("删除", role: .destructive) { if store.perform({ try $0.setValue(key: "measurements", value: .array(rows.filter { $0["d"]?.string != deletion }.map(JSONValue.object))) }) { deletion = nil } }
        }
    }
    private func begin(_ row: [String: JSONValue]?) {
        originalDate = row?["d"]?.string; date = originalDate.map(dayDate) ?? Date(); inputs = [:]
        if let row { for field in fields { if let n = rawValue(row, field) { inputs[field.id] = String(display(n, field.unit)) } } }; editing = true
    }
    private func save() {
        let day = dayString(date)
        guard !rows.contains(where: { $0["d"]?.string == day && day != originalDate }) else { store.error = "当天已有测量，请编辑原记录。"; return }
        var row = rows.first { $0["d"]?.string == originalDate } ?? [:]
        var others = row["other"]?.array?.compactMap(\.object) ?? []
        var count = 0
        for field in fields {
            if field.id.hasPrefix("other:"), let old = others.first(where:{$0["id"]?.string == String(field.id.dropFirst(6))}),
               unitKind(old["unit"]?.string ?? field.unit) != unitKind(field.unit) {
                if old["value"]?.number != nil { count += 1 }; continue
            }
            let text = (inputs[field.id] ?? "").trimmingCharacters(in: .whitespaces)
            var value: JSONValue = .null
            if !text.isEmpty {
                guard let n = Double(text), n.isFinite, n >= 0, n <= 100_000, (field.unit != "%" || n <= 100), (n > 0 || ["%","none"].contains(field.unit)) else { store.error = "\(field.label) 的数值无效。"; return }
                value = .number(field.unit == "in" ? n * 2.54 : field.unit == "lb" ? n / 2.2046226218 : n); count += 1
            }
            if field.id.hasPrefix("other:") {
                let id = String(field.id.dropFirst(6)); var item = others.first { $0["id"]?.string == id } ?? [:]; item["id"] = .string(id); item["name"] = .string(field.label); item["unit"] = .string(field.unit); item["value"] = value
                others.removeAll { $0["id"]?.string == id }; others.append(item)
            } else { row[field.id] = value }
        }
        guard count > 0 else { store.error = "至少输入一项测量。"; return }
        row["d"] = .string(day); row["t"] = .number(Date().timeIntervalSince1970 * 1000); row["other"] = .array(others.map(JSONValue.object))
        var next = rows.filter { $0["d"]?.string != originalDate }; next.append(row)
        if store.perform({ try $0.setValue(key: "measurements", value: .array(next.map(JSONValue.object))) }) { editing = false }
    }
    private func addCustom() {
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 60, !fields.contains(where: { $0.label.caseInsensitiveCompare(name) == .orderedSame }) else { store.error = "指标名称为空、过长或已存在。"; return }
        var list = bodyRows(store, "customMeasurements"); list.append(["id": .string(UUID().uuidString), "name": .string(name), "unit": .string(customUnit), "enabled": .bool(true)])
        if store.perform({ try $0.setValue(key: "customMeasurements", value: .array(list.map(JSONValue.object))) }) { customName = "" }
    }
}

struct NativeProgressPhotosView: View {
    @ObservedObject var store: TrainingStore
    @State private var picks: [PhotosPickerItem] = []
    @State private var date = Date()
    @State private var busy = false
    @State private var visible = false
    @State private var operation: Task<Void, Never>?
    @State private var operationID = UUID()
    @State private var selected: [String] = []
    @State private var comparing = false
    @State private var compareFraction = 0.5
    @State private var deletion: String?
    private var indexIssue: String? { do { _ = try ProgressPhotoIndex.validated(store.backup?.raw["nativeProgressPhotos"]); return nil } catch { return error.localizedDescription } }
    private var rows: [[String: JSONValue]] { ((try? ProgressPhotoIndex.validated(store.backup?.raw["nativeProgressPhotos"])) ?? []).sorted { ($0["d"]?.string ?? "") > ($1["d"]?.string ?? "") } }
    private func root() throws -> URL {
        var base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("OpenGymNative/photos", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var policy = URLResourceValues(); policy.isExcludedFromBackup = true
        try base.setResourceValues(policy)
        return base
    }
    private var trashFiles: [URL] {
        guard indexIssue == nil, let directory = try? root(), let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        let referenced = Set(rows.compactMap { $0["id"]?.string })
        return files.filter { $0.pathExtension == "trash" && UUID(uuidString: $0.deletingPathExtension().lastPathComponent) != nil && !referenced.contains($0.deletingPathExtension().lastPathComponent) }
    }
    private func image(_ row: [String: JSONValue]) -> UIImage? {
        guard let id = row["id"]?.string, UUID(uuidString: id) != nil, let path = try? root().appendingPathComponent(id + ".jpg") else { return nil }
        return UIImage(contentsOfFile: path.path)
    }
    var body: some View {
        List {
            Section {
                if let indexIssue { Text(indexIssue).foregroundStyle(.orange) }
                DatePicker("照片日期", selection: $date, in: ...Date(), displayedComponents: .date)
                PhotosPicker(selection: $picks, maxSelectionCount: 8, matching: .images) { Label(busy ? "正在保存…" : "选择照片", systemImage: "photo.badge.plus") }.disabled(busy || indexIssue != nil)
                Text("照片保存在本机并排除系统备份；迁移须另行保留照片目录。JSON 备份不含图片字节；原 openGym 服务器照片暂不下载。本地新照片使用独立 nativeProgressPhotos 索引，不覆盖旧媒体。") .font(.caption).foregroundStyle(.secondary)
                if selected.count == 2 { Button("对比所选两张") { comparing = true } }
                if !trashFiles.isEmpty {
                    Button("重试清理 \(trashFiles.count) 个待删除文件") {
                        do { for file in trashFiles { try FileManager.default.removeItem(at: file) }; store.reload() }
                        catch { store.error = "仍有待删除照片文件：" + error.localizedDescription }
                    }
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let id = row["id"]?.string ?? ""
                Button {
                    if selected.contains(id) { selected.removeAll { $0 == id } } else if selected.count < 2 { selected.append(id) }
                } label: {
                    HStack {
                        if let photo = image(row) { Image(uiImage: photo).resizable().scaledToFit().frame(height: 160) }
                        else { Label("本机图片缺失", systemImage: "photo.badge.exclamationmark") }
                        VStack { Text(row["d"]?.string ?? ""); if selected.contains(id) { Image(systemName: "checkmark.circle.fill") } }
                    }
                }.swipeActions { Button("删除", role: .destructive) { deletion = id } }
            }
        }.navigationTitle("进度照片")
        .onAppear { visible = true }
        .onDisappear { visible = false; operationID = UUID(); operation?.cancel(); operation = nil; busy = false; picks = [] }
        .onChange(of: picks) { _, values in
            guard !values.isEmpty else { return }
            operation?.cancel(); let ticket = UUID(); operationID = ticket; busy = true
            let chosenDate = date; let snapshot = store.backup; let repository = store.repository
            operation = Task { await save(values, date: chosenDate, ticket: ticket, snapshot: snapshot, repository: repository) }
        }
        .sheet(isPresented: $comparing) {
            NavigationStack { ScrollView {
                if selected.count == 2,
                   let a = rows.first(where: { $0["id"]?.string == selected[0] }),
                   let b = rows.first(where: { $0["id"]?.string == selected[1] }),
                   let before = image(a), let after = image(b) {
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Image(uiImage: after).resizable().scaledToFit().frame(width: geometry.size.width, height: geometry.size.height)
                            Image(uiImage: before).resizable().scaledToFit().frame(width: geometry.size.width, height: geometry.size.height)
                                .mask(alignment: .leading) { Rectangle().frame(width: geometry.size.width * compareFraction) }
                            Rectangle().fill(.white).frame(width: 2).offset(x: geometry.size.width * compareFraction)
                        }.clipped()
                    }.frame(height: 420)
                    Slider(value: $compareFraction, in: 0...1).padding().accessibilityLabel("前后照片分界")
                    Text("拖动滑块对比。图片保持比例，不自动对齐身体位置。").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(selected, id: \.self) { id in
                    if let row = rows.first(where: { $0["id"]?.string == id }), let photo = image(row) {
                        VStack { Text(row["d"]?.string ?? "").font(.headline); Image(uiImage: photo).resizable().scaledToFit() }.padding()
                    }
                }
            }.navigationTitle("前后对比").toolbar { Button("完成") { comparing = false } } }
        }
        .confirmationDialog("永久删除这张本机照片？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })) {
            Button("删除", role: .destructive) {
                guard indexIssue == nil, let id = deletion, UUID(uuidString: id) != nil else { return }
                do {
                    let path = try root().appendingPathComponent(id + ".jpg")
                    let trash = try root().appendingPathComponent(id + ".trash")
                    let hadFile = FileManager.default.fileExists(atPath: path.path)
                    if hadFile { try FileManager.default.moveItem(at: path, to: trash) }
                    if store.perform({ try $0.setValue(key: "nativeProgressPhotos", value: .array(rows.filter { $0["id"]?.string != id }.map(JSONValue.object))) }) {
                        selected.removeAll { $0 == id }; deletion = nil
                        if hadFile {
                            do { try FileManager.default.removeItem(at: trash) }
                            catch { store.error = "照片索引已移除，但文件清理失败。请使用重试清理按钮：" + trash.lastPathComponent }
                        }
                    } else if hadFile {
                        do { try FileManager.default.moveItem(at: trash, to: path) }
                        catch { store.error = "删除未完成且图片回滚失败。文件保留于 " + trash.path + "；不要清理该文件，请先恢复。" }
                    }
                } catch { store.error = "图片未删除，索引保留，可重试：" + error.localizedDescription }
            }
        }
    }
    @MainActor private func save(_ items: [PhotosPickerItem], date: Date, ticket: UUID, snapshot: OpenGymBackup?, repository: WorkoutRepository?) async {
        defer { if operationID == ticket { busy = false; picks = [] } }
        var expectedBackup = snapshot
        let expectedRepository = repository
        for item in items {
            do {
                guard let selected = try await item.loadTransferable(type: NativeSelectedPhoto.self) else { throw GymError.invalidInput("图片读取失败") }
                try Task.checkCancellation()
                guard indexIssue == nil, visible, operationID == ticket, store.ready, store.repository === expectedRepository,
                      store.backup == expectedBackup else { throw GymError.invalidInput("页面或训练数据已改变，剩余照片未保存；已完成的照片保留") }
                let data = try NativePhotoCodec.jpeg(selected.data)
                try Task.checkCancellation()
                // No suspension between validating the snapshot and committing one image/index pair.
                let id = UUID().uuidString; let path = try root().appendingPathComponent(id + ".jpg"); try data.write(to: path, options: .atomic)
                var next = rows; next.append(["id": .string(id), "d": .string(dayString(date)), "format": .string("jpeg")])
                if !store.perform({ try $0.setValue(key: "nativeProgressPhotos", value: .array(next.map(JSONValue.object))) }) {
                    do { try FileManager.default.removeItem(at: path) }
                    catch { store.error = "记录保存失败且图片清理失败：" + path.lastPathComponent + "。请保留此提示，文件仍在本机。" }
                    return
                }
                expectedBackup = store.backup
            } catch { if !Task.isCancelled, visible, operationID == ticket { store.error = error.localizedDescription }; return }
        }
    }
}

struct NativeCheckInView: View {
    @ObservedObject var store: TrainingStore
    @State private var pick: PhotosPickerItem?
    @State private var label = ""
    @State private var value = ""
    @State private var editingID: String?
    @State private var format = "qrcode"
    @State private var scanSession = UUID()
    @State private var scanning = false
    @State private var editing = false
    @State private var busy = false
    @State private var deletion: String?
    private var cards: [[String: JSONValue]] { bodyRows(store, "gymCards") }
    private func barcode(_ text: String, format: String) -> UIImage? {
        guard !text.isEmpty, text.utf8.count <= 4096 else { return nil }
        let normalized = format.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let output: CIImage?
        switch normalized {
        case "qr", "qrcode":
            let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8); output = filter.outputImage
        case "code128":
            guard let data = text.data(using:.ascii) else { return nil }
            let filter = CIFilter.code128BarcodeGenerator(); filter.message = data; filter.quietSpace = 10; filter.barcodeHeight = 60; output = filter.outputImage
        case "pdf417":
            guard let data = text.data(using:.isoLatin1) else { return nil }
            let filter = CIFilter.pdf417BarcodeGenerator(); filter.message = data; output = filter.outputImage
        case "aztec":
            guard let data = text.data(using:.isoLatin1) else { return nil }
            let filter = CIFilter.aztecCodeGenerator(); filter.message = data; output = filter.outputImage
        default: return nil
        }
        guard let output, output.extent.width.isFinite, output.extent.height.isFinite,
              output.extent.width > 0, output.extent.height > 0 else { return nil }
        let scale = max(1,min(8,floor(1600 / max(output.extent.width,output.extent.height))))
        guard output.extent.width <= 4096, output.extent.height <= 4096 else { return nil }
        let raster = output.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
        guard let cg = CIContext().createCGImage(raster,from:raster.extent) else { return nil }; return UIImage(cgImage:cg)
    }
    var body: some View {
        List {
            Section { Text("保存原代码内容、名称及格式，不保存原会员卡照片。支持QR、Code128（ASCII）、PDF417/Aztec（Latin-1）原格式显示；EAN/UPC等不伪转QR。扫码新增仍限上游支持的QR；任何门禁可用性需真机验证。") .font(.caption).foregroundStyle(.secondary) }
            ForEach(Array(cards.enumerated()), id: \.offset) { index, card in
                VStack(alignment: .leading) {
                    Text(card["label"]?.string ?? "会员卡").font(.headline)
                    if let image = barcode(card["value"]?.string ?? "",format:card["fmt"]?.string ?? "qrcode") { Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxHeight: 260).padding().background(.white) }
                    else { Label("此条码类型/编码暂不支持显示，不会转换为二维码", systemImage: "exclamationmark.triangle") }
                    Text("格式：" + (card["fmt"]?.string ?? "qrcode")).font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("使用此卡") { _ = store.perform { try $0.setValue(key: "lastGymCardId", value: card["id"] ?? .null) } }
                        Button("编辑") { scanSession = UUID(); editingID = card["id"]?.string; format = card["fmt"]?.string ?? "qrcode"; label = card["label"]?.string ?? ""; value = card["value"]?.string ?? ""; editing = true }
                        Button("上移") { move(index, -1) }.disabled(index == 0)
                        Button("下移") { move(index, 1) }.disabled(index == cards.count - 1)
                    }.buttonStyle(.borderless)
                    if store.backup?.raw["lastGymCardId"] == card["id"] { Label("上次使用", systemImage: "checkmark.circle").font(.caption) }
                }.swipeActions { Button("删除", role: .destructive) { deletion = card["id"]?.string } }
            }
        }.navigationTitle("会员卡")
        .toolbar { Button("添加", systemImage: "plus") { scanSession = UUID(); editingID = nil; format = "qrcode"; value = ""; label = ""; editing = true } }
        .sheet(isPresented: $editing) {
            NavigationStack { Form {
                TextField("会员卡名称", text: $label)
                PhotosPicker(selection: $pick, matching: .images) { Text(busy ? "正在识别…" : "从照片识别二维码") }.disabled(busy)
                Button("相机扫描二维码", systemImage: "camera") { Task { await openCamera() } }.disabled(busy)
                if let image = barcode(value,format:format), !value.isEmpty { Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(height: 200).padding().background(.white) }
                Text("不允许手输代码，避免错误门禁码。相机不可用或未获授权时，仍可从照片识别。") .font(.caption)
            }.fullScreenCover(isPresented: $scanning) {
                NavigationStack {
                    NativeQRScanner(onFound: { found in
                        guard editing, scanning else { return }; value = found; format = "qrcode"; scanning = false
                    }, onError: { message in store.error = message; scanning = false })
                    .navigationTitle("扫描二维码")
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { scanning = false } } }
                }
            }.navigationTitle(editingID == nil ? "添加会员卡" : "编辑会员卡").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editing = false; pick = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("保存", action: save).disabled(value.isEmpty || busy) }
            } }
        }.onChange(of: editing) { _, open in if !open { scanSession = UUID(); scanning = false } }
        .onChange(of: pick) { _, item in Task { await scan(item) } }
        .confirmationDialog("删除这张会员卡？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } })) {
            Button("删除", role: .destructive) { if store.perform({ try $0.setValue(key: "gymCards", value: .array(cards.filter { $0["id"]?.string != deletion }.map(JSONValue.object))) }) { deletion = nil } }
        }
    }
    private func move(_ index: Int, _ amount: Int) { var next = cards; next.swapAt(index, index + amount); _ = store.perform { try $0.setValue(key: "gymCards", value: .array(next.map(JSONValue.object))) } }
    private func save() {
        let id = editingID ?? UUID().uuidString
        guard editingID == nil || cards.contains(where: { $0["id"]?.string == id }) else { store.error = "此会员卡已被移除。"; return }
        var card = cards.first { $0["id"]?.string == id } ?? [:]; card["id"] = .string(id); card["label"] = .string(label.isEmpty ? "会员卡" : label); card["value"] = .string(value); card["fmt"] = .string(format)
        var next = cards
        if let index = next.firstIndex(where: { $0["id"]?.string == id }) { next[index] = card } else { next.append(card) }
        if store.perform({ try $0.setValue(key: "gymCards", value: .array(next.map(JSONValue.object))) }) { editing = false; pick = nil }
    }
    @MainActor private func openCamera() async {
        let session = scanSession
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil else { store.error = "此构建未配置相机用途说明，请先补齐 Info.plist；可从照片识别。"; return }
        guard DataScannerViewController.isSupported else { store.error = "此设备不支持实时识码，可从照片识别。"; return }
        let permitted: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: permitted = true
        case .notDetermined: permitted = await AVCaptureDevice.requestAccess(for: .video)
        default: permitted = false
        }
        guard editing, session == scanSession else { return }
        guard permitted, DataScannerViewController.isAvailable else { store.error = "相机未获授权或暂不可用。可到系统设置修改权限，也可从照片识别。"; return }
        scanning = true
    }
    @MainActor private func scan(_ item: PhotosPickerItem?) async {
        guard let item, !busy else { return }; let session = scanSession; busy = true; defer { busy = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self), data.count <= 30 * 1024 * 1024 else { throw GymError.invalidInput("图片超过限制") }
            let request = VNDetectBarcodesRequest(); request.symbologies = [.qr]
            try VNImageRequestHandler(data: data).perform([request])
            guard let found = request.results?.compactMap(\.payloadStringValue).first, !found.isEmpty else { throw GymError.invalidInput("未识别到二维码") }
            guard editing, session == scanSession else { return }; value = found; format = "qrcode"
        } catch { if editing, session == scanSession { store.error = error.localizedDescription } }
    }
}

struct NativeTrainingDistributionView: View {
    @ObservedObject var store: TrainingStore
    var workouts: [Workout]
    @State private var muscle = "全部"
    private var catalogue: [[String: JSONValue]] { ExerciseCatalogue.exercises(backup: store.backup) }
    private var muscles: [String] { Array(Set(catalogue.compactMap { $0["tg"]?.string })).sorted() }
    private var counts: [(id: String, count: Int)] {
        var result: [String: Int] = [:]
        for entry in workouts.flatMap(\.entries) {
            if muscle != "全部", catalogue.first(where: { $0["id"]?.string == entry.id })?["tg"]?.string != muscle { continue }
            result[entry.id, default: 0] += entry.sets.filter { $0.hasCompletedWork && !$0.isWarmup }.count
        }
        return result.map { (id: $0.key, count: $0.value) }.sorted { $0.count > $1.count }
    }
    var body: some View {
        List {
            Picker("目标肌肉", selection: $muscle) { Text("全部").tag("全部"); ForEach(muscles, id: \.self) { Text($0).tag($0) } }
            Text("按动作主要目标肌肉筛选已完成工作组。没有将次要肌肉权重、疲劳/恢复模型或计划量伪装成简单计数。") .font(.caption).foregroundStyle(.secondary)
            Chart(Array(counts.prefix(15)), id: \.id) { row in BarMark(x: .value("组数", row.count), y: .value("动作", ExerciseCatalogue.name(row.id, backup: store.backup))) }.frame(height: max(140, CGFloat(min(counts.count, 15)) * 35))
            ForEach(counts, id: \.id) { row in LabeledContent(ExerciseCatalogue.name(row.id, backup: store.backup), value: "\(row.count) 组") }
            if muscle != "全部" {
                Section("训练该肌肉的动作") {
                    ForEach(Array(catalogue.filter { $0["tg"]?.string == muscle }.prefix(100).enumerated()), id: \.offset) { _, ex in
                        VStack(alignment: .leading) { Text(ex["n"]?.string ?? ""); Text(ex["eq"]?.string ?? "").font(.caption).foregroundStyle(.secondary) }
                    }
                    Text("显示最多100项；完整搜索和添加例程请到动作库。") .font(.caption)
                }
            }
        }.navigationTitle("动作与肌肉")
    }
}

struct NativeStructuralBalanceView: View {
    @ObservedObject var store: TrainingStore
    @State private var editingRole: String?
    @State private var replacement = ""
    private var templates: [[String: JSONValue]] { NativeBalanceTables.values }
    private var selected: String { store.backup?.raw["balanceTemplate"]?.string ?? "poliquin" }
    private var template: [String: JSONValue] { templates.first { $0["id"]?.string == selected } ?? templates.first ?? [:] }
    private var roles: [[String: JSONValue]] { template["roles"]?.array?.compactMap(\.object) ?? [] }
    private func key(_ role: [String: JSONValue]) -> String { (template["id"]?.string ?? "") + ":" + (role["id"]?.string ?? "") }
    private func ids(_ role: [String: JSONValue]) -> [String] {
        let value = store.backup?.raw["balanceOverrides"]?.object?[key(role)]
        let override = value?.string ?? value?.object?["id"]?.string
        if let override, !override.isEmpty { return [override] }
        return role["exerciseIds"]?.array?.compactMap(\.string) ?? []
    }
    private func best(_ role: [String: JSONValue]) -> Double? {
        let mode = role["evaluationMode"]?.string ?? ""
        let exercises = ids(role)
        let catalog = ExerciseCatalogue.exercises(backup: store.backup)
        var values: [Double] = []
        for entry in (store.backup?.workouts ?? []).flatMap(\.entries) where exercises.contains(entry.id) {
            let ex = catalog.first { $0["id"]?.string == entry.id }
            // No estimate when load semantics need body-mass, assistance, per-side or belt handling.
            let equipment = ex?["eq"]?.string ?? ""
            let name = (ex?["n"]?.string ?? "").lowercased()
            guard entry.raw["target"]?.object?["dbLoad"] == nil || entry.raw["target"]?.object?["dbLoad"]?.string == "as" else { continue }
            guard entry.isEditable, !name.contains("assisted"), ex?["assisted"]?.bool != true, entry.raw["assisted"]?.bool != true, entry.raw["target"]?.object?["assisted"]?.bool != true else { continue }
            if mode != "rep-count" {
                guard ["barbell", "dumbbell", "cable", "kettlebell", "ez barbell", "smith machine"].contains(equipment), entry.raw["bodyweight"]?.bool != true, entry.raw["target"]?.object?["bodyweight"]?.bool != true else { continue }
            }
            for row in entry.sets where row.done && !row.isWarmup {
                guard let reps = row.reps, reps > 0 else { continue }
                if mode == "rep-count" { values.append(Double(reps)); continue }
                guard let weight = row.weight, weight > 0 else { continue }
                let kg = store.backup?.unit == "lb" ? weight / 2.2046226218 : weight
                let targetReps = role["reps"]?.number ?? 1
                if mode == "bodyweight-ratio", targetReps > 1 {
                    values.append(Double(reps) >= targetReps ? kg : (reps == 1 ? kg : kg * (1 + Double(reps) / 30)) / (1 + targetReps / 30))
                } else if reps <= 12 { values.append(reps == 1 ? kg : kg * (1 + Double(reps) / 30)) }
            }
        }
        return values.max()
    }
    private func result(_ role: [String: JSONValue]) -> String {
        guard let current = best(role) else { return "无可安全计算的普通组数据" }
        let mode = role["evaluationMode"]?.string ?? ""
        let female = store.backup?.raw["body"]?.string == "female"
        let target = (female ? role[mode == "rep-count" ? "repsTargetFemale" : "targetPctFemale"]?.number : nil) ?? role[mode == "rep-count" ? "repsTarget" : "targetPct"]?.number ?? 0
        if mode == "rep-count" { return String(format: "%.0f / %.0f 次", current, target) }
        var anchor: Double?
        if mode == "bodyweight-ratio" {
            if let w = bodyRows(store, "bodyweight").sorted(by: { ($0["d"]?.string ?? "") < ($1["d"]?.string ?? "") }).last?["w"]?.number { anchor = store.backup?.unit == "lb" ? w / 2.2046226218 : w }
        } else if let id = role["anchorRoleId"]?.string, let reference = roles.first(where: { $0["id"]?.string == id }) { anchor = best(reference) }
        else { anchor = current }
        guard let anchor, anchor > 0 else { return "缺少基准动作或体重" }
        return String(format: "估算 %.1f%% / 参考 %.0f%%", current / anchor * 100, target)
    }
    var body: some View {
        List {
            Picker("参考表", selection: Binding(get: { selected }, set: { value in _ = store.perform { try $0.setValue(key: "balanceTemplate", value: .string(value)) } })) {
                ForEach(Array(templates.enumerated()), id: \.offset) { _, template in Text(template["label"]?.string ?? "").tag(template["id"]?.string ?? "") }
            }
            Text("沿用上游公开参考表，当前只估算支持的普通组；不对自重负重、辅助器械、单侧组做错误评分。不提供诊断或损伤风险判断，非上游完整算法。") .font(.caption).foregroundStyle(.secondary)
            ForEach(Array(roles.enumerated()), id: \.offset) { _, role in
                VStack(alignment: .leading, spacing: 8) {
                    Text(role["label"]?.string ?? "").font(.headline)
                    Text(ids(role).map { ExerciseCatalogue.name($0, backup: store.backup) }.joined(separator: " / ")).font(.caption)
                    Text(result(role)).monospacedDigit()
                    HStack {
                        Button("更换动作") { editingRole = key(role); replacement = ids(role).first ?? "" }
                        Button("恢复默认") { setOverride(key(role), nil) }
                    }.buttonStyle(.borderless)
                }
            }
        }.navigationTitle("结构平衡参考")
        .sheet(isPresented: Binding(get: { editingRole != nil }, set: { if !$0 { editingRole = nil } })) {
            NavigationStack { Form {
                Picker("动作", selection: $replacement) { ForEach(Array(ExerciseCatalogue.exercises(backup: store.backup).enumerated()), id: \.offset) { _, ex in Text(ex["n"]?.string ?? "").tag(ex["id"]?.string ?? "") } }
            }.navigationTitle("选择参考动作").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { editingRole = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { if let key = editingRole { setOverride(key, replacement) }; editingRole = nil }.disabled(replacement.isEmpty) }
            } }
        }
    }
    private func setOverride(_ key: String, _ id: String?) {
        var values = store.backup?.raw["balanceOverrides"]?.object ?? [:]
        values[key] = .object(["id": id.map(JSONValue.string) ?? .null, "_ts": .number(Date().timeIntervalSince1970 * 1000)])
        _ = store.perform { try $0.setValue(key: "balanceOverrides", value: .object(values)) }
    }
}

private enum NativeBalanceTables {
 static let values: [[String: JSONValue]] = (try? JSONDecoder().decode(JSONValue.self, from: Data(#"[{"id":"poliquin","label":"Poliquin","roles":[{"id":"narrowBench","label":"Close-grip bench press (anchor)","evaluationMode":"load-ratio","exerciseIds":["0030","1719"],"targetPct":100},{"id":"inclineBench","label":"Incline bench press","evaluationMode":"load-ratio","anchorRoleId":"narrowBench","exerciseIds":["0047"],"targetPct":91},{"id":"dips","label":"Dips (bodyweight + load)","evaluationMode":"load-ratio","anchorRoleId":"narrowBench","exerciseIds":["0251"],"targetPct":117},{"id":"supinePullups","label":"Supine pull-ups (bodyweight + load)","evaluationMode":"load-ratio","anchorRoleId":"narrowBench","exerciseIds":["0652","0841"],"targetPct":87},{"id":"barbellCurl","label":"Standing barbell curl","evaluationMode":"load-ratio","anchorRoleId":"narrowBench","exerciseIds":["0031"],"targetPct":40},{"id":"highBarSquat","label":"High-bar back squat (anchor)","evaluationMode":"load-ratio","exerciseIds":["1436","0043"],"targetPct":100},{"id":"frontSquat","label":"Front squat","evaluationMode":"load-ratio","anchorRoleId":"highBarSquat","exerciseIds":["0042"],"targetPct":85},{"id":"deadlift","label":"Deadlift","evaluationMode":"load-ratio","anchorRoleId":"highBarSquat","exerciseIds":["0032"],"targetPct":125},{"id":"powerClean","label":"Power clean","evaluationMode":"load-ratio","anchorRoleId":"highBarSquat","exerciseIds":["0648"],"targetPct":61}]},{"id":"thibaudeauPowerlifting","label":"Thibaudeau (Powerlifting)","roles":[{"id":"squat","label":"Squat (anchor)","evaluationMode":"load-ratio","exerciseIds":["0043","1436"],"targetPct":100},{"id":"bench","label":"Bench press","evaluationMode":"load-ratio","anchorRoleId":"squat","exerciseIds":["0025"],"targetPct":75},{"id":"deadlift","label":"Deadlift","evaluationMode":"load-ratio","anchorRoleId":"squat","exerciseIds":["0032"],"targetPct":120},{"id":"militaryPress","label":"Military press","evaluationMode":"load-ratio","anchorRoleId":"squat","exerciseIds":["0091","1456","1457","0086"],"targetPct":45}]},{"id":"atg","label":"ATG","roles":[{"id":"romanianDeadlift","label":"Romanian deadlift (12 reps)","evaluationMode":"bodyweight-ratio","exerciseIds":["0085"],"targetPct":100,"targetPctFemale":80,"reps":12},{"id":"goodMorning","label":"Seated good morning (10 reps)","evaluationMode":"bodyweight-ratio","exerciseIds":["0090"],"targetPct":66,"targetPctFemale":40,"reps":10},{"id":"stepUp","label":"Poliquin step-up (15 reps)","evaluationMode":"bodyweight-ratio","exerciseIds":["0114","0431"],"targetPct":50,"targetPctFemale":40,"reps":15},{"id":"nordicCurl","label":"Nordic curl (1 rep)","evaluationMode":"rep-count","exerciseIds":["3193"],"repsTarget":1},{"id":"pullups","label":"Pull-ups (10 reps, bodyweight)","evaluationMode":"rep-count","exerciseIds":["0652"],"repsTarget":10,"repsTargetFemale":1},{"id":"atgDips","label":"Dips (10 reps, bodyweight)","evaluationMode":"rep-count","exerciseIds":["0251"],"repsTarget":10},{"id":"inclineDbPress","label":"Incline DB press (each hand, 8 reps)","evaluationMode":"bodyweight-ratio","exerciseIds":["0314","3545"],"targetPct":40,"targetPctFemale":20,"reps":8},{"id":"dbShoulderPress","label":"DB shoulder press (each hand, 8 reps)","evaluationMode":"bodyweight-ratio","exerciseIds":["0405","0404","0361","0360"],"targetPct":33,"targetPctFemale":15,"reps":8}]}]"#.utf8)).array?.compactMap(\.object)) ?? []
}

private struct MuscleRegion: Identifiable {
    let id: String; let label: String; let x: Double; let y: Double; let width: Double; let height: Double; let back: Bool
    static let all: [Self] = [
        .init(id:"trapezius",label:"斜方肌",x:0.5,y:0.23,width:0.25,height:0.08,back:true),
        .init(id:"deltoids",label:"肩",x:0.24,y:0.29,width:0.13,height:0.10,back:false),
        .init(id:"chest",label:"胸",x:0.5,y:0.31,width:0.33,height:0.10,back:false),
        .init(id:"upper-back",label:"上背",x:0.5,y:0.34,width:0.32,height:0.14,back:true),
        .init(id:"serratus",label:"前锯肌",x:0.70,y:0.39,width:0.11,height:0.10,back:false),
        .init(id:"biceps",label:"肱二",x:0.22,y:0.41,width:0.12,height:0.12,back:false),
        .init(id:"triceps",label:"肱三",x:0.22,y:0.41,width:0.12,height:0.12,back:true),
        .init(id:"forearm",label:"前臂",x:0.15,y:0.55,width:0.10,height:0.12,back:false),
        .init(id:"abs",label:"腹肌",x:0.50,y:0.46,width:0.20,height:0.17,back:false),
        .init(id:"obliques",label:"腹斜",x:0.31,y:0.47,width:0.12,height:0.14,back:false),
        .init(id:"lower-back",label:"下背",x:0.50,y:0.48,width:0.25,height:0.13,back:true),
        .init(id:"gluteal",label:"臀",x:0.50,y:0.60,width:0.34,height:0.11,back:true),
        .init(id:"quadriceps",label:"股四头",x:0.35,y:0.69,width:0.18,height:0.17,back:false),
        .init(id:"hamstring",label:"腘绳肌",x:0.35,y:0.72,width:0.17,height:0.15,back:true),
        .init(id:"adductors",label:"内收",x:0.60,y:0.68,width:0.13,height:0.12,back:false),
        .init(id:"hip-flexors",label:"髋屈",x:0.50,y:0.57,width:0.30,height:0.06,back:false),
        .init(id:"calves",label:"小腿",x:0.65,y:0.87,width:0.14,height:0.13,back:true),
        .init(id:"tibialis",label:"胫前",x:0.35,y:0.87,width:0.13,height:0.13,back:false)
    ]
}
private struct NativeBodyOutline: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        func rect(_ x: Double,_ y: Double,_ w: Double,_ h: Double) -> CGRect { CGRect(x:r.width*x,y:r.height*y,width:r.width*w,height:r.height*h) }
        p.addEllipse(in:rect(0.40,0.02,0.20,0.15))
        p.addRoundedRect(in:rect(0.45,0.16,0.10,0.09),cornerSize:CGSize(width:12,height:12))
        p.addRoundedRect(in:rect(0.28,0.23,0.44,0.37),cornerSize:CGSize(width:35,height:35))
        p.addRoundedRect(in:rect(0.16,0.27,0.12,0.24),cornerSize:CGSize(width:18,height:18))
        p.addRoundedRect(in:rect(0.72,0.27,0.12,0.24),cornerSize:CGSize(width:18,height:18))
        p.addRoundedRect(in:rect(0.09,0.48,0.12,0.19),cornerSize:CGSize(width:16,height:16))
        p.addRoundedRect(in:rect(0.79,0.48,0.12,0.19),cornerSize:CGSize(width:16,height:16))
        p.addRoundedRect(in:rect(0.27,0.57,0.22,0.23),cornerSize:CGSize(width:22,height:22))
        p.addRoundedRect(in:rect(0.51,0.57,0.22,0.23),cornerSize:CGSize(width:22,height:22))
        p.addRoundedRect(in:rect(0.29,0.78,0.17,0.21),cornerSize:CGSize(width:18,height:18))
        p.addRoundedRect(in:rect(0.54,0.78,0.17,0.21),cornerSize:CGSize(width:18,height:18))
        return p
    }
}
struct NativeMusclesView: View {
    @ObservedObject var store: TrainingStore
    @State private var back = false
    @State private var selected = "chest"
    private static let aliases: [String:String] = ["abs":"abs","pectorals":"chest","biceps":"biceps","glutes":"gluteal","delts":"deltoids","triceps":"triceps","upper back":"upper-back","lats":"upper-back","calves":"calves","quads":"quadriceps","forearms":"forearm","hamstrings":"hamstring","spine":"lower-back","traps":"trapezius","adductors":"adductors","serratus anterior":"serratus","abductors":"gluteal","levator scapulae":"trapezius","shoulders":"deltoids","deltoids":"deltoids","rear deltoids":"deltoids","rotator cuff":"deltoids","quadriceps":"quadriceps","core":"abs","abdominals":"abs","lower abs":"abs","chest":"chest","upper chest":"chest","hip flexors":"hip-flexors","obliques":"obliques","lower back":"lower-back","rhomboids":"upper-back","trapezius":"trapezius","back":"upper-back","latissimus dorsi":"upper-back","brachialis":"biceps","soleus":"calves","shins":"tibialis","wrists":"forearm","wrist flexors":"forearm","wrist extensors":"forearm","grip muscles":"forearm","groin":"adductors","inner thighs":"adductors"]
    static func muscleIDs(_ ex: [String:JSONValue]) -> [String] {
        let target = ex["tg"]?.string ?? ""
        let secondary = ex["sm"]?.array?.compactMap(\.string) ?? ex["sm"]?.string.map { [$0] } ?? []
        return Array(Set(([target] + secondary).compactMap { aliases[$0.lowercased()] ?? (Set(MuscleRegion.all.map(\.id)).contains($0) ? $0 : nil) }))
    }
    private var matches: [[String:JSONValue]] {
        ExerciseCatalogue.exercises(backup:store.backup).filter { ex in
            let target = ex["tg"]?.string ?? ""
            let secondary = ex["sm"]?.array?.compactMap(\.string) ?? ex["sm"]?.string.map { [$0] } ?? []
            return ([target] + secondary).contains { Self.aliases[$0.lowercased()] == selected || $0 == selected }
        }
    }
    var body: some View {
        List {
            Section {
                Picker("视角",selection:$back) { Text("正面").tag(false); Text("背面").tag(true) }.pickerStyle(.segmented)
                GeometryReader { g in
                    ZStack {
                        NativeBodyOutline().fill(Color.secondary.opacity(0.15))
                        ForEach(MuscleRegion.all.filter { $0.back == back }) { region in
                            Button { selected = region.id } label: {
                                Text(region.label).font(.caption2).minimumScaleFactor(0.6).lineLimit(1)
                                    .frame(width:g.size.width*region.width,height:g.size.height*region.height)
                                    .background(selected == region.id ? Color.accentColor : Color.accentColor.opacity(0.2),in:Capsule())
                                    .foregroundStyle(selected == region.id ? Color.white : Color.primary)
                            }.buttonStyle(.plain).position(x:g.size.width*region.x,y:g.size.height*region.y)
                                .accessibilityLabel("选择" + region.label)
                        }
                    }
                }.frame(height:400)
                Text("原创示意图用于选择肌群，不是医学解剖图；左右对称肌群统一筛选。") .font(.caption).foregroundStyle(.secondary)
                Picker("肌群",selection:$selected) { ForEach(MuscleRegion.all) { Text($0.label).tag($0.id) } }
            }
            Section("相关动作（\(matches.count)）") {
                ForEach(Array(matches.enumerated()),id:\.offset) { _,ex in
                    if let id = ex["id"]?.string {
                        NavigationLink { ExerciseDetailView(exerciseID:id).environmentObject(store) } label: {
                            VStack(alignment:.leading) { Text(ex["n"]?.string ?? id); Text(ex["eq"]?.string ?? "").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }.navigationTitle("探索肌群")
    }
}

/// Native system camera surface embedded in SwiftUI; no web content or automatic URL opening.
private struct NativeQRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onError: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound, onError: onError) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
            recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isPinchToZoomEnabled: true,
            isGuidanceEnabled: true, isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        let coordinator = context.coordinator
        Task { @MainActor in
            guard !coordinator.finished else { return }
            do { try scanner.startScanning() }
            catch { coordinator.finished = true; coordinator.onError("相机扫描无法启动：" + error.localizedDescription) }
        }
        return scanner
    }
    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        coordinator.finished = true; controller.stopScanning(); controller.delegate = nil
    }
    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void; let onError: (String) -> Void; var finished = false
        init(onFound: @escaping (String) -> Void, onError: @escaping (String) -> Void) { self.onFound = onFound; self.onError = onError }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !finished else { return }
            for item in addedItems {
                if case .barcode(let barcode) = item, let text = barcode.payloadStringValue, !text.isEmpty {
                    finished = true; dataScanner.stopScanning(); onFound(text); return
                }
            }
        }
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !finished else { return }; finished = true; dataScanner.stopScanning(); onError("相机扫描暂不可用，请重试或选择照片。")
        }
    }
}

struct NativeRecoveryView: View {
    @ObservedObject var store: TrainingStore
    @State private var section = "balance"
    @State private var days = 7
    @State private var selected = "chest"
    private struct Exposure: Identifiable {
        let id: String; let workout: Workout; let exercise: WorkoutEntry; let sets: [WorkoutSet]
    }
    private var exposures: [Exposure] {
        let catalogue = ExerciseCatalogue.exercises(backup:store.backup)
        let cutoff = Calendar.current.date(byAdding:.day,value:-days,to:Date()) ?? .distantPast
        var result: [Exposure] = []
        for workout in store.backup?.workouts ?? [] where parsedDay(workout.date) != nil && (days == 0 || dayDate(workout.date) >= cutoff) {
            for (index,entry) in workout.entries.enumerated() {
                guard let ex = catalogue.first(where:{$0["id"]?.string == entry.id}), NativeMusclesView.muscleIDs(ex).contains(selected) else { continue }
                let sets = entry.sets.filter { $0.hasCompletedWork && !$0.isWarmup }
                if !sets.isEmpty { result.append(Exposure(id:workout.id+":"+String(index),workout:workout,exercise:entry,sets:sets)) }
            }
        }
        return result.sorted {$0.workout.date > $1.workout.date}
    }
    private var distribution: [(String,Int)] {
        let catalogue = ExerciseCatalogue.exercises(backup:store.backup)
        let cutoff = Calendar.current.date(byAdding:.day,value:-days,to:Date()) ?? .distantPast
        var totals: [String:Int] = [:]
        for workout in store.backup?.workouts ?? [] where parsedDay(workout.date) != nil && (days == 0 || dayDate(workout.date) >= cutoff) {
            for entry in workout.entries {
                guard let ex = catalogue.first(where:{$0["id"]?.string == entry.id}) else { continue }
                let count = entry.sets.filter {$0.hasCompletedWork && !$0.isWarmup}.count
                for muscle in NativeMusclesView.muscleIDs(ex) { totals[muscle,default:0] += count }
            }
        }
        return MuscleRegion.all.map { ($0.id,totals[$0.id,default:0]) }
    }
    var body: some View {
        List {
            Picker("分区",selection:$section) { Text("平衡").tag("balance"); Text("恢复").tag("recovery"); Text("力量").tag("strength") }.pickerStyle(.segmented)
            Picker("时间范围",selection:$days) { Text("7天").tag(7); Text("30天").tag(30); Text("90天").tag(90); Text("全部").tag(0) }.pickerStyle(.segmented)
            if section == "balance" {
                Section("肌群相关工作组") {
                    Chart(distribution,id:\.0) { item in BarMark(x:.value("记录组数",item.1),y:.value("肌群",MuscleRegion.all.first {$0.id == item.0}?.label ?? item.0)) }.frame(height:450)
                    Text("统计相关动作的已完成工作组；主要和次要肌群均计1，不做上游0.4次要权重或计划量对照。多个肌群可引用同一组，不能相加当总组数。") .font(.caption).foregroundStyle(.secondary)
                }
            }
            Picker("查看肌群",selection:$selected) { ForEach(MuscleRegion.all) { Text($0.label).tag($0.id) } }
            if section == "recovery" {
                Section("恢复") {
                    LabeledContent("最近有记录的训练",value:exposures.first?.workout.date ?? "该范围无记录")
                    LabeledContent("疲劳百分比",value:"模型未移植，不提供估计")
                    LabeledContent("恢复倒计时",value:"模型未移植，不提供估计")
                    Text("记录存在不等于尚未恢复；无记录也不等于完全恢复。仅显示你记录的日期和训练量，不以0%或绿灯代替缺失模型。") .font(.caption).foregroundStyle(.secondary)
                }
            }
            if section == "strength" {
                Section("力量记录") {
                    LabeledContent("最近训练",value:exposures.first?.workout.date ?? "该范围无记录")
                    LabeledContent("保留力量等级",value:"模型未移植，不提供估计")
                    Text("下方为历史原始组，不使用未经移植的衰减、相对强度或能力模型生成等级。可在统计主页面选择单个动作查看有边界的1RM估算。") .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("图例") {
                Label("有记录：在所选范围存在已完成工作组",systemImage:"checkmark.circle")
                Label("无记录：仅指该范围内没有匹配记录",systemImage:"circle.dashed")
                Text("未匹配动作目录的记录不强行分配肌群；此处无医疗或恢复建议。") .font(.caption)
            }
            Section("原始训练明细（\(exposures.count)条）") {
                ForEach(exposures) { exposure in
                    NavigationLink { ExerciseDetailView(exerciseID:exposure.exercise.id).environmentObject(store) } label: {
                        VStack(alignment:.leading,spacing:4) {
                            Text(ExerciseCatalogue.name(exposure.exercise.id,backup:store.backup)).font(.headline)
                            Text(exposure.workout.date + " · " + exposure.workout.name).font(.caption)
                            Text("\(exposure.sets.count) 个完成工作组").font(.caption)
                            if section == "strength", exposure.exercise.isEditable {
                                Text(exposure.sets.map { String(format:"%.1f",$0.weight ?? 0) + " " + (store.backup?.unit ?? "kg") + " × " + String($0.reps ?? 0) }.joined(separator:" / ")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if exposures.isEmpty { Text("所选肌群和范围没有匹配的已完成工作组。") }
            }
        }.navigationTitle("肌群训练状态")
    }
}
