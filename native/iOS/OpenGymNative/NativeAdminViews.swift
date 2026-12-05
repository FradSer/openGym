// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore
import UniformTypeIdentifiers

private func adminDate(_ ms:Double?)->String {guard let ms else{return NativeLocalization.lookup("未知")};return Date(timeIntervalSince1970:ms/1000).formatted(.dateTime.year().month().day().hour().minute().locale(NativeLocalization.currentLocale))}
private func nativeAdminEventTitle(_ event: AdminAuditEvent) -> String {
    event.title == event.event ? event.event : NativeLocalization.lookup(event.title)
}
private struct AdminAction:Identifiable {
    let id=UUID();let title:String;let warning:String;let path:String;let body:[String:JSONValue]
    var role:ButtonRole? {
        switch path {
        case "/api/admin/user/disable": return body["disabled"]?.bool == true ? .destructive : nil
        case "/api/admin/user/role": return body["admin"]?.bool == false ? .destructive : nil
        case "/api/admin/user/delete", "/api/admin/user/password-reset", "/api/admin/user/recovery",
             "/api/admin/owner", "/api/admin/coach/disconnect": return .destructive
        default: return nil
        }
    }
}
private struct AdminCode:Identifiable {let id=UUID();let name:String;let code:String;let expires:String}

struct NativeAdminView:View {
    @Bindable var server: NativeServerSession
    @State private var users:[AdminUser]?
    @State private var viewerID:String?
    @State private var error:String?
    @State private var search=""
    @State private var operation:Task<Void,Never>?
    private var owner:Bool{users?.first(where:{$0.id==viewerID})?.owner ?? false}
    var body:some View {List {
        Section {Text(server.endpoint.isEmpty ? NativeLocalization.lookup("请先在账户页连接服务器") : server.endpoint).font(.caption);Button("核实身份并读取管理概览"){load()}.disabled(server.busy);if server.busy{ProgressView();Button("取消请求"){operation?.cancel();server.cancelRequest()}};if let error{Text(error).foregroundStyle(.red)}}
        if let users {
            Section("概览") {LabeledContent("用户",value:String(users.count));LabeledContent("训练中",value:String(users.filter{$0.live != nil}.count));LabeledContent("已禁用",value:String(users.filter(\.disabled).count));LabeledContent("近7天活跃",value:String(users.filter{if let t=$0.lastSync{return Date().timeIntervalSince1970*1000-t<604800000};return false}.count));LabeledContent("当前角色",value:NativeLocalization.lookup(owner ? "所有者" : "管理员"))}
            Section("管理") {NavigationLink("邀请与注册码"){NativeAdminInvitesView(server:server)};NavigationLink("活动审计"){NativeAdminAuditView(server:server,owner:owner)};NavigationLink("AI 教练控制台"){NativeAdminCoachView(server:server)}}
            Section("用户") {ForEach(users.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.id.contains(search)}){user in NavigationLink {NativeAdminUserView(server:server,user:user,viewerID:viewerID ?? "",viewerOwner:owner)} label:{VStack(alignment:.leading,spacing:5){HStack{Text(user.name).font(.headline);if user.owner{Text("所有者").font(.caption)}else if user.admin{Text("管理员").font(.caption)};if user.disabled{Text("已禁用").foregroundStyle(.red).font(.caption)}};Text("\(user.workouts) 次训练 · 最近同步 \(adminDate(user.lastSync))").font(.caption).foregroundStyle(.secondary);if let live=user.live{Text("训练中：\(live["name"]?.string ?? NativeLocalization.lookup("训练")) · \(Int(live["setsDone"]?.number ?? 0))/\(Int(live["setsTotal"]?.number ?? 0)) 组").font(.caption).foregroundStyle(.green)}}}}}
        }else {Section{Text("尚未读取管理员数据。只有手动操作才会连接，不展示示例用户或假成功。").foregroundStyle(.secondary)}}
    }.nativeNavigationTitle("管理员").nativeSearchable(text:$search,prompt:"用户姓名 / ID").onDisappear{operation?.cancel()}}
    private func load(){operation=Task{do{let me=try await server.fetch("/api/me");guard let user=me.object?["user"]?.object,let id=user["id"]?.string,user["admin"]?.bool==true else{throw GymError.invalidInput(NativeLocalization.string("服务器没有确认当前用户具备管理员权限"))};let parsed=try AdminUser.list(try await server.fetch("/api/admin/users"));guard !Task.isCancelled else{return};viewerID=id;users=parsed;error=nil}catch{if !Task.isCancelled{self.error=NativeLocalization.error(error)}}}}
}

