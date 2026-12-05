// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Read-only presentation of actual coach responses. Unknown fields remain in `raw`.
/// No proposal is applied, consent granted, or remote job resolved by this model.
public struct CoachPresentation: Identifiable, Sendable {
    public let raw: [String: JSONValue]
    public let id: String
    public let kind: String
    public let changes: [CoachChangePresentation]
    public var summary: String { raw["summary"]?.string ?? raw["answer"]?.string ?? "" }
    public var title: String { raw["bundle"]?.object?["name"]?.string ?? raw["workout"]?.object?["name"]?.string ?? ["review":"计划建议","debrief":"训练复盘","create":"新计划","ask":"教练回复","revert":"撤销记录"][kind] ?? kind }
    public var score: Double? { raw["score"]?.number }
    public func lines(_ key: String) -> [String] { raw[key]?.array?.compactMap(\.string) ?? [] }
    public var routines: [[String:JSONValue]] { raw["bundle"]?.object?["routines"]?.array?.compactMap(\.object) ?? [] }
    public init(_ value: JSONValue) throws {
        guard let o=value.object else { throw GymError.invalidInput(GymLocalization.string("教练结果必须为对象")) }
        raw=o
        id=o["id"]?.string ?? o["proposalId"]?.string ?? "unidentified"
        kind=o["kind"]?.string ?? (o["bundle"] != nil ? "create" : o["changes"] != nil || o["decisions"] != nil ? "review" : "unknown")
        guard ["review","debrief","create","ask","revert"].contains(kind) else { throw GymError.invalidInput(GymLocalization.string("不支持的教练结果类型：\(String(describing: kind))")) }
        if let s=o["score"], s != .null { guard let n=s.number,n >= 1,n <= 10 else {throw GymError.invalidInput(GymLocalization.string("复盘评分应为 1–10"))} }
        for key in ["notes","highlights","watch","nextTime"] {
            if let v=o[key],v != .null {guard let a=v.array,a.count <= 200,a.allSatisfy({$0.string != nil}) else {throw GymError.invalidInput(GymLocalization.string("\(String(describing: key)) 不是文本列表"))}}
        }
        let values=o["changes"] ?? o["decisions"] ?? .array([])
        guard let list=values.array,list.count <= 200 else {throw GymError.invalidInput(GymLocalization.string("建议列表无效或过长"))}
        changes=try list.enumerated().map { try CoachChangePresentation($0.element,index:$0.offset) }
        guard Set(changes.map(\.id)).count == changes.count else {throw GymError.invalidInput(GymLocalization.string("建议 ID 重复，不能安全选择"))}
        if let bundle=o["bundle"], bundle != .null {
            guard let routines=bundle.object?["routines"]?.array,!routines.isEmpty,routines.count <= 100 else {throw GymError.invalidInput(GymLocalization.string("计划必须含非空训练列表"))}
            for routine in routines {guard let ex=routine.object?["ex"]?.array,!ex.isEmpty,ex.count <= 200,ex.allSatisfy({$0.object?["id"]?.string != nil}) else {throw GymError.invalidInput(GymLocalization.string("计划动作列表无效"))}}
        }
        if kind == "review",o["changes"] == nil,o["decisions"] == nil {throw GymError.invalidInput(GymLocalization.string("计划建议缺少 changes / decisions"))}
        if kind == "ask",o["answer"]?.string == nil {throw GymError.invalidInput(GymLocalization.string("教练回复缺少 answer"))}
    }
    public static func decode(_ data:Data) throws -> CoachPresentation {
        guard data.count <= 262_144 else {throw GymError.invalidInput(GymLocalization.string("教练结果超过 256 KiB"))}
        let value=try JSONDecoder().decode(JSONValue.self,from:data)
        return try CoachPresentation(value.object?["pending"].flatMap {$0 == .null ? nil : $0} ?? value)
    }
    public func decisionDraft(selected:Set<String>,dismissed:Bool,at:Date=Date()) throws -> JSONValue {
        guard selected.isSubset(of:Set(changes.filter(\.selectable).map(\.id))) else {throw GymError.invalidInput(GymLocalization.string("包含未知或已过期建议"))}
        return .object(["proposal":.object(raw),"proposalId":.string(id),"at":.number(at.timeIntervalSince1970*1000),"state":.string(dismissed ? "declined-locally" : "reviewed-not-applied"),"selected":.array(selected.sorted().map(JSONValue.string)),"applied":.bool(false)])
    }
}
public struct CoachChangePresentation: Identifiable, Sendable {
    public let raw:[String:JSONValue]
    public let id:String
    public let type:String
    public var title:String { Self.titles[type] ?? "未知建议：\(type)" }
    public var status:String {raw["status"]?.string ?? "proposed"}
    public var selectable:Bool {Self.titles[type] != nil && status != "stale"}
    public var reason:String {raw["why"]?.string ?? ""}
    public var before:String {Self.display(raw["before"])}
    public var after:String {Self.display(raw["after"])}
    public init(_ value:JSONValue,index:Int) throws {
        guard let o=value.object,let t=o["type"]?.string,!t.isEmpty else {throw GymError.invalidInput(GymLocalization.string("第 \(String(describing: index+1)) 条建议缺少类型"))}
        raw=o;type=t;id=o["id"]?.string ?? "change-\(index)"
    }
    public static let titles:[String:String] = ["add-exercise":"添加动作","remove-exercise":"移除动作","swap-exercise":"替换动作","sets":"组数","reps":"次数","repsMin":"次数下限","repsMax":"次数上限","sec":"计时时长","cardio":"有氧目标","inc":"重量步长","exercise-prog":"动作进阶","routine-prog":"训练进阶","reorder":"动作排序","superset":"超级组","add-routine":"添加训练","remove-routine":"移除训练","rename-routine":"训练名称","week":"每周排程"]
    public static func display(_ value:JSONValue?) -> String {
        guard let value else{return "未提供"}
        switch value {
        case .null:return "无"
        case .string(let s):return s
        case .number(let n):return n.formatted()
        case .bool(let b):return b ? "开启" : "关闭"
        case .array(let a):return a.map{display($0)}.joined(separator:" · ")
        case .object(let o):return o.keys.sorted().map{"\($0)：\(display(o[$0]))"}.joined(separator:"；")
        }
    }
}
public struct CoachCohortPresentation: Sendable {
    public let raw:[String:JSONValue]
    public let sharing:Bool
    public let enabled:Bool
    public let ready:Bool
    public var people:Double? {raw["people"]?.number}
    public var minimum:Double? {raw["minPeople"]?.number}
    /// Never display aggregate data when sharing was declined or privacy threshold is unmet.
    public var sessions:[String:JSONValue]? {ready ? raw["sessionsPerWeek"]?.object : nil}
    public var exercises:[[String:JSONValue]] {ready ? raw["exercises"]?.array?.compactMap(\.object) ?? [] : []}
    public init(_ value:JSONValue)throws {
        guard let o=value.object else {throw GymError.invalidInput(GymLocalization.string("同群统计必须是对象"))}
        enabled=o["enabled"]?.bool ?? true
        guard let sharing=o["sharing"]?.bool ?? (enabled == false && o["ok"] == .bool(false) ? false : nil) else {throw GymError.invalidInput(GymLocalization.string("同群统计缺少分享状态"))}
        for key in ["people","minPeople"] {if let value=o[key],value != .null {guard let n=value.number,n.isFinite,n >= 0 else{throw GymError.invalidInput(GymLocalization.string("同群人数无效"))}}}
        let thresholdMet = (o["people"]?.number).flatMap { people in o["minPeople"]?.number.map {people >= $0} } ?? false
        raw=o;self.sharing=sharing;ready=enabled && sharing && o["ok"]?.bool == true && thresholdMet
        if let ex=o["exercises"] {guard let a=ex.array,a.count <= 200,a.allSatisfy({$0.object != nil}) else {throw GymError.invalidInput(GymLocalization.string("同群动作统计格式无效"))}}
    }
}

