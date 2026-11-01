// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Foundation
import Combine
import UniformTypeIdentifiers
import OpenGymCore
#if canImport(UserNotifications)
import UserNotifications
#endif
#if canImport(HealthKit)
import HealthKit
#endif
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif
#if canImport(CoreLocation)
import CoreLocation
#endif
#if canImport(UIKit)
import UIKit
#endif

private struct NativePreference: Identifiable {
    let key: String
    let title: String
    let kind: Kind
    var id: String { key }
    enum Kind { case toggle(Bool), choice([String], String), seconds(Int), text(String) }
}
private struct NativeSettingsPage: Identifiable {
    let id: String
    let title: String
    let icon: String
    let rows: [NativePreference]
}
private let settingsPages: [NativeSettingsPage] = [
    .init(id:"workout",title:"训练",icon:"figure.strengthtraining.traditional",rows:[
        .init(key:"restSec",title:"组间休息（秒）",kind:.seconds(90)),.init(key:"restPauseSec",title:"Rest-pause 休息（秒）",kind:.seconds(15)),.init(key:"warmupRestSec",title:"热身组休息（秒）",kind:.seconds(30)),
        .init(key:"effort",title:"努力程度",kind:.choice(["none","rir","rpe"],"none")),.init(key:"logRef",title:"动作参考记录",kind:.choice(["last","best"],"last")),.init(key:"workoutView",title:"训练布局",kind:.choice(["cards","list","compact"],"cards")),.init(key:"collapseCompleted",title:"折叠已完成动作",kind:.toggle(false)),.init(key:"skipCompleted",title:"跳过已完成动作",kind:.toggle(false)),.init(key:"weighIn",title:"训练前称重",kind:.toggle(true)),.init(key:"keepAwake",title:"保持亮屏",kind:.toggle(true)),.init(key:"gifSize",title:"动作动画",kind:.choice(["full","small","hidden"],"full"))]),
    .init(id:"advanced",title:"训练微调",icon:"slider.horizontal.3",rows:[
        .init(key:"startFrom",title:"计划训练起点",kind:.choice(["plan","last"],"plan")),.init(key:"lastFrom",title:"上次记录范围",kind:.choice(["routine","any"],"routine")),.init(key:"timedSetOvertime",title:"达到目标后继续计时",kind:.toggle(false)),.init(key:"wc.steppers",title:"重量与次数步进按钮",kind:.toggle(false)),.init(key:"wc.setShortcuts",title:"递减组与短休组快捷键",kind:.toggle(false)),.init(key:"wc.swipeSets",title:"滑动操作",kind:.toggle(true)),.init(key:"wc.exerciseChips",title:"顶部动作导航",kind:.toggle(false)),.init(key:"wc.muscleMap",title:"顶部肌群图",kind:.toggle(false)),.init(key:"wc.pairButtons",title:"超级组按钮",kind:.toggle(false)),.init(key:"wc.exerciseButtons",title:"动作移动替换按钮",kind:.toggle(false))]),
    .init(id:"alerts",title:"计时提醒偏好",icon:"speaker.wave.2",rows:[
        .init(key:"sound",title:"声音",kind:.toggle(true)),.init(key:"restSound",title:"声音类型",kind:.choice(["chime","classic","bell","beep","whistle","soft"],"chime")),.init(key:"soundOnSilent",title:"静音时播放",kind:.toggle(false)),.init(key:"vibrate",title:"振动",kind:.toggle(true)),.init(key:"timerFlash",title:"闪烁屏幕",kind:.toggle(false))]),
    .init(id:"reminders",title:"训练提醒偏好",icon:"bell",rows:[
        .init(key:"reminder.on",title:"训练日提醒",kind:.toggle(false)),.init(key:"reminder.time",title:"提醒时间 HH:mm",kind:.text("08:00")),.init(key:"reminder.nudge",title:"错过训练后提醒",kind:.toggle(false)),.init(key:"reminder.tone",title:"提醒语气",kind:.choice(["friendly","guilt","drill"],"friendly"))]),
    .init(id:"units",title:"单位与语言",icon:"ruler",rows:[
        .init(key:"lang",title:"语言（部分文案已翻译）",kind:.choice(["en","zh","zh-TW","de","de-CH","es","fr","it","pt","pt-BR","pl","tr","ru","uk","ko","hi","bn","th","hu","sv","ar"],"en")),.init(key:"wdec",title:"重量小数位",kind:.seconds(1)),.init(key:"speedUnit",title:"速度单位",kind:.choice(["kmh","mph"],"kmh")),.init(key:"oneRmFormula",title:"1RM 公式偏好",kind:.choice(["epley","brzycki","lombardi","oconner","mayhew","wathan","lander","weighted"],"epley")),.init(key:"volumeWarmups",title:"容量计算包含热身",kind:.toggle(false))]),
    .init(id:"look",title:"外观与首页",icon:"paintpalette",rows:[
        .init(key:"theme",title:"主题",kind:.choice(["dark","light","system"],"dark")),.init(key:"accent",title:"强调色",kind:.choice(["lime","blue","purple","orange","pink","red","teal"],"lime")),.init(key:"body",title:"身体图偏好",kind:.choice(["male","female"],"male")),.init(key:"exFigure",title:"动作示意图偏好",kind:.choice(["male","female"],"male")),.init(key:"checkIn",title:"健身房签到卡",kind:.toggle(true)),.init(key:"showWeightCard",title:"首页体重卡",kind:.toggle(true)),.init(key:"connStatus",title:"连接状态",kind:.toggle(true))]),
    .init(id:"themes",title:"季节主题偏好",icon:"sparkles",rows:[
        .init(key:"seasonal.halloween",title:"万圣节",kind:.choice(["auto","on","off"],"auto")),.init(key:"seasonal.halloweenWorkout",title:"训练时使用",kind:.toggle(true)),.init(key:"seasonal.halloweenColors",title:"节日配色",kind:.toggle(false))])
]

