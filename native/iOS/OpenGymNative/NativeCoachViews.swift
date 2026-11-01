// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import UniformTypeIdentifiers
import OpenGymCore

struct NativeCoachHubView: View {
    @ObservedObject var store: TrainingStore
    @StateObject private var server=NativeServerSession()
    @State private var imported:CoachPresentation?
    @State private var cohort:CoachCohortPresentation?
    @State private var disclosure:[String:JSONValue]?
    @State private var question=""
    @State private var action="ask"
    @State private var workoutID=""
    @State private var lastOutcome:String?
    @State private var uncertain=false
    @State private var importSheet=false
    @State private var confirmation=false
    @State private var intent:CoachRequestIntent?
    @State private var error:String?
    @State private var job:String?
    private var coach:[String:JSONValue] {store.backup?.raw["coach"]?.object ?? [:]}
    private var chat:[[String:JSONValue]] {coach["chat"]?.array?.compactMap(\.object) ?? []}
    var body: some View {
        List {
            Section {
                Label("原生教练 · 本地记录与手动服务请求",systemImage:"bubble.left.and.bubble.right")
                Text("不自动连接或调用 AI。服务器请求使用服务器已有数据；本机训练尚未同步。教练不是医生或理疗师。").font(.caption).foregroundStyle(.secondary)
            }
            Section("教练菜单") {
                NavigationLink("教练运行方式与模型设置") {NativeCoachSetupView(store:store)}
                NavigationLink("目标与问卷") {NativeCoachIntakeView(store:store)}
                NavigationLink("提案与复盘历史") {NativeCoachHistoryView(store:store)}
                NavigationLink("自动复盘节奏") {NativeCoachCadenceView(store:store)}
                NavigationLink("同群对照与分享") {NativeCoachCohortView(server:server,cohort:$cohort)}
                Button("导入教练响应预览") {importSheet=true}
            }
            if let proposal=imported {Section("当前结果") {NavigationLink {NativeCoachProposalView(store:store,proposal:proposal,readOnly:false)} label:{VStack(alignment:.leading){Text(proposal.title).font(.headline);Text(proposal.summary).lineLimit(3)}}}}
            if let job {Section("服务器任务") {ProgressView();Text(job);Text("仅显示服务器实际状态。刷新后核对结果；取消本机请求不保证取消服务端任务。").font(.caption)}}
            Section("对话") {
                if chat.isEmpty {ContentUnavailableView("尚无对话",systemImage:"bubble.left",description:Text("备份里没有教练消息；不会生成示例回复。"))}
                ForEach(Array(chat.enumerated()),id:\.offset) { _,message in
                    VStack(alignment:.leading,spacing:6) {
                        Text(message["role"]?.string == "user" ? "你" : "教练").font(.caption).foregroundStyle(.secondary)
                        if let text=message["text"]?.string {Text(text).textSelection(.enabled)}
                        else if message["kind"]?.string == "intake" {Text("已提交目标与问卷，见问卷页")}
                        else {Text("消息类型：\(message["kind"]?.string ?? "未知")；原字段已保留")}
                        if let at=message["at"]?.number {Text(Date(timeIntervalSince1970:at/1000),style:.date).font(.caption2)}
                        if let ref=message["ref"]?.string,let value=coach["log"]?.array?.first(where:{$0.object?["id"]?.string == ref}) {CoachHistoryRow(store:store,value:value)}
                    }.frame(maxWidth:.infinity,alignment:message["role"]?.string == "user" ? .trailing : .leading)
                }
            }
            Section("手动请求") {
                Picker("内容",selection:$action){Text("提问").tag("ask");Text("计划建议").tag("review");Text("生成计划").tag("plan");Text("追问修改计划").tag("refine");Text("训练复盘").tag("debrief")}
                if action == "debrief" {
                    Picker("指定训练",selection:$workoutID) {
                        Text("服务器最近一次训练").tag("")
                        ForEach(Array((store.backup?.raw["workouts"]?.array ?? []).enumerated()),id:\.offset) {_,value in if let w=value.object,let id=w["id"]?.string {Text("\(w["d"]?.string ?? "") · \(w["name"]?.string ?? "训练")").tag(id)}}
                    }
                    Text("所选 ID 必须已存在于服务器；本地选择不会上传训练。服务器找不到会返回错误。").font(.caption)
                }
                if action == "refine" {Text("请求服务器修改其当前待处理计划；不是修改已应用的本地训练。没有待处理计划时服务器可拒绝。").font(.caption)}
                TextField("问题 / 计划修改要求 / 复盘备注",text:$question,axis:.vertical).lineLimit(3...8)
                Button("保存本地问题草稿") {store.perform{try $0.setValue(key:"nativeCoachQuestionDraft",value:.string(question))}}
                Button("确认数据披露后请求 AI") {prepareRequest()}.disabled(server.busy || uncertain || job != nil || disclosure?["provider"]?.string == nil || ((action == "ask" || action == "refine") && question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty))
                Text("需先在连接页读取服务商披露。可能产生该服务器的 AI 调用费用；不自动重试。生成计划使用已保存问卷，其他请求只引用服务器已有训练。").font(.caption)
            }
            Section("连接与数据共享") {
                NavigationLink("配置自托管服务器 / 查看服务商") {connection}
                if let d=disclosure {LabeledContent("服务商",value:d["providerLabel"]?.string ?? d["provider"]?.string ?? "未知");LabeledContent("AI 主机",value:d["host"]?.string ?? "未提供")}
                Button("刷新任务与待处理结果") {server.request("/api/coach/status")}.disabled(server.busy || server.endpoint.isEmpty)
                if server.busy {ProgressView();Button("取消本次等待",role:.cancel){server.cancelRequest()}}
                if let lastOutcome {Text(lastOutcome)}
                if uncertain {Text("上次提交结果不确定。先刷新服务器状态核对，不能直接重发。").foregroundStyle(.orange)}
                if error != nil {Text("恢复步骤：先刷新状态；若已失败，可修改内容并重新读取披露，再明确确认重试。不会自动重发。").font(.caption)}
                Text(server.message).font(.caption).foregroundStyle(.secondary)
                if let error {Text(error).foregroundStyle(.red)}
            }
        }.navigationTitle("AI 教练")
        .onAppear {question=store.backup?.raw["nativeCoachQuestionDraft"]?.string ?? ""}
        .onChange(of:server.responseID) {_,_ in receive()}
        .onChange(of:server.endpoint) {_,_ in server.disconnect();clearIdentityState()}
        .onChange(of:server.token) {_,_ in server.cancelRequest();clearIdentityState()}
        .onDisappear {server.cancelRequest()}
        .sheet(isPresented:$importSheet){NavigationStack{CoachResponseImport {value in imported=value;importSheet=false}}}
        .confirmationDialog("允许此次通过服务器向 \(intent?.provider ?? "AI 服务") 发送数据？",isPresented:$confirmation,titleVisibility:.visible) {
            Button("允许这一次并发送") {submit()}
            Button("不发送",role:.cancel){}
        } message: {Text("服务器可能发送计划、训练重量/次数/时间/努力程度/备注、体重与目标、问卷及输入内容。本地训练不自动上传。内容由所示服务商按其隐私条款处理。此同意不保存、不启用后台任务。")}
    }
    private var connection:some View {
        Form {
            TextField("https://你的 openGym 服务器",text:$server.endpoint).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("已有会话令牌（只留内存）",text:$server.token)
            Button("读取 AI 数据披露"){disclosure=nil;server.request("/api/coach/disclosure")}.disabled(server.busy)
            Button("读取教练状态"){server.request("/api/coach/status")}.disabled(server.busy)
            Button("断开并清除认证",role:.destructive){server.disconnect();disclosure=nil;cohort=nil;imported=nil;job=nil}
            Text(server.message)
            Text("自带 API key 的本地 AI 执行器尚未迁移；这里仅连接自托管 openGym，不直接向模型供应商发请求。令牌不会保存或导出。可在服务器账户页完成登录/配对。").font(.caption)
        }.navigationTitle("教练连接")
    }
    private struct CoachRequestIntent {
        let endpoint:String
        let token:String
        let provider:String
        let action:String
        let body:[String:JSONValue]
    }
    private func clearIdentityState(){disclosure=nil;cohort=nil;imported=nil;job=nil;intent=nil;confirmation=false;error=nil;lastOutcome=nil;uncertain=false}
    private func prepareRequest() {
        guard let provider=disclosure?["provider"]?.string else{return}
        do {
            let request=try CoachRequestPresentation.payload(action:action,text:question,profile:coach["profile"],workoutID:workoutID)
            intent=CoachRequestIntent(endpoint:server.endpoint,token:server.token,provider:provider,action:request.path,body:request.body)
        }catch{self.error=error.localizedDescription;return}
        confirmation=true
    }
    private func submit() {
        guard let request=intent,request.endpoint==server.endpoint,request.token==server.token,request.provider==disclosure?["provider"]?.string else{error="连接或披露已改变，请重新确认";return}
        uncertain=true
        server.request(request.action,method:"POST",body:request.body)
        intent=nil;disclosure=nil // no stored consent; every AI request needs a fresh disclosure
    }
    private func receive() {
        guard let value=server.result else {error=server.responseError;return}
        error=nil
        do {
            switch server.completedPath {
            case "/api/coach/disclosure":guard let d=value.object, d["provider"]?.string != nil else {throw GymError.invalidInput("服务商披露缺少 provider，不能发送 AI 请求")};disclosure=d
            case "/api/coach/cohort":cohort=try CoachCohortPresentation(value)
            case "/api/coach/status":
                guard let o=value.object,o["job"] != nil,o["pending"] != nil,(o["job"] == .null || o["job"]?.object != nil),(o["pending"] == .null || o["pending"]?.object != nil) else{throw GymError.invalidInput("教练状态缺少有效 job / pending")};job=o["job"]?.object.map{ "任务：\($0["kind"]?.string ?? "处理中") · \($0["state"]?.string ?? "等待结果")" }
                uncertain=false;lastOutcome=CoachRequestPresentation.outcome(o["last"])
                if let p=o["pending"],p != .null {imported=try CoachPresentation(p)} else {imported=nil}
                if let e=o["lastError"],e != .null {error=CoachChangePresentation.display(e)}
            case "/api/coach/cohort/share":break
            default:
                if let p=value.object?["pending"],p != .null {imported=try CoachPresentation(p);uncertain=false}
                else if value.object?["kind"] != nil {imported=try CoachPresentation(value);uncertain=false}
                else if let id=value.object?["job"]?.object?["id"]?.string,!id.isEmpty {uncertain=false;job="任务 \(id) 已受理；请手动刷新检查结果。"}
                else {throw GymError.invalidInput("服务器未返回有效任务 ID 或教练结果；不能认定请求成功") }
            }
        }catch {self.error=error.localizedDescription}
    }
}
private struct CoachResponseImport:View {
    var accept:(CoachPresentation)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var text=""
    @State private var error:String?
    var body:some View {Form {Text("粘贴真实提案、复盘或 status 响应。只预览，不应用计划或伪造聊天。最多 256 KiB。");TextEditor(text:$text).frame(minHeight:220).font(.system(.caption,design:.monospaced));if let error{Text(error).foregroundStyle(.red)};Button("校验并预览"){do{accept(try CoachPresentation.decode(Data(text.utf8)))}catch{self.error=error.localizedDescription}}}.navigationTitle("导入结果").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}}}
}
private struct NativeCoachHistoryView:View {
    @ObservedObject var store:TrainingStore
    var body:some View {List {
        Section("原项目提案与复盘") {let logs=store.backup?.raw["coach"]?.object?["log"]?.array ?? [];if logs.isEmpty{Text("无历史记录")};ForEach(Array(logs.reversed().enumerated()),id:\.offset){_,value in CoachHistoryRow(store:store,value:value)}}
        Section("本地审阅草稿 · 未应用") {let drafts=store.backup?.raw["nativeCoachReviews"]?.array ?? [];if drafts.isEmpty{Text("无审阅草稿")};ForEach(Array(drafts.reversed().enumerated()),id:\.offset){_,draft in VStack(alignment:.leading){Text(draft.object?["state"]?.string ?? "草稿");if let p=draft.object?["proposal"]{CoachHistoryRow(store:store,value:p)};Text("已选：\(CoachChangePresentation.display(draft.object?["selected"]))").font(.caption)}}}
    }.navigationTitle("教练历史")}
}
private struct CoachHistoryRow:View {
    @ObservedObject var store:TrainingStore
    let value:JSONValue
    var body:some View {
        if let p=try? CoachPresentation(value) {NavigationLink {NativeCoachProposalView(store:store,proposal:p,readOnly:true)} label:{VStack(alignment:.leading){Text(p.title);Text(p.summary).font(.caption).lineLimit(2);if value.object?["dismissed"]?.bool == true{Text("已拒绝").font(.caption)}}}}
        else {Text("无法解析此历史条目，原数据保留；类型：\(value.object?["kind"]?.string ?? "未知")").foregroundStyle(.secondary)}
    }
}
private struct NativeCoachProposalView:View {
    @ObservedObject var store:TrainingStore
    let proposal:CoachPresentation
    let readOnly:Bool
    @State private var selected:Set<String>=[]
    @State private var message:String?
    @State private var discard=false
    var body:some View {
        List {
            Section {Text(proposal.title).font(.title2.bold());Text(proposal.summary).textSelection(.enabled)
                if proposal.raw["dismissed"]?.bool == true {Label("原记录：已拒绝",systemImage:"xmark.circle")}
                let old=(store.backup?.raw["nativeCoachReviews"]?.array ?? []).last { $0.object?["proposal"] == .object(proposal.raw) }
                if let draft=old?.object {LabeledContent("最近本地审阅",value:draft["state"]?.string == "declined-locally" ? "已拒绝（仅本地）" : "已审阅、未应用");LabeledContent("已选建议",value:CoachChangePresentation.display(draft["selected"]));if let at=draft["at"]?.number{Text(Date(timeIntervalSince1970:at/1000),style:.date)}}
                if let evidence=proposal.raw["evidence"]?.object {LabeledContent("依据训练数",value:CoachChangePresentation.display(evidence["sessions"]));Text("\(CoachChangePresentation.display(evidence["from"])) — \(CoachChangePresentation.display(evidence["to"]))").font(.caption)}
                if proposal.raw["planHash"] != nil {Text("尚未重算计划哈希；此提案可能已过期。本页不会覆盖当前计划。").foregroundStyle(.orange)}
            }
            if proposal.kind == "debrief" {debrief}
            if proposal.kind == "create",proposal.routines.isEmpty {Section {Text("此旧记录未保存完整计划；仅能查看现有摘要，不能恢复不存在的动作明细。")}}
            if !proposal.changes.isEmpty {Section("逐项建议") {ForEach(proposal.changes){change in
                VStack(alignment:.leading,spacing:8){
                    if readOnly {Text(change.title).font(.headline)}else{Toggle(change.title,isOn:Binding(get:{selected.contains(change.id)},set:{if $0{selected.insert(change.id)}else{selected.remove(change.id)}})).disabled(!change.selectable)}
                    Text(change.raw["routineName"]?.string ?? "").font(.caption)
                    if let target=change.raw["target"]?.object {Text("目标：\(CoachChangePresentation.display(.object(target)))").font(.caption)}
                    LabeledContent("原值",value:change.before);LabeledContent("建议值",value:change.after)
                    Text(change.reason);Text("状态：\(change.status)\(change.selectable ? "" : " · 不可选择")").font(.caption).foregroundStyle(.secondary)
                }
            }}}
            ForEach(Array(proposal.routines.enumerated()),id:\.offset){_,routine in Section(routine["name"]?.string ?? "训练") {
                if let why=routine["why"]?.string{Text(why)}
                ForEach(Array((routine["ex"]?.array ?? []).enumerated()),id:\.offset){_,ex in let o=ex.object ?? [:];VStack(alignment:.leading){Text(ExerciseCatalogue.name(o["id"]?.string ?? "",backup:store.backup)).font(.headline);ForEach(["sets","reps","repsMin","repsMax","sec","min","speed","inc"],id:\.self){key in if let v=o[key]{LabeledContent(key,value:CoachChangePresentation.display(v))}};if let why=o["why"]?.string{Text(why).font(.caption)}}}
            }}
            if let week=proposal.raw["bundle"]?.object?["week"]?.object {Section("建议排程"){ForEach(week.keys.sorted(),id:\.self){day in LabeledContent("星期索引 \(day)",value:CoachChangePresentation.display(week[day]))}}}
            if !proposal.lines("notes").isEmpty {Section("说明"){ForEach(Array(proposal.lines("notes").enumerated()),id:\.offset){_,note in Text(note)}}}
            if !readOnly {Section("审阅决定"){
                Text("仅保存本地选择/拒绝状态。未迁移安全计划应用、回滚快照与远端 resolve；不会标记计划已应用或远端已处理。").font(.caption)
                Button("保存审阅草稿（未应用）"){save(false)}
                Button("本地拒绝此提案",role:.destructive){discard=true}
                if let message{Text(message)}
            }}
        }.navigationTitle("提案详情").onAppear{
            let allowed=Set(proposal.changes.filter(\.selectable).map(\.id))
            let previous=(store.backup?.raw["nativeCoachReviews"]?.array ?? []).last{$0.object?["proposal"] == .object(proposal.raw)}
            selected=previous?.object?["selected"]?.array.map{Set($0.compactMap(\.string)).intersection(allowed)} ?? allowed
        }
        .confirmationDialog("本地记录拒绝？远端待处理状态不会改变。",isPresented:$discard,titleVisibility:.visible){Button("记录拒绝",role:.destructive){save(true)};Button("取消",role:.cancel){}}
    }
    private var debrief:some View {Group{
        Section("本次复盘"){if let score=proposal.score{LabeledContent("评分",value:"\(score.formatted()) / 10")};if let w=proposal.raw["workout"]?.object{LabeledContent("训练",value:w["name"]?.string ?? "未提供");LabeledContent("日期",value:w["d"]?.string ?? "未提供")}}
        ForEach(["highlights","watch","nextTime"],id:\.self){key in if !proposal.lines(key).isEmpty{Section(["highlights":"做得好","watch":"留意","nextTime":"下次训练"][key] ?? key){ForEach(Array(proposal.lines(key).enumerated()),id:\.offset){_,line in Text(line)}}}}
    }}
    private func save(_ rejected:Bool){do{let draft=try proposal.decisionDraft(selected:rejected ? [] : selected,dismissed:rejected);var drafts=store.backup?.raw["nativeCoachReviews"]?.array ?? [];drafts.append(draft);if store.perform({try $0.setValue(key:"nativeCoachReviews",value:.array(drafts))}){message="已保存本地审阅；训练计划与远端状态均未改变。"}}catch{message=error.localizedDescription}}
}
private struct NativeCoachIntakeView:View {
    @ObservedObject var store:TrainingStore
    @State private var profile:[String:JSONValue]=[:]
    @State private var message:String?
    private func text(_ key:String)->Binding<String>{Binding(get:{profile[key]?.string ?? ""},set:{profile[key] = .string($0)})}
    private func number(_ key:String,_ fallback:Int)->Binding<Int>{Binding(get:{Int(profile[key]?.number ?? Double(fallback))},set:{profile[key] = .number(Double($0))})}
    var body:some View {Form {
        Section("目标与经验") {
            Picker("目标",selection:text("goal")){Text("请选择").tag("");ForEach(["strength","muscle","general","fatloss","endurance"],id:\.self){Text(["strength":"力量","muscle":"增肌","general":"综合体能","fatloss":"减脂","endurance":"耐力"][$0] ?? $0).tag($0)}}
            Picker("训练经验",selection:text("experience")){Text("请选择").tag("");Text("刚开始").tag("new");Text("恢复训练").tag("returning");Text("持续训练").tag("regular")}
        }
        Section("安排") {
            Stepper("每周 \(number("daysPerWeek",3).wrappedValue) 天",value:number("daysPerWeek",3),in:1...7)
            Stepper("每次 \(number("sessionMin",60).wrappedValue) 分钟",value:number("sessionMin",60),in:10...240,step:5)
            ForEach(0..<7){day in Toggle(["周日","周一","周二","周三","周四","周五","周六"][day],isOn:Binding(get:{profile["preferredDays"]?.array?.contains(.number(Double(day))) ?? false},set:{enabled in var days=profile["preferredDays"]?.array ?? [];days.removeAll{$0 == .number(Double(day))};if enabled{days.append(.number(Double(day)))};profile["preferredDays"] = .array(days)}))}
        }
        Section("器械") {ForEach(Array(Set(ExerciseCatalogue.all.compactMap{$0["eq"]?.string})).sorted(),id:\.self){equipment in Toggle(equipment,isOn:Binding(get:{profile["equipment"]?.array?.contains(.string(equipment)) ?? false},set:{enabled in var items=profile["equipment"]?.array ?? [];items.removeAll{$0 == .string(equipment)};if enabled{items.append(.string(equipment))};profile["equipment"] = .array(items)}))}}
        Section("补充信息（可跳过）") {ForEach(["limitations","likes","dislikes","notes"],id:\.self){key in TextField(["limitations":"伤病/限制","likes":"喜欢的动作","dislikes":"不喜欢的动作","notes":"补充"] [key] ?? key,text:text(key),axis:.vertical)}}
        Section {Button("保存问卷到本地") {var coach=store.backup?.raw["coach"]?.object ?? [:];coach["profile"] = .object(profile);if store.perform({try $0.setValue(key:"coach",value:.object(coach))}){message="问卷已保存；未同意或发送任何 AI 数据。"}}.disabled(text("goal").wrappedValue.isEmpty || text("experience").wrappedValue.isEmpty);if let message{Text(message)};Text("保存不等于同意数据共享。未知字段/已有器械仍保留；服务请求须返回教练页单独确认。").font(.caption)}
    }.navigationTitle("教练问卷").onAppear{profile=store.backup?.raw["coach"]?.object?["profile"]?.object ?? ["daysPerWeek":.number(3),"sessionMin":.number(60)]}}
}
private struct NativeCoachCadenceView:View {
    @ObservedObject var store:TrainingStore
    @State private var mode="off"
    @State private var day=0
    @State private var time="18:00"
    @State private var every=4
    @State private var message:String?
    var body:some View {Form {
        Section {Text("节奏设置草稿").font(.headline);Text("原生后台调度与服务器训练同步尚未接入。此页保存草稿，不启用自动 AI 调用，也不更改原项目 coach.cadence。").font(.caption)}
        Picker("复盘频率",selection:$mode){Text("关闭").tag("off");Text("每周").tag("weekly");Text("每 N 次训练").tag("every")}
        if mode == "weekly"{Picker("星期",selection:$day){ForEach(0..<7){Text(["周日","周一","周二","周三","周四","周五","周六"][$0]).tag($0)}};TextField("HH:mm",text:$time)}
        if mode == "every"{Stepper("每 \(every) 次训练",value:$every,in:1...30)}
        Button("保存节奏草稿") {let parts=time.split(separator:":");guard mode != "weekly" || (parts.count == 2 && Int(parts[0]).map{(0...23).contains($0)} == true && Int(parts[1]).map{(0...59).contains($0)} == true) else{message="时间须为 00:00–23:59";return};let value:JSONValue=mode == "weekly" ? .object(["weekly":.object(["day":.number(Double(day)),"time":.string(time)])]) : mode == "every" ? .object(["everyWorkouts":.number(Double(every))]) : .string("off");if store.perform({try $0.setValue(key:"nativeCoachCadenceDraft",value:value)}){message="草稿已保存；未创建任何后台任务。"}}
        if let message{Text(message)}
        Section("备份中的原调度") {Text(CoachChangePresentation.display(store.backup?.raw["coach"]?.object?["cadence"]));Text("保留原设置，不表示本机正在执行。").font(.caption)}
    }.navigationTitle("复盘节奏").onAppear{let draft=store.backup?.raw["nativeCoachCadenceDraft"];if let weekly=draft?.object?["weekly"]?.object{mode="weekly";day=Int(weekly["day"]?.number ?? 0);time=weekly["time"]?.string ?? "18:00"}else if let n=draft?.object?["everyWorkouts"]?.number{mode="every";every=Int(n)}}}
}
private struct NativeCoachCohortView:View {
    @ObservedObject var server:NativeServerSession
    @Binding var cohort:CoachCohortPresentation?
    @State private var share=false
    @State private var confirm=false
    @State private var error:String?
    private var current:CoachCohortPresentation? {cohort}
    var body:some View {List {
        Section {Text("匿名同群对照").font(.headline);Text("仅显示服务器返回的匿名中位数，不代表临床或个人训练建议。人数不足时不显示统计；没有返回不会生成排名。").font(.caption)}
        Section("分享控制") {Toggle("分享匿名汇总",isOn:$share);Button("确认变更分享状态"){confirm=true}.disabled(server.busy || server.endpoint.isEmpty);Button("读取最新统计"){server.request("/api/coach/cohort")}.disabled(server.busy || server.endpoint.isEmpty);if server.busy{ProgressView();Button("取消等待"){server.cancelRequest()}}}
        if let c=current {
            Section("隐私状态") {LabeledContent("实际服务器分享",value:!c.enabled ? "服务未启用；未知" : c.sharing ? "开启" : "关闭");LabeledContent("参与人数",value:CoachChangePresentation.display(c.raw["people"]));LabeledContent("最少人数",value:CoachChangePresentation.display(c.raw["minPeople"]));if !c.ready{Text(!c.enabled ? "服务器未启用同群服务" : c.sharing ? "未达到可显示条件 / 服务不可用" : "未分享，不显示同群统计")}}
            if let sessions=c.sessions {Section("每周训练次数") {LabeledContent("你",value:CoachChangePresentation.display(sessions["you"]));LabeledContent("同群中位数",value:CoachChangePresentation.display(sessions["median"]));if let rank=c.raw["rankPct"]?.number{LabeledContent("服务器百分位",value:"\(rank.formatted())%")}}}
            ForEach(Array(c.exercises.enumerated()),id:\.offset){_,e in Section(e["name"]?.string ?? e["id"]?.string ?? "动作") {LabeledContent("人数",value:CoachChangePresentation.display(e["people"]));LabeledContent("你",value:CoachChangePresentation.display(e["you"]));LabeledContent("中位数",value:CoachChangePresentation.display(e["median"]))}}
        }else{Text("尚未读取实际统计。请先在教练连接页配置服务器。")}
        if let error{Text(error).foregroundStyle(.red)};Text(server.message).font(.caption)
    }.navigationTitle("同群对照").onAppear{share=current?.sharing ?? false}.onDisappear{server.cancelRequest()}
    .onChange(of:server.responseID){_,_ in guard let result=server.result else{error=server.responseError;return};if server.completedPath == "/api/coach/cohort"{do{cohort=try CoachCohortPresentation(result);share=cohort?.sharing ?? false;error=nil}catch{self.error=error.localizedDescription}}else if server.completedPath == "/api/coach/cohort/share"{if result.object?["ok"]?.bool == true{cohort=nil;error="分享设置已返回成功；请读取最新统计确认实际状态。"}else{error="服务器没有确认成功，请重新读取核查。"}}}
    .confirmationDialog(share ? "允许服务器分享匿名训练汇总？" : "关闭匿名分享？",isPresented:$confirm,titleVisibility:.visible){Button(share ? "允许分享" : "关闭分享"){cohort=nil;server.request("/api/coach/cohort/share",method:"POST",body:["share":.bool(share)])};Button("取消",role:.cancel){share=current?.sharing ?? false}}message:{Text("只改变所连接服务器的设置。取消等待不撤销已提交的变更，结果不确定时先读取，不要重复提交。")}
    }
}
private struct NativeCoachSetupView:View {
    @ObservedObject var store:TrainingStore
    @State private var mode="server"
    @State private var provider="anthropic"
    @State private var model=""
    @State private var endpoint=""
    @State private var maxMessage=2000
    @State private var categories:Set<String>=["plan","training","bodyweight","profile"]
    @State private var message:String?
    var body:some View {Form {
        Section("运行方式") {Picker("方式",selection:$mode){Text("自托管 openGym").tag("server");Text("设备端 API key 模式（配置草稿）").tag("device")}}
        if mode == "server" {Section {Text("返回教练主页的连接页配置 HTTPS 服务器，可手动读取披露、状态和发送单次请求。不会同步本机训练。")}}
        else {Section("模型配置草稿") {
            Picker("服务商",selection:$provider){Text("Anthropic").tag("anthropic");Text("OpenAI").tag("openai");Text("Google Gemini").tag("gemini");Text("OpenAI 兼容服务").tag("compatible")}
            TextField("模型名称",text:$model).textInputAutocapitalization(.never)
            TextField("HTTPS 自定义服务地址（可选）",text:$endpoint).textInputAutocapitalization(.never).autocorrectionDisabled()
            Stepper("消息上限 \(maxMessage) 字符",value:$maxMessage,in:100...10000,step:100)
            Text("设备端模型执行器及 Keychain 存储尚未迁移：本页不收集 API key、不执行模型调用、不显示虚假连接成功。保存的是非秘密配置草稿。").font(.caption)
        }}
        Section("拟分享的数据类别") {ForEach(["plan","training","bodyweight","profile"],id:\.self){key in Toggle(["plan":"计划","training":"训练与备注","bodyweight":"体重与目标","profile":"问卷与限制"][key] ?? key,isOn:Binding(get:{categories.contains(key)},set:{if $0{categories.insert(key)}else{categories.remove(key)}}))};Text("这里的选择仅为设备端草稿，不限制自托管服务器当前的数据共享；实际服务器请求前会再次完整披露。").font(.caption)}
        Button("保存非秘密设置草稿") {
            if !endpoint.isEmpty {guard let url=URL(string:endpoint),url.scheme=="https",url.host != nil,url.user == nil,url.password == nil,url.query == nil,url.fragment == nil else{message="地址必须是无嵌入认证、查询或片段的 HTTPS 地址";return}}
            let value:JSONValue = .object(["mode":.string(mode),"provider":.string(provider),"model":.string(model),"endpoint":.string(endpoint),"maxMessage":.number(Double(maxMessage)),"categories":.array(categories.sorted().map(JSONValue.string)),"enabled":.bool(false)])
            if store.perform({try $0.setValue(key:"nativeCoachSetupDraft",value:value)}){message="配置草稿已保存；未激活执行器、授予同意或存储密钥。"}
        }
        if let message{Text(message)}
    }.navigationTitle("教练设置").onAppear{guard let d=store.backup?.raw["nativeCoachSetupDraft"]?.object else{return};mode=d["mode"]?.string ?? "server";provider=d["provider"]?.string ?? "anthropic";model=d["model"]?.string ?? "";endpoint=d["endpoint"]?.string ?? "";maxMessage=Int(min(10000,max(100,d["maxMessage"]?.number ?? 2000)));categories=Set(d["categories"]?.array?.compactMap(\.string) ?? [])}}
}
