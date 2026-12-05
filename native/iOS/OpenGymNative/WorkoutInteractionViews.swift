// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeDurationWheel: View {
    @Environment(\.dismiss) private var dismiss
    let title:String
    let maximum:Int
    let onConfirm:(Int)->Void
    @State private var minutes:Int
    @State private var seconds:Int
    init(title:String,initial:Int,maximum:Int=3600,onConfirm:@escaping(Int)->Void){
        self.title=title;self.maximum=maximum;self.onConfirm=onConfirm
        let value=max(0,min(initial,maximum));_minutes=State(initialValue:value/60);_seconds=State(initialValue:value%60)
    }
    private var value:Int {minutes*60+seconds}
    var body:some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Picker("分钟",selection:$minutes){ForEach(0...(maximum/60),id:\.self){Text("\($0) 分").tag($0)}}
                        Picker("秒",selection:$seconds){ForEach(0...59,id:\.self){Text("\($0) 秒").tag($0)}}
                    }.pickerStyle(.wheel)
                    Text(value == 0 ? NativeLocalization.lookup("duration.disabled") : NativeLocalization.string("duration.minutesSeconds \(String(minutes)) \(String(seconds))")).monospacedDigit()
                    if value>maximum {Text("最长 \(maximum) 秒，请调小。").foregroundStyle(.red)}
                    Button("清零"){minutes=0;seconds=0}
                }
                Text("只有点击确认才使用所选时长；取消不改变当前记录或计时。")
            }.nativeNavigationTitle(title).toolbar {
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.confirmationAction){Button("确认"){onConfirm(value);dismiss()}.disabled(value>maximum)}
            }
        }
    }
}

struct NativeDurationField:View {
    let title:String
    @Binding var text:String
    var maximum=86400
    @State private var showing=false
    private var initial:Int {guard let number=Double(text),number.isFinite else{return 0};return Int(max(0,min(Double(maximum),number)))}
    var body:some View {
        NativeActionRow {
            TextField(LocalizedStringKey(title),text:$text).keyboardType(.decimalPad)
            Button {showing=true} label: {Text("滚轮选择").nativeActionTarget()}.buttonStyle(.borderless)
        }.sheet(isPresented:$showing){
            NativeDurationWheel(title:title,initial:initial,maximum:maximum){text=String($0)}
        }
    }
}

struct NativeRestControls:View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picker=false
    @State private var finished=false
    @State private var skipped=false
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)){context in
            let remaining=store.remaining(at:context.date)
            VStack(alignment:.leading) {
                LabeledContent("休息",value:NativeLocalization.string("duration.seconds \(String(remaining))")).monospacedDigit()
                if finished {
                    NativeActionRow {
                        Label("休息结束",systemImage:"timer").font(.headline)
                        Button {finished=false} label: {Text("关闭").nativeActionTarget()}.buttonStyle(.borderless)
                    }.padding(8).background(Color.accentColor.opacity(0.15),in:RoundedRectangle(cornerRadius:10))
                    .accessibilityAddTraits(.updatesFrequently)
                }
            }.onChange(of:remaining){old,new in
                if old>0 && new==0 && !skipped {withAnimation(reduceMotion ? nil : .easeInOut(duration:0.2)){finished=true}}
                if new==0 {skipped=false}
                if new>0 {finished=false;skipped=false}
            }
        }
        NativeActionRow {
            Button {picker=true} label: {Text("设置休息").nativeActionTarget()}
            Button {_ = store.perform{try $0.setRest(seconds:min(3600,store.remaining(at:.now)+30))}} label: {Text("+30 秒").nativeActionTarget()}
            Button {if store.perform({try $0.setRest(seconds:0)}){finished=false;skipped=true}} label: {Text("跳过").nativeActionTarget()}
        }.buttonStyle(.borderless)
        .accessibilityElement(children:.contain)
        .sheet(isPresented:$picker){NativeDurationWheel(title:"本次休息",initial:store.remaining(at:.now)){seconds in if store.perform({try $0.setRest(seconds:seconds)}){skipped=seconds==0;if seconds==0{finished=false}}}}
        Text("前台结束提示，不闪烁屏幕；锁屏或后台不保证提示。跳过不标记任何组完成。").font(.caption).foregroundStyle(.secondary)
    }
}