struct NativeSettingsView: View {
    @ObservedObject var store: TrainingStore
    @State private var search = ""
    var body: some View {
        List {
            Section { Label("仅本地 · 没有连接服务器",systemImage:"externaldrive"); Text("偏好会保存在备份中；注明尚未接入的平台功能不会自动生效。").font(.caption).foregroundStyle(.secondary) }
            Section("应用设置") {
                NavigationLink("应用图标"){NativeAppIconSettings()}
                NativeSeasonDecoration(backup:store.backup)
                ForEach(settingsPages.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.rows.contains(where: { $0.title.localizedCaseInsensitiveContains(search) }) }) { page in
                    NavigationLink { NativePreferencePage(store:store,page:page) } label: { Label(page.title,systemImage:page.icon) }
                }
            }
            Section("训练资源") {
                NavigationLink("装备与器械") { NativeEquipmentSettings(store:store) }
                NavigationLink("AI 教练") { NativeCoachHubView(store:store) }
                NavigationLink("Apple Watch 与权限") { NativePlatformSettings() }
                NavigationLink("健身房提醒") { NativeGymSettings() }
            }
            Section("数据与账户") {
                NavigationLink("数据与备份") { NativeDataSettings(store:store) }
                NavigationLink("连接服务器 / 登录 / 管理") { NativeAccountView(store:store) }
                NavigationLink("入门") { NativeOnboarding() }
            }
            Section("关于") {
                Text("openGym Native · SwiftUI 迁移版")
                Text("上游 b6cfe2b · AGPL-3.0-or-later").font(.caption)
                Link("查看开源项目",destination:URL(string:"https://github.com/DuarteSantos8/openGym")!)
                Text("不是 App Store 成品。未在 Apple SDK 上编译、运行或验收。无 WebView、React 或受限训练媒体。").font(.caption).foregroundStyle(.secondary)
            }
        }.navigationTitle("设置").searchable(text:$search,prompt:"搜索设置")
    }
}
private struct NativePreferencePage: View {
    @ObservedObject var store: TrainingStore
    let page: NativeSettingsPage
    private func value(_ key:String)->JSONValue? {
        if key == "restSound",store.backup?.raw["classicChime"]?.bool == true{return .string("classic")}
        if key == "effort",store.backup?.raw["effort"] == nil || store.backup?.raw["effort"] == .null,store.backup?.raw["showRir"]?.bool == true{return .string("rir")}
        let parts=key.split(separator:".").map(String.init)
        let root=store.backup?.raw[parts[0]]
        return parts.count == 1 ? root : root?.object?[parts[1]]
    }
    private func save(_ key:String,_ value:JSONValue) {
        let parts=key.split(separator:".").map(String.init)
        if parts.count == 1 { store.perform { try $0.setValue(key:key,value:value) } }
        else { var object=store.backup?.raw[parts[0]]?.object ?? [:]; object[parts[1]]=value
            if parts[0] == "reminder" { object["tz"] = .string(TimeZone.current.identifier) }
            store.perform { try $0.setValue(key:parts[0],value:.object(object)) }
        }
    }
    var body: some View {
        Form {
            Section { Text("可编辑并保存原项目偏好。主题/强调色、训练布局、首页显示和季节装饰已有原生呈现；训练页保持亮屏已接入。声音、振动及后台通知仍需平台接入/验收；保存偏好不等于系统授权。").font(.caption).foregroundStyle(.secondary) }
            ForEach(page.rows) { row in
                switch row.kind {
                case .toggle(let fallback): Toggle(LocalizedStringKey(row.title),isOn:Binding(get:{value(row.key)?.bool ?? fallback},set:{save(row.key,.bool($0))}))
                case .choice(let options,let fallback): Picker(LocalizedStringKey(row.title),selection:Binding(get:{value(row.key)?.string ?? fallback},set:{save(row.key,.string($0))})) { ForEach(options,id:\.self) { Text($0).tag($0) } }
                case .seconds(let fallback): Stepper(value:Binding(get:{Int(min(row.key == "wdec" ? 2 : 3600,max(row.key == "wdec" ? 1 : 0,value(row.key)?.number ?? Double(fallback))))},set:{save(row.key,.number(Double($0)))}),in:row.key == "wdec" ? 1...2 : 0...3600) { Text("\(row.title)：\(Int(min(row.key == "wdec" ? 2 : 3600,max(row.key == "wdec" ? 1 : 0,value(row.key)?.number ?? Double(fallback)))))") }
                case .text(let fallback):
                    DatePicker(LocalizedStringKey(row.title),selection:Binding(get:{let parts=(value(row.key)?.string ?? fallback).split(separator:":").compactMap {Int($0)};return Calendar.current.date(from:DateComponents(hour:parts.count==2 ? parts[0] : 8,minute:parts.count==2 ? parts[1] : 0)) ?? Date()},set:{date in let c=Calendar.current.dateComponents([.hour,.minute],from:date);save(row.key,.string(String(format:"%02d:%02d",c.hour ?? 8,c.minute ?? 0)))}),displayedComponents:.hourAndMinute)

                }
            }
            if page.id == "units" { Section("重量单位") { Picker("重量单位",selection:Binding(get:{store.backup?.unit ?? "kg"},set:{ value in store.perform {try $0.changeUnit(to:value)} })) {Text("kg").tag("kg");Text("lb").tag("lb")};Text("切换通过核心转换支持的重量字段，不直接改标签；复杂覆盖不支持时会拒绝。").font(.caption) } }
        }.navigationTitle(Text(LocalizedStringKey(page.title)))
    }
}

private struct NativeEquipmentSettings: View {
    @ObservedObject var store: TrainingStore
    @State private var name=""
    @State private var equipment=""
    private var profiles:[[String:JSONValue]] { (store.backup?.raw["equipProfiles"]?.array ?? []).compactMap(\.object) }
    var body: some View {
        Form {
            Section("装备档案") {
                Toggle("按装备筛选",isOn:Binding(get:{store.backup?.raw["equipFilterOn"]?.bool ?? false},set:{ v in store.perform { try $0.setValue(key:"equipFilterOn",value:.bool(v)) } }))
                ForEach(profiles.indices,id:\.self) { index in
                    let item=profiles[index]
                    HStack { VStack(alignment:.leading) { Text(item["name"]?.string ?? "档案"); Text((item["equipment"]?.array ?? []).compactMap(\.string).joined(separator:", ")).font(.caption) }
                        Spacer()
                        Button(store.backup?.raw["activeEquipId"]?.string == item["id"]?.string ? "当前" : "使用") { store.perform { try $0.setValue(key:"activeEquipId",value:item["id"] ?? .null) } }
                    }.swipeActions { Button("删除",role:.destructive) { if let id=item["id"]?.string { store.perform { try $0.remove(collection:"equipProfiles",id:id) } } } }
                }
                TextField("档案名称",text:$name)
                TextField("器械类别，英文逗号分隔",text:$equipment)
                Button("添加档案") { let types=equipment.split(separator:",").map { JSONValue.string($0.trimmingCharacters(in:.whitespaces)) }; guard !name.trimmingCharacters(in:.whitespaces).isEmpty else {return}; if store.perform({try $0.upsert(collection:"equipProfiles",item:["id":.string(UUID().uuidString),"name":.string(name),"equipment":.array(types),"accV":.number(2)])}) { name="";equipment="" } }
            }
            Section("器械重量与库存") {
                NavigationLink("你的杠铃 · 空杆默认重量"){NativeInventoryEditor(store:store,kind:.bars)}
                NavigationLink("杠铃片 · 每规格数量"){NativeInventoryEditor(store:store,kind:.plates)}
                NavigationLink("哑铃 · 库存与预设"){NativeInventoryEditor(store:store,kind:.dumbbells)}
                Text("编辑仅改变器械偏好，不重写历史重量；配重/进阶算法的接入情况见功能差异说明。").font(.caption)
            }
        }.navigationTitle("装备")
    }

}

