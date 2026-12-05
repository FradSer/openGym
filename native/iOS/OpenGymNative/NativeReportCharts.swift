// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Charts
import OpenGymCore

struct NativeGraphicalReportView:View {
    let store: TrainingStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind="4w"
    @State private var from=Calendar.current.date(byAdding:.day,value:-27,to:Date()) ?? Date()
    @State private var to=Date()
    @State private var includeTraining=true
    @State private var includeWeight=true
    @State private var includeExercises=true
    @State private var includeDetails=false
    @State private var error:String?
    @State private var file:NativeRenderedDocument?
    @State private var exercisePage=0
    private var range:NativeReportData.Range {NativeReportData.range(kind,from:from,to:to)}
    private var sessions:[NativeReportData.Session] {NativeReportData.sessions(store.backup?.workouts ?? [],in:range)}
    private var unit:String {store.backup?.unit ?? "kg"}
    private var weights:[HomeVisualData.WeightPoint] {HomeVisualData.weights(store.backup?.raw["bodyweight"]?.array ?? [],unit:unit).points.filter{range.contains($0.date)}}
    private var exercises:[ReportExercise] {
        var counts:[String:Int]=[:]
        for session in sessions {for entry in session.raw.entries {counts[entry.id,default:0]+=entry.sets.reduce(0){$0+NativeReportData.completedUnits($1)}}}
        return counts.filter{$0.value>0}.map{ReportExercise(id:$0.key,name:ExerciseCatalogue.name($0.key,backup:store.backup),sets:$0.value)}.sorted{$0.sets>$1.sets}
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("报告范围") {
                    Picker("日期",selection:$kind){Text("7天").tag("7d");Text("4周").tag("4w");Text("3月").tag("3m");Text("自定义").tag("custom")}.pickerStyle(.segmented)
                    if kind=="custom" {DatePicker("从",selection:$from,in:...Date(),displayedComponents:.date);DatePicker("到",selection:$to,in:...Date(),displayedComponents:.date)}
                    Text(range.from.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(NativeLocalization.locale(nil)))+" — "+range.to.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(NativeLocalization.locale(nil))))
                    LabeledContent("已保存训练",value:NativeLocalization.string("count.workouts \(String(sessions.count))"))
                    Text("包含两端日期；反向范围会调整顺序，不包含未来。") .font(.caption)
                }
                Section("选择图表和内容") {
                    Toggle("训练次数、工作组与时长",isOn:$includeTraining)
                    Toggle("体重曲线",isOn:$includeWeight)
                    Toggle("动作工作组分布",isOn:$includeExercises)
                    Toggle("全部原始组明细（可能包含个人信息）",isOn:$includeDetails)
                    Text("不包含照片、会员卡、账号或备注。原始组明细包含动作名、重量、次数与复杂组字段。PR/完整器械容量、疲劳/医疗结论不生成。") .font(.caption)
                }
                if includeTraining {ReportTrainingCharts(sessions:sessions)}
                if includeWeight {ReportWeightChart(points:weights,unit:unit)}
                if includeExercises {
                    let pages=max(1,(exercises.count+15)/16)
                    let page=min(exercisePage,pages-1)
                    let start=page*16
                    ReportExerciseChart(exercises:Array(exercises.dropFirst(start).prefix(16)))
                    NativeActionRow {
                        Button {exercisePage=max(0,page-1)} label: {Text("上一页").nativeActionTarget()}.disabled(page==0).accessibilityIdentifier("report.previousPage")
                        Text("动作图 \(page+1) / \(pages)")
                        Button {exercisePage=page+1} label: {Text("下一页").nativeActionTarget()}.disabled(page+1>=pages).accessibilityIdentifier("report.nextPage")
                    }.buttonStyle(.borderless)
                    Text("预览每页16项；导出包含全部页，超过32页明确要求缩小范围。").font(.caption)
                }
                Section {
                    Button("生成并预览图形 PDF"){generate()}.disabled(!includeTraining && !includeWeight && !includeExercises && !includeDetails)
                    Button("关闭报告") { dismiss() }.accessibilityIdentifier("report.close")
                    if let error {Text(NativeLocalization.lookup(error)).foregroundStyle(.red)}
                    Text("PDF仅生成于本机临时目录。分享需你在系统面板另行选择；取消不会发送。") .font(.caption)
                }
            }.nativeNavigationTitle("图形训练报告")
            .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
            .sheet(item: $file) { NativeDocumentPreview(document: $0) }
        }
    }
    @MainActor private func generate() {
        error=nil
        let heading = range.from.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(NativeLocalization.locale(nil)))+" — "+range.to.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(NativeLocalization.locale(nil)))
        // Every PDF page is a genuine SwiftUI View. NativeRender draws them
        // with ImageRenderer into a CoreGraphics PDF context; no UIImage capture,
        // UIGraphicsPDFRenderer, UIFont, UIColor or PDFKit view is involved.
        func page<V:View>(_ content:V) -> AnyView {
            AnyView(VStack(alignment:.leading,spacing:18) {
                Text("openGym 训练报告").font(.title.bold())
                Text(heading)
                content
                Text("本机记录 · 不含完整PR/容量/疲劳模型 · 非医疗建议").font(.caption)
            }.padding(24).frame(width:NativeRender.pageSize.width - 40, alignment:.topLeading)
             .foregroundStyle(.black).environment(\.colorScheme,.light).environment(\.locale,NativeLocalization.locale(nil)))
        }
        do {
            guard !includeExercises || exercises.count<=512 else{throw GymError.invalidInput("动作分布超过32页，请缩小日期范围或关闭该图表；没有静默截断")}
            if includeDetails {
                var count=0
                for session in sessions {
                    count+=1
                    guard count<=10000 else{throw GymError.invalidInput("明细超过10,000行，请缩小报告范围；没有静默截断")}
                    for entry in session.raw.entries {
                        count+=1+entry.sets.count
                        guard count<=10000 else{throw GymError.invalidInput("明细超过10,000行，请缩小报告范围；没有静默截断")}
                    }
                }
            }
            var pages:[AnyView]=[]
            if includeTraining {pages.append(page(ReportTrainingCharts(sessions:sessions)))}
            if includeWeight {pages.append(page(ReportWeightChart(points:weights,unit:unit)))}
            if includeExercises {
                if exercises.isEmpty {pages.append(page(ReportExerciseChart(exercises:[])))}
                for start in stride(from:0,to:exercises.count,by:16){pages.append(page(ReportExerciseChart(exercises:Array(exercises[start..<min(start+16,exercises.count)]))))}
            }
            var lines:[String]=[]
            if includeDetails {
                for session in sessions {
                    lines.append("\(session.raw.date) · \(session.name)")
                    for entry in session.raw.entries {
                        lines.append(ExerciseCatalogue.name(entry.id,backup:store.backup))
                        for (index,set) in entry.sets.enumerated() {
                            let safe=NativeReportData.safeSetFields(set.raw)
                            let encoded=try JSONEncoder().encode(JSONValue.object(safe))
                            guard encoded.count<=65536 else{throw GymError.invalidInput("单组明细过长，无法安全生成报告；请选择更小范围或关闭明细") }
                            lines.append(NativeLocalization.string("report.rawSet \(String(index+1)) \(String(data:encoded,encoding:.utf8) ?? NativeLocalization.lookup("无法编码"))"))
                        }
                    }
                }
                guard lines.count<=10000 else{throw GymError.invalidInput("明细超过10,000行，请缩小报告范围；没有静默截断")}
                if lines.isEmpty {lines=[NativeLocalization.lookup("该范围没有训练组明细。")]}
                pages += try NativeRender.textPages(lines: lines, fontSize: 10,
                    heading: ["openGym 训练报告", heading],
                    footer: "本机记录 · 不含完整PR/容量/疲劳模型 · 非医疗建议")
            }
            guard !pages.isEmpty else { throw GymError.invalidInput("没有可导出的内容，未生成空白报告") }
            let url=URL.temporaryDirectory.appending(path: "openGym-graph-report-\(UUID().uuidString).pdf")
            try NativeRender.writePDF(to:url,pages:pages)
            file=NativeRenderedDocument(url: url, pages: pages)
        }catch{self.error=NativeLocalization.error(error)}
    }
}
private struct ReportExercise:Identifiable {let id:String;let name:String;let sets:Int}
private struct ReportTrainingCharts:View {
    let sessions:[NativeReportData.Session]
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            Text("训练概览").font(.headline)
            Text("\(sessions.count)次训练 · \(sessions.reduce(0){$0+$1.sets})个完成工作组（单侧分别计）")
            if sessions.isEmpty {Text("该范围没有训练记录。")}
            else {
                Chart(sessions){session in BarMark(x:.value("日期",session.date,unit:.day),y:.value("组",session.sets))}.frame(height:180)
                Text("每次训练时长（分钟）").font(.subheadline)
                Chart(sessions.filter{$0.minutes != nil}){session in PointMark(x:.value("日期",session.date),y:.value("分钟",session.minutes ?? 0))}.frame(height:140)
                Text("无有效起止时间的训练不画时长；休息时间也计入训练历时。").font(.caption)
            }
        }
    }
}
private struct ReportWeightChart:View {
    let points:[HomeVisualData.WeightPoint];let unit:String
    var body:some View {VStack(alignment:.leading,spacing:12){Text("体重 · \(unit)").font(.headline);if points.isEmpty {Text("该范围没有有效体重记录。") }else {Chart(points){p in LineMark(x:.value("日期",p.date),y:.value(unit,p.weight));PointMark(x:.value("日期",p.date),y:.value(unit,p.weight))}.chartYScale(domain:.automatic(includesZero:false)).frame(height:220)};Text("只显示记录，不推断身体成分；未知单位/坏数据排除。").font(.caption)}}
}
private struct ReportExerciseChart:View {
    let exercises:[ReportExercise]
    var body:some View {VStack(alignment:.leading,spacing:12){Text("动作完成工作组").font(.headline);if exercises.isEmpty {Text("该范围没有完成工作组。") }else {Chart(exercises){e in BarMark(x:.value("组",e.sets),y:.value("动作",e.name))}.frame(height:CGFloat(max(100,exercises.count*28)))};Text("不含热身；左右侧分别计，未知肌群不作归类。不是完整负荷或1RM报告。").font(.caption)}}
}
