// SPDX-License-Identifier: AGPL-3.0-or-later
import SwiftUI
import Observation
import OpenGymCore

struct NativeHevyImportView:View {
    @Environment(TrainingStore.self) private var store
    @State private var loader=NativeHevyReader()
    @State private var selected:Set<HevyResource>=[.workouts,.routines,.body]
    @State private var confirm=false
    @State private var importConfirm=false
    @State private var pending:HevyImport.Envelope?
    @State private var importSummary:String?
    @State private var importError:String?
    @State private var importMessage="尚未写入 openGym"
    var body:some View {
        List {
            Section("从 Hevy 读取 · 只读预览") {
                Text("使用你已有的 Hevy API key。通常需要 Hevy Pro；这里不购买服务。密钥只留当前读取的内存，不存档、不导出、不记录日志。")
                SecureField("Hevy API key",text:$loader.key).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(loader.busy)
                Link("Hevy 开发者设置",destination:URL(string:"https://hevy.com/settings?developer")!)
                Button("主动读取完整账户分页"){confirm=true}.disabled(loader.busy || loader.key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                if loader.busy {ProgressView();Text(loader.progress);Button("取消读取",role:.cancel){loader.cancel()}}
                Text(NativeLocalization.lookup(loader.message)).font(.caption).foregroundStyle(.secondary)
            }
            Section("覆盖范围") {
                ForEach(HevyResource.allCases,id:\.self){r in VStack(alignment:.leading){Text(LocalizedStringKey(r.title)).font(.headline);if let c=loader.collections[r]{Text("\(c.items.count) 条 · 已读取 \(c.completedPages) / \(c.pageCount.map(String.init) ?? NativeLocalization.lookup("未知")) 页 · \(NativeLocalization.lookup(c.complete ? "分页完成" : "未完整覆盖"))")}else{Text("尚未读取")};if let error=loader.errors[r]{Text(error).foregroundStyle(.red)}}}
                Text("取消/失败保留已读取预览，但未读区间不算完成。总页数在读取中变化、提前空页、限流、权限或容量限制均停止并明确显示。不会隐式跳过身体测量权限错误。").font(.caption)
            }
            Section("选择预览类别") {
                ForEach([HevyResource.workouts,.routines,.body],id:\.self){r in Toggle(LocalizedStringKey(r.title),isOn:Binding(get:{selected.contains(r)},set:{if $0{selected.insert(r)}else{selected.remove(r)}}))}
            }
            ForEach([HevyResource.workouts,.routines,.body].filter{selected.contains($0)},id:\.self){r in
                Section(LocalizedStringKey(r.title)) {
                    if let c=loader.collections[r],!c.items.isEmpty {
                        ForEach(Array(c.items.enumerated()),id:\.offset){index,item in NavigationLink {NativeHevyRecordPreview(resource:r,value:item)} label:{VStack(alignment:.leading){Text(item.object?["title"]?.string ?? item.object?["date"]?.string ?? NativeLocalization.string("记录 \(String(describing: index+1))"));if let date=item.object?["start_time"]?.string{Text(date).font(.caption)}}}}
                    }else if loader.collections[r]?.complete == true {Text("已完整读取此类别，没有记录。")}else{Text("暂无读取到的记录；不是已确认账户为空。")}
                }
            }
            Section("写入 openGym · 需确认") {
                Text("读取完成后，可把已完整覆盖的四类分页转成 openGym JSON 并合并进本机状态；这需要再次点击确认，不会自动发生。固定上游模板 ID 决定动作身份，未匹配项生成确定性自定义动作，不按本地化名称猜测。Hevy 的 kg 会按本机单位显式换算（本机为 lb 时转成 lb 并标注）；热身、递减、RPE/RIR 与有氧组按已移植的语义映射。预览类别开关只控制下方列表，写入使用全部四类记录（模板用于动作身份）。")
                Text("仅在四类分页全部完成且无错误时可导入：取消、失败、提前空页或总量超限的预览不算完整账户。进行中的训练、重复 ID，以及结构非法（非对象、字段类型错误等）的记录会阻止整次写入；缺少有效时间或无有效测量值的源记录会被跳过，跳过数量会在确认与写入结果中列出，不会写入本机，也不会无声消失。本机其他字段（含未知字段）原样保留，API key 不进备份、不写日志。").font(.caption)
                Button("导入到 openGym…"){prepare()}
                Text(NativeLocalization.lookup(importMessage)).font(.caption).foregroundStyle(.secondary)
                if let importError {Text(NativeLocalization.lookup(importError)).font(.caption).foregroundStyle(.red)}
                Button("清除本次预览与密钥",role:.destructive){loader.clear();pending=nil;importSummary=nil;importError=nil;importMessage=NativeLocalization.string("尚未写入 openGym")}
                Text("导入的体重记录带 src=import 标记，不会回写到健康服务；无法映射到固定目录的动作保留为自定义动作，未匹配动作不会按名称猜测。Hevy 的递增同步事件、删除墓碑和 PR 记录不在此语义写入范围内。").font(.caption).foregroundStyle(.secondary)
            }
        }.nativeNavigationTitle("Hevy 导入预览")
        .confirmationDialog("只读访问 api.hevyapp.com？",isPresented:$confirm,titleVisibility:.visible){Button("读取动作、训练、计划与身体测量"){loader.start()};Button("取消",role:.cancel){}}message:{Text("只发 GET 请求。结果可能包含训练与身体数据，仅当前页面内存预览。不会上传本地记录或购买服务。")}
        .confirmationDialog("把 Hevy 预览写入 openGym？",isPresented:$importConfirm,titleVisibility:.visible){Button("确认写入本机",role:.destructive){commit()};Button("取消",role:.cancel){pending=nil}}message:{VStack(alignment:.leading){Text(importSummary ?? "");Text("只写入本机，不上传；密钥不会进入备份。")}}
        .onDisappear{loader.cancel()}
    }
    /// The only path from the fetched pages to a conversion. An incomplete or
    /// errored read is never reinterpreted as a complete account.
    private func envelopeForImport()throws -> HevyImport.Envelope {
        guard !loader.busy else{throw GymError.invalidInput(NativeLocalization.string("读取仍在进行；请等四类分页完成或先取消，再从头重新读取。"))}
        guard loader.errors.isEmpty else{throw GymError.invalidInput(NativeLocalization.string("读取出现错误（\(String(describing: loader.errors.keys.map { NativeLocalization.lookup($0.title) }.sorted().joined(separator:NativeLocalization.lookup("common.listSeparator"))))）；未读区间不算覆盖，请从头重新读取后再导入。"))}
        let incomplete=HevyResource.allCases .filter{loader.collections[$0]?.complete != true}.map { NativeLocalization.lookup($0.title) }
        guard incomplete.isEmpty else{throw GymError.invalidInput(NativeLocalization.string("分页未完整覆盖：\(String(describing: incomplete.joined(separator:NativeLocalization.lookup("common.listSeparator"))))。取消或失败后保留的预览不能当作完整账户导入。"))}
        return try HevyImport.envelope(templates:loader.collections[.templates]?.items ?? [],workouts:loader.collections[.workouts]?.items ?? [],routines:loader.collections[.routines]?.items ?? [],bodyMeasurements:loader.collections[.body]?.items ?? [])
    }
    private func prepare(){
        importError=nil;importMessage=NativeLocalization.string("尚未写入 openGym")
        do {
            guard let local=store.backup?.raw else{throw GymError.invalidInput(NativeLocalization.string("本机训练数据尚未就绪；未写入。"))}
            guard local["active"] == nil || local["active"] == .null else{throw GymError.activeWorkoutExists}
            let envelope=try envelopeForImport()
            let write=try HevyImportMerge.write(local:local,envelope:envelope)
            pending=envelope;importSummary=write.summary;importConfirm=true
        }catch{importError=NativeLocalization.error(error)}
    }
    /// Explicit user confirmation landed here. Recompute the whole document from
    /// the repository's current state, then adopt it in one atomic transaction.
    /// The summary comes from that same write, so success text can never claim
    /// more than what was actually persisted.
    private func commit(){
        guard let envelope=pending else{return}
        importError=nil
        var applied:String?
        let ok=store.perform{repo in
            let write=try HevyImportMerge.write(local:repo.state.backup.raw,envelope:envelope)
            try repo.replaceState(write.document)
            applied=write.summary
        }
        if ok,let applied {importMessage=NativeLocalization.string("已写入本机：\(String(describing: applied))。其他字段原样保留；密钥仍未存档。");pending=nil;importError=nil}
        else {importError=store.error ?? NativeLocalization.lookup("写入失败；本机存档未改变。")}
    }
}
/// Pure merge seam: local document + validated Hevy envelope -> one new state
/// document. It never writes, never reads the network and never sees the key.
/// Rejecting rather than deduplicating keeps a repeated import from silently
/// rewriting history; unknown local fields ride through untouched.
private enum HevyImportMerge {
    struct Write:Sendable {let document:[String:JSONValue];let summary:String}
    private static func rows(_ key:String,_ local:[String:JSONValue])throws -> [[String:JSONValue]] {
        guard let value=local[key] else{return []}
        guard let list=value.array,list.allSatisfy({$0.object != nil}) else{throw GymError.invalidInput(NativeLocalization.string("本机 \(String(describing: nativeServiceField(key))) 不是对象数组；为避免覆盖未知结构，已停止。"))}
        return list.compactMap(\.object)
    }
    private static func ids(_ values:[JSONValue]) -> [String] {values.compactMap{$0.object?["id"]?.string}}
    private static func rejectCollisions(_ label:String,_ incoming:[JSONValue],_ existing:[[String:JSONValue]])throws {
        let newIDs=ids(incoming)
        guard Set(newIDs).count == newIDs.count else{throw GymError.invalidInput(NativeLocalization.string("转换出的\(String(describing: label))含重复 ID；已停止，未写入。"))}
        let dup=Set(newIDs).intersection(Set(existing.compactMap{$0["id"]?.string}))
        guard dup.isEmpty else{throw GymError.invalidInput(NativeLocalization.string("\(String(describing: label))有 \(String(describing: dup.count)) 个 ID 与本机重复（\(String(describing: dup.sorted().prefix(3).joined(separator:"、")))…）；重复导入被拒绝，本机数据未改动。"))}
    }
    static func write(local:[String:JSONValue],envelope:HevyImport.Envelope)throws -> Write {
        guard local["active"] == nil || local["active"] == .null else{throw GymError.activeWorkoutExists}
        let workouts=try rows("workouts",local),routines=try rows("routines",local),customs=try rows("customEx",local),body=try rows("bodyweight",local)
        guard workouts.count+envelope.workouts.count <= 20000 else{throw GymError.invalidInput(NativeLocalization.string("合并后训练数超过本机 20000 条上限；未写入。"))}
        let options=HevyImport.Options(unit:local["unit"]?.string == "lb" ? .lb : .kg,workouts:true,routines:true,customExercises:customs.map(JSONValue.object))
        let conversion=HevyImport.convert(envelope,options:options)
        guard conversion.counts.rejected == 0 else{throw GymError.invalidInput(NativeLocalization.string("源数据含 \(String(describing: conversion.counts.rejected)) 条无法转换的记录；为避免静默丢弃，整次导入已取消，本机未改动。"))}
        try rejectCollisions(NativeLocalization.lookup("训练"),conversion.workouts,workouts)
        try rejectCollisions(NativeLocalization.lookup("训练计划"),conversion.routines,routines)
        try rejectCollisions(NativeLocalization.lookup("自定义动作"),conversion.customExercises,customs)
        var document=local // every field this import does not own, including unknown ones, stays
        document["workouts"] = .array((workouts.map(JSONValue.object)+conversion.workouts).sorted{a,b in
            let ad=a.object?["d"]?.string ?? "",bd=b.object?["d"]?.string ?? ""
            return ad == bd ? (a.object?["start"]?.number ?? 0) < (b.object?["start"]?.number ?? 0) : ad < bd
        })
        document["routines"] = .array(routines.map(JSONValue.object)+conversion.routines)
        document["customEx"] = .array(customs.map(JSONValue.object)+conversion.customExercises)
        let haveDays=Set(body.compactMap{$0["d"]?.string})
        let fresh=conversion.bodyweight.compactMap(\.object).filter{!haveDays.contains($0["d"]?.string ?? "")}.map{row -> [String:JSONValue] in var value=row;value["src"] = .string("import");return value}
        document["bodyweight"] = .array((body+fresh).sorted{($0["d"]?.string ?? "") < ($1["d"]?.string ?? "")}.map(JSONValue.object))
        // Seed the next-load suggestions from imported history, matching the
        // upstream merge. A malformed exWeights value is preserved, not replaced.
        if local["exWeights"] == nil || local["exWeights"]?.object != nil {
            var weights=local["exWeights"]?.object ?? [:]
            for w in conversion.workouts.compactMap(\.object) {
                let day=w["d"]?.string ?? ""
                for e in (w["entries"]?.array ?? []).compactMap(\.object) {
                    guard let id=e["id"]?.string else{continue}
                    let best=max(e["topW"]?.number ?? 0,(e["sets"]?.array ?? []).compactMap{$0.object?["w"]?.number}.max() ?? 0)
                    guard best>0 else{continue}
                    let current=weights[id]?.object
                    if current == nil || (current?["d"]?.string != nil && day >= (current?["d"]?.string ?? "")) {weights[id] = .object(["w":.number(best),"d":.string(day)])}
                }
            }
            document["exWeights"] = .object(weights)
        }
        let summary=NativeLocalization.string("训练 \(String(describing: conversion.workouts.count)) 条、计划 \(String(describing: conversion.routines.count)) 条、自定义动作 \(String(describing: conversion.customExercises.count)) 个、体重 \(String(describing: fresh.count)) 条")+(conversion.bodyweight.count>fresh.count ? NativeLocalization.string("（已有 \(String(describing: conversion.bodyweight.count-fresh.count)) 天体重记录，未覆盖）") : "")+NativeLocalization.lookup(conversion.converted ? "；重量已从 kg 换算为 lb" : "；重量保持 kg")+(conversion.counts.skipped>0 ? NativeLocalization.string("；跳过 \(String(describing: conversion.counts.skipped)) 条无有效时间或测量的源记录") : "")
        return Write(document:document,summary:summary)
    }
}
@MainActor
@Observable
private final class NativeHevyReader {
    var key=""
    private(set) var busy=false
    private(set) var progress=""
    private(set) var message="尚未访问 Hevy"
    private(set) var collections:[HevyResource:HevyPageCollection]=[:]
    private(set) var errors:[HevyResource:String]=[:]
    @ObservationIgnored private var task:Task<Void,Never>?
    @ObservationIgnored private var generation=UUID()
    @ObservationIgnored private var session=URLSession(configuration:.ephemeral,delegate:HevyNoRedirects(),delegateQueue:nil)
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
                        progress=NativeLocalization.string("\(String(describing: NativeLocalization.lookup(resource.title)))：第 \(String(describing: page)) / \(String(describing: collection.pageCount.map(String.init) ?? NativeLocalization.lookup("未知"))) 页")
                        let request=try HevyImportContract.request(resource:resource,page:page,key:secret)
                        let (bytes,response)=try await transport.bytes(for:request)
                        guard let http=response as? HTTPURLResponse,http.url?.scheme=="https",http.url?.host=="api.hevyapp.com" else{throw GymError.invalidInput(NativeLocalization.string("响应来源不正确，已停止"))}
                        var data=Data()
                        for try await byte in bytes {try Task.checkCancellation();guard data.count<2*1024*1024,bytesRead<64*1024*1024 else{throw GymError.invalidInput(NativeLocalization.string("超过单页 2 MiB / 总量 64 MiB 预览限制；剩余未覆盖"))};data.append(byte);bytesRead+=1}
                        guard generation==run,!Task.isCancelled else{return}
                        let decoded=try HevyImportContract.decode(data:data,status:http.statusCode,resource:resource,page:page)
                        try collection.append(decoded);collections[resource]=collection
                    }while !collection.complete
                }catch {
                    guard generation==run,!Task.isCancelled else{return}
                    errors[resource]=NativeLocalization.error(error)
                    message=NativeLocalization.string("读取未完成，已停止；后续类别未覆盖。请核对错误后再主动从头读取。")
                    return
                }
            }
            message=NativeLocalization.string("四类分页全部完成。仅保留源数据预览，尚未转换或写入 openGym。")
        }
    }
    func cancel(){let wasBusy=busy;generation=UUID();task?.cancel();task=nil;session.invalidateAndCancel();session=URLSession(configuration:.ephemeral,delegate:HevyNoRedirects(),delegateQueue:nil);key="";busy=false;if wasBusy{message=NativeLocalization.string("读取已取消；仅保留已读分页，剩余未覆盖。密钥已清除。")}}
    func clear(){cancel();collections=[:];errors=[:];message=NativeLocalization.string("本次数据与密钥已清除")}
}
private final class HevyNoRedirects:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}
private struct NativeHevyRecordPreview:View {
    let resource:HevyResource
    let value:JSONValue
    private var o:[String:JSONValue]{value.object ?? [:]}
    var body:some View {List {
        Section("源记录 · 未转换") {ForEach(["id","title","start_time","end_time","date","weight_kg","description"],id:\.self){key in if let v=o[key]{LabeledContent(nativeServiceField(key),value:nativeServiceValue(v, field: key))}}}
        ForEach(Array((o["exercises"]?.array ?? []).enumerated()),id:\.offset){_,exercise in let e=exercise.object ?? [:];Section(e["title"]?.string ?? NativeLocalization.lookup("动作")){
            let template=e["exercise_template_id"]?.string ?? ""
            LabeledContent("Hevy 模板 ID",value:template)
            if let mapped=HevyImportContract.catalogueIDs[template] {LabeledContent("固定目录匹配",value:ExerciseCatalogue.name(mapped,backup:nil));LabeledContent("openGym ID",value:mapped)}else{Text("未匹配：后续应创建自定义动作；不会按名称猜测")}
            if let note=e["notes"]?.string{Text(note)}
            ForEach(Array((e["sets"]?.array ?? []).enumerated()),id:\.offset){index,set in let fields=set.object ?? [:];VStack(alignment:.leading){Text("组 \(index+1)").font(.headline);ForEach(["type","weight_kg","reps","duration_seconds","distance_meters","rpe","rep_range"],id:\.self){key in if let v=fields[key],v != .null {LabeledContent(nativeServiceField(key),value:nativeServiceValue(v, field: key))}}}}
        }}
        Section {Text("显示 Hevy 原始单位：重量 kg、距离 m、时间 s。此页未做单位换算；未显示字段仍保留在内存原记录中。写入时按本机单位换算重量，并按固定模板 ID 映射语义，不按名称猜测；未匹配项生成确定性自定义动作。").font(.caption)}
    }.nativeNavigationTitle([HevyResource.templates:"动作模板", .workouts:"训练历史", .routines:"训练计划", .body:"身体测量"][resource] ?? "Hevy")}
}
