// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeStartChooser: View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedRoutineIDs: [String] = []
    @State private var showingFreestyle = false
    @State private var weighing = false
    @State private var started = false

    private var routines: [[String: JSONValue]] { HomeSchedule.routines(store.backup) }
    private var today: [String] { HomeSchedule.effective(store.backup, date: Date()) }
    private func routine(_ id: String) -> [String: JSONValue]? { routines.first { $0["id"]?.string == id } }
    private func start(_ weight: Double?) -> Bool {
        guard store.perform({ try $0.startRoutines(ids: selectedRoutineIDs, bodyweight: weight) }) else { return false }
        started = true
        if !weighing { dismiss() }
        return true
    }
    private func choose(_ ids: [String]) {
        selectedRoutineIDs = ids
        if store.backup?.raw["weighIn"]?.bool == false { _ = start(nil) }
        else { weighing = true }
    }

    var body: some View {
        NavigationStack {
            List {
                if !today.isEmpty {
                    Section("今天的计划") {
                        Button {
                            choose(today)
                        } label: {
                            Label(today.compactMap { routine($0)?["name"]?.string }.joined(separator: " + "), systemImage: "play.fill")
                        }
                    }
                }
                let others = routines.filter { item in item["id"]?.string.map { !today.contains($0) } ?? false }
                if !others.isEmpty {
                    Section("其他例程") {
                        ForEach(others.compactMap { $0["id"]?.string }, id: \.self) { routineID in
                            let item = routine(routineID) ?? [:]
                            if let id = item["id"]?.string {
                                Button { choose([id]) } label: {
                                    VStack(alignment: .leading) {
                                        Text(item["name"]?.string ?? id)
                                        Text("\(item["ex"]?.array?.count ?? 0) 个动作").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("自由训练，随时添加动作", systemImage: "shuffle") { showingFreestyle = true }
                }
            }
            .nativeNavigationTitle("开始训练")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .sheet(isPresented: $weighing, onDismiss: { if started { dismiss() } }) { NativeSessionWeighIn(start: start) }
            .sheet(isPresented: $showingFreestyle, onDismiss: { if store.backup?.active != nil { dismiss() } }) { StartWorkoutView() }
        }
    }
}