struct NativeDataSettings: View {
    @ObservedObject var store: TrainingStore
    @State private var importing=false
    @State private var folderMode=false
    @State private var folder:URL?
    @State private var folderStatus="尚未选择目录；自动备份未启用"
    @State private var exporting=false
    @State private var exportFile=BackupFile(data:Data())
    @State private var pending:Data?
    @State private var report=false
    @State private var confirmReset=false
    @State private var importSummary:BackupImportSummary?
    var body: some View {
        Form {
            Section("原始数据") {
                Button("导出备份 JSON") { do { exportFile=BackupFile(data:try store.exportData());exporting=true } catch {store.error=error.localizedDescription} }
                Button("导入备份 JSON") { folderMode=false;importing=true }.disabled(store.backup?.active != nil)
                ShareLink("分享普通组 CSV 文本",item:csv)
                Button("图形训练报告 / PDF"){report=true}
                Text("CSV 仅包含已完成的普通标量组，复杂组请导出 JSON。JSON 导入会替换当前数据，请先备份。").font(.caption)
            }
            Section {NavigationLink("CSV / ZIP 文件导入预览"){NativeExternalImport(store:store)};NavigationLink("从 Hevy API 读取并预览"){NativeHevyImportView()}}
            Section("备份保存位置") {
                Text(folderStatus).font(.caption)
                Button("选择备份文件夹") {folderMode=true;importing=true}
                Button("立即保存一份 JSON 到所选目录") {writeFolderBackup()}.disabled(folder==nil)
                Text("目录授权仅在本次页面保留。自动后台备份/持续监控尚未实现；不会把选择目录当作自动备份已打开。").font(.caption)
            }
            Section("尚未移植") { Text("媒体 ZIP 解包、第三方/Hevy/Apple Health 导入写入、自动后台备份尚未实现。用户本机媒体可在训练/动作详情管理；CSV和Hevy读取只预览，图形PDF可由本页打开。").font(.caption) }
            Section { Button("重置本地数据",role:.destructive) {confirmReset=true}.disabled(store.backup?.active != nil) }
        }.navigationTitle("数据与备份")
        .sheet(isPresented:$report){NativeGraphicalReportView(store:store)}
        .fileExporter(isPresented:$exporting,document:exportFile,contentType:.json,defaultFilename:"opengym-backup") { if case .failure(let error)=$0 {store.error=error.localizedDescription} }
        .fileImporter(isPresented:$importing,allowedContentTypes:folderMode ? [.folder] : [.json]) { result in
            do { let url=try result.get();if folderMode {folder=url;folderStatus="已选择："+url.lastPathComponent;return};let scoped=url.startAccessingSecurityScopedResource();defer {if scoped {url.stopAccessingSecurityScopedResource()}};let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=10*1024*1024 else{throw GymError.invalidInput("文件超过 10 MiB")};let data=try Data(contentsOf:url);let backup=try OpenGymBackup.decode(data);importSummary=BackupImportSummary(incoming:backup,current:store.backup);pending=data } catch {store.error=error.localizedDescription}
        }
        .sheet(isPresented:Binding(get:{pending != nil},set:{if !$0 {pending=nil;importSummary=nil}})) {
            NavigationStack { if let importSummary {NativeJSONImportSummary(summary:importSummary,canImport:store.backup?.active == nil,onCancel:{pending=nil},onImport:{if let pending,store.perform({try $0.importBackup(pending)}) {self.pending=nil}})} }
        }
        .confirmationDialog("删除全部本地训练与设置？",isPresented:$confirmReset) {Button("确认重置",role:.destructive) {store.perform {try $0.importBackup(OpenGymBackup().encoded())}}} message:{Text("只影响本机；不可撤销。服务器账户不会删除。")}
    }
    private func writeFolderBackup() {
        guard let folder else{return};let scoped=folder.startAccessingSecurityScopedResource();defer{if scoped{folder.stopAccessingSecurityScopedResource()}}
        do {let data=try store.exportData();let name="opengym-"+ISO8601DateFormatter().string(from:Date()).replacingOccurrences(of:":",with:"-")+"-"+UUID().uuidString.prefix(8)+".json";let destination=folder.appendingPathComponent(name);try data.write(to:destination,options:.atomic);folderStatus="已保存："+name}catch{store.error=error.localizedDescription}
    }
    private var csv:String {
        func cell(_ s:String)->String {CSVExport.textCell(s)}
        var rows=["date,workout,exercise,weight,reps,unit"]
        for w in store.backup?.workouts ?? [] { for e in w.entries {for s in e.sets where s.done && s.isEditable {rows.append([w.date,w.name,e.id,String(s.weight ?? 0),String(s.reps ?? 0),store.backup?.unit ?? "kg"].map(cell).joined(separator:","))}} }
        return rows.joined(separator:"\n")
    }
}