private struct NativeAdminUserView:View {
    @Bindable var server: NativeServerSession
    let user:AdminUser
    let viewerID:String
    let viewerOwner:Bool
    @State private var detail:AdminUserDetail?
    @State private var action:AdminAction?
    @State private var code:AdminCode?
    @State private var status="尚未读取详情"
    @State private var operation:Task<Void,Never>?
    @State private var exportFile=BackupFile(data:Data())
    @State private var exporting=false
    @State private var deleted=false
    private var target:AdminUser{detail?.user ?? user}
    private var canManage:Bool{detail != nil && !target.owner && !target.admin && target.id != viewerID && !deleted}
    var body:some View {List {
        Section {Text(target.name).font(.title2.bold());LabeledContent("账户 ID",value:target.id);if let email=target.email{LabeledContent("邮箱",value:email)};LabeledContent("角色",value:NativeLocalization.lookup(target.owner ? "所有者" : target.admin ? "管理员" : "普通用户"));LabeledContent("状态",value:NativeLocalization.lookup(target.disabled ? "禁用" : "启用"));Button("读取 / 刷新详情"){load()}.disabled(server.busy || deleted);Text(NativeLocalization.lookup(status)).font(.caption)}
        if let detail {
            Section("记录概览") {LabeledContent("训练",value:String(detail.workouts.count));LabeledContent("例程",value:String(detail.routineCount));LabeledContent("体重记录",value:String(detail.bodyweightCount));if detail.skippedWorkouts>0{Text("\(detail.skippedWorkouts) 条旧记录结构无效，未纳入显示；原数据未改").font(.caption)};Button("导出此账户详情 JSON"){do{exportFile=BackupFile(data:try JSONEncoder().encode(detail.raw));exporting=true}catch{status=NativeLocalization.error(error)}}}
            Section("训练历史") {ForEach(detail.workouts){workout in VStack(alignment:.leading){Text(workout.name).font(.headline);Text("\(workout.date) · \(workout.completedSetCount) 组 · \(detail.unit)").font(.caption);if let start=workout.start,let end=workout.end,end>=start{Text("\(Int((end-start)/60000)) 分钟 · \((workout.raw["prs"]?.array ?? []).count) PR").font(.caption)};ForEach(workout.entries.indices,id:\.self){i in let entry=workout.entries[i];Text("\(entry.id)：\(entry.sets.filter(\.done).count) 完成组").font(.caption).foregroundStyle(.secondary)}}}}
        }
        Section("账户操作") {
            if canManage {Button(LocalizedStringKey(target.disabled ? "启用账户" : "禁用账户"),role:target.disabled ? nil : .destructive){ask(target.disabled ? "启用账户" : "禁用账户","会改变该账户登录能力；不会删除历史。","/api/admin/user/disable",["disabled":.bool(!target.disabled)])};Button("生成密码重置码"){ask("重置密码","当前密码立即失效并退出全部设备；新码只显示一次，有效期由服务器决定。","/api/admin/user/password-reset")};Button("永久删除账户",role:.destructive){ask("删除账户","将从服务器永久删除此账户及全部训练历史。请先导出。","/api/admin/user/delete")}}
            if detail != nil && viewerOwner && !target.owner && !target.disabled && !deleted {Button(LocalizedStringKey(target.admin ? "撤销管理员" : "设为管理员"),role:target.admin ? .destructive : nil){ask("修改管理员角色","管理员可查看用户数据、禁用账户、管理邀请及教练配置。","/api/admin/user/role",["admin":.bool(!target.admin)])};Button("转移所有权",role:.destructive){ask("转移所有权","目标将拥有最高权限，你将降为管理员。","/api/admin/owner")}}
            if detail != nil && !target.owner && !target.disabled && target.id != viewerID && (!target.admin || viewerOwner) {Button("生成账户恢复码"){ask("恢复账户","立即使目标设备会话失效；保留原密码和Passkey；恢复码只显示一次。","/api/admin/user/recovery")}}
        }.disabled(server.busy)
        if server.busy{Section{ProgressView();Button("取消请求"){operation?.cancel();server.cancelRequest();status=NativeLocalization.string("已取消；远端操作可能仍完成，先刷新确认")}}}
    }.navigationTitle(target.name).onDisappear{operation?.cancel()}
    .confirmationDialog(LocalizedStringKey(action?.title ?? "确认操作"),isPresented:Binding(get:{action != nil},set:{if !$0{action=nil}}),titleVisibility:.visible){Button("确认提交",role:action?.role){if let action{submit(action)};action=nil};Button("取消",role:.cancel){action=nil}} message:{Text("\(target.name) · \(target.id)\n\(action?.warning ?? "")")}
    .sheet(item:$code){value in NavigationStack{Form{Text("\(value.name) 的一次性代码").font(.headline);Text(value.code).font(.title.monospaced()).textSelection(.enabled);Text("失效时间：\(value.expires)");ShareLink("分享代码",item:value.code);Text("仅交给已核实的账户本人；关闭后不能再次读取。")}.nativeNavigationTitle("一次性代码").toolbar{Button("已安全保存，关闭"){code=nil}}}.interactiveDismissDisabled()}
    .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"opengym-account-"+user.id){if case .failure(let error)=$0{status=NativeLocalization.error(error)}}
    }
    private func load(){operation=Task{do{let response=try await server.fetch("/api/admin/user?id="+user.id.addingPercentEncoding(withAllowedCharacters:.alphanumerics)!);let parsed=try AdminUserDetail(response);guard parsed.user.id==user.id else{throw OpenGymServiceError.malformedResponse};guard !Task.isCancelled else{return};detail=parsed;status=NativeLocalization.string("已读取服务器详情")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}
    private func ask(_ title:String,_ warning:String,_ path:String,_ extra:[String:JSONValue]=[:]){var body=extra;body["id"] = .string(target.id);action=AdminAction(title:title,warning:NativeLocalization.lookup(warning),path:path,body:body)}
    private func submit(_ action:AdminAction){operation=Task{do{let response=try await server.fetch(action.path,method:"POST",body:action.body);let receipt=try AdminMutationReceipt(response,requiresOneTimeCode:action.path.hasSuffix("password-reset") || action.path.hasSuffix("recovery"));guard !Task.isCancelled else{return};if let c=receipt.code{code=AdminCode(name:receipt.name ?? target.name,code:c,expires:adminDate(receipt.expires))};deleted=action.path=="/api/admin/user/delete";detail=nil;status=NativeLocalization.string("服务器已确认操作；请刷新读取最新角色与状态")}catch{if !Task.isCancelled{status=NativeLocalization.string("操作未能核实，请先刷新而非盲目重试：\(NativeLocalization.error(error))")}}}}
}

private func adminAcknowledged(_ response:JSONValue)throws {
    guard let object=response.object else{throw OpenGymServiceError.malformedResponse}
    if object["ok"]?.bool==false{throw GymError.invalidInput(object["error"]?.string ?? "服务器没有确认操作成功")}
    guard object["ok"]?.bool==true else{throw OpenGymServiceError.malformedResponse}
}
private struct NativeAdminInvitesView:View {
    @Bindable var server: NativeServerSession
    @State private var invites:[AdminInvite]=[]
    @State private var loaded=false
    @State private var inviteOnly:Bool?
    @State private var note=""
    @State private var status="尚未读取"
    @State private var revoked:AdminInvite?
    @State private var operation:Task<Void,Never>?
    var body:some View {List {
        Section{Button("读取邀请列表"){load()}.disabled(server.busy);if let inviteOnly{Text(LocalizedStringKey(inviteOnly ? "注册需要邀请码，每个代码只能使用一次" : "当前开放注册，邀请码用于记录邀请关系"))};Text(NativeLocalization.lookup(status)).font(.caption)}
        Section("创建邀请"){TextField("备注（最多60字符）",text:$note);Button("生成新邀请码"){create()}.disabled(server.busy)}
        ForEach([false,true],id:\.self){used in Section(LocalizedStringKey(used ? "已使用" : "未使用")){ForEach(invites.filter{$0.used==used}){invite in VStack(alignment:.leading){Text(invite.code).font(.headline.monospaced()).textSelection(.enabled);if !invite.note.isEmpty{Text(invite.note)};if used{Text("使用者：\(invite.usedByName ?? invite.usedBy ?? NativeLocalization.lookup("未知"))").font(.caption)}else{
            NativeActionRow {
                ShareLink(item:invite.code) {Text("分享代码").nativeActionTarget()}
                Button(role:.destructive) {revoked=invite} label: {Text("撤销").nativeActionTarget()}
            }.buttonStyle(.borderless)
        };if let created=invite.created{Text(created).font(.caption).foregroundStyle(.secondary)}}};if loaded && invites.filter({$0.used==used}).isEmpty{Text("没有此类邀请").foregroundStyle(.secondary)}}}
        if server.busy{Section{ProgressView();Button("取消"){operation?.cancel();server.cancelRequest()}}}
    }.nativeNavigationTitle("邀请").onDisappear{operation?.cancel()}
    .confirmationDialog("撤销邀请码？",isPresented:Binding(get:{revoked != nil},set:{if !$0{revoked=nil}})){Button("撤销",role:.destructive){if let revoked{revoke(revoked)};revoked=nil}} message:{Text("\(revoked?.code ?? "") 将无法再用于注册；已有账户不受影响。")}}
    private func load(){operation=Task{do{let result=try await server.fetch("/api/admin/invites");let rows=try AdminInvite.list(result);guard !Task.isCancelled else{return};invites=rows;inviteOnly=result.object?["invite_only"]?.bool;loaded=true;status=NativeLocalization.string("已读取")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}
    private func create(){operation=Task{do{let result=try await server.fetch("/api/admin/invites/new",method:"POST",body:["note":.string(String(note.prefix(60)))]);guard let raw=result.object?["invite"]?.object else{throw OpenGymServiceError.malformedResponse};let invite=try AdminInvite(raw);guard !Task.isCancelled else{return};invites.removeAll{$0.code==invite.code};invites.insert(invite,at:0);note="";status=NativeLocalization.string("已生成邀请码；请使用分享或文本选择复制")}catch{if !Task.isCancelled{status=NativeLocalization.string("操作未能核实，请先刷新而非盲目重试：\(NativeLocalization.error(error))")}}}}
    private func revoke(_ invite:AdminInvite){operation=Task{do{let response=try await server.fetch("/api/admin/invites/revoke",method:"POST",body:["code":.string(invite.code)]);try adminAcknowledged(response);guard !Task.isCancelled else{return};invites.removeAll{$0.code==invite.code};status=NativeLocalization.string("邀请码已撤销")}catch{if !Task.isCancelled{status=NativeLocalization.string("操作未能核实，请先刷新而非盲目重试：\(NativeLocalization.error(error))")}}}}
}

private struct NativeAdminAuditView:View {
    @Bindable var server: NativeServerSession
    let owner:Bool
    @State private var category=""
    @State private var events:[AdminAuditEvent]=[]
    @State private var next:Double?
    @State private var total:Int?
    @State private var status="尚未读取"
    @State private var confirm=false
    @State private var operation:Task<Void,Never>?
    var body:some View {List {
        Section{Picker("分类",selection:$category){Text("全部").tag("");Text("登录").tag("auth");Text("管理").tag("admin");Text("失败").tag("fail")}.disabled(server.busy).onChange(of:category){_,_ in events=[];next=nil;total=nil;status=NativeLocalization.string("分类已更改，请读取")};Button("读取最新记录"){load(more:false)}.disabled(server.busy);Text(NativeLocalization.lookup(status)).font(.caption);if let total{Text("共 \(total) 条，当前 \(events.count) 条")}}
        Section("事件"){ForEach(events){event in VStack(alignment:.leading,spacing:5){HStack{Text(nativeAdminEventTitle(event)).font(.headline);if !event.ok{Label("失败",systemImage:"exclamationmark.circle").foregroundStyle(.red).font(.caption)}};Text((event.personMissing ? NativeLocalization.lookup("未知调用者") : event.person)+(event.target.map{" → "+$0} ?? ""));if let message=event.message{Text(message).font(.caption).foregroundStyle(.secondary)};Text(adminDate(event.timestamp)).font(.caption)}}}
        if next != nil{Section{Button("加载更多"){load(more:true)}.disabled(server.busy)}}
        if owner{Section{Button("清除审计日志",role:.destructive){confirm=true}.disabled(server.busy);Text("仅所有者可清除；服务器仍会记录这次清除操作。").font(.caption)}}
        if server.busy{Section{ProgressView();Button("取消"){operation?.cancel();server.cancelRequest()}}}
    }.nativeNavigationTitle("活动审计").onDisappear{operation?.cancel()}.confirmationDialog("清除全部服务器审计？",isPresented:$confirm){Button("清除",role:.destructive){operation=Task{do{let r=try await server.fetch("/api/admin/audit/clear",method:"POST",body:[:]);try adminAcknowledged(r);guard !Task.isCancelled else{return};events=[];next=nil;total=nil;status=NativeLocalization.string("服务器确认清除；请读取最新记录")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}}}
    private func load(more:Bool){let selected=category;let cursor=more ? next : nil;operation=Task{do{let path="/api/admin/audit?limit=50&cat="+selected+(cursor.map{"&before="+String(format:"%.0f",$0)} ?? "");let page=try AdminAuditPage(try await server.fetch(path));guard !Task.isCancelled,selected==category else{return};if more {let ids=Set(events.map(\.id));events += page.events.filter{!ids.contains($0.id)}}else{events=page.events};next=page.nextBefore;total=page.total;status=NativeLocalization.lookup(page.enabled==false ? "服务器关闭了审计" : "已读取")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}
}

private struct NativeAdminCoachView:View {
    @Bindable var server: NativeServerSession
    @State private var snapshot:AdminCoachSnapshot?
    @State private var status="尚未读取"
    @State private var provider=""
    @State private var model=""
    @State private var endpoint=""
    @State private var enabled=false
    @State private var daily=10
    @State private var instanceDaily=100
    @State private var messageLimit=2000
    @State private var outputLimit=8192
    @State private var credential=""
    @State private var credentialType="apikey"
    @State private var account=""
    @State private var models:[String]=[]
    @State private var action:AdminAction?
    @State private var operation:Task<Void,Never>?
    var body:some View {Form {
        Section{Button("读取教练配置与运行状态"){load()}.disabled(server.busy);Text(NativeLocalization.lookup(status)).font(.caption)}
        if let snapshot {
            Section("运行概览") {LabeledContent("运行状态",value:NativeLocalization.lookup(snapshot.enabled ? "已启用" : "已关闭"));LabeledContent("当前提供商",value:snapshot.providers.first(where:{$0.id==snapshot.provider})?.label ?? snapshot.provider);LabeledContent("模型",value:snapshot.raw["model"]?.string ?? NativeLocalization.lookup("未配置"));LabeledContent("今日请求",value:String(snapshot.jobsToday));LabeledContent("凭据",value:nativeServiceField(snapshot.authState));LabeledContent("运行时",value:NativeLocalization.lookup(snapshot.runtimeOK==true ? "可用" : snapshot.runtimeOK==false ? "不可用" : "未知"));if let error=snapshot.runtimeError{Text(error).foregroundStyle(.red)}}
            Section("提供商与模型") {
                Toggle("启用教练",isOn:$enabled)
                Picker("提供商",selection:$provider){ForEach(snapshot.providers){p in Text(p.connected ? NativeLocalization.string("\(p.label) · 已连接") : p.label).tag(p.id)}}
                if snapshot.providers.first(where:{$0.id==provider})?.configurableEndpoint==true{TextField("HTTPS 兼容地址",text:$endpoint).textInputAutocapitalization(.never)}
                TextField("模型 ID",text:$model).textInputAutocapitalization(.never)
                if !models.isEmpty{Picker("服务器列出的模型",selection:$model){Text("手动输入").tag("");ForEach(models,id:\.self){Text($0).tag($0)}}}
                Button("读取提供商模型列表"){runModels()}.disabled(server.busy)
                Button("保存配置"){var body:[String:JSONValue]=["enabled":.bool(enabled),"provider":.string(provider),"model":.string(model)];if snapshot.providers.first(where:{$0.id==provider})?.configurableEndpoint==true{body["baseUrl"] = .string(endpoint)};ask("保存提供商配置","更换提供商会改变之后请求的数据接收方；不会自动发起AI调用。","/api/admin/coach/config",body)}
            }.disabled(server.busy)
            Section("凭据") {Picker("类型",selection:$credentialType){Text("API Key").tag("apikey");Text("CLI Token").tag("cli-token")};SecureField("密钥 / token",text:$credential).textInputAutocapitalization(.never);if credentialType=="cli-token"{TextField("账户标识",text:$account)};Button("保存到当前服务器"){var body:[String:JSONValue]=["type":.string(credentialType),"token":.string(credential)];if credentialType=="cli-token"{body["account"] = .string(account)};ask("保存提供商凭据","凭据将发送到所连接的服务器，不进入本地备份。请核对服务器地址。","/api/admin/coach/connect",body);credential=""}.disabled(credential.isEmpty || server.busy);Button("移除当前提供商凭据",role:.destructive){ask("移除凭据","之后的教练请求可能无法运行。","/api/admin/coach/disconnect",["provider":.string(snapshot.provider)])}.disabled(server.busy);Text("不会显示已有密钥；连接状态不可读与没有凭据是不同状态。").font(.caption)}
            Section("限额") {Stepper("每用户每日 \(daily)",value:$daily,in:0...200);Stepper("实例每日 \(instanceDaily)",value:$instanceDaily,in:0...5000);Stepper("消息长度 \(messageLimit)",value:$messageLimit,in:200...4000,step:100);Stepper("输出Token \(outputLimit)",value:$outputLimit,in:1024...65536,step:1024);Button("保存限额"){ask("修改限额","0表示不限制每日次数；这不是消费预算承诺。","/api/admin/coach/config",["caps":.object(["perProfileDaily":.number(Double(daily)),"instanceDaily":.number(Double(instanceDaily))]),"maxMessageLen":.number(Double(messageLimit)),"maxOutputTokens":.number(Double(outputLimit))])}}.disabled(server.busy)
            Section("最近运行") {let rows=(snapshot.raw["recent"]?.array ?? []).compactMap(\.object);ForEach(rows.indices,id:\.self){i in let row=rows[i];VStack(alignment:.leading){HStack{Text(nativeServiceField(row["kind"]?.string ?? "请求"));Spacer();Text(nativeServiceField(row["outcome"]?.string ?? "未知"))};if let error=row["errorClass"]?.string{Text(error).foregroundStyle(.red)};Text(adminDate(row["at"]?.number)).font(.caption);if let ms=row["ms"]?.number{Text("\(Int(ms)) ms").font(.caption)}}};if rows.isEmpty{Text("没有最近记录")}}
        }
        if server.busy{Section{ProgressView();Button("取消请求"){operation?.cancel();server.cancelRequest()}}}
    }.nativeNavigationTitle("教练管理").onDisappear{operation?.cancel();credential=""}
    .confirmationDialog(LocalizedStringKey(action?.title ?? "确认"),isPresented:Binding(get:{action != nil},set:{if !$0{action=nil}})){Button("确认提交",role:action?.role){if let action{submit(action)};action=nil};Button("取消",role:.cancel){action=nil}} message:{Text("服务器：\(server.endpoint)\n\(action?.warning ?? "")")}}
    private func ask(_ title:String,_ warning:String,_ path:String,_ body:[String:JSONValue]){action=AdminAction(title:title,warning:NativeLocalization.lookup(warning),path:path,body:body)}
    private func load(){operation=Task{do{let value=try AdminCoachSnapshot(try await server.fetch("/api/admin/coach"));guard !Task.isCancelled else{return};snapshot=value;provider=value.provider;model=value.raw["model"]?.string ?? "";endpoint=value.raw["baseUrl"]?.string ?? "";enabled=value.enabled;models=value.models;daily=Int(max(0,min(200,value.raw["caps"]?.object?["perProfileDaily"]?.number ?? 10)));instanceDaily=Int(max(0,min(5000,value.raw["caps"]?.object?["instanceDaily"]?.number ?? 100)));messageLimit=Int(max(200,min(4000,value.raw["maxMessageLen"]?.number ?? 2000)));outputLimit=Int(max(1024,min(65536,value.raw["maxOutputTokens"]?.number ?? 8192)));status=NativeLocalization.string("已读取；编辑尚未提交")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}
    private func submit(_ action:AdminAction){operation=Task{do{let response=try await server.fetch(action.path,method:"POST",body:action.body);try adminAcknowledged(response);guard !Task.isCancelled else{return};status=NativeLocalization.string("服务器已确认；请刷新核对新配置")}catch{if !Task.isCancelled{status=NativeLocalization.string("操作未能核实，请先刷新而非盲目重试：\(NativeLocalization.error(error))")}}}}
    private func runModels(){operation=Task{do{let response=try await server.fetch("/api/admin/coach/models",method:"POST",body:[:]);let values=try AdminCoachSnapshot.modelList(response);guard !Task.isCancelled else{return};models=values;status=NativeLocalization.string("读取 \(String(describing: models.count)) 个模型；尚未发起推理请求")}catch{if !Task.isCancelled{status=NativeLocalization.error(error)}}}}
}
