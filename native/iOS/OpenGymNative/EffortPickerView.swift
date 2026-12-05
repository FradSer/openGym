// SPDX-License-Identifier: AGPL-3.0-or-later
// Native adaptation of upstream sheets.jsx EffortPicker and lib/effort.js bands.
import SwiftUI
import OpenGymCore

/// Edits only the caller's draft. Choosing a rating never completes a set or starts rest.
struct NativeEffortFields: View {
    @Binding var raw: [String: JSONValue]
    var cardio = false
    @State private var selection: EffortSelection?
    private var warmup: Bool {
        if let phase = raw["phase"]?.string, !phase.isEmpty { return phase == "warmup" }
        return raw["warmup"]?.bool == true
    }
    var body: some View {
        Group {
        ForEach(cardio ? ["rpe"] : ["rir", "rpe"], id: \.self) { kind in
            Button {
                selection = EffortSelection(kind: kind, value: raw[kind]?.number)
            } label: {
                HStack {
                    Text("选择 \(kind.uppercased())")
                    Spacer()
                    Text(raw[kind]?.number.map { $0.formatted() } ?? NativeLocalization.lookup("未评分")).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.caption)
                }
            }
        }
        if raw["rir"] != nil && raw["rpe"] != nil {
            Text("此组同时保留 RIR 与 RPE。原始字段不会自动换算或删除；可分别清除不需要的评分。").font(.caption).foregroundStyle(.secondary)
            if cardio { Button("清除原有 RIR") { raw.removeValue(forKey: "rir") } }
        }
        if !cardio {
            Toggle("做到力竭 / AMRAP", isOn: Binding(get: { raw["failure"]?.bool == true }, set: { on in
                if on { raw["failure"] = .bool(true) } else { raw.removeValue(forKey: "failure") }
            })).disabled(warmup)
            Text(LocalizedStringKey(warmup ? "热身组不计为力竭组；已有原字段保留。" : "力竭标记独立于组类型。未手动评分时可视作 RIR 0；不会替你修改评分或完成此组。"))
                .font(.caption).foregroundStyle(.secondary)
        }
        }
        .sheet(item: $selection) { choice in
            NativeEffortPicker(kind: choice.kind, value: choice.value, cardio: cardio) { value in
                if let value { raw[choice.kind] = .number(value) }
                else { raw.removeValue(forKey: choice.kind) }
            }
        }
    }
    private struct EffortSelection: Identifiable {
        let id = UUID()
        let kind: String
        let value: Double?
    }
}

struct NativeEffortPicker: View {
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let cardio: Bool
    let onPick: (Double?) -> Void
    @State private var exact: String
    @State private var committed = false
    init(kind: String, value: Double?, cardio: Bool = false, onPick: @escaping (Double?) -> Void) {
        self.kind = cardio ? "rpe" : (kind == "rpe" ? "rpe" : "rir")
        self.cardio = cardio
        self.onPick = onPick
        _exact = State(initialValue: value.map { String($0) } ?? "")
    }
    private var number: Double? { Double(exact.replacingOccurrences(of: ",", with: ".")) }
    private var valid: Bool { exact.isEmpty || number.map { $0.isFinite && (0...10).contains($0) } == true }
    private var rir: Double? { number.map { kind == "rpe" ? 10 - $0 : $0 } }
    private let bands: [(Double, Color, String, String)] = [
        (0, .purple, "完全力竭，一次也做不了了", "全力以赴，没有余力"),
        (0.5, .red, "也许还能做半次", "接近全力以赴"),
        (1, .orange, "还能做一次", "非常吃力，只能说一个词"),
        (2, .yellow, "还能做两次", "吃力，只能说短句"),
        (3, .green, "还能做三次", "有强度，但节奏稳定"),
        (4, .teal, "轻松，接近热身强度", "轻松，可以一直聊天")
    ]
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(LocalizedStringKey(cardio ? "这次感觉有多吃力？" : "这一组有多吃力？")).font(.headline)
                    Text(cardio ? NativeLocalization.lookup("选择体感，或输入精确 RPE。") : NativeLocalization.string("effort.chooseReps \(kind.uppercased())"))
                    Text("评分只更新编辑草稿，不标记完成。取消或下滑关闭会丢弃本次未确认输入。").font(.caption).foregroundStyle(.secondary)
                }
                Section("快速选择") {
                    ForEach(bands.indices, id: \.self) { index in
                        let band = bands[index]
                        let value = kind == "rpe" ? 10 - band.0 : band.0
                        Button { commit(value) } label: {
                            HStack {
                                Text(value.formatted() + (index == 5 && kind == "rir" ? "+" : ""))
                                    .font(.headline.monospacedDigit())
                                    .padding(.horizontal, 8).padding(.vertical, 6)
                                    .frame(minWidth: 44, minHeight: 36)
                                    .background(band.1.opacity(0.2), in: RoundedRectangle(cornerRadius: 8))
                                    .foregroundStyle(band.1)
                                Text(LocalizedStringKey(cardio ? band.3 : band.2)).foregroundStyle(.primary)
                                Spacer()
                                if rir == band.0 { Image(systemName: "checkmark").accessibilityLabel("当前评分") }
                            }
                        }.disabled(committed)
                    }
                }
                Section("精确 \(kind.uppercased())") {
                    NativeActionRow {
                        Button { step(-1) } label: { Image(systemName: "minus.circle").nativeActionTarget() }.accessibilityLabel("减少评分").accessibilityIdentifier("effort.decrease")
                        TextField("未评分", text: $exact).keyboardType(.decimalPad).multilineTextAlignment(.center)
                        Button { step(1) } label: { Image(systemName: "plus.circle").nativeActionTarget() }.accessibilityLabel("增加评分").accessibilityIdentifier("effort.increase")
                    }.buttonStyle(.borderless)
                    if !valid { Text("请输入 0–10 的有效数字，或清空评分。").foregroundStyle(.red) }
                    Text("每次步进 0.5。RPE 空值加号从 6 开始，但允许手动记录更低值。").font(.caption).foregroundStyle(.secondary)
                    Button("确认评分") { commit(number) }.disabled(!valid || committed)
                    Button("清除评分", role: .destructive) { commit(nil) }.disabled(committed)
                }
            }.navigationTitle(kind.uppercased())
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
    private func step(_ direction: Double) {
        let minimum = kind == "rpe" ? 6.0 : 0.0
        guard let n = number, n.isFinite else { exact = direction < 0 ? "" : String(minimum); return }
        let next = ((n + direction * 0.5) * 100).rounded() / 100
        if direction < 0 && next < minimum { exact = "" }
        else { exact = String(direction > 0 ? min(10, next) : max(minimum, next)) }
    }
    private func commit(_ value: Double?) {
        guard !committed, value.map({ $0.isFinite && (0...10).contains($0) }) ?? true else { return }
        committed = true
        onPick(value)
        dismiss()
    }
}