struct NativePlatformSettings:View {
    @StateObject private var bridge=NativePlatformBridge()
    @Environment(\.openURL) private var openURL
    @AppStorage("native.watch.enabled") private var watchEnabled=true
    @AppStorage("native.watch.autoShow") private var autoShow=true
    @AppStorage("native.watch.restHaptics") private var restHaptics=true
    @AppStorage("native.watch.show.clip") private var showClip=true
    @AppStorage("native.watch.show.hr") private var showHR=true
    @AppStorage("native.watch.show.last") private var showLast=true
    @AppStorage("native.watch.show.elapsed") private var showElapsed=false
    @AppStorage("native.watch.show.kcal") private var showKcal=false
    @AppStorage("native.watch.show.next") private var showNext=true
    @AppStorage("native.watch.show.rest") private var restStyle="ring"
    var body:some View {Form {
        Section("Apple Watch") {
            Text(bridge.watchStatus)
            Button("检查手表连接") {bridge.activateWatch()}
            Toggle("允许发送训练（偏好）",isOn:$watchEnabled);Toggle("自动打开（偏好）",isOn:$autoShow)
            Toggle("休息结束触感（偏好）",isOn:$restHaptics)
            DisclosureGroup("手表显示选项") {Toggle("动作动画",isOn:$showClip);Toggle("心率",isOn:$showHR);Toggle("上次记录",isOn:$showLast);Toggle("已训练时间",isOn:$showElapsed);Toggle("热量",isOn:$showKcal);Toggle("下一动作",isOn:$showNext);Picker("休息显示",selection:$restStyle){Text("圆环").tag("ring");Text("倒数").tag("plain")}}
            Text("这些选项仅留在本机；原生 watchOS 目标/训练快照传输尚未实现，未发送到手表。").font(.caption)
        }
        Section("Apple Health 权限") {
            Text(bridge.healthStatus)
            Button("请求训练/体重写入及心率/体重读取权限") {bridge.requestHealth()}
            Text("仅请求权限，不读取或写入健康记录。读取授权无法从 HealthKit 状态判断；后台同步尚未实现。需要 iOS 工程启用 HealthKit entitlement 和用途说明。").font(.caption)
        }
        Section("通知") {
            Text(bridge.notificationStatus)
            Button("读取通知授权状态") {bridge.checkNotifications()}
            Button("请求通知权限") {bridge.requestNotifications()}
            Button("发送 5 秒后的本地测试通知") {bridge.testNotification()}
            Button("取消本地测试通知",role:.destructive) {bridge.cancelTestNotification()}
            Text("测试通知独立于训练日提醒；未实现上游提醒排程或远端推送。").font(.caption)
        }
        Section("位置权限") {
            Text(bridge.locationStatus)
            Button("请求使用期间的位置权限") {bridge.requestLocation()}
            Text("不会自动获取坐标或注册地理围栏；健身房地点在另页手动保存。后台始终定位/到达提醒尚未实现。").font(.caption)
        }
        #if canImport(UIKit)
        Section {Button("打开系统应用设置") {if let url=URL(string:UIApplication.openSettingsURLString){openURL(url)}}}
        #endif
        if let error=bridge.error {Section("操作错误"){Text(error).foregroundStyle(.red)}}
    }.navigationTitle("原生权限与手表")}
}
#if canImport(WatchConnectivity) && canImport(CoreLocation) && canImport(HealthKit) && canImport(UserNotifications)
@MainActor
private final class NativePlatformBridge:NSObject,ObservableObject,WCSessionDelegate,CLLocationManagerDelegate {
    @Published var watchStatus="尚未检查"
    @Published var healthStatus="尚未请求权限"
    @Published var notificationStatus="尚未检查"
    @Published var locationStatus="尚未检查"
    @Published var error:String?
    private let health=HKHealthStore()
    private var notificationTask:Task<Void,Never>?
    private var notificationGeneration=UUID()
    private var testID:String?
    private let location=CLLocationManager()
    override init(){super.init();location.delegate=self}
    func activateWatch(){guard WCSession.isSupported() else {watchStatus="此设备不支持 WatchConnectivity";return};let session=WCSession.default;session.delegate=self;session.activate();watchStatus="正在激活连接…"}
    nonisolated func session(_ session:WCSession,activationDidCompleteWith activationState:WCSessionActivationState,error:Error?){Task{@MainActor in if let error {self.error=error.localizedDescription};self.watchStatus=activationState == .activated ? (session.isPaired ? (session.isWatchAppInstalled ? "已配对且已安装手表 App；未验证本原生训练传输" : "已配对，未安装手表 App") : "当前设备报告未配对") : "连接未激活"}}
    nonisolated func sessionDidBecomeInactive(_ session:WCSession){Task{@MainActor in self.watchStatus="连接已失活"}}
    nonisolated func sessionDidDeactivate(_ session:WCSession){Task{@MainActor in self.watchStatus="连接已停用；可重新检查"}}
    func requestHealth(){guard HKHealthStore.isHealthDataAvailable() else{healthStatus="此设备不支持 HealthKit";return};guard Bundle.main.object(forInfoDictionaryKey:"NSHealthShareUsageDescription") != nil,Bundle.main.object(forInfoDictionaryKey:"NSHealthUpdateUsageDescription") != nil else{error="工程缺少 HealthKit 用途说明；未请求权限";return};let mass=HKObjectType.quantityType(forIdentifier:.bodyMass)!;let heart=HKObjectType.quantityType(forIdentifier:.heartRate)!;Task{do{try await health.requestAuthorization(toShare:[HKObjectType.workoutType(),mass],read:[mass,heart]);healthStatus="授权流程结束；训练写权限状态：\(health.authorizationStatus(for:HKObjectType.workoutType()).rawValue)。读取权限不可据此推断。"}catch{self.error=error.localizedDescription}}}
    func checkNotifications(){Task{let settings=await UNUserNotificationCenter.current().notificationSettings();notificationStatus="授权状态：\(settings.authorizationStatus.rawValue)（0未决定/1拒绝/2允许/3临时/4瞬时）"}}
    func requestNotifications(){Task{do{let granted=try await UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound,.badge]);notificationStatus=granted ? "通知已授权" : "未获通知授权"}catch{self.error=error.localizedDescription}}}
    func testNotification(){
        cancelTestNotification();notificationGeneration=UUID();let generation=notificationGeneration;let id="opengym.native.test."+generation.uuidString;testID=id
        notificationTask=Task {do {let center=UNUserNotificationCenter.current();let settings=await center.notificationSettings();guard generation==notificationGeneration,!Task.isCancelled else{return};guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else{error="请先授权通知";return};let content=UNMutableNotificationContent();content.title="openGym 测试";content.body="手动触发的本地测试，不是训练日排程。";content.sound = .default;try await center.add(UNNotificationRequest(identifier:id,content:content,trigger:UNTimeIntervalNotificationTrigger(timeInterval:5,repeats:false)));guard generation==notificationGeneration,!Task.isCancelled else{center.removePendingNotificationRequests(withIdentifiers:[id]);center.removeDeliveredNotifications(withIdentifiers:[id]);return};notificationStatus="测试通知已提交系统；是否展示取决于系统设置"}catch{guard generation==notificationGeneration,!Task.isCancelled else{return};self.error=error.localizedDescription}}
    }
    func cancelTestNotification(){notificationGeneration=UUID();notificationTask?.cancel();notificationTask=nil;if let id=testID{UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers:[id]);UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers:[id])};testID=nil;notificationStatus="已取消本次测试通知"}

    func requestLocation(){guard Bundle.main.object(forInfoDictionaryKey:"NSLocationWhenInUseUsageDescription") != nil else{error="工程缺少定位用途说明；未请求权限";return};location.requestWhenInUseAuthorization()}
    nonisolated func locationManagerDidChangeAuthorization(_ manager:CLLocationManager){Task{@MainActor in self.locationStatus="定位授权状态：\(manager.authorizationStatus.rawValue)（0未决定/1受限/2拒绝/3始终/4使用期间）"}}
}
#else
@MainActor
private final class NativePlatformBridge:ObservableObject {
    @Published var watchStatus="当前平台没有 Apple SDK"
    @Published var healthStatus="当前平台没有 Apple SDK"
    @Published var notificationStatus="当前平台没有 Apple SDK"
    @Published var locationStatus="当前平台没有 Apple SDK"
    @Published var error:String?
    func activateWatch(){};func requestHealth(){};func checkNotifications(){};func requestNotifications(){};func testNotification(){};func cancelTestNotification(){};func requestLocation(){}
}
#endif