struct NativeWorkoutPreferences:View {
    @Environment(TrainingStore.self) private var store
    @State private var restPicker=false
    private func flag(_ key:String,fallback:Bool=false)->Binding<Bool>{Binding(get:{store.backup?.raw[key]?.bool ?? fallback},set:{value in _ = store.perform{try $0.setValue(key:key,value:.bool(value))}})}
    private func nestedFlag(_ key:String)->Binding<Bool>{Binding(get:{store.backup?.raw["wc"]?.object?[key]?.bool ?? false},set:{value in var wc=store.backup?.raw["wc"]?.object ?? [:];wc[key] = .bool(value);_ = store.perform{try $0.setValue(key:"wc",value:.object(wc))}})}
    var body:some View {
        Form {
            Section("当前训练") {
                Picker("布局",selection:Binding(get:{store.backup?.active?.raw["workoutView"]?.string ?? store.backup?.raw["workoutView"]?.string ?? "list"},set:{value in _ = store.perform{try $0.setWorkoutLayout(value)}})){
                    Text("列表").tag("list");Text("卡片").tag("cards");Text("紧凑").tag("compact")
                }.disabled(store.backup?.active == nil)
                Text("仅改变当前训练展示，不重排或完成任何组。")
            }
            Section("显示与导航") {
                Toggle("折叠已完成动作",isOn:flag("collapseCompleted"))
                Toggle("前后切换跳过已完成动作",isOn:flag("skipCompleted"))
                Toggle("保持训练页面亮屏",isOn:flag("keepAwake",fallback:true))
                Toggle("顶部动作状态导航",isOn:nestedFlag("exerciseChips"))
                Toggle("顶部已完成肌群摘要",isOn:nestedFlag("muscleMap"))
                Text("仅手动前后/滑动切换会跳过完成动作；点动作导航仍可访问。不会勾选或改变训练数据。")
            }
            Section("默认休息") {
                LabeledContent("默认秒数",value:"\(Int(store.backup?.raw["restSec"]?.number ?? 90))")
                Button("修改默认休息"){restPicker=true}
                Text("应用于以后完成且未自定义休息的组；不修改已经运行的倒计时。")
            }
        }.nativeNavigationTitle("训练即时设置")
        .sheet(isPresented:$restPicker){NativeDurationWheel(title:"默认休息",initial:Int(store.backup?.raw["restSec"]?.number ?? 90)){value in _ = store.perform{try $0.setValue(key:"restSec",value:.number(Double(value)))}}}
    }
}

struct NativeSaveToast:View {
    @Environment(TrainingStore.self) private var store
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body:some View {
        if let id=store.saveNotice {
            NativeActionRow {
                Label("已保存到本机",systemImage:"checkmark.circle.fill").fixedSize(horizontal:false,vertical:true)
                Button {store.saveNotice=nil} label: {Text("关闭").nativeActionTarget()}
                    .buttonStyle(.borderless)
            }
                .font(.callout).padding(12)
                .background {
                    if dynamicTypeSize.isAccessibilitySize {RoundedRectangle(cornerRadius:20).fill(.regularMaterial)}
                    else {Capsule().fill(.regularMaterial)}
                }
                .padding(.top,8)
                .accessibilityElement(children:.contain)
                .task(id:id){try? await Task.sleep(for:.seconds(2));if !Task.isCancelled,store.saveNotice==id{store.saveNotice=nil}}
        }
    }
}

struct NativeWorkoutChips:View {
    @Environment(TrainingStore.self) private var store
    let workout:Workout
    let selected:Int
    let select:(Int)->Void
    var body:some View {
        ScrollViewReader {proxy in
            ScrollView(.horizontal) {
                HStack {
                    ForEach(Array(WorkoutNavigation.chips(workout.entries).enumerated()),id:\.element.id){number,chip in
                        let current=chip.entries.contains(selected)
                        Button {if let index=chip.entries.first{select(index)}} label:{
                            HStack {
                                Text("\(number+1)")
                                if chip.entries.count>1{Image(systemName:"link")}
                                Image(systemName:chip.state=="done" ? "checkmark.circle.fill":chip.state=="partial" ? "circle.lefthalf.filled":"circle")
                            }.padding(8).nativeActionTarget().background(current ? Color.accentColor.opacity(0.2):Color.secondary.opacity(0.08),in:Capsule())
                        }.buttonStyle(.plain).id(chip.id)
                        .accessibilityLabel(NativeLocalization.string("workout.exerciseStatus \(chip.entries.map{ExerciseCatalogue.name(workout.entries[$0].id,backup:store.backup)}.formatted(.list(type: .and).locale(NativeLocalization.locale(nil)))) \(NativeLocalization.lookup(chip.state=="done" ? "完成":chip.state=="partial" ? "已开始":"未开始"))"))
                        .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }.onChange(of:selected){_,new in if let chip=WorkoutNavigation.chips(workout.entries).first(where:{$0.entries.contains(new)}){withAnimation{proxy.scrollTo(chip.id,anchor:.center)}}}
        }
    }
}

struct NativeLastAndNext:View {
    @Environment(TrainingStore.self) private var store
    let workout:Workout
    private func previous(_ id:String)->Workout? {
        WorkoutNavigation.previous(exerciseID:id,before:workout,in:store.backup?.workouts ?? [])
    }
    var body:some View {
        Section("本次与上次对照") {
            ForEach(Array(workout.entries.enumerated()),id:\.offset){_,entry in
                DisclosureGroup(ExerciseCatalogue.name(entry.id,backup:store.backup)) {
                    Text("本次").font(.headline)
                    ForEach(Array(entry.sets.filter(\.done).enumerated()),id:\.offset){_,set in SetSummary(set:set,unit:store.backup?.unit ?? "kg",target:entry.raw["target"]?.object ?? [:])}
                    if let old=previous(entry.id) {
                        NavigationLink {WorkoutReadView(workout:old)} label: {Text("workout.previousDate \(old.date)")}
                        ForEach(Array(old.entries.filter{$0.id==entry.id}.enumerated()),id:\.offset){_,oldEntry in
                            ForEach(Array(oldEntry.sets.filter(\.done).enumerated()),id:\.offset){_,set in SetSummary(set:set,unit:store.backup?.unit ?? "kg",target:oldEntry.raw["target"]?.object ?? [:])}
                        }
                    } else {Text("没有可确认更早的已完成记录（缺开始时间不猜顺序）").foregroundStyle(.secondary)}
                    Text("下次目标请查看例程；没有运行自动进阶，不生成增重或减重建议。").font(.caption)
                }
            }
        }
    }
}
