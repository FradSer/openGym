// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

/// Canonical prescription editor. It edits data; it does not pretend the progression engine ran.
struct RoutineAdvancedEditor: View {
    @Environment(\.dismiss) private var dismiss
    let entry: [String: JSONValue]
    let onSave: ([String: JSONValue]) -> Bool
    @State private var draft: [String: JSONValue] = [:]
    @State private var loaded = false
    @State private var error: String?
    private var mode: String { SetSemantics.mode(entry) }
    private func number(_ key: String, default fallback: Double = 0) -> Binding<Double> {
        Binding(get: { draft[key]?.number ?? fallback }, set: { draft[key] = .number($0) })
    }
    private func flag(_ key: String) -> Binding<Bool> { Binding(get: { draft[key]?.bool ?? false }, set: { draft[key] = .bool($0) }) }
    private func text(_ key: String, default fallback: String = "") -> Binding<String> {
        Binding(get: { draft[key]?.string ?? fallback }, set: { value in if value.isEmpty { draft.removeValue(forKey: key) } else { draft[key] = .string(value) } })
    }
    private var pyramid: [JSONValue] { draft["pyramid"]?.array ?? [] }
    var body: some View {
        Form {
            Section {
                Text("保存配置后，训练开始时会根据进阶设置与历史记录生成各组目标。动作设置可覆盖例程设置；记录前请核对目标。").font(.caption).foregroundStyle(.secondary)
            }
            Section("进阶与减量") {
                Picker("策略", selection: text("prog")) {
                    Text("跟随例程").tag("")
                    Text("关闭").tag("off")
                    if mode == "reps" {
                        Text("线性").tag("linear"); Text("Greyskull LP").tag("greyskull")
                        Text("双重进阶").tag("double"); Text("三重进阶").tag("triple")
                    }
                    if mode == "time" { Text("增加时间").tag("time") }
                }
                TextField(LocalizedStringKey(mode == "time" ? "递增秒数（0 为默认）" : "递增重量（0 为默认）"), value: number("inc"), format: .number).keyboardType(.decimalPad)
                if mode == "reps" {
                    TextField("次数下限", value: number("repsMin", default: entry["reps"]?.number ?? 8), format: .number).keyboardType(.numberPad)
                    TextField("次数上限", value: number("repsMax", default: entry["reps"]?.number ?? 12), format: .number).keyboardType(.numberPad)
                    TextField("三重进阶组数上限（≤ 10）", value: number("setsMax", default: 5), format: .number).keyboardType(.numberPad)
                    Slider(value: number("deloadFactor", default: 0.9), in: 0.5...0.95, step: 0.05)
                    Text("减量保留比例：\(Int((draft["deloadFactor"]?.number ?? 0.9) * 100))%")
                    Toggle("后退组（Back-off）", isOn: flag("backoff"))
                }
                if mode != "cardio" { Toggle("最后一组力竭", isOn: flag("lastToFailure")) }
            }
            Section("重量的含义") {
                Toggle("自重动作", isOn: flag("bodyweight"))
                Picker("哑铃/壶铃记录方式", selection: text("dbLoad", default: "as")) {
                    Text("原样记录").tag("as"); Text("每只重量").tag("each"); Text("两只合计").tag("total")
                }
            }
            if mode != "cardio" {
                Section("热身与左右侧休息") {
                    restControl("热身组间", seconds: "warmupRestSec", off: "warmupRestOff")
                    if entry["side"]?.bool == true { restControl("左右侧之间", seconds: "sideRestSec", off: "sideRestOff") }
                    Text("0 秒且不选“不计时”时，继承原全局/普通组休息规则。").font(.caption).foregroundStyle(.secondary)
                }
            }
            if entry["sg"] != nil {
                Section("超级组") {
                    TextField("组名", text: text("sgName"))
                    TextField("每轮休息秒数", value: number("sgRest"), format: .number).keyboardType(.numberPad)
                }
            }
            if mode == "reps" {
                Section("金字塔") {
                    Menu("套用目标") {
                        Button("12 · 10 · 8 · 6") { setPyramid([.number(12), .number(10), .number(8), .number(6)]) }
                        Button("6 · 8 · 10 · 12") { setPyramid([.number(6), .number(8), .number(10), .number(12)]) }
                        Button("12 · 10 · 8 · 10 · 12") { setPyramid([.number(12), .number(10), .number(8), .number(10), .number(12)]) }
                        Button("12 · 8 · 6 · Max · 12") { setPyramid([.number(12), .number(8), .number(6), .string("max"), .number(12)]) }
                    }
                    ForEach(Array(pyramid.enumerated()), id: \.offset) { index, value in
                        VStack(alignment: .leading) {
                            Toggle("第 \(index + 1) 组做到最大次数", isOn: Binding(get: { value.string == "max" }, set: { enabled in var values = pyramid; values[index] = enabled ? .string("max") : .number(10); draft["pyramid"] = .array(values) }))
                            if value.string != "max" {
                                TextField("目标次数", value: pyramidNumber("pyramid", at: index, fallback: 10), format: .number).keyboardType(.numberPad)
                            }
                            TextField("目标重量（0 为未指定）", value: pyramidNumber("pyramidWeight", at: index, fallback: 0), format: .number).keyboardType(.decimalPad)
                            TextField("组间休息（0 为继承）", value: pyramidNumber("pyramidRest", at: index, fallback: 0), format: .number).keyboardType(.numberPad)
                            Button(role: .destructive) {
                                for key in ["pyramid", "pyramidWeight", "pyramidRest"] {
                                    var values = draft[key]?.array ?? []; if values.indices.contains(index) { values.remove(at: index) }; draft[key] = .array(values)
                                }
                            } label: { Text("移除此组").nativeActionTarget() }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button("增加金字塔组") { var values = pyramid; values.append(.number(10)); draft["pyramid"] = .array(values) }.disabled(pyramid.count >= 10)
                    Button("关闭金字塔") { for key in ["pyramid", "pyramidWeight", "pyramidRest"] { draft.removeValue(forKey: key) } }
                }
                Section("强化处方") {
                    Picker("方式", selection: Binding(get: { draft["intensifier"]?.object?["type"]?.string ?? "" }, set: { type in
                        if type.isEmpty { draft.removeValue(forKey: "intensifier") }
                        else if type == "dropset" { draft["intensifier"] = .object(["type": .string(type), "count": .number(1), "pct": .number(20)]) }
                        else { draft["intensifier"] = .object(["type": .string(type), "totalReps": .number(15), "restSec": .number(15)]) }
                    })) { Text("无").tag(""); Text("递减组").tag("dropset"); Text("休息暂停").tag("restpause") }
                    if draft["intensifier"]?.object?["type"]?.string == "dropset" {
                        TextField("递减次数", value: nestedNumber("count", default: 1), format: .number).keyboardType(.numberPad)
                        TextField("每次减重百分比", value: nestedNumber("pct", default: 20), format: .number).keyboardType(.numberPad)
                    }
                    if draft["intensifier"]?.object?["type"]?.string == "restpause" {
                        TextField("总目标次数", value: nestedNumber("totalReps", default: 15), format: .number).keyboardType(.numberPad)
                        TextField("暂停秒数", value: nestedNumber("restSec", default: 15), format: .number).keyboardType(.numberPad)
                    }
                }
            }
            if let error { Section { Text(NativeLocalization.lookup(error)).foregroundStyle(.red) } }
        }.nativeNavigationTitle("高级处方")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("保存") {
                do { try validate(); if onSave(draft) { dismiss() } } catch { self.error = NativeLocalization.error(error) }
            } }
        }
        .onAppear { if !loaded { draft = entry; loaded = true } }
    }
    private func restControl(_ title: String, seconds: String, off: String) -> some View {
        VStack(alignment: .leading) {
            Toggle(isOn: flag(off)) { Text("rest.offFor \(NativeLocalization.lookup(title))") }
            if draft[off]?.bool != true { TextField(NativeLocalization.string("rest.secondsFor \(NativeLocalization.lookup(title))"), value: number(seconds), format: .number).keyboardType(.numberPad) }
        }
    }
    private func setPyramid(_ list: [JSONValue]) { draft["pyramid"] = .array(list); draft.removeValue(forKey: "pyramidWeight"); draft.removeValue(forKey: "pyramidRest") }
    private func pyramidNumber(_ key: String, at index: Int, fallback: Double) -> Binding<Double> {
        Binding(get: { let values = draft[key]?.array ?? []; return values.indices.contains(index) ? values[index].number ?? fallback : fallback }, set: { value in
            var values = draft[key]?.array ?? []; while values.count <= index { values.append(.number(0)) }; values[index] = .number(value); draft[key] = .array(values)
        })
    }
    private func nestedNumber(_ key: String, default fallback: Double) -> Binding<Double> {
        Binding(get: { draft["intensifier"]?.object?[key]?.number ?? fallback }, set: { value in var object = draft["intensifier"]?.object ?? [:]; object[key] = .number(value); draft["intensifier"] = .object(object) })
    }
    private func validate() throws {
        try SetSemantics.validateModes(entry)
        for key in ["inc","repsMin","repsMax","setsMax","warmupRestSec","sideRestSec","sgRest"] {
            if let n = draft[key]?.number, !n.isFinite || n < 0 || n > 100_000 { throw GymError.invalidInput(NativeLocalization.string("error.nonnegativeField \(NativeLocalization.lookup(["sets":"组数", "reps":"次数", "weight":"重量", "sec":"秒数", "min":"分钟", "speed":"速度", "inc":"递增值", "restSec":"组间休息", "warmupSets":"热身组数", "repsMin":"次数下限", "repsMax":"次数上限", "setsMax":"组数上限", "warmupRestSec":"热身组间", "sideRestSec":"左右侧之间", "sgRest":"每轮休息"][key] ?? key))")) }
        }
        for key in ["warmupRestSec","sideRestSec","sgRest"] {
            if let n = draft[key]?.number, n > 3600 { throw GymError.invalidInput("休息不能超过 3600 秒") }
        }
        if let factor = draft["deloadFactor"]?.number, !factor.isFinite || !(0.5...0.95).contains(factor) { throw GymError.invalidInput("减量比例须为 50%–95%") }
        for key in ["repsMin", "repsMax"] {
            if let n = draft[key]?.number, n < 1 || n.rounded() != n { throw GymError.invalidInput("次数范围须为正整数") }
        }
        guard pyramid.count <= 10 else { throw GymError.invalidInput("金字塔最多 10 组") }
        if let low = draft["repsMin"]?.number, let high = draft["repsMax"]?.number, low > high { throw GymError.invalidInput("次数下限不能大于上限") }
        if let sets = draft["setsMax"]?.number, sets < 1 || sets > 10 || sets.rounded() != sets { throw GymError.invalidInput("组数上限必须为 1–10 整数") }
        for target in pyramid {
            if target.string == "max" { continue }
            guard let n = target.number, n.isFinite, n > 0, n <= 10_000, n.rounded() == n,
                  entry["side"]?.bool != true || Int(n) % 2 == 0 else { throw GymError.invalidInput("金字塔次数必须为正整数，左右侧合计必须为偶数") }
        }
        for key in ["pyramidWeight","pyramidRest"] {
            for value in draft[key]?.array ?? [] {
                guard let n = value.number, n.isFinite, n >= 0, n <= (key == "pyramidRest" ? 3600 : 100_000) else { throw GymError.invalidInput("金字塔重量/休息无效") }
            }
        }
        if let object = draft["intensifier"]?.object {
            guard ["dropset", "restpause"].contains(object["type"]?.string ?? "") else { throw GymError.invalidInput("未知强化处方类型") }
            for (key, value) in object where key != "type" {
                guard let n = value.number, n.isFinite, n > 0, n <= 10_000, n.rounded() == n else { throw GymError.invalidInput("强化处方参数必须为正整数") }
            }
            if object["type"]?.string == "dropset", let pct = object["pct"]?.number, !(5...95).contains(pct) { throw GymError.invalidInput("减重百分比须为 5–95") }
            if object["type"]?.string == "restpause", let rest = object["restSec"]?.number, rest < 5 || rest > 3600 { throw GymError.invalidInput("暂停须为 5–3600 秒") }
        }
        if !pyramid.isEmpty { draft["sets"] = .number(Double(pyramid.count)) }
    }
}