private struct NativeOnboarding:View {
    @Environment(\.dismiss) private var dismiss
    @State private var step=0
    private let titles=["欢迎来到 openGym Native","本地优先","你决定共享什么"]
    private let details=["纯 SwiftUI 界面。训练数据保存在本机；开始前可导入 openGym JSON 备份。","没有自动连接服务器，也没有后台上传。重要数据请定期导出。","教练、账户同步、通知和 Apple Health 需要独立实现与授权；此版本不会偷偷启用。"]
    var body:some View {VStack(spacing:24) {Spacer();Image(systemName:["dumbbell","externaldrive","hand.raised"][step]).font(.system(size:64));Text(titles[step]).font(.largeTitle.bold());Text(details[step]).multilineTextAlignment(.center);Spacer();HStack {if step>0 {Button("上一步"){step-=1}};Spacer();Button(step==2 ? "开始本地使用" : "下一步"){if step==2 {dismiss()}else{step+=1}}.buttonStyle(.borderedProminent)}}.padding().navigationTitle("入门")}
}

/// Manually invoked HTTPS requests only. Ephemeral cookies/token; no account access at launch.
@MainActor
final class NativeServerSession:ObservableObject {
    @Published var endpoint=""
    @Published var token=""
    @Published private(set) var result:JSONValue?
    @Published private(set) var message="未连接；不会自动访问任何服务器"
    @Published private(set) var busy=false
    @Published private(set) var responseError:String?
    @Published private(set) var responseID=UUID()
    @Published private(set) var completedPath:String?
    private var task:Task<Void,Never>?
    private var networkTask:Task<(Data,URLResponse),Error>?
    private var generation=UUID()
    private var activePath:String?
    private var session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)

    /// No implicit account switching: callers disconnect before a new login ceremony.
    /// Options -> verify and owner proof ceremonies keep the same ephemeral cookies.
    func fetch(_ path:String,method:String="GET",body:[String:JSONValue]?=nil) async throws -> JSONValue {
        guard !busy else {throw GymError.invalidInput("已有请求进行中，请等待或取消")}
        let request=try OpenGymServiceSession(server:endpoint,bearerToken:token).request(path:path,method:method,body:body)
        generation=UUID();let current=generation;let transport=session
        busy=true;activePath=path;completedPath=nil;responseError=nil;result=nil;message="请求中…"
        defer {if current==generation {busy=false;networkTask=nil;activePath=nil}}
        do {
            let operation=Task<(Data,URLResponse),Error> {
                try Task.checkCancellation()
                let (bytes,response)=try await transport.bytes(for:request)
                var data=Data()
                for try await byte in bytes {guard data.count<2*1024*1024 else{throw OpenGymServiceError.responseTooLarge};data.append(byte)}
                return (data,response)
            }
            networkTask=operation
            let (data,response)=try await withTaskCancellationHandler(operation:{try await operation.value},onCancel:{operation.cancel()})
            guard current==generation,!Task.isCancelled else {throw CancellationError()}
            guard let http=response as? HTTPURLResponse else{throw URLError(.badServerResponse)}
            let decoded=try OpenGymServiceSession.decodeResponse(data,status:http.statusCode)
            if ["/api/login/password","/api/register/password","/api/login/password-reset","/api/login/verify","/api/register/verify","/api/device-link/verify"].contains(path) {
                guard decoded.object?["user"]?.object?["id"]?.string != nil else{throw OpenGymServiceError.malformedResponse}
                token=decoded.object?["token"]?.string ?? ""
            }
            if path=="/api/me",let renewed=decoded.object?["token"]?.string {token=renewed}
            if path=="/api/pair/redeem" {token=try OpenGymServiceSession.pairing(from:decoded).token}
            if ["/api/logout","/api/logout/all"].contains(path){token="";session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)}
            result=OpenGymServiceSession.redacted(decoded);completedPath=path;responseID=UUID();message="收到 \(request.url?.host ?? "服务器") 的响应；本地训练未同步"
            return decoded
        }catch {
            guard current==generation else{throw error}
            responseError=error.localizedDescription;message=error.localizedDescription;completedPath=path;responseID=UUID();throw error
        }
    }
    func request(_ path:String,method:String="GET",body:[String:JSONValue]?=nil) {
        guard !busy else{return}
        if ["/api/login/password","/api/register/password","/api/login/password-reset","/api/pair/redeem"].contains(path){disconnect()}
        task=Task {do {_ = try await fetch(path,method:method,body:body)}catch{if !Task.isCancelled {message=error.localizedDescription;responseError=error.localizedDescription}}}
    }
    func cancelRequest(){generation=UUID();task?.cancel();networkTask?.cancel();task=nil;networkTask=nil;busy=false;completedPath=activePath;activePath=nil;responseError="请求已取消；已提交远端变更可能仍完成，请重新读取确认";message=responseError!;responseID=UUID()}
    func disconnect(){cancelRequest();session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil);token="";result=nil;message="本次连接已清除；已提交的远端变更请重新读取核查"}
}