/// Mirrors coach-api.js request bodies; does not perform I/O or grant consent.
public enum CoachRequestPresentation {
    public static func payload(action:String,text:String,profile:JSONValue?,workoutID:String?)throws -> (path:String,body:[String:JSONValue]) {
        var body:[String:JSONValue]=["lang":.string("zh")]
        var route=action
        switch action {
        case "ask":guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw GymError.invalidInput(GymLocalization.string("请输入问题"))};body["text"] = .string(text);body["today"] = .null
        case "review":body["note"] = .string(text)
        case "refine":guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw GymError.invalidInput(GymLocalization.string("请输入要修改的计划内容"))};route="plan";body["refine"] = .string(text)
        case "plan":guard let p=profile?.object,p["goal"]?.string?.isEmpty == false,p["experience"]?.string?.isEmpty == false else{throw GymError.invalidInput(GymLocalization.string("请先保存目标与经验问卷"))};body["intake"] = .object(p)
        case "debrief":body["workoutId"] = workoutID.flatMap{$0.isEmpty ? nil : .string($0)} ?? .null
        default:throw GymError.invalidInput(GymLocalization.string("未知教练操作"))
        }
        return ("/api/coach/\(route)",body)
    }
    public static func outcome(_ value:JSONValue?) -> String? {
        guard let o=value?.object,let state=o["outcome"]?.string else{return nil}
        let label=["ready":"结果已就绪","nochange":"没有需要修改的内容","failed":"任务失败","dismissed":"提案已拒绝","applied":"提案已处理","expired":"提案已过期","cancelled":"任务已取消"][state] ?? "服务器状态：\(state)"
        return label + (o["errorClass"]?.string.map{" · 错误：\($0)"} ?? "")
    }
}
