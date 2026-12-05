// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Charts
import OpenGymCore

struct HomeBodyweightCurve:View {
    let store: TrainingStore
    @State private var range=30
    @State private var selected:Date?
    private var unit:String {store.backup?.unit ?? "kg"}
    private var values:HomeVisualData.Weights {HomeVisualData.weights(store.backup?.raw["bodyweight"]?.array ?? [],unit:unit)}
    private var points:[HomeVisualData.WeightPoint] {range==0 ? values.points : Array(values.points.suffix(range))}
    private var goal:Double? {guard let n=store.backup?.raw["targetW"]?.number,n.isFinite,n>0,n<=10000 else{return nil};return n}
    private var nearest:HomeVisualData.WeightPoint? {guard let selected else{return points.last};return points.min{abs($0.date.timeIntervalSince(selected))<abs($1.date.timeIntervalSince(selected))}}
    var body:some View {
        Section("体重曲线") {
            Picker("记录范围",selection:$range){Text("最近30次").tag(30);Text("最近90次").tag(90);Text("全部").tag(0)}.pickerStyle(.segmented)
            if points.isEmpty {ContentUnavailableView("暂无有效称重",systemImage:"scalemass",description:Text("记录体重后显示曲线；不会用零填补缺失记录。"))}
            else {
                Chart {
                    ForEach(points) {point in
                        LineMark(x:.value("日期",point.date),y:.value(unit,point.weight))
                        PointMark(x:.value("日期",point.date),y:.value(unit,point.weight)).symbolSize(18)
                    }
                    if let goal {RuleMark(y:.value("目标",goal)).foregroundStyle(.orange).lineStyle(StrokeStyle(dash:[4,4])).annotation(position:.top,alignment:.leading){Text("目标 \(goal.formatted()) \(unit)").font(.caption)}}
                    if let nearest,selected != nil {RuleMark(x:.value("所选日期",nearest.date)).foregroundStyle(.secondary).lineStyle(StrokeStyle(dash:[3,3]))}
                }.chartYScale(domain:.automatic(includesZero:false)).chartXSelection(value:$selected).frame(height:170)
                if let nearest {LabeledContent(nearest.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(NativeLocalization.locale(nil))),value:"\(nearest.weight.formatted(.number.precision(.fractionLength(1)))) \(unit)")}
                Text("点按或拖动曲线查看称重；目标线不代表健康建议。不同日期的水分波动不等于脂肪变化。").font(.caption).foregroundStyle(.secondary)
            }
            if values.skipped>0 {Text("\(values.skipped) 条无效日期、重量或未知单位记录未绘制，原数据保持不变。").font(.caption).foregroundStyle(.orange)}
            NavigationLink("记录 / 查看全部称重"){NativeBodyweightView(store:store)}
        }
    }
}