private final class NoRedirects:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
struct NativeGymPlace:Codable,Identifiable {let id:String;var name:String;var lat:Double;var lng:Double;var radius:Int;var text:String}
@MainActor
final class NativeGymStore:ObservableObject {
    @Published private(set) var places:[NativeGymPlace]=[]
    @Published var error:String?
    @Published private(set) var ready=false
    private var url:URL?
    private func validate(_ values:[NativeGymPlace]) throws {
        guard values.count<=20,Set(values.map(\.id)).count==values.count,values.allSatisfy({
            !$0.id.isEmpty && !$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.count<=60 && $0.text.count<=120 && $0.lat.isFinite && $0.lng.isFinite && (-90...90).contains($0.lat) && (-180...180).contains($0.lng) && (50...500).contains($0.radius)
        }) else {throw GymError.invalidInput("地点文件字段无效，原文件保持不变")}
    }
    init(){do {
        var directory=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("OpenGymPrivatePlaces",isDirectory:true)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var values=URLResourceValues();values.isExcludedFromBackup=true;try directory.setResourceValues(values)
        let file=directory.appendingPathComponent("gyms.json");url=file
        if FileManager.default.fileExists(atPath:file.path){let size=try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=262144 else{throw GymError.invalidInput("地点文件过大")};let bytes=try Data(contentsOf:file);guard bytes.count<=262144 else{throw GymError.invalidInput("地点文件过大")};let decoded=try JSONDecoder().decode([NativeGymPlace].self,from:bytes);try validate(decoded);places=decoded}
        ready=true
    }catch{self.error="地点数据未读取，原文件不覆盖：\(error.localizedDescription)"}}
    func save(_ next:[NativeGymPlace]){guard ready,let url else{return};do{try validate(next);let data=try JSONEncoder().encode(next);try data.write(to:url,options:.atomic);places=next;error=nil}catch{self.error=error.localizedDescription}}

}
private struct NativeGymSettings:View {
    @StateObject private var places=NativeGymStore()
    @State private var adding=false
    @State private var pending:String?
    var body:some View {
        Form {
            Section {Text("地点只保存在本机独立文件，并标记排除设备备份；不写入训练 JSON。尚未注册地理围栏或通知，因此保存地点不会产生到达提醒。").font(.caption)}
            Section("已保存地点") {
                ForEach(places.places){gym in
                    NavigationLink {NativeGymPlaceEditor(places:places,original:gym)} label:{VStack(alignment:.leading){Text(gym.name).font(.headline);Text("\(gym.lat), \(gym.lng) · \(gym.radius) 米").font(.caption);Text(gym.text)}}
                    .swipeActions{Button("删除",role:.destructive){pending=gym.id}}
                }
                Button("添加地点 / 在地图选择"){adding=true}.disabled(!places.ready || places.places.count>=20)
            }
            if let error=places.error{Section{Text(error).foregroundStyle(.red)}}
        }.navigationTitle("健身房地点")
        .sheet(isPresented:$adding){NavigationStack{NativeGymPlaceEditor(places:places,original:nil)}}
        .confirmationDialog("删除这个地点？",isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}})){Button("删除",role:.destructive){if let id=pending{places.save(places.places.filter{$0.id != id})};pending=nil};Button("取消",role:.cancel){pending=nil}}
    }
}

private struct NativeExternalImport:View {
    @ObservedObject var store:TrainingStore
    @State private var source="openGym JSON"
    @State private var choosing=false
    @State private var pending:Data?
    @State private var summary=""
    @State private var csv:ExternalCSVPreview?
    @State private var confirm=false
    @State private var mapping=false
    @State private var jsonSummary:BackupImportSummary?
    @State private var error:String?
    var body:some View {Form {
        Section("来源") {Picker("备份来源",selection:$source){ForEach(["openGym JSON","Hevy CSV","Strong / FitNotes CSV","媒体 ZIP"],id:\.self){Text($0)}}.onChange(of:source){_,_ in clear()};Button("选择导出文件"){choosing=true}}
        if !summary.isEmpty {Section("导入预览"){Text(summary);if let csv {Text("字段："+csv.headers.joined(separator:", "));Text("动作："+csv.exerciseNames.prefix(30).joined(separator:"、"));Text("预览前 5 行").font(.headline);ForEach(Array(csv.rows.prefix(5).enumerated()),id:\.offset){_,row in Text(row.joined(separator:" · ")).font(.caption)}}}}
        if csv != nil {Section {Button("查看字段映射与冲突预览"){mapping=true}}}
        if pending != nil {Section{Button("导入 JSON 并替换本地数据"){confirm=true}.disabled(store.backup?.active != nil)}}
        if let error {Section("尚未导入"){Text(error).foregroundStyle(.red)}}
        Section{Button("取消并清除预览",role:.cancel){clear()};Text("Hevy API 拉取尚未实现，也不会请求 API key。CSV 目前只读预览；动作映射、日期/时区、单位和复杂组校验未完成前不会写入记录。").font(.caption)}
    }.navigationTitle("外部数据导入")
    .fileImporter(isPresented:$choosing,allowedContentTypes:source=="openGym JSON" ? [.json] : source=="媒体 ZIP" ? [.zip] : [.commaSeparatedText,.plainText]) {result in clear();do {let url=try result.get();let scoped=url.startAccessingSecurityScopedResource();defer{if scoped{url.stopAccessingSecurityScopedResource()}};let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0;guard size<=10*1024*1024 else{throw GymError.invalidInput("文件超过 10 MiB 预览限制")};let data=try Data(contentsOf:url);clear();if source=="openGym JSON" {let backup=try OpenGymBackup.decode(data);summary="\(backup.workouts.count) 条历史，\(backup.active == nil ? "无" : "有")进行中训练，单位 \(backup.unit)。会替换，不合并。";jsonSummary=BackupImportSummary(incoming:backup,current:store.backup);pending=data}else if source=="媒体 ZIP" {guard data.starts(with:[0x50,0x4b]) else{throw GymError.invalidInput("不是 ZIP 文件")};summary="已选择 ZIP，大小 \(data.count) 字节";error="尚未实现受限媒体的安全解包与重定位；文件未导入"}else{let preview=try ExternalCSVPreview.parse(data);csv=preview;summary="成功解析 \(preview.rows.count) 行、\(preview.headers.count) 列。未写入训练。";error="CSV 动作与模式映射未完成，只支持预览"}}catch{self.error=error.localizedDescription}}
    .sheet(isPresented:$confirm) {NavigationStack {if let jsonSummary {NativeJSONImportSummary(summary:jsonSummary,canImport:store.backup?.active == nil,onCancel:{confirm=false},onImport:{if let pending,store.perform({try $0.importBackup(pending)}) {confirm=false;clear();summary="备份已导入"}})}}}
    .sheet(isPresented:$mapping) {NavigationStack {if let csv {NativeCSVMappingPreview(preview:csv)}}}}

