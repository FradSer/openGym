// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeLoadToolsView: View {
    @Environment(TrainingStore.self) private var store
    let exerciseID: String
    @State private var weight = "60"
    @State private var bar = "20"
    @State private var reps = 5
    @State private var formula = "epley"
    @State private var stackDraft = ""
    @State private var first = "5"
    @State private var step = "5"
    @State private var count = 10
    @State private var pendingStack: [Double]?
    private var unit: String { store.backup?.unit ?? "kg" }
    private var equipment: String {
        ExerciseCatalogue.exercises(backup: store.backup).first { $0["id"]?.string == exerciseID }?["eq"]?.string ?? ""
    }
    private var standardBar: Double? {
        let kg: [String:Double] = ["barbell":20,"olympic barbell":20,"ez barbell":10,"smith machine":9,"trap bar":25]
        let lb: [String:Double] = ["barbell":45,"olympic barbell":45,"ez barbell":25,"smith machine":20,"trap bar":55]
        return (unit == "lb" ? lb : kg)[equipment]
    }
    private var defaultBar: Double? {
        guard let standardBar else { return nil }
        if let own = store.backup?.raw["barDefaults"]?.object?[unit]?.object?[equipment]?.number,
           own.isFinite, own > 0 { return own }
        return standardBar
    }
    private var effectiveBar: Double? {
        guard defaultBar != nil else { return nil }
        if let own = store.backup?.raw["barWeights"]?.object?[exerciseID]?.number,
           own.isFinite, own >= 0 { return own }
        return defaultBar
    }
    private var resolvedInventory:PlateInventory.Resolved? {
        if let root=store.backup?.raw["plates"],root != .null,root.object==nil{return nil}
        return try? PlateInventory.resolve(store.backup?.raw["plates"]?.object?[unit],unit:unit)
    }
    private var hasInventory:Bool {resolvedInventory?.isCustom ?? false}
    private func saveBar(_ value: Double?) {
        if store.perform({ try $0.setExerciseBarWeight(exerciseID:exerciseID, weight:value) }) {
            bar = (value ?? defaultBar).map { String($0) } ?? ""
        }
    }
    private var stackIssue: String? {
        guard let all = store.backup?.raw["stackWeights"] else { return nil }
        guard let entries = all.object else { return "原器械档位不是对象，已保留原值并禁止编辑。" }
        guard let raw = entries[exerciseID] else { return nil }
        guard let item = raw.object, let sourceUnit = item["unit"]?.string,
              ["kg", "lb"].contains(sourceUnit), ["kg", "lb"].contains(unit),
              let values = item["weights"]?.array, values.count <= 1000 else {
            return "原档位单位或格式不受支持，已保留原值并禁止换算和编辑。"
        }
        guard values.allSatisfy({ value in
            guard let n = value.number, n.isFinite, n > 0, n <= 100_000 else { return false }
            let converted = sourceUnit == unit ? n : n * (unit == "lb" ? 2.2046226218 : 0.45359237)
            return converted.isFinite && converted >= 0.05 && converted <= 100_000
        }) else { return "原档位含无效、非正或超范围重量，已保留原值并禁止编辑。" }
        return nil
    }
    private var stack: [Double] {
        guard stackIssue == nil else { return [] }
        let item = store.backup?.raw["stackWeights"]?.object?[exerciseID]?.object ?? [:]
        let from = item["unit"]?.string ?? unit
        return (item["weights"]?.array ?? []).compactMap(\.number).map {
            from == unit ? $0 : (($0 * (unit == "lb" ? 2.2046226218 : 0.45359237))*10).rounded()/10
        }.sorted()
    }
    private var inventory:[LoadCalculators.Plate] {resolvedInventory?.plates ?? []}
    var body: some View {
        Form {
            Section("估算 1RM") {
                TextField("重量（\(unit)）",text:$weight).keyboardType(.decimalPad)
                Stepper("\(reps) 次",value:$reps,in:1...15)
                Picker("公式",selection:$formula){ForEach(LoadCalculators.formulas,id:\.self){Text($0 == "weighted" ? NativeLocalization.lookup("loadTools.formula.weighted") : $0.capitalized).tag($0)}}
                if let w=Double(weight),let estimate=LoadCalculators.oneRM(weight:w,reps:Double(reps),formula:formula) {
                    LabeledContent("估算",value:"\((estimate).formatted(.number.precision(.fractionLength(1)).grouping(.never))) \(unit)")
                } else {Text("单公式最多 12 次，组合最多 15 次；请输入有效正重量。").foregroundStyle(.secondary)}
                Text("由输入组估算，不是测试最大值；不用于辅助器械或自重换算。").font(.caption)
            }
            if defaultBar != nil {
            Section("杠铃配重") {
                LabeledContent("器械", value: NativeLocalization.taxonomy(equipment))
                Text("训练重量始终是总重量；杆重只用于每侧配重显示，不重写已录组。")
                    .font(.caption).foregroundStyle(.secondary)
                if let defaultBar { LabeledContent("本单位器械默认杆重", value: "\(defaultBar.formatted()) \(unit)") }
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(unit == "lb" ? [45.0,35,25,15] : [20.0,15,10,7.5], id: \.self) { pick in
                            Button { bar = String(pick) } label: { Text("\(pick.formatted()) \(unit)").nativeActionTarget() }
                                .buttonStyle(.borderless)
                                .accessibilityIdentifier("loadTools.barPreset.\(pick)")
                        }
                    }
                }
                Button("无杆 / 已配平（0）") { bar = "0" }
                Button("恢复此器械默认杆重") { saveBar(nil) }
                TextField("杆重（\(unit)）",text:$bar).keyboardType(.decimalPad).accessibilityIdentifier("loadTools.barWeight")
                if resolvedInventory != nil,let w=Double(weight),let b=Double(bar),let result=try? LoadCalculators.plates(target:w,bar:b,inventory:inventory) {
                    ForEach(Array(result.plates.enumerated()),id:\.offset){_,p in LabeledContent("每侧 \((p.weight).formatted(.number.precision(.fractionLength(2)).grouping(.never)))",value:NativeLocalization.string("count.plates \(String(p.pairs))"))}
                    LabeledContent("尚差总重",value:"\((result.remainder).formatted(.number.precision(.fractionLength(2)).grouping(.never))) \(unit)")
                } else {Text(LocalizedStringKey(resolvedInventory==nil ? "库存含未知或非法值，保留原数据且不计算。":"目标重量须不低于杆重。"))}
                Text(LocalizedStringKey(hasInventory ? "按已保存的本单位规格对数计算；全部规格为0就是无可用片。" : "没有自定义规格（含仅时间戳），按上游标准库存每种6对。请填写实际库存。")).font(.caption)
                Text("从大到小分配成对杠铃片；显示未配重量，不保证任意库存组合的最优解。").font(.caption)
                Button("保存此动作杆重") {
                    guard let b=Double(bar),b.isFinite,b>=0,b<=1000 else{store.error="杆重无效";return}
                    saveBar(b)
                }
            }
            } else {
                Section("杠铃配重") { Text("此动作不是上游识别的杠铃器械，因此不显示或写入杆重。") }
            }
            Section("此动作的器械配重档位") {
                if let issue = stackIssue { Text(NativeLocalization.lookup(issue)).foregroundStyle(.orange) }
                Group {
                ForEach(Array(stack.enumerated()),id:\.offset){_,w in HStack{Text("\((w).formatted(.number.precision(.fractionLength(2)).grouping(.never))) \(unit)");Spacer();Button(role:.destructive){saveStack(stack.filter{$0 != w})} label:{Text("移除").nativeActionTarget()}.buttonStyle(.borderless)}}
                TextField("新增档位",text:$stackDraft).keyboardType(.decimalPad).accessibilityIdentifier("loadTools.stack.draft")
                Button("添加"){guard let w=Double(stackDraft),w.isFinite,w>0,w<=100_000 else{store.error="档位重量无效";return};saveStack(stack+[w]);stackDraft=""}.accessibilityIdentifier("loadTools.stack.add")
                HStack{TextField("起始",text:$first);TextField("间隔",text:$step)}.keyboardType(.decimalPad)
                Stepper("\(count) 个档位",value:$count,in:1...100)
                Button("生成等差档位"){
                    guard let a=Double(first),let d=Double(step),a.isFinite,d.isFinite,a>0,d>0,a+Double(count-1)*d<=100_000 else{store.error="档位范围无效";return}
                    let generated = (0..<count).map{a+Double($0)*d}
                    if stack.isEmpty { saveStack(generated) }
                    else { pendingStack = generated }
                }.accessibilityIdentifier("loadTools.stack.generate")
                Text("只保存机器实际档位；自动进阶、热身和递减的档位吸附引擎仍未移植。").font(.caption)
                }.disabled(stackIssue != nil)
            }
            Section("默认哑铃重量含义") {
                Picker("含义",selection:Binding(get:{store.backup?.raw["dbLoad"]?.object?[exerciseID]?.object?["mode"]?.string ?? "as"},set:{ mode in
                    _ = store.perform{try $0.setExerciseDumbbellLoad(exerciseID:exerciseID, mode:mode)}
                })){Text("按输入").tag("as");Text("每只").tag("each");Text("两只合计").tag("total")}
                Text("仅修改以后使用的默认含义，不重写既有记录。当前容量图不做完整每只/双侧换算。").font(.caption)
            }
        }.nativeNavigationTitle("负荷工具")
        .confirmationDialog("loadTools.stack.replaceTitle", isPresented: Binding(get: { pendingStack != nil }, set: { if !$0 { pendingStack = nil } }), titleVisibility: .visible, presenting: pendingStack) { generated in
            Button("loadTools.stack.replaceAction", role: .destructive) {
                saveStack(generated)
                pendingStack = nil
            }
            Button("取消", role: .cancel) { pendingStack = nil }
        } message: { _ in Text("loadTools.stack.replaceExplanation") }
        .onAppear{bar=effectiveBar.map { String($0) } ?? "";formula=store.backup?.raw["oneRmFormula"]?.string ?? "epley"}
    }
    private func saveStack(_ weights:[Double]){
        if let issue = stackIssue { store.error = issue; return }
        guard ["kg", "lb"].contains(unit), weights.count <= 1000,
              weights.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 100_000 }) else {
            store.error = "档位重量或单位无效，未修改原记录"; return
        }
        var values=store.backup?.raw["stackWeights"]?.object ?? [:]
        var item = values[exerciseID]?.object ?? [:]
        item["unit"] = .string(unit)
        item["weights"] = .array(Array(Set(weights)).sorted().map(JSONValue.number))
        item["_ts"] = .number(Date().timeIntervalSince1970*1000)
        values[exerciseID] = .object(item)
        _ = store.perform{try $0.setValue(key:"stackWeights",value:.object(values))}
    }
}
