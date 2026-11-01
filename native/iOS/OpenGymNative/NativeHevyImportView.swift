// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import OpenGymCore

struct NativeHevyImportView:View {
    @StateObject private var loader=NativeHevyReader()
    @State private var selected:Set<HevyResource>=[.workouts,.routines,.body]
    @State private var confirm=false
    var body:some View {
        List {
            Section("从 Hevy 读取 · 只读预览") {
                Text("使用你已有的 Hevy API key。通常需要 Hevy Pro；这里不购买服务。密钥只留当前读取的内存，不存档、不导出、不记录日志。")
                SecureField("Hevy API key",text:$loader.key).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(loader.busy)
                Link("Hevy 开发者设置",destination:URL(string:"https://hevy.com/settings?developer")!)
                Button("主动读取完整账户分页"){confirm=true}.disabled(loader.busy || loader.key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                if loader.busy {ProgressView();Text(loader.progress);Button("取消读取",role:.cancel){loader.cancel()}}
                Text(loader.message).font(.caption).foregroundStyle(.secondary)
            }
            Section("覆盖范围") {
                ForEach(HevyResource.allCases,id:\.self){r in VStack(alignment:.leading){Text(r.title).font(.headline);if let c=loader.collections[r]{Text("\(c.items.count) 条 · 已读取 \(c.completedPages) / \(c.pageCount.map(String.init) ?? "未知") 页 · \(c.complete ? "分页完成" : "未完整覆盖")")}else{Text("尚未读取")};if let error=loader.errors[r]{Text(error).foregroundStyle(.red)}}}
                Text("取消/失败保留已读取预览，但未读区间不算完成。总页数在读取中变化、提前空页、限流、权限或容量限制均停止并明确显示。不会隐式跳过身体测量权限错误。").font(.caption)
            }
            Section("选择预览类别") {
                ForEach([HevyResource.workouts,.routines,.body],id:\.self){r in Toggle(r.title,isOn:Binding(get:{selected.contains(r)},set:{if $0{selected.insert(r)}else{selected.remove(r)}}))}
            }
            ForEach([HevyResource.workouts,.routines,.body].filter{selected.contains($0)},id:\.self){r in
                Section(r.title) {
                    if let c=loader.collections[r],!c.items.isEmpty {
                        ForEach(Array(c.items.enumerated()),id:\.offset){index,item in NavigationLink {NativeHevyRecordPreview(resource:r,value:item)} label:{VStack(alignment:.leading){Text(item.object?["title"]?.string ?? item.object?["date"]?.string ?? "记录 \(index+1)");if let date=item.object?["start_time"]?.string{Text(date).font(.caption)}}}}
                    }else if loader.collections[r]?.complete == true {Text("已完整读取此类别，没有记录。")}else{Text("暂无读取到的记录；不是已确认账户为空。")}
                }
            }
            Section("写入限制") {
                Text("这是 dry preview，不会写入 openGym。模板身份使用固定上游 ID 映射；未匹配项不猜测。完整组类型转换、体重单位转换、重复训练合并及计划导入尚未迁移。")
                Button("导入到 openGym（语义写入尚未支持）"){}.disabled(true)
                Button("清除本次预览与密钥",role:.destructive){loader.clear()}
            }
        }.navigationTitle("Hevy 导入预览")
        .confirmationDialog("只读访问 api.hevyapp.com？",isPresented:$confirm,titleVisibility:.visible){Button("读取动作、训练、计划与身体测量"){loader.start()};Button("取消",role:.cancel){}}message:{Text("只发 GET 请求。结果可能包含训练与身体数据，仅当前页面内存预览。不会上传本地记录或购买服务。")}
        .onDisappear{loader.cancel()}
    }
}
@MainActor
private final class NativeHevyReader:ObservableObject {
    @Published var key=""
    @Published private(set) var busy=false
    @Published private(set) var progress=""
    @Published private(set) var message="尚未访问 Hevy"
    @Published private(set) var collections:[HevyResource:HevyPageCollection]=[:]
    @Published private(set) var errors:[HevyResource:String]=[:]
    private var task:Task<Void,Never>?
    private var generation=UUID()
    private var session=URLSession(configuration:.ephemeral,delegate:HevyNoRedirects(),delegateQueue:nil)
    func start(){
        guard !busy else{return}
        let secret=key;key="";collections=[:];errors=[:];busy=true;generation=UUID();let run=generation;let transport=session
        task=Task {
            defer{if generation==run{busy=false;key=""}}
            var bytesRead=0
            for resource in HevyResource.allCases {
                guard generation==run,!Task.isCancelled else{return}
                var collection=HevyPageCollection(resource:resource);collections[resource]=collection
                do {
                    repeat {
                        try Task.checkCancellation()
                        let page=collection.completedPages+1
                        progress="\(resource.title)：第 \(page) / \(collection.pageCount.map(String.init) ?? "未知") 页"
                        let request=try HevyImportContract.request(resource:resource,page:page,key:secret)
                        let (bytes,response)=try await transport.bytes(for:request)
                        guard let http=response as? HTTPURLResponse,http.url?.scheme=="https",http.url?.host=="api.hevyapp.com" else{throw GymError.invalidInput("响应来源不正确，已停止")}
                        var data=Data()
                        for try await byte in bytes {try Task.checkCancellation();guard data.count<2*1024*1024,bytesRead<64*1024*1024 else{throw GymError.invalidInput("超过单页 2 MiB / 总量 64 MiB 预览限制；剩余未覆盖")};data.append(byte);bytesRead+=1}
                        guard generation==run,!Task.isCancelled else{return}
                        let decoded=try HevyImportContract.decode(data:data,status:http.statusCode,resource:resource,page:page)
                        try collection.append(decoded);collections[resource]=collection
                    }while !collection.complete
                }catch {
                    guard generation==run,!Task.isCancelled else{return}
                    errors[resource]=error.localizedDescription
                    message="读取未完成，已停止；后续类别未覆盖。请核对错误后再主动从头读取。"
                    return
                }
            }
            message="四类分页全部完成。仅保留源数据预览，尚未转换或写入 openGym。"
        }
    }
    func cancel(){let wasBusy=busy;generation=UUID();task?.cancel();task=nil;session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:HevyNoRedirects(),delegateQueue:nil);key="";busy=false;if wasBusy{message="读取已取消；仅保留已读分页，剩余未覆盖。密钥已清除。"}}
    func clear(){cancel();collections=[:];errors=[:];message="本次数据与密钥已清除"}
}
private final class HevyNoRedirects:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
private struct NativeHevyRecordPreview:View {
    let resource:HevyResource
    let value:JSONValue
    private var o:[String:JSONValue]{value.object ?? [:]}
    var body:some View {List {
        Section("源记录 · 未转换") {ForEach(["id","title","start_time","end_time","date","weight_kg","description"],id:\.self){key in if let v=o[key]{LabeledContent(key,value:CoachChangePresentation.display(v))}}}
        ForEach(Array((o["exercises"]?.array ?? []).enumerated()),id:\.offset){_,exercise in let e=exercise.object ?? [:];Section(e["title"]?.string ?? "动作"){
            let template=e["exercise_template_id"]?.string ?? ""
            LabeledContent("Hevy 模板 ID",value:template)
            if let mapped=HevyImportContract.catalogueIDs[template] {LabeledContent("固定目录匹配",value:ExerciseCatalogue.name(mapped,backup:nil));LabeledContent("openGym ID",value:mapped)}else{Text("未匹配：后续应创建自定义动作；不会按名称猜测")}
            if let note=e["notes"]?.string{Text(note)}
            ForEach(Array((e["sets"]?.array ?? []).enumerated()),id:\.offset){index,set in let fields=set.object ?? [:];VStack(alignment:.leading){Text("组 \(index+1)").font(.headline);ForEach(["type","weight_kg","reps","duration_seconds","distance_meters","rpe","rep_range"],id:\.self){key in if let v=fields[key],v != .null {LabeledContent(key,value:CoachChangePresentation.display(v))}}}}
        }}
        Section {Text("显示 Hevy 原始单位：重量 kg、距离 m、时间 s。未执行本地单位转换；未显示字段仍保留在内存原记录中。不承诺导入后语义等价。").font(.caption)}
    }.navigationTitle(resource.title)}
}