    private func clear(){pending=nil;csv=nil;jsonSummary=nil;summary="";error=nil}
}


private struct NativeJSONImportSummary:View {
    let summary:BackupImportSummary
    let canImport:Bool
    let onCancel:()->Void
    let onImport:()->Void
    @State private var acknowledged=false
    var body:some View {Form {
        Section("文件内容") {
            LabeledContent("历史训练",value:String(summary.workouts));LabeledContent("历史组 / 已完成",value:"\(summary.sets) / \(summary.completedSets)")
            LabeledContent("计划 / 自定义动作",value:"\(summary.routines) / \(summary.customExercises)")
            LabeledContent("体重 / 围度记录",value:"\(summary.bodyweight) / \(summary.measurements)")
            LabeledContent("单位",value:summary.unit);LabeledContent("进行中的训练",value:summary.hasActive ? "有，将恢复" : "无")
            Text(summary.dateRange)
            if summary.invalidDates>0 {Text("\(summary.invalidDates) 条历史没有有效 YYYY-MM-DD 日期，不计入日期范围；记录会原样保留。").foregroundStyle(.orange)}
        }
        Section("替换冲突，不是合并") {
            LabeledContent("与本地相同的历史 ID",value:String(summary.matchingIDs))
            LabeledContent("本地独有、将被移除的历史",value:String(summary.removedIDs))
            LabeledContent("与本地重叠的日期",value:String(summary.matchingDates))
            Text("整份本地数据及设置将被文件替换；相同 ID 不作字段合并，相同日期不代表重复训练。列表数字只是记录数，不代表额外字段已经校验或功能均已移植。")
            Toggle("我已导出旧备份，理解替换不可撤销",isOn:$acknowledged)
            if !canImport {Text("当前有进行中的训练，请先结束或取消，再重新预览。").foregroundStyle(.orange)}
            Button("确认替换本地数据",role:.destructive,action:onImport).disabled(!acknowledged || !canImport)
        }
    }.navigationTitle("JSON 导入摘要").toolbar {ToolbarItem(placement:.cancellationAction){Button("取消",action:onCancel)}}}
}

private struct NativeCSVMappingPreview:View {
    let preview:ExternalCSVPreview
    @Environment(\.dismiss) private var dismiss
    var body:some View {List {
        Section("只读统计") {
            LabeledContent("数据行",value:String(preview.rows.count));LabeledContent("完全相同的重复行",value:String(preview.duplicateRowCount))
            LabeledContent("空白行",value:String(preview.emptyRowCount));LabeledContent("数字检查异常行",value:String(preview.numericIssueCount))
            Text("重复行可能是合法的相同训练组，未删除。数字检查仅检查已识别字段是否有限、非负且不超过 1,000,000，不是完整业务校验。日期与时区未解析，不能据行数推断训练数或日期冲突。")
        }
        Section("表头建议映射（未提交）") {
            ForEach(preview.fieldMapping) {field in VStack(alignment:.leading) {LabeledContent(field.field,value:field.column ?? "未找到")
                if !field.samples.isEmpty {Text(field.samples.joined(separator:" · ")).font(.caption).lineLimit(3)}
            }}
        }
        Section("无法执行导入的原因") {
            Text("动作名称不是稳定 ID；尚未实现动作目录映射、训练分组、单位换算、日期/时区、复杂组与历史去重。未映射字段不会被忽略后悄悄写入。")
            Text("上游 Hevy API 使用 exercise_template_id，不以本地化标题匹配。本页仅读取 CSV，不请求 API key 或网络。")
            Text("只支持 UTF-8、逗号分隔 CSV，最多 10 MiB / 100,000 数据行；分号/制表符格式需先转换。没有可执行的 CSV 写入操作。")
        }
    }.navigationTitle("映射与冲突预览").toolbar {ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}}
}


