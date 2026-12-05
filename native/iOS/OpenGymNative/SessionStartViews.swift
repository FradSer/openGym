// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeSessionWeighIn:View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let start:(Double?)->Bool
    @State private var weight=""
    @State private var error:String?
    private var valid:Double? {guard let value=Double(weight),value.isFinite,value>0,value<=10_000 else{return nil};return value}
    var body:some View {
        NavigationStack {
            Form {
                Section("开始前称重（可选）") {
                    TextField("本次体重（\(store.backup?.unit ?? "kg")）",text:$weight).keyboardType(.decimalPad)
                    Text("只记录这次训练的体重，不假定等于上次，也不自动改写体重历史。要更新按日记录可进入体重页。")
                    NavigationLink("查看 / 记录体重历史"){NativeBodyweightView(store:store)}
                    if let error{Text(NativeLocalization.lookup(error)).foregroundStyle(.red)}
                    Button("记录此体重并开始") {guard let valid else{return};if start(valid){dismiss()}else{error=store.error}}.disabled(valid==nil)
                    Button("不称重，直接开始") {if start(nil){dismiss()}else{error=store.error}}
                }
            }.nativeNavigationTitle("训练前称重").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}
        }
    }
}

struct NativeRoutineStartButton:View {
    @Environment(TrainingStore.self) private var store
    let routineID:String
    var title="开始此例程"
    var accessibilityIdentifier=""
    var localizesTitle = true
    let onStarted:()->Void
    @State private var weighing=false
    private func start(_ weight:Double?)->Bool {
        guard store.perform({try $0.startRoutine(id:routineID,bodyweight:weight)}) else{return false}
        onStarted();return true
    }
    var body:some View {
        Button {if store.backup?.raw["weighIn"]?.bool == false {_ = start(nil)}else{weighing=true}} label: {
            Group {
                if localizesTitle { Label(LocalizedStringKey(title),systemImage:"play.fill") }
                else { Label(title,systemImage:"play.fill") }
            }
                .frame(maxWidth:.infinity,minHeight:44)
                .contentShape(.rect)
        }
            .accessibilityIdentifier(accessibilityIdentifier)
            .disabled(store.backup?.active != nil)
            .sheet(isPresented:$weighing){NativeSessionWeighIn(start:start)}
    }
}