private enum NativeInventoryKind {case plates,dumbbells,bars
    var key:String {switch self {case .plates:return "plates";case .dumbbells:return "dumbbells";case .bars:return "barDefaults"}}
    var title:String {switch self {case .plates:return "杠铃片库存";case .dumbbells:return "哑铃库存";case .bars:return "空杆默认重量"}}
}
private struct NativeInventoryEditor:View {
    @ObservedObject var store:TrainingStore
    let kind:NativeInventoryKind
    @Environment(\.dismiss) private var dismiss
    @State private var fields:[String:String]=[:]
    @State private var bells=""
    @State private var none=false
    @State private var extra=""
    @State private var unit="kg"
    @State private var error:String?
    @State private var loaded=false
    @State private var confirm=false
    @State private var reset=false
    @State private var restore=false
    private let barTypes=["barbell","olympic barbell","ez barbell","trap bar","smith machine"]
    private var plateSizes:[Double] {unit=="lb" ? [45,35,25,15,10,5,2.5,1.25,1,0.5] : [25,20,15,10,5,2.5,2,1.5,1.25,1,0.5]}
    private var barDefaults:[String:Double] {Dictionary(uniqueKeysWithValues:zip(barTypes,unit=="lb" ? [45,45,25,55,20] : [20,20,10,25,9]))}
    private func key(_ n:Double)->String {n.rounded()==n ? String(Int(n)) : String(n)}
    private var rows:[String] {kind == .bars ? barTypes : fields.keys.sorted{(Double($0) ?? 0)>(Double($1) ?? 0)}}
    var body:some View {Form {
        Section {Text("单位："+unit);Text("这是未保存的草稿。保存仅替换本单位已知库存字段；其他单位及未知字段保留。返回/取消不会保存。").font(.caption)}
        if kind == .dumbbells {
            Section("每只哑铃的重量") {Toggle("我没有哑铃（所有单位）",isOn:$none);TextField("逗号分隔重量",text:$bells).keyboardType(.numbersAndPunctuation)
                Button(unit=="lb" ? "采用上游预设：5–100 lb，每 5 lb" : "采用上游预设：2–50 kg，每 2 kg"){restore=true}
                Button("清空库存限制（不是没有哑铃）",role:.destructive){reset=true}
                Text("空列表表示未指定库存，可使用任意重量；‘没有哑铃’是独立 none.on 开关，不删除已有规格。").font(.caption)
            }
        } else {
            Section(kind == .plates ? "每个规格的对数（1 对 = 2 片）" : "每种杠铃的默认重量") {
                ForEach(rows,id:\.self) {id in HStack {Text(id+(kind == .plates ? " "+unit : ""));Spacer();TextField("数值",text:Binding(get:{fields[id] ?? ""},set:{fields[id]=$0})).multilineTextAlignment(.trailing).keyboardType(kind == .plates ? .numberPad : .decimalPad)}}
                if kind == .plates {HStack {TextField("添加其他片重",text:$extra).keyboardType(.decimalPad);Button("添加规格"){guard let n=Double(extra),n.isFinite,n>0,n<=1000 else{error="片重需大于 0 且不超过 1000";return};if fields[key(n)]==nil {fields[key(n)]="0"};extra=""}}}
                Button("恢复上游标准",role:.destructive){reset=true}
                Text(kind == .plates ? "标准库存常用规格每种 6 对；不常用规格为 0。0 对明确表示没有此规格。恢复标准在保存后清除数字规格覆盖。" : "输入 0 或标准重量会清除该类覆盖，恢复内置默认；不是每动作的‘无杆’覆盖。").font(.caption)
            }
        }
        if let error {Section("未保存"){Text(error).foregroundStyle(.red)}}
        Section {Button("保存库存草稿"){confirm=true}.disabled(!loaded);Button("取消",role:.cancel){dismiss()}}
    }.navigationTitle(kind.title).onAppear{if !loaded {load()}}
    .confirmationDialog("保存并替换本单位库存？",isPresented:$confirm){Button("保存",role:.destructive){save()};Button("取消",role:.cancel){}} message:{Text("历史记录不变；其他单位和未知字段保留。")}
    .confirmationDialog("用标准值替换当前草稿？",isPresented:$reset){Button("替换草稿",role:.destructive){standard()};Button("取消",role:.cancel){}} message:{Text("仍需点击保存才会写入。")}
    .confirmationDialog("用上游哑铃预设替换草稿？",isPresented:$restore){Button("使用预设"){bells=stride(from:unit=="lb" ? 5.0 : 2.0,through:unit=="lb" ? 100.0 : 50.0,by:unit=="lb" ? 5.0 : 2.0).map{key($0)}.joined(separator:", ")};Button("取消",role:.cancel){}}
    }
    @State private var standardPlates=false
    private func load() {
        unit=store.backup?.unit ?? "kg"
        let raw=store.backup?.raw[kind.key]
        guard raw==nil || raw?.object != nil else{error="现有库存不是对象，拒绝覆盖；请先导出检查";return}
        let own=raw?.object?[unit]
        guard own==nil || own?.object != nil else{error="本单位库存不是对象，拒绝覆盖";return}
        let object=own?.object ?? [:]
        if kind == .bars {guard barTypes.allSatisfy({object[$0]==nil || object[$0]?.number != nil}) else{error="空杆覆盖含非数字值，拒绝覆盖";return};fields=Dictionary(uniqueKeysWithValues:barTypes.map{($0,String(object[$0]?.number ?? barDefaults[$0]!))})}
        else if kind == .dumbbells {guard raw?.object?["none"]==nil || raw?.object?["none"]?.object != nil else{error="没有哑铃设置格式无效，拒绝覆盖";return};let noValue=raw?.object?["none"]?.object?["on"];guard noValue==nil || noValue?.bool != nil else{error="没有哑铃开关不是布尔值，拒绝覆盖";return};guard object["weights"]==nil || object["weights"]?.array?.allSatisfy({$0.number != nil}) == true else{error="哑铃列表含无效值，拒绝覆盖";return};bells=(object["weights"]?.array ?? []).compactMap(\.number).map{String($0)}.joined(separator:", ");none=raw?.object?["none"]?.object?["on"]?.bool == true}
        else {let numeric=object.filter{Double($0.key).map{$0.isFinite && $0>0} == true};if numeric.isEmpty {standard()}else{fields=numeric.mapValues{$0.number.map{String($0)} ?? "无效值"};for n in plateSizes where fields[key(n)]==nil {fields[key(n)]="0"}}}
        loaded=true
    }
    private func standard() {
        if kind == .dumbbells {bells=""}else if kind == .bars {fields=barDefaults.mapValues{String($0)}}else{let uncommon:Set<Double>=unit=="lb" ? [15,1.25,1,0.5] : [2,1.5,1,0.5];fields=Dictionary(uniqueKeysWithValues:plateSizes.map{(key($0),uncommon.contains($0) ? "0" : "6")});standardPlates=true}
    }
    private func save() {
        guard unit==store.backup?.unit else{error="单位已变化，请取消后重新打开";return}
        var all=store.backup?.raw[kind.key]?.object ?? [:],object=all[unit]?.object ?? [:]
        let stamp=JSONValue.number(Date().timeIntervalSince1970*1000)
        if kind == .dumbbells {
            let tokens=bells.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? [] : bells.split(separator:",",omittingEmptySubsequences:false).map{$0.trimmingCharacters(in:.whitespaces)}
            let values=tokens.compactMap(Double.init);guard values.count==tokens.count,values.allSatisfy({$0.isFinite && $0>0 && $0<10000}) else{error="规格必须全部有效，0 < 重量 < 10000；不能含空项";return}
            let normalized=Set(values.map{($0*1000).rounded()/1000}).sorted();guard normalized.allSatisfy({$0>0 && $0<10000}) else{error="规格保留三位小数后必须仍在有效范围内";return};object["weights"] = .array(normalized.map(JSONValue.number));object["_ts"]=stamp
            var no=all["none"]?.object ?? [:];no["on"] = .bool(none);no["_ts"]=stamp;all["none"] = .object(no)
        } else if kind == .bars {
            for id in barTypes {guard let n=Double(fields[id] ?? ""),n.isFinite,n>=0,n<=500 else{error="所有空杆重量须为 0–500";return};let rounded=(n*100).rounded()/100;if rounded==0 || rounded==barDefaults[id] {object.removeValue(forKey:id)}else{object[id] = .number(rounded)}}
        } else {
            for (id,text) in fields {guard let n=Double(text),n.isFinite,n>=0,n<=1000,n.rounded()==n else{error="所有数量必须为 0–1000 的整数对数";return};object[id] = .number(n)}
            if standardPlates && fields==Dictionary(uniqueKeysWithValues:plateSizes.map{(key($0),(unit=="lb" ? Set<Double>([15,1.25,1,0.5]) : Set<Double>([2,1.5,1,0.5])).contains($0) ? "0" : "6")} ) {for id in Array(object.keys) where Double(id).map({$0.isFinite && $0>0}) == true {object.removeValue(forKey:id)}}
            object["_ts"]=stamp
        }
        all[unit] = .object(object)
        if store.perform({try $0.setValue(key:kind.key,value:.object(all))}) {dismiss()}
    }
}
